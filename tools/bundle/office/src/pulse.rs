//! Sound on Linux: the native protocol of PulseAudio, which PipeWire speaks too, over its socket.
//!
//! The program is static and has one thread, so libpulse is out of the question. A message is a head
//! of five numbers and, for commands, values that each begin with a letter for their kind. Version 14
//! is spoken, which every server knows since 2009.

use std::io::{ErrorKind, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use crate::out::Out;

const COMMAND: u32 = u32::MAX;
const FRAME: usize = 8;

enum Line {
    Here(UnixStream),
    Far(TcpStream),
}

unsafe extern "C" {
    fn setsockopt(socket: i32, level: i32, name: i32, value: *const i32, size: u32) -> i32;
}

/// Linux tells the server which user sends something only when one of the two sides wants that. The
/// server does, but it may say so after our first message has gone
fn introduce(s: UnixStream) -> Line {
    const SOL_SOCKET: i32 = 1;
    const SO_PASSCRED: i32 = if cfg!(any(target_arch = "powerpc64", target_arch = "powerpc")) { 20 } else { 16 };
    // without it the server still has the cookie to go by
    unsafe { setsockopt(std::os::fd::AsRawFd::as_raw_fd(&s), SOL_SOCKET, SO_PASSCRED, &1, 4) };
    Line::Here(s)
}

impl Line {
    fn calm(&self, patient: bool) -> std::io::Result<()> {
        let wait = patient.then_some(Duration::from_secs(3));
        match self {
            Line::Here(s) => s.set_read_timeout(wait).and(s.set_write_timeout(wait)).and(s.set_nonblocking(!patient)),
            Line::Far(s) => s.set_read_timeout(wait).and(s.set_write_timeout(wait)).and(s.set_nonblocking(!patient)),
        }
    }
    fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
        match self {
            Line::Here(s) => s.read(b),
            Line::Far(s) => s.read(b),
        }
    }
    fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
        match self {
            Line::Here(s) => s.write(b),
            Line::Far(s) => s.write(b),
        }
    }
}

/// The values of a message
struct Say(Vec<u8>);

impl Say {
    fn new(command: u32, tag: u32) -> Say {
        Say(Vec::new()).n(command).n(tag)
    }
    fn n(mut self, v: u32) -> Say {
        self.0.push(b'L');
        self.0.extend(v.to_be_bytes());
        self
    }
    fn yes(mut self, v: bool) -> Say {
        self.0.push(if v { b'1' } else { b'0' });
        self
    }
    fn bytes(mut self, b: &[u8]) -> Say {
        self.0.push(b'x');
        self.0.extend((b.len() as u32).to_be_bytes());
        self.0.extend(b);
        self
    }
    fn names(mut self, list: &[(&str, &str)]) -> Say {
        self.0.push(b'P');
        for (k, v) in list {
            self.0.push(b't');
            self.0.extend(k.as_bytes());
            self.0.push(0);
            let v = [v.as_bytes(), b"\0"].concat();
            self = self.n(v.len() as u32).bytes(&v);
        }
        self.0.push(b'N');
        self
    }
    fn loud(mut self, v: u32) -> Say {
        self.0.extend([b'v', 2]);
        self.0.extend(v.to_be_bytes());
        self.0.extend(v.to_be_bytes());
        self
    }
}

/// Takes the values out again; one that is not as expected ends it
struct Told<'a>(&'a [u8]);

impl Told<'_> {
    fn take<const N: usize>(&mut self, kind: u8) -> Option<[u8; N]> {
        if *self.0.first()? != kind {
            return None;
        }
        let v = self.0.get(1..1 + N)?.try_into().ok()?;
        self.0 = &self.0[1 + N..];
        Some(v)
    }
    fn n(&mut self) -> Option<u32> {
        self.take(b'L').map(u32::from_be_bytes)
    }
    fn long(&mut self, kind: u8) -> Option<u64> {
        self.take(kind).map(u64::from_be_bytes)
    }
    fn yes(&mut self) -> Option<bool> {
        let b = *self.0.first()?;
        self.0 = &self.0[1..];
        (b == b'1' || b == b'0').then_some(b == b'1')
    }
}

