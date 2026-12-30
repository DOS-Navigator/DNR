//! One box that finds everything: an index of the files in the folders that the user has chosen, by their names and by
//! the words in them, and of the appointments, tasks, people and notes of day.rs.
//!
//! `dn --tool seek INDEX [DAY]` answers requests like places.rs does. The index is a database of SQLite (FTS5) that
//! belongs to the user of this computer; nothing leaves it. It is brought up to date by `update`, in a process of its
//! own beside the one that is asked. A file that ends this process is known afterwards, and not read again.
//!
//!   folders                 PATH FILES THERE     THERE: 1, or 0 when it cannot be reached now
//!   folder PATH             this one as well
//!   drop PATH               not any more; what is known of it is forgotten
//!   update                  NEW GONE READ
//!   state                   ITEMS UNREAD LAST    LAST: seconds since 1970, 0 never
//!   find KIND TEXT COUNT    the first row is the number of all; then KIND PATH ITEM TITLE WHERE TIME SIZE ID
//!   about ID TEXT           the places with these words: LINE TEXT, the words between 01 and 02
//!
//! KIND is empty, or one of: day doc mail picture music code folder. TEXT is what is typed: words, which may be
//! unfinished; "words together"; -without; type:pdf in:folder newer:7d older:2026-01-31 size:+2M size:-10k.

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use rusqlite::types::Value;
use rusqlite::{Connection, OptionalExtension, params, params_from_iter};
use unicode_normalization::UnicodeNormalization;

use crate::day;
use crate::places::{Res, begin, begin_file, bytes, no, pack, path, step, stopped};
use crate::words;

const VERSION: i64 = 1;
/// The folder of those that belong to the day
const DAY: i64 = 0;

/// Of an item: what is still to be read, what was read, what is being read now, and what ended the one who read it
const NEW: i64 = 0;
const DONE: i64 = 1;
const TRYING: i64 = 2;
const BAD: i64 = 3;

/// The words of those that need no care, several at a time: where a scanner looks at each file that is opened, that is
/// what takes the time
fn read_ahead(some: &[(i64, Vec<u8>, String)]) -> Vec<Option<words::Words>> {
    use std::sync::{Mutex, atomic::{AtomicUsize, Ordering::Relaxed}};
    let next = AtomicUsize::new(0);
    let all: Vec<Mutex<Option<words::Words>>> = some.iter().map(|_| Mutex::new(None)).collect();
    let work = || loop {
        let i = next.fetch_add(1, Relaxed);
        let Some((_, at, title)) = some.get(i) else { return };
        let end = end_of(title);
        if !words::risky(&end) && !stopped() {
            *all[i].lock().unwrap() = words::read(&path(at), &end)
        }
    };
    std::thread::scope(|s| {
        for _ in 1..8.min(some.len()) {
            // when there can be no more threads, those that are there do it
            let _ = std::thread::Builder::new().spawn_scoped(s, work);
        }
        work()
    });
    all.into_iter().map(|m| m.into_inner().unwrap()).collect()
}

impl From<rusqlite::Error> for crate::places::No {
    fn from(e: rusqlite::Error) -> Self {
        use rusqlite::ErrorCode::*;
        let code = match e.sqlite_error_code() {
            Some(DiskFull) => "full",
            Some(DatabaseCorrupt | NotADatabase) => "damaged",
            Some(DatabaseBusy | DatabaseLocked) => "busy",
            Some(CannotOpen | ReadOnly | PermissionDenied) => "denied",
            _ => "failed",
        };
        crate::places::No { code, text: e.to_string() }
    }
}

fn table(rows: impl IntoIterator<Item = Vec<Vec<u8>>>) -> Vec<u8> {
    let mut out = Vec::new();
    for r in rows {
        for (i, c) in r.iter().enumerate() {
            if i > 0 {
                out.push(b'\t')
            }
            pack(&mut out, c)
        }
        out.push(b'\n')
    }
    out
}

struct Index {
    db: Connection,
    file: PathBuf,
    day: Option<PathBuf>,
}

fn connect(p: &Path) -> Res<Connection> {
    if let Some(d) = p.parent() {
        fs::create_dir_all(d)?
    }
    if !p.exists() {
        // it has words of everything, so it is for nobody else
        let mut o = fs::OpenOptions::new();
        o.write(true).create_new(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut o, 0o600);
        let _ = o.open(p);
    }
    let db = Connection::open(p)?;
    db.busy_timeout(Duration::from_secs(20))?;
    db.pragma_update(None, "journal_mode", "wal")?;
    db.pragma_update(None, "synchronous", "normal")?;
    let v: i64 = db.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if v != VERSION {
        db.execute_batch(&format!(
            "BEGIN IMMEDIATE;
             DROP TABLE IF EXISTS item; DROP TABLE IF EXISTS words;
             CREATE TABLE IF NOT EXISTS folder(id INTEGER PRIMARY KEY, path BLOB NOT NULL UNIQUE);
             CREATE TABLE IF NOT EXISTS fact(key TEXT PRIMARY KEY, value INTEGER);
             DELETE FROM fact;
             CREATE TABLE item(id INTEGER PRIMARY KEY, folder INTEGER NOT NULL, path BLOB NOT NULL, item TEXT NOT NULL, kind TEXT NOT NULL,
               title TEXT NOT NULL, size INTEGER NOT NULL, time INTEGER NOT NULL, state INTEGER NOT NULL, body BLOB, UNIQUE(path, item));
             CREATE INDEX item_state ON item(state) WHERE state <> 1;
             CREATE INDEX item_time ON item(time);
             CREATE INDEX item_folder ON item(folder);
             CREATE VIRTUAL TABLE words USING fts5(name, dir, body, content='', contentless_delete=1, prefix='2 3', tokenize='unicode61 remove_diacritics 2');
             PRAGMA user_version = {VERSION};
             COMMIT;"
        ))?;
    }
    Ok(db)
}

