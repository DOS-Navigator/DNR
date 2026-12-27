//! Tags for files, in the database of TMSU (https://tmsu.org), so that its own program can be used on the same
//! tags. This is not TMSU: it was written after what that program stores and prints, for the parts dn uses.
//!
//!   init FOLDER                     makes FOLDER/.tmsu/db
//!   tag --tags="A B=1" PATH...      a word is NAME or NAME=VALUE, with \ before what would mean something else
//!   untag --tags="A B=1" PATH...
//!   tags -1                         all names
//!   tags --name=always [--explicit] PATH...    "path: a b=1", without what only follows from others
//!   files -0 -- QUERY               what matches, each with NUL after it
//!   repair --manual FROM TO         something was moved, a file or a folder with what is in it
//!
//! The file is looked for in TMSU_DB, in .tmsu/db of this folder and those above it, and in
//! ~/.tmsu/default.db. Paths in it are relative to the folder that .tmsu is in.

use std::collections::{HashMap, HashSet};
use std::ffi::OsString;
use std::fmt::Write as _;
use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom, Write as _};
use std::path::{Component, MAIN_SEPARATOR_STR, Path, PathBuf};
use std::time::Duration;

use rusqlite::{Connection, OptionalExtension, Transaction, params};
use sha2::Digest;

type Res<T> = Result<T, String>;
/// A tag and its value, which is 0 when it has none
type Pair = (i64, i64);

pub fn main(args: Vec<OsString>) -> i32 {
    match run(&args[1..]) {
        Ok(good) => !good as i32,
        Err(e) => {
            eprintln!("tmsu: {e}");
            1
        }
    }
}

fn say<E: std::fmt::Display>(e: E) -> String {
    e.to_string()
}

fn run(args: &[OsString]) -> Res<bool> {
    let word = |i: usize| args.get(i).map_or("".into(), |a| a.to_string_lossy());
    match (&*word(0), &*word(1)) {
        ("init", _) if args.len() == 2 => init(&absolute(Path::new(&args[1]))?).map(|_| true),
        ("tags", "-1") => {
            let base = Base::open()?;
            let mut names: Vec<String> = base.names()?.into_values().collect();
            names.sort();
            print(names.iter().map(|n| escaped(n, " =") + "\n").collect::<String>().as_bytes())
        }
        ("tags", "--name=always") => {
            let explicit = word(2) == "--explicit";
            Base::open()?.list(&args[2 + explicit as usize..], explicit)
        }
        ("tag" | "untag", t) if t.starts_with("--tags=") => Base::open()?.change(&word(0), &t[7..], &args[2..]),
        ("files", "-0") if args.len() == 4 => Base::open()?.search(&word(3)),
        ("repair", "--manual") if args.len() == 4 => Base::open()?.moved(Path::new(&args[2]), Path::new(&args[3])),
        _ => Err("this is not one of the things dn can do with tags".into()),
    }
}

fn print(b: &[u8]) -> Res<bool> {
    let mut o = io::stdout().lock();
    o.write_all(b).and_then(|_| o.flush()).map_err(say)?;
    Ok(true)
}

/// Puts \ before itself and before what is in `what`
fn escaped(s: &str, what: &str) -> String {
    let mut r = String::with_capacity(s.len());
    for c in s.chars() {
        if c == '\\' || what.contains(c) {
            r.push('\\');
        }
        r.push(c);
    }
    r
}

// ---- paths

/// Without a look at the disk: links in it stay
fn absolute(p: &Path) -> Res<PathBuf> {
    let mut r = PathBuf::new();
    for c in std::path::absolute(p).map_err(say)?.components() {
        match c {
            Component::CurDir => (),
            Component::ParentDir => {
                r.pop();
            }
            c => r.push(c),
        }
    }
    Ok(r)
}

/// The file that is meant: what a link leads to
fn real(p: &Path) -> Res<PathBuf> {
    let mut p = absolute(p)?;
    for _ in 0..40 {
        match fs::read_link(&p) {
            Ok(to) => p = absolute(&p.parent().unwrap_or(Path::new("")).join(to))?,
            Err(_) => break,
        }
    }
    Ok(p)
}