pub struct Pulse {
    line: Line,
    come: Vec<u8>,
    go: Vec<u8>,
    gone: usize,
    tag: u32,
    stream: u32,
    input: u32,
    rate: f64,
    /// bytes the server wants
    want: usize,
    /// frames sent, and how many of them were heard at a time
    sent: u64,
    heard: (f64, Instant),
    running: bool,
    paused: bool,
    /// it is stopped until enough was sent, and since when there is something
    held: bool,
    since: Option<Instant>,
    /// the question about the time that is on its way: its tag, and `sent` then
    asked: Option<(u32, u64)>,
    last: Instant,
    lost: Option<String>,
}

fn places() -> Vec<PathBuf> {
    let var = |v: &str| std::env::var_os(v).filter(|v| !v.is_empty()).map(PathBuf::from);
    let mut all = Vec::new();
    all.extend(var("PULSE_RUNTIME_PATH").map(|p| p.join("native")));
    all.extend(var("XDG_RUNTIME_DIR").map(|p| p.join("pulse/native")));
    if let Ok(m) = std::fs::metadata("/proc/self") {
        all.push(format!("/run/user/{}/pulse/native", std::os::unix::fs::MetadataExt::uid(&m)).into());
    }
    all.push("/var/run/pulse/native".into());
    all
}

fn connect() -> Result<Line, String> {
    const NONE: &str = "no sound server answers (PipeWire or PulseAudio)";
    if let Some(servers) = std::env::var("PULSE_SERVER").ok().filter(|s| !s.trim().is_empty()) {
        for s in servers.split_whitespace() {
            // "{name of a computer}" may stand before the address
            let s = s.rsplit('}').next().unwrap_or(s);
            if let Some(p) = s.strip_prefix("unix:").or(s.starts_with('/').then_some(s)) {
                if let Ok(c) = UnixStream::connect(p) {
                    return Ok(introduce(c));
                }
                continue;
            }
            let s = s.trim_start_matches("tcp4:").trim_start_matches("tcp6:").trim_start_matches("tcp:");
            let with_port = if s.rsplit(':').next().is_some_and(|p| p.parse::<u16>().is_ok()) { s.to_string() } else { format!("{s}:4713") };
            for a in with_port.to_socket_addrs().into_iter().flatten().take(3) {
                if let Ok(c) = TcpStream::connect_timeout(&a, Duration::from_secs(3)) {
                    let _ = c.set_nodelay(true);
                    return Ok(Line::Far(c));
                }
            }
        }
        return Err(NONE.into());
    }
    places().iter().find_map(|p| UnixStream::connect(p).ok()).map(introduce).ok_or(NONE.into())
}

/// Servers let their own user in without it, others want to see this file
fn cookie() -> Vec<u8> {
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    let named = std::env::var_os("PULSE_COOKIE").map(PathBuf::from);
    let mut c = named.into_iter().chain([home.join(".config/pulse/cookie"), home.join(".pulse-cookie")]).find_map(|p| std::fs::read(p).ok()).unwrap_or_default();
    c.resize(256, 0);
    c
}

impl Pulse {
    pub fn open(rate: u32, volume: f32) -> Result<Pulse, String> {
        let line = connect()?;
        let odd = "the sound server gave an answer that dn does not understand";
        let mut p = Pulse {
            line,
            come: Vec::new(),
            go: Vec::new(),
            gone: 0,
            tag: 0,
            stream: 0,
            input: 0,
            rate: rate as f64,
            want: 0,
            sent: 0,
            heard: (0.0, Instant::now()),
            running: false,
            paused: false,
            held: true,
            since: None,
            asked: None,
            last: Instant::now(),
            lost: None,
        };
        p.line.calm(true).map_err(|e| e.to_string())?;
        p.ask(8, |s| s.n(14).bytes(&cookie()))?;
        let names = [("application.name", "DOS Navigator"), ("application.id", "dn"), ("application.icon_name", "multimedia-player"), ("media.role", "music")];
        p.ask(9, |s| s.names(&names))?;
        let float = if cfg!(target_endian = "big") { 6 } else { 5 };
        let bytes = rate * FRAME as u32;
        let answer = p.ask(3, |mut s| {
            s.0.extend([b'a', float, 2]);
            s.0.extend(rate.to_be_bytes());
            s.0.extend([b'm', 2, 1, 2]);
            s = s.n(u32::MAX);
            s.0.push(b'N');
            // at most, stopped (see `release`), two seconds ahead, start with the first sound, and ask for a tenth
            // of a second at a time: with the last word below that is also what the device gets at once
            s = s.n(u32::MAX).yes(true).n(bytes * 2).n(FRAME as u32).n(rate / 10 * FRAME as u32).n(0).loud(loudness(volume));
            for _ in 0..9 {
                s = s.yes(false);
            }
            s.names(&[("media.name", "Music"), ("media.role", "music")]).yes(true).yes(true)
        })?;
        let mut t = Told(&answer);
        (p.stream, p.input, p.want) = (|| Some((t.n()?, t.n()?, t.n()? as usize)))().ok_or(odd)?;
        p.line.calm(false).map_err(|e| e.to_string())?;
        Ok(p)
    }

