//! Git, for one repository: `dn --tool git FOLDER`. libgit2 does the work, so nothing has to be installed. It has no
//! programs of its own for the network: HTTPS is web.rs, and SSH is far.rs, which has the keys and the known computers.
//!
//! What libgit2 does not do is left to the program git where that is installed: the hooks of a repository, signed commits
//! and filters such as LFS. Without it dn says so and does nothing.
//!
//!   about                    ROOT BRANCH ID UPSTREAM AHEAD BEHIND STATE NAME MAIL STASHES REMOTES
//!   status                   KIND LETTER PATH OLD       KIND: c conflict, s staged, w changed, n new
//!   stage|unstage PATH…      without a path: all
//!   put PATH TEXT            this text is staged for PATH
//!   discard PATH…            the changes that are not staged. PATH BLOB, to have them back
//!   restore PATH BLOB
//!   side ours|theirs PATH…   ends a conflict
//!   commit TEXT [amend]      ID
//!   who NAME MAIL
//!   log SKIP COUNT REF PATH TEXT    ID TIME NAME SUBJECT REFS COLUMN LINES PARENTS
//!   show ID                  ID PARENTS NAME MAIL TIME TEXT, then LETTER PATH OLD ADDED GONE
//!   text REV PATH            the file; REV: a commit, `index`, `ours`, `theirs`
//!   branches                 KIND NAME ID TIME SUBJECT HERE UPSTREAM AHEAD BEHIND   KIND: l local, r remote, t tag, s stash
//!   switch NAME, branch NAME [FROM], tag NAME [ID], rename OLD NEW, drop KIND NAME [anyway]
//!   merge NAME, pick ID, revert ID, abort      same, forward, merged or conflicts
//!   stash TEXT, unstash N
//!   fetch, pull, push [new]
//!   remote NAME URL
//!   blame PATH               FIRST COUNT ID NAME TIME SUBJECT
//!   init, clone URL          for a FOLDER that is not one yet

use std::collections::{HashMap, HashSet};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex, Once};

use git2::build::CheckoutBuilder;
use git2::transport::{Service, SmartSubtransport, SmartSubtransportStream, Transport};
use git2::{BranchType, Delta, DiffFindOptions, ErrorCode, MergeOptions, ObjectType, Oid, Repository, RepositoryState, Status, StatusOptions};
use url::Url;

use crate::places::{No, Res, ask, begin, no, pack, path, step, stopped};
use crate::web::Web;

/// Why a transport gave up: libgit2 passes on only its words
static WHY: Mutex<Option<No>> = Mutex::new(None);

fn keep(n: No) -> git2::Error {
    let e = git2::Error::from_str(&n.text);
    *WHY.lock().unwrap() = Some(n);
    e
}

impl From<git2::Error> for No {
    fn from(e: git2::Error) -> No {
        if let Some(n) = WHY.lock().unwrap().take() {
            return n;
        }
        if stopped() {
            return No { code: "stopped", text: String::new() };
        }
        let code = match e.code() {
            ErrorCode::NotFound => "missing",
            ErrorCode::Exists => "exists",
            ErrorCode::Conflict => "changes",
            ErrorCode::Auth => "login",
            ErrorCode::NotFastForward => "behind",
            ErrorCode::Locked => "locked",
            ErrorCode::Owner => "owner",
            ErrorCode::InvalidSpec => "name",
            _ => "failed",
        };
        No { code, text: e.message().to_string() }
    }
}

type Rows = Vec<Vec<Vec<u8>>>;

fn table(rows: Rows) -> Vec<u8> {
    let mut out = Vec::new();
    for r in rows {
        for (i, w) in r.iter().enumerate() {
            if i > 0 {
                out.push(b'\t')
            }
            pack(&mut out, w)
        }
        out.push(b'\n')
    }
    out
}

fn b(s: impl ToString) -> Vec<u8> {
    s.to_string().into_bytes()
}

fn first_line(s: &[u8]) -> Vec<u8> {
    s.split(|&c| c == b'\n').find(|l| !l.trim_ascii().is_empty()).unwrap_or_default().trim_ascii().to_vec()
}

fn letter(d: Delta) -> &'static str {
    match d {
        Delta::Added | Delta::Untracked => "A",
        Delta::Deleted => "D",
        Delta::Renamed => "R",
        Delta::Copied => "C",
        Delta::Typechange => "T",
        Delta::Conflicted => "U",
        _ => "M",
    }
}

// ---- the network ----------------------------------------------------------------------------------------------------

/// What the user has said, for as long as this process runs
static LOGIN: Mutex<Option<HashMap<String, (String, String)>>> = Mutex::new(None);

fn login_of(host: &str) -> Option<(String, String)> {
    LOGIN.lock().unwrap().as_ref()?.get(host).cloned()
}

struct Http {
    web: Mutex<Web>,
    /// where the server has sent us
    moved: Mutex<Option<(String, String)>>,
}

struct HttpStream {
    of: Arc<Http>,
    method: &'static str,
    base: String,
    tail: &'static str,
    kind: &'static str,
    out: Vec<u8>,
    back: Option<io::Cursor<Vec<u8>>>,
}

struct HttpDoor(Arc<Http>);

impl SmartSubtransport for HttpDoor {
    fn action(&self, url: &str, action: Service) -> Result<Box<dyn SmartSubtransportStream>, git2::Error> {
        let (method, tail, kind) = match action {
            Service::UploadPackLs => ("GET", "/info/refs?service=git-upload-pack", "upload-pack"),
            Service::UploadPack => ("POST", "/git-upload-pack", "upload-pack"),
            Service::ReceivePackLs => ("GET", "/info/refs?service=git-receive-pack", "receive-pack"),
            Service::ReceivePack => ("POST", "/git-receive-pack", "receive-pack"),
        };
        Ok(Box::new(HttpStream { of: self.0.clone(), method, base: url.trim_end_matches('/').to_string(), tail, kind, out: Vec::new(), back: None }))
    }

    fn close(&self) -> Result<(), git2::Error> {
        Ok(())
    }
}