/// How to get from the folder `from` to `to`; all of `to` when that is another drive
fn relative(from: &Path, to: &Path) -> PathBuf {
    let (a, b): (Vec<_>, Vec<_>) = (from.components().collect(), to.components().collect());
    let alike = |x: &Component, y: &Component| match (x, y) {
        (Component::Prefix(x), Component::Prefix(y)) => x.as_os_str().eq_ignore_ascii_case(y.as_os_str()),
        _ => x == y,
    };
    let same = a.iter().zip(&b).take_while(|(x, y)| alike(x, y)).count();
    if same == 0 {
        return to.into();
    }
    let r: PathBuf = a[same..].iter().map(|_| Component::ParentDir).chain(b[same..].iter().copied()).collect();
    if r.as_os_str().is_empty() { ".".into() } else { r }
}

fn text(p: &Path) -> Res<String> {
    p.to_str().map(str::to_string).ok_or_else(|| format!("{}: this name is not UTF-8, and cannot have tags", p.display()))
}

// ---- the database

const FORMAT: (i64, i64, i64, i64) = (0, 7, 0, 1);

const TABLES: &str = "
CREATE TABLE IF NOT EXISTS tag (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS idx_tag_name ON tag(name);
CREATE TABLE IF NOT EXISTS file (id INTEGER PRIMARY KEY, directory TEXT NOT NULL, name TEXT NOT NULL, fingerprint TEXT NOT NULL,
  mod_time DATETIME NOT NULL, size INTEGER NOT NULL, is_dir BOOLEAN NOT NULL, CONSTRAINT con_file_path UNIQUE (directory, name));
CREATE INDEX IF NOT EXISTS idx_file_fingerprint ON file(fingerprint);
CREATE TABLE IF NOT EXISTS value (id INTEGER PRIMARY KEY, name TEXT NOT NULL, CONSTRAINT con_value_name UNIQUE (name));
CREATE TABLE IF NOT EXISTS file_tag (file_id INTEGER NOT NULL, tag_id INTEGER NOT NULL, value_id INTEGER NOT NULL,
  PRIMARY KEY (file_id, tag_id, value_id), FOREIGN KEY (file_id) REFERENCES file(id), FOREIGN KEY (tag_id) REFERENCES tag(id),
  FOREIGN KEY (value_id) REFERENCES value(id));
CREATE INDEX IF NOT EXISTS idx_file_tag_file_id ON file_tag(file_id);
CREATE INDEX IF NOT EXISTS idx_file_tag_tag_id ON file_tag(tag_id);
CREATE INDEX IF NOT EXISTS idx_file_tag_value_id ON file_tag(value_id);
CREATE TABLE IF NOT EXISTS implication (tag_id INTEGER NOT NULL, value_id INTEGER NOT NULL, implied_tag_id INTEGER NOT NULL,
  implied_value_id INTEGER NOT NULL, PRIMARY KEY (tag_id, value_id, implied_tag_id, implied_value_id));
CREATE TABLE IF NOT EXISTS query (text TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS setting (name TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS version (major NUMBER NOT NULL, minor NUMBER NOT NULL, patch NUMBER NOT NULL, revision NUMBER NOT NULL,
  PRIMARY KEY (major, minor, patch, revision));
";

fn init(folder: &Path) -> Res<()> {
    eprintln!("tmsu: {}: creating database", folder.display());
    let at = folder.join(".tmsu");
    let bad = |e: String| format!("{}: could not make the database: {e}", folder.display());
    fs::create_dir(&at).or_else(|e| if at.is_dir() { Ok(()) } else { Err(e) }).map_err(|e| bad(say(e)))?;
    let mut db = connect(&at.join("db")).map_err(bad)?;
    let t = db.transaction().map_err(say)?;
    t.execute_batch(TABLES).map_err(say)?;
    let any: bool = t.query_row("SELECT EXISTS (SELECT 1 FROM version)", [], |r| r.get(0)).map_err(say)?;
    if !any {
        t.execute("INSERT INTO version VALUES (?, ?, ?, ?)", FORMAT).map_err(say)?;
    }
    t.commit().map_err(say)
}

fn connect(p: &Path) -> Res<Connection> {
    let db = Connection::open(p).map_err(say)?;
    db.busy_timeout(Duration::from_secs(10)).map_err(say)?;
    // no value is value 0, which is in no table
    db.pragma_update(None, "foreign_keys", false).map_err(say)?;
    Ok(db)
}

fn find() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("TMSU_DB").filter(|p| !p.is_empty()) {
        return absolute(Path::new(&p)).ok().filter(|p| p.is_file());
    }
    let here = absolute(Path::new(".")).ok()?;
    let above = here.ancestors().map(|d| d.join(".tmsu").join("db")).find(|p| p.is_file());
    above.or_else(|| {
        let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })?;
        Some(Path::new(&home).join(".tmsu").join("default.db")).filter(|p| p.is_file())
    })
}

