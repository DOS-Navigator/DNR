//! Runs ELinks, which is WebAssembly. Its licence does not let it become a part of dn, so dn runs it as an
//! interpreter runs a script, and gives it what a system gives a program: files, the network, a terminal and
//! encryption. The other side is tools/bundle/elinks/wasm/dnr_wasm.c and the C library of WASI (preview 1).
//!
//! In there, file names are as on Unix: C:\a is /C:/a, and \\server\share is /UNC/server/share.

use std::collections::VecDeque;
use std::ffi::OsString;
use std::fs::{self, File, OpenOptions};
use std::io::{self, ErrorKind, Read, Seek, SeekFrom, Write};
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use rustls::pki_types::{CertificateDer, ServerName, UnixTime, pem::PemObject};
use rustls::{CertificateError, ClientConfig, ClientConnection, RootCertStore};
use wasmi::{Caller, Engine, Error, Linker, Memory, Module, Store};

// Numbers of WASI
const AGAIN: i32 = 6;
const BADF: i32 = 8;
const INPROGRESS: i32 = 26;
const INTR: i32 = 27;
const INVAL: i32 = 28;
const IO: i32 = 29;
const NOENT: i32 = 44;
const NOTCONN: i32 = 53;
const NOTDIR: i32 = 54;
const NOTSOCK: i32 = 57;
const NOTTY: i32 = 59;
const PIPE: i32 = 64;
const SPIPE: i32 = 70;

const POLLIN: u16 = 1;
const POLLOUT: u16 = 2;
const POLLHUP: u16 = 0x2000;
const POLLNVAL: u16 = 0x4000;

type Res<T> = Result<T, i32>;

fn number(e: &io::Error) -> i32 {
    if let Some(n) = sys::number(e.raw_os_error().unwrap_or(0)) {
        return n;
    }
    use ErrorKind::*;
    match e.kind() {
        NotFound => NOENT,
        PermissionDenied => 2,
        ConnectionRefused => 14,
        ConnectionReset => 15,
        ConnectionAborted => 13,
        NotConnected => NOTCONN,
        AddrInUse => 3,
        AddrNotAvailable => 4,
        HostUnreachable => 23,
        NetworkUnreachable => 40,
        NetworkDown => 38,
        BrokenPipe => PIPE,
        AlreadyExists => 20,
        WouldBlock => AGAIN,
        InvalidInput => INVAL,
        TimedOut => 73,
        Interrupted => INTR,
        NotADirectory => NOTDIR,
        IsADirectory => 31,
        DirectoryNotEmpty => 55,
        ReadOnlyFilesystem => 69,
        StorageFull => 51,
        Unsupported => 58,
        OutOfMemory => 48,
        _ => IO,
    }
}

fn failed(e: io::Error) -> i32 {
    number(&e)
}

/// What a thread or ELinks itself fills, and ELinks reads
#[derive(Default)]
struct Pipe {
    data: VecDeque<u8>,
    closed: bool,
}

struct Sock {
    s: TcpStream,
    tls: Option<Box<Tls>>,
    error: Option<io::Error>,
}

struct Tls {
    c: ClientConnection,
    /// decrypted data is waiting, or the end was reached
    ready: bool,
}

enum Fd {
    In,
    Out(u8),
    Root,
    File(File),
    Dir(Vec<(Vec<u8>, u8)>, PathBuf),
    Sock(Sock),
    Reader(Arc<Mutex<Pipe>>),
    Writer(Arc<Mutex<Pipe>>),
}

struct Host {
    memory: Option<Memory>,
    fds: Vec<Option<Fd>>,
    args: Vec<Vec<u8>>,
    env: Vec<Vec<u8>>,
    start: Instant,
    terminal: sys::Terminal,
    tls: [Option<Arc<ClientConfig>>; 2],
}

/// A name of a file as the system has it
fn real(path: &[u8]) -> Res<PathBuf> {
    let path = path.strip_prefix(b"./").unwrap_or(path);
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStringExt;
        let mut p = vec![b'/'];
        p.extend_from_slice(path);
        Ok(OsString::from_vec(p).into())
    }
    #[cfg(windows)]
    {
        let p = std::str::from_utf8(path).map_err(|_| NOENT)?.trim_start_matches('/');
        if let Some(net) = p.strip_prefix("UNC/") {
            return Ok(format!("\\\\{}", net.replace('/', "\\")).into());
        }
        if p.as_bytes().get(1) != Some(&b':') || !p.as_bytes()[0].is_ascii_alphabetic() {
            return Err(NOENT);
        }
        // what follows a second colon would be a stream of the file
        if p[2..].contains(':') {
            return Err(NOENT);
        }
        Ok(if p.len() == 2 { format!("{p}\\") } else { p.replace('/', "\\") }.into())
    }
}

/// The other way round, for names in arguments and variables
fn inside(name: &str) -> String {
    if cfg!(unix) {
        return name.into();
    }
    if let Some(net) = name.strip_prefix("file://///") {
        return format!("file:///UNC/{net}");
    }
    let b = name.as_bytes();
    if b.len() > 2 && b[0].is_ascii_alphabetic() && b[1] == b':' && matches!(b[2], b'\\' | b'/') {
        return format!("/{}", name.replace('\\', "/"));
    }
    match name.strip_prefix("\\\\") {
        Some(net) => format!("/UNC/{}", net.replace('\\', "/")),
        None => name.into(),
    }
}

/// Names of files in a command are as ELinks knows them
fn command(c: &str) -> String {
    if cfg!(unix) {
        return c.into();
    }
    let (mut out, b) = (String::new(), c.as_bytes());
    let mut from = 0;
    for i in 0..b.len() {
        if b[i] == b'/' && b.len() > i + 3 && b[i + 1].is_ascii_alphabetic() && b[i + 2] == b':' && b[i + 3] == b'/' {
            out.push_str(&c[from..i]);
            from = i + 1;
        }
    }
    out.push_str(&c[from..]);
    out.replace("/UNC/", "//")
}

fn kind(t: fs::FileType) -> u8 {
    if t.is_dir() {
        return 3;
    }
    if t.is_symlink() {
        return 7;
    }
    if t.is_file() {
        return 4;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::FileTypeExt;
        if t.is_char_device() {
            return 2;
        }
        if t.is_block_device() {
            return 1;
        }
        if t.is_socket() {
            return 6;
        }
    }
    0
}

fn nanos(t: io::Result<SystemTime>) -> u64 {
    t.ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos() as u64)
}

fn filestat(m: &fs::Metadata) -> [u8; 64] {
    #[cfg(unix)]
    let (dev, ino, links, changed) = {
        use std::os::unix::fs::MetadataExt;
        (m.dev(), m.ino(), m.nlink(), (m.ctime().max(0) as u64) * 1_000_000_000 + m.ctime_nsec().max(0) as u64)
    };
    #[cfg(windows)]
    let (dev, ino, links, changed) = (0u64, 0u64, 1u64, nanos(m.modified()));
    stat([dev, ino, links, m.len(), nanos(m.accessed()), nanos(m.modified()), changed], kind(m.file_type()))
}

fn stat(n: [u64; 7], kind: u8) -> [u8; 64] {
    let mut b = [0; 64];
    for (at, n) in [0, 8, 24, 32, 40, 48, 56].into_iter().zip(n) {
        b[at..at + 8].copy_from_slice(&n.to_le_bytes());
    }
    b[16] = kind;
    b
}

// ---- Encryption

/// Takes any certificate, for those who switched the check off
#[derive(Debug)]
struct Anyone(Arc<rustls::crypto::CryptoProvider>);

impl rustls::client::danger::ServerCertVerifier for Anyone {
    fn verify_server_cert(&self, _: &CertificateDer<'_>, _: &[CertificateDer<'_>], _: &ServerName<'_>, _: &[u8], _: UnixTime)
        -> Result<rustls::client::danger::ServerCertVerified, rustls::Error> {
        Ok(rustls::client::danger::ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &rustls::DigitallySignedStruct)
        -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.0.signature_verification_algorithms)
    }
    fn verify_tls13_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &rustls::DigitallySignedStruct)
        -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.0.signature_verification_algorithms)
    }
    fn supported_verify_schemes(&self) -> Vec<rustls::SignatureScheme> {
        self.0.signature_verification_algorithms.supported_schemes()
    }
}

