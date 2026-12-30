//! Other places a panel can show: what is inside an archive, and the folders of other computers. dn starts itself
//! again for each of them, as `dn --tool places`, and talks to it over its input and output.
//!
//! A request is a line of words with tabs between them, where %09, %0A, %0D and %25 stand for what cannot be in one.
//! While it is worked on there can be lines `at DONE TOTAL FILE FILES NAME`, and `ask KIND TEXT`, which waits for
//! `answer TEXT`. It ends with `ok N` and N bytes, or with `no CODE TEXT`. The line `stop` gives up what is going on.

use std::io::{self, BufRead, Write};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, channel};
use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use crate::archive::Archive;
use crate::far::Far;

/// Why something was not done. dn knows the codes and says them in the language of the user.
#[derive(Debug)]
pub struct No {
    pub code: &'static str,
    pub text: String,
}
pub type Res<T> = Result<T, No>;

pub fn no<T>(code: &'static str, text: impl ToString) -> Res<T> {
    Err(No { code, text: text.to_string() })
}

impl From<io::Error> for No {
    fn from(e: io::Error) -> No {
        let code = match e.kind() {
            io::ErrorKind::StorageFull | io::ErrorKind::QuotaExceeded => "full",
            io::ErrorKind::PermissionDenied => "denied",
            io::ErrorKind::NotFound => "missing",
            io::ErrorKind::AlreadyExists => "exists",
            io::ErrorKind::UnexpectedEof | io::ErrorKind::InvalidData => "damaged",
            _ => "failed",
        };
        No { code, text: e.to_string() }
    }
}

static STOP: AtomicBool = AtomicBool::new(false);
static LINES: OnceLock<Mutex<Receiver<Vec<u8>>>> = OnceLock::new();

pub fn stopped() -> bool {
    STOP.load(Ordering::Relaxed)
}

fn hold<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

pub fn pack(into: &mut Vec<u8>, s: &[u8]) {
    for &c in s {
        match c {
            b'\t' | b'\n' | b'\r' | b'%' => {
                let _ = write!(into, "%{c:02X}");
            }
            _ => into.push(c),
        }
    }
}

fn unpack(s: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(s.len());
    let mut i = 0;
    while i < s.len() {
        let hex = (s[i] == b'%').then(|| s.get(i + 1..i + 3)).flatten().and_then(|h| std::str::from_utf8(h).ok());
        match hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
            Some(c) => {
                out.push(c);
                i += 3
            }
            None => {
                out.push(s[i]);
                i += 1
            }
        }
    }
    out
}

fn say(words: &[&[u8]], body: &[u8]) {
    let mut line = Vec::new();
    for (i, w) in words.iter().enumerate() {
        if i > 0 {
            line.push(b'\t')
        }
        pack(&mut line, w)
    }
    line.push(b'\n');
    line.extend(body);
    let mut out = io::stdout().lock();
    // nobody is left to talk to
    if out.write_all(&line).and_then(|_| out.flush()).is_err() {
        STOP.store(true, Ordering::Relaxed)
    }
}

/// The next line that is not `stop`, or None when the talk is over or was stopped
fn line(even_when_stopped: bool) -> Option<Vec<u8>> {
    let from = hold(LINES.get()?);
    loop {
        match from.recv_timeout(Duration::from_millis(100)) {
            Ok(l) => return Some(l),
            Err(RecvTimeoutError::Disconnected) => return None,
            Err(RecvTimeoutError::Timeout) if stopped() && !even_when_stopped => return None,
            Err(RecvTimeoutError::Timeout) => {}
        }
    }
}

/// Asks the one who sits before dn
pub fn ask(kind: &str, text: &str) -> Res<String> {
    say(&[b"ask", kind.as_bytes(), text.as_bytes()], b"");
    match line(false) {
        Some(l) => match l.split(|&c| c == b'\t').collect::<Vec<_>>()[..] {
            [b"answer", what] => Ok(String::from_utf8_lossy(&unpack(what)).into_owned()),
            _ => no("stopped", ""),
        },
        None => no("stopped", ""),
    }
}

struct Meter {
    done: u64,
    total: u64,
    file: u64,
    files: u64,
    name: String,
    said: Option<Instant>,
}
static METER: Mutex<Meter> = Mutex::new(Meter { done: 0, total: 0, file: 0, files: 0, name: String::new(), said: None });

/// What is to be done, in bytes and files
pub fn begin(total: u64, files: u64) {
    *hold(&METER) = Meter { done: 0, total, file: 0, files, name: String::new(), said: None };
}

pub fn begin_file(name: &str) {
    let mut m = hold(&METER);
    m.file += 1;
    m.name = name.into();
}

/// So many bytes more. An error when it was stopped.
pub fn step(bytes: u64) -> io::Result<()> {
    let mut m = hold(&METER);
    m.done += bytes;
    if stopped() {
        return Err(io::Error::other("stopped"));
    }
    if m.said.is_none_or(|t| t.elapsed() > Duration::from_millis(80)) {
        m.said = Some(Instant::now());
        let numbers = [m.done.min(m.total), m.total, m.file.min(m.files), m.files].map(|n| n.to_string());
        say(&[b"at", numbers[0].as_bytes(), numbers[1].as_bytes(), numbers[2].as_bytes(), numbers[3].as_bytes(), m.name.as_bytes()], b"");
    }
    Ok(())
}