struct Base {
    db: Connection,
    root: PathBuf,
}

struct Entry {
    id: i64,
    folder: String,
    name: String,
}

impl Base {
    fn open() -> Res<Base> {
        let at = find().ok_or("there is no tag database here")?;
        let mut root = at.parent().unwrap_or(Path::new("")).to_path_buf();
        if root.file_name().is_some_and(|n| n == ".tmsu") {
            root.pop();
        }
        let db = connect(&at)?;
        let format = db.query_row("SELECT major, minor, patch, revision FROM version ORDER BY 1 DESC, 2 DESC, 3 DESC, 4 DESC", [], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
        });
        match format {
            Ok(f) if f >= FORMAT => Ok(Base { db, root }),
            Err(rusqlite::Error::SqliteFailure(e, m)) if e.code != rusqlite::ErrorCode::Unknown => Err(m.unwrap_or(say(e))),
            _ => Err(format!("{}: this database is from an older TMSU; use it once with TMSU 0.7 or later", at.display())),
        }
    }

    fn setting(&self, name: &str, usual: &str) -> Res<String> {
        let v = self.db.query_row("SELECT value FROM setting WHERE name = ?", [name], |r| r.get(0)).optional().map_err(say)?;
        Ok(v.unwrap_or(usual.into()))
    }

    fn names(&self) -> Res<HashMap<i64, String>> {
        all(&self.db, "SELECT id, name FROM tag")
    }

    /// The folder and the name that stand for a path in the database
    fn place(&self, p: &Path) -> Res<(String, String)> {
        let r = relative(&self.root, p);
        match (r.parent(), r.file_name()) {
            (Some(d), Some(n)) => {
                let d = text(d)?;
                Ok((if d.is_empty() { ".".into() } else { d }, text(Path::new(n))?))
            }
            // the root itself, or one above it
            _ => Ok((text(&r)?, ".".into())),
        }
    }

    fn id(&self, (folder, name): &(String, String)) -> Res<Option<i64>> {
        let q = "SELECT id FROM file WHERE directory = ? AND name = ?";
        self.db.query_row(q, [folder, name], |r| r.get(0)).optional().map_err(say)
    }

    fn follows(&self) -> Res<HashMap<Pair, Vec<Pair>>> {
        let mut s = self.db.prepare("SELECT tag_id, value_id, implied_tag_id, implied_value_id FROM implication").map_err(say)?;
        let rows = s.query_map([], |r| Ok(((r.get(0)?, r.get(1)?), (r.get(2)?, r.get(3)?)))).map_err(say)?;
        let mut m: HashMap<Pair, Vec<Pair>> = HashMap::new();
        for r in rows {
            let (a, b) = r.map_err(say)?;
            m.entry(a).or_default().push(b);
        }
        Ok(m)
    }

    fn own(&self, file: i64) -> Res<HashSet<Pair>> {
        let mut s = self.db.prepare("SELECT tag_id, value_id FROM file_tag WHERE file_id = ?").map_err(say)?;
        let r = s.query_map([file], |r| Ok((r.get(0)?, r.get(1)?))).map_err(say)?;
        r.collect::<Result<_, _>>().map_err(say)
    }

    // ---- what a file has

    fn list(&self, paths: &[OsString], explicit: bool) -> Res<bool> {
        let (names, values, follows) = (self.names()?, all(&self.db, "SELECT id, name FROM value")?, self.follows()?);
        let (mut out, mut good) = (String::new(), true);
        for p in paths {
            let p = Path::new(p);
            let Some(id) = self.id(&self.place(&real(p)?)?)? else {
                if fs::metadata(p).is_err() {
                    eprintln!("tmsu: {}: no such file", p.display());
                    good = false;
                } else {
                    let _ = writeln!(out, "{}:", escaped(&p.to_string_lossy(), ":"));
                }
                continue;
            };
            let mut has = self.own(id)?;
            if !explicit {
                grow(&mut has, &follows);
            }
            let known = |m: &HashMap<i64, String>, i| m.get(&i).cloned().unwrap_or_default();
            let mut has: Vec<(String, String)> = has.iter().map(|(t, v)| (known(&names, *t), known(&values, *v))).collect();
            has.sort();
            let _ = write!(out, "{}:", escaped(&p.to_string_lossy(), ":"));
            for (t, v) in has {
                let _ = write!(out, " {}", escaped(&t, " ="));
                if !v.is_empty() {
                    let _ = write!(out, "={}", escaped(&v, " ="));
                }
            }
            out.push('\n');
        }
        print(out.as_bytes())?;
        Ok(good)
    }

    // ---- giving and taking

    fn change(&mut self, verb: &str, tags: &str, paths: &[OsString]) -> Res<bool> {
        let add = verb == "tag";
        let wanted = words(tags)?;
        if wanted.is_empty() || paths.is_empty() {
            return Err("there is nothing to tag, or no tag".into());
        }
        let make = |what| -> Res<bool> { Ok(add && self.setting(what, "yes")? == "yes") };
        let (new_tags, new_values) = (make("autoCreateTags")?, make("autoCreateValues")?);
        let follows = self.follows()?;
        let mut pairs: Vec<(Pair, String)> = Vec::new();
        // new names stay even when a file turns out to be missing, and what is tagged is tagged at once
        let t = self.db.transaction().map_err(say)?;
        for (name, value) in &wanted {
            let tag = named(&t, "tag", name, new_tags)?;
            let value = if value.is_empty() { 0 } else { named(&t, "value", value, new_values)? };
            pairs.push(((tag, value), name.clone()));
        }
        t.commit().map_err(say)?;
        let marks = (self.setting("fileFingerprintAlgorithm", "dynamic:SHA256")?, self.setting("directoryFingerprintAlgorithm", "none")?);
        let mut good = true;
        // reading the files takes the time, so nobody has to wait for that
        let mut ready = Vec::new();
        for p in paths {
            let shown = Path::new(p).display();
            let full = real(Path::new(p))?;
            let place = self.place(&full)?;
            match self.id(&place)? {
                None if !add => {
                    eprintln!("tmsu: {shown}: file is not tagged");
                    good = false;
                }
                None => match Facts::of(&full, &marks) {
                    Ok(f) => ready.push((p, place, Some(f))),
                    Err(e) => {
                        eprintln!("tmsu: {shown}: {e}");
                        good = false;
                    }
                },
                Some(_) => ready.push((p, place, None)),
            }
        }
        let had: Vec<HashSet<Pair>> = ready.iter().map(|(_, p, _)| self.id(p)?.map_or(Ok(HashSet::new()), |id| self.own(id))).collect::<Res<_>>()?;
        let t = self.db.transaction().map_err(say)?;
        for ((p, place, facts), own) in ready.iter().zip(had) {
            let mut all = own.clone();
            grow(&mut all, &follows);
            if add {
                let id = match facts {
                    Some(f) => f.put(&t, place)?,
                    None => t.query_row("SELECT id FROM file WHERE directory = ? AND name = ?", [&place.0, &place.1], |r| r.get(0)).map_err(say)?,
                };
                for (pair, _) in pairs.iter().filter(|(pair, _)| !all.contains(pair)) {
                    t.execute("INSERT OR IGNORE INTO file_tag VALUES (?, ?, ?)", (id, pair.0, pair.1)).map_err(say)?;
                }
                continue;
            }
            let id: i64 = t.query_row("SELECT id FROM file WHERE directory = ? AND name = ?", [&place.0, &place.1], |r| r.get(0)).map_err(say)?;
            for (pair, name) in &pairs {
                if own.contains(pair) {
                    t.execute("DELETE FROM file_tag WHERE file_id = ? AND tag_id = ? AND value_id = ?", (id, pair.0, pair.1)).map_err(say)?;
                } else {
                    let why = if all.contains(pair) { "follows from another tag of the file, and cannot be removed by itself" } else { "is not one of its tags" };
                    eprintln!("tmsu: {}: '{name}' {why}", Path::new(p).display());
                    good = false;
                }
            }
            t.execute("DELETE FROM file WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM file_tag WHERE file_id = ?1)", [id]).map_err(say)?;
        }
        t.commit().map_err(say)?;
        Ok(good)
    }

    // ---- searching

    fn search(&self, query: &str) -> Res<bool> {
        let mut known = Known { db: &self.db, missing: Vec::new() };
        let mut p = Parser { left: tokens(query), known: &mut known };
        p.left.reverse();
        if p.left.is_empty() {
            return Err("there is nothing to search for".into());
        }
        let e = p.either()?;
        if let Some(t) = p.left.pop() {
            return Err(odd(Some(t)));
        }
        if !known.missing.is_empty() {
            return Err(known.missing.join(", "));
        }
        let follows = self.follows()?;
        let mut has: HashMap<i64, HashSet<Pair>> = HashMap::new();
        let mut s = self.db.prepare("SELECT file_id, tag_id, value_id FROM file_tag").map_err(say)?;
        for r in s.query_map([], |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?)))).map_err(say)? {
            let (f, pair) = r.map_err(say)?;
            has.entry(f).or_default().insert(pair);
        }
        if !follows.is_empty() {
            has.values_mut().for_each(|h| grow(h, &follows));
        }
        let here = absolute(Path::new("."))?;
        let none = HashSet::new();
        let mut out = Vec::new();
        for f in self.files("SELECT id, directory, name FROM file ORDER BY directory, name", [])? {
            if e.holds(has.get(&f.id).unwrap_or(&none)) {
                let p = relative(&here, &absolute(&self.root.join(&f.folder).join(&f.name))?);
                let first = p.components().next();
                if matches!(first, Some(Component::Normal(_))) {
                    out.extend(format!(".{MAIN_SEPARATOR_STR}").as_bytes());
                }
                out.extend(p.to_string_lossy().as_bytes());
                out.push(0);
            }
        }
        print(&out)
    }

    fn files(&self, q: &str, a: impl rusqlite::Params) -> Res<Vec<Entry>> {
        let mut s = self.db.prepare(q).map_err(say)?;
        let r = s.query_map(a, |r| Ok(Entry { id: r.get(0)?, folder: r.get(1)?, name: r.get(2)? })).map_err(say)?;
        r.collect::<Result<_, _>>().map_err(say)
    }

    // ---- after a move

    fn moved(&mut self, from: &Path, to: &Path) -> Res<bool> {
        let (from, to) = (absolute(from)?, absolute(to)?);
        let (a, b) = (self.place(&from)?, self.place(&to)?);
        let whole = |(d, n): &(String, String)| if d == "." { n.clone() } else { format!("{d}{MAIN_SEPARATOR_STR}{n}") };
        let (was, is) = (whole(&a), whole(&b));
        let own = self.id(&a)?;
        let inside: Vec<Entry> = self
            .files("SELECT id, directory, name FROM file WHERE directory = ?1 OR substr(directory, 1, length(?2)) = ?2", [&was, &format!("{was}{MAIN_SEPARATOR_STR}")])?;
        if own.is_none() && inside.is_empty() {
            return Ok(true);
        }
        if fs::symlink_metadata(&to).is_err() {
            return Err(format!("{}: file not found", to.display()));
        }
        let marks = (self.setting("fileFingerprintAlgorithm", "dynamic:SHA256")?, self.setting("directoryFingerprintAlgorithm", "none")?);
        let facts = own.map(|_| Facts::of(&to, &marks)).transpose()?;
        let t = self.db.transaction().map_err(say)?;
        if let (Some(id), Some(f)) = (own, facts) {
            clear(&t, &b, id)?;
            t.execute("UPDATE file SET directory = ?, name = ?, fingerprint = ?, mod_time = ?, size = ?, is_dir = ? WHERE id = ?",
                params![b.0, b.1, f.mark, f.time, f.size, f.folder, id]).map_err(say)?;
        }
        for f in inside {
            let place = (format!("{is}{}", &f.folder[was.len()..]), f.name);
            clear(&t, &place, f.id)?;
            t.execute("UPDATE file SET directory = ? WHERE id = ?", (&place.0, f.id)).map_err(say)?;
        }
        t.commit().map_err(say)?;
        Ok(true)
    }
}

