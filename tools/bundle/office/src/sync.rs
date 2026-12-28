//! The same appointments, tasks and people here and on a server.
//!
//! An account is a server (CalDAV and CardDAV), the address of an .ics file that somebody publishes, or Google or
//! Microsoft, see cloud.rs. Each of its lists is a folder here. `HOME/.sync/ACCOUNT.json` remembers how every file was
//! when both sides were the same, so that it is known afterwards which side has changed it:
//!
//! - changed on one side: the other gets it, and what went on one side goes on the other
//! - changed on both: the server has its way, and what was here stays as an item of its own
//! - changed on one side and gone on the other: it stays
//!
//! A server that all at once has nothing any more is not believed, and a folder that is gone is filled again.
//! Passwords are asked for from dn, which has them from the password store. They are in no file.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use chrono::Local;
use md5::{Digest, Md5};
use serde_json::{Value, json};
use url::Url;

use crate::cloud::{self, Graph};
use crate::day::{file_name, is_item, new_uid, pieces, put_file, table, uid_of};
use crate::ical::{self, Block, Line};
use crate::places::{No, Res, ask, free_name, no, safe_name, stopped};
use crate::web::{Reply, Web, is_here};

#[derive(Clone, Default)]
pub struct Item {
    pub href: String,
    etag: String,
    hash: String,
}

#[derive(Default)]
pub struct List {
    pub url: String,
    pub contacts: bool,
    /// `calendar/Work`
    dir: String,
    ro: bool,
    mark: String,
    items: BTreeMap<String, Item>,
}

/// A list on the server
pub struct Far {
    pub url: String,
    pub contacts: bool,
    pub name: String,
    pub ro: bool,
    /// is another one when anything in it was changed; or empty
    pub mark: String,
}

/// An item there; with its text when that was no more trouble
pub struct Thing {
    pub href: String,
    pub etag: String,
    pub text: Option<String>,
}

pub trait Remote {
    fn lists(&mut self) -> Res<Vec<Far>>;
    fn items(&mut self, l: &List) -> Res<Vec<Thing>>;
    fn fetch(&mut self, l: &List, hrefs: &[String]) -> Res<Vec<Thing>>;
    /// New, or in place of OLD (href, etag). None: somebody else was faster
    fn put(&mut self, l: &List, old: Option<(&str, &str)>, name: &str, text: &str) -> Res<Option<(String, String)>>;
    /// False: it was changed meanwhile
    fn remove(&mut self, l: &List, href: &str, etag: &str) -> Res<bool>;
}

#[derive(Default)]
struct Account {
    id: String,
    /// dav, ics, google, microsoft
    kind: String,
    address: String,
    user: String,
    last: String,
    code: String,
    text: String,
    lists: Vec<List>,
}

#[derive(Default)]
struct Count {
    got: u32,
    sent: u32,
    gone: u32,
    both: u32,
    kept: u32,
}

fn hash(b: &[u8]) -> String {
    Md5::digest(b).iter().map(|b| format!("{b:02x}")).collect()
}

/// Two servers may write the same address in two ways
fn key(href: &str) -> String {
    let path = Url::parse(href).map_or(href.to_string(), |u| u.path().to_string() + &u.query().map_or(String::new(), |q| format!("?{q}")));
    percent_encoding::percent_decode_str(&path).decode_utf8_lossy().into_owned()
}

// ---- What is remembered

impl Account {
    fn file(home: &Path, id: &str) -> PathBuf {
        home.join(".sync").join(format!("{}.json", file_name(id)))
    }

    fn load(p: &Path) -> Option<Account> {
        let v: Value = serde_json::from_slice(&fs::read(p).ok()?).ok()?;
        let s = |v: &Value, k: &str| v[k].as_str().unwrap_or("").to_string();
        let lists = v["lists"].as_array().into_iter().flatten().map(|l| List {
            url: s(l, "url"),
            contacts: l["contacts"] == true,
            dir: s(l, "dir"),
            ro: l["readonly"] == true,
            mark: s(l, "mark"),
            items: l["items"].as_object().into_iter().flatten().map(|(k, i)| (k.clone(), Item { href: s(i, "href"), etag: s(i, "etag"), hash: s(i, "hash") })).collect(),
        });
        // a folder that is somewhere else would be written to
        let lists = lists.filter(|l| l.dir.split('/').count() == 2 && !l.dir.contains("..") && !l.dir.contains('\\')).collect();
        Some(Account { id: s(&v, "id"), kind: s(&v, "kind"), address: s(&v, "address"), user: s(&v, "user"), last: s(&v, "last"), code: s(&v, "code"), text: s(&v, "text"), lists })
    }

    fn save(&self, home: &Path) -> Res<()> {
        let lists: Vec<Value> = self.lists.iter().map(|l| {
            let items: serde_json::Map<String, Value> = l.items.iter().map(|(k, i)| (k.clone(), json!({"href": i.href, "etag": i.etag, "hash": i.hash}))).collect();
            json!({"url": l.url, "contacts": l.contacts, "dir": l.dir, "readonly": l.ro, "mark": l.mark, "items": items})
        }).collect();
        let v = json!({"id": self.id, "kind": self.kind, "address": self.address, "user": self.user, "last": self.last, "code": self.code, "text": self.text, "lists": lists});
        put_file(&Account::file(home, &self.id), format!("{v:#}\n").as_bytes())
    }

