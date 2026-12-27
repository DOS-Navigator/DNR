//! Plays songs, one after another without a gap.
//!
//! There is no second thread: the loop of the engine calls tick, which reads ahead about two seconds,
//! and answers requests in between.
//!
//!   music PATH [SECONDS] [PAUSED]   plays this one now, from there; see music-state
//!   music-next PATH           what comes after it. Without a path nothing does.
//!   music-pause 0 or 1, music-seek SECONDS, music-volume 0..100, music-stop
//!   music-state               lines "name value": song (counts up with every one that is heard), at, long
//!                             (0 when nobody knows), rate, playing, ended, next (one is waiting),
//!                             volume, bands (how loud 32 pitches are, 0 to 99), problem
//!   music-look PATH           lines "name value": title, artist, album, year, genre, track, long,
//!                             rate, channels, bits, kind, cover
//!   music-cover PATH          the picture in the song, or the one beside it; then the requests for
//!                             pictures are answered

use std::collections::VecDeque;
use std::f32::consts::PI;
use std::path::Path;
use std::time::{Duration, Instant};

use crate::out::{self, Out};
use crate::song::{Answer, Song};

const BANDS: usize = 32;
const RING: usize = 1 << 19;

/// From this pair on another song, or another place in one, is heard
struct Mark {
    from: u64,
    song: u32,
    time: f64,
    path: String,
    long: f64,
}

pub struct Player {
    song: Option<Song>,
    path: String,
    /// counts the songs; this is the one that is read
    number: u32,
    next: Option<(String, Song)>,
    /// read, but not taken by the device yet
    ready: Vec<f32>,
    given: usize,
    out: Option<Box<dyn Out>>,
    rate: u32,
    sent: u64,
    marks: VecDeque<Mark>,
    now: Option<Mark>,
    playing: bool,
    /// all is read, and all is heard
    read: bool,
    ended: bool,
    volume: u32,
    problem: String,
    /// where to go on after a pause, when the device forgot it
    again: Option<f64>,
    /// since when the device is gone, and when it was last looked for
    gone: Option<(Instant, Instant)>,
    /// what was sent last, both sides together
    ring: Vec<f32>,
}

impl Player {
    pub const fn new() -> Player {
        Player {
            song: None,
            path: String::new(),
            number: 0,
            next: None,
            ready: Vec::new(),
            given: 0,
            out: None,
            rate: 0,
            sent: 0,
            marks: VecDeque::new(),
            now: None,
            playing: false,
            read: false,
            ended: false,
            volume: 100,
            problem: String::new(),
            again: None,
            gone: None,
            ring: Vec::new(),
        }
    }

    fn loud(&self) -> f32 {
        self.volume as f32 / 100.0
    }

    /// The pair that is heard now
    fn heard(&mut self) -> u64 {
        let left = self.out.as_mut().map_or(0.0, |o| o.waiting());
        let heard = self.sent.saturating_sub(left as u64);
        while self.marks.front().is_some_and(|m| m.from <= heard) {
            self.now = self.marks.pop_front();
        }
        heard
    }

    fn at(&mut self) -> f64 {
        if let Some(t) = self.again {
            return t;
        }
        let heard = self.heard();
        let rate = self.rate.max(1) as f64;
        match (&self.now, self.marks.front()) {
            (Some(m), _) => (m.time + heard.saturating_sub(m.from) as f64 / rate).min(if m.long > 0.0 { m.long } else { f64::MAX }),
            // it was only just begun
            (None, Some(m)) => m.time,
            _ => 0.0,
        }
    }

    fn mark(&mut self) {
        if let Some(s) = &self.song {
            let (time, long) = (s.at, s.length.unwrap_or(0.0));
            self.marks.push_back(Mark { from: self.sent, song: self.number, time, path: self.path.clone(), long });
        }
    }

    /// Forgets what was sent and not heard
    fn clear(&mut self) {
        if let Some(o) = &mut self.out {
            o.flush();
        }
        self.ready.clear();
        self.given = 0;
        self.marks.clear();
        self.now = None;
        (self.read, self.ended, self.again) = (false, false, None);
    }

    /// A device for the rate of the song. The one there is stays when it fits.
    fn device(&mut self) -> Answer<()> {
        let rate = self.song.as_ref().map_or(0, |s| s.rate);
        if self.out.is_none() || self.rate != rate {
            self.out = None;
            self.out = Some(out::open(rate, self.loud())?);
            (self.rate, self.sent) = (rate, 0);
        }
        Ok(())
    }