impl HttpStream {
    fn send(&mut self) -> Res<Vec<u8>> {
        let mut base = match &*self.of.moved.lock().unwrap() {
            Some((from, to)) if *from == self.base => to.clone(),
            _ => self.base.clone(),
        };
        let mut asked = 0;
        for _ in 0..12 {
            let Ok(mut u) = Url::parse(&format!("{base}{}", self.tail)) else { return no("address", &base) };
            let host = u.host_str().unwrap_or("").to_string();
            // a name in the address is one that the user has chosen
            let named = percent_encoding::percent_decode_str(u.username()).decode_utf8_lossy().into_owned();
            if let Some(p) = u.password() {
                let p = percent_encoding::percent_decode_str(p).decode_utf8_lossy().into_owned();
                LOGIN.lock().unwrap().get_or_insert_default().entry(host.clone()).or_insert((named.clone(), p));
            }
            let _ = u.set_username("");
            let _ = u.set_password(None);
            let known = login_of(&host);
            let auth = known.as_ref().map(|(n, p)| format!("Basic {}", base64::Engine::encode(&base64::engine::general_purpose::STANDARD, format!("{n}:{p}"))));
            let (ask_for, give) = (format!("application/x-git-{}-result", self.kind), format!("application/x-git-{}-request", self.kind));
            let mut head = vec![("Accept", if self.method == "GET" { "*/*" } else { &*ask_for })];
            if self.method == "POST" {
                head.push(("Content-Type", &give))
            }
            if let Some(a) = &auth {
                head.push(("Authorization", a))
            }
            let r = self.of.web.lock().unwrap().send(self.method, &u, &head, &self.out)?;
            match r.status {
                200..=299 => {
                    // what the server took is kept where git keeps it
                    if asked > 0
                        && let Some((n, p)) = known
                    {
                        helper("approve", &u, &n, &p)
                    }
                    return Ok(r.body);
                }
                301 | 302 | 303 | 307 | 308 if self.method == "GET" => {
                    let Some(to) = r.get("Location").and_then(|l| u.join(l).ok()) else { return no("failed", r.status) };
                    let to = to.to_string();
                    let Some(to) = to.strip_suffix(self.tail) else { return no("nothere", &host) };
                    *self.of.moved.lock().unwrap() = Some((self.base.clone(), to.to_string()));
                    base = to.to_string()
                }
                401 | 403 if known.is_none() || r.status == 401 => {
                    if let Some((n, p)) = &known {
                        helper("reject", &u, n, p);
                        LOGIN.lock().unwrap().get_or_insert_default().remove(&host);
                    }
                    asked += 1;
                    if asked > 3 {
                        return no("login", &host);
                    }
                    let mut have = None;
                    if asked == 1 {
                        have = helped(&u, &named)
                    }
                    let (n, p) = match have {
                        Some(h) => h,
                        None => {
                            let n = if named.is_empty() || asked > 1 { ask("name", &host)? } else { named.clone() };
                            (n.clone(), ask("password", &format!("{n}@{host}"))?)
                        }
                    };
                    if n.is_empty() && p.is_empty() {
                        return no("stopped", "");
                    }
                    LOGIN.lock().unwrap().get_or_insert_default().insert(host, (n, p));
                }
                403 => return no("notallowed", &host),
                404 => return no("nothere", &host),
                s => return no("failed", format!("{host}: {s}")),
            }
        }
        no("nothere", base)
    }
}

impl Read for HttpStream {
    fn read(&mut self, into: &mut [u8]) -> io::Result<usize> {
        if self.back.is_none() {
            let r = self.send().map_err(|n| io::Error::other(keep(n).message().to_string()))?;
            self.back = Some(io::Cursor::new(r))
        }
        self.back.as_mut().unwrap().read(into)
    }
}

impl Write for HttpStream {
    fn write(&mut self, from: &[u8]) -> io::Result<usize> {
        self.out.extend(from);
        Ok(from.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// Over SSH the server runs git, and we talk to it
struct SshDoor;

impl SmartSubtransport for SshDoor {
    fn action(&self, url: &str, action: Service) -> Result<Box<dyn SmartSubtransportStream>, git2::Error> {
        let service = match action {
            Service::UploadPackLs | Service::UploadPack => "git-upload-pack",
            _ => "git-receive-pack",
        };
        let (host, at) = match url.strip_prefix("ssh://").or_else(|| url.strip_prefix("git+ssh://")) {
            Some(r) => {
                let (h, p) = r.split_once('/').unwrap_or((r, ""));
                // /~me/x is a folder of the user
                (h.to_string(), if p.starts_with('~') { p.to_string() } else { format!("/{p}") })
            }
            None => {
                let (h, p) = url.split_once(':').unwrap_or((url, ""));
                (h.to_string(), p.to_string())
            }
        };
        let at = percent_encoding::percent_decode_str(&at).decode_utf8_lossy().replace('\'', "'\\''");
        let p = crate::far::Pipe::open(&host, &format!("{service} '{at}'")).map_err(keep)?;
        Ok(Box::new(p))
    }

    fn close(&self) -> Result<(), git2::Error> {
        Ok(())
    }
}

fn doors() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| unsafe {
        for p in ["http", "https"] {
            let _ = git2::transport::register(p, |r| Transport::smart(r, true, HttpDoor(Arc::new(Http { web: Mutex::default(), moved: Mutex::default() }))));
        }
        for p in ["ssh", "git+ssh"] {
            let _ = git2::transport::register(p, |r| Transport::smart(r, false, SshDoor));
        }
    })
}

/// The program git, when it is installed
fn program() -> Option<Command> {
    let name = if cfg!(windows) { "git.exe" } else { "git" };
    let dirs = std::env::var_os("PATH")?;
    // never the one in the folder that happens to be the current one
    let at = std::env::split_paths(&dirs).filter(|d| d.is_absolute()).map(|d| d.join(name)).find(|p| p.is_file())?;
    let mut c = Command::new(at);
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut c, 0x0800_0000);
    c.env("GIT_TERMINAL_PROMPT", "0").env("LC_ALL", "C.UTF-8").stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
    Some(c)
}

fn talk_to(mut c: Command, input: &[u8]) -> Option<(bool, Vec<u8>, String)> {
    let mut p = c.stdin(Stdio::piped()).spawn().ok()?;
    let mut to = p.stdin.take()?;
    let input = input.to_vec();
    let feed = std::thread::spawn(move || {
        let _ = to.write_all(&input);
    });
    let o = p.wait_with_output().ok()?;
    let _ = feed.join();
    Some((o.status.success(), o.stdout, String::from_utf8_lossy(&o.stderr).trim().to_string()))
}

fn helper_words(u: &Url, name: &str) -> String {
    let host = match u.port() {
        Some(p) => format!("{}:{p}", u.host_str().unwrap_or("")),
        None => u.host_str().unwrap_or("").to_string(),
    };
    let name = if name.is_empty() { String::new() } else { format!("username={name}\n") };
    format!("protocol={}\nhost={host}\n{name}", u.scheme())
}

/// The name and the password that git knows for this server
fn helped(u: &Url, name: &str) -> Option<(String, String)> {
    if std::env::var_os("DNR_KEYRING").is_some_and(|v| v == "off") {
        return None;
    }
    let mut c = program()?;
    c.args(["credential", "fill"]);
    let (good, out, _) = talk_to(c, format!("{}\n", helper_words(u, name)).as_bytes())?;
    let out = String::from_utf8(out).ok().filter(|_| good)?;
    let of = |k: &str| out.lines().find_map(|l| l.strip_prefix(k).map(str::to_string));
    Some((of("username=")?, of("password=")?)).filter(|w| !w.1.is_empty())
}

