//! iCalendar and vCard, the lines that calendars, tasks and contacts are made of (RFC 5545, 6350, 2426). What is not
//! understood here stays in the file as it came.

use std::collections::HashSet;
use std::str::FromStr;

use chrono::{DateTime, Datelike, Days, Local, Months, NaiveDate, NaiveDateTime, NaiveTime, Offset, TimeDelta, TimeZone, Utc};
use chrono_tz::Tz;

/// `NAME;PARAMETER=VALUE:VALUE`. The group of vCard (`item1.EMAIL`) belongs to the front.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub group: String,
    pub name: String,
    pub params: Vec<(String, String)>,
    pub value: String,
}

/// What stands between BEGIN and END
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Block {
    pub name: String,
    pub lines: Vec<Line>,
    pub blocks: Vec<Block>,
}

impl Line {
    pub fn new(name: &str, value: impl Into<String>) -> Line {
        Line { group: String::new(), name: name.into(), params: Vec::new(), value: value.into() }
    }

    pub fn with(mut self, name: &str, value: &str) -> Line {
        self.params.push((name.into(), value.into()));
        self
    }

    pub fn param(&self, name: &str) -> Option<&str> {
        self.params.iter().find(|(n, _)| n == name).map(|(_, v)| &**v)
    }

    fn parse(s: &str) -> Option<Line> {
        // the first colon outside of quotes ends the front
        let mut quoted = false;
        let mut cuts = Vec::new();
        let mut end = None;
        for (i, c) in s.char_indices() {
            match c {
                '"' => quoted = !quoted,
                ';' if !quoted => cuts.push(i),
                ':' if !quoted => {
                    end = Some(i);
                    break;
                }
                _ => {}
            }
        }
        let end = end?;
        let mut from = 0;
        let mut parts = Vec::new();
        for i in cuts.into_iter().chain([end]) {
            parts.push(&s[from..i]);
            from = i + 1
        }
        let (group, name) = parts[0].rsplit_once('.').unwrap_or(("", parts[0]));
        if name.is_empty() {
            return None;
        }
        let params = parts[1..].iter().filter(|p| !p.is_empty()).map(|p| match p.split_once('=') {
            Some((n, v)) => (n.trim().to_ascii_uppercase(), unquote(v)),
            // vCard 2.1: TEL;HOME:
            None if p.eq_ignore_ascii_case("quoted-printable") || p.eq_ignore_ascii_case("base64") => ("ENCODING".into(), p.to_ascii_uppercase()),
            None => ("TYPE".into(), p.to_string()),
        });
        let mut l = Line { group: group.into(), name: name.trim().to_ascii_uppercase(), params: params.collect(), value: s[end + 1..].into() };
        if l.param("ENCODING").is_some_and(|e| e.eq_ignore_ascii_case("quoted-printable")) {
            // the old way to write letters; from here on it is as in the later ones
            l.value = quoted_printable(&l.value).replace("\r\n", "\\n").replace('\n', "\\n");
            l.params.retain(|(n, _)| n != "ENCODING" && n != "CHARSET");
            l.params.push(("CHARSET".into(), "UTF-8".into()))
        }
        Some(l)
    }

    /// The value as text for people
    pub fn text(&self) -> String {
        unescape(&self.value)
    }

    fn write(&self, out: &mut String) {
        let mut l = String::new();
        if !self.group.is_empty() {
            l.push_str(&self.group);
            l.push('.')
        }
        l.push_str(&self.name);
        for (n, v) in &self.params {
            l.push(';');
            l.push_str(n);
            l.push('=');
            // a list of values has its commas outside of quotes
            let whole = v.contains([':', ';']) || v.contains(',') && !["TYPE", "MEMBER", "DELEGATED-TO", "DELEGATED-FROM"].contains(&&**n);
            if whole {
                l.push('"');
                l.extend(v.chars().filter(|c| *c != '"'));
                l.push('"')
            } else {
                l.push_str(v)
            }
        }
        l.push(':');
        l.push_str(&self.value);
        // no more than 75 bytes in a line
        let mut room = 75;
        for c in l.chars() {
            if c.len_utf8() > room {
                out.push_str("\r\n ");
                room = 74
            }
            room -= c.len_utf8();
            out.push(c)
        }
        out.push_str("\r\n")
    }
}