    fn all(home: &Path) -> Vec<Account> {
        let files = fs::read_dir(home.join(".sync")).into_iter().flatten().flatten().map(|f| f.path());
        let mut a: Vec<_> = files.filter(|p| p.extension().is_some_and(|e| e == "json")).filter_map(|p| Account::load(&p)).collect();
        a.sort_by(|a, b| a.id.cmp(&b.id));
        a
    }

    fn remote(&self) -> Res<Box<dyn Remote>> {
        Ok(match &*self.kind {
            "ics" => Box::new(Feed { web: Web::default(), url: address(&self.address)?, name: String::new(), text: None }),
            "google" => {
                let token = cloud::token("google", &self.id, &self.user)?;
                let dav = |u: &str| Url::parse(u).or_else(|_| no("nodav", u));
                let mail: String = url::form_urlencoded::byte_serialize(self.user.as_bytes()).collect();
                let starts = [(false, dav(&cloud::google_calendar(&mail))?), (true, dav(&cloud::google_people(&mail))?)];
                Box::new(Dav { web: Web::default(), auth: Auth::Bearer(token), starts: starts.into() })
            }
            "microsoft" => Box::new(Graph::new(cloud::token("microsoft", &self.id, &self.user)?)),
            _ => {
                let password = ask("password", &self.id)?;
                let password = if password.is_empty() { ask("password-new", &self.id)? } else { password };
                if password.is_empty() {
                    return no("nopassword", "");
                }
                Box::new(Dav { web: Web::default(), auth: Auth::Basic(self.user.clone(), password), starts: doors(&self.address)? })
            }
        })
    }
}

/// "cloud.example.org/dav" is https
fn address(s: &str) -> Res<Url> {
    let s = s.trim();
    let s = match s.split_once("://") {
        Some(("webcal" | "webcals", rest)) => format!("https://{rest}"),
        Some(_) => s.into(),
        None => format!("https://{s}"),
    };
    match Url::parse(&s) {
        Ok(u) if u.host_str().is_some_and(|h| !h.is_empty()) => Ok(u),
        _ => no("address", s),
    }
}

/// Where to knock for the calendars and for the people of this address
fn doors(s: &str) -> Res<Vec<(bool, Url)>> {
    let one = |c: &str, p: &str| Ok(vec![(false, address(c)?), (true, address(p)?)]);
    let s = s.trim();
    let domain = if s.contains("://") { "" } else { s.rsplit('@').next().unwrap_or("") };
    match &*domain.to_lowercase() {
        "icloud.com" | "me.com" | "mac.com" => return one("caldav.icloud.com", "contacts.icloud.com"),
        "fastmail.com" | "fastmail.fm" => return one("caldav.fastmail.com", "carddav.fastmail.com"),
        "mailbox.org" => return one("dav.mailbox.org", "dav.mailbox.org"),
        "posteo.de" | "posteo.net" => return one("posteo.de:8443", "posteo.de:8443"),
        "gmx.net" | "gmx.de" | "gmx.at" | "gmx.ch" => return one("caldav.gmx.net", "carddav.gmx.net"),
        "web.de" => return one("caldav.web.de", "carddav.web.de"),
        "yahoo.com" => return one("caldav.calendar.yahoo.com", "carddav.address.yahoo.com"),
        _ => {}
    }
    let u = address(if domain.is_empty() || !s.contains('@') { s } else { domain })?;
    let known = |n: &str| u.join(&format!("/.well-known/{n}")).or_else(|_| no("address", s));
    let mut all = Vec::new();
    if u.path() != "/" {
        all.extend([(false, u.clone()), (true, u.clone())])
    }
    all.extend([(false, known("caldav")?), (true, known("carddav")?)]);
    if u.path() == "/" {
        all.extend([(false, u.clone()), (true, u)])
    }
    Ok(all)
}

// ---- A server that speaks CalDAV and CardDAV

enum Auth {
    Basic(String, String),
    /// user, password, and what the server has said: realm, nonce, opaque, whether it wants a counter
    Digest(String, String, [String; 3], bool, u32),
    Bearer(String),
}

struct Dav {
    web: Web,
    auth: Auth,
    starts: Vec<(bool, Url)>,
}

/// What a server says about one address
#[derive(Default, Debug)]
struct About {
    href: String,
    good: bool,
    etag: String,
    mark: String,
    name: String,
    kinds: Vec<String>,
    /// VEVENT, VTODO
    parts: Vec<String>,
    may: Option<Vec<String>>,
    data: Option<String>,
    me: Option<String>,
    calendars: Vec<String>,
    people: Vec<String>,
}