/// What was at a place before something else was moved there is gone, and so are its tags
fn clear(t: &Transaction, (folder, name): &(String, String), but: i64) -> Res<()> {
    let old = t.query_row("SELECT id FROM file WHERE directory = ? AND name = ? AND id <> ?", params![folder, name, but], |r| r.get::<_, i64>(0));
    if let Some(id) = old.optional().map_err(say)? {
        t.execute("DELETE FROM file_tag WHERE file_id = ?", [id]).map_err(say)?;
        t.execute("DELETE FROM file WHERE id = ?", [id]).map_err(say)?;
    }
    Ok(())
}

fn all(db: &Connection, q: &str) -> Res<HashMap<i64, String>> {
    let mut s = db.prepare(q).map_err(say)?;
    let r = s.query_map([], |r| Ok((r.get(0)?, r.get(1)?))).map_err(say)?;
    r.collect::<Result<_, _>>().map_err(say)
}

/// Adds what follows from the tags. A rule for a tag without a value is for the tag as it is, too.
fn grow(has: &mut HashSet<Pair>, follows: &HashMap<Pair, Vec<Pair>>) {
    let mut queue: Vec<Pair> = has.iter().copied().collect();
    while let Some(p) = queue.pop() {
        for q in follows.get(&p).into_iter().chain(follows.get(&(p.0, 0)).filter(|_| p.1 != 0)).flatten() {
            if has.insert(*q) {
                queue.push(*q);
            }
        }
    }
}