fn helper(what: &str, u: &Url, name: &str, password: &str) {
    if std::env::var_os("DNR_KEYRING").is_some_and(|v| v == "off") || name.contains('\n') || password.contains('\n') {
        return;
    }
    if let Some(mut c) = program() {
        c.args(["credential", what]);
        talk_to(c, format!("{}password={password}\n\n", helper_words(u, name)).as_bytes());
    }
}

fn callbacks<'a>(refused: &'a Mutex<String>) -> git2::RemoteCallbacks<'a> {
    let mut c = git2::RemoteCallbacks::new();
    c.transfer_progress(|p| {
        let (n, all) = (p.received_objects() as u64 + p.indexed_deltas() as u64, p.total_objects() as u64 + p.total_deltas() as u64);
        say_far(n, all)
    });
    c.push_transfer_progress(|n, all, _| {
        say_far(n as u64, all as u64);
    });
    c.push_update_reference(|name, why| {
        if let Some(w) = why {
            *refused.lock().unwrap() = format!("{}: {w}", name.trim_start_matches("refs/heads/"))
        }
        Ok(())
    });
    c
}

/// So many of so many. False when it was stopped
fn say_far(n: u64, all: u64) -> bool {
    static DONE: Mutex<(u64, u64)> = Mutex::new((0, 0));
    let mut d = DONE.lock().unwrap();
    if d.1 != all || n < d.0 {
        begin(all, 0);
        *d = (0, all)
    }
    let more = n - d.0;
    d.0 = n;
    step(more).is_ok()
}

// ---- the repository -------------------------------------------------------------------------------------------------

struct Git {
    r: Repository,
    root: PathBuf,
}

fn all(words: &[Vec<u8>]) -> Vec<String> {
    words.iter().map(|w| String::from_utf8_lossy(w).into_owned()).collect()
}

/// No folder is meant as a pattern
fn plain(p: &str) -> String {
    p.trim_end_matches('/').to_string()
}

impl Git {
    fn open(at: &Path) -> Res<Git> {
        doors();
        let r = match Repository::discover(at) {
            Ok(r) => r,
            Err(e) if e.code() == ErrorCode::NotFound => return no("norepo", at.display()),
            Err(e) if e.code() == ErrorCode::Owner => return no("owner", at.display()),
            Err(e) => return Err(e.into()),
        };
        let root = r.workdir().unwrap_or(r.path()).to_path_buf();
        Ok(Git { r, root })
    }

    /// Whether the user has something here that only the program git does
    fn has_hook(&self, names: &[&str]) -> bool {
        let dir = match self.r.config().and_then(|c| c.get_path("core.hooksPath")) {
            Ok(p) if p.is_absolute() => p,
            Ok(p) => self.root.join(p),
            Err(_) => self.r.commondir().join("hooks"),
        };
        names.iter().any(|n| dir.join(n).is_file() || cfg!(windows) && dir.join(format!("{n}.exe")).is_file())
    }

    fn has_filter(&self) -> bool {
        [self.root.join(".gitattributes"), self.r.commondir().join("info/attributes")]
            .iter()
            .any(|f| std::fs::read(f).is_ok_and(|t| String::from_utf8_lossy(&t).lines().any(|l| !l.trim_start().starts_with('#') && l.contains("filter="))))
    }

    fn yes(&self, key: &str) -> bool {
        self.r.config().and_then(|c| c.get_bool(key)).unwrap_or(false)
    }

    /// Lets the program git do it
    fn outside(&self, args: &[&str], input: &[u8]) -> Res<String> {
        let Some(mut c) = program() else { return no("nogit", args[0]) };
        c.arg("-C").arg(&self.root).args(args);
        match talk_to(c, input) {
            Some((true, out, _)) => Ok(String::from_utf8_lossy(&out).into_owned()),
            Some((false, out, why)) => no("git", if why.is_empty() { String::from_utf8_lossy(&out).trim().to_string() } else { why }),
            None => no("nogit", args[0]),
        }
    }