fn answers(r: &Reply) -> Res<Vec<About>> {
    let text = r.text();
    let Ok(doc) = roxmltree::Document::parse(text.trim_start_matches('\u{feff}').trim()) else { return no("nodav", "") };
    let is = |n: &roxmltree::Node, s: &str| n.is_element() && n.tag_name().name() == s;
    let mut all = Vec::new();
    for r in doc.root_element().children().filter(|n| is(n, "response")) {
        let mut a = About::default();
        let hrefs = |n: roxmltree::Node| n.children().filter(|n| is(n, "href")).filter_map(|n| n.text().map(|t| t.trim().to_string())).collect::<Vec<_>>();
        a.href = hrefs(r).into_iter().next().unwrap_or_default();
        let fine = |n: roxmltree::Node| n.children().find(|n| is(n, "status")).and_then(|n| n.text()).is_none_or(|t| t.contains(" 2"));
        a.good = fine(r);
        for p in r.children().filter(|n| is(n, "propstat")).filter(|n| fine(*n)) {
            for v in p.children().filter(|n| is(n, "prop")).flat_map(|n| n.children()).filter(|n| n.is_element()) {
                let text = || v.descendants().filter_map(|n| if n.is_text() { n.text() } else { None }).collect::<String>();
                match v.tag_name().name() {
                    "getetag" => a.etag = text().trim().into(),
                    "getctag" => a.mark = text().trim().into(),
                    "displayname" => a.name = text().trim().into(),
                    "resourcetype" => a.kinds = v.children().filter(|n| n.is_element()).map(|n| n.tag_name().name().to_string()).collect(),
                    "supported-calendar-component-set" => a.parts = v.children().filter_map(|n| n.attribute("name")).map(|n| n.to_uppercase()).collect(),
                    "current-user-privilege-set" => a.may = Some(v.descendants().filter(|n| n.is_element()).map(|n| n.tag_name().name().to_string()).collect()),
                    "calendar-data" | "address-data" => a.data = Some(text()),
                    "current-user-principal" => a.me = hrefs(v).into_iter().next(),
                    "calendar-home-set" => a.calendars = hrefs(v),
                    "addressbook-home-set" => a.people = hrefs(v),
                    _ => {}
                }
            }
        }
        all.push(a)
    }
    Ok(all)
}

const SPACES: &str = r#"xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:P="urn:ietf:params:xml:ns:carddav" xmlns:S="http://calendarserver.org/ns/""#;