fn config(verify: bool, more: &[u8]) -> Option<ClientConfig> {
    let ring = Arc::new(rustls::crypto::ring::default_provider());
    let c = ClientConfig::builder_with_provider(ring.clone()).with_safe_default_protocol_versions().ok()?;
    if !verify {
        return Some(c.dangerous().with_custom_certificate_verifier(Arc::new(Anyone(ring))).with_no_client_auth());
    }
    // Mozilla's list, what the system trusts, and a file that ELinks was told about. Certificates that
    // cannot be read are left out.
    let mut roots = RootCertStore::empty();
    roots.add_parsable_certificates(webpki_root_certs::TLS_SERVER_ROOT_CERTS.iter().cloned());
    roots.add_parsable_certificates(rustls_native_certs::load_native_certs().certs);
    if let (false, Ok(file)) = (more.is_empty(), real(more)) {
        if let Ok(list) = CertificateDer::pem_file_iter(file) {
            roots.add_parsable_certificates(list.flatten());
        }
    }
    Some(c.with_root_certificates(roots).with_no_client_auth())
}

fn would_block(e: &io::Error) -> bool {
    matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::Interrupted)
}

impl Tls {
    /// Sends what is encrypted already. False: the network has to take more first.
    fn flush(&mut self, s: &mut TcpStream) -> io::Result<bool> {
        while self.c.wants_write() {
            match self.c.write_tls(s) {
                Ok(_) => {}
                Err(e) if would_block(&e) => return Ok(false),
                Err(e) => return Err(e),
            }
        }
        Ok(true)
    }

    fn process(&mut self) -> Result<(), rustls::Error> {
        let state = self.c.process_new_packets()?;
        self.ready = state.plaintext_bytes_to_read() > 0 || state.peer_has_closed();
        Ok(())
    }

    fn shake(&mut self, s: &mut TcpStream) -> i32 {
        loop {
            match self.flush(s) {
                Ok(true) => {}
                Ok(false) => return 2,
                Err(_) => return -1,
            }
            if !self.c.is_handshaking() {
                return 0;
            }
            match self.c.read_tls(s) {
                Ok(0) => return -1,
                Ok(_) => {}
                Err(e) if would_block(&e) => return 1,
                Err(_) => return -1,
            }
            if let Err(e) = self.process() {
                let _ = self.flush(s);  // tells the server why
                use CertificateError::*;
                return match e {
                    rustls::Error::InvalidCertificate(NotValidForName | NotValidForNameContext { .. }) => -2,
                    rustls::Error::InvalidCertificate(Expired | ExpiredContext { .. } | NotValidYet | NotValidYetContext { .. }) => -3,
                    rustls::Error::InvalidCertificate(_) => -4,
                    _ => -1,
                };
            }
        }
    }

    fn read(&mut self, s: &mut TcpStream, into: &mut [u8]) -> io::Result<usize> {
        loop {
            match self.c.reader().read(into) {
                Ok(n) => {
                    self.process().map_err(io::Error::other)?;
                    return Ok(n);
                }
                Err(e) if e.kind() == ErrorKind::UnexpectedEof => return Ok(0),
                Err(e) if !would_block(&e) => return Err(e),
                Err(_) => {}
            }
            let n = self.c.read_tls(s)?;
            self.process().map_err(io::Error::other)?;
            self.flush(s)?;
            if n == 0 {
                self.ready = true;
            }
        }
    }

    fn write(&mut self, s: &mut TcpStream, from: &[u8]) -> io::Result<usize> {
        self.flush(s)?;
        let n = self.c.writer().write(from)?;
        self.flush(s)?;
        if n == 0 { Err(ErrorKind::WouldBlock.into()) } else { Ok(n) }
    }
}

// ---- What ELinks can ask for

impl Host {
    fn fd(&mut self, fd: i32) -> Res<&mut Fd> {
        self.fds.get_mut(fd as usize).and_then(|f| f.as_mut()).ok_or(BADF)
    }

    fn add(&mut self, fd: Fd) -> i32 {
        let i = self.fds.iter().position(|f| f.is_none()).unwrap_or(self.fds.len());
        if i == self.fds.len() {
            self.fds.push(None);
        }
        self.fds[i] = Some(fd);
        i as i32
    }

    fn sock(&mut self, fd: i32) -> Res<&mut Sock> {
        match self.fd(fd)? {
            Fd::Sock(s) => Ok(s),
            _ => Err(NOTSOCK),
        }
    }

    fn read(&mut self, fd: i32, into: &mut [u8]) -> Res<usize> {
        match self.fd(fd)? {
            Fd::In => self.terminal.read(into).map_err(failed),
            Fd::File(f) => f.read(into).map_err(failed),
            Fd::Sock(s) => match &mut s.tls {
                Some(t) => t.read(&mut s.s, into),
                None => s.s.read(into),
            }.map_err(failed),
            Fd::Reader(p) => {
                let mut p = p.lock().unwrap();
                if p.data.is_empty() && !p.closed && !into.is_empty() {
                    return Err(AGAIN);
                }
                p.data.read(into).map_err(failed)
            }
            Fd::Dir(..) | Fd::Root => Err(31),
            _ => Err(BADF),
        }
    }

    fn write(&mut self, fd: i32, from: &[u8]) -> Res<usize> {
        match self.fd(fd)? {
            Fd::Out(n) => sys::write(*n, from).map(|_| from.len()).map_err(failed),
            Fd::File(f) => f.write(from).map_err(failed),
            Fd::Sock(s) => match &mut s.tls {
                Some(t) => t.write(&mut s.s, from),
                None => s.s.write(from),
            }.map_err(failed),
            Fd::Writer(p) => {
                p.lock().unwrap().data.extend(from);
                Ok(from.len())
            }
            _ => Err(BADF),
        }
    }

    fn close(&mut self, fd: i32) -> Res<()> {
        match self.fds.get_mut(fd as usize).and_then(|f| f.take()).ok_or(BADF)? {
            Fd::Writer(p) => p.lock().unwrap().closed = true,
            Fd::Sock(mut s) => {
                if let Some(mut t) = s.tls {
                    t.c.send_close_notify();
                    let _ = t.flush(&mut s.s);
                }
            }
            _ => {}
        }
        Ok(())
    }

    fn poll(&mut self, asked: &[(i32, u16)], timeout: i32) -> Res<Vec<u16>> {
        let end = u64::try_from(timeout).ok().map(|t| Instant::now() + Duration::from_millis(t));
        loop {
            sys::clear();
            let signal = self.terminal.signal();
            if signal != 0 {
                return Err(1000 + signal);
            }
            let mut got = vec![0; asked.len()];
            let mut wait: Vec<sys::Wait> = vec![];
            for (i, &(fd, events)) in asked.iter().enumerate() {
                let input = events & POLLIN;
                got[i] = match self.fds.get_mut(fd as usize).and_then(|f| f.as_mut()) {
                    None => POLLNVAL,
                    Some(Fd::In) if input != 0 && self.terminal.waiting() => input,
                    Some(Fd::In) => {
                        wait.push(sys::Wait { of: i, what: None, input: input != 0, output: false, got: 0 });
                        0
                    }
                    Some(Fd::Reader(p)) => {
                        let p = p.lock().unwrap();
                        if !p.data.is_empty() { input } else if p.closed { input | POLLHUP } else { 0 }
                    }
                    Some(Fd::Sock(s)) => {
                        let (mut output, mut ready) = (events & POLLOUT != 0, 0);
                        if let Some(t) = &s.tls {
                            if t.ready && !t.c.is_handshaking() {
                                ready = input;
                            }
                            output |= t.c.wants_write();
                        }
                        wait.push(sys::Wait { of: i, what: Some(sys::raw(&s.s)), input: input != 0, output, got: 0 });
                        ready
                    }
                    Some(_) => events & (POLLIN | POLLOUT),
                };
            }
            let now = Instant::now();
            let left = if got.iter().any(|&g| g != 0) { Some(Duration::ZERO) } else { end.map(|e| e.saturating_duration_since(now)) };
            self.terminal.wait(&mut wait, left).map_err(failed)?;
            for w in &wait {
                // only what the encryption wanted to get rid of
                if let (Some(Fd::Sock(s)), true) = (&mut self.fds[asked[w.of].0 as usize], w.got & POLLOUT != 0) {
                    if let Some(t) = &mut s.tls {
                        let _ = t.flush(&mut s.s);
                    }
                }
                got[w.of] |= w.got & (asked[w.of].1 | POLLHUP);
            }
            if got.iter().any(|&g| g != 0) || end.is_some_and(|e| Instant::now() >= e) {
                return Ok(got);
            }
        }
    }