fn unquote(s: &str) -> String {
    s.chars().filter(|c| *c != '"').collect()
}

fn quoted_printable(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < b.len() {
        match (b[i] == b'=').then(|| s.get(i + 1..i + 3)).flatten().and_then(|h| u8::from_str_radix(h, 16).ok()) {
            Some(c) => {
                out.push(c);
                i += 3
            }
            None => {
                if b[i] != b'=' {
                    out.push(b[i])
                }
                i += 1
            }
        }
    }
    String::from_utf8(out).unwrap_or_else(|e| e.into_bytes().iter().map(|&c| c as char).collect())
}

pub fn escape(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        match c {
            '\\' | ';' | ',' => {
                out.push('\\');
                out.push(c)
            }
            '\n' => out.push_str("\\n"),
            '\r' => {}
            c => out.push(c),
        }
    }
    out
}

pub fn unescape(s: &str) -> String {
    let mut out = String::new();
    let mut from = s.chars();
    while let Some(c) = from.next() {
        match c {
            '\\' => match from.next() {
                Some('n' | 'N') => out.push('\n'),
                Some(c) => out.push(c),
                None => {}
            },
            c => out.push(c),
        }
    }
    out
}

/// The parts of a value between semicolons or commas, as they are written
pub fn split(s: &str, at: char) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut back = false;
    for c in s.chars() {
        if c == at && !back {
            out.push(String::new());
            continue;
        }
        back = c == '\\' && !back;
        out.last_mut().unwrap().push(c)
    }
    out
}

impl Block {
    pub fn new(name: &str) -> Block {
        Block { name: name.into(), ..Default::default() }
    }

    pub fn get(&self, name: &str) -> Option<&Line> {
        self.lines.iter().find(|l| l.name == name)
    }

    pub fn all<'a>(&'a self, name: &'a str) -> impl Iterator<Item = &'a Line> {
        self.lines.iter().filter(move |l| l.name == name)
    }

    pub fn text(&self, name: &str) -> String {
        self.get(name).map_or(String::new(), Line::text)
    }

    /// In place of the line of this name. One without a value goes.
    pub fn set(&mut self, line: Line) {
        let at = self.lines.iter().position(|l| l.name == line.name);
        self.lines.retain({
            let mut first = true;
            let name = line.name.clone();
            move |l| l.name != name || std::mem::take(&mut first)
        });
        match (at, line.value.is_empty()) {
            (Some(i), false) => self.lines[i] = line,
            (Some(i), true) => {
                self.lines.remove(i);
            }
            (None, false) => self.lines.push(line),
            (None, true) => {}
        }
    }

    pub fn set_text(&mut self, name: &str, text: &str) {
        self.set(Line::new(name, escape(text.trim_end())))
    }

    pub fn drop_all(&mut self, names: &[&str]) {
        self.lines.retain(|l| !names.contains(&&*l.name))
    }

    pub fn write(&self, out: &mut String) {
        out.push_str(&format!("BEGIN:{}\r\n", self.name));
        self.lines.iter().for_each(|l| l.write(out));
        self.blocks.iter().for_each(|b| b.write(out));
        out.push_str(&format!("END:{}\r\n", self.name))
    }
}

/// Reads all blocks of a file. What is broken in it is passed over.
pub fn parse(s: &str) -> Vec<Block> {
    let mut lines: Vec<String> = Vec::new();
    let mut soft = false;
    for l in s.trim_start_matches('\u{feff}').split('\n') {
        let l = l.strip_suffix('\r').unwrap_or(l);
        match (l.strip_prefix([' ', '\t']), lines.last_mut()) {
            (Some(more), Some(last)) => last.push_str(more),
            // vCard 2.1 breaks its lines another way
            (None, Some(last)) if soft => {
                last.pop();
                last.push_str(l)
            }
            _ => lines.push(l.into()),
        }
        soft = lines.last().is_some_and(|l| l.ends_with('=') && l.to_ascii_uppercase().contains("QUOTED-PRINTABLE"))
    }
    let mut open = vec![Block::default()];
    for l in lines {
        let Some(l) = Line::parse(&l) else { continue };
        match &*l.name {
            "BEGIN" => open.push(Block::new(&l.value.trim().to_ascii_uppercase())),
            "END" if open.len() > 1 => {
                let done = open.pop().unwrap();
                open.last_mut().unwrap().blocks.push(done)
            }
            "END" => {}
            _ => open.last_mut().unwrap().lines.push(l),
        }
    }
    // an end that is missing
    while open.len() > 1 {
        let done = open.pop().unwrap();
        open.last_mut().unwrap().blocks.push(done)
    }
    open.pop().unwrap().blocks
}