    fn head(&self) -> Option<git2::Commit<'_>> {
        self.r.head().ok()?.peel_to_commit().ok()
    }

    fn branch(&self) -> String {
        // also of a repository without a commit
        match self.r.find_reference("HEAD").ok().and_then(|h| h.symbolic_target_bytes().map(|t| String::from_utf8_lossy(t).into_owned())) {
            Some(t) => t.trim_start_matches("refs/heads/").to_string(),
            None => String::new(),
        }
    }

    /// NAME AHEAD BEHIND of what a branch follows
    fn follows(&self, name: &str) -> (String, usize, usize) {
        let Ok(l) = self.r.find_branch(name, BranchType::Local) else { return Default::default() };
        let Ok(u) = l.upstream() else { return Default::default() };
        let up = String::from_utf8_lossy(u.name_bytes().unwrap_or_default()).into_owned();
        let (a, z) = match (l.get().target(), u.get().target()) {
            (Some(a), Some(z)) => self.r.graph_ahead_behind(a, z).unwrap_or_default(),
            _ => (0, 0),
        };
        (up, a, z)
    }

    fn state(&self) -> &'static str {
        match self.r.state() {
            RepositoryState::Clean => "",
            RepositoryState::Merge => "merge",
            RepositoryState::Revert | RepositoryState::RevertSequence => "revert",
            RepositoryState::CherryPick | RepositoryState::CherryPickSequence => "pick",
            RepositoryState::Rebase | RepositoryState::RebaseInteractive | RepositoryState::RebaseMerge => "rebase",
            RepositoryState::Bisect => "bisect",
            _ => "other",
        }
    }

    fn stashes(&mut self) -> Vec<(String, Oid)> {
        let mut l = Vec::new();
        let _ = self.r.stash_foreach(|_, m, id| {
            l.push((String::from_utf8_lossy(m.as_ref()).into_owned(), *id));
            true
        });
        l
    }

    fn about(&mut self) -> Res<Rows> {
        let branch = self.branch();
        let id = self.head().map_or(String::new(), |c| c.id().to_string());
        let (up, ahead, behind) = self.follows(&branch);
        let config = self.r.config()?.snapshot()?;
        let of = |k: &str| config.get_bytes(k).map(<[u8]>::to_vec).unwrap_or_default();
        let remotes = self.r.remotes()?.len();
        let stashes = self.stashes().len();
        Ok(vec![vec![self.root.as_os_str().to_string_lossy().trim_end_matches(['/', '\\']).as_bytes().to_vec(), b(branch), b(id), b(up), b(ahead), b(behind), b(self.state()), of("user.name"), of("user.email"), b(stashes), b(remotes)]])
    }

    fn status(&self) -> Res<Rows> {
        let mut o = StatusOptions::new();
        o.include_untracked(true).recurse_untracked_dirs(false).renames_head_to_index(true).renames_index_to_workdir(true).exclude_submodules(false);
        let mut groups: [Rows; 4] = Default::default();
        for e in self.r.statuses(Some(&mut o))?.iter() {
            let s = e.status();
            let now = |d: &git2::DiffDelta| d.new_file().path_bytes().or(d.old_file().path_bytes()).unwrap_or_default().to_vec();
            let old = |d: &git2::DiffDelta| if d.status() == Delta::Renamed { d.old_file().path_bytes().unwrap_or_default().to_vec() } else { Vec::new() };
            if s.contains(Status::CONFLICTED) {
                groups[0].push(vec![b("c"), b("U"), e.path_bytes().to_vec(), Vec::new()]);
                continue;
            }
            if let Some(d) = e.head_to_index() {
                groups[1].push(vec![b("s"), b(letter(d.status())), now(&d), old(&d)])
            }
            if let Some(d) = e.index_to_workdir() {
                if s.contains(Status::WT_NEW) {
                    groups[3].push(vec![b("n"), b("A"), now(&d), Vec::new()])
                } else {
                    groups[2].push(vec![b("w"), b(letter(d.status())), now(&d), old(&d)])
                }
            }
        }
        Ok(groups.into_iter().flatten().collect())
    }

    fn stage(&self, paths: &[String]) -> Res<()> {
        if self.has_filter() {
            let mut a = vec!["add", "-A", "--"];
            a.extend(paths.iter().map(|p| &**p));
            if paths.is_empty() {
                a.push(".")
            }
            return self.outside(&a, b"").map(drop);
        }
        let mut i = self.r.index()?;
        if paths.is_empty() {
            i.add_all(["*"], git2::IndexAddOption::DEFAULT, None)?;
            i.update_all(["*"], None)?
        }
        for p in paths {
            let p = plain(p);
            let at = self.root.join(&p);
            match std::fs::symlink_metadata(&at) {
                Ok(m) if m.is_dir() && Repository::open(&at).is_err() => i.add_all([format!("{p}/*")], git2::IndexAddOption::DEFAULT, None)?,
                Ok(_) => i.add_path(Path::new(&p))?,
                Err(_) => {
                    let _ = i.conflict_remove(Path::new(&p));
                    i.remove_all([&p], None)?
                }
            }
        }
        i.write()?;
        Ok(())
    }

    fn unstage(&self, paths: &[String]) -> Res<()> {
        let paths: Vec<String> = if paths.is_empty() { vec!["*".into()] } else { paths.iter().map(|p| plain(p)).collect() };
        match self.head() {
            Some(c) => self.r.reset_default(Some(c.as_object()), paths)?,
            None => {
                let mut i = self.r.index()?;
                i.remove_all(paths, None)?;
                i.write()?
            }
        }
        Ok(())
    }

    /// The text that is to be committed, whatever the file has
    fn put(&self, p: &str, text: &[u8]) -> Res<()> {
        let mut i = self.r.index()?;
        let old = i.get_path(Path::new(p), 0);
        // the repository has the ends of lines that its settings want
        let mut e = match old {
            Some(e) => e,
            None => {
                let i32_ = git2::IndexTime::new(0, 0);
                git2::IndexEntry { ctime: i32_, mtime: i32_, dev: 0, ino: 0, mode: 0o100644, uid: 0, gid: 0, file_size: 0, id: Oid::ZERO_SHA1, flags: 0, flags_extended: 0, path: p.as_bytes().to_vec() }
            }
        };
        e.id = self.r.blob(text)?;
        e.file_size = text.len() as u32;
        // git looks at the file again, as it is another one
        e.mtime = git2::IndexTime::new(0, 0);
        i.add(&e)?;
        i.write()?;
        Ok(())
    }

    fn discard(&self, paths: &[String]) -> Res<Rows> {
        let mut rows = Vec::new();
        let mut c = CheckoutBuilder::new();
        c.force().disable_pathspec_match(true).update_index(false);
        for p in paths {
            let p = plain(p);
            let at = self.root.join(&p);
            // a file that is lost forever by one key would be cruel
            let was = if at.is_file() { self.r.odb()?.write(ObjectType::Blob, &std::fs::read(&at)?)?.to_string() } else { String::new() };
            rows.push(vec![b(&p), b(was)]);
            let _ = c.path(&p);
        }
        if paths.is_empty() {
            return Ok(rows);
        }
        if self.has_filter() {
            let mut a = vec!["checkout", "--"];
            a.extend(paths.iter().map(|p| &**p));
            self.outside(&a, b"")?;
        } else {
            self.r.checkout_index(None, Some(&mut c))?
        }
        Ok(rows)
    }

    fn restore(&self, p: &str, id: &str) -> Res<()> {
        let at = self.root.join(p);
        if id.is_empty() {
            return Ok(std::fs::remove_file(at)?);
        }
        let blob = self.r.find_blob(Oid::from_str(id)?)?;
        Ok(std::fs::write(at, blob.content())?)
    }

    fn side(&self, ours: bool, paths: &[String]) -> Res<()> {
        for p in paths {
            let stage = if ours { 2 } else { 3 };
            let at = self.root.join(p);
            match self.r.index()?.get_path(Path::new(p), stage) {
                Some(e) => std::fs::write(&at, self.r.find_blob(e.id)?.content())?,
                // that side has deleted it
                None => std::fs::remove_file(&at)?,
            }
        }
        self.stage(paths)
    }

    fn commit(&self, text: &str, amend: bool) -> Res<Rows> {
        let text = git2::message_prettify(text, None)?;
        if text.trim().is_empty() {
            return no("notext", "");
        }
        let mut i = self.r.index()?;
        if i.has_conflicts() {
            return no("conflicts", "");
        }
        if self.yes("commit.gpgsign") || self.has_hook(&["pre-commit", "commit-msg", "prepare-commit-msg", "post-commit"]) {
            let mut a = vec!["commit", "-q", "-F", "-"];
            if amend {
                a.push("--amend")
            }
            self.outside(&a, text.as_bytes())?;
            return Ok(vec![vec![b(self.head().map_or(String::new(), |c| c.id().to_string()))]]);
        }
        let me = match self.r.signature() {
            Ok(s) => s,
            Err(_) => return no("nobody", ""),
        };
        let tree = self.r.find_tree(i.write_tree()?)?;
        let head = self.head();
        let id = if amend {
            let Some(c) = head else { return no("missing", "") };
            c.amend(Some("HEAD"), None, Some(&me), None, Some(&text), Some(&tree))?
        } else {
            let mut parents = Vec::new();
            if let Some(h) = head {
                // a merge may well change nothing
                if h.tree_id() == tree.id() && self.r.state() == RepositoryState::Clean {
                    return no("nothing", "");
                }
                parents.push(h)
            } else if tree.is_empty() {
                return no("nothing", "");
            }
            let heads = std::fs::read_to_string(self.r.path().join("MERGE_HEAD")).unwrap_or_default();
            for l in heads.lines() {
                parents.push(self.r.find_commit(Oid::from_str(l.trim())?)?)
            }
            self.r.commit(Some("HEAD"), &me, &me, &text, &tree, &parents.iter().collect::<Vec<_>>())?
        };
        self.r.cleanup_state()?;
        i.write()?;
        Ok(vec![vec![b(id)]])
    }

    fn who(&self, name: &str, mail: &str) -> Res<()> {
        let mut c = git2::Config::open_default()?;
        // the file of the user, which may not be there yet
        let at = git2::Config::find_global().unwrap_or_else(|_| std::env::home_dir().unwrap_or_default().join(".gitconfig"));
        if !at.exists() {
            std::fs::write(&at, "")?
        }
        c.add_file(&at, git2::ConfigLevel::App, true)?;
        let mut c = c.open_level(git2::ConfigLevel::App)?;
        c.set_str("user.name", name)?;
        c.set_str("user.email", mail)?;
        Ok(())
    }

    /// Names that people give to commits
    fn names(&self) -> Res<HashMap<Oid, Vec<String>>> {
        let mut m: HashMap<Oid, Vec<String>> = HashMap::new();
        for r in self.r.references()?.flatten() {
            let n = String::from_utf8_lossy(r.name_bytes()).into_owned();
            let Some(short) = n.strip_prefix("refs/heads/").or_else(|| n.strip_prefix("refs/remotes/").filter(|n| !n.ends_with("/HEAD"))).map(str::to_string).or_else(|| n.strip_prefix("refs/tags/").map(|t| format!("#{t}"))) else { continue };
            if let Ok(c) = r.peel_to_commit() {
                m.entry(c.id()).or_default().push(short)
            }
        }
        Ok(m)
    }

    fn log(&self, skip: usize, most: usize, from: &str, p: &str, text: &str) -> Res<Rows> {
        let mut w = self.r.revwalk()?;
        w.set_sorting(git2::Sort::TOPOLOGICAL | git2::Sort::TIME)?;
        match from {
            "" => {
                if self.head().is_none() {
                    return Ok(Vec::new());
                }
                w.push_head()?
            }
            "*" => w.push_glob("refs/*")?,
            f => w.push(self.r.revparse_single(f)?.peel_to_commit()?.id())?,
        }
        let names = self.names()?;
        let text = text.to_lowercase();
        // with a file or words there are gaps, and lines between what is left would say nothing
        let lines = p.is_empty() && text.is_empty();
        let mut lanes: Vec<Option<Oid>> = Vec::new();
        let mut rows = Vec::new();
        let mut n = 0;
        for id in w {
            if stopped() {
                return no("stopped", "");
            }
            let c = self.r.find_commit(id?)?;
            if !p.is_empty() && !self.touches(&c, Path::new(p))? {
                continue;
            }
            let who = c.author();
            if !text.is_empty() && !c.id().to_string().starts_with(&text) && ![c.message_bytes(), who.name_bytes(), who.email_bytes()].iter().any(|s| String::from_utf8_lossy(s).to_lowercase().contains(&text)) {
                continue;
            }
            let (mut col, mut ways) = (0, Vec::new());
            if lines {
                col = lanes.iter().position(|l| *l == Some(c.id())).unwrap_or_else(|| {
                    let i = lanes.iter().position(Option::is_none).unwrap_or(lanes.len());
                    if i == lanes.len() {
                        lanes.push(None)
                    }
                    i
                });
                let before = lanes.clone();
                for l in lanes.iter_mut().filter(|l| **l == Some(c.id())) {
                    *l = None
                }
                let mut to = Vec::new();
                for (k, parent) in c.parent_ids().enumerate() {
                    let i = match lanes.iter().position(|l| *l == Some(parent)) {
                        // the line at the left goes straight on, and the other one comes to it
                        Some(i) if k > 0 || i < col => i,
                        _ => {
                            let i = if k == 0 && lanes[col].is_none() { col } else { lanes.iter().position(Option::is_none).unwrap_or(lanes.len()) };
                            if i == lanes.len() {
                                lanes.push(None)
                            }
                            lanes[i] = Some(parent);
                            i
                        }
                    };
                    to.push(i)
                }
                // from here down to the next row
                for (i, l) in before.iter().enumerate() {
                    if l.is_some() && *l != Some(c.id()) {
                        ways.push(format!("{i}>{i}"))
                    }
                    // and what ends here comes from above
                    if *l == Some(c.id()) && i != col {
                        ways.push(format!("{i}<{col}"))
                    }
                }
                ways.extend(to.iter().map(|i| format!("{col}>{i}")));
                while lanes.last().is_some_and(Option::is_none) {
                    lanes.pop();
                }
            }
            n += 1;
            if n <= skip {
                continue;
            }
            rows.push(vec![b(c.id()), b(c.time().seconds()), who.name_bytes().to_vec(), first_line(c.message_bytes()), b(names.get(&c.id()).map_or(String::new(), |n| n.join(" "))), b(col), b(ways.join(",")), b(c.parent_count())]);
            if rows.len() >= most {
                break;
            }
        }
        Ok(rows)
    }

    /// Whether a commit has changed this file or folder
    fn touches(&self, c: &git2::Commit, p: &Path) -> Res<bool> {
        let of = |c: &git2::Commit| c.tree().ok().and_then(|t| t.get_path(p).ok()).map(|e| (e.id(), e.filemode()));
        let here = of(c);
        if c.parent_count() == 0 {
            return Ok(here.is_some());
        }
        // a merge that took one side as it was has changed nothing
        Ok(c.parents().all(|q| of(&q) != here))
    }

    fn show(&self, id: &str) -> Res<Rows> {
        let c = self.r.revparse_single(id)?.peel_to_commit()?;
        let who = c.author();
        let mut rows = vec![vec![b(c.id()), b(c.parent_ids().map(|i| i.to_string()).collect::<Vec<_>>().join(" ")), who.name_bytes().to_vec(), who.email_bytes().to_vec(), b(who.when().seconds()), c.message_bytes().trim_ascii().to_vec()]];
        let old = c.parents().next().map(|p| p.tree()).transpose()?;
        let mut d = self.r.diff_tree_to_tree(old.as_ref(), Some(&c.tree()?), None)?;
        d.find_similar(Some(DiffFindOptions::new().renames(true)))?;
        for i in 0..d.deltas().len() {
            if stopped() {
                return no("stopped", "");
            }
            let Some(x) = d.get_delta(i) else { continue };
            // counting the lines of very many files takes long
            let (_, plus, minus) = if i < 300 { git2::Patch::from_diff(&d, i)?.map(|p| p.line_stats()).transpose()?.unwrap_or_default() } else { (0, 0, 0) };
            let now = x.new_file().path_bytes().or(x.old_file().path_bytes()).unwrap_or_default().to_vec();
            let was = if x.status() == Delta::Renamed { x.old_file().path_bytes().unwrap_or_default().to_vec() } else { Vec::new() };
            rows.push(vec![b(letter(x.status())), now, was, b(plus), b(minus)])
        }
        Ok(rows)
    }

    fn text(&self, rev: &str, p: &str) -> Res<Vec<u8>> {
        let stage = match rev {
            "index" => Some(0),
            "ours" => Some(2),
            "theirs" => Some(3),
            _ => None,
        };
        let id = match stage {
            Some(s) => self.r.index()?.get_path(Path::new(p), s).map(|e| e.id),
            None => {
                let c = match self.r.revparse_single(rev) {
                    Ok(o) => o.peel_to_commit()?,
                    // before the first commit there is nothing
                    Err(_) if rev == "HEAD" || rev.ends_with('^') => return Ok(Vec::new()),
                    Err(e) => return Err(e.into()),
                };
                c.tree()?.get_path(Path::new(p)).ok().map(|e| e.id())
            }
        };
        let Some(id) = id else { return Ok(Vec::new()) };
        match self.r.find_blob(id) {
            Ok(x) => Ok(x.content().to_vec()),
            // a repository in this one
            Err(_) => Ok(b(format!("{id}\n"))),
        }
    }

    fn branches(&mut self) -> Res<Rows> {
        let mut l: Vec<(i64, Vec<Vec<u8>>)> = Vec::new();
        let (mut far, mut tags, mut away) = (Vec::new(), Vec::new(), Vec::new());
        let here = self.branch();
        for x in self.r.branches(None)?.flatten() {
            let name = String::from_utf8_lossy(x.0.name_bytes()?).into_owned();
            let Ok(c) = x.0.get().peel_to_commit() else { continue };
            let is = x.1 == BranchType::Local && name == here && !self.r.head_detached().unwrap_or(false);
            let time = c.time().seconds();
            let mut row = vec![b(if x.1 == BranchType::Local { "l" } else { "r" }), b(&name), b(c.id()), b(time), first_line(c.message_bytes()), b(is as u8)];
            if x.1 == BranchType::Local {
                let (u, a, z) = self.follows(&name);
                row.extend([b(u), b(a), b(z)]);
                l.push((if is { i64::MAX } else { time }, row))
            } else if !name.ends_with("/HEAD") {
                row.extend([b(""), b(0), b(0)]);
                far.push((time, row))
            }
        }
        for n in self.r.tag_names(None)?.iter_bytes() {
            let name = String::from_utf8_lossy(n).into_owned();
            let Ok(c) = self.r.find_reference(&format!("refs/tags/{name}")).and_then(|r| r.peel_to_commit()) else { continue };
            tags.push((c.time().seconds(), vec![b("t"), b(&name), b(c.id()), b(c.time().seconds()), first_line(c.message_bytes()), b(0), b(""), b(0), b(0)]))
        }
        for (i, (text, id)) in self.stashes().into_iter().enumerate() {
            let time = self.r.find_commit(id)?.time().seconds();
            away.push((-(i as i64), vec![b("s"), b(i), b(id), b(time), b(text), b(0), b(""), b(0), b(0)]))
        }
        let mut rows = Vec::new();
        for g in [&mut l, &mut away, &mut far, &mut tags] {
            g.sort_by_key(|x| std::cmp::Reverse(x.0));
            rows.extend(g.drain(..).map(|x| x.1))
        }
        Ok(rows)
    }

    fn switch(&self, name: &str) -> Res<()> {
        if self.r.state() != RepositoryState::Clean {
            return no("busy", self.state());
        }
        let mut to = name.to_string();
        if self.r.find_branch(name, BranchType::Local).is_err()
            && let Ok(far) = self.r.find_branch(name, BranchType::Remote)
        {
            // one of the server gets a branch here that follows it
            let short = name.split_once('/').map_or(name, |n| n.1);
            if self.r.find_branch(short, BranchType::Local).is_err() {
                self.r.branch(short, &far.get().peel_to_commit()?, false)?.set_upstream(Some(name))?
            }
            to = short.to_string()
        }
        if self.has_filter() || self.has_hook(&["post-checkout"]) {
            return self.outside(&["checkout", "-q", &to, "--"], b"").map(drop);
        }
        let o = self.r.revparse_single(&to)?.peel_to_commit()?;
        self.r.checkout_tree(o.as_object(), Some(CheckoutBuilder::new().safe()))?;
        match self.r.find_branch(&to, BranchType::Local) {
            Ok(x) => self.r.set_head_bytes(x.get().name_bytes())?,
            Err(_) => self.r.set_head_detached(o.id())?,
        }
        Ok(())
    }

    fn drop_(&mut self, kind: &str, name: &str, anyway: bool) -> Res<()> {
        match kind {
            "l" => {
                let mut x = self.r.find_branch(name, BranchType::Local)?;
                if !anyway {
                    // what is nowhere else would be lost
                    let id = x.get().peel_to_commit()?.id();
                    let me = x.get().name_bytes().to_vec();
                    let mut there = false;
                    for r in self.r.references()?.flatten() {
                        if r.name_bytes() == me || r.name_bytes() == b"refs/stash" {
                            continue;
                        }
                        if let Ok(c) = r.peel_to_commit()
                            && (c.id() == id || self.r.graph_descendant_of(c.id(), id).unwrap_or(false))
                        {
                            there = true;
                            break;
                        }
                    }
                    if !there {
                        return no("unmerged", name);
                    }
                }
                x.delete()?
            }
            "t" => self.r.tag_delete(name)?,
            "s" => self.r.stash_drop(name.parse().unwrap_or(usize::MAX))?,
            _ => return no("failed", kind),
        }
        Ok(())
    }

    fn merge(&self, name: &str) -> Res<Rows> {
        let c = self.r.reference_to_annotated_commit(&self.r.resolve_reference_from_short_name(name)?)?;
        self.merge_with(&c, name)
    }

    fn merge_with(&self, c: &git2::AnnotatedCommit, name: &str) -> Res<Rows> {
        let said = |w: &str| Ok(vec![vec![b(w)]]);
        if self.r.state() != RepositoryState::Clean {
            return no("busy", self.state());
        }
        let (a, prefer) = self.r.merge_analysis(&[c])?;
        if a.is_up_to_date() {
            return said("same");
        }
        if self.has_filter() || self.has_hook(&["pre-merge-commit", "post-merge"]) {
            return match self.outside(&["merge", "--no-edit", &c.id().to_string()], b"") {
                Ok(_) => said("merged"),
                Err(_) if self.r.index()?.read(true).is_ok() && self.r.index()?.has_conflicts() => said("conflicts"),
                Err(e) => Err(e),
            };
        }
        if a.is_fast_forward() && !prefer.is_no_fast_forward() || a.is_unborn() {
            let to = self.r.find_commit(c.id())?;
            self.r.checkout_tree(to.as_object(), Some(CheckoutBuilder::new().safe()))?;
            match self.r.head() {
                Ok(mut h) => {
                    h.set_target(c.id(), &format!("merge {name}: Fast-forward"))?;
                }
                Err(_) => {
                    self.r.reference(&format!("refs/heads/{}", self.branch()), c.id(), true, "merge")?;
                }
            }
            return said("forward");
        }
        let Ok(me) = self.r.signature() else { return no("nobody", "") };
        self.r.merge(&[c], Some(MergeOptions::new().find_renames(true)), Some(CheckoutBuilder::new().safe().allow_conflicts(true)))?;
        let mut i = self.r.index()?;
        if i.has_conflicts() {
            return said("conflicts");
        }
        let tree = self.r.find_tree(i.write_tree()?)?;
        let head = self.head().unwrap();
        self.r.commit(Some("HEAD"), &me, &me, &format!("Merge '{name}' into {}", self.branch()), &tree, &[&head, &self.r.find_commit(c.id())?])?;
        self.r.cleanup_state()?;
        said("merged")
    }

    /// A commit once more, or the opposite of it
    fn again(&self, id: &str, back: bool) -> Res<Rows> {
        if self.r.state() != RepositoryState::Clean {
            return no("busy", self.state());
        }
        let c = self.r.revparse_single(id)?.peel_to_commit()?;
        if c.parent_count() > 1 {
            return no("ismerge", "");
        }
        let Ok(me) = self.r.signature() else { return no("nobody", "") };
        let mut check = CheckoutBuilder::new();
        check.safe().allow_conflicts(true);
        let text = String::from_utf8_lossy(c.message_bytes()).into_owned();
        let text = if back {
            self.r.revert(&c, Some(git2::RevertOptions::new().checkout_builder(check)))?;
            format!("Revert \"{}\"\n\nThis reverts commit {}.\n", text.lines().next().unwrap_or(""), c.id())
        } else {
            self.r.cherrypick(&c, Some(git2::CherrypickOptions::new().checkout_builder(check)))?;
            text
        };
        let mut i = self.r.index()?;
        if i.has_conflicts() {
            let _ = std::fs::write(self.r.path().join("MERGE_MSG"), text);
            return Ok(vec![vec![b("conflicts")]]);
        }
        let tree = self.r.find_tree(i.write_tree()?)?;
        let head = self.head().unwrap();
        if tree.id() == head.tree_id() {
            self.r.cleanup_state()?;
            return Ok(vec![vec![b("same")]]);
        }
        let author = c.author();
        self.r.commit(Some("HEAD"), if back { &me } else { &author }, &me, &text, &tree, &[&head])?;
        self.r.cleanup_state()?;
        Ok(vec![vec![b("merged")]])
    }

    /// As it was before a merge. What was changed in other files stays
    fn abort(&self) -> Res<()> {
        if self.r.state() == RepositoryState::Clean {
            return Ok(());
        }
        let Some(head) = self.head() else { return no("missing", "") };
        if matches!(self.r.state(), RepositoryState::Rebase | RepositoryState::RebaseInteractive | RepositoryState::RebaseMerge) {
            return self.outside(&["rebase", "--abort"], b"").map(drop);
        }
        let i = self.r.index()?;
        let mut c = CheckoutBuilder::new();
        c.force().disable_pathspec_match(true).remove_untracked(true);
        let mut n = 0;
        let d = self.r.diff_tree_to_index(Some(&head.tree()?), Some(&i), None)?;
        for p in d.deltas().flat_map(|x| [x.new_file().path_bytes().map(<[u8]>::to_vec), x.old_file().path_bytes().map(<[u8]>::to_vec)]).flatten().collect::<HashSet<_>>() {
            let _ = c.path(path(&p));
            n += 1
        }
        if n > 0 {
            self.r.checkout_tree(head.as_object(), Some(&mut c))?
        }
        self.r.reset(head.as_object(), git2::ResetType::Mixed, None)?;
        Ok(self.r.cleanup_state()?)
    }

    fn stash(&mut self, text: &str) -> Res<()> {
        let Ok(me) = self.r.signature().map(|s| s.to_owned()) else { return no("nobody", "") };
        match self.r.stash_save2(&me, Some(text).filter(|t| !t.is_empty()), Some(git2::StashFlags::INCLUDE_UNTRACKED)) {
            Ok(_) => Ok(()),
            Err(e) if e.code() == ErrorCode::NotFound => no("nothing", ""),
            Err(e) => Err(e.into()),
        }
    }

    fn unstash(&mut self, n: usize) -> Res<()> {
        let mut o = git2::StashApplyOptions::new();
        o.checkout_options(CheckoutBuilder::new());
        Ok(self.r.stash_pop(n, Some(&mut o))?)
    }

    // ---- with others

    /// The remote of a branch, or the only one, or origin
    fn remote_of(&self, branch: &str) -> Res<String> {
        if let Ok(x) = self.r.branch_upstream_remote(&format!("refs/heads/{branch}")) {
            return Ok(String::from_utf8_lossy(&x).into_owned());
        }
        let l = self.r.remotes()?;
        let l: Vec<String> = l.iter_bytes().map(|n| String::from_utf8_lossy(n).into_owned()).collect();
        match l.iter().find(|n| *n == "origin").or(l.first()) {
            Some(n) => Ok(n.clone()),
            None => no("noremote", ""),
        }
    }

    fn fetch(&self) -> Res<()> {
        let mut r = self.r.find_remote(&self.remote_of(&self.branch())?)?;
        let refused = Mutex::default();
        let mut o = git2::FetchOptions::new();
        o.remote_callbacks(callbacks(&refused));
        begin(0, 0);
        r.fetch::<&str>(&[], Some(&mut o), None)?;
        Ok(())
    }

    fn pull(&self) -> Res<Rows> {
        self.fetch()?;
        let (up, _, _) = self.follows(&self.branch());
        if up.is_empty() {
            return no("noupstream", self.branch());
        }
        let u = self.r.find_branch(&up, BranchType::Remote)?;
        let c = self.r.reference_to_annotated_commit(u.get())?;
        if self.yes("pull.rebase") && self.follows(&self.branch()).1 > 0 && self.follows(&self.branch()).2 > 0 {
            self.outside(&["rebase", &c.id().to_string()], b"")?;
            return Ok(vec![vec![b("merged")]]);
        }
        self.merge_with(&c, &up)
    }

    fn push(&self) -> Res<Rows> {
        let branch = self.branch();
        if branch.is_empty() || self.r.head_detached().unwrap_or(false) {
            return no("nobranch", "");
        }
        if self.head().is_none() {
            return no("nothing", "");
        }
        let name = self.remote_of(&branch)?;
        if self.has_hook(&["pre-push"]) {
            self.outside(&["push", "-u", &name, &branch], b"")?;
            return Ok(vec![vec![b(name)]]);
        }
        // where it goes to may have another name there
        let to = self.r.branch_upstream_merge(&format!("refs/heads/{branch}")).map(|m| String::from_utf8_lossy(&m).into_owned()).unwrap_or(format!("refs/heads/{branch}"));
        let mut r = self.r.find_remote(&name)?;
        let refused = Mutex::new(String::new());
        let mut o = git2::PushOptions::new();
        o.remote_callbacks(callbacks(&refused));
        begin(0, 0);
        r.push(&[format!("refs/heads/{branch}:{to}")], Some(&mut o))?;
        drop(o);
        let refused = refused.into_inner().unwrap();
        if !refused.is_empty() {
            return no(if refused.contains("fast-forward") || refused.contains("fetch first") { "behind" } else { "refused" }, refused);
        }
        let short = to.trim_start_matches("refs/heads/");
        let mut l = self.r.find_branch(&branch, BranchType::Local)?;
        if l.upstream().is_err() {
            let _ = l.set_upstream(Some(&format!("{name}/{short}")));
        }
        Ok(vec![vec![b(name)]])
    }

    fn blame(&self, p: &str) -> Res<Rows> {
        let full = self.r.blame_file(Path::new(p), Some(git2::BlameOptions::new().use_mailmap(true)))?;
        // the lines as they are now, also those that are not committed
        let now = std::fs::read(self.root.join(p)).unwrap_or_default();
        let x = full.blame_buffer(&now)?;
        let mut rows = Vec::new();
        for h in x.iter() {
            let id = h.final_commit_id();
            let (mut name, mut time, mut subject) = (Vec::new(), 0, Vec::new());
            if !id.is_zero()
                && let Ok(c) = self.r.find_commit(id)
            {
                name = c.author().name_bytes().to_vec();
                time = c.author().when().seconds();
                subject = first_line(c.message_bytes())
            }
            rows.push(vec![b(h.final_start_line()), b(h.lines_in_hunk()), b(if id.is_zero() { String::new() } else { id.to_string() }), name, b(time), subject])
        }
        Ok(rows)
    }

    fn answer(&mut self, words: &[Vec<u8>]) -> Res<Vec<u8>> {
        let w = all(words);
        let t = |i: usize| w.get(i).map_or("", |s| &**s);
        let n = |i: usize| t(i).parse::<usize>().unwrap_or(0);
        let rows = match t(0) {
            "about" => self.about()?,
            "status" => self.status()?,
            "stage" => self.stage(&w[1..]).map(|_| Vec::new())?,
            "unstage" => self.unstage(&w[1..]).map(|_| Vec::new())?,
            "put" => self.put(t(1), words.get(2).map_or(&[], |x| x)).map(|_| Vec::new())?,
            "discard" => self.discard(&w[1..])?,
            "restore" => self.restore(t(1), t(2)).map(|_| Vec::new())?,
            "side" if w.len() > 2 => self.side(t(1) == "ours", &w[2..]).map(|_| Vec::new())?,
            "commit" => self.commit(t(1), t(2) == "amend")?,
            "who" => self.who(t(1), t(2)).map(|_| Vec::new())?,
            "log" => self.log(n(1), n(2).max(1), t(3), t(4), t(5))?,
            "show" => self.show(t(1))?,
            "text" => return self.text(t(1), t(2)),
            "branches" => self.branches()?,
            "switch" => self.switch(t(1)).map(|_| Vec::new())?,
            "branch" => {
                let from = if t(2).is_empty() { "HEAD" } else { t(2) };
                if !git2::Branch::name_is_valid(t(1))? {
                    return no("name", t(1));
                }
                self.r.branch(t(1), &self.r.revparse_single(from)?.peel_to_commit()?, false)?;
                Vec::new()
            }
            "tag" => {
                let to = self.r.revparse_single(if t(2).is_empty() { "HEAD" } else { t(2) })?;
                self.r.tag_lightweight(t(1), &to, false)?;
                Vec::new()
            }
            "rename" => {
                if !git2::Branch::name_is_valid(t(2))? {
                    return no("name", t(2));
                }
                self.r.find_branch(t(1), BranchType::Local)?.rename(t(2), false)?;
                Vec::new()
            }
            "drop" => self.drop_(t(1), t(2), t(3) == "anyway").map(|_| Vec::new())?,
            "merge" => self.merge(t(1))?,
            "pick" => self.again(t(1), false)?,
            "revert" => self.again(t(1), true)?,
            "abort" => self.abort().map(|_| Vec::new())?,
            "stash" => self.stash(t(1)).map(|_| Vec::new())?,
            "unstash" => self.unstash(n(1)).map(|_| Vec::new())?,
            "fetch" => self.fetch().map(|_| Vec::new())?,
            "pull" => self.pull()?,
            "push" => self.push()?,
            "remote" => {
                if self.r.find_remote(t(1)).is_ok() { self.r.remote_set_url(t(1), t(2))? } else { self.r.remote(t(1), t(2)).map(drop)? }
                Vec::new()
            }
            "blame" => self.blame(t(1))?,
            x => return no("failed", x),
        };
        Ok(table(rows))
    }
}