/// The number of a tag or a value, which is made when it is new and may be
fn named(t: &Transaction, what: &str, name: &str, make: bool) -> Res<i64> {
    let id = t.query_row(&format!("SELECT id FROM {what} WHERE name = ?"), [name], |r| r.get(0)).optional().map_err(say)?;
    match id {
        Some(id) => Ok(id),
        None if make => {
            t.execute(&format!("INSERT INTO {what} (name) VALUES (?)"), [name]).map_err(say)?;
            eprintln!("tmsu: new {what} '{name}'");
            Ok(t.last_insert_rowid())
        }
        None => Err(format!("no such {what} '{name}'")),
    }
}

// ---- what is kept of a file

struct Facts {
    mark: String,
    time: String,
    size: i64,
    folder: bool,
}

impl Facts {
    fn of(p: &Path, (file, folder): &(String, String)) -> Res<Facts> {
        let m = fs::metadata(p).map_err(|e| if e.kind() == io::ErrorKind::NotFound { "no such file".into() } else { say(e) })?;
        let mark = if !m.is_dir() {
            mark(p, m.len(), file)?
        } else if folder == "sumSizes" {
            sizes(p).to_string()
        } else {
            String::new()
        };
        let t: chrono::DateTime<chrono::Local> = m.modified().map_err(say)?.into();
        let nanos = format!("{:09}", t.timestamp_subsec_nanos());
        let nanos = nanos.trim_end_matches('0');
        let time = format!("{}{}{nanos}{}", t.format("%Y-%m-%d %H:%M:%S"), if nanos.is_empty() { "" } else { "." }, t.format("%:z"));
        Ok(Facts { mark, time, size: m.len() as i64, folder: m.is_dir() })
    }