/// A day, a time without a zone, which is that of whoever looks, or a moment
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum When {
    Day(NaiveDate),
    Float(NaiveDateTime),
    At(DateTime<Tz>),
}

/// Local time to a moment. In the hour that is left out in spring it is the one after it.
pub fn moment<Z: TimeZone>(zone: &Z, t: NaiveDateTime) -> DateTime<Z> {
    zone.from_local_datetime(&t).earliest().or_else(|| zone.from_local_datetime(&(t + TimeDelta::hours(1))).earliest()).unwrap_or_else(|| zone.from_utc_datetime(&t))
}

impl When {
    /// As the clock here shows it
    pub fn local(&self) -> NaiveDateTime {
        match self {
            When::Day(d) => d.and_time(NaiveTime::MIN),
            When::Float(t) => *t,
            When::At(t) => t.with_timezone(&Local).naive_local(),
        }
    }

    pub fn utc(&self) -> DateTime<Utc> {
        match self {
            When::At(t) => t.to_utc(),
            w => moment(&Local, w.local()).to_utc(),
        }
    }

    pub fn is_day(&self) -> bool {
        matches!(self, When::Day(_))
    }

    pub fn plus(&self, d: TimeDelta) -> When {
        match self {
            When::Day(t) => When::Day(*t + d),
            When::Float(t) => When::Float(*t + d),
            When::At(t) => When::At(*t + d),
        }
    }

    pub fn read(line: &Line, zones: &[&Block]) -> Option<When> {
        When::parse(&line.value, line.param("TZID"), zones)
    }

    pub fn parse(s: &str, zone: Option<&str>, zones: &[&Block]) -> Option<When> {
        let s: String = s.trim().chars().filter(|c| !"-:".contains(*c)).collect();
        let day = NaiveDate::parse_from_str(s.get(..8)?, "%Y%m%d").ok()?;
        let Some(clock) = s[8..].strip_prefix(['T', 't', ' ']) else { return s[8..].is_empty().then_some(When::Day(day)) };
        let digits: String = clock.chars().take_while(char::is_ascii_digit).chain("000000".chars()).take(6).collect();
        // 60 seconds are possible, and 24:00 is seen
        let n = |i: usize| digits[i..i + 2].parse::<i64>().unwrap_or(0);
        let t = day.and_time(NaiveTime::MIN) + TimeDelta::seconds(n(0) * 3600 + n(2) * 60 + n(4).min(59));
        if clock.ends_with(['Z', 'z']) {
            return Some(When::At(Tz::UTC.from_utc_datetime(&t)));
        }
        Some(match zone.and_then(|z| find_zone(z, zones)) {
            Some(z) => When::At(moment(&z, t)),
            None => When::Float(t),
        })
    }

    /// The line for a file, in the zone it has
    pub fn line(&self, name: &str) -> Line {
        match self {
            When::Day(d) => Line::new(name, d.format("%Y%m%d").to_string()).with("VALUE", "DATE"),
            When::Float(t) => Line::new(name, t.format("%Y%m%dT%H%M%S").to_string()),
            When::At(t) if t.timezone() == Tz::UTC => Line::new(name, t.format("%Y%m%dT%H%M%SZ").to_string()),
            When::At(t) => Line::new(name, t.format("%Y%m%dT%H%M%S").to_string()).with("TZID", t.timezone().name()),
        }
    }

    /// `2027-01-31` or `2027-01-31T14:00`, by the clock here
    pub fn show(&self) -> String {
        match self {
            When::Day(d) => d.format("%Y-%m-%d").to_string(),
            w => w.local().format("%Y-%m-%dT%H:%M").to_string(),
        }
    }

    /// What `show` gives, in this zone when it is a time
    pub fn typed(s: &str, zone: Option<Tz>) -> Option<When> {
        match When::parse(s, None, &[])? {
            When::Float(t) => Some(match zone {
                Some(z) => When::At(moment(&Local, t).with_timezone(&z)),
                None => When::Float(t),
            }),
            w => Some(w),
        }
    }