fn cjk(c: char) -> bool {
    matches!(c as u32, 0x3040..=0x30FF | 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xAC00..=0xD7AF | 0xF900..=0xFAFF | 0x20000..=0x3FFFF | 0x0E00..=0x0E7F)
}

/// Alphabets that have no spaces between their words: every letter is one
fn apart(s: &str) -> String {
    if !s.chars().any(cjk) {
        return s.into();
    }
    let mut out = String::with_capacity(s.len() * 2);
    let mut last = ' ';
    for c in s.chars() {
        if cjk(c) || cjk(last) {
            out.push(' ')
        }
        out.push(c);
        last = c
    }
    out
}

/// AnnualReport2026 is found by each of its words
fn pieces(name: &str) -> String {
    let mut out = String::from(name);
    out.push(' ');
    let mut last = ' ';
    for c in name.chars() {
        if c.is_uppercase() && last.is_lowercase() || c.is_ascii_digit() != last.is_ascii_digit() && last.is_alphanumeric() && c.is_alphanumeric() {
            out.push(' ')
        }
        out.push(c);
        last = c
    }
    apart(&out)
}

/// For comparing: small letters without what stands above or below them
fn fold(c: char) -> impl Iterator<Item = char> {
    std::iter::once(c).nfd().filter(|c| !unicode_normalization::char::is_combining_mark(*c)).flat_map(char::to_lowercase)
}

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64)
}

fn end_of(name: &str) -> String {
    name.rsplit_once('.').filter(|(a, _)| !a.is_empty()).map_or(String::new(), |(_, e)| e.to_lowercase())
}

// ---- what is typed

#[derive(Default, Debug, PartialEq)]
struct Ask {
    /// the words, each as it is shown, and whether it may go on
    words: Vec<(String, bool)>,
    without: Vec<String>,
    ends: Vec<String>,
    dirs: Vec<String>,
    newer: Option<i64>,
    older: Option<i64>,
    least: Option<i64>,
    most: Option<i64>,
}

fn when(s: &str) -> Option<i64> {
    if let Ok(d) = chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d") {
        return Some(crate::ical::moment(&chrono::Local, d.into()).timestamp());
    }
    let n: i64 = s.trim_end_matches(char::is_alphabetic).parse().ok()?;
    let one = match s.trim_start_matches(|c: char| c.is_ascii_digit()) {
        "h" => 3600,
        "" | "d" => 86400,
        "w" => 7 * 86400,
        "m" => 30 * 86400,
        "y" => 365 * 86400,
        _ => return None,
    };
    Some(now() - n.checked_mul(one)?)
}

fn amount(s: &str) -> Option<i64> {
    let n: f64 = s.trim_end_matches(char::is_alphabetic).parse().ok()?;
    let one = match s.trim_start_matches(|c: char| c.is_ascii_digit() || c == '.').to_lowercase().trim_end_matches('b') {
        "" => 1.0,
        "k" => 1024.0,
        "m" => 1024.0 * 1024.0,
        "g" => 1024.0 * 1024.0 * 1024.0,
        _ => return None,
    };
    Some((n * one) as i64)
}

fn typed(text: &str) -> Ask {
    let mut a = Ask::default();
    let mut rest = text.trim_start();
    while !rest.is_empty() {
        let minus = rest.starts_with('-') && rest.len() > 1;
        let r = if minus { &rest[1..] } else { rest };
        let (word, open, tail) = match r.strip_prefix(['"', '“', '„']) {
            Some(q) => match q.find(['"', '”', '“']) {
                Some(e) => (&q[..e], false, q[e..].trim_start_matches(['"', '”', '“'])),
                // the end is still to be typed
                None => (q, true, ""),
            },
            None => {
                let e = r.find(char::is_whitespace).unwrap_or(r.len());
                (&r[..e], true, &r[e..])
            }
        };
        rest = tail.trim_start();
        if let Some((k, v)) = word.split_once(':').filter(|(_, v)| !minus && !v.is_empty()) {
            let known = match k.to_lowercase().as_str() {
                "type" | "ext" => {
                    a.ends.extend(v.split([',', ';']).map(|e| e.trim_start_matches(['*', '.']).to_lowercase()).filter(|e| !e.is_empty()));
                    true
                }
                "in" => {
                    a.dirs.push(v.to_lowercase());
                    true
                }
                "newer" => when(v).inspect(|t| a.newer = Some(*t)).is_some(),
                "older" => when(v).inspect(|t| a.older = Some(*t)).is_some(),
                "size" => match v.strip_prefix('-') {
                    Some(v) => amount(v).inspect(|n| a.most = Some(*n)).is_some(),
                    None => amount(v.trim_start_matches('+')).inspect(|n| a.least = Some(*n)).is_some(),
                },
                _ => false,
            };
            if known {
                continue;
            }
        }
        // one without letters finds nothing, and would find nothing with the others
        if !word.chars().any(char::is_alphanumeric) {
            continue;
        }
        if minus { a.without.push(word.into()) } else { a.words.push((word.into(), open)) }
    }
    a
}

