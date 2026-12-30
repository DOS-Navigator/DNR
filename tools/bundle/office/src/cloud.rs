//! Google and Microsoft: signing in, and the calendars, people and tasks of Microsoft.
//!
//! One signs in at the page of Google or Microsoft in the web browser, so no password comes near dn. The page sends the
//! browser back to a door that dn opens on this computer for that moment, with a code that only the dn that asked can
//! use (OAuth 2 with PKCE, RFC 8252). What lasts is a token, and dn keeps that in the password store.
//!
//! Both want to know which program asks: its client ID. `client KIND ID SECRET` says it, or it is built in below.
//! Google then speaks CalDAV and CardDAV, see sync.rs. Microsoft has an interface of its own, Graph, and here its
//! items become .ics and .vcf and back. What cannot be said there is not sent, and stays as it is here.

use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::sync::{Mutex, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use chrono::{Datelike, NaiveDate, NaiveDateTime, TimeDelta};
use chrono_tz::Tz;
use ring::rand::{SecureRandom, SystemRandom};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use url::Url;

use crate::day::{add_zones, is_done, is_item};
use crate::ical::{self, Block, Line, When, split, unescape};
use crate::places::{Res, ask, no, stopped};
use crate::sync::{Far, List, Remote, Thing};
use crate::web::{Web, is_here};

/// The registration of dn: ID and, for Google, what it calls a secret, though every copy of a program has it
const GOOGLE: (&str, &str) = ("", "");
const MICROSOFT: (&str, &str) = ("", "");

static CLIENTS: OnceLock<Mutex<HashMap<String, (String, String)>>> = OnceLock::new();

pub fn client(kind: &str, id: &str, secret: &str) {
    CLIENTS.get_or_init(Default::default).lock().unwrap_or_else(PoisonError::into_inner).insert(kind.into(), (id.trim().into(), secret.trim().into()));
}

fn client_of(kind: &str) -> Res<(String, String)> {
    let told = CLIENTS.get_or_init(Default::default).lock().unwrap_or_else(PoisonError::into_inner).get(kind).cloned();
    let built = if kind == "google" { GOOGLE } else { MICROSOFT };
    match told.filter(|c| !c.0.is_empty()).unwrap_or((built.0.into(), built.1.into())) {
        (id, _) if id.is_empty() => no("noclient", kind),
        c => Ok(c),
    }
}

/// For tests, a server on this computer takes the place of all of them
fn host(usual: &str) -> String {
    match std::env::var("DNR_SIGNIN_TEST").ok().and_then(|t| Url::parse(&t).ok()).filter(is_here) {
        Some(u) => u.as_str().trim_end_matches('/').into(),
        None => usual.into(),
    }
}

pub fn google_calendar(mail: &str) -> String {
    format!("{}/caldav/v2/{mail}/user", host("https://apidata.googleusercontent.com"))
}

pub fn google_people(mail: &str) -> String {
    format!("{}/carddav/v1/principals/{mail}", host("https://www.googleapis.com"))
}

fn random(n: usize) -> Res<String> {
    let mut b = vec![0; n];
    if SystemRandom::new().fill(&mut b).is_err() {
        return no("failed", "random");
    }
    Ok(URL_SAFE_NO_PAD.encode(b))
}

struct Service {
    page: String,
    token: String,
    scope: &'static str,
    more: &'static [(&'static str, &'static str)],
}

fn service(kind: &str) -> Service {
    if kind == "google" {
        Service {
            page: host("https://accounts.google.com") + "/o/oauth2/v2/auth",
            token: host("https://oauth2.googleapis.com") + "/token",
            scope: "https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/carddav",
            more: &[("access_type", "offline"), ("prompt", "consent")],
        }
    } else {
        Service {
            page: host("https://login.microsoftonline.com") + "/common/oauth2/v2.0/authorize",
            token: host("https://login.microsoftonline.com") + "/common/oauth2/v2.0/token",
            scope: "offline_access https://graph.microsoft.com/Calendars.ReadWrite https://graph.microsoft.com/Contacts.ReadWrite https://graph.microsoft.com/Tasks.ReadWrite",
            more: &[],
        }
    }
}

/// Asks for a token. What came: the token for now, and the one that lasts
fn exchange(s: &Service, form: &[(&str, &str)]) -> Res<(String, String)> {
    let body: String = url::form_urlencoded::Serializer::new(String::new()).extend_pairs(form).finish();
    let Ok(u) = Url::parse(&s.token) else { return no("failed", &s.token) };
    let r = Web::default().send("POST", &u, &[("Content-Type", "application/x-www-form-urlencoded"), ("Accept", "application/json")], body.as_bytes())?;
    let v: Value = serde_json::from_slice(&r.body).unwrap_or_default();
    let text = |k: &str| v[k].as_str().unwrap_or("").to_string();
    match (r.good(), text("access_token")) {
        (true, t) if !t.is_empty() => Ok((t, text("refresh_token"))),
        _ if text("error") == "invalid_grant" => no("login", ""),
        _ => no("signin", if text("error_description").is_empty() { text("error") } else { text("error_description").lines().next().unwrap_or("").into() }),
    }
}

/// What lets us in now. The user is only bothered when what was kept is not good any more
pub fn token(kind: &str, id: &str, user: &str) -> Res<String> {
    let (name, secret) = client_of(kind)?;
    let s = service(kind);
    let keep = |t: &str| ask("keep", &format!("{id}\n{t}")).map(|_| ());
    let mut own = vec![("client_id", &*name)];
    if !secret.is_empty() {
        own.push(("client_secret", &*secret))
    }
    let kept = ask("password", id)?;
    if !kept.is_empty() {
        let mut form = own.clone();
        form.extend([("grant_type", "refresh_token"), ("refresh_token", &*kept)]);
        match exchange(&s, &form) {
            Ok((now, new)) => {
                if !new.is_empty() && new != kept {
                    keep(&new)?
                }
                return Ok(now);
            }
            Err(e) if e.code == "login" => {}
            Err(e) => return Err(e),
        }
    }
    if ask("signin", id)?.is_empty() {
        return no("login", "");
    }
    let door = TcpListener::bind(("127.0.0.1", 0))?;
    door.set_nonblocking(true)?;
    // Microsoft lets only this name have any number
    let back = format!("http://{}:{}/", if kind == "google" { "127.0.0.1" } else { "localhost" }, door.local_addr()?.port());
    let (proof, state) = (random(48)?, random(24)?);
    let shown = URL_SAFE_NO_PAD.encode(Sha256::digest(proof.as_bytes()));
    let mut page = match Url::parse(&s.page) {
        Ok(u) => u,
        Err(_) => return no("failed", &s.page),
    };
    page.query_pairs_mut()
        .extend_pairs([("client_id", &*name), ("redirect_uri", &*back), ("response_type", "code"), ("scope", s.scope), ("state", &*state), ("code_challenge", &*shown), ("code_challenge_method", "S256")])
        .extend_pairs(s.more);
    if user.contains('@') {
        page.query_pairs_mut().append_pair("login_hint", user);
    }
    ask("web", page.as_str())?;
    let code = come_back(&door, &state)?;
    let mut form = own;
    form.extend([("grant_type", "authorization_code"), ("code", &*code), ("redirect_uri", &*back), ("code_verifier", &*proof)]);
    let (now, new) = exchange(&s, &form)?;
    if !new.is_empty() {
        keep(&new)?
    }
    Ok(now)
}

/// Waits for the browser at the door
fn come_back(door: &TcpListener, state: &str) -> Res<String> {
    let end = Instant::now() + Duration::from_secs(300);
    while Instant::now() < end {
        if stopped() {
            return no("stopped", "");
        }
        let Ok((mut s, _)) = door.accept() else {
            std::thread::sleep(Duration::from_millis(50));
            continue;
        };
        let _ = s.set_nonblocking(false);
        let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
        let mut line = String::new();
        if BufReader::new(std::io::Read::take(&mut s, 16 << 10)).read_line(&mut line).is_err() {
            continue;
        }
        let u = line.split(' ').nth(1).and_then(|p| Url::parse("http://localhost").ok()?.join(p).ok());
        let said: HashMap<String, String> = u.iter().flat_map(|u| u.query_pairs().into_owned()).collect();
        // whoever does not know the state was not sent by the page
        let ours = said.get("state").is_some_and(|s| s == state);
        let (status, words) = match (ours, said.get("code")) {
            (true, Some(_)) => ("200 OK", "You are signed in. Close this page and go back to dn."),
            (true, None) => ("200 OK", "dn was not let in. Close this page and go back to dn."),
            _ => ("404 Not Found", "There is nothing here."),
        };
        let page = format!("<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>dn</title></head><body style=\"font:18px sans-serif;margin:3em\">{words}</body></html>");
        let _ = write!(s, "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}", page.len());
        if ours {
            return match said.get("code") {
                Some(c) => Ok(c.clone()),
                None if said.get("error").is_some_and(|e| e == "access_denied") => no("login", ""),
                None => no("signin", said.get("error_description").or(said.get("error")).cloned().unwrap_or_default()),
            };
        }
    }
    no("timeout", "")
}

// ---- Microsoft

pub struct Graph {
    web: Web,
    token: String,
}

const DAYS: [(&str, &str); 7] = [("MO", "monday"), ("TU", "tuesday"), ("WE", "wednesday"), ("TH", "thursday"), ("FR", "friday"), ("SA", "saturday"), ("SU", "sunday")];
const WEEKS: [(&str, &str); 5] = [("1", "first"), ("2", "second"), ("3", "third"), ("4", "fourth"), ("-1", "last")];

fn text(v: &Value) -> &str {
    v.as_str().unwrap_or("")
}

/// `2027-01-31T14:00:00.0000000`, which was asked for in UTC
fn time(v: &Value) -> Option<NaiveDateTime> {
    NaiveDateTime::parse_from_str(text(v).get(..19)?, "%Y-%m-%dT%H:%M:%S").ok()
}

/// The rule for .ics
fn rule(v: &Value) -> Option<String> {
    let (p, r) = (&v["pattern"], &v["range"]);
    let days = || p["daysOfWeek"].as_array().into_iter().flatten().filter_map(|d| DAYS.iter().find(|x| x.1 == text(d).to_lowercase())).map(|d| d.0).collect::<Vec<_>>().join(",");
    let which = || WEEKS.iter().find(|w| w.1 == text(&p["index"])).map_or("1", |w| w.0);
    let mut s = match text(&p["type"]) {
        "daily" => "FREQ=DAILY".to_string(),
        "weekly" => format!("FREQ=WEEKLY;BYDAY={}", days()),
        "absoluteMonthly" => format!("FREQ=MONTHLY;BYMONTHDAY={}", p["dayOfMonth"]),
        "relativeMonthly" => format!("FREQ=MONTHLY;BYDAY={};BYSETPOS={}", days(), which()),
        "absoluteYearly" => format!("FREQ=YEARLY;BYMONTH={};BYMONTHDAY={}", p["month"], p["dayOfMonth"]),
        "relativeYearly" => format!("FREQ=YEARLY;BYMONTH={};BYDAY={};BYSETPOS={}", p["month"], days(), which()),
        _ => return None,
    };
    if let Some(n) = p["interval"].as_u64().filter(|n| *n > 1) {
        s += &format!(";INTERVAL={n}")
    }
    match text(&r["type"]) {
        "endDate" => s += &format!(";UNTIL={}", text(&r["endDate"]).replace('-', "")),
        "numbered" => s += &format!(";COUNT={}", r["numberOfOccurrences"]),
        _ => {}
    }
    Some(s)
}

/// And back. None: Microsoft has no words for it
fn pattern(rule: &str, start: NaiveDate) -> Option<Value> {
    let mut is: HashMap<String, String> = rule.split(';').filter_map(|p| p.split_once('=')).map(|(k, v)| (k.to_uppercase(), v.to_uppercase())).collect();
    is.remove("WKST");
    let mut take = |k: &str| is.remove(k);
    let (often, every) = (take("FREQ")?, take("INTERVAL").map_or(Some(1), |n| n.parse::<u32>().ok())?);
    let (until, count) = (take("UNTIL"), take("COUNT"));
    let mut place = take("BYSETPOS");
    let days = match take("BYDAY") {
        None => Vec::new(),
        Some(d) => d.split(',').map(|d| {
            let (n, d) = d.split_at_checked(d.len().checked_sub(2)?)?;
            if !n.is_empty() {
                place = Some(n.trim_start_matches('+').into())
            }
            DAYS.iter().find(|x| x.0 == d).map(|x| x.1)
        }).collect::<Option<Vec<_>>>()?,
    };
    let number = |s: Option<String>, or: u32| s.map_or(Some(or), |s| s.parse::<u32>().ok());
    let (day, month) = (number(take("BYMONTHDAY"), start.day())?, number(take("BYMONTH"), start.month())?);
    let index = || WEEKS.iter().find(|w| Some(w.0) == place.as_deref()).map(|w| w.1);
    let own = DAYS[start.weekday().num_days_from_monday() as usize].1;
    let p = match (&*often, days.is_empty()) {
        ("DAILY", true) => json!({"type": "daily", "interval": every}),
        ("WEEKLY", none) => json!({"type": "weekly", "interval": every, "daysOfWeek": if none { vec![own] } else { days }, "firstDayOfWeek": "monday"}),
        ("MONTHLY", true) => json!({"type": "absoluteMonthly", "interval": every, "dayOfMonth": day}),
        ("MONTHLY", _) => json!({"type": "relativeMonthly", "interval": every, "daysOfWeek": days, "index": index()?}),
        ("YEARLY", true) => json!({"type": "absoluteYearly", "interval": every, "dayOfMonth": day, "month": month}),
        ("YEARLY", _) => json!({"type": "relativeYearly", "interval": every, "daysOfWeek": days, "index": index()?, "month": month}),
        _ => return None,
    };
    if !is.is_empty() {
        return None;
    }
    let from = start.to_string();
    let r = match (until, count) {
        (Some(u), _) => json!({"type": "endDate", "startDate": from, "endDate": NaiveDate::parse_from_str(u.get(..8)?, "%Y%m%d").ok()?.to_string()}),
        (_, Some(n)) => json!({"type": "numbered", "startDate": from, "numberOfOccurrences": n.parse::<u32>().ok()?}),
        _ => json!({"type": "noEnd", "startDate": from}),
    };
    Some(json!({"pattern": p, "range": r}))
}

fn write(kind: &str, items: Vec<Block>) -> String {
    let mut c = Block::new("VCALENDAR");
    c.lines = vec![Line::new("VERSION", "2.0"), Line::new("PRODID", "-//DOS Navigator Revived//EN")];
    c.blocks = items;
    debug_assert!(c.blocks.iter().all(|b| b.name == kind));
    add_zones(&mut c);
    let mut s = String::new();
    c.write(&mut s);
    s
}

fn alarm(minutes: i64) -> Block {
    let mut a = Block::new("VALARM");
    a.lines = vec![Line::new("ACTION", "DISPLAY"), Line::new("DESCRIPTION", "Reminder"), Line::new("TRIGGER", format!("-PT{minutes}M"))];
    a
}

fn event(v: &Value) -> Option<String> {
    let uid = [&v["iCalUId"], &v["id"]].into_iter().map(text).find(|s| !s.is_empty())?;
    let zone = [&v["recurrence"]["range"]["recurrenceTimeZone"], &v["originalStartTimeZone"]].into_iter().find_map(|z| ical::find_zone(text(z), &[]));
    let whole = v["isAllDay"] == true;
    let when = |t: NaiveDateTime| if whole { When::Day(t.date()) } else { When::At(t.and_utc().with_timezone(&zone.unwrap_or(Tz::UTC))) };
    let one = |v: &Value| -> Option<Block> {
        let mut b = Block::new("VEVENT");
        b.lines.push(Line::new("UID", uid));
        b.set_text("SUMMARY", text(&v["subject"]));
        b.set(when(time(&v["start"]["dateTime"])?).line("DTSTART"));
        b.set(when(time(&v["end"]["dateTime"])?).line("DTEND"));
        for (name, s) in [("LOCATION", text(&v["location"]["displayName"])), ("DESCRIPTION", text(&v["body"]["content"]).trim_end())] {
            if !s.is_empty() {
                b.set_text(name, &s.replace("\r\n", "\n"))
            }
        }
        if v["isCancelled"] == true {
            b.lines.push(Line::new("STATUS", "CANCELLED"))
        }
        if v["isReminderOn"] == true {
            b.blocks.push(alarm(v["reminderMinutesBeforeStart"].as_i64().unwrap_or(15)))
        }
        for g in v["attendees"].as_array().into_iter().flatten() {
            let m = &g["emailAddress"];
            b.lines.push(Line::new("ATTENDEE", format!("mailto:{}", text(&m["address"]))).with("CN", text(&m["name"])))
        }
        Some(b)
    };
    let mut first = one(v)?;
    if let Some(r) = rule(&v["recurrence"]) {
        first.lines.push(Line::new("RRULE", r));
        let clock = when(time(&v["start"]["dateTime"])?);
        for c in v["cancelledOccurrences"].as_array().into_iter().flatten() {
            // OID.xxxx.2027-04-05
            let Some(d) = text(c).rsplit('.').next().and_then(|d| NaiveDate::parse_from_str(d, "%Y-%m-%d").ok()) else { continue };
            let w = match clock {
                // at the same time by the clock there, also when that was changed in between
                When::At(t) => When::At(ical::moment(&t.timezone(), d.and_time(t.time()))),
                _ => When::Day(d),
            };
            first.lines.push(w.line("EXDATE"))
        }
    }
    let mut all = vec![first];
    for x in v["exceptionOccurrences"].as_array().into_iter().flatten() {
        let (Some(mut b), Some(was)) = (one(x), time(&x["originalStart"])) else { continue };
        b.set(when(was).line("RECURRENCE-ID"));
        all.push(b)
    }
    Some(write("VEVENT", all))
}

fn task(v: &Value) -> Option<String> {
    let mut b = Block::new("VTODO");
    b.lines.push(Line::new("UID", text(&v["id"])));
    b.set_text("SUMMARY", text(&v["title"]));
    if let Some(d) = time(&v["dueDateTime"]["dateTime"]) {
        b.set(When::Day(d.date()).line("DUE"))
    }
    if let Some(r) = rule(&v["recurrence"]) {
        b.lines.push(Line::new("RRULE", r))
    }
    match text(&v["importance"]) {
        "high" => b.lines.push(Line::new("PRIORITY", "1")),
        "low" => b.lines.push(Line::new("PRIORITY", "9")),
        _ => {}
    }
    if text(&v["status"]) == "completed" {
        b.lines.push(Line::new("STATUS", "COMPLETED"));
        if let Some(t) = time(&v["completedDateTime"]["dateTime"]) {
            b.set(When::At(t.and_utc().with_timezone(&Tz::UTC)).line("COMPLETED"))
        }
    }
    let notes = text(&v["body"]["content"]).trim_end();
    if !notes.is_empty() {
        b.set_text("DESCRIPTION", &notes.replace("\r\n", "\n"))
    }
    Some(write("VTODO", vec![b]))
}

fn person(v: &Value) -> Option<String> {
    let mut b = Block::new("VCARD");
    let e = |s: &Value| ical::escape(text(s));
    let name = text(&v["displayName"]);
    b.lines = vec![Line::new("VERSION", "3.0"), Line::new("UID", text(&v["id"])), Line::new("FN", ical::escape(name)), Line::new("N", format!("{};{};{};;", e(&v["surname"]), e(&v["givenName"]), e(&v["middleName"])))];
    let mut add = |l: Line| if !l.value.trim_matches(';').is_empty() { b.lines.push(l) };
    for m in v["emailAddresses"].as_array().into_iter().flatten() {
        add(Line::new("EMAIL", text(&m["address"])))
    }
    add(Line::new("TEL", text(&v["mobilePhone"])).with("TYPE", "CELL"));
    for (k, t) in [("businessPhones", "WORK"), ("homePhones", "HOME")] {
        for p in v[k].as_array().into_iter().flatten() {
            add(Line::new("TEL", text(p)).with("TYPE", t))
        }
    }
    for (k, t) in [("homeAddress", "HOME"), ("businessAddress", "WORK")] {
        let a = &v[k];
        add(Line::new("ADR", format!(";;{};{};{};{};{}", e(&a["street"]), e(&a["city"]), e(&a["state"]), e(&a["postalCode"]), e(&a["countryOrRegion"]))).with("TYPE", t))
    }
    add(Line::new("ORG", e(&v["companyName"])));
    add(Line::new("TITLE", e(&v["jobTitle"])));
    add(Line::new("BDAY", text(&v["birthday"]).get(..10).unwrap_or("")));
    add(Line::new("NOTE", e(&v["personalNotes"])));
    let mut s = String::new();
    b.write(&mut s);
    Some(s)
}

/// What Microsoft is told. OLD: it is there already, and only what dn knows of is changed
fn said(kind: &str, s: &str, old: bool) -> Res<Value> {
    let all = ical::parse(s);
    let Some(file) = all.first() else { return no("cannot", "") };
    let mut o = Map::new();
    let mut set = |k: &str, v: Value| {
        o.insert(k.into(), v);
    };
    if kind == "p" {
        let t = |n: &str| file.get(n).map_or(String::new(), |l| unescape(&l.value));
        let part = |n: &str| file.get(n).map_or(Vec::new(), |l| split(&l.value, ';').iter().map(|p| unescape(p)).collect::<Vec<_>>());
        let n = part("N");
        let at = |v: &[String], i: usize| v.get(i).cloned().unwrap_or_default();
        set("displayName", t("FN").into());
        set("givenName", at(&n, 1).into());
        set("surname", at(&n, 0).into());
        set("companyName", at(&part("ORG"), 0).into());
        set("jobTitle", t("TITLE").into());
        set("personalNotes", t("NOTE").into());
        // there is room for three
        set("emailAddresses", file.all("EMAIL").take(3).map(|l| json!({"address": l.value, "name": l.value})).collect());
        let phone = |w: &str| file.all("TEL").filter(|l| l.param("TYPE").unwrap_or("").to_uppercase().contains(w)).map(|l| l.value.clone()).collect::<Vec<_>>();
        let plain = file.all("TEL").filter(|l| !["WORK", "HOME", "CELL"].iter().any(|w| l.param("TYPE").unwrap_or("").to_uppercase().contains(w))).map(|l| l.value.clone());
        set("mobilePhone", phone("CELL").into_iter().chain(plain).next().map_or(Value::Null, Value::from));
        set("businessPhones", phone("WORK").into_iter().take(2).collect());
        set("homePhones", phone("HOME").into_iter().take(2).collect());
        for (k, w) in [("homeAddress", "HOME"), ("businessAddress", "WORK")] {
            let Some(l) = file.all("ADR").find(|l| l.param("TYPE").map_or(w == "HOME", |t| t.to_uppercase().contains(w))) else { continue };
            let a: Vec<String> = split(&l.value, ';').iter().map(|p| unescape(p)).collect();
            set(k, json!({"street": at(&a, 2), "city": at(&a, 3), "state": at(&a, 4), "postalCode": at(&a, 5), "countryOrRegion": at(&a, 6)}))
        }
        if let Some(d) = file.get("BDAY").and_then(|l| When::parse(&l.value, None, &[])) {
            set("birthday", format!("{}T12:00:00Z", d.local().date()).into())
        }
        return Ok(o.into());
    }
    let zones = ical::zones(file);
    let mut items = file.blocks.iter().filter(|b| is_item(b));
    let (Some(b), None) = (items.next(), items.next()) else { return no("cannot", "") };
    // one day of many that is another way cannot be sent
    if b.get("RECURRENCE-ID").is_some() || b.get("EXDATE").is_some() || b.get("RDATE").is_some() || b.all("RRULE").count() > 1 {
        return no("cannot", "");
    }
    let notes = json!({"contentType": "text", "content": b.text("DESCRIPTION")});
    let again = |start: Option<NaiveDate>| match (b.get("RRULE"), start) {
        (None, _) => Ok(Value::Null),
        (Some(r), Some(d)) => pattern(&r.value, d).map_or_else(|| no("cannot", ""), Ok),
        _ => no("cannot", ""),
    };
    if (b.name == "VTODO") != (kind == "t") {
        return no("cannot", "");
    }
    if kind == "t" {
        let due = b.get("DUE").and_then(|l| When::read(l, &zones)).map(|w| w.local().date());
        set("title", b.text("SUMMARY").into());
        set("body", notes);
        set("dueDateTime", due.map_or(Value::Null, |d| json!({"dateTime": format!("{d}T00:00:00"), "timeZone": "UTC"})));
        set("importance", match b.text("PRIORITY").parse::<u32>().unwrap_or(0) { 1..=4 => "high", 6..=9 => "low", _ => "normal" }.into());
        set("status", if is_done(b) { "completed" } else { "notStarted" }.into());
        let r = again(due)?;
        if old || !r.is_null() {
            set("recurrence", r)
        }
        return Ok(o.into());
    }
    let Some(start) = b.get("DTSTART").and_then(|l| When::read(l, &zones)) else { return no("cannot", "") };
    let end = start.plus(ical::length(b, &start, &zones));
    let when = |w: &When| match w {
        When::Day(d) => json!({"dateTime": format!("{d}T00:00:00"), "timeZone": "UTC"}),
        When::At(t) => json!({"dateTime": t.format("%Y-%m-%dT%H:%M:%S").to_string(), "timeZone": t.timezone().name()}),
        When::Float(t) => json!({"dateTime": t.format("%Y-%m-%dT%H:%M:%S").to_string(), "timeZone": ical::here().unwrap_or(Tz::UTC).name()}),
    };
    set("subject", b.text("SUMMARY").into());
    set("body", notes);
    set("isAllDay", start.is_day().into());
    set("start", when(&start));
    set("end", when(&if start.is_day() && end == start { end.plus(TimeDelta::days(1)) } else { end }));
    set("location", json!({"displayName": b.text("LOCATION")}));
    let first = match &start {
        When::At(t) => t.date_naive(),
        w => w.local().date(),
    };
    let r = again(Some(first))?;
    if old || !r.is_null() {
        set("recurrence", r)
    }
    let before = b.blocks.iter().find(|b| b.name == "VALARM").and_then(|a| a.get("TRIGGER")).and_then(|t| ical::duration(&t.value)).map(|d| -d.num_minutes());
    set("isReminderOn", before.is_some().into());
    if let Some(m) = before.filter(|m| *m >= 0) {
        set("reminderMinutesBeforeStart", m.into())
    }
    Ok(o.into())
}

impl Graph {
    pub fn new(token: String) -> Graph {
        Graph { web: Web::default(), token }
    }

    fn call(&mut self, method: &str, to: &str, etag: &str, body: Option<&Value>) -> Res<(u16, Value)> {
        let base = host("https://graph.microsoft.com") + "/v1.0";
        let to = if to.starts_with('/') { format!("{base}{to}") } else { to.to_string() };
        let Some(u) = Url::parse(&to).ok().filter(|_| to.starts_with(&base)) else { return no("elsewhere", to) };
        let sign = format!("Bearer {}", self.token);
        let mut head = vec![("Authorization", &*sign), ("Accept", "application/json"), ("Prefer", "outlook.timezone=\"UTC\", outlook.body-content-type=\"text\"")];
        if !etag.is_empty() {
            head.push(("If-Match", etag))
        }
        if body.is_some() {
            head.push(("Content-Type", "application/json"))
        }
        let body = body.map_or(String::new(), Value::to_string);
        for tries in 0.. {
            let r = self.web.send(method, &u, &head, body.as_bytes())?;
            match r.status {
                401 => return no("login", ""),
                // it is asked too often
                429 | 503 | 504 if tries < 3 => {
                    let wait = r.get("Retry-After").and_then(|s| s.parse().ok()).unwrap_or(2u64).min(30);
                    let end = Instant::now() + Duration::from_secs(wait);
                    while Instant::now() < end && !stopped() {
                        std::thread::sleep(Duration::from_millis(100))
                    }
                }
                s if s >= 500 || s == 429 => return no("server", format!("graph.microsoft.com {s}")),
                s => return Ok((s, serde_json::from_slice(&r.body).unwrap_or_default())),
            }
        }
        no("server", "graph.microsoft.com")
    }

    /// All pages of a list
    fn all(&mut self, to: &str) -> Res<Vec<Value>> {
        let mut to = to.to_string();
        let mut all = Vec::new();
        for _ in 0..2000 {
            if stopped() {
                return no("stopped", "");
            }
            let (s, mut v) = self.call("GET", &to, "", None)?;
            if s != 200 {
                return no("server", format!("graph.microsoft.com {s} {}", text(&v["error"]["code"])));
            }
            if let Some(l) = v["value"].as_array_mut() {
                all.append(l)
            }
            match v["@odata.nextLink"].as_str() {
                Some(n) => to = n.into(),
                None => break,
            }
        }
        Ok(all)
    }
}

/// Where the items of a list are, and where one of them is
fn paths(url: &str) -> (&str, String, String) {
    let (kind, id) = url.split_once('/').unwrap_or((url, ""));
    match kind {
        "c" => (kind, format!("/me/calendars/{id}/events"), "/me/events".into()),
        "t" => (kind, format!("/me/todo/lists/{id}/tasks"), format!("/me/todo/lists/{id}/tasks")),
        _ if id.is_empty() => (kind, "/me/contacts".into(), "/me/contacts".into()),
        _ => (kind, format!("/me/contactFolders/{id}/contacts"), "/me/contacts".into()),
    }
}

impl Remote for Graph {
    fn lists(&mut self) -> Res<Vec<Far>> {
        let far = |kind: &str, v: &Value, name: &str, ro| Far { url: format!("{kind}/{}", text(&v["id"])), contacts: kind == "p", name: text(&v[name]).into(), ro, mark: String::new() };
        let mut all: Vec<Far> = self.all("/me/calendars?$top=100")?.iter().map(|v| far("c", v, "name", v["canEdit"] == false)).collect();
        all.extend(self.all("/me/todo/lists")?.iter().map(|v| far("t", v, "displayName", false)));
        all.push(Far { url: "p".into(), contacts: true, name: "Contacts".into(), ro: false, mark: String::new() });
        all.extend(self.all("/me/contactFolders?$top=100")?.iter().map(|v| far("p", v, "displayName", false)));
        Ok(all)
    }

    fn items(&mut self, l: &List) -> Res<Vec<Thing>> {
        let (kind, list, _) = paths(&l.url);
        let all = match kind {
            "c" => {
                let mut all = self.all(&format!("{list}?$top=50"))?;
                // what is another way on one day has to be asked for
                for v in all.iter_mut().filter(|v| text(&v["type"]) == "seriesMaster") {
                    let (s, more) = self.call("GET", &format!("/me/events/{}?$select=cancelledOccurrences,id&$expand=exceptionOccurrences", text(&v["id"])), "", None)?;
                    if s == 200 {
                        for k in ["cancelledOccurrences", "exceptionOccurrences"] {
                            v[k] = more[k].clone()
                        }
                    }
                }
                all
            }
            "p" => self.all(&format!("{list}?$top=100"))?,
            _ => self.all(&list)?,
        };
        let make = match kind {
            "c" => event,
            "p" => person,
            _ => task,
        };
        Ok(all.iter().filter_map(|v| Some(Thing { href: text(&v["id"]).into(), etag: text(&v["@odata.etag"]).into(), text: Some(make(v)?) })).collect())
    }

    fn fetch(&mut self, l: &List, hrefs: &[String]) -> Res<Vec<Thing>> {
        Ok(self.items(l)?.into_iter().filter(|t| hrefs.contains(&t.href)).collect())
    }

    fn put(&mut self, l: &List, old: Option<(&str, &str)>, _: &str, s: &str) -> Res<Option<(String, String)>> {
        let (kind, list, one) = paths(&l.url);
        let what = said(kind, s, old.is_some())?;
        let (status, v) = match old {
            Some((id, etag)) => self.call("PATCH", &format!("{one}/{id}"), etag, Some(&what))?,
            None => self.call("POST", &list, "", Some(&what))?,
        };
        match status {
            200..300 => Ok(Some((text(&v["id"]).into(), text(&v["@odata.etag"]).into()))),
            409 | 412 => Ok(None),
            _ => no("refused", format!("{status} {}", text(&v["error"]["message"]))),
        }
    }

    fn remove(&mut self, l: &List, id: &str, etag: &str) -> Res<bool> {
        let (_, _, one) = paths(&l.url);
        match self.call("DELETE", &format!("{one}/{id}"), etag, None)?.0 {
            200..300 | 404 | 410 => Ok(true),
            409 | 412 => Ok(false),
            s => no("refused", s),
        }
    }
}