    fn open(&mut self, path: &[u8], how: i32, rights: i64, flags: i32) -> Res<i32> {
        if path == b"dev/stdin" {
            // Windows has no such name
            return sys::input().map(|f| self.add(Fd::File(f))).map_err(failed);
        }
        let path = real(path)?;
        let (create, folder, new, empty) = (how & 1 != 0, how & 2 != 0, how & 4 != 0, how & 8 != 0);
        let (read, write) = (rights & 2 != 0, rights & 0x40 != 0);
        if !create && (folder || path.is_dir()) {
            let mut list = vec![(b".".to_vec(), 3), (b"..".to_vec(), 3)];
            for e in fs::read_dir(&path).map_err(failed)?.flatten() {
                list.push((e.file_name().into_encoded_bytes(), e.file_type().map_or(0, kind)));
            }
            return Ok(self.add(Fd::Dir(list, path)));
        }
        let f = OpenOptions::new().read(read || !write).write(write && flags & 1 == 0).append(write && flags & 1 != 0)
            .create(create && write && !new).create_new(create && write && new).truncate(empty && write && flags & 1 == 0)
            .open(&path).map_err(failed)?;
        Ok(self.add(Fd::File(f)))
    }

    fn status(&mut self, fd: i32) -> Res<[u8; 64]> {
        match self.fd(fd)? {
            Fd::File(f) => f.metadata().map(|m| filestat(&m)).map_err(failed),
            Fd::Dir(_, p) => fs::metadata(p).map(|m| filestat(&m)).map_err(failed),
            _ => Ok(stat([0; 7], self.type_of(fd))),
        }
    }

    fn type_of(&self, fd: i32) -> u8 {
        match self.fds[fd as usize].as_ref() {
            Some(Fd::In) => sys::type_of(0),
            Some(Fd::Out(n)) => sys::type_of(*n),
            Some(Fd::Root | Fd::Dir(..)) => 3,
            Some(Fd::File(f)) => f.metadata().map_or(0, |m| kind(m.file_type())),
            Some(Fd::Sock(_)) => 6,
            _ => 0,
        }
    }

    fn lookup(&mut self, name: String, size: usize, four: u16, six: u16) -> i32 {
        let pipe = Arc::new(Mutex::new(Pipe::default()));
        let into = pipe.clone();
        std::thread::spawn(move || {
            let mut found: Vec<IpAddr> = vec![];
            for a in (name.as_str(), 0).to_socket_addrs().into_iter().flatten() {
                if !found.contains(&a.ip()) {
                    found.push(a.ip());
                }
            }
            let mut p = into.lock().unwrap();
            if !found.is_empty() {
                p.data.extend((found.len() as u32).to_le_bytes());
            }
            for a in found {
                let mut b = match a {
                    IpAddr::V4(a) => [&four.to_le_bytes()[..], &[0; 2], &a.octets()].concat(),
                    IpAddr::V6(a) => [&six.to_le_bytes()[..], &[0; 6], &a.octets()].concat(),
                };
                b.resize(size, 0);
                p.data.extend(b);
            }
            p.closed = true;
            drop(p);
            sys::wake();
        });
        self.add(Fd::Reader(pipe))
    }

    fn run(&mut self, what: &str, no_input: bool, delete: &[u8]) -> i32 {
        let mut c = sys::shell(&command(what));
        if no_input {
            c.stdin(Stdio::null());
        }
        let file = if delete.is_empty() { None } else { real(delete).ok() };
        let pipe = Arc::new(Mutex::new(Pipe::default()));
        let into = pipe.clone();
        std::thread::spawn(move || {
            let _ = c.status();
            if let Some(f) = file {
                let _ = fs::remove_file(f);
            }
            let mut p = into.lock().unwrap();
            p.data.push_back(b'x');
            p.closed = true;
            drop(p);
            sys::wake();
        });
        self.add(Fd::Reader(pipe))
    }
}

// ---- The memory of ELinks

struct Mem<'a>(&'a mut [u8]);

impl Mem<'_> {
    fn get(&self, at: i32, n: i32) -> Res<&[u8]> {
        self.0.get(at as u32 as usize..).and_then(|m| m.get(..n as u32 as usize)).ok_or(21)
    }
    fn put(&mut self, at: i32, what: &[u8]) -> Res<()> {
        self.0.get_mut(at as u32 as usize..).and_then(|m| m.get_mut(..what.len())).ok_or(21)?.copy_from_slice(what);
        Ok(())
    }
    fn put32(&mut self, at: i32, n: u32) -> Res<()> {
        self.put(at, &n.to_le_bytes())
    }
    fn put64(&mut self, at: i32, n: u64) -> Res<()> {
        self.put(at, &n.to_le_bytes())
    }
    fn u32(&self, at: i32) -> Res<u32> {
        Ok(u32::from_le_bytes(self.get(at, 4)?.try_into().unwrap()))
    }
    fn text(&self, at: i32, n: i32) -> Res<String> {
        Ok(String::from_utf8_lossy(self.get(at, n)?).into_owned())
    }
    /// The parts that something is read into or written from
    fn parts(&self, at: i32, count: i32) -> Res<Vec<(i32, i32)>> {
        (0..count).map(|i| Ok((self.u32(at + i * 8)? as i32, self.u32(at + i * 8 + 4)? as i32))).collect()
    }
}