    fn put(&self, t: &Transaction, (folder, name): &(String, String)) -> Res<i64> {
        // the same file may be named twice
        t.execute("INSERT OR IGNORE INTO file (directory, name, fingerprint, mod_time, size, is_dir) VALUES (?, ?, ?, ?, ?, ?)",
            params![folder, name, self.mark, self.time, self.size, self.folder]).map_err(say)?;
        t.query_row("SELECT id FROM file WHERE directory = ? AND name = ?", [folder, name], |r| r.get(0)).map_err(say)
    }
}

fn sizes(p: &Path) -> u64 {
    let Ok(d) = fs::read_dir(p) else { return 0 };
    d.flatten().map(|e| e.file_type().map_or(0, |t| if t.is_dir() { sizes(&e.path()) } else { e.metadata().map_or(0, |m| m.len()) })).sum()
}

/// The hash by which TMSU finds a file again that was moved without its knowledge. A big file is known by
/// its beginning, its middle and its end when the setting says "dynamic".
fn mark(p: &Path, size: u64, how: &str) -> Res<String> {
    fn hash<D: Digest>(p: &Path, parts: &[(u64, u64)]) -> io::Result<String> {
        let (mut f, mut d, mut b) = (File::open(p)?, D::new(), vec![0; 1 << 16]);
        for (from, len) in parts {
            f.seek(SeekFrom::Start(*from))?;
            let mut part = (&mut f).take(*len);
            loop {
                match part.read(&mut b)? {
                    0 => break,
                    n => d.update(&b[..n]),
                }
            }
        }
        Ok(d.finalize().iter().map(|b| format!("{b:02x}")).collect())
    }
    const PART: u64 = 512 << 10;
    let (dynamic, kind) = how.strip_prefix("dynamic:").map_or((false, how), |k| (true, k));
    let parts = if dynamic && size > 5 << 20 {
        vec![(0, PART), ((size - PART) / 2, PART), (size - PART, PART)]
    } else {
        vec![(0, u64::MAX)]
    };
    let r = match kind {
        "none" => Ok(String::new()),
        "SHA256" => hash::<sha2::Sha256>(p, &parts),
        "SHA1" => hash::<sha1::Sha1>(p, &parts),
        "MD5" => hash::<md5::Md5>(p, &parts),
        _ => return Err(format!("the database asks for {how}, which dn cannot make")),
    };
    r.map_err(say)
}