    pub fn zone(&self) -> Option<Tz> {
        match self {
            When::At(t) => Some(t.timezone()),
            _ => None,
        }
    }
}

/// The zone this computer is in, or the one that this program was given. The clock of dn has the same rule (UnixZone in
/// DNPLAT.PAS), so a zone that this system does not know does not count here either.
pub fn here() -> Option<Tz> {
    #[cfg(unix)]
    if let Ok(tz) = std::env::var("TZ") {
        let name = tz.trim_start_matches(':');
        let all = std::env::var("TZDIR").ok().filter(|d| !d.is_empty()).unwrap_or_else(|| "/usr/share/zoneinfo".into());
        if !name.is_empty()
            && std::path::Path::new(&all).join(name).is_file()
            && let Ok(z) = Tz::from_str(name.rsplit_once("zoneinfo/").map_or(name, |p| p.1))
        {
            return Some(z);
        }
    }
    iana_time_zone::get_timezone().ok().and_then(|n| Tz::from_str(&n).ok())
}

pub fn find_zone(name: &str, zones: &[&Block]) -> Option<Tz> {
    let name = name.trim();
    if let Ok(z) = Tz::from_str(name) {
        return Some(z);
    }
    // "/freeassociation.sourceforge.net/Europe/Berlin"
    let mut tail = name;
    while let Some((_, rest)) = tail.split_once('/') {
        if rest.contains('/') && let Ok(z) = Tz::from_str(rest) {
            return Some(z);
        }
        tail = rest
    }
    if let Some((_, z)) = WINDOWS.split(';').filter_map(|p| p.split_once('=')).find(|(w, _)| name.eq_ignore_ascii_case(w) || name.eq_ignore_ascii_case(&format!("{w} Standard Time"))) {
        return Tz::from_str(z).ok();
    }
    // by what the file says about it
    let b = zones.iter().find(|b| b.text("TZID") == name)?;
    let part = |n: &str| b.blocks.iter().filter(|b| b.name == n).max_by_key(|b| b.text("DTSTART"));
    let offset = |b: &Block| {
        let s = b.text("TZOFFSETTO");
        let n: i32 = s.get(1..5)?.parse().ok()?;
        Some((n / 100 * 3600 + n % 100 * 60) * if s.starts_with('-') { -1 } else { 1 })
    };
    let standard = offset(part("STANDARD")?)?;
    let summer = part("DAYLIGHT");
    let month = summer.map_or(3, |b| b.text("DTSTART").get(4..6).and_then(|m| m.parse().ok()).unwrap_or(3));
    let summer = summer.and_then(offset).unwrap_or(standard);
    let (january, july) = if month < 8 { (standard, summer) } else { (summer, standard) };
    let year = Utc::now().year();
    let fits = |z: &Tz| {
        let at = |m, want: i32| Utc.with_ymd_and_hms(year, m, 15, 12, 0, 0).single().is_some_and(|t| t.with_timezone(z).offset().fix().local_minus_utc() == want);
        at(1, january) && at(7, july)
    };
    let known = ["Europe/Berlin", "Europe/London", "Europe/Helsinki", "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles", "UTC"];
    known.iter().filter_map(|n| Tz::from_str(n).ok()).chain(chrono_tz::TZ_VARIANTS.iter().copied()).find(|z| fits(z))
}