/// Calls something with the memory of ELinks. What goes wrong comes back as its number, below zero for dn's
/// own functions.
fn with<R: Default>(c: &mut Caller<'_, Host>, sign: i32, f: impl FnOnce(&mut Host, &mut Mem) -> Res<R>) -> i32
where
    R: Into<i32>,
{
    let Some(m) = c.data().memory else { return sign * IO };
    let (bytes, host) = m.data_and_store_mut(c);
    match f(host, &mut Mem(bytes)) {
        Ok(n) => n.into(),
        Err(e) => sign * e,
    }
}

type C<'a> = Caller<'a, Host>;

fn list(m: &mut Mem, what: &[Vec<u8>], mut at: i32, mut text: i32) -> Res<i32> {
    for w in what {
        m.put32(at, text as u32)?;
        m.put(text, w)?;
        m.put(text + w.len() as i32, &[0])?;
        at += 4;
        text += w.len() as i32 + 1;
    }
    Ok(0)
}

fn sizes(m: &mut Mem, what: &[Vec<u8>], count: i32, size: i32) -> Res<i32> {
    m.put32(count, what.len() as u32)?;
    m.put32(size, what.iter().map(|w| w.len() as u32 + 1).sum())?;
    Ok(0)
}

/// The functions of the C library of WASI. They return 0 or what went wrong.
fn library(l: &mut Linker<Host>) -> Result<(), Error> {
    const W: &str = "wasi_snapshot_preview1";
    l.func_wrap(W, "args_get", |mut c: C, at: i32, text: i32| with(&mut c, 1, |h, m| list(m, &h.args, at, text)))?;
    l.func_wrap(W, "args_sizes_get", |mut c: C, n: i32, size: i32| with(&mut c, 1, |h, m| sizes(m, &h.args, n, size)))?;
    l.func_wrap(W, "environ_get", |mut c: C, at: i32, text: i32| with(&mut c, 1, |h, m| list(m, &h.env, at, text)))?;
    l.func_wrap(W, "environ_sizes_get", |mut c: C, n: i32, size: i32| with(&mut c, 1, |h, m| sizes(m, &h.env, n, size)))?;
    l.func_wrap(W, "clock_time_get", |mut c: C, which: i32, _: i64, into: i32| with(&mut c, 1, |h, m| {
        let t = if which == 0 { nanos(Ok(SystemTime::now())) } else { h.start.elapsed().as_nanos() as u64 };
        m.put64(into, t)?;
        Ok(0)
    }))?;
    l.func_wrap(W, "random_get", |mut c: C, at: i32, n: i32| with(&mut c, 1, |_, m| {
        let mut b = vec![0; m.get(at, n)?.len()];
        rustls::crypto::ring::default_provider().secure_random.fill(&mut b).map_err(|_| IO)?;
        m.put(at, &b)?;
        Ok(0)
    }))?;
    l.func_wrap(W, "proc_exit", |_: C, n: i32| -> Result<(), Error> { Err(Error::i32_exit(n)) })?;
    // only used to sleep
    l.func_wrap(W, "poll_oneoff", |mut c: C, from: i32, into: i32, n: i32, count: i32| with(&mut c, 1, |h, m| {
        let mut least: Option<(u64, u64)> = None;
        for i in 0..n {
            let s = m.get(from + i * 48, 48)?;
            let at = |i: usize| u64::from_le_bytes(s[i..i + 8].try_into().unwrap());
            if s[8] != 0 {
                return Err(58);
            }
            let mut t = at(24);
            if s[40] & 1 != 0 {
                t = t.saturating_sub(if s[16] == 0 { nanos(Ok(SystemTime::now())) } else { h.start.elapsed().as_nanos() as u64 });
            }
            if least.is_none_or(|l| t < l.0) {
                least = Some((t, at(0)));
            }
        }
        let (t, data) = least.ok_or(INVAL)?;
        std::thread::sleep(Duration::from_nanos(t));
        m.put(into, &[0; 32])?;
        m.put64(into, data)?;
        m.put32(count, 1)?;
        Ok(0)
    }))?;

    l.func_wrap(W, "fd_prestat_get", |mut c: C, fd: i32, into: i32| with(&mut c, 1, |h, m| match h.fd(fd)? {
        Fd::Root => m.put(into, &[0, 0, 0, 0, 1, 0, 0, 0]).map(|_| 0),
        _ => Err(BADF),
    }))?;
    l.func_wrap(W, "fd_prestat_dir_name", |mut c: C, _: i32, into: i32, _: i32| with(&mut c, 1, |_, m| m.put(into, b"/").map(|_| 0)))?;
    l.func_wrap(W, "fd_fdstat_get", |mut c: C, fd: i32, into: i32| with(&mut c, 1, |h, m| {
        h.fd(fd)?;
        let kind = h.type_of(fd);
        let mut b = [0xff; 24];
        b[..8].copy_from_slice(&[kind, 0, 0, 0, 0, 0, 0, 0]);
        if kind == 2 {
            b[8] &= !0x24;      // without a place in it, it is a terminal
        }
        m.put(into, &b).map(|_| 0)
    }))?;
    // ELinks asks before it reads and writes, and everything but files never waits here
    l.func_wrap(W, "fd_fdstat_set_flags", |mut c: C, fd: i32, _: i32| with(&mut c, 1, |h, _| h.fd(fd).map(|_| 0)))?;
    l.func_wrap(W, "fd_filestat_get", |mut c: C, fd: i32, into: i32| with(&mut c, 1, |h, m| m.put(into, &h.status(fd)?).map(|_| 0)))?;
    l.func_wrap(W, "fd_close", |mut c: C, fd: i32| with(&mut c, 1, |h, _| h.close(fd).map(|_| 0)))?;
    l.func_wrap(W, "fd_sync", |mut c: C, fd: i32| with(&mut c, 1, |h, _| match h.fd(fd)? {
        Fd::File(f) => f.sync_all().map(|_| 0).map_err(failed),
        _ => Ok(0),
    }))?;
    l.func_wrap(W, "fd_seek", |mut c: C, fd: i32, by: i64, from: i32, into: i32| with(&mut c, 1, |h, m| {
        let to = match from {
            0 => SeekFrom::Start(by as u64),
            1 => SeekFrom::Current(by),
            _ => SeekFrom::End(by),
        };
        match h.fd(fd)? {
            Fd::File(f) => m.put64(into, f.seek(to).map_err(failed)?).map(|_| 0),
            _ => Err(SPIPE),
        }
    }))?;
    l.func_wrap(W, "fd_read", |mut c: C, fd: i32, parts: i32, count: i32, into: i32| with(&mut c, 1, |h, m| {
        let mut done = 0;
        for (at, n) in m.parts(parts, count)? {
            if n == 0 {
                continue;
            }
            m.get(at, n)?;
            let at = at as u32 as usize;
            match h.read(fd, &mut m.0[at..at + n as u32 as usize]) {
                Ok(got) => {
                    done += got;
                    if got < n as u32 as usize {
                        break;
                    }
                }
                Err(e) if done == 0 => return Err(e),
                Err(_) => break,
            }
        }
        m.put32(into, done as u32).map(|_| 0)
    }))?;
    l.func_wrap(W, "fd_write", |mut c: C, fd: i32, parts: i32, count: i32, into: i32| with(&mut c, 1, |h, m| {
        let mut done = 0;
        for (at, n) in m.parts(parts, count)? {
            if n == 0 {
                continue;
            }
            match h.write(fd, m.get(at, n)?) {
                Ok(put) => {
                    done += put;
                    if put < n as u32 as usize {
                        break;
                    }
                }
                Err(e) if done == 0 => return Err(e),
                Err(_) => break,
            }
        }
        m.put32(into, done as u32).map(|_| 0)
    }))?;
    l.func_wrap(W, "fd_readdir", |mut c: C, fd: i32, at: i32, room: i32, from: i64, into: i32| with(&mut c, 1, |h, m| {
        let Fd::Dir(list, _) = h.fd(fd)? else { return Err(NOTDIR) };
        let mut b: Vec<u8> = vec![];
        for (i, (name, kind)) in list.iter().enumerate().skip(from as usize) {
            b.extend((i as u64 + 1).to_le_bytes());
            b.extend(1u64.to_le_bytes());
            b.extend((name.len() as u32).to_le_bytes());
            b.extend([*kind, 0, 0, 0]);
            b.extend(name);
            if b.len() >= room as usize {
                break;
            }
        }
        b.truncate(room as usize);
        m.put(at, &b)?;
        m.put32(into, b.len() as u32).map(|_| 0)
    }))?;

    l.func_wrap(W, "path_open", |mut c: C, _: i32, _: i32, path: i32, n: i32, how: i32, rights: i64, _: i64, flags: i32, into: i32|
        with(&mut c, 1, |h, m| {
            let fd = h.open(m.get(path, n)?, how, rights, flags)?;
            m.put32(into, fd as u32).map(|_| 0)
        }))?;
    l.func_wrap(W, "path_filestat_get", |mut c: C, _: i32, follow: i32, path: i32, n: i32, into: i32| with(&mut c, 1, |_, m| {
        let p = real(m.get(path, n)?)?;
        let d = if follow & 1 != 0 { fs::metadata(p) } else { fs::symlink_metadata(p) }.map_err(failed)?;
        m.put(into, &filestat(&d)).map(|_| 0)
    }))?;
    l.func_wrap(W, "path_filestat_set_times", |mut c: C, _: i32, _: i32, path: i32, n: i32, read: i64, changed: i64, which: i32|
        with(&mut c, 1, |_, m| {
            let time = |t: i64, given: i32, now: i32| match which {
                w if w & given != 0 => Some(UNIX_EPOCH + Duration::from_nanos(t as u64)),
                w if w & now != 0 => Some(SystemTime::now()),
                _ => None,
            };
            let mut t = fs::FileTimes::new();
            if let Some(r) = time(read, 1, 2) {
                t = t.set_accessed(r);
            }
            if let Some(w) = time(changed, 4, 8) {
                t = t.set_modified(w);
            }
            let f = OpenOptions::new().write(true).open(real(m.get(path, n)?)?).map_err(failed)?;
            f.set_times(t).map(|_| 0).map_err(failed)
        }))?;
    l.func_wrap(W, "path_create_directory", |mut c: C, _: i32, path: i32, n: i32| with(&mut c, 1, |_, m|
        fs::create_dir(real(m.get(path, n)?)?).map(|_| 0).map_err(failed)))?;
    l.func_wrap(W, "path_unlink_file", |mut c: C, _: i32, path: i32, n: i32| with(&mut c, 1, |_, m|
        fs::remove_file(real(m.get(path, n)?)?).map(|_| 0).map_err(failed)))?;
    l.func_wrap(W, "path_rename", |mut c: C, _: i32, from: i32, n: i32, _: i32, to: i32, k: i32| with(&mut c, 1, |_, m|
        fs::rename(real(m.get(from, n)?)?, real(m.get(to, k)?)?).map(|_| 0).map_err(failed)))?;
    l.func_wrap(W, "path_readlink", |mut c: C, _: i32, path: i32, n: i32, at: i32, room: i32, into: i32| with(&mut c, 1, |_, m| {
        let to = fs::read_link(real(m.get(path, n)?)?).map_err(failed)?;
        let to = inside(&to.to_string_lossy());
        let to = &to.as_bytes()[..to.len().min(room as usize)];
        m.put(at, to)?;
        m.put32(into, to.len() as u32).map(|_| 0)
    }))?;
    Ok(())
}

fn address(m: &Mem, at: i32, n: i32, port: i32) -> Res<SocketAddr> {
    let ip = match m.get(at, n)? {
        b if n == 4 => IpAddr::from(<[u8; 4]>::try_from(b).unwrap()),
        b if n == 16 => IpAddr::from(<[u8; 16]>::try_from(b).unwrap()),
        _ => return Err(INVAL),
    };
    Ok((ip, port as u16).into())
}

/// The functions of dnr_wasm.c. What goes wrong is below zero.
fn own(l: &mut Linker<Host>) -> Result<(), Error> {
    l.func_wrap("dn", "socket", |mut c: C, six: i32| with(&mut c, -1, |h, _| {
        let s = sys::socket(six != 0).map_err(failed)?;
        let _ = s.set_nodelay(true);
        Ok(h.add(Fd::Sock(Sock { s, tls: None, error: None })))
    }))?;
    l.func_wrap("dn", "connect", |mut c: C, fd: i32, at: i32, n: i32, port: i32| with(&mut c, -1, |h, m| {
        let to = address(m, at, n, port)?;
        match sys::connect(&h.sock(fd)?.s, &to) {
            Ok(()) => Ok(0),
            Err(e) if e.kind() == ErrorKind::WouldBlock => Err(INPROGRESS),
            Err(e) => Err(failed(e)),
        }
    }))?;
    l.func_wrap("dn", "bind", |mut c: C, fd: i32, at: i32, n: i32, port: i32| with(&mut c, -1, |h, m| {
        let to = address(m, at, n, port)?;
        sys::bind(&h.sock(fd)?.s, &to).map(|_| 0).map_err(failed)
    }))?;
    l.func_wrap("dn", "name", |mut c: C, fd: i32, peer: i32, at: i32, port: i32| with(&mut c, -1, |h, m| {
        let s = &h.sock(fd)?.s;
        let a = if peer != 0 { s.peer_addr() } else { s.local_addr() }.map_err(failed)?;
        m.put32(port, a.port() as u32)?;
        match a.ip() {
            IpAddr::V4(a) => m.put(at, &a.octets()).map(|_| 4),
            IpAddr::V6(a) => m.put(at, &a.octets()).map(|_| 16),
        }
    }))?;
    l.func_wrap("dn", "sock_error", |mut c: C, fd: i32| with(&mut c, -1, |h, _| {
        let s = h.sock(fd)?;
        let e = s.error.take().or(s.s.take_error().map_err(failed)?);
        Ok(e.map_or(0, failed))
    }))?;
    l.func_wrap("dn", "listen", |mut c: C, fd: i32| with(&mut c, -1, |h, _| sys::listen(&h.sock(fd)?.s).map(|_| 0).map_err(failed)))?;
    l.func_wrap("dn", "accept", |mut c: C, fd: i32| with(&mut c, -1, |h, _| {
        let s = sys::accept(&h.sock(fd)?.s).map_err(failed)?;
        s.set_nonblocking(true).map_err(failed)?;
        Ok(h.add(Fd::Sock(Sock { s, tls: None, error: None })))
    }))?;
    l.func_wrap("dn", "poll", |mut c: C, at: i32, n: i32, timeout: i32| with(&mut c, -1, |h, m| {
        let asked: Vec<_> = m.get(at, n * 8)?.chunks(8)
            .map(|p| (i32::from_le_bytes(p[..4].try_into().unwrap()), u16::from_le_bytes([p[4], p[5]]))).collect();
        let got = h.poll(&asked, timeout)?;
        for (i, g) in got.iter().enumerate() {
            m.put(at + i as i32 * 8 + 6, &g.to_le_bytes())?;
        }
        Ok(got.iter().filter(|&&g| g != 0).count() as i32)
    }))?;
    l.func_wrap("dn", "pipe", |mut c: C, at: i32| with(&mut c, -1, |h, m| {
        let p = Arc::new(Mutex::new(Pipe::default()));
        let (r, w) = (h.add(Fd::Reader(p.clone())), h.add(Fd::Writer(p)));
        m.put32(at, r as u32)?;
        m.put32(at + 4, w as u32).map(|_| 0)
    }))?;
    l.func_wrap("dn", "lookup", |mut c: C, name: i32, n: i32, size: i32, four: i32, six: i32| with(&mut c, -1, |h, m|
        Ok(h.lookup(m.text(name, n)?, size as usize, four as u16, six as u16))))?;
    l.func_wrap("dn", "run", |mut c: C, what: i32, n: i32, no_input: i32, file: i32, k: i32| with(&mut c, -1, |h, m|
        Ok(h.run(&m.text(what, n)?, no_input != 0, m.get(file, k)?))))?;
    l.func_wrap("dn", "raw", |mut c: C, on: i32| with(&mut c, -1, |h, _| h.terminal.raw(on != 0).map(|_| 0).map_err(|_| NOTTY)))?;
    l.func_wrap("dn", "size", |mut c: C, at: i32| with(&mut c, -1, |_, m| {
        let (columns, rows) = sys::size().ok_or(NOTTY)?;
        m.put32(at, columns)?;
        m.put32(at + 4, rows).map(|_| 0)
    }))?;
    l.func_wrap("dn", "umask", |_: C, mask: i32| sys::umask(mask))?;
    l.func_wrap("dn", "zone", |_: C, t: i64| {
        use chrono::{Local, Offset, TimeZone};
        Local.timestamp_opt(t, 0).single().map_or(0, |t| t.offset().fix().local_minus_utc())
    })?;

    l.func_wrap("dn", "tls_start", |mut c: C, fd: i32, name: i32, n: i32, verify: i32, file: i32, k: i32| with(&mut c, -1, |h, m| {
        let which = (verify != 0) as usize;
        if h.tls[which].is_none() {
            h.tls[which] = Some(Arc::new(config(verify != 0, m.get(file, k)?).ok_or(IO)?));
        }
        let config = h.tls[which].clone().unwrap();
        let name = m.text(name, n)?;
        let name = ServerName::try_from(name.trim_start_matches('[').trim_end_matches(']').to_string()).map_err(|_| INVAL)?;
        let conn = ClientConnection::new(config, name).map_err(|_| IO)?;
        h.sock(fd)?.tls = Some(Box::new(Tls { c: conn, ready: false }));
        Ok(0)
    }))?;
    l.func_wrap("dn", "tls_shake", |mut c: C, fd: i32| with(&mut c, -1, |h, _| {
        let s = h.sock(fd)?;
        match &mut s.tls {
            Some(t) => Ok(t.shake(&mut s.s)),
            None => Err(1),
        }
    }))?;
    l.func_wrap("dn", "tls_about", |mut c: C, fd: i32, at: i32, room: i32| with(&mut c, -1, |h, m| {
        let t = h.sock(fd)?.tls.as_ref().ok_or(NOTCONN)?;
        let version = match t.c.protocol_version() {
            Some(rustls::ProtocolVersion::TLSv1_3) => "TLS 1.3",
            _ => "TLS 1.2",
        };
        let about = format!("{version} - {:?}", t.c.negotiated_cipher_suite().ok_or(NOTCONN)?.suite());
        let about = &about.as_bytes()[..about.len().min(room as usize)];
        m.put(at, about)?;
        Ok(about.len() as i32)
    }))?;
    Ok(())
}

/// Runs a program and returns its exit code
pub fn main(program: &[u8], args: Vec<OsString>) -> i32 {
    let bytes = |s: &str| s.as_bytes().to_vec();
    let mut env: Vec<Vec<u8>> = vec![];
    for (k, v) in std::env::vars_os() {
        let k = k.to_string_lossy().into_owned();
        if k.is_empty() || k.starts_with('=') || (cfg!(windows) && k.eq_ignore_ascii_case("SHELL")) {
            continue;
        }
        if cfg!(windows) && k.eq_ignore_ascii_case("ComSpec") {
            env.push(bytes(&format!("SHELL={}", v.to_string_lossy())));
        }
        env.push([k.as_bytes(), b"=", v.as_encoded_bytes()].concat());
    }
    let here = |p: &Path| inside(&p.to_string_lossy());
    env.push(bytes(&format!("TMPDIR={}", here(&std::env::temp_dir()).trim_end_matches('/'))));
    if let Ok(d) = std::env::current_dir() {
        env.push(bytes(&format!("DNR_HERE={}", here(&d))));
    }
    let args = args.into_iter().map(|a| match a.to_str() {
        Some(a) => bytes(&inside(a)),
        None => a.into_encoded_bytes(),
    }).collect();
    let host = Host {
        memory: None,
        fds: vec![Some(Fd::In), Some(Fd::Out(1)), Some(Fd::Out(2)), Some(Fd::Root)],
        args,
        env,
        start: Instant::now(),
        terminal: sys::Terminal::new(),
        tls: [None, None],
    };
    let run = || -> Result<(i32, Store<Host>), Error> {
        let engine = Engine::default();
        let module = Module::new(&engine, program)?;
        let mut linker = Linker::new(&engine);
        library(&mut linker)?;
        own(&mut linker)?;
        let mut store = Store::new(&engine, host);
        let instance = linker.instantiate_and_start(&mut store, &module)?;
        store.data_mut().memory = instance.get_memory(&store, "memory");
        let start = instance.get_typed_func::<(), ()>(&store, "_start")?;
        let code = match start.call(&mut store, ()) {
            Ok(()) => 0,
            Err(e) => match e.i32_exit_status() {
                Some(n) => n,
                None => {
                    let _ = store.data_mut().terminal.raw(false);
                    return Err(e);
                }
            },
        };
        Ok((code, store))
    };
    match run() {
        Ok((code, mut store)) => {
            let _ = store.data_mut().terminal.raw(false);
            code
        }
        Err(e) => {
            eprintln!("The page reader stopped: {e}");
            70
        }
    }
}

#[allow(dead_code)]
fn listener(s: TcpStream) -> TcpListener {
    #[cfg(unix)]
    return std::os::fd::OwnedFd::from(s).into();
    #[cfg(windows)]
    return std::os::windows::io::OwnedSocket::from(s).into();
}

// ---- What is different on each system

/// An address as the system wants it
fn sockaddr(a: &SocketAddr) -> ([u8; 28], usize) {
    let mut b = [0; 28];
    let (family, n) = match a.ip() {
        IpAddr::V4(ip) => {
            b[4..8].copy_from_slice(&ip.octets());
            (sys::FOUR, 16)
        }
        IpAddr::V6(ip) => {
            b[8..24].copy_from_slice(&ip.octets());
            (sys::SIX, 28)
        }
    };
    if cfg!(any(target_os = "macos", target_os = "freebsd")) {
        b[..2].copy_from_slice(&[n as u8, family as u8]);
    } else {
        b[..2].copy_from_slice(&(family as u16).to_ne_bytes());
    }
    b[2..4].copy_from_slice(&a.port().to_be_bytes());
    (b, n)
}

#[cfg(unix)]
mod sys {
    use super::{POLLHUP, POLLIN, POLLOUT};
    use std::io;
    use std::net::{SocketAddr, TcpStream};
    use std::os::fd::{AsRawFd, FromRawFd, RawFd};
    use std::process::Command;
    use std::sync::atomic::{AtomicI32, Ordering::SeqCst};
    use std::time::Duration;

    pub const FOUR: i32 = libc::AF_INET;
    pub const SIX: i32 = libc::AF_INET6;

    static SIGNAL: AtomicI32 = AtomicI32::new(0);
    static WAKE: [AtomicI32; 2] = [AtomicI32::new(-1), AtomicI32::new(-1)];

    fn check(n: i32) -> io::Result<i32> {
        if n < 0 { Err(io::Error::last_os_error()) } else { Ok(n) }
    }

    pub fn number(_: i32) -> Option<i32> {
        None
    }

    extern "C" fn came(n: i32) {
        // as WASI numbers them
        SIGNAL.store(match n { libc::SIGWINCH => 28, libc::SIGHUP => 1, _ => 15 }, SeqCst);
        wake();
    }

    pub fn wake() {
        unsafe { libc::write(WAKE[1].load(SeqCst), b"w".as_ptr().cast(), 1) };
    }
    pub fn clear() {
        let mut b = [0u8; 64];
        while unsafe { libc::read(WAKE[0].load(SeqCst), b.as_mut_ptr().cast(), 64) } > 0 {}
    }

    pub struct Wait {
        pub of: usize,
        pub what: Option<RawFd>,
        pub input: bool,
        pub output: bool,
        pub got: u16,
    }
    pub fn raw(s: &TcpStream) -> RawFd {
        s.as_raw_fd()
    }

    pub struct Terminal {
        before: Option<libc::termios>,
    }

    impl Terminal {
        pub fn new() -> Self {
            let mut p = [0; 2];
            unsafe {
                libc::pipe(p.as_mut_ptr());
                for (p, w) in p.into_iter().zip(&WAKE) {
                    libc::fcntl(p, libc::F_SETFL, libc::O_NONBLOCK);
                    libc::fcntl(p, libc::F_SETFD, libc::FD_CLOEXEC);
                    w.store(p, SeqCst);
                }
                let mut a: libc::sigaction = std::mem::zeroed();
                a.sa_sigaction = came as *const () as usize;
                for s in [libc::SIGWINCH, libc::SIGHUP, libc::SIGTERM] {
                    libc::sigaction(s, &a, std::ptr::null_mut());
                }
            }
            Terminal { before: None }
        }
        pub fn signal(&self) -> i32 {
            SIGNAL.swap(0, SeqCst)
        }
        pub fn waiting(&mut self) -> bool {
            false
        }
        pub fn read(&mut self, into: &mut [u8]) -> io::Result<usize> {
            loop {
                match check(unsafe { libc::read(0, into.as_mut_ptr().cast(), into.len()) } as i32) {
                    Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
                    r => return r.map(|n| n as usize),
                }
            }
        }
        pub fn raw(&mut self, on: bool) -> io::Result<()> {
            unsafe {
                if !on {
                    if let Some(t) = self.before.take() {
                        check(libc::tcsetattr(0, libc::TCSANOW, &t))?;
                    }
                    return Ok(());
                }
                let mut t: libc::termios = std::mem::zeroed();
                check(libc::tcgetattr(0, &mut t))?;
                self.before.get_or_insert(t);
                libc::cfmakeraw(&mut t);
                t.c_oflag |= libc::OPOST;
                check(libc::tcsetattr(0, libc::TCSANOW, &t)).map(|_| ())
            }
        }
        pub fn wait(&mut self, what: &mut [Wait], left: Option<Duration>) -> io::Result<()> {
            let mut p: Vec<libc::pollfd> = what.iter().map(|w| libc::pollfd {
                fd: w.what.unwrap_or(0),
                events: if w.input { libc::POLLIN } else { 0 } | if w.output { libc::POLLOUT } else { 0 },
                revents: 0,
            }).collect();
            p.push(libc::pollfd { fd: WAKE[0].load(SeqCst), events: libc::POLLIN, revents: 0 });
            let ms = left.map_or(-1, |t| t.as_nanos().div_ceil(1_000_000).min(i32::MAX as u128) as i32);
            match check(unsafe { libc::poll(p.as_mut_ptr(), p.len() as libc::nfds_t, ms) }) {
                Err(e) if e.kind() != io::ErrorKind::Interrupted => return Err(e),
                Err(_) => return Ok(()),
                Ok(_) => {}
            }
            for (w, p) in what.iter_mut().zip(&p) {
                // what is broken can be read and written: that tells what is wrong
                if p.revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR) != 0 {
                    w.got |= POLLIN;
                }
                if p.revents & (libc::POLLOUT | libc::POLLERR | libc::POLLHUP) != 0 {
                    w.got |= POLLOUT;
                }
                if p.revents & libc::POLLHUP != 0 && w.what.is_none() {
                    w.got |= POLLHUP;
                }
            }
            Ok(())
        }
    }

    pub fn write(fd: u8, mut from: &[u8]) -> io::Result<()> {
        while !from.is_empty() {
            match check(unsafe { libc::write(fd as i32, from.as_ptr().cast(), from.len()) } as i32) {
                Ok(n) => from = &from[n as usize..],
                Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    let mut p = libc::pollfd { fd: fd as i32, events: libc::POLLOUT, revents: 0 };
                    unsafe { libc::poll(&mut p, 1, -1) };
                }
                Err(e) => return Err(e),
            }
        }
        Ok(())
    }

    pub fn type_of(fd: u8) -> u8 {
        if unsafe { libc::isatty(fd as i32) } == 1 { 2 } else { 0 }
    }

    pub fn input() -> io::Result<std::fs::File> {
        use std::os::fd::AsFd;
        Ok(io::stdin().as_fd().try_clone_to_owned()?.into())
    }
    pub fn size() -> Option<(u32, u32)> {
        let mut w: libc::winsize = unsafe { std::mem::zeroed() };
        let ok = [1, 0, 2].into_iter().any(|fd| unsafe { libc::ioctl(fd, libc::TIOCGWINSZ as _, &mut w) } == 0 && w.ws_col > 0);
        ok.then_some((w.ws_col as u32, w.ws_row as u32))
    }

    pub fn umask(mask: i32) -> i32 {
        unsafe { libc::umask(mask as libc::mode_t) as i32 }
    }

    pub fn shell(command: &str) -> Command {
        let mut c = Command::new("/bin/sh");
        c.arg("-c").arg(command);
        c
    }

    pub fn socket(six: bool) -> io::Result<TcpStream> {
        let s = check(unsafe { libc::socket(if six { SIX } else { FOUR }, libc::SOCK_STREAM, 0) })?;
        let s = unsafe { TcpStream::from_raw_fd(s) };
        unsafe { libc::fcntl(s.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) };
        #[cfg(target_os = "macos")]
        unsafe {
            // a connection that is gone must not end the program
            let on = 1i32;
            libc::setsockopt(s.as_raw_fd(), libc::SOL_SOCKET, libc::SO_NOSIGPIPE, (&raw const on).cast(), 4);
        }
        s.set_nonblocking(true)?;
        Ok(s)
    }
    pub fn connect(s: &TcpStream, to: &SocketAddr) -> io::Result<()> {
        let (a, n) = super::sockaddr(to);
        match check(unsafe { libc::connect(s.as_raw_fd(), a.as_ptr().cast(), n as libc::socklen_t) }) {
            Err(e) if e.raw_os_error() == Some(libc::EINPROGRESS) => Err(io::ErrorKind::WouldBlock.into()),
            r => r.map(|_| ()),
        }
    }
    pub fn bind(s: &TcpStream, to: &SocketAddr) -> io::Result<()> {
        let (a, n) = super::sockaddr(to);
        check(unsafe { libc::bind(s.as_raw_fd(), a.as_ptr().cast(), n as libc::socklen_t) }).map(|_| ())
    }
    pub fn listen(s: &TcpStream) -> io::Result<()> {
        check(unsafe { libc::listen(s.as_raw_fd(), 1) }).map(|_| ())
    }
    pub fn accept(s: &TcpStream) -> io::Result<TcpStream> {
        check(unsafe { libc::accept(s.as_raw_fd(), std::ptr::null_mut(), std::ptr::null_mut()) })
            .map(|s| unsafe { TcpStream::from_raw_fd(s) })
    }
}

