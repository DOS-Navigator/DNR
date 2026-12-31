//! The day of the user: appointments, tasks, contacts and notes. All of it is ordinary files in one folder that other
//! programs can use too:
//!
//!   calendar/NAME/*.ics    appointments and tasks, one in a file (the "vdir" of vdirsyncer, khal and todoman)
//!   contacts/NAME/*.vcf    people, one in a file
//!   notes/*.md             notes
//!
//! dn starts itself again as `dn --tool day FOLDER` and talks to it like to `places`. An item is named by its file and
//! its UID: `calendar/Personal/x.ics#UID`. Times are `2027-01-31T14:00`, by the clock here.

use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::hash::{BuildHasher, Hasher};
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use chrono::{Datelike, Days, Local, NaiveDate, NaiveDateTime, NaiveTime, TimeDelta, Utc, Weekday};

use crate::ical::{self, Block, Line, When, escape, length, repeats, split, unescape, zones};
use crate::places::{Res, free_name, no, pack, safe_name, seconds};
use crate::sync;

struct Held {
    stamp: (u64, Option<SystemTime>),
    /// it had been left alone for a while when it was read, so that a later change has another time
    sure: bool,
    /// from the folder of the day, with /
    name: String,
    blocks: Vec<Block>,
}

type Before = Vec<(PathBuf, Option<Vec<u8>>)>;

pub struct Day {
    home: PathBuf,
    files: BTreeMap<PathBuf, Held>,
    undo: Vec<Before>,
}

type Table = Vec<Vec<String>>;

pub fn table(rows: Table) -> Vec<u8> {
    let mut out = Vec::new();
    for r in rows {
        for (i, w) in r.iter().enumerate() {
            if i > 0 {
                out.push(b'\t')
            }
            pack(&mut out, w.as_bytes())
        }
        out.push(b'\n')
    }
    out
}

fn flag(b: bool) -> String {
    if b { "1" } else { "0" }.into()
}

pub fn new_uid() -> String {
    // the keys of the maps of Rust are random
    let r = || std::collections::hash_map::RandomState::new().build_hasher().finish();
    format!("{:016x}{:016x}", r(), r())
}

/// Written beside it first, so that a file is never half
pub fn put_file(p: &Path, what: &[u8]) -> Res<()> {
    if let Some(d) = p.parent() {
        fs::create_dir_all(d)?
    }
    let new = p.with_file_name(format!(".{}.dn-new", new_uid()));
    let done = fs::write(&new, what).and_then(|_| {
        let mut tries = 0;
        loop {
            match fs::rename(&new, p) {
                Err(e) if cfg!(windows) && tries < 40 && matches!(e.raw_os_error(), Some(5 | 32 | 33)) => {
                    tries += 1;
                    std::thread::sleep(std::time::Duration::from_millis(50))
                }
                r => return r,
            }
        }
    });
    if done.is_err() {
        let _ = fs::remove_file(&new);
    }
    Ok(done?)
}

fn stamp(p: &Path) -> Option<(u64, Option<SystemTime>)> {
    let m = p.metadata().ok()?;
    Some((m.len(), m.modified().ok()))
}

/// Clocks of file systems go in steps, on some disks of two seconds: what is written twice in one step
/// and is as long as before looks unchanged
fn settled(s: &(u64, Option<SystemTime>)) -> bool {
    s.1.and_then(|t| t.elapsed().ok()).is_some_and(|d| d.as_secs() >= 3)
}

fn read_text(p: &Path) -> Res<String> {
    let b = fs::read(p)?;
    // old cards are in the letters of the west
    Ok(String::from_utf8(b).unwrap_or_else(|e| e.into_bytes().iter().map(|&c| c as char).collect()))
}

pub fn is_item(b: &Block) -> bool {
    b.name == "VEVENT" || b.name == "VTODO"
}

pub fn uid_of(b: &Block) -> String {
    match b.text("UID") {
        u if !u.is_empty() => u,
        // some have none; what they say is a name as well
        _ => format!("-{}{}{}", b.text("SUMMARY"), b.text("DTSTART"), b.text("FN")),
    }
}

fn day_of(s: &str) -> Res<NaiveDate> {
    NaiveDate::parse_from_str(s.get(..10).unwrap_or(s), "%Y-%m-%d").or_else(|_| no("request", s))
}

fn same(a: &When, b: &When) -> bool {
    if a.is_day() || b.is_day() { a.local().date() == b.local().date() } else { a.utc() == b.utc() }
}

/// Minutes before, of the first reminder that goes by the start
fn alarm_of(b: &Block) -> Option<i64> {
    b.blocks.iter().filter(|a| a.name == "VALARM").filter_map(|a| a.get("TRIGGER")).filter(|t| t.param("RELATED") != Some("END")).find_map(|t| ical::duration(&t.value)).map(|d| -d.num_minutes())
}

fn birthday(s: &str) -> Option<(Option<i32>, u32, u32)> {
    let s = s.split('T').next()?;
    let digits: String = s.chars().filter(char::is_ascii_digit).collect();
    let n = |s: &str| s.parse::<u32>().ok();
    let (y, m, d) = match digits.len() {
        8 => (n(&digits[..4]).map(|y| y as i32), n(&digits[4..6])?, n(&digits[6..])?),
        4 if s.starts_with('-') => (None, n(&digits[..2])?, n(&digits[2..])?),
        _ => return None,
    };
    // a year that phones write when nobody said one
    let y = y.filter(|y| *y != 1604);
    NaiveDate::from_ymd_opt(2024, m, d).map(|_| (y, m, d))
}

fn full_name(c: &Block) -> String {
    let n = c.text("FN");
    if !n.trim().is_empty() {
        return n.trim().into();
    }
    let parts: Vec<String> = c.get("N").map_or(Vec::new(), |l| split(&l.value, ';').iter().map(|p| unescape(p).trim().to_string()).collect());
    let at = |i: usize| parts.get(i).cloned().unwrap_or_default();
    let n = [at(3), at(1), at(2), at(0), at(4)].iter().filter(|p| !p.is_empty()).cloned().collect::<Vec<_>>().join(" ");
    if !n.is_empty() {
        return n;
    }
    let org = c.text("ORG").replace(';', ", ");
    if org.is_empty() { c.text("EMAIL") } else { org }
}

/// HOME, WORK, CELL, without what only programs want to know
fn kind_of(l: &Line) -> String {
    let all = l.params.iter().filter(|(n, _)| n == "TYPE").flat_map(|(_, v)| v.split(',')).map(|t| t.trim().to_ascii_lowercase());
    let all: Vec<String> = all.filter(|t| !["pref", "internet", "voice", "x400", ""].contains(&&**t)).collect();
    all.join(",")
}

/// An item as seek.rs looks for it: its ID here, its name, everything it says, and its time in seconds since 1970
pub struct Said {
    pub id: String,
    pub kind: &'static str,
    pub title: String,
    pub text: String,
    pub time: i64,
}

pub fn everything(home: &Path) -> Vec<Said> {
    let mut d = Day::open(home.into());
    d.scan();
    let mut all = Vec::new();
    let say = |b: &Block, names: &[&str]| b.lines.iter().filter(|l| names.contains(&&*l.name)).map(|l| l.text().trim_start_matches("mailto:").replace(';', " ").trim().to_string()).filter(|t| !t.is_empty()).collect::<Vec<_>>().join("\n");
    for name in ["VEVENT", "VTODO"] {
        for (h, c, uid, m, _) in d.items(name) {
            let Some(m) = m else { continue };
            let z = zones(c);
            let when = ["DTSTART", "DUE"].iter().find_map(|n| When::read(m.get(n)?, &z));
            // of what comes again the next time matters
            let next = when.and_then(|w| if m.get("RRULE").is_some() { ical::next(m, &w, &z, &When::typed(&Local::now().format("%Y-%m-%dT%H:%M").to_string(), None)?) } else { None }).or(when);
            all.push(Said {
                id: format!("{}#{uid}", h.name),
                kind: if name == "VEVENT" { "event" } else { "task" },
                title: m.text("SUMMARY"),
                text: say(m, &["LOCATION", "DESCRIPTION", "COMMENT", "ORGANIZER", "ATTENDEE", "CATEGORIES", "URL"]),
                time: next.map_or(0, |w| w.utc().timestamp()),
            })
        }
    }
    for h in d.files.values() {
        for c in h.blocks.iter().filter(|b| b.name == "VCARD") {
            all.push(Said {
                id: format!("{}#{}", h.name, uid_of(c)),
                kind: "person",
                title: full_name(c),
                text: say(c, &["ORG", "TITLE", "EMAIL", "TEL", "ADR", "NOTE", "NICKNAME", "CATEGORIES", "URL", "BDAY"]),
                time: h.stamp.1.and_then(|t| crate::places::seconds(Ok(t))).unwrap_or(0),
            })
        }
    }
    all
}