/// The rules of a zone as other programs want them beside the times
pub fn zone_block(z: Tz) -> Block {
    let mut b = Block::new("VTIMEZONE");
    b.lines.push(Line::new("TZID", z.name()));
    let year = Utc::now().year();
    let offset = |t: DateTime<Utc>| t.with_timezone(&z).offset().fix().local_minus_utc();
    let show = |s: i32| format!("{}{:02}{:02}", if s < 0 { '-' } else { '+' }, s.abs() / 3600, s.abs() / 60 % 60);
    let start = Utc.with_ymd_and_hms(year, 1, 1, 0, 0, 0).unwrap();
    let mut changes = Vec::new();
    for h in 0..366 * 24 {
        let (a, b) = (start + TimeDelta::hours(h), start + TimeDelta::hours(h + 1));
        if offset(a) != offset(b) {
            changes.push((b, offset(a), offset(b)))
        }
    }
    let mut part = |name: &str, at: NaiveDateTime, from: i32, to: i32, rule: Option<String>| {
        let mut p = Block::new(name);
        p.lines.push(Line::new("DTSTART", at.format("%Y%m%dT%H%M%S").to_string()));
        p.lines.push(Line::new("TZOFFSETFROM", show(from)));
        p.lines.push(Line::new("TZOFFSETTO", show(to)));
        p.lines.extend(rule.map(|r| Line::new("RRULE", r)));
        b.blocks.push(p)
    };
    if changes.len() != 2 {
        let o = offset(Utc::now());
        part("STANDARD", NaiveDate::from_ymd_opt(1970, 1, 1).unwrap().and_time(NaiveTime::MIN), o, o, None);
        return b;
    }
    for (at, from, to) in changes {
        // the clock before the change
        let t = at.naive_utc() + TimeDelta::seconds(from as i64);
        let last = (t.date() + Days::new(7)).month() != t.month();
        let week = if last { -1 } else { (t.day() as i32 - 1) / 7 + 1 };
        let day = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"][t.weekday().num_days_from_monday() as usize];
        part(if to > from { "DAYLIGHT" } else { "STANDARD" }, t, from, to, Some(format!("FREQ=YEARLY;BYMONTH={};BYDAY={week}{day}", t.month())))
    }
    b
}

/// `P1DT2H`, `-PT15M`, `P2W`
pub fn duration(s: &str) -> Option<TimeDelta> {
    let s = s.trim();
    let (minus, s) = match s.strip_prefix('-') {
        Some(s) => (true, s),
        None => (false, s.strip_prefix('+').unwrap_or(s)),
    };
    let mut n = 0i64;
    let mut all = 0i64;
    for c in s.strip_prefix('P')?.chars() {
        match c {
            '0'..='9' => {
                n = n.checked_mul(10)?.checked_add(c as i64 - '0' as i64)?;
                continue;
            }
            'T' => continue,
            _ => {}
        }
        let unit = match c {
            'W' => 604_800,
            'D' => 86_400,
            'H' => 3600,
            'M' => 60,
            'S' => 1,
            _ => return None,
        };
        all = all.checked_add(n.checked_mul(unit)?)?;
        n = 0
    }
    TimeDelta::try_seconds(if minus { -all } else { all })
}

/// The zones that a file explains
pub fn zones(file: &Block) -> Vec<&Block> {
    file.blocks.iter().filter(|b| b.name == "VTIMEZONE").collect()
}

/// How long something is. A day without an end is that day.
pub fn length(b: &Block, start: &When, zones: &[&Block]) -> TimeDelta {
    if let Some(e) = b.get("DTEND").or(b.get("DUE")).and_then(|l| When::read(l, zones)) {
        let d = match (start, &e) {
            (When::Day(a), When::Day(b)) => *b - *a,
            _ => e.utc() - start.utc(),
        };
        return d.max(TimeDelta::zero());
    }
    if let Some(d) = b.get("DURATION").and_then(|l| duration(&l.value)) {
        return d.max(TimeDelta::zero());
    }
    if start.is_day() { TimeDelta::days(1) } else { TimeDelta::zero() }
}