#[cfg(windows)]
mod sys {
    use super::{POLLHUP, POLLIN, POLLOUT};
    use std::collections::VecDeque;
    use std::io;
    use std::net::{SocketAddr, TcpStream};
    use std::os::windows::io::{AsRawSocket, FromRawSocket};
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    use std::sync::OnceLock;
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Foundation::{HANDLE, WAIT_OBJECT_0};
    use windows_sys::Win32::Networking::WinSock as ws;
    use windows_sys::Win32::Storage::FileSystem::{FILE_TYPE_PIPE, GetFileType, ReadFile, WriteFile};
    use windows_sys::Win32::System::Console::*;
    use windows_sys::Win32::System::Pipes::PeekNamedPipe;
    use windows_sys::Win32::System::Threading::{CreateEventW, INFINITE, SetEvent, WaitForMultipleObjects};

    pub const FOUR: i32 = 2;
    pub const SIX: i32 = 23;

    /// The numbers of the network that the standard library does not sort
    pub fn number(n: i32) -> Option<i32> {
        Some(match n {
            ws::WSAEWOULDBLOCK => super::AGAIN,
            ws::WSAEHOSTUNREACH => 23,
            ws::WSAENETUNREACH => 40,
            ws::WSAENETDOWN => 38,
            ws::WSAEISCONN => 30,
            ws::WSAEAFNOSUPPORT => 5,
            _ => return None,
        })
    }

