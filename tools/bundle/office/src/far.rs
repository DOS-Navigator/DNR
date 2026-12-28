//! The folders of other computers, over SSH: what `sftp` does. It uses what OpenSSH has: its settings, its agent, the keys
//! of the user and the list of known computers. A password is only kept as long as this process runs.

use std::collections::HashMap;
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use russh::client::{self, AuthResult, Handle, KeyboardInteractiveAuthResponse};
use russh::keys::{self, PrivateKeyWithHashAlg, PublicKeyOrCertificate};
use russh_sftp::client::{Config as SftpConfig, SftpSession, error::Error as SftpError};
use russh_sftp::protocol::{FileAttributes, OpenFlags, StatusCode};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::runtime::Runtime;

use crate::places::{No, Notes, Res, Row, ask, begin, begin_file, bytes, dress, free_name, no, pack, rows, safe_name, seconds, step, stopped};

type Bytes = Vec<u8>;

/// Where OpenSSH has its things. The tests of dn have their own, and no agent.
fn home() -> (PathBuf, bool) {
    match std::env::var_os("DNR_SSH") {
        Some(d) => (d.into(), true),
        None => (std::env::home_dir().unwrap_or_default().join(".ssh"), false),
    }
}

#[derive(Clone, Default, Debug)]
struct Host {
    /// as the user says it, which is what known_hosts knows
    name: String,
    address: String,
    user: String,
    port: u16,
    keys: Vec<PathBuf>,
    only: bool,
    jump: Option<String>,
}

fn like(name: &str, pattern: &str) -> bool {
    let (n, p): (Vec<char>, Vec<char>) = (name.chars().collect(), pattern.chars().collect());
    let mut ok = vec![vec![false; p.len() + 1]; n.len() + 1];
    ok[0][0] = true;
    for i in 0..=n.len() {
        for j in 1..=p.len() {
            ok[i][j] = if p[j - 1] == '*' { ok[i][j - 1] || i > 0 && ok[i - 1][j] } else { i > 0 && ok[i - 1][j - 1] && (p[j - 1] == '?' || p[j - 1].eq_ignore_ascii_case(&n[i - 1])) }
        }
    }
    ok[n.len()][p.len()]
}

/// The lines of the settings of OpenSSH, as key and value
fn settings(file: &Path, depth: u32, all: &mut Vec<(String, String)>) {
    let Ok(t) = fs::read(file) else { return };
    for l in String::from_utf8_lossy(&t).lines() {
        let l = l.trim();
        let Some(end) = l.find(|c: char| c.is_whitespace() || c == '=') else { continue };
        if l.starts_with('#') {
            continue;
        }
        let key = l[..end].to_ascii_lowercase();
        let value = l[end..].trim_start_matches(|c: char| c.is_whitespace() || c == '=').trim().to_string();
        if key == "include" && depth < 8 {
            for v in value.split_whitespace() {
                let p = expand(v);
                let p = if p.is_absolute() { p } else { home().0.join(p) };
                if let (Some(dir), Some(n)) = (p.parent(), p.file_name().map(|n| n.to_string_lossy().into_owned())) {
                    let mut found: Vec<_> = fs::read_dir(dir).into_iter().flatten().flatten().filter(|e| like(&e.file_name().to_string_lossy(), &n)).map(|e| e.path()).collect();
                    found.sort();
                    found.iter().for_each(|f| settings(f, depth + 1, all))
                }
            }
        } else {
            all.push((key, value))
        }
    }
}

fn expand(p: &str) -> PathBuf {
    let p = p.trim_matches('"');
    match p.strip_prefix("~/").or(p.strip_prefix("~\\")).or(p.strip_prefix("%d/")) {
        Some(r) => std::env::home_dir().unwrap_or_default().join(r),
        None => p.into(),
    }
}

fn config() -> Vec<(String, String)> {
    let mut all = Vec::new();
    settings(&home().0.join("config"), 0, &mut all);
    all
}