pub fn main(args: &[String]) -> i32 {
    let Some(at) = args.first().map(PathBuf::from) else {
        eprintln!("dn --tool git FOLDER");
        return 2;
    };
    let mut git: Option<Git> = None;
    crate::places::serve(&mut |words| {
        *WHY.lock().unwrap() = None;
        match words.first().map(|w| &**w) {
            Some(b"init") => {
                Repository::init(&at)?;
                git = None
            }
            Some(b"clone") => {
                doors();
                let url = String::from_utf8_lossy(words.get(1).map_or(&[], |w| w)).into_owned();
                // libgit2 would use what is there
                if std::fs::read_dir(&at).is_ok_and(|mut d| d.next().is_some()) {
                    return no("exists", at.display());
                }
                let refused = Mutex::default();
                let mut o = git2::FetchOptions::new();
                o.remote_callbacks(callbacks(&refused));
                begin(0, 0);
                git2::build::RepoBuilder::new().fetch_options(o).clone(&url, &at)?;
                git = None;
                return Ok(Vec::new());
            }
            _ => {}
        }
        if git.is_none() {
            git = Some(Git::open(&at)?)
        }
        let g = git.as_mut().unwrap();
        if words.first().is_some_and(|w| w == b"init") {
            return Ok(Vec::new());
        }
        // another program may have changed it
        let _ = g.r.index().and_then(|mut i| i.read(false));
        g.answer(words)
    })
}