    fn play(&mut self, path: &str, from: f64, paused: bool) -> Answer<()> {
        let mut song = Song::open(path)?;
        if from > 0.0 {
            song.seek(from)?;
        }
        self.clear();
        (self.song, self.path, self.next, self.gone) = (Some(song), path.into(), None, None);
        self.number += 1;
        self.problem.clear();
        self.playing = false;
        // "!": the song is good, there is only nothing to play it with
        if let Err(e) = self.device() {
            self.stop();
            return Err(format!("!{e}"));
        }
        if let Some(o) = &mut self.out {
            o.pause(paused);
        }
        self.mark();
        self.playing = !paused;
        self.tick();
        Ok(())
    }

    fn pause(&mut self, on: bool) -> Answer<()> {
        if self.song.is_none() || on != self.playing {
            return Ok(());
        }
        if self.ended && !on {
            return self.seek(0.0);
        }
        let at = self.at();
        if self.out.is_none() {
            self.go(at)?;
        }
        self.playing = !on;
        if on {
            if self.out.as_mut().is_some_and(|o| !o.pause(true)) {
                self.go(at)?;
                self.again = Some(at);
            }
        } else {
            self.again = None;
            if let Some(o) = &mut self.out {
                o.pause(false);
            }
            self.tick();
        }
        Ok(())
    }

    /// To another place in the song that is heard, which may not be the one that is read any more
    fn go(&mut self, to: f64) -> Answer<()> {
        self.heard();
        let heard = self.now.as_ref().or(self.marks.front()).map(|m| (m.song, m.path.clone()));
        if let Some((number, path)) = heard.filter(|(n, _)| *n != self.number) {
            let song = Song::open(&path)?;
            if let Some(ahead) = self.song.replace(song) {
                let rest = std::mem::replace(&mut self.path, path);
                // from its beginning again
                drop(ahead);
                self.next = Song::open(&rest).ok().map(|s| (rest, s));
            }
            self.number = number;
        }
        let Some(s) = &mut self.song else { return Err("nothing is played".into()) };
        s.seek(to)?;
        self.clear();
        self.device()?;
        self.mark();
        Ok(())
    }

    fn seek(&mut self, to: f64) -> Answer<()> {
        let was = self.ended;
        self.go(to)?;
        if was {
            self.playing = true;
        }
        if self.playing {
            self.tick();
        } else {
            self.again = Some(self.marks.front().map_or(to, |m| m.time));
        }
        Ok(())
    }

    fn stop(&mut self) {
        self.clear();
        (self.out, self.song, self.next, self.gone) = (None, None, None, None);
        self.playing = false;
        self.problem.clear();
    }

    /// Reads on, and says in how many milliseconds to come again; below 0 only when asked.
    pub fn tick(&mut self) -> i32 {
        if self.song.is_none() || self.ended {
            return -1;
        }
        if !self.playing {
            // the sound server says something now and then
            self.heard();
            return if self.out.is_some() { 250 } else { -1 };
        }
        if let Some(wait) = self.missing() {
            return wait;
        }
        // somebody said what comes next when all was read already
        if self.read && self.next.as_ref().is_some_and(|(_, s)| s.rate == self.rate) {
            self.read = false;
        }
        let begin = Instant::now();
        let left = self.heard();
        loop {
            let Some(o) = &mut self.out else { return -1 };
            let room = o.room();
            if self.given == self.ready.len() {
                self.ready.clear();
                self.given = 0;
            }
            if room > 0 && self.ready.len() / 2 - self.given / 2 < room && !self.read {
                self.fetch();
            }
            let n = room.min((self.ready.len() - self.given) / 2);
            if n > 0 {
                let part = &self.ready[self.given..self.given + n * 2];
                if self.ring.is_empty() {
                    self.ring = vec![0.0; RING];
                }
                for (i, p) in part.chunks_exact(2).enumerate() {
                    self.ring[(self.sent as usize + i) % RING] = (p[0] + p[1]) / 2.0;
                }
                if let Some(o) = &mut self.out {
                    o.write(part);
                }
                self.given += n * 2;
                self.sent += n as u64;
            } else if self.read || room == 0 {
                break;
            }
            if begin.elapsed() > Duration::from_millis(25) {
                return 0;
            }
        }
        if self.read && left >= self.sent {
            // a song of another rate waits until the device is empty
            if let Some((path, song)) = self.next.take() {
                (self.song, self.path, self.read) = (Some(song), path, false);
                self.number += 1;
                let device = self.device();
                self.mark();
                if let Err(e) = device {
                    self.give_up(e);
                }
                return 0;
            }
            self.ended = true;
            self.playing = false;
            return -1;
        }
        40
    }