/// Copies, and counts what it copies when `count`
pub fn pour(from: &mut dyn io::Read, into: &mut dyn Write, count: bool) -> io::Result<u64> {
    let mut b = vec![0; 1 << 17];
    let mut all = 0;
    loop {
        let n = match from.read(&mut b) {
            Ok(0) => return Ok(all),
            Ok(n) => n,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        };
        into.write_all(&b[..n])?;
        all += n as u64;
        step(if count { n as u64 } else { 0 })?
    }
}

/// One line of a folder. The kinds: d folder, f file, l link to a file, L link to a folder, o something else.
pub struct Row {
    pub kind: u8,
    pub size: u64,
    /// seconds since 1970
    pub time: Option<i64>,
    pub mode: u32,
    pub name: Vec<u8>,
    pub link: Vec<u8>,
}

pub fn rows(rows: impl IntoIterator<Item = Row>) -> Vec<u8> {
    let mut out = Vec::new();
    for r in rows {
        let time = r.time.map_or(String::new(), |t| t.to_string());
        let _ = write!(out, "{}\t{}\t{}\t{:o}\t", r.kind as char, r.size, time, r.mode & 0o7777);
        pack(&mut out, &r.name);
        out.push(b'\t');
        pack(&mut out, &r.link);
        out.push(b'\n')
    }
    out
}

/// What was left out, and why
#[derive(Default)]
pub struct Notes(Vec<u8>);
impl Notes {
    pub fn add(&mut self, code: &str, name: &[u8], text: &str) {
        self.0.extend(code.as_bytes());
        self.0.push(b'\t');
        pack(&mut self.0, name);
        self.0.push(b'\t');
        pack(&mut self.0, text.as_bytes());
        self.0.push(b'\n')
    }
    pub fn done(self) -> Vec<u8> {
        self.0
    }
}

#[cfg(unix)]
pub fn path(s: &[u8]) -> PathBuf {
    let s: std::ffi::OsString = std::os::unix::ffi::OsStringExt::from_vec(s.to_vec());
    s.into()
}
#[cfg(windows)]
pub fn path(s: &[u8]) -> PathBuf {
    String::from_utf8_lossy(s).into_owned().into()
}

#[cfg(unix)]
pub fn bytes(s: &std::ffi::OsStr) -> Vec<u8> {
    std::os::unix::ffi::OsStrExt::as_bytes(s).to_vec()
}
#[cfg(windows)]
pub fn bytes(s: &std::ffi::OsStr) -> Vec<u8> {
    s.to_string_lossy().into_owned().into_bytes()
}

/// The name a file from elsewhere can have here
pub fn safe_name(name: &str) -> String {
    let bad = |c: char| c == '/' || c == '\0' || cfg!(windows) && (c < ' ' || r#"<>:"|?*\"#.contains(c));
    let mut s: String = name.chars().map(|c| if bad(c) { '_' } else { c }).collect();
    if cfg!(windows) {
        if s.ends_with(['.', ' ']) {
            s.pop();
            s.push('_')
        }
        let stem = s.split('.').next().unwrap_or("").trim_end().to_ascii_uppercase();
        let port = |p: &str| stem.strip_prefix(p).is_some_and(|n| matches!(n, "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"));
        if ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"].contains(&&*stem) || port("COM") || port("LPT") {
            s.insert(0, '_')
        }
    }
    if s.is_empty() || s == "." || s == ".." { "_".into() } else { s }
}

/// `name (2)` and so on, when there is one of this name already
pub fn free_name(p: PathBuf) -> PathBuf {
    if p.symlink_metadata().is_err() {
        return p;
    }
    let stem = p.file_stem().unwrap_or_default().to_owned();
    let ext = p.extension().map(|e| e.to_owned());
    (2..)
        .map(|i| {
            let mut n = stem.clone();
            n.push(format!(" ({i})"));
            if let Some(e) = &ext {
                n.push(".");
                n.push(e)
            }
            p.with_file_name(n)
        })
        .find(|q| q.symlink_metadata().is_err())
        .unwrap()
}

/// The time and the rights a file came with
pub fn dress(p: &std::path::Path, time: Option<i64>, mode: u32) {
    if let Some(t) = time {
        let t = if t >= 0 { std::time::UNIX_EPOCH + Duration::from_secs(t as u64) } else { std::time::UNIX_EPOCH - Duration::from_secs(t.unsigned_abs()) };
        #[cfg(windows)]
        let f = std::os::windows::fs::OpenOptionsExt::custom_flags(std::fs::OpenOptions::new().write(true), 0x0200_0000).open(p);
        #[cfg(not(windows))]
        let f = std::fs::File::open(p);
        let _ = f.and_then(|f| f.set_modified(t));
    }
    #[cfg(unix)]
    if mode & 0o777 != 0 {
        use std::os::unix::fs::PermissionsExt;
        // what this user may take away or give is for umask to say
        let mask = unsafe {
            let m = libc::umask(0o022);
            libc::umask(m);
            m as u32
        };
        let _ = std::fs::set_permissions(p, std::fs::Permissions::from_mode(mode & 0o777 & !mask));
    }
    #[cfg(not(unix))]
    let _ = mode;
}