// ---- the words of --tags

fn words(s: &str) -> Res<Vec<(String, String)>> {
    let (mut list, mut word, mut any, mut quote) = (Vec::new(), String::new(), false, None);
    let mut c = s.chars();
    // words are parted first, and \ and quotes keep them together
    while let Some(ch) = c.next() {
        match (ch, quote) {
            ('\\', _) => {
                word.extend(c.next());
                any = true;
            }
            (q, Some(open)) if q == open => quote = None,
            ('"' | '\'', None) => (quote, any) = (Some(ch), true),
            (' ', None) => {
                if std::mem::take(&mut any) {
                    list.push(std::mem::take(&mut word));
                }
            }
            _ => {
                word.push(ch);
                any = true;
            }
        }
    }
    if any {
        list.push(word);
    }
    // then the name ends at the first = without \
    list.iter().map(|w| {
        let (mut name, mut value, mut in_value) = (String::new(), String::new(), false);
        let mut c = w.chars();
        while let Some(ch) = c.next() {
            let to = if in_value { &mut value } else { &mut name };
            match ch {
                '\\' => to.extend(c.next()),
                '=' if !in_value => in_value = true,
                _ => to.push(ch),
            }
        }
        allowed("name", &name)?;
        if !value.is_empty() {
            allowed("value", &value)?;
        }
        Ok((name, value))
    }).collect()
}

fn allowed(what: &str, s: &str) -> Res<()> {
    match s {
        "" => Err(format!("a tag {what} cannot be empty")),
        "." | ".." => Err(format!("a tag {what} cannot be '.' or '..'")),
        _ if keyword(s).is_some() => Err(format!("a tag {what} cannot be '{s}', which has a meaning in searches")),
        _ => Ok(()),
    }
}

// ---- the language of searches: a, b = 1, not, and (or nothing), or, ( )

#[derive(Clone, Copy, PartialEq, Debug)]
enum Sign {
    And,
    Or,
    Not,
    Open,
    Close,
    Eq,
    Ne,
    Lt,
    Gt,
    Le,
    Ge,
}
use Sign::*;

#[derive(Debug)]
enum Token {
    Word(String),
    Sign(Sign, String),
}

fn keyword(s: &str) -> Option<Sign> {
    const WORDS: [(&str, Sign); 9] = [("and", And), ("or", Or), ("not", Not), ("eq", Eq), ("ne", Ne), ("lt", Lt), ("gt", Gt), ("le", Le), ("ge", Ge)];
    WORDS.iter().find(|(w, _)| s == *w || s == w.to_uppercase()).map(|(_, k)| *k)
}

fn tokens(s: &str) -> Vec<Token> {
    let mut list = Vec::new();
    let mut c = s.chars().peekable();
    while let Some(ch) = c.next() {
        let mut two = |yes, no| if c.next_if_eq(&'=').is_some() { yes } else { no };
        let sign = match ch {
            _ if ch.is_whitespace() => continue,
            '(' => Some(Open),
            ')' => Some(Close),
            '=' => Some(two(Eq, Eq)),
            '<' => Some(two(Le, Lt)),
            '>' => Some(two(Ge, Gt)),
            '!' => c.next_if_eq(&'=').map(|_| Ne),
            _ => None,
        };
        if let Some(k) = sign {
            list.push(Token::Sign(k, ch.to_string()));
            continue;
        }
        let (mut w, mut plain, mut next) = (String::new(), true, Some(ch));
        while let Some(ch) = next {
            if ch == '\\' {
                w.extend(c.next());
                plain = false;
            } else {
                w.push(ch);
            }
            next = c.next_if(|n| !n.is_whitespace() && !"()=<>!".contains(*n));
        }
        list.push(match keyword(&w).filter(|_| plain) {
            Some(k) => Token::Sign(k, w),
            None => Token::Word(w),
        });
    }
    list
}