impl Day {
    pub fn open(home: PathBuf) -> Day {
        Day { home, files: BTreeMap::new(), undo: Vec::new() }
    }

    /// Reads what is new or was changed, by anybody
    fn scan(&mut self) {
        let mut seen = HashSet::new();
        for (kind, ends) in [("calendar", ["ics", "ical"]), ("contacts", ["vcf", "vcard"])] {
            let lists = fs::read_dir(self.home.join(kind)).into_iter().flatten().flatten();
            for list in lists.filter(|l| l.path().is_dir()) {
                for f in fs::read_dir(list.path()).into_iter().flatten().flatten() {
                    let p = f.path();
                    let name = f.file_name().to_string_lossy().into_owned();
                    let end = p.extension().unwrap_or_default().to_string_lossy().to_ascii_lowercase();
                    if name.starts_with('.') || !ends.contains(&&*end) {
                        continue;
                    }
                    let Some(now) = stamp(&p) else { continue };
                    if self.files.get(&p).is_none_or(|h| h.stamp != now || !h.sure) {
                        let sure = settled(&now);
                        let Ok(t) = read_text(&p) else { continue };
                        let name = format!("{kind}/{}/{name}", list.file_name().to_string_lossy());
                        self.files.insert(p.clone(), Held { stamp: now, sure, name, blocks: ical::parse(&t) });
                    }
                    seen.insert(p);
                }
            }
        }
        self.files.retain(|p, _| seen.contains(p))
    }

    /// Before the first change of a step: `begin`, and then everything through `write`
    fn begin(&mut self) {
        self.undo.push(Vec::new());
        if self.undo.len() > 100 {
            self.undo.remove(0);
        }
    }

    fn write(&mut self, p: &Path, what: Option<Vec<u8>>) -> Res<()> {
        // somebody else keeps this list, see sync.rs
        if let Some(d) = p.parent().filter(|d| d.join(".readonly").exists()) {
            return no("readonly", d.file_name().unwrap_or_default().to_string_lossy());
        }
        let old = fs::read(p).ok();
        match &what {
            Some(w) => put_file(p, w)?,
            None => fs::remove_file(p)?,
        }
        if let Some(u) = self.undo.last_mut() {
            u.push((p.into(), old))
        }
        self.files.remove(p);
        Ok(())
    }

    fn write_blocks(&mut self, p: &Path, blocks: &[Block]) -> Res<()> {
        let mut s = String::new();
        blocks.iter().for_each(|b| b.write(&mut s));
        self.write(p, Some(s.into_bytes()))
    }

    fn undo(&mut self) -> Res<Vec<u8>> {
        let step = loop {
            match self.undo.pop() {
                Some(s) if s.is_empty() => continue,
                Some(s) => break s,
                None => return no("missing", ""),
            }
        };
        for (p, old) in step.into_iter().rev() {
            match old {
                Some(b) => put_file(&p, &b)?,
                None => fs::remove_file(&p)?,
            }
        }
        Ok(Vec::new())
    }

    fn list_of(name: &str) -> String {
        name.split('/').nth(1).unwrap_or("").into()
    }

    /// The file and what is in it, and the UID that is meant
    fn find(&self, id: &str) -> Res<(PathBuf, Vec<Block>, String)> {
        let (file, uid) = id.split_once('#').unwrap_or((id, ""));
        match self.files.iter().find(|(_, h)| h.name == file) {
            Some((p, h)) => Ok((p.clone(), h.blocks.clone(), uid.into())),
            None => no("missing", id),
        }
    }