/// `[user@]host[:port]`, and what the settings say of it
fn host(what: &str) -> Res<Host> {
    let what = what.trim().trim_start_matches("sftp://").trim_start_matches("ssh://").trim_end_matches('/');
    let (user, rest) = what.rsplit_once('@').map_or(("", what), |(u, r)| (u, r));
    let (name, port) = if let Some(r) = rest.strip_prefix('[') {
        let Some((n, p)) = r.split_once(']') else { return no("address", what) };
        (n, p.strip_prefix(':').unwrap_or(""))
    } else if rest.matches(':').count() == 1 {
        rest.split_once(':').unwrap()
    } else {
        (rest, "")
    };
    if name.is_empty() || name.contains(char::is_whitespace) {
        return no("address", what);
    }
    let mut h = Host { name: name.into(), user: user.into(), ..Default::default() };
    if !port.is_empty() {
        match port.parse() {
            Ok(p) if p > 0 => h.port = p,
            _ => return no("address", what),
        }
    }
    let mut on = true;
    let mut seen = Vec::new();
    for (k, v) in config() {
        match &*k {
            "host" => {
                let mut yes = false;
                for p in v.split_whitespace() {
                    match p.strip_prefix('!') {
                        Some(p) if like(name, p) => {
                            yes = false;
                            break;
                        }
                        Some(_) => {}
                        None => yes |= like(name, p),
                    }
                }
                on = yes;
                continue;
            }
            // what these depend on is not known here
            "match" => {
                on = v.eq_ignore_ascii_case("all");
                continue;
            }
            _ if !on => continue,
            "identityfile" => {
                h.keys.push(expand(&v));
                continue;
            }
            // the first one counts
            _ if seen.contains(&k) => continue,
            "hostname" => h.address = v.trim_matches('"').replace("%h", name),
            "user" if h.user.is_empty() => h.user = v.trim_matches('"').into(),
            "port" if h.port == 0 => h.port = v.parse().unwrap_or(0),
            "identitiesonly" => h.only = v.eq_ignore_ascii_case("yes"),
            "proxyjump" => h.jump = Some(v.clone()).filter(|v| !v.eq_ignore_ascii_case("none")),
            "proxycommand" if !v.eq_ignore_ascii_case("none") => return no("proxy", v),
            _ => {}
        }
        seen.push(k)
    }
    if h.address.is_empty() {
        h.address = name.into()
    }
    if h.port == 0 {
        h.port = 22
    }
    if h.user.is_empty() {
        h.user = std::env::var(if cfg!(windows) { "USERNAME" } else { "USER" }).or(std::env::var("LOGNAME")).unwrap_or_default().to_lowercase()
    }
    if h.keys.is_empty() {
        h.keys = ["id_ed25519", "id_ecdsa", "id_rsa"].iter().map(|n| home().0.join(n)).collect()
    }
    Ok(h)
}

/// What the other computer says of itself, and whether that is believed
struct Judge {
    host: Host,
    why: Arc<std::sync::Mutex<Option<No>>>,
}
impl Judge {
    fn judge(&self, key: &keys::PublicKey) -> Res<bool> {
        let file = home().0.join("known_hosts");
        let known = |name: &str| keys::known_hosts::known_host_keys_path(name, self.host.port, &file).unwrap_or_default();
        let mut all = known(&self.host.name);
        if self.host.address != self.host.name {
            all.extend(known(&self.host.address))
        }
        if all.iter().any(|(_, k)| k.key_data() == key.key_data()) {
            return Ok(true);
        }
        // it had another one before. That can be a new computer, or someone in between.
        if let Some((line, _)) = all.iter().find(|(_, k)| k.algorithm() == key.algorithm()).or(all.first()) {
            return no("hostkey", format!("{}\n{}:{line}", self.host.name, file.display()));
        }
        let print = key.fingerprint(keys::HashAlg::Sha256);
        if ask("hostkey", &format!("{}\n{}\n{print}", self.host.name, key.algorithm()))? != "yes" {
            return no("stopped", "");
        }
        if let Err(e) = keys::known_hosts::learn_known_hosts_path(&self.host.name, self.host.port, key, &file) {
            return no("denied", format!("{}: {e}", file.display()));
        }
        Ok(true)
    }
}
impl client::Handler for Judge {
    type Error = russh::Error;
    async fn check_server_key(&mut self, key: &PublicKeyOrCertificate) -> Result<bool, russh::Error> {
        let r = match key {
            PublicKeyOrCertificate::PublicKey { key, .. } => self.judge(key),
            _ => no("hostkey", &self.host.name),
        };
        Ok(r.unwrap_or_else(|e| {
            *self.why.lock().unwrap() = Some(e);
            false
        }))
    }
}