    /// Puts the next piece into `ready`, of the next song too when this one is over
    fn fetch(&mut self) {
        let Some(s) = &mut self.song else { return };
        self.ready.drain(..std::mem::take(&mut self.given));
        // several files in one can change the rate, and end here then
        let more = s.peek().map(|more| more && s.rate == self.rate).and_then(|more| if more { s.next(&mut self.ready) } else { Ok(false) });
        match more {
            Ok(true) => (),
            other => {
                if let Err(e) = other {
                    self.problem = e;
                }
                // what is ready belongs to the old song: the new one begins after it
                if self.next.as_ref().is_some_and(|(_, s)| s.rate == self.rate) {
                    let after = (self.ready.len() / 2) as u64;
                    (self.path, self.song) = self.next.take().map(|(p, s)| (p, Some(s))).unwrap_or_default();
                    self.number += 1;
                    self.sent += after;
                    self.mark();
                    self.sent -= after;
                } else {
                    self.read = true;
                }
            }
        }
    }

    fn give_up(&mut self, why: String) {
        self.problem = why;
        self.playing = false;
        self.out = None;
    }

    /// Looks for the device again when it is gone. None: it is there.
    fn missing(&mut self) -> Option<i32> {
        if let Some(why) = self.out.as_mut().and_then(|o| o.lost()) {
            let at = self.at();
            self.out = None;
            self.problem = why;
            self.gone = Some((Instant::now(), Instant::now() - Duration::from_secs(9)));
            self.again = Some(at);
        }
        let (since, last) = self.gone?;
        if last.elapsed() < Duration::from_secs(1) {
            return Some(200);
        }
        self.gone = Some((since, Instant::now()));
        let at = self.again.unwrap_or(0.0);
        match self.go(at) {
            Ok(()) => {
                self.gone = None;
                self.problem.clear();
                return None;
            }
            Err(e) if since.elapsed() > Duration::from_secs(15) => {
                self.gone = None;
                self.give_up(e);
                self.again = Some(at);
                return Some(-1);
            }
            Err(_) => self.again = Some(at),
        }
        Some(200)
    }

    fn state(&mut self) -> String {
        let at = self.at();
        let (song, long) = self.now.as_ref().or(self.marks.front()).map_or((self.number, 0.0), |m| (m.song, m.long));
        let bands = self.bands();
        let mut s = format!(
            "song {song}\nat {at:.2}\nlong {long:.2}\nrate {}\nplaying {}\nended {}\nnext {}\nvolume {}\nbands",
            self.rate, self.playing as u8, self.ended as u8, self.next.is_some() as u8, self.volume
        );
        bands.iter().for_each(|b| s += &format!(" {b}"));
        s + "\nproblem " + &self.problem.replace('\n', " ") + "\n"
    }

    /// How loud the pitches are that are heard now, from 45 Hz to 16 kHz in even steps to the ear
    fn bands(&mut self) -> [u32; BANDS] {
        let mut all = [0; BANDS];
        let heard = self.heard() as usize;
        if !self.playing || self.ring.is_empty() || heard < 64 {
            return all;
        }
        let size = 2048 * (self.rate as usize / 48001 + 1).next_power_of_two().min(8);
        let mut re: Vec<f32> = (0..size)
            .map(|i| {
                let ago = size - i;
                if ago > heard { 0.0 } else { self.ring[(heard - ago) % RING] * (0.5 - 0.5 * (2.0 * PI * i as f32 / size as f32).cos()) }
            })
            .collect();
        let mut im = vec![0.0; size];
        fourier(&mut re, &mut im);
        let edge = |i: usize| 45.0 * (16000.0f32 / 45.0).powf(i as f32 / BANDS as f32) * size as f32 / self.rate as f32;
        for (i, b) in all.iter_mut().enumerate() {
            let (from, to) = (edge(i), edge(i + 1));
            let (first, last) = (from.round().max(1.0) as usize, (to.round() as usize).min(size / 2));
            let power: f32 = (first..last.max(first + 1)).map(|k| re.get(k).map_or(0.0, |r| r * r + im[k] * im[k])).sum();
            // a full tone is a quarter of the size after the window; higher pitches are quieter in music
            let db = 10.0 * (power / (size as f32 / 4.0).powi(2)).max(1e-12).log10() + i as f32 * 0.5;
            *b = ((db + 62.0) / 58.0 * 99.0).clamp(0.0, 99.0) as u32;
        }
        all
    }