    /// Every item with its exceptions: file, calendar, UID, the item, those that are another way on one day
    fn items<'a>(&'a self, kind: &'a str) -> impl Iterator<Item = (&'a Held, &'a Block, String, Option<&'a Block>, Vec<&'a Block>)> {
        self.files.values().flat_map(move |h| {
            h.blocks.iter().filter(|b| b.name == "VCALENDAR").flat_map(move |c| {
                let mut by: Vec<(String, Option<&Block>, Vec<&Block>)> = Vec::new();
                for b in c.blocks.iter().filter(|b| b.name == kind) {
                    let uid = uid_of(b);
                    let i = by.iter().position(|x| x.0 == uid).unwrap_or_else(|| {
                        by.push((uid, None, Vec::new()));
                        by.len() - 1
                    });
                    if b.get("RECURRENCE-ID").is_some() { by[i].2.push(b) } else { by[i].1 = Some(b) }
                }
                by.into_iter().map(move |(u, m, o)| (h, c, u, m, o))
            })
        })
    }

    /// Appointments that touch these days: how they come, when, and until when
    fn times<'a>(&'a self, from: NaiveDateTime, to: NaiveDateTime, each: &mut dyn FnMut(&'a Held, &str, &'a Block, When, TimeDelta, Option<When>)) {
        for (h, c, uid, master, others) in self.items("VEVENT") {
            let z = zones(c);
            let away: Vec<When> = others.iter().filter_map(|o| When::read(o.get("RECURRENCE-ID")?, &z)).collect();
            let touches = |s: &When, len: TimeDelta| {
                let a = s.local();
                a < to && (a + len > from || a >= from)
            };
            if let Some(m) = master
                && let Some(start) = m.get("DTSTART").and_then(|l| When::read(l, &z))
                && m.text("STATUS") != "CANCELLED"
            {
                let len = length(m, &start, &z);
                let again = m.get("RRULE").is_some() || m.get("RDATE").is_some();
                let all = if again { repeats(m, &start, &z, from - len, to) } else { vec![start] };
                for s in all {
                    if touches(&s, len) && !away.iter().any(|a| same(a, &s)) {
                        each(h, &uid, m, s, len, again.then_some(s))
                    }
                }
            }
            for o in others {
                let Some(start) = o.get("DTSTART").and_then(|l| When::read(l, &z)) else { continue };
                let len = length(o, &start, &z);
                if o.text("STATUS") != "CANCELLED" && touches(&start, len) {
                    each(h, &uid, o, start, len, o.get("RECURRENCE-ID").and_then(|l| When::read(l, &z)))
                }
            }
        }
    }

    /// KIND ID WHICH START END ALL-DAY REPEATS DONE TITLE PLACE LIST REMINDER; kinds: e appointment, t task (with its
    /// priority for the place), b birthday (with the age)
    fn agenda(&self, from: NaiveDate, to: NaiveDate) -> Vec<u8> {
        let (a, b) = (from.and_time(NaiveTime::MIN), to.and_time(NaiveTime::MIN));
        let mut rows: Vec<(NaiveDateTime, u8, Vec<String>)> = Vec::new();
        self.times(a, b, &mut |h, uid, i, s, len, which| {
            let end = if s.is_day() { s.plus((len - TimeDelta::days(1)).max(TimeDelta::zero())) } else { s.plus(len) };
            rows.push((
                s.local(),
                !s.is_day() as u8,
                vec![
                    "e".into(),
                    format!("{}#{uid}", h.name),
                    which.map_or(String::new(), |w| w.show()),
                    s.show(),
                    end.show(),
                    flag(s.is_day()),
                    flag(which.is_some()),
                    flag(false),
                    i.text("SUMMARY"),
                    i.text("LOCATION"),
                    Day::list_of(&h.name),
                    alarm_of(i).map_or(String::new(), |m| m.to_string()),
                ],
            ))
        });
        let today = Local::now().date_naive();
        for (h, c, uid, m, _) in self.items("VTODO") {
            let Some(m) = m else { continue };
            let Some(due) = m.get("DUE").and_then(|l| When::read(l, &zones(c))) else { continue };
            let done = is_done(m);
            let t = due.local();
            // what is late is a matter of today
            let late = !done && t.date() < today && from <= today && today < to;
            if t >= a && t < b || late {
                rows.push((
                    if late { a.max(today.and_time(NaiveTime::MIN)) } else { t },
                    2,
                    vec!["t".into(), format!("{}#{uid}", h.name), String::new(), due.show(), due.show(), flag(due.is_day()), flag(m.get("RRULE").is_some()), flag(done), m.text("SUMMARY"), m.text("PRIORITY"), Day::list_of(&h.name), alarm_of(m).map_or(String::new(), |m| m.to_string())],
                ))
            }
        }
        for (h, c) in self.cards() {
            let Some((year, m, d)) = birthday(&c.text("BDAY")) else { continue };
            for y in from.year()..=to.year() {
                // who was born on 29 February has a birthday every year
                let Some(day) = NaiveDate::from_ymd_opt(y, m, d).or_else(|| NaiveDate::from_ymd_opt(y, 3, 1)) else { continue };
                if day >= from && day < to && year.is_none_or(|b| b <= y) {
                    let s = day.format("%Y-%m-%d").to_string();
                    let age = year.map_or(String::new(), |b| (y - b).to_string());
                    rows.push((day.and_time(NaiveTime::MIN), 0, vec!["b".into(), format!("{}#{}", h.name, uid_of(c)), String::new(), s.clone(), s, flag(true), flag(true), flag(false), full_name(c), age, Day::list_of(&h.name), String::new()]))
                }
            }
        }
        rows.sort_by(|x, y| (x.0.date(), x.1.min(1), x.0, x.1, &x.2[8]).cmp(&(y.0.date(), y.1.min(1), y.0, y.1, &y.2[8])));
        table(rows.into_iter().map(|r| r.2).collect())
    }

    /// ID DONE PRIORITY DUE START TITLE LIST REPEATS NOTES FINISHED
    fn tasks(&self) -> Vec<u8> {
        let mut rows: Table = Vec::new();
        for (h, c, uid, m, _) in self.items("VTODO") {
            let Some(m) = m else { continue };
            let z = zones(c);
            let when = |n: &str| m.get(n).and_then(|l| When::read(l, &z)).map_or(String::new(), |w| w.show());
            rows.push(vec![
                format!("{}#{uid}", h.name),
                flag(is_done(m)),
                m.text("PRIORITY").parse::<u8>().unwrap_or(0).min(9).to_string(),
                when("DUE"),
                when("DTSTART"),
                m.text("SUMMARY"),
                Day::list_of(&h.name),
                flag(m.get("RRULE").is_some()),
                m.text("DESCRIPTION"),
                when("COMPLETED"),
            ])
        }
        let key = |r: &Vec<String>| (r[1].clone(), if r[3].is_empty() { "9999".into() } else { r[3].clone() }, r[2].parse::<u8>().unwrap_or(0).wrapping_sub(1), r[5].to_lowercase());
        rows.sort_by(|a, b| if a[1] == "1" && b[1] == "1" { b[9].cmp(&a[9]) } else { key(a).cmp(&key(b)) });
        table(rows)
    }

    fn cards(&self) -> impl Iterator<Item = (&Held, &Block)> {
        self.files.values().flat_map(|h| h.blocks.iter().filter(|b| b.name == "VCARD").map(move |c| (h, c)))
    }

    /// ID NAME COMPANY MAIL PHONE LIST, of those that have all of these words
    fn people(&self, words: &str) -> Vec<u8> {
        let words: Vec<String> = words.to_lowercase().split_whitespace().map(String::from).collect();
        let mut rows: Table = Vec::new();
        for (h, c) in self.cards() {
            let name = full_name(c);
            if !words.is_empty() {
                let mut all = name.to_lowercase();
                for l in c.lines.iter().filter(|l| ["N", "ORG", "TITLE", "EMAIL", "TEL", "ADR", "NOTE", "NICKNAME", "CATEGORIES", "URL"].contains(&&*l.name)) {
                    all.push('\n');
                    all.push_str(&l.text().to_lowercase());
                    if l.name == "TEL" {
                        all.push('\n');
                        all.extend(l.value.chars().filter(|c| c.is_ascii_digit() || *c == '+'))
                    }
                }
                if !words.iter().all(|w| all.contains(w)) {
                    continue;
                }
            }
            rows.push(vec![format!("{}#{}", h.name, uid_of(c)), name, c.text("ORG").trim_matches(';').replace(';', ", "), c.text("EMAIL"), c.text("TEL").trim_start_matches("tel:").into(), Day::list_of(&h.name)])
        }
        rows.sort_by_key(|r| r[1].to_lowercase());
        table(rows)
    }

    /// Everything about one: KEY VALUE for appointments and tasks, KEY KIND VALUE for people
    fn show(&self, id: &str, which: &str) -> Res<Vec<u8>> {
        let (_, blocks, uid) = self.find(id)?;
        let mut rows: Table = vec![vec!["list".into(), Day::list_of(id)]];
        for c in &blocks {
            if c.name == "VCARD" && uid_of(c) == uid {
                rows.clear();
                rows.push(vec!["list".into(), String::new(), Day::list_of(id)]);
                rows.push(vec!["name".into(), String::new(), full_name(c)]);
                for l in &c.lines {
                    let key = match &*l.name {
                        "ORG" => "company",
                        "TITLE" => "job",
                        "EMAIL" => "mail",
                        "TEL" => "phone",
                        "ADR" => "address",
                        "BDAY" => "birthday",
                        "URL" => "web",
                        "NICKNAME" => "nickname",
                        "NOTE" => "notes",
                        _ => continue,
                    };
                    let v = match key {
                        "address" => split(&l.value, ';').iter().map(|p| unescape(p).trim().to_string()).filter(|p| !p.is_empty()).collect::<Vec<_>>().join(", "),
                        "company" => l.text().trim_matches(';').replace(';', ", "),
                        "phone" => l.text().trim_start_matches("tel:").into(),
                        "birthday" => match birthday(&l.value) {
                            Some((Some(y), m, d)) => format!("{y:04}-{m:02}-{d:02}"),
                            Some((None, m, d)) => format!("--{m:02}-{d:02}"),
                            None => l.text(),
                        },
                        _ => l.text(),
                    };
                    if !v.is_empty() {
                        rows.push(vec![key.into(), kind_of(l), v])
                    }
                }
                return Ok(table(rows));
            }
            let z = zones(c);
            let of: Vec<&Block> = c.blocks.iter().filter(|b| is_item(b) && uid_of(b) == uid).collect();
            let Some(master) = of.iter().find(|b| b.get("RECURRENCE-ID").is_none()).or(of.first()) else { continue };
            let day = When::typed(which, None);
            let other = day.and_then(|d| of.iter().find(|b| b.get("RECURRENCE-ID").and_then(|l| When::read(l, &z)).is_some_and(|r| r.show() == d.show())));
            let b = other.unwrap_or(master);
            let mut add = |k: &str, v: String| rows.push(vec![k.into(), v]);
            add("kind", if b.name == "VTODO" { "t" } else { "e" }.into());
            add("title", b.text("SUMMARY"));
            if let Some(s) = b.get("DTSTART").and_then(|l| When::read(l, &z)) {
                let len = length(b, &s, &z);
                // the one of that day, when it is like all the others
                let s = match (day, other) {
                    (Some(d), None) if s.is_day() => When::Day(d.local().date()),
                    (Some(d), None) => When::Float(d.local()),
                    _ => s,
                };
                add("start", s.show());
                if b.name == "VEVENT" {
                    let end = if s.is_day() { s.plus((len - TimeDelta::days(1)).max(TimeDelta::zero())) } else { s.plus(len) };
                    add("end", end.show())
                }
                add("allday", flag(s.is_day()));
                add("zone", s.zone().map_or(String::new(), |z| z.name().into()))
            }
            if b.name == "VTODO" {
                add("due", b.get("DUE").and_then(|l| When::read(l, &z)).map_or(String::new(), |w| w.show()));
                add("priority", b.text("PRIORITY"));
                add("done", flag(is_done(b)))
            }
            add("place", b.text("LOCATION"));
            add("notes", b.text("DESCRIPTION"));
            add("web", b.text("URL"));
            add("repeat", master.get("RRULE").map_or(String::new(), |l| l.value.clone()));
            add("reminder", alarm_of(b).map_or(String::new(), |m| m.to_string()));
            for l in b.all("ORGANIZER").chain(b.all("ATTENDEE")) {
                let mail = l.value.trim_start_matches("mailto:").trim_start_matches("MAILTO:");
                let state = l.param("PARTSTAT").unwrap_or("").to_ascii_lowercase();
                add(if l.name == "ORGANIZER" { "organizer" } else { "guest" }, format!("{} <{mail}> {state}", l.param("CN").unwrap_or("")).trim().into())
            }
            return Ok(table(rows));
        }
        no("missing", id)
    }

    /// A list is a folder, and has a name that can be one. Without a name it is Personal, or the first that is there
    fn folder(&self, kind: &str, list: &str) -> PathBuf {
        let list = list.trim().trim_start_matches('.');
        let there = || {
            let all = fs::read_dir(self.home.join(kind)).into_iter().flatten().flatten().filter(|d| d.path().is_dir());
            all.map(|d| d.file_name().to_string_lossy().into_owned()).filter(|n| !n.starts_with('.')).min_by_key(|n| (n != "Personal", n.to_lowercase()))
        };
        let list = if list.is_empty() { there().unwrap_or("Personal".into()) } else { safe_name(list) };
        self.home.join(kind).join(list)
    }

    /// One line as it was typed: KIND (e, t or empty for what fits) LIST DAY TEXT. Gives KIND ID. Something without a
    /// time is on DAY, or a task when there is no DAY.
    fn new_item(&mut self, kind: &str, list: &str, day: &str, text: &str) -> Res<Vec<u8>> {
        let day = if day.is_empty() { None } else { Some(day_of(day)?) };
        let q = quick(text, Local::now().naive_local(), day);
        let [mut start, end, title, place, priority, own, again] = <[String; 7]>::try_from(q).unwrap_or_default();
        let kind = if kind.is_empty() { if start.is_empty() { "t" } else { "e" } } else { kind };
        if kind == "e" && start.is_empty() {
            return no("when", "");
        }
        let list = if own.is_empty() { list } else { &*own };
        let mut say = vec!["title".to_string(), title];
        let mut add = |k: &str, v: String| {
            if !v.is_empty() {
                say.extend([k.to_string(), v])
            }
        };
        add("place", place);
        add("repeat", again.clone());
        if kind == "t" {
            // what is to be done every day begins now
            if start.is_empty() && !again.is_empty() {
                start = When::Day(Local::now().date_naive()).show()
            }
            add("due", start);
            add("priority", priority)
        } else {
            add("start", start);
            add("end", end)
        }
        let mut out = format!("{kind}\t").into_bytes();
        out.extend(self.save(kind, "", "", list, &say)?);
        Ok(out)
    }

    /// Changes one or makes a new one. Only what is said changes. Gives its ID.
    fn save(&mut self, kind: &str, id: &str, which: &str, list: &str, say: &[String]) -> Res<Vec<u8>> {
        let mut say: Vec<String> = say.to_vec();
        // the time as one types it
        if let Some(i) = say.iter().step_by(2).position(|k| k == "when").map(|i| i * 2) {
            let text = say.get(i + 1).cloned().unwrap_or_default();
            let mut q = quick(&text, Local::now().naive_local(), None);
            if !q[2].is_empty() || !q[3].is_empty() || q[0].is_empty() && !text.trim().is_empty() {
                return no("when", text);
            }
            say.drain(i..(i + 2).min(say.len()));
            if !q[6].is_empty() {
                say.extend(["repeat".into(), q[6].clone()])
            }
            if kind == "t" {
                say.extend(["due".into(), q.swap_remove(0)])
            } else {
                say.extend(["start".into(), q[0].clone(), "end".into(), q[1].clone()])
            }
        }
        let what: Vec<(&str, &str)> = say.chunks(2).map(|p| (&*p[0], p.get(1).map_or("", |v| &**v))).collect();
        let (file, mut blocks, uid) = if id.is_empty() {
            let uid = new_uid();
            let mut c = Block::new("VCALENDAR");
            c.lines = vec![Line::new("VERSION", "2.0"), Line::new("PRODID", "-//DOS Navigator Revived//EN")];
            let mut b = Block::new(if kind == "t" { "VTODO" } else { "VEVENT" });
            b.lines = vec![Line::new("UID", &*uid), When::At(now()).line("CREATED")];
            c.blocks.push(b);
            (self.folder("calendar", list).join(format!("{uid}.ics")), vec![c], uid)
        } else {
            self.find(id)?
        };
        let Some(c) = blocks.iter_mut().find(|c| c.blocks.iter().any(|b| is_item(b) && uid_of(b) == uid)) else { return no("missing", id) };
        let z: Vec<Block> = zones(c).into_iter().cloned().collect();
        let z: Vec<&Block> = z.iter().collect();
        let one = When::typed(which, None);
        let mut at = c.blocks.iter().position(|b| is_item(b) && uid_of(b) == uid && b.get("RECURRENCE-ID").is_none()).unwrap_or_else(|| c.blocks.iter().position(|b| is_item(b) && uid_of(b) == uid).unwrap());
        if let Some(d) = one {
            let is = |b: &Block| is_item(b) && uid_of(b) == uid && b.get("RECURRENCE-ID").and_then(|l| When::read(l, &z)).is_some_and(|r| r.show() == d.show());
            at = match c.blocks.iter().position(is) {
                Some(i) => i,
                None => {
                    // only this one gets another way
                    let mut b = c.blocks[at].clone();
                    let Some(first) = b.get("DTSTART").and_then(|l| When::read(l, &z)) else { return no("missing", which) };
                    let len = length(&b, &first, &z);
                    let Some(s) = that_day(&b, &first, &z, &d) else { return no("missing", which) };
                    b.drop_all(&["RRULE", "RDATE", "EXDATE", "DURATION"]);
                    b.set(s.line("DTSTART"));
                    b.set(s.plus(len).line("DTEND"));
                    b.set(s.line("RECURRENCE-ID"));
                    c.blocks.push(b);
                    c.blocks.len() - 1
                }
            }
        }
        let old = c.blocks[at].get("DTSTART").or(c.blocks[at].get("DUE")).and_then(|l| When::read(l, &z));
        // it stays in the zone it was made for
        let zone = old.and_then(|w| w.zone()).filter(|t| *t != chrono_tz::Tz::UTC).or_else(ical::here);
        let b = &mut c.blocks[at];
        for &(k, v) in &what {
            match k {
                "title" => b.set_text("SUMMARY", v),
                "place" => b.set_text("LOCATION", v),
                "notes" => b.set_text("DESCRIPTION", v),
                "web" => b.set(Line::new("URL", v)),
                "priority" => b.set(Line::new("PRIORITY", if v == "0" { "" } else { v })),
                "repeat" if one.is_none() => b.set(Line::new("RRULE", v)),
                "due" => match When::typed(v, zone) {
                    Some(w) => {
                        b.set(w.line("DUE"));
                        // a rule counts from the start
                        if b.get("RRULE").is_some() || what.iter().any(|(k, v)| *k == "repeat" && !v.is_empty()) {
                            b.set(w.line("DTSTART"))
                        }
                    }
                    None if v.is_empty() => b.drop_all(&["DUE", "RRULE", "DTSTART", "DURATION"]),
                    None => return no("request", v),
                },
                "reminder" => {
                    b.blocks.retain(|a| a.name != "VALARM" || a.get("TRIGGER").is_none_or(|t| ical::duration(&t.value).is_none()));
                    if let Ok(m) = v.parse::<i64>() {
                        let mut a = Block::new("VALARM");
                        a.lines = vec![Line::new("ACTION", "DISPLAY"), Line::new("DESCRIPTION", escape(&b.text("SUMMARY"))), Line::new("TRIGGER", format!("{}PT{}M", if m > 0 { "-" } else { "" }, m.abs()))];
                        b.blocks.push(a)
                    }
                }
                _ => {}
            }
        }
        let said = |k: &str| what.iter().find(|x| x.0 == k).map(|x| x.1);
        if let Some(v) = said("start") {
            let Some(s) = When::typed(v, zone) else { return no("request", v) };
            let Some(e) = (match said("end") {
                Some(e) => When::typed(e, zone),
                None => Some(s),
            }) else {
                return no("request", said("end").unwrap_or(""));
            };
            if s.is_day() != e.is_day() || e.local() < s.local() {
                return no("order", said("end").unwrap_or(""));
            }
            let e = if s.is_day() { e.plus(TimeDelta::days(1)) } else { e };
            b.drop_all(&["DURATION"]);
            b.set(s.line("DTSTART"));
            b.set(e.line("DTEND"));
            // the days that were left out go with it
            if let (Some(o), None) = (old, one)
                && b.get("RRULE").is_some()
                && !same(&o, &s)
            {
                let by = s.local() - o.local();
                let move_ = |l: &Line, name: &str| When::read(l, &z).map(|w| if s.is_day() { When::Day((w.local() + by).date()) } else { When::typed(&w.plus(by).show(), zone).unwrap_or(w) }.line(name));
                for l in b.lines.iter_mut().filter(|l| l.name == "EXDATE") {
                    let all: Vec<Line> = l.value.split(',').filter_map(|v| move_(&Line { value: v.into(), ..l.clone() }, "EXDATE")).collect();
                    if let Some(first) = all.first() {
                        *l = Line { value: all.iter().map(|l| &*l.value).collect::<Vec<_>>().join(","), ..first.clone() }
                    }
                }
                for o in c.blocks.iter_mut().filter(|b| is_item(b) && uid_of(b) == uid) {
                    if let Some(l) = o.get("RECURRENCE-ID").and_then(|l| move_(l, "RECURRENCE-ID")) {
                        o.set(l)
                    }
                }
            }
        }
        let b = &mut c.blocks[at];
        if b.text("SUMMARY").trim().is_empty() {
            return no("noname", "");
        }
        touch(b);
        add_zones(c);
        // into another list
        let to = if id.is_empty() || list.is_empty() || Day::list_of(id) == list { file.clone() } else { free_name(self.folder("calendar", list).join(file.file_name().unwrap_or_default())) };
        self.begin();
        self.write_blocks(&to, &blocks)?;
        if to != file {
            self.write(&file, None)?
        }
        Ok(self.id(&to, &uid).into_bytes())
    }

    fn id(&self, p: &Path, uid: &str) -> String {
        let rest = p.strip_prefix(&self.home).unwrap_or(p);
        format!("{}#{uid}", rest.components().map(|c| c.as_os_str().to_string_lossy()).collect::<Vec<_>>().join("/"))
    }

    fn save_person(&mut self, id: &str, list: &str, say: &[String]) -> Res<Vec<u8>> {
        let (file, mut blocks, uid) = if id.is_empty() {
            let uid = new_uid();
            let mut c = Block::new("VCARD");
            c.lines = vec![Line::new("VERSION", "3.0"), Line::new("PRODID", "-//DOS Navigator Revived//EN"), Line::new("UID", &*uid)];
            (self.folder("contacts", list).join(format!("{uid}.vcf")), vec![c], uid)
        } else {
            self.find(id)?
        };
        let Some(c) = blocks.iter_mut().find(|c| c.name == "VCARD" && uid_of(c) == uid) else { return no("missing", id) };
        let old = c.clone();
        // what can be there more than once is said as a whole
        for (k, n) in [("mail", "EMAIL"), ("phone", "TEL"), ("address", "ADR"), ("web", "URL")] {
            if say.chunks(3).any(|p| p[0] == k) {
                c.drop_all(&[n])
            }
        }
        for p in say.chunks(3) {
            let [k, kind, v] = p else { return no("request", "") };
            let v = v.trim();
            let mut many = |name: &str, value: String| {
                if v.is_empty() {
                    return;
                }
                // it is the one that was there, with all that others say about it
                let was = old.all(name).find(|l| l.value == value || name == "ADR" && split(&l.value, ';').iter().map(|p| unescape(p).trim().to_string()).filter(|p| !p.is_empty()).collect::<Vec<_>>().join(", ") == v);
                let mut l = was.cloned().unwrap_or_else(|| Line::new(name, value));
                if kind_of(&l) != *kind {
                    l.params.retain(|(n, _)| n != "TYPE");
                    if !kind.is_empty() {
                        l.params.push(("TYPE".into(), kind.to_ascii_uppercase()))
                    }
                }
                c.lines.push(l)
            };
            match &**k {
                "mail" => many("EMAIL", escape(v)),
                "phone" => many("TEL", escape(v)),
                "address" => many("ADR", format!(";;{};;;;", escape(v))),
                "web" => many("URL", v.into()),
                "company" => {
                    let parts = v.split(", ").map(escape).collect::<Vec<_>>().join(";");
                    c.set(Line::new("ORG", parts))
                }
                "job" => c.set_text("TITLE", v),
                "nickname" => c.set_text("NICKNAME", v),
                "notes" => c.set_text("NOTE", v),
                "birthday" => match v {
                    "" => c.drop_all(&["BDAY"]),
                    v if birthday(v).is_some() => c.set(Line::new("BDAY", v)),
                    v => return no("request", v),
                },
                "name" if v != full_name(&old) || c.get("N").is_none() => {
                    c.set_text("FN", v);
                    let (first, last) = v.rsplit_once(' ').unwrap_or((v, ""));
                    c.set(Line::new("N", format!("{};{};;;", escape(last), escape(first))))
                }
                _ => {}
            }
        }
        if full_name(c).is_empty() {
            return no("noname", "");
        }
        if c.get("FN").is_none() {
            let n = full_name(c);
            c.set_text("FN", &n)
        }
        c.set(Line::new("REV", Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string()));
        let to = if id.is_empty() || list.is_empty() || Day::list_of(id) == list { file.clone() } else { free_name(self.folder("contacts", list).join(file.file_name().unwrap_or_default())) };
        self.begin();
        self.write_blocks(&to, &blocks)?;
        if to != file {
            self.write(&file, None)?
        }
        Ok(self.id(&to, &uid).into_bytes())
    }

    /// A task is done, or not. One that comes again moves on to its next day, which is what this gives.
    fn done(&mut self, id: &str, yes: bool) -> Res<Vec<u8>> {
        let (file, mut blocks, uid) = self.find(id)?;
        let Some(c) = blocks.iter_mut().find(|c| c.blocks.iter().any(|b| b.name == "VTODO" && uid_of(b) == uid)) else { return no("missing", id) };
        let z: Vec<Block> = zones(c).into_iter().cloned().collect();
        let z: Vec<&Block> = z.iter().collect();
        let b = c.blocks.iter_mut().find(|b| b.name == "VTODO" && uid_of(b) == uid).unwrap();
        let mut next = String::new();
        let due = b.get("DUE").and_then(|l| When::read(l, &z));
        let start = b.get("DTSTART").and_then(|l| When::read(l, &z)).or(due);
        let coming = match (yes && b.get("RRULE").is_some(), start) {
            (true, Some(s)) => ical::next(b, &s, &z, &s).map(|n| (s, n)),
            _ => None,
        };
        if let Some((s, n)) = coming {
            // the rest of a rule with a number
            if let Some(l) = b.lines.iter_mut().find(|l| l.name == "RRULE") {
                let count = |p: &str| p.strip_prefix("COUNT=").and_then(|n| n.parse::<u32>().ok());
                l.value = l.value.split(';').map(|p| count(p).map_or(p.to_string(), |n| format!("COUNT={}", n.saturating_sub(1).max(1)))).collect::<Vec<_>>().join(";")
            }
            if b.get("DTSTART").is_some() {
                b.set(n.line("DTSTART"))
            }
            let d = due.map_or(n, |d| n.plus(d.local() - s.local()));
            b.set(d.line("DUE"));
            next = d.show()
        } else if yes {
            b.set(Line::new("STATUS", "COMPLETED"));
            b.set(Line::new("PERCENT-COMPLETE", "100"));
            b.set(When::At(now()).line("COMPLETED"))
        } else {
            b.set(Line::new("STATUS", "NEEDS-ACTION"));
            b.drop_all(&["COMPLETED", "PERCENT-COMPLETE"])
        }
        touch(b);
        self.begin();
        self.write_blocks(&file, &blocks)?;
        Ok(next.into_bytes())
    }

    /// Removes it; of one that repeats only the one of a day when that is said
    fn remove(&mut self, id: &str, which: &str) -> Res<Vec<u8>> {
        let (file, mut blocks, uid) = self.find(id)?;
        let one = When::typed(which, None);
        let mut found = false;
        for c in blocks.iter_mut() {
            if !c.blocks.iter().any(|b| is_item(b) && uid_of(b) == uid) {
                continue;
            }
            found = true;
            let z: Vec<Block> = zones(c).into_iter().cloned().collect();
            let z: Vec<&Block> = z.iter().collect();
            let Some(d) = one else {
                c.blocks.retain(|b| !is_item(b) || uid_of(b) != uid);
                continue;
            };
            c.blocks.retain(|b| !is_item(b) || uid_of(b) != uid || b.get("RECURRENCE-ID").and_then(|l| When::read(l, &z)).is_none_or(|r| r.show() != d.show()));
            if let Some(b) = c.blocks.iter_mut().find(|b| is_item(b) && uid_of(b) == uid)
                && let Some(first) = b.get("DTSTART").and_then(|l| When::read(l, &z))
                && let Some(s) = that_day(b, &first, &z, &d)
            {
                b.lines.push(s.line("EXDATE"));
                touch(b)
            }
        }
        let n = blocks.len();
        blocks.retain(|c| c.name != "VCARD" || uid_of(c) != uid);
        if !found && blocks.len() == n {
            return no("missing", id);
        }
        self.begin();
        let empty = blocks.iter().all(|c| c.name == "VCALENDAR" && !c.blocks.iter().any(|b| b.name.starts_with('V') && b.name != "VTIMEZONE"));
        if empty { self.write(&file, None)? } else { self.write_blocks(&file, &blocks)? }
        Ok(Vec::new())
    }

    /// Reminders between these two times: AT KIND ID TITLE START
    fn reminders(&self, from: NaiveDateTime, to: NaiveDateTime) -> Vec<u8> {
        let mut rows: Table = Vec::new();
        let mut look = |id: String, b: &Block, s: &When, len: TimeDelta| {
            for a in b.blocks.iter().filter(|a| a.name == "VALARM") {
                let Some(t) = a.get("TRIGGER") else { continue };
                let at = match ical::duration(&t.value) {
                    // of a whole day it is counted from its first minute
                    Some(d) => s.local() + if t.param("RELATED") == Some("END") { len } else { TimeDelta::zero() } + d,
                    None => match When::read(t, &[]) {
                        Some(w) => w.local(),
                        None => continue,
                    },
                };
                if at >= from && at < to {
                    rows.push(vec![at.format("%Y-%m-%dT%H:%M").to_string(), if b.name == "VTODO" { "t" } else { "e" }.into(), id.clone(), b.text("SUMMARY"), s.show()])
                }
            }
        };
        // nobody is reminded of something more than a month before
        self.times(from - TimeDelta::days(1), to + TimeDelta::days(31), &mut |h, uid, b, s, len, _| look(format!("{}#{uid}", h.name), b, &s, len));
        for (h, c, uid, m, _) in self.items("VTODO") {
            if let Some(m) = m.filter(|m| !is_done(m))
                && let Some(d) = m.get("DUE").or(m.get("DTSTART")).and_then(|l| When::read(l, &zones(c)))
            {
                look(format!("{}#{uid}", h.name), m, &d, TimeDelta::zero())
            }
        }
        rows.sort();
        table(rows)
    }

    /// Takes the items of a file from elsewhere into a list. Those that are there stay as they are. NEW THERE
    fn import(&mut self, file: &Path, list: &str) -> Res<Vec<u8>> {
        let blocks = ical::parse(&read_text(file)?);
        let have: HashSet<String> = self.files.values().flat_map(|h| h.blocks.iter()).flat_map(|c| if c.name == "VCARD" { vec![uid_of(c)] } else { c.blocks.iter().filter(|b| is_item(b)).map(uid_of).collect() }).collect();
        let mut new: Vec<(PathBuf, Block)> = Vec::new();
        let mut there = 0;
        let all = pieces(blocks);
        let any = !all.is_empty();
        for (contacts, uid, b) in all {
            let (kind, end) = if contacts { ("contacts", "vcf") } else { ("calendar", "ics") };
            if have.contains(&uid) { there += 1 } else { new.push((self.folder(kind, list).join(format!("{}.{end}", file_name(&uid))), b)) }
        }
        if !any {
            return no("format", file.file_name().unwrap_or_default().to_string_lossy());
        }
        self.begin();
        let n = new.len();
        for (p, b) in new {
            let p = free_name(p);
            self.write_blocks(&p, &[b])?
        }
        Ok(format!("{n}\t{there}").into_bytes())
    }

    /// KIND NAME COLOUR ITEMS, for calendars (c) and contacts (p)
    fn lists(&self) -> Vec<u8> {
        let mut rows: Table = Vec::new();
        for (kind, k) in [("calendar", "c"), ("contacts", "p")] {
            let mut all: Vec<_> = fs::read_dir(self.home.join(kind)).into_iter().flatten().flatten().filter(|d| d.path().is_dir()).collect();
            all.sort_by_key(|d| d.file_name().to_string_lossy().to_lowercase());
            for d in all {
                let name = d.file_name().to_string_lossy().into_owned();
                if name.starts_with('.') {
                    continue;
                }
                let colour = fs::read_to_string(d.path().join("color")).unwrap_or_default().trim().to_string();
                let front = format!("{kind}/{name}/");
                rows.push(vec![k.into(), name, colour, self.files.values().filter(|h| h.name.starts_with(&front)).count().to_string()])
            }
        }
        table(rows)
    }

    /// FILE TITLE TIME TEXT of the notes that have all of these words, the last changed first
    fn notes(&self, words: &str) -> Res<Vec<u8>> {
        let words: Vec<String> = words.to_lowercase().split_whitespace().map(String::from).collect();
        let mut todo = vec![self.home.join("notes")];
        let mut rows: Vec<(i64, Vec<String>)> = Vec::new();
        while let Some(d) = todo.pop() {
            for f in fs::read_dir(&d).into_iter().flatten().flatten() {
                let p = f.path();
                let name = f.file_name().to_string_lossy().into_owned();
                if name.starts_with('.') {
                    continue;
                }
                if p.is_dir() {
                    todo.push(p);
                    continue;
                }
                let end = p.extension().unwrap_or_default().to_string_lossy().to_ascii_lowercase();
                if !["md", "txt", "org", "markdown"].contains(&&*end) {
                    continue;
                }
                let Ok(t) = read_text(&p) else { continue };
                let stem = p.file_stem().unwrap_or_default().to_string_lossy().into_owned();
                let mut lines = t.lines().map(str::trim).filter(|l| !l.is_empty() && *l != "---");
                let title = t.lines().find_map(|l| l.strip_prefix("# ")).map_or(stem.clone(), |l| l.trim().into());
                if !words.is_empty() {
                    let all = format!("{stem}\n{t}").to_lowercase();
                    if !words.iter().all(|w| all.contains(w)) {
                        continue;
                    }
                }
                // the line that was looked for, or the first that is not the title
                let hit = words.first().and_then(|w| t.lines().find(|l| l.to_lowercase().contains(w) && l.trim_start_matches(['#', ' ']) != title));
                let line = hit.or_else(|| lines.find(|l| l.trim_start_matches(['#', ' ']) != title)).unwrap_or("").trim();
                let time = seconds(f.metadata().and_then(|m| m.modified())).unwrap_or(0);
                rows.push((time, vec![p.to_string_lossy().into_owned(), title, time.to_string(), line.chars().take(200).collect()]))
            }
        }
        rows.sort_by(|a, b| (b.0, &a.1[1]).cmp(&(a.0, &b.1[1])));
        Ok(table(rows.into_iter().map(|r| r.1).collect()))
    }

    /// The file of a new note, or the one for a day, which may be there
    fn note(&mut self, title: &str, day: Option<NaiveDate>) -> Res<Vec<u8>> {
        let notes = self.home.join("notes");
        let p = match day {
            Some(d) => {
                let p = notes.join("days").join(d.format("%Y-%m-%d.md").to_string());
                if p.exists() {
                    return Ok(crate::places::bytes(p.as_os_str()));
                }
                p
            }
            None if title.trim().is_empty() => return no("noname", ""),
            None => free_name(notes.join(safe_name(&format!("{}.md", title.trim().trim_start_matches('.'))))),
        };
        let head = day.map_or(title.trim().to_string(), |d| d.format("%Y-%m-%d").to_string());
        self.begin();
        self.write(&p, Some(format!("# {head}\n\n").into_bytes()))?;
        Ok(crate::places::bytes(p.as_os_str()))
    }

    pub fn answer(&mut self, words: &[Vec<u8>]) -> Res<Vec<u8>> {
        let text = |i: usize| words.get(i).map_or(String::new(), |w| String::from_utf8_lossy(w).into_owned());
        let rest = |i: usize| words.iter().skip(i).map(|w| String::from_utf8_lossy(w).into_owned()).collect::<Vec<_>>();
        self.scan();
        match &*text(0) {
            "lists" => Ok(self.lists()),
            "agenda" => Ok(self.agenda(day_of(&text(1))?, day_of(&text(2))?)),
            "tasks" => Ok(self.tasks()),
            "people" => Ok(self.people(&text(1))),
            "notes" => self.notes(&text(1)),
            // ID WHICH
            "show" => self.show(&text(1), &text(2)),
            // e|t ID WHICH LIST KEY VALUE...
            "save" => self.save(&text(1), &text(2), &text(3), &text(4), &rest(5)),
            "new" => self.new_item(&text(1), &text(2), &text(3), &text(4)),
            // ID LIST KEY KIND VALUE...
            "person" => self.save_person(&text(1), &text(2), &rest(3)),
            "done" => self.done(&text(1), text(2) != "0"),
            "remove" => self.remove(&text(1), &text(2)),
            "note" => self.note(&text(1), None),
            "today" => self.note("", Some(day_of(&text(1))?)),
            // the note of this file goes
            "drop" => {
                let p = crate::places::path(&words.get(1).cloned().unwrap_or_default());
                if !p.starts_with(self.home.join("notes")) || p.components().any(|c| c == std::path::Component::ParentDir) {
                    return no("missing", text(1));
                }
                self.begin();
                self.write(&p, None)?;
                Ok(Vec::new())
            }
            "reminders" => {
                let t = |i| NaiveDateTime::parse_from_str(&text(i), "%Y-%m-%dT%H:%M").or_else(|_| no("request", text(i)));
                Ok(self.reminders(t(1)?, t(2)?))
            }
            "import" => self.import(&crate::places::path(&words.get(1).cloned().unwrap_or_default()), &text(2)),
            "undo" => self.undo(),
            "accounts" => Ok(sync::accounts(&self.home)),
            // ID KIND ADDRESS USER
            "account" => sync::account(&self.home, &text(1), &text(2), &text(3), &text(4)),
            "unlink" => sync::unlink(&self.home, &text(1)),
            "sync" => sync::sync(&self.home, &text(1)),
            // KIND ID SECRET
            "client" => {
                crate::cloud::client(&text(1), &text(2), &text(3));
                Ok(Vec::new())
            }
            "read" => Ok(table(vec![quick(&text(1), Local::now().naive_local(), None)])),
            t => no("request", t),
        }
    }
}