/// Waits for something, and not longer than the user does
async fn patient<T>(f: impl Future<Output = T>) -> Res<T> {
    let stop = async {
        while !stopped() {
            tokio::time::sleep(Duration::from_millis(100)).await
        }
    };
    tokio::select! {
        r = f => Ok(r),
        _ = stop => no("stopped", ""),
    }
}

impl From<russh::Error> for No {
    fn from(e: russh::Error) -> No {
        match e {
            russh::Error::IO(e) => reach(e),
            russh::Error::NoCommonAlgo { .. } => No { code: "unsupported", text: e.to_string() },
            _ => No { code: "gone", text: e.to_string() },
        }
    }
}

fn reach(e: io::Error) -> No {
    No { code: "host", text: e.to_string() }
}

impl From<SftpError> for No {
    fn from(e: SftpError) -> No {
        let code = match &e {
            SftpError::Status(s) => match s.status_code {
                StatusCode::NoSuchFile => "missing",
                StatusCode::PermissionDenied => "denied",
                StatusCode::OpUnsupported => "unsupported",
                StatusCode::ConnectionLost | StatusCode::NoConnection => "gone",
                _ => "failed",
            },
            SftpError::IO(_) | SftpError::Timeout => "gone",
            // the task that talks with the other side has ended
            SftpError::UnexpectedBehavior(s) if s.contains("dropped") || s.contains("closed") => "gone",
            _ => "failed",
        };
        let text = match &e {
            SftpError::Status(s) => s.error_message.to_string(),
            _ => e.to_string(),
        };
        No { code, text }
    }
}

type Line = Handle<Judge>;

async fn settle(r: Result<Line, russh::Error>, why: Arc<std::sync::Mutex<Option<No>>>) -> Res<Line> {
    match r {
        Ok(h) => Ok(h),
        Err(e) => Err(why.lock().unwrap().take().unwrap_or_else(|| e.into())),
    }
}

/// Calls the other computer, over the one in between when there is one
async fn call(h: &Host, words: &mut HashMap<String, String>, depth: u32) -> Res<Vec<Line>> {
    let mut preferred = russh::Preferred::default();
    // the kinds of key it is known by come first, or it would look like another computer
    let file = home().0.join("known_hosts");
    let known: Vec<_> = keys::known_hosts::known_host_keys_path(&h.name, h.port, &file).unwrap_or_default().into_iter().map(|k| k.1.algorithm()).collect();
    let same = |a: &keys::Algorithm| known.iter().any(|k| k == a || matches!((k, a), (keys::Algorithm::Rsa { .. }, keys::Algorithm::Rsa { .. })));
    let mut order = preferred.key.to_vec();
    order.sort_by_key(|a| !same(a));
    preferred.key = order.into();
    // these are sound as well, only not in the list of russh; some servers have nothing else
    use russh::kex;
    let mut ways = preferred.kex.to_vec();
    let at = ways.iter().position(|k| *k == kex::DH_GEX_SHA256).unwrap_or(ways.len());
    ways.splice(at..at, [kex::ECDH_SHA2_NISTP256, kex::ECDH_SHA2_NISTP384, kex::ECDH_SHA2_NISTP521, kex::DH_G16_SHA512, kex::DH_G18_SHA512]);
    preferred.kex = ways.into();
    let mut config = client::Config::default();
    config.preferred = preferred;
    config.keepalive_interval = Some(Duration::from_secs(30));
    config.nodelay = true;
    let config = Arc::new(config);
    let why = Arc::new(std::sync::Mutex::new(None));
    let judge = Judge { host: h.clone(), why: why.clone() };
    let mut lines = Vec::new();
    let mut line = match h.jump.as_deref().filter(|_| depth < 5) {
        Some(j) => {
            // the last of them is the nearest to the goal
            let (before, last) = j.rsplit_once(',').map_or((None, j), |(b, l)| (Some(b.to_string()), l));
            let mut via = host(last)?;
            via.jump = before.or(via.jump);
            lines = Box::pin(call(&via, words, depth + 1)).await?;
            let c = patient(lines.last().unwrap().channel_open_direct_tcpip(&*h.address, h.port as u32, "127.0.0.1", 0)).await??;
            settle(patient(client::connect_stream(config, c.into_stream(), judge)).await?, why).await?
        }
        None => {
            let to = patient(tokio::time::timeout(Duration::from_secs(20), tokio::net::TcpStream::connect((&*h.address, h.port)))).await?;
            let to = to.map_err(|_| reach(io::ErrorKind::TimedOut.into()))?.map_err(reach)?;
            let _ = to.set_nodelay(true);
            settle(patient(client::connect_stream(config, to, judge)).await?, why).await?
        }
    };
    prove(&mut line, h, words).await?;
    lines.push(line);
    Ok(lines)
}