    pub fn ask(&mut self, a: &[String]) -> Answer<String> {
        let s = |i: usize| a.get(i).map_or("", String::as_str);
        let n = |i: usize| s(i).parse::<f64>().ok().filter(|n| n.is_finite()).unwrap_or(0.0);
        match s(0) {
            "music" => self.play(s(1), n(2), s(3) == "1")?,
            "music-next" => {
                self.next = None;
                if !s(1).is_empty() {
                    self.next = Some((s(1).into(), Song::open(s(1))?));
                }
            }
            "music-pause" => self.pause(s(1) != "0")?,
            "music-seek" => self.seek(n(1))?,
            "music-volume" => {
                self.volume = n(1).clamp(0.0, 100.0) as u32;
                let v = self.loud();
                if let Some(o) = &mut self.out {
                    o.volume(v);
                }
            }
            "music-stop" => self.stop(),
            "music-state" => (),
            "music-look" => return look(s(1)),
            _ => return Err("this request is not known".into()),
        }
        Ok(self.state())
    }
}

/// In place, for a power of two
fn fourier(re: &mut [f32], im: &mut [f32]) {
    let n = re.len();
    let bits = n.trailing_zeros();
    for i in 0..n {
        let j = i.reverse_bits() >> (usize::BITS - bits);
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }
    let mut half = 1;
    while half < n {
        for k in 0..half {
            let (s, c) = (-PI * k as f32 / half as f32).sin_cos();
            for a in (k..n).step_by(half * 2) {
                let b = a + half;
                let (x, y) = (re[b] * c - im[b] * s, re[b] * s + im[b] * c);
                (re[b], im[b]) = (re[a] - x, im[a] - y);
                re[a] += x;
                im[a] += y;
            }
        }
        half *= 2;
    }
}

fn look(path: &str) -> Answer<String> {
    let s = Song::open(path)?;
    let l = &s.look;
    let line = |k: &str, v: &str| format!("{k} {}\n", v.replace(['\n', '\r', '\t'], " "));
    let text = [("title", &l.title), ("artist", &l.artist), ("album", &l.album), ("year", &l.year), ("genre", &l.genre), ("track", &l.track)];
    let mut r: String = text.iter().map(|(k, v)| line(k, v)).collect();
    r += &format!("long {:.2}\nrate {}\nchannels {}\nbits {}\nkind {}\n", s.length.unwrap_or(0.0), s.rate, s.channels, s.bits, s.codec);
    r += &format!("cover {}\n", (l.cover.is_some() || beside(path).is_some()) as u8);
    Ok(r)
}

/// A picture that lies beside a song
fn beside(path: &str) -> Option<std::path::PathBuf> {
    const NAMES: [&str; 5] = ["cover", "folder", "front", "album", "albumart"];
    let mut best: Option<(usize, std::path::PathBuf)> = None;
    for e in std::fs::read_dir(Path::new(path).parent()?).ok()?.flatten().take(5000) {
        let p = e.path();
        let low = |s: Option<&std::ffi::OsStr>| s.and_then(|s| s.to_str()).unwrap_or("").to_lowercase();
        if matches!(low(p.extension()).as_str(), "jpg" | "jpeg" | "png" | "webp" | "gif" | "bmp") {
            if let Some(i) = NAMES.iter().position(|n| *n == low(p.file_stem())) {
                if best.as_ref().is_none_or(|b| i < b.0) {
                    best = Some((i, p));
                }
            }
        }
    }
    best.map(|b| b.1)
}

/// The bytes of the picture that belongs to a song
pub fn cover(path: &str) -> Answer<Vec<u8>> {
    if let Some(c) = Song::open(path).ok().and_then(|s| s.look.cover) {
        return Ok(c);
    }
    let p = beside(path).ok_or("there is no picture for this song")?;
    std::fs::read(p).map_err(|e| e.to_string())
}