/// Every item of a file as one of its own: whether it is a person, UID, and what goes into its file
pub fn pieces(blocks: Vec<Block>) -> Vec<(bool, String, Block)> {
    let mut all = Vec::new();
    for mut c in blocks {
        if c.name == "VCARD" {
            let uid = uid_of(&c);
            if c.get("UID").is_none() {
                c.lines.push(Line::new("UID", &*uid))
            }
            all.push((true, uid, c));
            continue;
        }
        let mut by: Vec<(String, Vec<Block>)> = Vec::new();
        for b in c.blocks.iter().filter(|b| is_item(b)) {
            let mut b = b.clone();
            let uid = uid_of(&b);
            match by.iter_mut().find(|x| x.0 == uid) {
                Some(x) => x.1.push(b),
                None => {
                    if b.get("UID").is_none() {
                        b.lines.push(Line::new("UID", &*uid))
                    }
                    by.push((uid, vec![b]))
                }
            }
        }
        for (uid, items) in by {
            let mut one = Block { blocks: Vec::new(), ..c.clone() };
            // an invitation is one no more
            one.drop_all(&["METHOD"]);
            let used: HashSet<String> = items.iter().flat_map(|b| b.lines.iter()).filter_map(|l| l.param("TZID").map(String::from)).collect();
            one.blocks.extend(c.blocks.iter().filter(|z| z.name == "VTIMEZONE" && used.contains(&z.text("TZID"))).cloned());
            one.blocks.extend(items);
            all.push((false, uid, one))
        }
    }
    all
}