/// Says who the user is: first without a question, then with one
async fn prove(line: &mut Line, h: &Host, words: &mut HashMap<String, String>) -> Res<()> {
    let user = &*h.user;
    let may = match patient(line.authenticate_none(user)).await?? {
        AuthResult::Success => return Ok(()),
        AuthResult::Failure { remaining_methods, .. } => remaining_methods,
    };
    let can = |m: russh::MethodKind| may.contains(&m);
    // most computers hang up after six wrong ones
    let mut tries = 5;
    if can(russh::MethodKind::PublicKey) {
        let hash = patient(line.best_supported_rsa_hash()).await?.ok().flatten().flatten();
        if !home().1 && !h.only {
            tries = agent(line, user, hash, tries).await?;
            if tries < 0 {
                return Ok(());
            }
        }
        for file in &h.keys {
            if tries <= 1 || !file.is_file() {
                continue;
            }
            let shown = file.display().to_string();
            let mut key = keys::load_secret_key(file, words.get(&shown).map(|w| &**w));
            let mut kind = "phrase";
            while matches!(key, Err(keys::Error::KeyIsEncrypted)) || kind != "phrase" && key.is_err() {
                // without an answer the next key has its turn
                let w = ask(kind, &shown)?;
                if w.is_empty() {
                    break;
                }
                key = keys::load_secret_key(file, Some(&w));
                if key.is_ok() {
                    words.insert(shown.clone(), w);
                }
                kind = "wrongphrase"
            }
            let Ok(key) = key else { continue };
            tries -= 1;
            let hash = if key.algorithm().is_rsa() { hash } else { None };
            if patient(line.authenticate_publickey(user, PrivateKeyWithHashAlg::new(Arc::new(key), hash))).await??.success() {
                return Ok(());
            }
        }
    }
    let shown = format!("{user}@{}", h.name);
    let mut old = words.remove(&shown);
    let mut kind = "password";
    if can(russh::MethodKind::Password) {
        for _ in 0..3 {
            let w = match old.take() {
                Some(w) => w,
                None => ask(kind, &shown)?,
            };
            match patient(line.authenticate_password(user, &*w)).await?? {
                AuthResult::Success => {
                    words.insert(shown, w);
                    return Ok(());
                }
                // the password was right, and it wants something else as well
                AuthResult::Failure { partial_success: true, .. } => return questions(line, user, &shown).await,
                _ => kind = "wrong",
            }
        }
        return no("auth", shown);
    }
    if can(russh::MethodKind::KeyboardInteractive) {
        return questions(line, user, &shown).await;
    }
    no("auth", shown)
}

/// Whatever the other computer wants to know
async fn questions(line: &mut Line, user: &str, shown: &str) -> Res<()> {
    for _ in 0..3 {
        let mut r = patient(line.authenticate_keyboard_interactive_start(user, None)).await??;
        loop {
            match r {
                KeyboardInteractiveAuthResponse::Success => return Ok(()),
                KeyboardInteractiveAuthResponse::Failure { .. } => break,
                KeyboardInteractiveAuthResponse::InfoRequest { prompts, instructions, .. } => {
                    let mut answers = Vec::new();
                    for p in prompts {
                        let text = [&*instructions, p.prompt.trim()].iter().filter(|t| !t.is_empty()).copied().collect::<Vec<_>>().join("\n");
                        answers.push(ask(if p.echo { "question" } else { "secret" }, &format!("{shown}\n{text}"))?)
                    }
                    r = patient(line.authenticate_keyboard_interactive_respond(answers)).await??
                }
            }
        }
    }
    no("auth", shown)
}