impl Ask {
    /// In the language of FTS5
    fn query(&self) -> String {
        let one = |w: &str, open: bool| format!("\"{}\"{}", apart(w).replace('"', " "), if open { "*" } else { "" });
        let mut q = self.words.iter().map(|(w, o)| one(w, *o)).collect::<Vec<_>>().join(" AND ");
        if !self.without.is_empty() {
            q = format!("({q}) NOT ({})", self.without.iter().map(|w| one(w, false)).collect::<Vec<_>>().join(" OR "))
        }
        q
    }

    fn filter(&self, kind: &str, with: &mut Vec<Value>) -> String {
        let mut s = String::new();
        let kinds: &[&str] = match kind {
            "day" => &["event", "task", "person", "note"],
            "doc" => &["doc", "note"],
            "mail" => &["mail"],
            "picture" => &["picture", "video"],
            "music" => &["sound"],
            "code" => &["code"],
            "folder" => &["folder"],
            _ => &[],
        };
        if !kinds.is_empty() {
            s += &format!(" AND i.kind IN ({})", kinds.iter().map(|k| format!("'{k}'")).collect::<Vec<_>>().join(","))
        }
        let mut add = |sql: &str, v: Value| {
            with.push(v);
            s += &sql.replace("??", &format!("?{}", with.len()))
        };
        if !self.ends.is_empty() {
            let all = format!("|{}|", self.ends.join("|"));
            add(" AND instr(??, '|' || ending(i.path) || '|') > 0 AND i.item = ''", all.into())
        }
        for d in &self.dirs {
            add(" AND instr(folder_of(i.path), ??) > 0", d.clone().into())
        }
        if let Some(t) = self.newer {
            add(" AND i.time >= ??", t.into())
        }
        if let Some(t) = self.older {
            add(" AND i.time < ??", t.into())
        }
        if let Some(n) = self.least {
            add(" AND i.size >= ?? AND i.item = '' AND i.kind <> 'folder'", n.into())
        }
        if let Some(n) = self.most {
            add(" AND i.size <= ?? AND i.item = '' AND i.kind <> 'folder'", n.into())
        }
        s
    }
}

struct Hit {
    id: i64,
    kind: String,
    path: Vec<u8>,
    item: String,
    title: String,
    size: i64,
    time: i64,
    rank: f64,
}

fn hit(r: &rusqlite::Row) -> rusqlite::Result<Hit> {
    Ok(Hit { id: r.get(0)?, kind: r.get(1)?, path: r.get(2)?, item: r.get(3)?, title: r.get(4)?, size: r.get(5)?, time: r.get(6)?, rank: r.get(7)? })
}
const COLUMNS: &str = "i.id, i.kind, i.path, i.item, i.title, i.size, i.time";

/// The folder of a path as it is written, small
fn dir_of(p: &[u8]) -> String {
    let p = path(p);
    p.parent().map_or(String::new(), |d| d.to_string_lossy().to_lowercase())
}

// ---- the end of a file that takes too long

static UNTIL: AtomicU64 = AtomicU64::new(0);
static BEGAN: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();

fn watch(limit: u64) {
    let t = if limit == 0 { 0 } else { BEGAN.get_or_init(Instant::now).elapsed().as_secs() + limit };
    UNTIL.store(t, Ordering::Relaxed)
}

fn watchman() {
    let began = *BEGAN.get_or_init(Instant::now);
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(Duration::from_millis(500));
            let t = UNTIL.load(Ordering::Relaxed);
            if t > 0 && began.elapsed().as_secs() > t {
                std::process::exit(9)
            }
        }
    });
}

/// Whatever else is to be done on this computer goes first
fn step_back() {
    #[cfg(windows)]
    unsafe {
        use windows_sys::Win32::System::Threading::{BELOW_NORMAL_PRIORITY_CLASS, GetCurrentProcess, SetPriorityClass};
        SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS);
    }
    #[cfg(unix)]
    unsafe {
        libc::nice(10);
    }
}

/// A file whose words are not on this computer, only its name. Reading it would fetch it
fn elsewhere(m: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        // offline, recall on open, recall on data access
        std::os::windows::fs::MetadataExt::file_attributes(m) & (0x1000 | 0x40000 | 0x400000) != 0
    }
    #[cfg(target_os = "macos")]
    {
        // SF_DATALESS
        std::os::macos::fs::MetadataExt::st_flags(m) & 0x4000_0000 != 0
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        let _ = m;
        false
    }
}

struct Known {
    id: i64,
    size: i64,
    time: i64,
}

