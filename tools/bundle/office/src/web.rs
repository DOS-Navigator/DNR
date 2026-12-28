//! Requests to web servers, for the calendars of others. Encrypted, or to this computer itself.
//!
//! One connection is kept open, as one server is asked many things in a row. Whoever calls follows redirects, for a
//! password must not go wherever a server says.

use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use rustls::pki_types::ServerName;
use rustls::{ClientConfig, ClientConnection, RootCertStore, StreamOwned};
use url::{Host, Url};

use crate::places::{Res, no, stopped};

/// More than this is no calendar
const MOST: u64 = 128 << 20;

pub struct Reply {
    pub status: u16,
    head: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Reply {
    pub fn get(&self, name: &str) -> Option<&str> {
        self.head.iter().find(|h| h.0.eq_ignore_ascii_case(name)).map(|h| &*h.1)
    }

    pub fn all<'a>(&'a self, name: &'a str) -> impl Iterator<Item = &'a str> {
        self.head.iter().filter(move |h| h.0.eq_ignore_ascii_case(name)).map(|h| &*h.1)
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    pub fn good(&self) -> bool {
        (200..300).contains(&self.status)
    }
}

enum Stream {
    Plain(TcpStream),
    Safe(Box<StreamOwned<ClientConnection, TcpStream>>),
}

impl Read for Stream {
    fn read(&mut self, into: &mut [u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.read(into),
            // some servers end without saying goodbye; the length of the answer tells whether it is complete
            Stream::Safe(s) => s.read(into).or_else(|e| if e.kind() == io::ErrorKind::UnexpectedEof { Ok(0) } else { Err(e) }),
        }
    }
}

impl Write for Stream {
    fn write(&mut self, from: &[u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.write(from),
            Stream::Safe(s) => s.write(from),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Stream::Plain(s) => s.flush(),
            Stream::Safe(s) => s.flush(),
        }
    }
}

/// Mozilla's list, and what the system trusts. Certificates that cannot be read are left out.
pub fn roots() -> RootCertStore {
    let mut roots = RootCertStore::empty();
    roots.add_parsable_certificates(webpki_root_certs::TLS_SERVER_ROOT_CERTS.iter().cloned());
    roots.add_parsable_certificates(rustls_native_certs::load_native_certs().certs);
    roots
}

fn config() -> Arc<ClientConfig> {
    static ONE: OnceLock<Arc<ClientConfig>> = OnceLock::new();
    ONE.get_or_init(|| {
        let ring = Arc::new(rustls::crypto::ring::default_provider());
        let c = ClientConfig::builder_with_provider(ring).with_safe_default_protocol_versions().expect("versions");
        Arc::new(c.with_root_certificates(roots()).with_no_client_auth())
    })
    .clone()
}

/// This computer itself
pub fn is_here(u: &Url) -> bool {
    match u.host() {
        Some(Host::Domain(d)) => d.eq_ignore_ascii_case("localhost"),
        Some(Host::Ipv4(a)) => a.is_loopback(),
        Some(Host::Ipv6(a)) => a.is_loopback(),
        None => false,
    }
}

fn door(host: &str, port: u16) -> Res<TcpStream> {
    let name = host.trim_start_matches('[').trim_end_matches(']');
    let Ok(all) = (name, port).to_socket_addrs() else { return no("unreachable", host) };
    for a in all {
        if stopped() {
            return no("stopped", "");
        }
        if let Ok(s) = TcpStream::connect_timeout(&a, Duration::from_secs(12)) {
            let _ = s.set_read_timeout(Some(Duration::from_secs(60)));
            let _ = s.set_write_timeout(Some(Duration::from_secs(60)));
            let _ = s.set_nodelay(true);
            return Ok(s);
        }
    }
    no("unreachable", host)
}

/// The proxy that the user has set for this host: HTTPS_PROXY, but not for what is in NO_PROXY
fn proxy(host: &str) -> Option<Url> {
    let var = |n: &str| std::env::var(n).or_else(|_| std::env::var(n.to_lowercase())).ok().filter(|v| !v.is_empty());
    let host = host.to_lowercase();
    if var("NO_PROXY").is_some_and(|l| l.split(',').map(|s| s.trim().trim_start_matches('.').to_lowercase()).any(|s| s == "*" || !s.is_empty() && (host == s || host.ends_with(&format!(".{s}"))))) {
        return None;
    }
    let p = var("HTTPS_PROXY").or_else(|| var("ALL_PROXY"))?;
    Url::parse(&if p.contains("://") { p } else { format!("http://{p}") }).ok().filter(|u| u.scheme() == "http")
}

fn open(u: &Url) -> Res<Stream> {
    let host = u.host_str().unwrap_or("");
    let port = u.port_or_known_default().unwrap_or(443);
    if u.scheme() != "https" {
        // a password is never sent for all to read
        return if u.scheme() == "http" && is_here(u) { Ok(Stream::Plain(door(host, port)?)) } else { no("plain", host) };
    }
    let s = match proxy(host) {
        Some(p) => {
            let mut s = door(p.host_str().unwrap_or(""), p.port_or_known_default().unwrap_or(80))?;
            write!(s, "CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n\r\n")?;
            let mut said = Vec::new();
            let mut one = [0];
            while !said.ends_with(b"\r\n\r\n") && said.len() < 8000 && s.read(&mut one)? == 1 {
                said.push(one[0])
            }
            if said.get(9..12) != Some(b"200") {
                return no("unreachable", format!("{host}, {}", String::from_utf8_lossy(&said).lines().next().unwrap_or("proxy")));
            }
            s
        }
        None => door(host, port)?,
    };
    let Ok(name) = ServerName::try_from(host.trim_start_matches('[').trim_end_matches(']').to_string()) else { return no("unreachable", host) };
    let Ok(c) = ClientConnection::new(config(), name) else { return no("unreachable", host) };
    let mut s = StreamOwned::new(c, s);
    while s.conn.is_handshaking() {
        if let Err(e) = s.conn.complete_io(&mut s.sock) {
            let bad = e.get_ref().and_then(|e| e.downcast_ref::<rustls::Error>()).is_some_and(|e| matches!(e, rustls::Error::InvalidCertificate(_)));
            return if bad { no("certificate", host) } else { no("unreachable", format!("{host}, {e}")) };
        }
    }
    Ok(Stream::Safe(Box::new(s)))
}

#[derive(Default)]
pub struct Web {
    kept: Option<(String, BufReader<Stream>)>,
}

impl Web {
    pub fn send(&mut self, method: &str, u: &Url, head: &[(&str, &str)], body: &[u8]) -> Res<Reply> {
        let to = u.origin().ascii_serialization();
        let mut all = format!("{method} {}{} HTTP/1.1\r\nHost: {}\r\nUser-Agent: DOS-Navigator-Revived\r\nAccept-Encoding: identity\r\n",
            u.path(), u.query().map_or(String::new(), |q| format!("?{q}")), match u.port() {
                Some(p) => format!("{}:{p}", u.host_str().unwrap_or("")),
                None => u.host_str().unwrap_or("").into(),
            });
        for (k, v) in head {
            // a line that ends in the middle would be another line
            if !v.contains(['\r', '\n']) {
                all.push_str(&format!("{k}: {v}\r\n"))
            }
        }
        if !body.is_empty() || ["POST", "PUT", "PATCH"].contains(&method) {
            all.push_str(&format!("Content-Length: {}\r\n", body.len()))
        }
        all.push_str("\r\n");
        let mut all = all.into_bytes();
        all.extend(body);
        // what is made anew each time must not be sent twice
        let mut old = self.kept.take().filter(|k| k.0 == to && method != "POST").map(|k| k.1);
        loop {
            if stopped() {
                return no("stopped", "");
            }
            let again = old.is_some();
            let mut s = match old.take() {
                Some(s) => s,
                None => BufReader::new(open(u)?),
            };
            match talk(&mut s, &all, method) {
                Ok((r, keep)) => {
                    if keep {
                        self.kept = Some((to, s))
                    }
                    return Ok(r);
                }
                // the server had closed it meanwhile
                Err(_) if again => {}
                Err(e) if matches!(e.kind(), io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock) => return no("timeout", u.host_str().unwrap_or("")),
                Err(e) => return no("unreachable", format!("{}, {e}", u.host_str().unwrap_or(""))),
            }
        }
    }
}

fn talk(s: &mut BufReader<Stream>, all: &[u8], method: &str) -> io::Result<(Reply, bool)> {
    s.get_mut().write_all(all)?;
    s.get_mut().flush()?;
    let bad = |m: &str| io::Error::new(io::ErrorKind::InvalidData, m.to_string());
    let line = |s: &mut BufReader<Stream>| -> io::Result<String> {
        let mut l = Vec::new();
        s.by_ref().take(64 << 10).read_until(b'\n', &mut l)?;
        if !l.ends_with(b"\n") {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
        Ok(String::from_utf8_lossy(&l).trim_end().to_string())
    };
    let (status, head, old) = loop {
        let first = line(s)?;
        let mut w = first.split(' ');
        let version = w.next().unwrap_or("");
        let status: u16 = w.next().and_then(|n| n.parse().ok()).filter(|_| version.starts_with("HTTP/")).ok_or_else(|| bad("this is no web server"))?;
        let mut head = Vec::new();
        loop {
            let l = line(s)?;
            if l.is_empty() {
                break;
            }
            if let Some((k, v)) = l.split_once(':').filter(|_| head.len() < 200) {
                head.push((k.trim().to_string(), v.trim().to_string()))
            }
        }
        if status / 100 != 1 {
            break (status, head, version == "HTTP/1.0");
        }
    };
    let mut r = Reply { status, head, body: Vec::new() };
    let mut keep = !old && !r.get("Connection").is_some_and(|c| c.eq_ignore_ascii_case("close"));
    if method == "HEAD" || status == 204 || status == 304 {
        return Ok((r, keep));
    }
    if r.get("Transfer-Encoding").is_some_and(|t| t.to_lowercase().contains("chunked")) {
        loop {
            let l = line(s)?;
            let n = u64::from_str_radix(l.split(';').next().unwrap_or("").trim(), 16).map_err(|_| bad("a part without a length"))?;
            if n == 0 {
                while !line(s)?.is_empty() {}
                break;
            }
            if r.body.len() as u64 + n > MOST {
                return Err(bad("too much"));
            }
            if s.by_ref().take(n).read_to_end(&mut r.body)? as u64 != n {
                return Err(io::ErrorKind::UnexpectedEof.into());
            }
            line(s)?;
        }
    } else if let Some(n) = r.get("Content-Length").and_then(|n| n.parse::<u64>().ok()) {
        if n > MOST {
            return Err(bad("too much"));
        }
        if s.by_ref().take(n).read_to_end(&mut r.body)? as u64 != n {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
    } else {
        s.by_ref().take(MOST).read_to_end(&mut r.body)?;
        keep = false
    }
    Ok((r, keep))
}