    fn event() -> HANDLE {
        static E: OnceLock<usize> = OnceLock::new();
        *E.get_or_init(|| unsafe { CreateEventW(std::ptr::null(), 0, 0, std::ptr::null()) } as usize) as HANDLE
    }
    pub fn wake() {
        unsafe { SetEvent(event()) };
    }
    pub fn clear() {}   // it does that itself

    pub struct Wait {
        pub of: usize,
        pub what: Option<u64>,
        pub input: bool,
        pub output: bool,
        pub got: u16,
    }
    pub fn raw(s: &TcpStream) -> u64 {
        s.as_raw_socket() as u64
    }

    fn std_(n: STD_HANDLE) -> HANDLE {
        unsafe { GetStdHandle(n) }
    }
    fn console(h: HANDLE) -> Option<CONSOLE_MODE> {
        let mut m = 0;
        (unsafe { GetConsoleMode(h, &mut m) } != 0).then_some(m)
    }
    fn check(ok: i32) -> io::Result<()> {
        if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
    }

    pub struct Terminal {
        before: Option<(CONSOLE_MODE, CONSOLE_MODE, u32)>,
        typed: VecDeque<u8>,
        half: Vec<u16>,
        resized: bool,
        seen: Option<(u32, u32)>,
    }

    impl Terminal {
        pub fn new() -> Self {
            Terminal { before: None, typed: VecDeque::new(), half: vec![], resized: false, seen: None }
        }
        pub fn signal(&mut self) -> i32 {
            if std::mem::take(&mut self.resized) { 28 } else { 0 }
        }
        pub fn waiting(&mut self) -> bool {
            self.gather();
            !self.typed.is_empty()
        }