/// When something is that begins at `start` and has these rules: all beginnings from `from` up to `to`, by the clock here
pub fn repeats(b: &Block, start: &When, zones: &[&Block], from: NaiveDateTime, to: NaiveDateTime) -> Vec<When> {
    use rrule::{RRule, RRuleSet, Unvalidated};
    let list = |name: &str| -> Vec<When> { b.all(name).flat_map(|l| l.value.split(',').filter_map(|v| When::parse(v.split('/').next()?, l.param("TZID"), zones)).collect::<Vec<_>>()).collect() };
    let mut out = vec![*start];
    // days and times without a zone are counted as if they were in UTC
    let zone = start.zone().unwrap_or(Tz::UTC);
    let count = |w: &When| match w {
        When::Day(d) => Tz::UTC.from_utc_datetime(&d.and_time(NaiveTime::MIN)),
        When::Float(t) => Tz::UTC.from_utc_datetime(t),
        When::At(t) => *t,
    };
    let back = |t: DateTime<Tz>| match start {
        When::Day(_) => When::Day(t.naive_local().date()),
        When::Float(_) => When::Float(t.naive_local()),
        When::At(_) => When::At(t),
    };
    let first = count(start);
    let wide = TimeDelta::days(2);
    for l in b.all("RRULE") {
        let rule: Vec<String> = l
            .value
            .split(';')
            .filter(|p| !p.is_empty())
            .map(|p| match p.split_once('=') {
                Some((k, v)) if k.eq_ignore_ascii_case("UNTIL") => {
                    let end = match (When::parse(v, None, zones), start) {
                        // on that day it still is
                        (Some(When::Day(d)), _) => moment(&zone, d.and_time(NaiveTime::MIN) + TimeDelta::seconds(86_399)),
                        (Some(When::Float(t)), _) => moment(&zone, t),
                        (Some(When::At(t)), When::At(_)) => t,
                        (Some(w), _) => Tz::UTC.from_utc_datetime(&w.local()),
                        (None, _) => return p.to_string(),
                    };
                    format!("UNTIL={}", end.max(first).to_utc().format("%Y%m%dT%H%M%SZ"))
                }
                _ => p.to_string(),
            })
            .collect();
        let start_ = first.with_timezone(&rrule::Tz::Tz(zone));
        let Some(rule) = rule.join(";").parse::<RRule<Unvalidated>>().ok().and_then(|r| r.validate(start_).ok()) else { continue };
        let cut = |t: NaiveDateTime| rrule::Tz::UTC.from_utc_datetime(&t);
        let set = RRuleSet::new(start_).rrule(rule).after(cut(from - wide)).before(cut(to + wide));
        out.extend(set.all(3000).dates.into_iter().map(|t| back(t.with_timezone(&zone))))
    }
    out.extend(list("RDATE").iter().map(|w| back(count(w).with_timezone(&zone))));
    let not = list("EXDATE");
    let days: HashSet<NaiveDate> = not.iter().filter(|w| w.is_day()).map(|w| w.local().date()).collect();
    let times: HashSet<DateTime<Tz>> = not.iter().filter(|w| !w.is_day()).map(|w| count(w).with_timezone(&Tz::UTC)).collect();
    let mut seen = HashSet::new();
    out.retain(|w| {
        let t = count(w).with_timezone(&Tz::UTC);
        let here = w.local();
        here >= from && here < to && !times.contains(&t) && !days.contains(&here.date()) && seen.insert(t)
    });
    out.sort_by_key(When::local);
    out
}

/// The next time after this one, for a task that comes again
pub fn next(b: &Block, start: &When, zones: &[&Block], after: &When) -> Option<When> {
    let from = after.local() + TimeDelta::seconds(1);
    [2, 14, 60, 1200].iter().find_map(|m| repeats(b, start, zones, from, from.checked_add_months(Months::new(*m))?).into_iter().next())
}