    /// Sends a command and waits for its answer. Only while it is being opened.
    fn ask(&mut self, command: u32, more: impl FnOnce(Say) -> Say) -> Result<Vec<u8>, String> {
        let tag = self.command(command, more);
        let until = Instant::now() + Duration::from_secs(5);
        while Instant::now() < until {
            self.push();
            if let Some(e) = self.lost.take() {
                return Err(e);
            }
            while let Some((channel, body)) = self.message() {
                let mut t = Told(&body);
                match (channel, t.n(), t.n()) {
                    (COMMAND, Some(2), Some(n)) if n == tag => return Ok(t.0.to_vec()),
                    (COMMAND, Some(0), Some(n)) if n == tag => {
                        return Err(match t.n() {
                            Some(1 | 9) => "the sound server does not let dn in".into(),
                            Some(5) => "there is no sound device".into(),
                            _ => "the sound server refused".into(),
                        });
                    }
                    _ => (),
                }
            }
            self.pull();
        }
        Err("the sound server does not answer".into())
    }

    fn command(&mut self, command: u32, more: impl FnOnce(Say) -> Say) -> u32 {
        self.tag += 1;
        let s = more(Say::new(command, self.tag));
        self.head(s.0.len(), COMMAND);
        self.go.extend(s.0);
        self.tag
    }

    fn head(&mut self, len: usize, channel: u32) {
        for n in [len as u32, channel, 0, 0, 0] {
            self.go.extend(n.to_be_bytes());
        }
    }

    fn push(&mut self) {
        while self.gone < self.go.len() && self.lost.is_none() {
            match self.line.write(&self.go[self.gone..]) {
                Ok(0) => self.end(),
                Ok(n) => self.gone += n,
                Err(e) if e.kind() == ErrorKind::Interrupted => (),
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => break,
                Err(_) => self.end(),
            }
        }
        if self.gone == self.go.len() {
            self.go.clear();
            self.gone = 0;
        }
    }

    fn pull(&mut self) {
        let mut b = [0; 4096];
        while self.lost.is_none() {
            match self.line.read(&mut b) {
                Ok(0) => self.end(),
                Ok(n) => {
                    self.come.extend(&b[..n]);
                    if n < b.len() {
                        break;
                    }
                }
                Err(e) if e.kind() == ErrorKind::Interrupted => (),
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => break,
                Err(_) => self.end(),
            }
        }
    }

    fn end(&mut self) {
        self.lost = Some("the sound server is gone".into());
    }

    fn message(&mut self) -> Option<(u32, Vec<u8>)> {
        let n = |at: usize| Some(u32::from_be_bytes(self.come.get(at..at + 4)?.try_into().ok()?));
        let (len, channel) = (n(0)? as usize, n(4)?);
        if len > 1 << 20 {
            self.end();
            return None;
        }
        let body = self.come.get(20..20 + len)?.to_vec();
        self.come.drain(..20 + len);
        Some((channel, body))
    }

    /// Reads what the server said, asks for the time now and then, and sends what is waiting
    fn talk(&mut self) {
        self.pull();
        while let Some((channel, body)) = self.message() {
            if channel != COMMAND {
                continue;
            }
            let mut t = Told(&body);
            let (Some(what), Some(tag)) = (t.n(), t.n()) else { continue };
            match what {
                // it wants more
                61 if t.n() == Some(self.stream) => self.want += t.n().unwrap_or(0) as usize,
                64 if t.n() == Some(self.stream) => self.lost = Some("the sound device is gone".into()),
                0 | 2 => {
                    if let Some((_, sent)) = self.asked.take_if(|(n, _)| *n == tag) {
                        if what == 2 {
                            self.time(t, sent);
                        }
                    }
                }
                _ => (),
            }
        }
        let every = if self.running { 200 } else { 50 };
        if self.asked.is_none() && self.last.elapsed() > Duration::from_millis(every) && self.lost.is_none() {
            let stream = self.stream;
            let tag = self.command(14, |mut s| {
                s = s.n(stream);
                s.0.push(b'T');
                s.0.extend([0; 8]);
                s
            });
            self.asked = Some((tag, self.sent));
            self.last = Instant::now();
        }
        self.push();
    }