fn odd(t: Option<Token>) -> String {
    match t {
        None => "the search ends too early".into(),
        Some(Token::Word(w) | Token::Sign(_, w)) => format!("the search cannot have '{w}' there"),
    }
}

enum Expr {
    /// has this tag, whatever its value
    Has(i64),
    /// has it with one of these values
    One(i64, HashSet<i64>),
    Not(Box<Expr>),
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

impl Expr {
    fn holds(&self, has: &HashSet<Pair>) -> bool {
        match self {
            Expr::Has(t) => has.iter().any(|p| p.0 == *t),
            Expr::One(t, v) => has.iter().any(|p| p.0 == *t && v.contains(&p.1)),
            Expr::Not(e) => !e.holds(has),
            Expr::And(a, b) => a.holds(has) && b.holds(has),
            Expr::Or(a, b) => a.holds(has) || b.holds(has),
        }
    }
}

struct Known<'a> {
    db: &'a Connection,
    missing: Vec<String>,
}

impl Known<'_> {
    fn id(&mut self, what: &str, name: &str) -> Res<i64> {
        let id = self.db.query_row(&format!("SELECT id FROM {what} WHERE name = ?"), [name], |r| r.get(0)).optional().map_err(say)?;
        Ok(id.unwrap_or_else(|| {
            self.missing.push(format!("no such {what} '{name}'"));
            -1
        }))
    }

    /// The values that compare that way: as numbers when what is asked for is one, and as texts otherwise
    fn values(&self, sign: Sign, than: &str) -> Res<HashSet<i64>> {
        let op = match sign {
            Lt => "<",
            Gt => ">",
            Le => "<=",
            _ => ">=",
        };
        let number = than.parse::<f64>().ok().filter(|n| n.is_finite());
        let left = if number.is_some() { "CAST(name AS REAL)" } else { "name" };
        let mut s = self.db.prepare(&format!("SELECT id FROM value WHERE {left} {op} ?")).map_err(say)?;
        let id = |r: &rusqlite::Row| r.get(0);
        let r = match number {
            Some(n) => s.query_map([n], id),
            None => s.query_map([than], id),
        };
        r.map_err(say)?.collect::<Result<_, _>>().map_err(say)
    }
}

struct Parser<'a, 'b> {
    /// the next one is the last
    left: Vec<Token>,
    known: &'a mut Known<'b>,
}

impl Parser<'_, '_> {
    fn take(&mut self, wanted: Sign) -> bool {
        let there = matches!(self.left.last(), Some(Token::Sign(k, _)) if *k == wanted);
        if there {
            self.left.pop();
        }
        there
    }

    fn either(&mut self) -> Res<Expr> {
        let mut e = self.both()?;
        while self.take(Or) {
            e = Expr::Or(Box::new(e), Box::new(self.both()?));
        }
        Ok(e)
    }

    fn both(&mut self) -> Res<Expr> {
        let mut e = self.one()?;
        while self.take(And) || matches!(self.left.last(), Some(Token::Word(_) | Token::Sign(Not | Open, _))) {
            e = Expr::And(Box::new(e), Box::new(self.one()?));
        }
        Ok(e)
    }

    fn one(&mut self) -> Res<Expr> {
        if self.left.len() > 100_000 {
            return Err("the search is too long".into());
        }
        if self.take(Not) {
            return Ok(Expr::Not(Box::new(self.one()?)));
        }
        if self.take(Open) {
            let e = self.either()?;
            return if self.take(Close) { Ok(e) } else { Err(odd(self.left.pop())) };
        }
        let name = match self.left.pop() {
            Some(Token::Word(w)) => w,
            t => return Err(odd(t)),
        };
        let sign = match self.left.last() {
            Some(Token::Sign(k @ (Eq | Ne | Lt | Gt | Le | Ge), _)) => *k,
            _ => return Ok(Expr::Has(self.known.id("tag", &name)?)),
        };
        self.left.pop();
        let value = match self.left.pop() {
            Some(Token::Word(w)) => w,
            t => return Err(odd(t)),
        };
        let tag = self.known.id("tag", &name)?;
        if matches!(sign, Eq | Ne) {
            let e = Expr::One(tag, HashSet::from([self.known.id("value", &value)?]));
            return Ok(if sign == Ne { Expr::Not(Box::new(e)) } else { e });
        }
        Ok(Expr::One(tag, self.known.values(sign, &value)?))
    }
}