/// What Outlook calls the zones, without the "Standard Time" at the end
const WINDOWS: &str = "UTC=UTC;Coordinated Universal Time=UTC;GMT=Europe/London;Greenwich=Atlantic/Reykjavik;Morocco=Africa/Casablanca;W. Europe=Europe/Berlin;\
Central Europe=Europe/Budapest;Romance=Europe/Paris;Central European=Europe/Warsaw;W. Central Africa=Africa/Lagos;Jordan=Asia/Amman;GTB=Europe/Bucharest;\
Middle East=Asia/Beirut;Egypt=Africa/Cairo;E. Europe=Europe/Chisinau;Syria=Asia/Damascus;West Bank=Asia/Hebron;South Africa=Africa/Johannesburg;FLE=Europe/Kiev;\
Israel=Asia/Jerusalem;South Sudan=Africa/Juba;Kaliningrad=Europe/Kaliningrad;Sudan=Africa/Khartoum;Libya=Africa/Tripoli;Namibia=Africa/Windhoek;Arabic=Asia/Baghdad;\
Turkey=Europe/Istanbul;Arab=Asia/Riyadh;Belarus=Europe/Minsk;Russian=Europe/Moscow;E. Africa=Africa/Nairobi;Volgograd=Europe/Volgograd;Iran=Asia/Tehran;\
Arabian=Asia/Dubai;Astrakhan=Europe/Astrakhan;Azerbaijan=Asia/Baku;Russia Time Zone 3=Europe/Samara;Mauritius=Indian/Mauritius;Saratov=Europe/Saratov;\
Georgian=Asia/Tbilisi;Caucasus=Asia/Yerevan;Afghanistan=Asia/Kabul;West Asia=Asia/Tashkent;Ekaterinburg=Asia/Yekaterinburg;Pakistan=Asia/Karachi;Qyzylorda=Asia/Qyzylorda;\
India=Asia/Kolkata;Sri Lanka=Asia/Colombo;Nepal=Asia/Kathmandu;Central Asia=Asia/Bishkek;Bangladesh=Asia/Dhaka;Omsk=Asia/Omsk;Myanmar=Asia/Yangon;\
SE Asia=Asia/Bangkok;Altai=Asia/Barnaul;W. Mongolia=Asia/Hovd;North Asia=Asia/Krasnoyarsk;N. Central Asia=Asia/Novosibirsk;Tomsk=Asia/Tomsk;China=Asia/Shanghai;\
North Asia East=Asia/Irkutsk;Singapore=Asia/Singapore;W. Australia=Australia/Perth;Taipei=Asia/Taipei;Ulaanbaatar=Asia/Ulaanbaatar;Aus Central W.=Australia/Eucla;\
Transbaikal=Asia/Chita;Tokyo=Asia/Tokyo;North Korea=Asia/Pyongyang;Korea=Asia/Seoul;Yakutsk=Asia/Yakutsk;Cen. Australia=Australia/Adelaide;AUS Central=Australia/Darwin;\
E. Australia=Australia/Brisbane;AUS Eastern=Australia/Sydney;West Pacific=Pacific/Port_Moresby;Tasmania=Australia/Hobart;Vladivostok=Asia/Vladivostok;\
Lord Howe=Australia/Lord_Howe;Bougainville=Pacific/Bougainville;Russia Time Zone 10=Asia/Srednekolymsk;Magadan=Asia/Magadan;Norfolk=Pacific/Norfolk;Sakhalin=Asia/Sakhalin;\
Central Pacific=Pacific/Guadalcanal;Russia Time Zone 11=Asia/Kamchatka;New Zealand=Pacific/Auckland;Fiji=Pacific/Fiji;Chatham Islands=Pacific/Chatham;Tonga=Pacific/Tongatapu;\
Samoa=Pacific/Apia;Line Islands=Pacific/Kiritimati;Azores=Atlantic/Azores;Cape Verde=Atlantic/Cape_Verde;Bahia=America/Bahia;E. South America=America/Sao_Paulo;\
SA Eastern=America/Cayenne;Argentina=America/Argentina/Buenos_Aires;Greenland=America/Nuuk;Montevideo=America/Montevideo;Magallanes=America/Punta_Arenas;\
Saint Pierre=America/Miquelon;Tocantins=America/Araguaina;Newfoundland=America/St_Johns;Paraguay=America/Asuncion;Atlantic=America/Halifax;Venezuela=America/Caracas;\
Central Brazilian=America/Cuiaba;SA Western=America/La_Paz;Pacific SA=America/Santiago;Turks And Caicos=America/Grand_Turk;SA Pacific=America/Bogota;Eastern=America/New_York;\
US Eastern=America/Indiana/Indianapolis;Eastern Standard Time (Mexico)=America/Cancun;Haiti=America/Port-au-Prince;Cuba=America/Havana;Central=America/Chicago;\
Central America=America/Guatemala;Central Standard Time (Mexico)=America/Mexico_City;Canada Central=America/Regina;Easter Island=Pacific/Easter;Mountain=America/Denver;\
US Mountain=America/Phoenix;Mountain Standard Time (Mexico)=America/Mazatlan;Yukon=America/Whitehorse;Pacific=America/Los_Angeles;\
Pacific Standard Time (Mexico)=America/Tijuana;Alaskan=America/Anchorage;Marquesas=Pacific/Marquesas;Aleutian=America/Adak;Hawaiian=Pacific/Honolulu;\
UTC-11=Pacific/Pago_Pago;Dateline=Etc/GMT+12;UTC+12=Etc/GMT-12;UTC+13=Etc/GMT-13;UTC-02=Etc/GMT+2;UTC-08=Etc/GMT+8;UTC-09=Etc/GMT+9";