/// The keys the agent has. Says how many more tries there are, or -1 when one was right.
async fn agent(line: &mut Line, user: &str, hash: Option<keys::HashAlg>, mut tries: i32) -> Res<i32> {
    use keys::agent::client::AgentClient;
    #[cfg(unix)]
    let Ok(mut a) = AgentClient::connect_env().await.map(|a| a.dynamic()) else { return Ok(tries) };
    #[cfg(windows)]
    let mut a = match AgentClient::connect_named_pipe(r"\\.\pipe\openssh-ssh-agent").await {
        Ok(a) => a.dynamic(),
        Err(_) => match AgentClient::connect_pageant().await {
            Ok(a) => a.dynamic(),
            Err(_) => return Ok(tries),
        },
    };
    let Ok(all) = patient(tokio::time::timeout(Duration::from_secs(5), a.request_identities())).await?.unwrap_or(Ok(Vec::new())) else { return Ok(tries) };
    for i in all {
        let keys::agent::AgentIdentity::PublicKey { key, .. } = i else { continue };
        if tries <= 2 {
            break;
        }
        tries -= 1;
        let hash = if key.algorithm().is_rsa() { hash } else { None };
        if matches!(patient(line.authenticate_publickey_with(user, key, hash, &mut a)).await?, Ok(r) if r.success()) {
            return Ok(-1);
        }
        if line.is_closed() {
            return no("gone", "");
        }
    }
    Ok(tries)
}

pub struct Far {
    run: Runtime,
    host: Host,
    words: HashMap<String, String>,
    lines: Vec<Line>,
    sftp: SftpSession,
    home: Bytes,
}

async fn start(h: &Host, words: &mut HashMap<String, String>) -> Res<(Vec<Line>, SftpSession)> {
    let lines = call(h, words, 0).await?;
    let c = patient(lines.last().unwrap().channel_open_session()).await??;
    patient(c.request_subsystem(true, "sftp")).await??;
    let s = patient(SftpSession::new_with_config(c.into_stream(), SftpConfig { request_timeout_secs: 60, ..Default::default() })).await?;
    match s {
        Ok(s) => Ok((lines, s)),
        Err(e) => no("nosftp", e),
    }
}

fn join(dir: &[u8], name: &[u8]) -> Bytes {
    if dir.is_empty() || dir.ends_with(b"/") { [dir, name].concat() } else { [dir, b"/", name].concat() }
}

fn last(p: &[u8]) -> &[u8] {
    p.rsplit(|&c| c == b'/').next().unwrap_or(p)
}

fn shown(p: &[u8]) -> String {
    String::from_utf8_lossy(p).into_owned()
}

/// Something there, and where it is to be here
struct Thing {
    from: Bytes,
    to: PathBuf,
    dir: bool,
    about: FileAttributes,
}

impl Far {
    pub fn open(what: &str, password: &str) -> Res<Far> {
        let host = host(what)?;
        let run = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build()?;
        let mut words = HashMap::new();
        if !password.is_empty() {
            words.insert(format!("{}@{}", host.user, host.name), password.to_string());
        }
        let (lines, sftp) = run.block_on(start(&host, &mut words))?;
        let home = run.block_on(patient(sftp.canonicalize(".")))??.into_bytes();
        Ok(Far { run, host, words, lines, sftp, home })
    }

    /// sftp 1 USER HOST PORT HOME
    pub fn about(&self) -> Bytes {
        let mut out = b"sftp\t1\t".to_vec();
        for w in [self.host.user.as_bytes(), self.host.name.as_bytes(), self.host.port.to_string().as_bytes(), &self.home] {
            pack(&mut out, w);
            out.push(b'\t')
        }
        out
    }