        /// Takes what was typed from the console. The mouse and special keys come as sequences too.
        fn gather(&mut self) {
            let h = std_(STD_INPUT_HANDLE);
            if self.before.is_none() {
                return;
            }
            loop {
                let (mut n, mut b) = (0, [unsafe { std::mem::zeroed::<INPUT_RECORD>() }; 64]);
                if unsafe { GetNumberOfConsoleInputEvents(h, &mut n) } == 0 || n == 0 {
                    break;
                }
                if unsafe { ReadConsoleInputW(h, b.as_mut_ptr(), 64, &mut n) } == 0 {
                    break;
                }
                for r in &b[..n as usize] {
                    match r.EventType as u32 {
                        KEY_EVENT => {
                            let k = unsafe { r.Event.KeyEvent };
                            let c = unsafe { k.uChar.UnicodeChar };
                            // Alt and a number give a character when Alt is let go
                            if c != 0 && (k.bKeyDown != 0 || k.wVirtualKeyCode == 0x12) {
                                for _ in 0..k.wRepeatCount.max(1) {
                                    self.half.push(c);
                                }
                            }
                        }
                        WINDOW_BUFFER_SIZE_EVENT => self.resized = true,
                        _ => {}
                    }
                }
            }
            if self.resized {
                // that also comes when only the buffer grew
                let now = size();
                self.resized = now != self.seen;
                self.seen = now;
            }
            let keep = self.half.last().is_some_and(|c| (0xd800..0xdc00).contains(c));
            let n = self.half.len() - keep as usize;
            let text: String = char::decode_utf16(self.half.drain(..n)).map(|c| c.unwrap_or('\u{fffd}')).collect();
            self.typed.extend(text.as_bytes());
        }

        pub fn read(&mut self, into: &mut [u8]) -> io::Result<usize> {
            if self.before.is_some() {
                self.gather();
                if self.typed.is_empty() {
                    return Err(io::ErrorKind::WouldBlock.into());
                }
                return io::Read::read(&mut self.typed, into);
            }
            let mut n = 0;
            match check(unsafe { ReadFile(std_(STD_INPUT_HANDLE), into.as_mut_ptr(), into.len() as u32, &mut n, std::ptr::null_mut()) }) {
                Err(e) if e.kind() == io::ErrorKind::BrokenPipe => Ok(0),
                r => r.map(|_| n as usize),
            }
        }