pub fn seconds(t: io::Result<std::time::SystemTime>) -> Option<i64> {
    let t = t.ok()?;
    Some(match t.duration_since(std::time::UNIX_EPOCH) {
        Ok(d) => d.as_secs() as i64,
        Err(e) => -(e.duration().as_secs() as i64),
    })
}

enum Place {
    None,
    Archive(Box<Archive>),
    Far(Box<Far>),
}

fn answer(place: &mut Place, words: &[Vec<u8>]) -> Res<Vec<u8>> {
    let word = |i: usize| words.get(i).map(|w| &w[..]).unwrap_or(b"");
    let text = |i: usize| String::from_utf8_lossy(word(i)).into_owned();
    let rest = |i: usize| words.get(i..).unwrap_or(&[]);
    match (word(0), &mut *place) {
        (b"open", _) => {
            let password = words.get(2).filter(|p| !p.is_empty()).map(|_| text(2));
            let a = Archive::open(&path(word(1)), password)?;
            let about = a.about();
            *place = Place::Archive(Box::new(a));
            Ok(about)
        }
        // ARCHIVE PASSWORD FOLDER NAME...
        (b"create", _) => Archive::create(&path(word(1)), Some(text(2)).filter(|p| !p.is_empty()), &path(word(3)), rest(4)),
        (b"sftp", _) => {
            let f = Far::open(&text(1), &text(2))?;
            let about = f.about();
            *place = Place::Far(Box::new(f));
            Ok(about)
        }
        (_, Place::Archive(a)) => {
            a.fresh()?;
            match word(0) {
                b"about" => Ok(a.about()),
                b"list" => a.list(&text(1)),
                b"get" => a.get(&path(word(1)), &text(2), rest(3)),
                b"put" => a.put(word(1) == b"skip", &text(2), rest(4).iter().map(|n| (path(word(3)).join(path(n)), n.clone())).collect()),
                // one file or folder, which gets another name: POLICY DIR FROM NAME
                b"putas" => a.put(word(1) == b"skip", &text(2), vec![(path(word(3)), word(4).to_vec())]),
                b"delete" => a.delete(rest(1)),
                // FROM TO FROM TO...
                b"rename" => a.rename(rest(1)),
                b"mkdir" => a.mkdir(&text(1)),
                b"test" => a.test(),
                _ => no("request", text(0)),
            }
        }
        (_, Place::Far(f)) => match word(0) {
            b"about" => Ok(f.about()),
            b"list" => f.list(word(1)),
            b"get" => f.get(&path(word(1)), word(2), rest(3)),
            b"put" => f.put(word(1) == b"skip", word(2), rest(4).iter().map(|n| (path(word(3)).join(path(n)), n.clone())).collect()),
            b"putas" => f.put(word(1) == b"skip", word(2), vec![(path(word(3)), word(4).to_vec())]),
            b"delete" => f.delete(rest(1)),
            b"rename" => f.rename(rest(1)),
            b"mkdir" => f.mkdir(word(1)),
            _ => no("request", text(0)),
        },
        _ => no("request", text(0)),
    }
}

/// Reads requests and answers them until there are no more
pub fn serve(answer: &mut dyn FnMut(&[Vec<u8>]) -> Res<Vec<u8>>) -> i32 {
    // a program that ends while it is spoken to is an answer, and not the end of this one. In a Rust program that is
    // always so, but dn is none
    #[cfg(unix)]
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
    let (into, from) = channel();
    let _ = LINES.set(Mutex::new(from));
    std::thread::spawn(move || {
        for l in io::stdin().lock().split(b'\n').map_while(Result::ok) {
            let l = l.strip_suffix(b"\r").map(<[u8]>::to_vec).unwrap_or(l);
            if l == b"stop" {
                STOP.store(true, Ordering::Relaxed);
                continue;
            }
            // this thread does it, so that a `stop` right behind the request is not lost
            if !l.starts_with(b"answer\t") {
                STOP.store(false, Ordering::Relaxed)
            }
            if into.send(l).is_err() {
                break;
            }
        }
        STOP.store(true, Ordering::Relaxed)
    });
    while let Some(l) = line(true) {
        let words: Vec<_> = l.split(|&c| c == b'\t').map(unpack).collect();
        if words[0] == b"quit" {
            break;
        }
        // an answer that came too late
        if words[0] == b"answer" {
            continue;
        }
        begin(0, 0);
        match answer(&words) {
            Ok(body) => say(&[b"ok", body.len().to_string().as_bytes()], &body),
            Err(_) if stopped() => say(&[b"no", b"stopped", b""], b""),
            Err(n) => say(&[b"no", n.code.as_bytes(), n.text.as_bytes()], b""),
        }
    }
    0
}

pub fn main() -> i32 {
    let mut place = Place::None;
    serve(&mut |words| answer(&mut place, words))
}