    /// Calls again when the other computer has hung up in the meantime
    fn fresh(&mut self) -> Res<()> {
        if self.lines.iter().any(|l| l.is_closed()) {
            (self.lines, self.sftp) = self.run.block_on(start(&self.host, &mut self.words))?
        }
        Ok(())
    }

    pub fn list(&mut self, dir: &[u8]) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            let mut all = Vec::new();
            for e in patient(sftp.read_dir(dir.to_vec())).await?? {
                let name = e.file_name().into_bytes();
                if name == b"." || name == b".." {
                    continue;
                }
                let m = e.metadata();
                let mut r = Row { kind: b'f', size: m.len(), time: m.mtime.map(|t| t as i64), mode: m.permissions.unwrap_or(0), name, link: Vec::new() };
                if m.is_dir() {
                    r.kind = b'd'
                } else if m.is_symlink() {
                    let p = join(dir, &r.name);
                    r.link = patient(sftp.read_link(p.clone())).await?.map(|l| l.into_bytes()).unwrap_or_default();
                    r.kind = b'l';
                    if let Ok(t) = patient(sftp.metadata(p)).await? {
                        r.size = t.len();
                        r.time = t.mtime.map(|t| t as i64);
                        r.kind = if t.is_dir() { b'L' } else { b'l' }
                    }
                } else if m.permissions.is_some() && !m.is_regular() {
                    r.kind = b'o'
                }
                all.push(r)
            }
            all.sort_by(|a, b| a.name.cmp(&b.name));
            Ok(rows(all))
        })
    }

    pub fn get(&mut self, to: &Path, dir: &[u8], names: &[Bytes]) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            let mut notes = Notes::default();
            let mut all: Vec<Thing> = Vec::new();
            let mut todo: Vec<(Bytes, PathBuf, bool)> = names.iter().rev().map(|n| (join(dir, n), to.join(safe_name(&shown(n))), true)).collect();
            while let Some((from, to, chosen)) = todo.pop() {
                step(0)?;
                let mut m = patient(sftp.symlink_metadata(from.clone())).await??;
                if m.is_symlink() {
                    match patient(sftp.metadata(from.clone())).await? {
                        // a link to a folder could go round in circles
                        Ok(t) if chosen || !t.is_dir() => m = t,
                        _ => {
                            notes.add("link", &from, "");
                            continue;
                        }
                    }
                }
                let dir = m.is_dir();
                if !dir && m.permissions.is_some() && !m.is_regular() {
                    notes.add("special", &from, "");
                    continue;
                }
                if dir {
                    for e in patient(sftp.read_dir(from.clone())).await?? {
                        let n = e.file_name().into_bytes();
                        if n != b"." && n != b".." {
                            todo.push((join(&from, &n), to.join(safe_name(&shown(&n))), false))
                        }
                    }
                }
                all.push(Thing { from, to, dir, about: m })
            }
            begin(all.iter().filter(|t| !t.dir).map(|t| t.about.len()).sum(), all.iter().filter(|t| !t.dir).count() as u64);
            let mut b = vec![0; 1 << 17];
            for t in &all {
                if t.dir {
                    fs::create_dir_all(&t.to)?;
                    continue;
                }
                begin_file(&shown(&t.from));
                let to = free_name(t.to.clone());
                let mut out = fs::OpenOptions::new().write(true).create_new(true).open(&to)?;
                let mut f = patient(sftp.open(t.from.clone())).await??;
                loop {
                    let n = patient(f.read(&mut b)).await??;
                    if n == 0 {
                        break;
                    }
                    out.write_all(&b[..n])?;
                    step(n as u64)?
                }
                drop(out);
                let _ = f.close().await;
                dress(&to, t.about.mtime.map(|t| t as i64), t.about.permissions.unwrap_or(0) & 0o777)
            }
            for t in all.iter().rev().filter(|t| t.dir) {
                dress(&t.to, t.about.mtime.map(|t| t as i64), t.about.permissions.map_or(0, |m| m & 0o777 | 0o700))
            }
            Ok(notes.done())
        })
    }

    pub fn put(&mut self, skip: bool, dir: &[u8], names: Vec<(PathBuf, Bytes)>) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            let mut notes = Notes::default();
            let mut all: Vec<(PathBuf, Bytes, fs::Metadata)> = Vec::new();
            let mut todo: Vec<(PathBuf, Bytes)> = names.into_iter().rev().map(|(p, n)| (p, join(dir, &n))).collect();
            while let Some((p, to)) = todo.pop() {
                step(0)?;
                let link = p.symlink_metadata()?.is_symlink();
                let m = match p.metadata() {
                    Ok(m) if !link || m.is_file() => m,
                    _ => {
                        notes.add("link", &bytes(p.as_os_str()), "");
                        continue;
                    }
                };
                if m.is_dir() {
                    match fs::read_dir(&p) {
                        Ok(d) => {
                            for e in d {
                                let e = e?;
                                todo.push((e.path(), join(&to, &bytes(&e.file_name()))))
                            }
                        }
                        Err(e) => {
                            notes.add("denied", &bytes(p.as_os_str()), &e.to_string());
                            continue;
                        }
                    }
                } else if !m.is_file() {
                    notes.add("special", &bytes(p.as_os_str()), "");
                    continue;
                }
                all.push((p, to, m))
            }
            begin(all.iter().filter(|t| t.2.is_file()).map(|t| t.2.len()).sum(), all.iter().filter(|t| t.2.is_file()).count() as u64);
            let mut b = vec![0; 1 << 17];
            for (p, to, m) in &all {
                let there = match patient(sftp.metadata(to.clone())).await? {
                    Ok(t) => Some(t),
                    Err(e) => match No::from(e) {
                        n if n.code == "missing" => None,
                        n => return Err(n),
                    },
                };
                if m.is_dir() {
                    match there {
                        Some(t) if t.is_dir() => {}
                        Some(_) => return no("kind", shown(to)),
                        None => patient(sftp.create_dir(to.clone())).await??,
                    }
                    continue;
                }
                begin_file(&p.to_string_lossy());
                if there.as_ref().is_some_and(|t| t.is_dir()) {
                    return no("kind", shown(to));
                }
                if there.is_some() && skip {
                    notes.add("there", to, "");
                    step(m.len())?;
                    continue;
                }
                let mut f = match fs::File::open(p) {
                    Ok(f) => f,
                    Err(e) => {
                        notes.add("denied", &bytes(p.as_os_str()), &e.to_string());
                        continue;
                    }
                };
                // under another name until all of it is there. What a link leads to is changed, not the link.
                let to = match &there {
                    Some(_) => patient(sftp.canonicalize(to.clone())).await?.map(|t| t.into_bytes()).unwrap_or(to.clone()),
                    None => to.clone(),
                };
                let mut part = to[..to.len() - last(&to).len()].to_vec();
                part.extend([b".", last(&to), format!(".{}.dn-new", std::process::id()).as_bytes()].concat());
                #[cfg(unix)]
                let own = std::os::unix::fs::PermissionsExt::mode(&m.permissions()) & 0o777;
                #[cfg(not(unix))]
                let own = 0o644;
                let mode = there.as_ref().and_then(|t| t.permissions).map_or(own, |m| m & 0o777);
                let r: Res<()> = async {
                    let new = FileAttributes { permissions: Some(mode | 0o200), ..FileAttributes::empty() };
                    let mut out = patient(sftp.open_with_flags_and_attributes(part.clone(), OpenFlags::CREATE | OpenFlags::TRUNCATE | OpenFlags::WRITE, new)).await??;
                    loop {
                        let n = io::Read::read(&mut f, &mut b)?;
                        if n == 0 {
                            break;
                        }
                        patient(out.write_all(&b[..n])).await??;
                        step(n as u64)?
                    }
                    patient(out.close()).await??;
                    let time = seconds(m.modified()).and_then(|t| t.try_into().ok());
                    let done = FileAttributes { permissions: Some(mode), atime: time, mtime: time, ..FileAttributes::empty() };
                    let _ = patient(sftp.set_metadata(part.clone(), done)).await?;
                    if there.is_none() {
                        patient(sftp.rename(part.clone(), to.clone())).await??
                    } else if !matches!(patient(sftp.posix_rename(part.clone(), to.clone())).await?, Ok(true)) {
                        // a server that cannot do it in one step
                        patient(sftp.remove_file(to.clone())).await??;
                        patient(sftp.rename(part.clone(), to.clone())).await??
                    }
                    Ok(())
                }
                .await;
                if let Err(e) = r {
                    let _ = tokio::time::timeout(Duration::from_secs(5), sftp.remove_file(part)).await;
                    return Err(e);
                }
            }
            Ok(notes.done())
        })
    }

    pub fn delete(&mut self, paths: &[Bytes]) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            let mut todo: Vec<(Bytes, bool)> = paths.iter().rev().map(|p| (p.clone(), false)).collect();
            while let Some((p, empty)) = todo.pop() {
                step(0)?;
                if empty {
                    patient(sftp.remove_dir(p)).await??;
                    continue;
                }
                begin_file(&shown(&p));
                // a link goes, and what it leads to stays
                if patient(sftp.symlink_metadata(p.clone())).await??.is_dir() {
                    let in_it: Vec<_> = patient(sftp.read_dir(p.clone())).await??.map(|e| e.file_name().into_bytes()).filter(|n| n != b"." && n != b"..").collect();
                    todo.push((p.clone(), true));
                    todo.extend(in_it.iter().map(|n| (join(&p, n), false)))
                } else {
                    patient(sftp.remove_file(p)).await??
                }
            }
            Ok(Vec::new())
        })
    }

    pub fn rename(&mut self, pairs: &[Bytes]) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            for p in pairs.chunks_exact(2) {
                // some servers replace what is there without a word
                if patient(sftp.symlink_metadata(p[1].clone())).await?.is_ok() {
                    return no("exists", shown(&p[1]));
                }
                patient(sftp.rename(p[0].clone(), p[1].clone())).await??
            }
            Ok(Vec::new())
        })
    }

    pub fn mkdir(&mut self, path: &[u8]) -> Res<Bytes> {
        self.fresh()?;
        let sftp = &self.sftp;
        self.run.block_on(async {
            if patient(sftp.symlink_metadata(path.to_vec())).await?.is_ok() {
                return no("exists", shown(path));
            }
            patient(sftp.create_dir(path.to_vec())).await??;
            Ok(Vec::new())
        })
    }
}