pub fn is_done(b: &Block) -> bool {
    matches!(&*b.text("STATUS"), "COMPLETED" | "CANCELLED") || b.get("COMPLETED").is_some()
}

fn now() -> chrono::DateTime<chrono_tz::Tz> {
    let t = Utc::now().with_timezone(&chrono_tz::Tz::UTC);
    t - TimeDelta::nanoseconds(t.timestamp_subsec_nanos() as i64)
}

fn touch(b: &mut Block) {
    let t = When::At(now());
    b.set(t.line("DTSTAMP"));
    b.set(t.line("LAST-MODIFIED"));
    let n = b.text("SEQUENCE").parse::<u32>().unwrap_or(0) + 1;
    b.set(Line::new("SEQUENCE", n.to_string()))
}

/// The one that is on this day by the clock here
fn that_day(b: &Block, first: &When, z: &[&Block], day: &When) -> Option<When> {
    let t = day.local();
    let all = repeats(b, first, z, t.date().and_time(NaiveTime::MIN), (t.date() + Days::new(1)).and_time(NaiveTime::MIN));
    all.iter().find(|w| w.show() == day.show()).or(all.first()).copied()
}

/// Other programs want the rules of every zone that is used
pub fn add_zones(c: &mut Block) {
    let used: HashSet<String> = c.blocks.iter().filter(|b| is_item(b)).flat_map(|b| b.lines.iter()).filter_map(|l| l.param("TZID").map(String::from)).collect();
    for z in used {
        if !c.blocks.iter().any(|b| b.name == "VTIMEZONE" && b.text("TZID") == z)
            && let Ok(t) = z.parse::<chrono_tz::Tz>()
        {
            c.blocks.insert(0, ical::zone_block(t))
        }
    }
}