impl Index {
    fn open(file: &Path, day: Option<PathBuf>) -> Res<Index> {
        let db = match connect(file) {
            // it can be made again from the files
            Err(e) if e.code == "damaged" => {
                for end in ["", "-wal", "-shm"] {
                    let mut p = file.as_os_str().to_owned();
                    p.push(end);
                    let _ = fs::remove_file(p);
                }
                connect(file)?
            }
            r => r?,
        };
        let flags = rusqlite::functions::FunctionFlags::SQLITE_UTF8 | rusqlite::functions::FunctionFlags::SQLITE_DETERMINISTIC;
        db.create_scalar_function("ending", 1, flags, |c| Ok(end_of(&String::from_utf8_lossy(c.get_raw(0).as_bytes().unwrap_or_default()))))?;
        db.create_scalar_function("folder_of", 1, flags, |c| Ok(dir_of(c.get_raw(0).as_bytes().unwrap_or_default())))?;
        Ok(Index { db, file: file.into(), day })
    }

    fn folders(&self) -> Res<Vec<(i64, PathBuf)>> {
        let mut q = self.db.prepare("SELECT id, path FROM folder ORDER BY id")?;
        let all = q.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, Vec<u8>>(1)?)))?;
        Ok(all.collect::<Result<Vec<_>, _>>()?.into_iter().map(|(i, p)| (i, path(&p))).collect())
    }

    fn put(&self, folder: i64, at: &[u8], item: &str, kind: &str, title: &str, dir: &str, size: i64, time: i64, state: i64) -> Res<i64> {
        self.db.prepare_cached("INSERT INTO item(folder, path, item, kind, title, size, time, state) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)")?.execute(params![folder, at, item, kind, title, size, time, state])?;
        let id = self.db.last_insert_rowid();
        self.db.prepare_cached("INSERT INTO words(rowid, name, dir, body) VALUES(?1, ?2, ?3, '')")?.execute(params![id, pieces(title), pieces(dir)])?;
        Ok(id)
    }

    fn forget(&self, id: i64) -> Res<()> {
        self.db.prepare_cached("DELETE FROM words WHERE rowid = ?1")?.execute([id])?;
        self.db.prepare_cached("DELETE FROM item WHERE id = ?1")?.execute([id])?;
        Ok(())
    }

    /// What was read of it; Store: these words are not in the file as they are
    fn fill(&self, id: i64, title: &str, dir: &str, text: &str, store: bool) -> Res<()> {
        self.db.prepare_cached("DELETE FROM words WHERE rowid = ?1")?.execute([id])?;
        self.db.prepare_cached("INSERT INTO words(rowid, name, dir, body) VALUES(?1, ?2, ?3, ?4)")?.execute(params![id, pieces(title), pieces(dir), apart(text)])?;
        let body = if store && !text.is_empty() { Some(squeeze(text)) } else { None };
        self.db.prepare_cached("UPDATE item SET state = ?2, body = ?3, title = ?4 WHERE id = ?1")?.execute(params![id, DONE, body, title])?;
        Ok(())
    }

    fn known(&self, folder: i64) -> Res<HashMap<(Vec<u8>, String), Known>> {
        let mut q = self.db.prepare("SELECT path, item, id, size, time FROM item WHERE folder = ?1")?;
        let all = q.query_map([folder], |r| Ok(((r.get(0)?, r.get(1)?), Known { id: r.get(2)?, size: r.get(3)?, time: r.get(4)? })))?;
        Ok(all.collect::<Result<_, _>>()?)
    }

    fn update(&mut self) -> Res<Vec<u8>> {
        // one is enough, also when dn runs twice
        let mut lock = self.file.as_os_str().to_owned();
        lock.push("-lock");
        let lock = File::create(PathBuf::from(lock))?;
        if lock.try_lock().is_err() {
            return no("busy", "");
        }
        step_back();
        self.db.execute("UPDATE item SET state = ?1 WHERE state = ?2", [BAD, TRYING])?;
        let mut count = [0usize; 3];
        let folders = self.folders()?;
        begin(0, 0);
        self.days(&mut count)?;
        for (id, p) in &folders {
            // one on a disk that is not there now is still known
            if p.is_dir() {
                self.walk(*id, p, &folders, &mut count)?
            }
        }
        self.read_new(&mut count)?;
        self.db.execute("INSERT OR REPLACE INTO fact VALUES('last', ?1)", [now()])?;
        Ok(table([count.map(|n| n.to_string().into_bytes()).to_vec()]))
    }

    fn walk(&mut self, folder: i64, top: &Path, all: &[(i64, PathBuf)], count: &mut [usize; 3]) -> Res<()> {
        let mut known = self.known(folder)?;
        let mut skip: HashSet<PathBuf> = all.iter().map(|f| f.1.clone()).filter(|p| p != top).collect();
        skip.extend(self.day.clone());
        let mut w = ignore::WalkBuilder::new(top);
        w.follow_links(false).parents(false).require_git(true).filter_entry(move |e| {
            e.depth() == 0 || !skip.contains(e.path()) && !(e.file_type().is_some_and(|t| t.is_dir()) && matches!(e.file_name().to_str(), Some("node_modules" | "__pycache__" | "$RECYCLE.BIN" | "System Volume Information" | "lost+found")))
        });
        self.db.execute_batch("BEGIN")?;
        let done = self.walk_on(folder, w.build(), &mut known, count);
        self.db.execute_batch("COMMIT")?;
        if !done? {
            return no("stopped", "");
        }
        self.db.execute_batch("BEGIN")?;
        for k in known.values() {
            self.forget(k.id)?;
            count[1] += 1
        }
        self.db.execute_batch("COMMIT")?;
        Ok(())
    }

    fn walk_on(&self, folder: i64, walk: ignore::Walk, known: &mut HashMap<(Vec<u8>, String), Known>, count: &mut [usize; 3]) -> Res<bool> {
        let mut said = Instant::now();
        for e in walk {
            if stopped() {
                return Ok(false);
            }
            // what may not be read is not there
            let Ok(e) = e else { continue };
            if e.depth() == 0 {
                continue;
            }
            let Ok(m) = e.metadata() else { continue };
            if !m.is_file() && !m.is_dir() {
                continue;
            }
            let p = e.path();
            let at = bytes(p.as_os_str());
            let name = e.file_name().to_string_lossy().into_owned();
            let time = crate::places::seconds(m.modified()).unwrap_or(0);
            let size = if m.is_dir() { 0 } else { m.len() as i64 };
            let old = known.remove(&(at.clone(), String::new()));
            // a folder has another time whenever something in it changes
            if old.as_ref().is_some_and(|k| k.size == size && (k.time == time || m.is_dir())) {
                continue;
            }
            if let Some(k) = old {
                self.forget(k.id)?
            } else {
                count[0] += 1
            }
            let end = end_of(&name);
            let kind = if m.is_dir() {
                "folder"
            } else if words::is_letter(p) {
                "mail"
            } else {
                words::kind_of(&end)
            };
            let read = m.is_file() && (kind == "mail" || words::readable(&end, m.len())) && !elsewhere(&m);
            let dir = p.parent().and_then(Path::file_name).map_or(String::new(), |d| d.to_string_lossy().into_owned());
            self.put(folder, &at, "", kind, &name, &dir, size, time, if read { NEW } else { DONE })?;
            // others can ask meanwhile
            if said.elapsed() > Duration::from_millis(700) {
                said = Instant::now();
                self.db.execute_batch("COMMIT; BEGIN")?;
                begin_file(&name);
                let _ = step(0);
            }
        }
        Ok(true)
    }

    /// Those of day.rs. There are few of them, so all are compared
    fn days(&mut self, count: &mut [usize; 3]) -> Res<()> {
        let mut known = self.known(DAY)?;
        let home = self.day.clone().filter(|d| d.is_dir());
        let mut all: Vec<(Vec<u8>, day::Said)> = Vec::new();
        if let Some(h) = &home {
            for s in day::everything(h) {
                all.push((bytes(h.as_os_str()), s))
            }
            for e in ignore::WalkBuilder::new(h.join("notes")).standard_filters(false).hidden(true).build().flatten() {
                let name = e.file_name().to_string_lossy().into_owned();
                if !e.file_type().is_some_and(|t| t.is_file()) || !["md", "txt"].contains(&&*end_of(&name)) {
                    continue;
                }
                let (Ok(m), Some(w)) = (e.metadata(), words::read(e.path(), "md")) else { continue };
                let title = w.text.lines().find(|l| !l.trim().is_empty()).filter(|l| l.starts_with('#')).map(|l| l.trim_start_matches('#').trim().to_string());
                let title = title.filter(|t| !t.is_empty()).unwrap_or_else(|| name.rsplit_once('.').map_or(name.clone(), |n| n.0.into()));
                all.push((bytes(e.path().as_os_str()), day::Said { id: String::new(), kind: "note", title, text: w.text, time: crate::places::seconds(m.modified()).unwrap_or(0) }))
            }
        }
        self.db.execute_batch("BEGIN")?;
        for (at, s) in all {
            use std::hash::{Hash, Hasher};
            #[allow(deprecated)]
            let mut h = std::hash::SipHasher::new();
            s.kind.hash(&mut h);
            s.title.hash(&mut h);
            s.text.hash(&mut h);
            let mark = (h.finish() >> 1) as i64;
            if let Some(k) = known.remove(&(at.clone(), s.id.clone())) {
                if k.size == mark && k.time == s.time {
                    continue;
                }
                self.forget(k.id)?
            } else {
                count[0] += 1
            }
            let id = self.put(DAY, &at, &s.id, s.kind, &s.title, "", mark, s.time, DONE)?;
            self.fill(id, &s.title, "", &s.text, true)?
        }
        for k in known.values() {
            self.forget(k.id)?;
            count[1] += 1
        }
        self.db.execute_batch("COMMIT")?;
        Ok(())
    }

    /// The words of the files that are new, those of today first
    fn read_new(&mut self, count: &mut [usize; 3]) -> Res<()> {
        let left: i64 = self.db.query_row("SELECT count(*) FROM item WHERE state = ?1", [NEW], |r| r.get(0))?;
        begin(0, left as u64);
        watchman();
        loop {
            let some = {
                let mut q = self.db.prepare_cached("SELECT id, path, title FROM item WHERE state = ?1 ORDER BY time DESC LIMIT 64")?;
                let r = q.query_map([NEW], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect::<Result<Vec<(i64, Vec<u8>, String)>, _>>()?;
                r
            };
            if some.is_empty() {
                return Ok(());
            }
            let mut ahead = read_ahead(&some);
            self.db.execute_batch("BEGIN")?;
            let mut said = Instant::now();
            for (n, (id, at, title)) in some.into_iter().enumerate() {
                if stopped() {
                    self.db.execute_batch("COMMIT")?;
                    return no("stopped", "");
                }
                let p = path(&at);
                let end = end_of(&title);
                begin_file(&title);
                let _ = step(0);
                let risky = words::risky(&end);
                if risky {
                    // if this is the last that is heard of us
                    self.db.execute("UPDATE item SET state = ?2 WHERE id = ?1", [id, TRYING])?;
                    self.db.execute_batch("COMMIT; BEGIN")?;
                    watch(60)
                }
                let w = if risky { words::read(&p, &end) } else { ahead[n].take() };
                watch(0);
                let w = w.unwrap_or(words::Words { title: String::new(), text: String::new() });
                let mut text = w.text;
                if text.len() > words::MOST {
                    text.truncate(text.floor_char_boundary(words::MOST))
                }
                let store = risky || !w.title.is_empty() || matches!(&*end, "htm" | "html" | "xhtml" | "mht" | "svg" | "fb2" | "rtf");
                let dir = p.parent().and_then(Path::file_name).map_or(String::new(), |d| d.to_string_lossy().into_owned());
                // the name of the file is found as well as the better one
                let (shown, dir) = if w.title.trim().is_empty() { (title, dir) } else { (w.title, format!("{dir} {title}")) };
                self.fill(id, shown.trim(), &dir, &text, store)?;
                count[2] += 1;
                if said.elapsed() > Duration::from_millis(700) {
                    said = Instant::now();
                    self.db.execute_batch("COMMIT; BEGIN")?
                }
            }
            self.db.execute_batch("COMMIT")?
        }
    }

    fn find(&self, kind: &str, text: &str, most: usize) -> Res<Vec<u8>> {
        let a = typed(text);
        let mut with: Vec<Value> = Vec::new();
        let (mut hits, mut total): (Vec<Hit>, usize);
        if a.words.is_empty() {
            // the latest, also of what is only narrowed down
            let f = a.filter(kind, &mut with);
            let later = if kind == "day" { "" } else { " AND i.kind NOT IN ('event', 'task', 'person') AND i.kind <> 'folder'" };
            let later = if kind == "folder" { "" } else { later };
            let mut q = self.db.prepare(&format!("SELECT {COLUMNS}, 0.0 FROM item i WHERE i.time <= {}{later}{f} ORDER BY i.time DESC LIMIT {}", now() + 86400, most.max(1)))?;
            hits = q.query_map(params_from_iter(&with), hit)?.collect::<Result<_, _>>()?;
            total = self.db.query_row(&format!("SELECT count(*) FROM (SELECT 1 FROM item i WHERE i.time <= {}{later}{f} LIMIT 10000)", now() + 86400), params_from_iter(&with), |r| r.get::<_, i64>(0))? as usize;
        } else {
            with.push(a.query().into());
            let f = a.filter(kind, &mut with);
            let from = format!("FROM words JOIN item i ON i.id = words.rowid WHERE words MATCH ?1{f}");
            let mut q = self.db.prepare(&format!("SELECT {COLUMNS}, bm25(words, 10.0, 1.0, 3.0) r {from} ORDER BY r LIMIT 400"))?;
            hits = q.query_map(params_from_iter(&with), hit)?.collect::<Result<_, _>>()?;
            total = hits.len();
            if total == 400 {
                total = self.db.query_row(&format!("SELECT count(*) FROM (SELECT 1 {from} LIMIT 10000)"), params_from_iter(&with), |r| r.get::<_, i64>(0))? as usize
            }
            let first: String = a.words[0].0.chars().flat_map(fold).collect();
            let whole: Vec<String> = a.words.iter().map(|w| w.0.chars().flat_map(fold).collect()).collect();
            let t = now();
            for h in &mut hits {
                // what is new is more likely meant, and so is a name that begins like this
                let days = ((t - h.time).max(0) as f64) / 86400.0;
                h.rank *= 1.0 + (-days / 60.0).exp();
                let name: String = h.title.chars().flat_map(fold).collect();
                if name.starts_with(&first) {
                    h.rank *= 1.5
                }
                // whole words of the name
                let parts: Vec<String> = pieces(&h.title).split(|c: char| !c.is_alphanumeric()).map(|w| w.chars().flat_map(fold).collect()).collect();
                h.rank *= 1.5f64.powi(whole.iter().filter(|w| parts.contains(w)).count() as i32);
                if h.kind == "folder" {
                    h.rank *= 1.2
                }
            }
            hits.sort_by(|a, b| a.rank.total_cmp(&b.rank).then(b.time.cmp(&a.time)));
            // in the middle of a name
            if total < 20 && a.words.len() == 1 && a.without.is_empty() && first.chars().count() > 2 {
                let mut with: Vec<Value> = vec![format!("%{}%", a.words[0].0.replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_")).into()];
                let f = a.filter(kind, &mut with);
                let mut q = self.db.prepare(&format!("SELECT {COLUMNS}, 0.0 FROM item i WHERE i.title LIKE ?1 ESCAPE '\\'{f} ORDER BY i.time DESC LIMIT 100"))?;
                let more: Vec<Hit> = q.query_map(params_from_iter(&with), hit)?.collect::<Result<_, _>>()?;
                let have: HashSet<i64> = hits.iter().map(|h| h.id).collect();
                hits.extend(more.into_iter().filter(|h| !have.contains(&h.id)));
                total = hits.len()
            }
        }
        hits.truncate(most);
        let mut rows = vec![vec![total.to_string().into_bytes()]];
        for h in hits {
            let dir = if h.item.is_empty() { path(&h.path).parent().map_or(Vec::new(), |d| bytes(d.as_os_str())) } else { h.item.split('/').nth(1).unwrap_or("").into() };
            let size = if h.item.is_empty() && h.kind != "note" { h.size } else { 0 };
            rows.push(vec![h.kind.into(), h.path, h.item.into(), h.title.into(), dir, h.time.to_string().into(), size.to_string().into(), h.id.to_string().into()])
        }
        Ok(table(rows))
    }

    fn about(&self, id: i64, text: &str) -> Res<Vec<u8>> {
        let found = self.db.query_row("SELECT path, item, body, state, title FROM item WHERE id = ?1", [id], |r| Ok((r.get::<_, Vec<u8>>(0)?, r.get::<_, String>(1)?, r.get::<_, Option<Vec<u8>>>(2)?, r.get::<_, i64>(3)?, r.get::<_, String>(4)?))).optional()?;
        let Some((at, _, body, state, title)) = found else { return no("missing", "") };
        let text_ = match body {
            Some(b) => open_up(&b),
            // nothing was found in it, or it is read here for the first time: then it has to wait
            None if state != DONE => String::new(),
            None => {
                let end = end_of(&title);
                let p = path(&at);
                let small = p.metadata().is_ok_and(|m| m.is_file() && words::readable(&end, m.len()) && !elsewhere(&m));
                if small && !words::risky(&end) { words::read(&p, &end).map_or(String::new(), |w| w.text) } else { String::new() }
            }
        };
        Ok(table(passages(&text_, &typed(text)).into_iter().map(|(n, s)| vec![n.to_string().into_bytes(), s.into_bytes()])))
    }

    fn answer(&mut self, words: &[Vec<u8>]) -> Res<Vec<u8>> {
        let text = |i: usize| words.get(i).map_or(String::new(), |w| String::from_utf8_lossy(w).into_owned());
        let raw = |i: usize| words.get(i).cloned().unwrap_or_default();
        let one = |q: &str| self.db.query_row(q, [], |r| r.get::<_, i64>(0));
        match text(0).as_str() {
            "folders" => {
                let mut rows = Vec::new();
                for (id, p) in self.folders()? {
                    let n = one(&format!("SELECT count(*) FROM item WHERE folder = {id} AND kind <> 'folder'"))?;
                    rows.push(vec![bytes(p.as_os_str()), n.to_string().into(), if p.is_dir() { b"1".to_vec() } else { b"0".to_vec() }])
                }
                Ok(table(rows))
            }
            "folder" => {
                let p = path(&raw(1));
                if !p.is_absolute() || !p.is_dir() {
                    return no("missing", text(1));
                }
                // without a separator at its end, but the root of a disk keeps its own
                let p: PathBuf = p.components().collect();
                self.db.execute("INSERT OR IGNORE INTO folder(path) VALUES(?1)", [bytes(p.as_os_str())])?;
                Ok(Vec::new())
            }
            "drop" => {
                let id: Option<i64> = self.db.query_row("SELECT id FROM folder WHERE path = ?1", [raw(1)], |r| r.get(0)).optional()?;
                let Some(id) = id else { return no("missing", text(1)) };
                self.db.execute_batch("BEGIN IMMEDIATE")?;
                self.db.execute("DELETE FROM words WHERE rowid IN (SELECT id FROM item WHERE folder = ?1)", [id])?;
                self.db.execute("DELETE FROM item WHERE folder = ?1", [id])?;
                self.db.execute("DELETE FROM folder WHERE id = ?1", [id])?;
                self.db.execute_batch("COMMIT; PRAGMA wal_checkpoint(TRUNCATE)")?;
                // the words go from the disk too
                let _ = self.db.execute_batch("INSERT INTO words(words) VALUES('optimize'); VACUUM; PRAGMA wal_checkpoint(TRUNCATE)");
                Ok(Vec::new())
            }
            "update" => self.update(),
            "state" => {
                let last = self.db.query_row("SELECT value FROM fact WHERE key = 'last'", [], |r| r.get::<_, i64>(0)).optional()?.unwrap_or(0);
                let n = [one("SELECT count(*) FROM item")?, one("SELECT count(*) FROM item WHERE state = 0")?, last];
                Ok(table([n.map(|n| n.to_string().into_bytes()).to_vec()]))
            }
            "find" => self.find(&text(1), &text(2), text(3).parse().unwrap_or(100)),
            "about" => self.about(text(1).parse().unwrap_or(-1), &text(2)),
            _ => no("request", text(0)),
        }
    }
}

fn squeeze(s: &str) -> Vec<u8> {
    let mut z = flate2::write::DeflateEncoder::new(Vec::new(), flate2::Compression::fast());
    let _ = std::io::Write::write_all(&mut z, s.as_bytes());
    z.finish().unwrap_or_default()
}

fn open_up(b: &[u8]) -> String {
    let mut v = Vec::new();
    let _ = std::io::Read::read_to_end(&mut std::io::Read::take(flate2::read::DeflateDecoder::new(b), 4 * words::MOST as u64), &mut v);
    String::from_utf8_lossy(&v).into_owned()
}

/// Where the words are, with a little of what stands around them; without words how it begins
fn passages(text: &str, a: &Ask) -> Vec<(usize, String)> {
    const SIDE: usize = 90;
    const MANY: usize = 12;
    // the text as it is compared, and where each letter of it comes from
    let mut low: Vec<char> = Vec::with_capacity(text.len());
    let mut from: Vec<usize> = Vec::with_capacity(text.len());
    for (i, c) in text.char_indices() {
        for f in fold(c) {
            low.push(f);
            from.push(i)
        }
    }
    from.push(text.len());
    // the letters of a word, and gaps of anything else
    let terms: Vec<(Vec<Vec<char>>, bool)> = a.words.iter().map(|(w, open)| (w.split(|c: char| !c.is_alphanumeric()).filter(|p| !p.is_empty()).map(|p| p.chars().flat_map(fold).collect()).collect(), *open)).collect();
    let mut found: Vec<(usize, usize, usize)> = Vec::new();
    for (n, (parts, open)) in terms.iter().enumerate() {
        let Some(first) = parts.first().and_then(|p| p.first()) else { continue };
        let mut many = 0;
        let mut i = 0;
        while i < low.len() && many < 400 {
            if low[i] != *first || i > 0 && low[i - 1].is_alphanumeric() && !cjk(low[i]) {
                i += 1;
                continue;
            }
            let mut at = i;
            let mut good = true;
            for (k, p) in parts.iter().enumerate() {
                if k > 0 {
                    let gap = at;
                    while at < low.len() && !low[at].is_alphanumeric() {
                        at += 1
                    }
                    good = at > gap
                }
                good = good && low[at.min(low.len())..].starts_with(p);
                if !good {
                    break;
                }
                at += p.len()
            }
            // a finished word ends here
            if good && !open && low.get(at).is_some_and(|c| c.is_alphanumeric() && !cjk(*c)) {
                good = false
            }
            if good {
                // up to the end of the word is easier to read
                found.push((i, at, n));
                many += 1;
                i = at
            } else {
                i += 1
            }
        }
    }
    found.sort();
    let line = |at: usize| text[..from[at]].bytes().filter(|&c| c == b'\n').count() + 1;
    let show = |a: usize, b: usize, marks: &[(usize, usize, usize)]| {
        let mut s = String::new();
        let put = |s: &mut String, t: &str| {
            for c in t.chars() {
                let c = if c.is_whitespace() || c.is_control() { ' ' } else { c };
                if c != ' ' || !s.ends_with(' ') && !s.is_empty() {
                    s.push(c)
                }
            }
        };
        let mut at = a;
        for m in marks {
            if m.0 < at {
                continue;
            }
            put(&mut s, &text[from[at]..from[m.0]]);
            s.push('\u{1}');
            put(&mut s, &text[from[m.0]..from[m.1]]);
            s.push('\u{2}');
            at = m.1
        }
        put(&mut s, &text[from[at]..from[b]]);
        s.trim_end().to_string()
    };
    // to the space before and behind, so that no word is cut
    let left = |at: usize| {
        let a = at.saturating_sub(SIDE);
        if a == 0 { 0 } else { (a..at).find(|&i| low[i].is_whitespace()).unwrap_or(a) }
    };
    let right = |at: usize| {
        let b = (at + SIDE).min(low.len());
        if b == low.len() { b } else { (at..b).rev().find(|&i| low[i].is_whitespace()).unwrap_or(b) }
    };
    if found.is_empty() {
        let b = right(400.min(low.len()));
        let s = show(0, b, &[]);
        return if s.is_empty() { Vec::new() } else { vec![(1, s)] };
    }
    let mut groups: Vec<(usize, usize, Vec<(usize, usize, usize)>)> = Vec::new();
    for m in found {
        match groups.last_mut() {
            Some(g) if m.0 <= g.1 => {
                g.1 = g.1.max(right(m.1).min(m.1 + SIDE / 2));
                g.2.push(m)
            }
            _ => groups.push((left(m.0), right(m.1), vec![m])),
        }
    }
    // those with most of the words, in their order in the text
    let worth = |g: &(usize, usize, Vec<(usize, usize, usize)>)| g.2.iter().map(|m| m.2).collect::<HashSet<_>>().len();
    let mut best: Vec<usize> = (0..groups.len()).collect();
    best.sort_by_key(|&i| (std::cmp::Reverse(worth(&groups[i])), i));
    best.truncate(MANY);
    best.sort();
    best.into_iter().map(|i| (line(groups[i].2[0].0), show(groups[i].0, groups[i].1, &groups[i].2))).collect()
}

pub fn main(args: &[String]) -> i32 {
    let Some(file) = args.first() else {
        eprintln!("dn --tool seek INDEX [DAY]");
        return 2;
    };
    let day = args.get(1).filter(|d| !d.is_empty()).map(PathBuf::from);
    let mut index = None;
    crate::places::serve(&mut |words| {
        if index.is_none() {
            index = Some(Index::open(Path::new(file), day.clone())?)
        }
        index.as_mut().unwrap().answer(words)
    })
}