/// A program on the other computer, to talk to. It is there for git
pub struct Pipe {
    run: Runtime,
    lines: Vec<Line>,
    to: Option<russh::ChannelStream<client::Msg>>,
}

impl Drop for Pipe {
    fn drop(&mut self) {
        // what ends here has a last word to say, and needs the runtime for it
        let _in = self.run.enter();
        self.to = None;
        self.lines.clear()
    }
}

impl Pipe {
    pub fn open(what: &str, command: &str) -> Res<Pipe> {
        // what is asked for once is enough for the next one
        static WORDS: std::sync::Mutex<Option<HashMap<String, String>>> = std::sync::Mutex::new(None);
        let host = host(what)?;
        let run = tokio::runtime::Builder::new_multi_thread().worker_threads(1).enable_all().build()?;
        let mut words = WORDS.lock().unwrap().take().unwrap_or_default();
        let r: Res<_> = run.block_on(async {
            let lines = call(&host, &mut words, 0).await?;
            let c = patient(lines.last().unwrap().channel_open_session()).await??;
            patient(c.exec(true, command)).await??;
            Ok((lines, c.into_stream()))
        });
        *WORDS.lock().unwrap() = Some(words);
        let (lines, to) = r?;
        Ok(Pipe { run, lines, to: Some(to) })
    }
}

impl io::Read for Pipe {
    fn read(&mut self, into: &mut [u8]) -> io::Result<usize> {
        let to = self.to.as_mut().unwrap();
        self.run.block_on(patient(to.read(into))).map_err(|_| io::Error::other("stopped"))?
    }
}

impl Write for Pipe {
    fn write(&mut self, from: &[u8]) -> io::Result<usize> {
        let to = self.to.as_mut().unwrap();
        self.run.block_on(patient(to.write(from))).map_err(|_| io::Error::other("stopped"))?
    }
    fn flush(&mut self) -> io::Result<()> {
        let to = self.to.as_mut().unwrap();
        self.run.block_on(patient(to.flush())).map_err(|_| io::Error::other("stopped"))?
    }
}