pub fn file_name(uid: &str) -> String {
    let s: String = uid.chars().map(|c| if c.is_ascii_alphanumeric() || "-_@.".contains(c) { c } else { '_' }).take(120).collect();
    safe_name(s.trim_start_matches('.'))
}

/// What one types in one line: "tomorrow 14:00-15:30 Dentist @Main street !". START END TITLE PLACE PRIORITY LIST REPEAT;
/// without a day there is no start, unless there is one to be taken then.
fn quick(s: &str, now: NaiveDateTime, or: Option<NaiveDate>) -> Vec<String> {
    let today = now.date();
    let mut day = None;
    let mut time: Option<(NaiveTime, Option<NaiveTime>)> = None;
    let mut title: Vec<&str> = Vec::new();
    let (mut place, mut priority, mut list) = (String::new(), String::new(), String::new());
    let clock = |s: &str| -> Option<NaiveTime> {
        let s = s.to_lowercase();
        let (s, noon) = match (s.strip_suffix("am"), s.strip_suffix("pm")) {
            (Some(a), _) => (a.to_string(), Some(false)),
            (_, Some(p)) => (p.to_string(), Some(true)),
            _ => (s, None),
        };
        let (h, m) = match s.split_once([':', '.']) {
            Some((h, m)) if m.len() == 2 => (h, m),
            None if noon.is_some() => (&*s, "0"),
            _ => return None,
        };
        let h: u32 = h.parse().ok()?;
        let h = match noon {
            Some(true) if h < 12 => h + 12,
            Some(false) if h == 12 => 0,
            _ => h,
        };
        NaiveTime::from_hms_opt(h, m.parse().ok()?, 0)
    };
    const DAYS: [&[&str]; 7] = [&["monday", "mon", "понедельник", "пн"], &["tuesday", "tue", "вторник", "вт"], &["wednesday", "wed", "среда", "среду", "ср"], &["thursday", "thu", "четверг", "чт"], &["friday", "fri", "пятница", "пятницу", "пт"], &["saturday", "sat", "суббота", "субботу", "сб"], &["sunday", "sun", "воскресенье", "вс"]];
    let date = |small: &str| -> Option<NaiveDate> {
        let named = match small {
            "today" | "сегодня" => Some(today),
            "tomorrow" | "завтра" => Some(today + Days::new(1)),
            "послезавтра" => Some(today + Days::new(2)),
            _ => DAYS.iter().position(|d| d.contains(&small)).and_then(|n| {
                let n = Weekday::try_from(n as u8).ok()?;
                (1..=7).map(|k| today + Days::new(k)).find(|d| d.weekday() == n)
            }),
        };
        named.or_else(|| NaiveDate::parse_from_str(small, "%Y-%m-%d").ok()).or_else(|| {
            // 31.1. or 31.1.2027
            let p: Vec<&str> = small.trim_end_matches('.').split('.').collect();
            let n = |i: usize| p.get(i).and_then(|s| s.parse::<u32>().ok());
            if p.len() < 2 || p.len() == 2 && !small.ends_with('.') {
                return None;
            }
            let (d, m) = (n(0)?, n(1)?);
            match p.get(2) {
                Some(_) => NaiveDate::from_ymd_opt(n(2).map(|y| if y < 100 { y + 2000 } else { y })? as i32, m, d),
                None => NaiveDate::from_ymd_opt(today.year(), m, d).filter(|d| *d >= today).or_else(|| NaiveDate::from_ymd_opt(today.year() + 1, m, d)),
            }
        })
    };
    let mut words: Vec<&str> = s.split_whitespace().collect();
    // "every week", "every monday", "каждый день"
    let every = |at: &[&str]| -> Option<(usize, &str, Option<NaiveDate>)> {
        let w: Vec<String> = at.iter().take(3).map(|w| w.to_lowercase().trim_end_matches(',').to_string()).collect();
        let w: Vec<&str> = w.iter().map(|w| &**w).collect();
        let unit = |s: &str| {
            Some(match s {
                "day" | "день" => "FREQ=DAILY",
                "week" | "неделю" => "FREQ=WEEKLY",
                "month" | "месяц" => "FREQ=MONTHLY",
                "year" | "год" => "FREQ=YEARLY",
                _ => return None,
            })
        };
        match *w.first()? {
            "daily" | "ежедневно" => return Some((1, "FREQ=DAILY", None)),
            "weekly" | "еженедельно" => return Some((1, "FREQ=WEEKLY", None)),
            "monthly" | "ежемесячно" => return Some((1, "FREQ=MONTHLY", None)),
            "yearly" | "ежегодно" => return Some((1, "FREQ=YEARLY", None)),
            "every" | "каждый" | "каждую" | "каждое" | "каждые" => {}
            _ => return None,
        }
        match w[1..] {
            ["2" | "two" | "две" | "second" | "other", "week" | "weeks" | "недели", ..] => Some((3, "FREQ=WEEKLY;INTERVAL=2", None)),
            ["working" | "рабочий", "day" | "день", ..] => Some((3, "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", None)),
            [u, ..] => unit(u).map(|r| (2, r, None)).or_else(|| DAYS.iter().any(|d| d.contains(&u)).then(|| (2, "FREQ=WEEKLY", date(u)))),
            _ => None,
        }
    };
    let mut again = String::new();
    // in front, or with little behind it. The other words are read as if it were not there
    for i in 0..words.len() {
        if let Some((n, rule, d)) = every(&words[i..]) && (i == 0 || i + n + 3 >= words.len()) {
            again = rule.into();
            day = d;
            words.drain(i..i + n);
            break;
        }
    }
    let mut last_day = None;
    let mut i = 0;
    while i < words.len() {
        let w = words[i];
        let low = w.to_lowercase();
        let small = low.trim_end_matches(',');
        i += 1;
        // the words for a day are such only in front or at the end, so that "Sun Microsystems" stays
        let free = place.is_empty() && (title.is_empty() || i + 3 > words.len());
        if day.is_none() && free && let Some(d) = date(small) {
            day = Some(d);
            continue;
        }
        // "- 15:00", "- 2027-02-01", "- 2027-02-01 07:00"
        if ["-", "–"].contains(&w) && (day.is_some() || time.is_some()) && last_day.is_none() && i < words.len() {
            let next = |i: usize| words.get(i).map_or(String::new(), |w| w.to_lowercase());
            last_day = date(&next(i));
            i += last_day.is_some() as usize;
            if let (Some((_, end @ None)), Some(t)) = (&mut time, clock(&next(i))) {
                *end = Some(t);
                i += 1;
                continue;
            }
            if last_day.is_some() {
                continue;
            }
        }
        if time.is_none() && place.is_empty() {
            let (a, b) = match small.split_once(['-', '–']) {
                Some((a, b)) => (clock(a), Some(clock(b))),
                None => (clock(small), None),
            };
            if let (Some(a), None | Some(Some(_))) = (a, b) {
                time = Some((a, b.flatten()));
                // "at 14:00"
                if title.last().is_some_and(|w| ["at", "в"].contains(&&*w.to_lowercase())) {
                    title.pop();
                }
                continue;
            }
        }
        if w.chars().all(|c| c == '!') {
            priority = if w.len() > 1 { "1" } else { "5" }.into()
        } else if let Some(l) = w.strip_prefix('#').filter(|l| !l.is_empty() && !l.chars().all(|c| c.is_ascii_digit())) {
            list = l.into()
        } else if let Some(p) = w.strip_prefix('@').filter(|p| !p.is_empty()) {
            // the words behind it are where it is
            place = p.into()
        } else if !place.is_empty() {
            place.push(' ');
            place.push_str(w)
        } else {
            title.push(w)
        }
    }
    // what is for working days does not begin on a Saturday
    let working = |d: NaiveDate| if again.ends_with("MO,TU,WE,TH,FR") { d.iter_days().find(|d| d.weekday().number_from_monday() < 6).unwrap_or(d) } else { d };
    let (start, end) = match (day.or(or).map(working), time) {
        (None, None) => (String::new(), String::new()),
        (Some(d), None) => (When::Day(d).show(), When::Day(last_day.unwrap_or(d)).show()),
        (d, Some((a, b))) => {
            // a time that is over today is meant for tomorrow
            let d = d.unwrap_or_else(|| working(if a < now.time() { today + Days::new(1) } else { today }));
            let s = d.and_time(a);
            let e = match (last_day, b) {
                (Some(l), b) => l.and_time(b.unwrap_or(a)),
                (None, Some(b)) if b < a => (d + Days::new(1)).and_time(b),
                (None, Some(b)) => d.and_time(b),
                (None, None) => s + TimeDelta::hours(1),
            };
            (When::Float(s).show(), When::Float(e).show())
        }
    };
    vec![start, end, title.join(" "), place, priority, list, again]
}

pub fn main(args: &[String]) -> i32 {
    let Some(home) = args.first() else {
        eprintln!("dn --tool day FOLDER");
        return 2;
    };
    let mut day = Day::open(home.into());
    crate::places::serve(&mut |words| day.answer(words))
}