    /// A device may take a second of sound at once. With less there it would fill up with silence, and
    /// tell a wrong time until it notices: so it begins when all was sent that it wants, or no more came.
    fn release(&mut self) {
        let full = self.want < 4096 * FRAME;
        if self.held && !self.paused && self.since.is_some_and(|t| full || t.elapsed() > Duration::from_millis(100)) {
            self.held = false;
            self.cork(false);
        }
    }

    fn cork(&mut self, on: bool) {
        self.heard = (self.now(), Instant::now());
        self.running = false;
        // an answer that is on its way tells of before
        self.asked = None;
        let stream = self.stream;
        self.command(41, |s| s.n(stream).yes(on));
        self.push();
    }

    /// How many pairs were heard, as far as it can be known
    fn now(&self) -> f64 {
        let since = if self.running { self.heard.1.elapsed().as_secs_f64() * self.rate } else { 0.0 };
        (self.heard.0 + since).min(self.sent as f64)
    }

    fn time(&mut self, mut t: Told, sent: u64) {
        // what the device still had when it was stopped comes out a moment later: the clock of a player that
        // stands still must not move for that, and is right again soon after it goes on
        if self.paused {
            return;
        }
        let mut read = || {
            let device = t.long(b'U')?;
            t.long(b'U')?;
            let running = t.yes()?;
            t.take::<8>(b'T')?;
            t.take::<8>(b'T')?;
            let (wrote, read) = (t.long(b'r')? as i64, t.long(b'r')? as i64);
            Some((device, running, wrote.saturating_sub(read)))
        };
        if let Some((device, running, left)) = read() {
            let waiting = left.max(0) as f64 / FRAME as f64 + device as f64 / 1e6 * self.rate;
            // some devices guess, and then correct themselves: time stands still then, but never goes back
            // and none plays faster than time goes: what is ahead of that is not known to the device yet
            let most = self.heard.0 + self.heard.1.elapsed().as_secs_f64() * 1.1 * self.rate;
            let (was, is) = (self.now(), (sent as f64 - waiting).clamp(0.0, most));
            // all has left the queue: the device plays the rest, but goes on to tell of a rest when it is silence
            let last = left <= 0 && sent == self.sent && !self.held;
            let back = was - is > if last { 0.0 } else { self.rate / 20.0 };
            self.running = last || running && !back;
            self.heard = (if back { was } else { is }, Instant::now());
        }
    }
}

/// The server's own steps, where half is half as loud to the ear
fn loudness(v: f32) -> u32 {
    (v.clamp(0.0, 1.0) * 65536.0) as u32
}

impl Out for Pulse {
    fn room(&mut self) -> usize {
        self.talk();
        self.release();
        // not more in our own hands than a moment's worth
        if self.go.len() - self.gone > 1 << 18 { 0 } else { (self.want / FRAME).min(4096) }
    }

    fn write(&mut self, sound: &[f32]) {
        let len = sound.len() * 4;
        self.head(len, self.stream);
        self.go.extend(sound.iter().flat_map(|s| s.to_ne_bytes()));
        self.want = self.want.saturating_sub(len);
        self.sent += sound.len() as u64 / 2;
        self.since.get_or_insert_with(Instant::now);
        self.push();
    }

    fn waiting(&mut self) -> f64 {
        self.talk();
        self.release();
        self.sent as f64 - self.now()
    }

    fn pause(&mut self, on: bool) -> bool {
        self.talk();
        self.paused = on;
        if self.held {
            self.release();
        } else {
            self.cork(on);
        }
        true
    }

    fn flush(&mut self) {
        if !self.held {
            self.cork(true);
        }
        (self.held, self.since) = (true, None);
        let stream = self.stream;
        self.command(42, |s| s.n(stream));
        self.heard = (self.sent as f64, Instant::now());
        self.push();
    }

    fn volume(&mut self, v: f32) {
        let input = self.input;
        self.command(37, |s| s.n(input).loud(loudness(v)));
        self.push();
    }

    fn lost(&mut self) -> Option<String> {
        self.lost.clone()
    }
}