        pub fn raw(&mut self, on: bool) -> io::Result<()> {
            let (i, o) = (std_(STD_INPUT_HANDLE), std_(STD_OUTPUT_HANDLE));
            unsafe {
                if !on {
                    if let Some((a, b, page)) = self.before.take() {
                        SetConsoleMode(i, a);
                        SetConsoleMode(o, b);
                        SetConsoleOutputCP(page);
                    }
                    return Ok(());
                }
                let (a, b) = (console(i).ok_or(io::ErrorKind::Other)?, console(o).ok_or(io::ErrorKind::Other)?);
                self.before.get_or_insert((a, b, GetConsoleOutputCP()));
                self.seen = size();
                let a = a & !(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT | ENABLE_QUICK_EDIT_MODE);
                check(SetConsoleMode(i, a | ENABLE_EXTENDED_FLAGS | ENABLE_WINDOW_INPUT | ENABLE_MOUSE_INPUT | ENABLE_VIRTUAL_TERMINAL_INPUT))?;
                SetConsoleMode(o, b | ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
                SetConsoleOutputCP(65001);
            }
            Ok(())
        }

        pub fn wait(&mut self, what: &mut [Wait], left: Option<Duration>) -> io::Result<()> {
            let end = left.map(|l| Instant::now() + l);
            loop {
                let (mut r, mut w, mut e) = unsafe { std::mem::zeroed::<(ws::FD_SET, ws::FD_SET, ws::FD_SET)>() };
                let put = |f: &mut ws::FD_SET, s: u64| {
                    if (f.fd_count as usize) < f.fd_array.len() {
                        f.fd_array[f.fd_count as usize] = s as ws::SOCKET;
                        f.fd_count += 1;
                    }
                };
                let mut keys = false;
                let mut sockets = false;
                for x in what.iter() {
                    match x.what {
                        None => keys |= x.input,
                        Some(s) => {
                            sockets = true;
                            if x.input {
                                put(&mut r, s);
                            }
                            if x.output {
                                put(&mut w, s);
                            }
                            put(&mut e, s);
                        }
                    }
                }
                let now = end.map(|e| e.saturating_duration_since(Instant::now()));
                let mut any = false;
                if sockets {
                    // Windows cannot wait for keys and the network together, so this looks every 10 ms
                    let t = now.map_or(10, |n| n.as_millis().min(10)) as i32;
                    let t = ws::TIMEVAL { tv_sec: 0, tv_usec: t * 1000 };
                    let n = unsafe { ws::select(0, &mut r, &mut w, &mut e, &t) };
                    if n < 0 {
                        return Err(io::Error::from_raw_os_error(unsafe { ws::WSAGetLastError() }));
                    }
                    any = n > 0;
                    let has = |f: &ws::FD_SET, s: u64| f.fd_array[..f.fd_count as usize].contains(&(s as ws::SOCKET));
                    for x in what.iter_mut() {
                        let Some(s) = x.what else { continue };
                        let bad = has(&e, s);       // a connection that failed
                        if bad || has(&r, s) {
                            x.got |= POLLIN;
                        }
                        if bad || has(&w, s) {
                            x.got |= POLLOUT;
                        }
                    }
                }
                let ms = match now {
                    _ if sockets || any => 0,
                    None => INFINITE,
                    Some(n) => n.as_nanos().div_ceil(1_000_000).min(0x7fff_ffff) as u32,
                };
                let input = std_(STD_INPUT_HANDLE);
                let mut woken = false;
                if keys && self.before.is_none() {
                    let mut n = 0;
                    let pipe = unsafe { GetFileType(input) } == FILE_TYPE_PIPE;
                    let ready = !pipe || unsafe { PeekNamedPipe(input, std::ptr::null_mut(), 0, std::ptr::null_mut(), &mut n, std::ptr::null_mut()) } == 0 || n > 0;
                    if ready {
                        any = true;
                        what.iter_mut().filter(|x| x.what.is_none()).for_each(|x| x.got |= POLLIN);
                    } else {
                        woken = unsafe { WaitForMultipleObjects(1, [event()].as_ptr(), 0, ms.min(10)) } == WAIT_OBJECT_0;
                    }
                } else {
                    let h = [event(), input];
                    let n = unsafe { WaitForMultipleObjects(1 + keys as u32, h.as_ptr(), 0, if any { 0 } else { ms }) };
                    woken = n == WAIT_OBJECT_0;
                    if keys && self.waiting() {
                        any = true;
                        what.iter_mut().filter(|x| x.what.is_none()).for_each(|x| x.got |= POLLIN);
                    }
                }
                if any || woken || self.resized || end.is_some_and(|e| Instant::now() >= e) {
                    let _ = POLLHUP;
                    return Ok(());
                }
            }
        }
    }

    pub fn write(fd: u8, mut from: &[u8]) -> io::Result<()> {
        let h = std_(if fd == 1 { STD_OUTPUT_HANDLE } else { STD_ERROR_HANDLE });
        while !from.is_empty() {
            let mut n = 0;
            check(unsafe { WriteFile(h, from.as_ptr(), from.len().min(1 << 15) as u32, &mut n, std::ptr::null_mut()) })?;
            from = &from[n as usize..];
        }
        Ok(())
    }

    pub fn type_of(fd: u8) -> u8 {
        let h = std_([STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE][fd as usize]);
        if console(h).is_some() { 2 } else { 0 }
    }

    pub fn input() -> io::Result<std::fs::File> {
        use std::os::windows::io::AsHandle;
        Ok(io::stdin().as_handle().try_clone_to_owned()?.into())
    }
    pub fn size() -> Option<(u32, u32)> {
        let mut i = unsafe { std::mem::zeroed::<CONSOLE_SCREEN_BUFFER_INFO>() };
        let w = (unsafe { GetConsoleScreenBufferInfo(std_(STD_OUTPUT_HANDLE), &mut i) } != 0).then_some(i.srWindow)?;
        Some(((w.Right - w.Left + 1) as u32, (w.Bottom - w.Top + 1) as u32))
    }

    pub fn umask(_: i32) -> i32 {
        0o22
    }

    pub fn shell(command: &str) -> Command {
        let mut c = Command::new(std::env::var_os("ComSpec").unwrap_or("cmd.exe".into()));
        c.raw_arg(format!("/c start /wait {}{command}", if command.starts_with('"') { "\"\" " } else { "" }));
        c
    }

    fn last() -> io::Error {
        io::Error::from_raw_os_error(unsafe { ws::WSAGetLastError() })
    }
    pub fn socket(six: bool) -> io::Result<TcpStream> {
        static START: OnceLock<i32> = OnceLock::new();
        START.get_or_init(|| unsafe { ws::WSAStartup(0x202, &mut std::mem::zeroed()) });
        let s = unsafe { ws::WSASocketW(if six { SIX } else { FOUR }, 1, 6, std::ptr::null(), 0, ws::WSA_FLAG_OVERLAPPED) };
        if s == ws::INVALID_SOCKET {
            return Err(last());
        }
        let s = unsafe { TcpStream::from_raw_socket(s as _) };
        s.set_nonblocking(true)?;
        Ok(s)
    }
    fn net(n: i32) -> io::Result<()> {
        if n != 0 { Err(last()) } else { Ok(()) }
    }
    pub fn connect(s: &TcpStream, to: &SocketAddr) -> io::Result<()> {
        let (a, n) = super::sockaddr(to);
        net(unsafe { ws::connect(s.as_raw_socket() as _, a.as_ptr().cast(), n as i32) })
    }
    pub fn bind(s: &TcpStream, to: &SocketAddr) -> io::Result<()> {
        let (a, n) = super::sockaddr(to);
        net(unsafe { ws::bind(s.as_raw_socket() as _, a.as_ptr().cast(), n as i32) })
    }
    pub fn listen(s: &TcpStream) -> io::Result<()> {
        net(unsafe { ws::listen(s.as_raw_socket() as _, 1) })
    }
    pub fn accept(s: &TcpStream) -> io::Result<TcpStream> {
        let n = unsafe { ws::accept(s.as_raw_socket() as _, std::ptr::null_mut(), std::ptr::null_mut()) };
        if n == ws::INVALID_SOCKET { Err(last()) } else { Ok(unsafe { TcpStream::from_raw_socket(n as _) }) }
    }
}