fn xml(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Whether a password for one address may go to the other: the same host, one below it, or one of the hosts of iCloud
fn trusted(from: &Url, to: &Url) -> bool {
    let host = |u: &Url| u.host_str().unwrap_or("").to_lowercase();
    let (a, b) = (host(from), host(to));
    let safe = to.scheme() == "https" || is_here(to) && from.scheme() == "http";
    safe && (a == b && (!is_here(to) || from.port() == to.port()) || b.ends_with(&format!(".{a}")) || a.ends_with(".icloud.com") && b.ends_with(".icloud.com"))
}

/// What is in `Digest realm="x", nonce="y"`
fn said(s: &str, name: &str) -> Option<String> {
    let low = s.to_lowercase();
    let mut from = 0;
    while let Some(i) = low[from..].find(&format!("{name}=")).map(|i| i + from) {
        if i == 0 || !low.as_bytes()[i - 1].is_ascii_alphanumeric() {
            let v = &s[i + name.len() + 1..];
            return Some(match v.strip_prefix('"') {
                Some(v) => v.split('"').next().unwrap_or("").into(),
                None => v.split([',', ' ']).next().unwrap_or("").into(),
            });
        }
        from = i + 1
    }
    None
}

impl Dav {
    fn sign(&mut self, method: &str, u: &Url) -> String {
        match &mut self.auth {
            Auth::Basic(user, password) => format!("Basic {}", B64.encode(format!("{user}:{password}"))),
            Auth::Bearer(t) => format!("Bearer {t}"),
            Auth::Digest(user, password, [realm, nonce, opaque], counted, n) => {
                *n += 1;
                let uri = u.path().to_string() + &u.query().map_or(String::new(), |q| format!("?{q}"));
                let md = |s: String| hash(s.as_bytes());
                let (a, b) = (md(format!("{user}:{realm}:{password}")), md(format!("{method}:{uri}")));
                let mut s = format!(r#"Digest username="{user}", realm="{realm}", nonce="{nonce}", uri="{uri}""#);
                if *counted {
                    let (nc, own) = (format!("{n:08x}"), &new_uid()[..16]);
                    s += &format!(r#", qop=auth, nc={nc}, cnonce="{own}", response="{}""#, md(format!("{a}:{nonce}:{nc}:{own}:auth:{b}")))
                } else {
                    s += &format!(r#", response="{}""#, md(format!("{a}:{nonce}:{b}")))
                }
                if !opaque.is_empty() {
                    s += &format!(r#", opaque="{opaque}""#)
                }
                s
            }
        }
    }

    /// Follows the server to where it sends us. Gives where that was
    fn go(&mut self, method: &str, u: &Url, head: &[(&str, &str)], body: &str) -> Res<(Url, Reply)> {
        let mut u = u.clone();
        let mut signed = 0;
        for _ in 0..8 {
            let sign = self.sign(method, &u);
            let mut all = vec![("Authorization", &*sign)];
            all.extend(head);
            let r = self.web.send(method, &u, &all, body.as_bytes())?;
            match r.status {
                301 | 302 | 307 | 308 => {
                    let Some(to) = r.get("Location").and_then(|l| u.join(l).ok()) else { return no("nodav", u.host_str().unwrap_or("")) };
                    if !trusted(&u, &to) {
                        return no("elsewhere", to.origin().ascii_serialization());
                    }
                    u = to
                }
                401 => {
                    signed += 1;
                    let ask = r.all("WWW-Authenticate").find(|a| a.trim_start().to_lowercase().starts_with("digest")).map(String::from);
                    let (user, password) = match &self.auth {
                        Auth::Basic(u, p) | Auth::Digest(u, p, ..) => (u.clone(), p.clone()),
                        Auth::Bearer(_) => return no("login", ""),
                    };
                    match ask {
                        Some(a) if signed < 3 && said(&a, "algorithm").is_none_or(|a| a.eq_ignore_ascii_case("md5")) => {
                            let part = |n| said(&a, n).unwrap_or_default();
                            self.auth = Auth::Digest(user, password, [part("realm"), part("nonce"), part("opaque")], part("qop").split(',').any(|q| q.trim() == "auth"), 0)
                        }
                        _ => return no("login", ""),
                    }
                }
                _ => return Ok((u, r)),
            }
        }
        no("nodav", u.host_str().unwrap_or(""))
    }

    fn look(&mut self, u: &Url, depth: &str, props: &str) -> Res<(Url, Vec<About>)> {
        let body = format!(r#"<?xml version="1.0" encoding="utf-8"?><D:propfind {SPACES}><D:prop>{props}</D:prop></D:propfind>"#);
        let (at, r) = self.go("PROPFIND", u, &[("Depth", depth), ("Content-Type", "application/xml; charset=utf-8")], &body)?;
        match r.status {
            207 => Ok((at, answers(&r)?)),
            // a server for one of the two kinds only, or none of them
            403 | 404 | 405 | 410 | 501 | 200 | 400 => no("nodav", at.host_str().unwrap_or("")),
            s => no("server", format!("{} {s}", at.host_str().unwrap_or(""))),
        }
    }

    /// The calendars, or the address books, that can be found from here
    fn find(&mut self, contacts: bool, start: &Url) -> Res<Vec<Far>> {
        const WHO: &str = "<D:current-user-principal/><D:resourcetype/><C:calendar-home-set/><P:addressbook-home-set/>";
        const WHAT: &str = "<D:displayname/><D:resourcetype/><D:current-user-privilege-set/><C:supported-calendar-component-set/><S:getctag/>";
        let kind = if contacts { "addressbook" } else { "calendar" };
        let (mut at, about) = self.look(start, "0", WHO)?;
        let mut about = about.into_iter().next().unwrap_or_default();
        let homes = |a: &About| if contacts { a.people.clone() } else { a.calendars.clone() };
        let mut places: Vec<(Url, &str)> = Vec::new();
        if about.kinds.iter().any(|k| k == kind) {
            places.push((at.clone(), "0"))
        } else {
            if homes(&about).is_empty() && let Some(me) = about.me.clone() {
                let Ok(me) = at.join(&me) else { return no("nodav", "") };
                if !trusted(start, &me) {
                    return no("elsewhere", me.origin().ascii_serialization());
                }
                let (there, a) = self.look(&me, "0", WHO)?;
                at = there;
                about = a.into_iter().next().unwrap_or_default()
            }
            for h in homes(&about) {
                match at.join(&h) {
                    Ok(u) if trusted(start, &u) => places.push((u, "1")),
                    Ok(u) => return no("elsewhere", u.origin().ascii_serialization()),
                    _ => {}
                }
            }
            // an address that leads into the middle
            if places.is_empty() && about.kinds.iter().any(|k| k == "collection") {
                places.push((at, "1"))
            }
        }
        let mut all = Vec::new();
        for (u, depth) in places {
            let (at, list) = self.look(&u, depth, WHAT)?;
            for a in list.into_iter().filter(|a| a.kinds.iter().any(|k| k == kind)) {
                // a calendar for what only a server needs
                if !a.parts.is_empty() && !a.parts.iter().any(|p| p == "VEVENT" || p == "VTODO") {
                    continue;
                }
                let Ok(url) = at.join(&a.href) else { continue };
                let last = percent_encoding::percent_decode_str(url.path().trim_end_matches('/').rsplit('/').next().unwrap_or("")).decode_utf8_lossy().into_owned();
                let ro = a.may.is_some_and(|m| !m.iter().any(|m| ["write", "write-content", "bind", "all"].contains(&&**m)));
                all.push(Far { url: url.into(), contacts, name: if a.name.is_empty() { last } else { a.name }, ro, mark: a.mark })
            }
        }
        Ok(all)
    }
}

impl Remote for Dav {
    fn lists(&mut self) -> Res<Vec<Far>> {
        let mut all: Vec<Far> = Vec::new();
        let mut why: Option<No> = None;
        for (contacts, start) in self.starts.clone() {
            if all.iter().any(|f| f.contacts == contacts) {
                continue;
            }
            match self.find(contacts, &start) {
                Ok(l) => all.extend(l),
                Err(e) if ["login", "stopped", "certificate"].contains(&e.code) => return Err(e),
                Err(e) => why = Some(why.unwrap_or(e)),
            }
        }
        match why {
            Some(e) if all.is_empty() => Err(e),
            _ if all.is_empty() => no("nodav", ""),
            _ => Ok(all),
        }
    }

    fn items(&mut self, l: &List) -> Res<Vec<Thing>> {
        let Ok(u) = Url::parse(&l.url) else { return no("nodav", "") };
        let (at, all) = self.look(&u, "1", "<D:getetag/><D:resourcetype/>")?;
        let own = key(at.as_str());
        let all = all.into_iter().filter(|a| a.good && !a.kinds.iter().any(|k| k == "collection"));
        Ok(all.filter_map(|a| at.join(&a.href).ok().map(|u| Thing { href: u.into(), etag: a.etag, text: None })).filter(|t| key(&t.href) != own).collect())
    }

    fn fetch(&mut self, l: &List, hrefs: &[String]) -> Res<Vec<Thing>> {
        let Ok(u) = Url::parse(&l.url) else { return no("nodav", "") };
        let (name, data) = if l.contacts { ("P:addressbook-multiget", "P:address-data") } else { ("C:calendar-multiget", "C:calendar-data") };
        let mut body = format!(r#"<?xml version="1.0" encoding="utf-8"?><{name} {SPACES}><D:prop><D:getetag/><{data}/></D:prop>"#);
        for h in hrefs {
            let path = Url::parse(h).map_or(h.clone(), |u| u.path().into());
            body += &format!("<D:href>{}</D:href>", xml(&path))
        }
        body += &format!("</{name}>");
        let (at, r) = self.go("REPORT", &u, &[("Depth", "1"), ("Content-Type", "application/xml; charset=utf-8")], &body)?;
        if r.status == 207 {
            let all = answers(&r)?.into_iter().filter(|a| a.good && a.data.is_some());
            return Ok(all.filter_map(|a| at.join(&a.href).ok().map(|u| Thing { href: u.into(), etag: a.etag, text: a.data })).collect());
        }
        // one after the other then
        let mut all = Vec::new();
        for h in hrefs {
            let Ok(u) = Url::parse(h) else { continue };
            let (_, r) = self.go("GET", &u, &[], "")?;
            if r.good() {
                all.push(Thing { href: h.clone(), etag: r.get("ETag").unwrap_or("").into(), text: Some(r.text()) })
            }
        }
        Ok(all)
    }

    fn put(&mut self, l: &List, old: Option<(&str, &str)>, name: &str, text: &str) -> Res<Option<(String, String)>> {
        let u = match old {
            Some((href, _)) => Url::parse(href),
            None => Url::parse(&l.url).and_then(|mut u| {
                if !u.path().ends_with('/') {
                    u.set_path(&format!("{}/", u.path()))
                }
                let mut all = u.clone();
                if let Ok(mut p) = all.path_segments_mut() {
                    p.pop_if_empty().push(name);
                }
                Ok(all)
            }),
        };
        let Ok(u) = u else { return no("nodav", "") };
        let mut head = vec![("Content-Type", if l.contacts { "text/vcard; charset=utf-8" } else { "text/calendar; charset=utf-8" })];
        match old {
            Some((_, "")) => {}
            Some((_, etag)) => head.push(("If-Match", etag)),
            None => head.push(("If-None-Match", "*")),
        }
        let (at, r) = self.go("PUT", &u, &head, text)?;
        match r.status {
            200..300 => {
                let to = r.get("Location").and_then(|l| at.join(l).ok()).unwrap_or(at);
                Ok(Some((to.into(), r.get("ETag").unwrap_or("").into())))
            }
            412 => Ok(None),
            507 => no("full", ""),
            s if s >= 500 => no("server", format!("{} {s}", u.host_str().unwrap_or(""))),
            s => no("refused", s),
        }
    }

    fn remove(&mut self, _: &List, href: &str, etag: &str) -> Res<bool> {
        let Ok(u) = Url::parse(href) else { return no("nodav", "") };
        // nobody gets a letter because of this
        let mut head = vec![("Schedule-Reply", "F")];
        if !etag.is_empty() {
            head.push(("If-Match", etag))
        }
        let (_, r) = self.go("DELETE", &u, &head, "")?;
        match r.status {
            200..300 | 404 | 410 => Ok(true),
            412 => Ok(false),
            s if s >= 500 => no("server", format!("{} {s}", u.host_str().unwrap_or(""))),
            s => no("refused", s),
        }
    }
}

// ---- An .ics file that somebody publishes

struct Feed {
    web: Web,
    url: Url,
    name: String,
    text: Option<String>,
}

impl Feed {
    fn text(&mut self) -> Res<String> {
        if let Some(t) = &self.text {
            return Ok(t.clone());
        }
        let mut u = self.url.clone();
        for _ in 0..8 {
            let r = self.web.send("GET", &u, &[("Accept", "text/calendar, text/vcard, */*;q=0.1")], b"")?;
            match r.status {
                301 | 302 | 303 | 307 | 308 => match r.get("Location").and_then(|l| u.join(l).ok()) {
                    // there is no password, but the address itself is often a secret
                    Some(to) if to.scheme() == "https" || is_here(&to) && is_here(&u) => u = to,
                    _ => return no("elsewhere", u.host_str().unwrap_or("")),
                },
                200 => {
                    let t = r.text();
                    if !t.contains("BEGIN:VCALENDAR") && !t.contains("BEGIN:VCARD") {
                        return no("format", u.host_str().unwrap_or(""));
                    }
                    self.name = ical::parse(&t).iter().find_map(|b| b.get("X-WR-CALNAME").map(|l| ical::unescape(&l.value))).unwrap_or_default();
                    self.text = Some(t.clone());
                    return Ok(t);
                }
                401 | 403 => return no("login", ""),
                404 | 410 => return no("missing", u.host_str().unwrap_or("")),
                s => return no("server", format!("{} {s}", u.host_str().unwrap_or(""))),
            }
        }
        no("server", self.url.host_str().unwrap_or(""))
    }
}

impl Remote for Feed {
    fn lists(&mut self) -> Res<Vec<Far>> {
        let t = self.text()?;
        let name = if self.name.is_empty() { self.url.host_str().unwrap_or("").into() } else { self.name.clone() };
        Ok(vec![Far { url: self.url.to_string(), contacts: t.contains("BEGIN:VCARD") && !t.contains("BEGIN:VCALENDAR"), name, ro: true, mark: hash(t.as_bytes()) }])
    }
    fn items(&mut self, l: &List) -> Res<Vec<Thing>> {
        let all = pieces(ical::parse(&self.text()?)).into_iter().filter(|p| p.0 == l.contacts);
        Ok(all.map(|(_, uid, b)| {
            let mut s = String::new();
            b.write(&mut s);
            // when it was fetched is no change
            let plain: String = s.lines().filter(|l| !l.starts_with("DTSTAMP")).collect();
            Thing { href: uid, etag: hash(plain.as_bytes()), text: Some(s) }
        }).collect())
    }
    fn fetch(&mut self, l: &List, hrefs: &[String]) -> Res<Vec<Thing>> {
        Ok(self.items(l)?.into_iter().filter(|t| hrefs.contains(&t.href)).collect())
    }
    fn put(&mut self, _: &List, _: Option<(&str, &str)>, _: &str, _: &str) -> Res<Option<(String, String)>> {
        no("readonly", "")
    }
    fn remove(&mut self, _: &List, _: &str, _: &str) -> Res<bool> {
        no("readonly", "")
    }
}

// ---- Both sides

/// What a file says, without what every program writes in its own way
fn sense(text: &str) -> Vec<String> {
    fn walk(b: &Block, all: &mut Vec<String>) {
        for l in &b.lines {
            if !["DTSTAMP", "LAST-MODIFIED", "CREATED", "SEQUENCE", "PRODID", "VERSION", "CALSCALE", "REV", "METHOD"].contains(&&*l.name) && !l.value.is_empty() {
                all.push(format!("{}:{}:{}", b.name, l.name, l.value))
            }
        }
        b.blocks.iter().filter(|b| b.name != "VTIMEZONE").for_each(|b| walk(b, all))
    }
    let mut all = Vec::new();
    ical::parse(text).iter().for_each(|b| walk(b, &mut all));
    all.sort();
    all
}

/// The UID when there is one item in it, as a server wants it
fn single(text: &str) -> Option<String> {
    let all = ical::parse(text);
    let [b] = &all[..] else { return None };
    if b.name == "VCARD" {
        return Some(uid_of(b)).filter(|_| b.get("UID").is_some());
    }
    let mut uids: Vec<_> = b.blocks.iter().filter(|b| is_item(b)).map(|b| b.get("UID").map(|l| l.value.clone())).collect();
    uids.dedup();
    if uids.len() == 1 { uids.remove(0) } else { None }
}

/// The same thing as another one, so that both can be there
fn twin(text: &str) -> String {
    let uid = new_uid();
    let mut out = String::new();
    for mut b in ical::parse(text) {
        let title = |b: &mut Block, name: &str| {
            let t = b.text(name);
            b.set_text(name, &format!("{t} (2)"))
        };
        if b.name == "VCARD" {
            b.set(Line::new("UID", &*uid));
            title(&mut b, "FN")
        }
        for i in b.blocks.iter_mut().filter(|b| is_item(b)) {
            i.set(Line::new("UID", &*uid));
            title(i, "SUMMARY")
        }
        b.write(&mut out)
    }
    out
}

/// For a server that has not seen it: it must write no invitations
fn quiet(text: &str) -> String {
    let mut out = String::new();
    for mut b in ical::parse(text) {
        b.drop_all(&["METHOD"]);
        for i in b.blocks.iter_mut().filter(|b| is_item(b)) {
            for l in i.lines.iter_mut().filter(|l| ["ATTENDEE", "ORGANIZER"].contains(&&*l.name)) {
                if l.param("SCHEDULE-AGENT").is_none() {
                    *l = l.clone().with("SCHEDULE-AGENT", "CLIENT")
                }
            }
        }
        b.write(&mut out)
    }
    out
}

struct Work<'a> {
    dir: PathBuf,
    far: &'a mut dyn Remote,
    l: &'a mut List,
    n: Count,
}

impl Work<'_> {
    fn end(&self) -> &'static str {
        if self.l.contacts { "vcf" } else { "ics" }
    }

    fn here(&self) -> Res<BTreeMap<String, String>> {
        let mut all = BTreeMap::new();
        for f in fs::read_dir(&self.dir)?.flatten() {
            let name = f.file_name().to_string_lossy().into_owned();
            if !name.starts_with('.') && name.to_lowercase().ends_with(&format!(".{}", self.end())) {
                all.insert(name, hash(&fs::read(f.path())?));
            }
        }
        Ok(all)
    }

    /// Takes what the server has. FILE: where it was until now
    fn take(&mut self, file: Option<String>, t: &Thing) -> Res<()> {
        let Some(text) = &t.text else { return Ok(()) };
        let file = match file {
            Some(f) => f,
            None => {
                let uid = single(text).unwrap_or_else(|| hash(t.href.as_bytes()));
                let p = free_name(self.dir.join(format!("{}.{}", file_name(&uid), self.end())));
                p.file_name().unwrap_or_default().to_string_lossy().into_owned()
            }
        };
        put_file(&self.dir.join(&file), text.as_bytes())?;
        self.l.items.insert(file, Item { href: t.href.clone(), etag: t.etag.clone(), hash: hash(text.as_bytes()) });
        self.n.got += 1;
        Ok(())
    }

    /// Gives the server what is here. False: it has another one meanwhile
    fn give(&mut self, file: &str, old: Option<Item>) -> Res<bool> {
        let text = fs::read_to_string(self.dir.join(file)).unwrap_or_default();
        if single(&text).is_none() {
            self.n.kept += 1;
            return Ok(true);
        }
        let to = old.as_ref().map(|i| (&*i.href, &*i.etag));
        let sent = if old.is_none() { quiet(&text) } else { text.clone() };
        match self.far.put(self.l, to, file, &sent) {
            Ok(Some((href, etag))) => {
                self.l.items.insert(file.into(), Item { href, etag, hash: hash(text.as_bytes()) });
                self.n.sent += 1;
                Ok(true)
            }
            Ok(None) => Ok(false),
            // this one does not please the server; the others may
            Err(e) if ["refused", "cannot"].contains(&e.code) => {
                self.n.kept += 1;
                Ok(true)
            }
            Err(e) => Err(e),
        }
    }

    /// Both have changed it. The server has its way, and what was here becomes one of its own
    fn both(&mut self, file: &str, t: &Thing) -> Res<()> {
        let Some(there) = &t.text else { return Ok(()) };
        let here = fs::read_to_string(self.dir.join(file)).unwrap_or_default();
        if sense(&here) != sense(there) {
            let copy = twin(&here);
            let name = free_name(self.dir.join(format!("{}.{}", file_name(&single(&copy).unwrap_or_else(new_uid)), self.end())));
            put_file(&name, copy.as_bytes())?;
            self.n.both += 1;
            let name = name.file_name().unwrap_or_default().to_string_lossy().into_owned();
            self.give(&name, None)?;
        }
        self.take(Some(file.into()), t)
    }

    fn run(&mut self, mark: &str) -> Res<()> {
        let mut base = std::mem::take(&mut self.l.items);
        if !self.dir.is_dir() {
            base.clear();
            fs::create_dir_all(&self.dir)?
        }
        let here = self.here()?;
        // all are gone at once: that was not the user, or they mean the folder and not the server
        if here.is_empty() && base.len() > 4 {
            base.clear()
        }
        let same = base.len() == here.len() && base.iter().all(|(f, i)| here.get(f) == Some(&i.hash));
        self.l.items = base.clone();
        if same && !mark.is_empty() && mark == self.l.mark {
            return Ok(());
        }
        let mut there: BTreeMap<String, Thing> = self.far.items(self.l)?.into_iter().map(|t| (key(&t.href), t)).collect();
        if there.is_empty() && base.len() > 4 {
            return no("emptied", base.len());
        }

        // what is wanted from the server: with the file that it belongs to
        let mut fetch: Vec<(Thing, Option<String>, bool)> = Vec::new();
        let mut give: Vec<(String, Option<Item>)> = Vec::new();
        for (file, i) in &base {
            let now = here.get(file);
            let far = there.remove(&key(&i.href));
            let changed = now.is_some_and(|h| *h != i.hash);
            match (now, far) {
                (None, None) => {
                    self.l.items.remove(file);
                }
                (Some(_), None) if changed && !self.l.ro => {
                    self.l.items.remove(file);
                    give.push((file.clone(), None))
                }
                (Some(_), None) => {
                    fs::remove_file(self.dir.join(file))?;
                    self.l.items.remove(file);
                    self.n.gone += 1
                }
                (None, Some(t)) => {
                    if t.etag == i.etag && !self.l.ro && self.far.remove(self.l, &i.href, &i.etag)? {
                        self.n.gone += 1
                    } else {
                        fetch.push((t, None, false))
                    }
                    self.l.items.remove(file);
                }
                (Some(_), Some(t)) => match (changed, t.etag != i.etag) {
                    (false, false) => {}
                    (true, false) if !self.l.ro => give.push((file.clone(), Some(i.clone()))),
                    (true, true) if !self.l.ro => fetch.push((t, Some(file.clone()), true)),
                    _ => fetch.push((t, Some(file.clone()), false)),
                },
            }
        }
        for (file, old) in give {
            if stopped() {
                return no("stopped", "");
            }
            let had = old.clone();
            if !self.give(&file, old)?
                && let Some(i) = had
            {
                fetch.push((Thing { href: i.href, etag: String::new(), text: None }, Some(file), true))
            }
        }
        fetch.extend(there.into_values().map(|t| (t, None, false)));

        // files that nobody knows yet. One may be what the server has, from a time that is not remembered
        let mut new: BTreeMap<String, String> = BTreeMap::new();
        for f in here.keys().filter(|f| !base.contains_key(*f) && !self.l.items.contains_key(*f)) {
            let uid = single(&fs::read_to_string(self.dir.join(f)).unwrap_or_default());
            new.insert(uid.unwrap_or_else(|| format!("\0{f}")), f.clone());
        }
        for part in fetch.chunks_mut(40) {
            if stopped() {
                return no("stopped", "");
            }
            let want: Vec<String> = part.iter().filter(|f| f.0.text.is_none()).map(|f| f.0.href.clone()).collect();
            let mut got: BTreeMap<String, Thing> = BTreeMap::new();
            if !want.is_empty() {
                got = self.far.fetch(self.l, &want)?.into_iter().map(|t| (key(&t.href), t)).collect()
            }
            for (t, file, both) in part {
                if t.text.is_none() {
                    let Some(g) = got.remove(&key(&t.href)) else { continue };
                    t.text = g.text;
                    if !g.etag.is_empty() {
                        t.etag = g.etag
                    }
                }
                let known = t.text.as_deref().and_then(single).and_then(|u| new.remove(&u));
                match (file.take(), known) {
                    (Some(f), _) if *both => self.both(&f, t)?,
                    (None, Some(f)) => self.both(&f, t)?,
                    (f, _) => self.take(f, t)?,
                }
            }
        }
        for f in new.into_values() {
            if stopped() {
                return no("stopped", "");
            }
            if self.l.ro {
                self.n.kept += 1
            } else {
                self.give(&f, None)?;
            }
        }
        // what was sent has changed the mark as well
        self.l.mark = if self.n.sent + self.n.gone == 0 { mark.into() } else { String::new() };
        Ok(())
    }
}

fn run(home: &Path, a: &mut Account, n: &mut Count) -> Res<()> {
    let mut far = a.remote()?;
    let there = far.lists()?;
    let mut bad: Option<No> = None;
    for f in there {
        let at = match a.lists.iter().position(|l| key(&l.url) == key(&f.url) && l.contacts == f.contacts) {
            Some(i) => i,
            None => {
                // a list of this name that is not of this account stays as it is
                let kind = if f.contacts { "contacts" } else { "calendar" };
                let taken = |n: &str| home.join(kind).join(n).exists() || a.lists.iter().any(|l| l.dir == format!("{kind}/{n}"));
                let name = safe_name(f.name.trim().trim_start_matches('.'));
                let host = a.user.split_once('@').map(|u| u.1.to_string()).filter(|h| !h.is_empty()).or_else(|| address(&a.address).ok().and_then(|u| u.host_str().map(String::from))).unwrap_or_default();
                let names = [name.clone(), safe_name(&format!("{name} ({host})"))].into_iter().chain((2..).map(|i| safe_name(&format!("{name} {i}"))));
                let name = names.into_iter().find(|n| !taken(n)).unwrap_or(name);
                a.lists.push(List { url: f.url.clone(), contacts: f.contacts, dir: format!("{kind}/{name}"), ..List::default() });
                a.lists.len() - 1
            }
        };
        let l = &mut a.lists[at];
        l.ro = f.ro;
        let dir = home.join(&l.dir);
        let mut w = Work { dir: dir.clone(), far: &mut *far, l, n: Count::default() };
        let done = w.run(&f.mark);
        n.got += w.n.got;
        n.sent += w.n.sent;
        n.gone += w.n.gone;
        n.both += w.n.both;
        n.kept += w.n.kept;
        // the windows of dn do not change such a list
        let sign = dir.join(".readonly");
        if f.ro { let _ = fs::write(&sign, ""); } else { let _ = fs::remove_file(&sign); }
        a.save(home)?;
        match done {
            Ok(()) => {}
            Err(e) if ["login", "stopped", "unreachable", "full", "denied"].contains(&e.code) => return Err(e),
            Err(e) => bad = Some(e),
        }
    }
    bad.map_or(Ok(()), Err)
}

/// ID KIND ADDRESS USER LAST CODE TEXT LISTS of every account
pub fn accounts(home: &Path) -> Vec<u8> {
    let rows = Account::all(home).into_iter().map(|a| {
        let names: Vec<_> = a.lists.iter().map(|l| l.dir.split('/').nth(1).unwrap_or("").to_string()).collect();
        vec![a.id, a.kind, a.address, a.user, a.last, a.code, a.text, names.join("\n")]
    });
    table(rows.collect())
}

/// Makes an account, or changes one, once the server has agreed. Gives its ID
pub fn account(home: &Path, id: &str, kind: &str, to: &str, user: &str) -> Res<Vec<u8>> {
    let (to, user) = (to.trim(), user.trim());
    if !["dav", "ics", "google", "microsoft"].contains(&kind) {
        return no("request", kind);
    }
    if ["dav", "ics"].contains(&kind) && to.is_empty() {
        return no("address", "");
    }
    if ["dav", "google"].contains(&kind) && user.is_empty() {
        return no("nouser", "");
    }
    let host = if ["dav", "ics"].contains(&kind) {
        let u = &doors(to)?[0].1;
        let name = u.host_str().unwrap_or("").to_string();
        // before a password is asked for
        if u.scheme() != "https" && !is_here(u) {
            return no("plain", name);
        }
        name
    } else {
        kind.to_string()
    };
    let new = match kind {
        "ics" => format!("{host} {}", &hash(to.as_bytes())[..6]),
        "microsoft" if user.is_empty() => "microsoft".into(),
        "dav" if !user.contains('@') => format!("{user}@{host}"),
        _ => user.into(),
    };
    let mut a = Account::load(&Account::file(home, if id.is_empty() { &new } else { id })).unwrap_or_default();
    if a.kind != kind || a.address != to || a.user != user {
        a.lists.clear()
    }
    a.id = if id.is_empty() { new } else { id.into() };
    a.kind = kind.into();
    a.address = to.into();
    a.user = user.into();
    a.remote()?.lists()?;
    a.code.clear();
    a.text.clear();
    a.save(home)?;
    Ok(a.id.into_bytes())
}

/// The account goes; what came from it stays, and can be changed again
pub fn unlink(home: &Path, id: &str) -> Res<Vec<u8>> {
    let p = Account::file(home, id);
    let Some(a) = Account::load(&p) else { return no("missing", id) };
    fs::remove_file(&p)?;
    for l in a.lists {
        let _ = fs::remove_file(home.join(l.dir).join(".readonly"));
    }
    Ok(Vec::new())
}

/// ID GOT SENT GONE BOTH KEPT CODE TEXT of every account, or of this one
pub fn sync(home: &Path, only: &str) -> Res<Vec<u8>> {
    let mut rows = Vec::new();
    for mut a in Account::all(home).into_iter().filter(|a| only.is_empty() || a.id == only) {
        let mut n = Count::default();
        let done = run(home, &mut a, &mut n);
        (a.code, a.text) = match done {
            Ok(()) => {
                a.last = Local::now().format("%Y-%m-%dT%H:%M").to_string();
                Default::default()
            }
            Err(e) => (e.code.into(), e.text),
        };
        a.save(home)?;
        rows.push(vec![a.id, n.got.to_string(), n.sent.to_string(), n.gone.to_string(), n.both.to_string(), n.kept.to_string(), a.code, a.text]);
        if stopped() {
            break;
        }
    }
    Ok(table(rows))
}
