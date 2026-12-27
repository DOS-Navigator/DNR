//! Reads songs with Symphonia: their sound, piece by piece, and what is written about them.
//! See music.rs for playing them.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::OnceLock;

use symphonia::core::audio::{Channels, Position};
use symphonia::core::codecs::audio::{AudioDecoder, AudioDecoderOptions};
use symphonia::core::codecs::registry::CodecRegistry;
use symphonia::core::common::{Limit, Tier};
use symphonia::core::errors::Error;
use symphonia::core::formats::probe::Hint;
use symphonia::core::formats::{FormatOptions, FormatReader, SeekMode, SeekTo, TrackType};
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::{MetadataOptions, MetadataRevision, StandardTag, StandardVisualKey};
use symphonia::core::units::{Duration, Time, TimeBase, Timestamp};

pub type Answer<T> = Result<T, String>;

/// What is written about a song
#[derive(Default)]
pub struct Look {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub year: String,
    pub genre: String,
    pub track: String,
    pub cover: Option<Vec<u8>>,
    /// how good a choice the cover is, smaller is better
    rank: u8,
}

pub struct Song {
    path: String,
    format: Box<dyn FormatReader>,
    decoder: Box<dyn AudioDecoder>,
    track: u32,
    base: Option<TimeBase>,
    /// what an encoder put before the sound, in seconds, when the times of the pieces count it
    lead: f64,
    /// the same for Opus in files whose times are too rough for it
    early: Option<f64>,
    /// where the sound ends, when there is more in the file
    until: Option<f64>,
    /// where the next piece should start by count, as the times in some files are rough
    place: Option<f64>,
    ended: bool,
    pub codec: &'static str,
    /// of the pieces that come next. Songs that are several files in one can change it.
    pub rate: u32,
    pub channels: usize,
    pub bits: u32,
    /// in seconds, when the file says it
    pub length: Option<f64>,
    pub look: Look,
    /// where the next piece starts, in seconds
    pub at: f64,
    /// after a jump: what comes before this is left out
    from: Option<f64>,
    /// the last piece, every channel for itself in turn
    pub raw: Vec<f32>,
    /// how much of every channel goes left and right
    mix: Vec<(f32, f32)>,
    broken: u32,
}

const SILENT: &str = "there is no sound in this file";

/// What encoders add at both ends is cut off here, as not every decoder does it
fn options() -> AudioDecoderOptions {
    AudioDecoderOptions::default().gapless(false)
}

fn codecs() -> &'static CodecRegistry {
    static ALL: OnceLock<CodecRegistry> = OnceLock::new();
    ALL.get_or_init(|| {
        let mut all = CodecRegistry::new();
        symphonia::default::register_enabled_codecs(&mut all);
        all.register_audio_decoder_at_tier::<symphonia_opus::OpusDecoder>(Tier::Fallback);
        all
    })
}

fn words(e: Error) -> String {
    match e {
        Error::IoError(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => "the file ends too early".into(),
        Error::IoError(e) => e.to_string(),
        Error::DecodeError(_) => "the file is damaged".into(),
        Error::Unsupported(_) => "this kind of sound cannot be played".into(),
        _ => "the file cannot be read".into(),
    }
}

fn put(to: &mut String, s: &str) {
    let s = s.trim_matches(|c: char| c.is_whitespace() || c == '\0');
    if to.is_empty() && !s.is_empty() {
        *to = s.chars().take(500).collect();
    }
}

impl Look {
    /// The names in a wave file, before the sound or after it: Symphonia 0.6.1 reads the first and forgets them
    fn wave(&mut self, path: &str) -> std::io::Result<()> {
        let mut f = std::fs::File::open(path)?;
        let mut head = [0u8; 12];
        f.read_exact(&mut head)?;
        if &head[..4] != b"RIFF" || &head[8..] != b"WAVE" {
            return Ok(());
        }
        let size = |b: &[u8]| u32::from_le_bytes([b[4], b[5], b[6], b[7]]) as usize;
        let mut at = 12u64;
        for _ in 0..200 {
            f.seek(SeekFrom::Start(at))?;
            f.read_exact(&mut head[..8])?;
            let n = size(&head);
            at += 8 + n as u64 + (n & 1) as u64;
            if &head[..4] != b"LIST" || !(4..1 << 20).contains(&n) {
                continue;
            }
            let mut all = vec![0; n];
            f.read_exact(&mut all)?;
            let Some(mut rest) = all.strip_prefix(b"INFO") else { continue };
            while rest.len() > 8 {
                let n = size(rest);
                let (key, Some(data)) = (&rest[..4], rest.get(8..8 + n)) else { break };
                let text = String::from_utf8(data.into()).unwrap_or_else(|_| data.iter().map(|b| *b as char).collect());
                match key {
                    b"INAM" => put(&mut self.title, &text),
                    b"IART" => put(&mut self.artist, &text),
                    b"IPRD" => put(&mut self.album, &text),
                    b"IGNR" => put(&mut self.genre, &text),
                    b"ICRD" => put(&mut self.year, text.get(..4).unwrap_or(&text)),
                    b"ITRK" | b"IPRT" => put(&mut self.track, &text),
                    _ => (),
                }
                rest = rest.get(8 + n + (n & 1)..).unwrap_or(&[]);
            }
        }
        Ok(())
    }

    fn read(&mut self, r: &MetadataRevision) {
        let mut artists: Vec<&str> = Vec::new();
        let (mut band, mut year) = ("", "");
        let all = r.media.tags.iter().chain(r.per_track.iter().flat_map(|t| &t.metadata.tags));
        let (mut track, mut total) = (None, None);
        for tag in all.filter_map(|t| t.std.as_ref()) {
            match tag {
                StandardTag::TrackTitle(s) => put(&mut self.title, s),
                StandardTag::Album(s) => put(&mut self.album, s),
                StandardTag::Genre(s) => put(&mut self.genre, s),
                StandardTag::Artist(s) if artists.len() < 9 && !artists.contains(&s.as_str()) => artists.push(s),
                StandardTag::AlbumArtist(s) => band = s,
                StandardTag::ReleaseDate(s) | StandardTag::RecordingDate(s) if year.is_empty() => year = s,
                StandardTag::ReleaseYear(n) | StandardTag::RecordingYear(n) => put(&mut self.year, &n.to_string()),
                StandardTag::TrackNumber(n) => track = Some(*n),
                StandardTag::TrackTotal(n) => total = Some(*n),
                _ => (),
            }
        }
        put(&mut self.artist, &artists.join(", "));
        put(&mut self.artist, band);
        put(&mut self.year, year.get(..4).unwrap_or(year));
        match (track, total) {
            (Some(n), Some(t)) if t > 0 => put(&mut self.track, &format!("{n}/{t}")),
            (Some(n), _) => put(&mut self.track, &n.to_string()),
            _ => (),
        }
        for v in r.media.visuals.iter().chain(r.per_track.iter().flat_map(|t| &t.metadata.visuals)) {
            let rank = match v.usage {
                Some(StandardVisualKey::FrontCover) => 1,
                None | Some(StandardVisualKey::Other) => 2,
                _ => 3,
            };
            if !v.data.is_empty() && (self.cover.is_none() || rank < self.rank) {
                (self.cover, self.rank) = (Some(v.data.to_vec()), rank);
            }
        }
    }
}

/// How the channels become two, so that nothing gets louder than it was
fn mixed(c: &Channels) -> Vec<(f32, f32)> {
    let n = c.count();
    if n == 1 {
        return vec![(1.0, 1.0)];
    }
    let half = std::f32::consts::FRAC_1_SQRT_2;
    let mut m: Vec<(f32, f32)> = match c {
        Channels::Positioned(p) if n > 2 => p
            .iter()
            .map(|p| match p {
                Position::FRONT_LEFT | Position::FRONT_LEFT_CENTER | Position::FRONT_LEFT_WIDE => (1.0, 0.0),
                Position::FRONT_RIGHT | Position::FRONT_RIGHT_CENTER | Position::FRONT_RIGHT_WIDE => (0.0, 1.0),
                Position::FRONT_CENTER => (half, half),
                Position::REAR_LEFT | Position::SIDE_LEFT => (half, 0.0),
                Position::REAR_RIGHT | Position::SIDE_RIGHT => (0.0, half),
                Position::REAR_CENTER => (0.5, 0.5),
                _ => (0.0, 0.0),
            })
            .collect(),
        _ => (0..n).map(|i| [(1.0, 0.0), (0.0, 1.0)].get(i).copied().unwrap_or_default()).collect(),
    };
    m.resize(n, (0.0, 0.0));
    let (l, r) = m.iter().fold((0.0f32, 0.0f32), |a, b| (a.0 + b.0, a.1 + b.1));
    let most = l.max(r);
    if most == 0.0 {
        return (0..n).map(|_| (1.0 / n as f32, 1.0 / n as f32)).collect();
    }
    if most > 1.0 {
        m.iter_mut().for_each(|x| *x = (x.0 / most, x.1 / most));
    }
    m
}

/// MP4 files say in a list which part of the sound to play: the seconds before it and its length
fn edits(path: &str) -> Option<(f64, f64)> {
    let mut f = File::open(path).ok()?;
    let mut head = [0u8; 16];
    let (mut at, end) = (0u64, f.metadata().ok()?.len());
    let big = |b: &[u8], n: usize| b.get(..n).map(|b| b.iter().fold(0u64, |a, x| a << 8 | *x as u64));
    let moov = loop {
        f.seek(SeekFrom::Start(at)).ok()?;
        f.read_exact(&mut head).ok()?;
        let (size, start) = match big(&head, 4)? {
            0 => (end - at, 8),
            1 => (big(&head[8..], 8)?, 16),
            n => (n, 8),
        };
        if at == 0 && &head[4..8] != b"ftyp" || size < start || size > end - at {
            return None;
        }
        if &head[4..8] == b"moov" {
            if size > 64 << 20 {
                return None;
            }
            f.seek(SeekFrom::Start(at + start)).ok()?;
            let mut b = vec![0; (size - start) as usize];
            f.read_exact(&mut b).ok()?;
            break b;
        }
        at += size;
    };
    fn inside<'a>(b: &'a [u8], name: &'a [u8; 4]) -> impl Iterator<Item = &'a [u8]> {
        let mut rest = b;
        std::iter::from_fn(move || {
            loop {
                let size = u32::from_be_bytes(rest.get(..4)?.try_into().ok()?) as usize;
                let (kind, body) = (rest.get(4..8)?, rest.get(8..size)?);
                rest = &rest[size..];
                if kind == name {
                    return Some(body);
                }
            }
        })
    }
    let one = |b, name| inside(b, name).next();
    // the units of time are after two dates, which are longer in the second version
    let units = |b: &[u8]| big(b.get(if *b.first()? == 1 { 20 } else { 12 }..)?, 4).filter(|n| *n > 0).map(|n| n as f64);
    let whole = units(one(&moov, b"mvhd")?)?;
    for t in inside(&moov, b"trak") {
        let Some(m) = one(t, b"mdia") else { continue };
        if one(m, b"hdlr").and_then(|h| h.get(8..12)) != Some(b"soun") {
            continue;
        }
        let list = one(one(t, b"edts")?, b"elst")?;
        let wide = if *list.first()? == 1 { 8 } else { 4 };
        let parts = big(list.get(4..)?, 4)?;
        let (long, from) = (big(list.get(8..)?, wide)?, big(list.get(8 + wide..)?, wide)?);
        // only the simple case: one part, and it is not silence
        if parts != 1 || from >> (wide * 8 - 1) != 0 {
            return None;
        }
        return Some((from as f64 / units(one(m, b"mdhd")?)?, long as f64 / whole));
    }
    None
}

impl Song {
    pub fn open(path: &str) -> Answer<Song> {
        let mut format = Self::reader(path)?;
        let mut look = Look::default();
        loop {
            let mut m = format.metadata();
            if let Some(r) = m.current() {
                look.read(r);
            }
            if m.is_latest() || m.pop().is_none() {
                break;
            }
        }
        let _ = look.wave(path); // it ends with an error at the end of the file
        let t = format.default_track(TrackType::Audio).ok_or(SILENT)?;
        let p = t.codec_params.as_ref().and_then(|p| p.audio()).ok_or(SILENT)?;
        let decoder = codecs().make_audio_decoder(p, &options()).map_err(words)?;
        let long = |d: Duration, b: Option<TimeBase>| Some(b?.calc_time(Timestamp::new(d.get() as i64))?.as_secs_f64());
        let whole = format.media_info();
        let rate = p.sample_rate.unwrap_or(0).max(1) as f64;
        let mut length = t.duration.and_then(|d| long(d, t.time_base)).or(t.num_frames.map(|n| n as f64 / rate));
        length = length.or(whole.duration.and_then(|d| long(d, whole.time_base)));
        let codec = decoder.codec_info().short_name;
        let (mut lead, mut early, mut until) = (0.0, None, None);
        if codec == "opus" {
            if t.start_ts.is_zero() && t.delay.is_some() {
                lead = t.delay.unwrap_or(0) as f64 / 48000.0;
                length = length.map(|l| l - lead);
            } else if let Some(d) = p.extra_data.as_ref().filter(|d| d.starts_with(b"OpusHead")).and_then(|d| d.get(10..12)) {
                early = Some(u16::from_le_bytes([d[0], d[1]]) as f64 / 48000.0);
            }
        } else if let Some((before, long)) = edits(path) {
            (lead, length, until) = (before, Some(long), Some(long));
        }
        let mut s = Song {
            path: path.into(),
            codec,
            rate: 0,
            channels: 0,
            bits: p.bits_per_sample.unwrap_or(0),
            length: length.filter(|l| *l > 0.0),
            track: t.id,
            base: t.time_base,
            lead,
            early,
            until,
            place: None,
            ended: false,
            look,
            at: 0.0,
            from: None,
            raw: Vec::new(),
            mix: Vec::new(),
            broken: 0,
            decoder,
            format,
        };
        // the rate and the channels are sure when the first piece is there
        if s.piece()? { Ok(s) } else { Err(SILENT.into()) }
    }

    fn reader(path: &str) -> Answer<Box<dyn FormatReader>> {
        let file = File::open(path).map_err(|e| e.to_string())?;
        if !file.metadata().is_ok_and(|m| m.is_file()) {
            return Err("this is not a file".into());
        }
        let mut hint = Hint::new();
        if let Some(e) = Path::new(path).extension().and_then(|e| e.to_str()) {
            hint.with_extension(&e.to_lowercase());
        }
        let limits = MetadataOptions::default().limit_visual_bytes(Limit::Maximum(32 << 20)).limit_tag_bytes(Limit::Maximum(1 << 20));
        let stream = MediaSourceStream::new(Box::new(file), Default::default());
        symphonia::default::get_probe().probe(&hint, stream, FormatOptions::default(), limits).map_err(|e| match e {
            Error::Unsupported(_) => "this is no sound file that can be played".into(),
            e => words(e),
        })
    }

    fn seconds(&self, t: Timestamp) -> Option<f64> {
        self.base?.calc_time(t).map(|t| t.as_secs_f64() - self.lead)
    }

    /// Reads the next piece into `raw`. False at the end.
    fn piece(&mut self) -> Answer<bool> {
        self.raw.clear();
        while !self.ended {
            let packet = match self.format.next_packet() {
                Ok(Some(p)) => p,
                Ok(None) => break,
                // a file that was cut off plays as far as it goes
                Err(Error::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
                Err(Error::ResetRequired) => {
                    // several files in one, as some radio stations write them
                    let t = self.format.default_track(TrackType::Audio).ok_or(SILENT)?;
                    let p = t.codec_params.as_ref().and_then(|p| p.audio()).ok_or(SILENT)?;
                    self.decoder = codecs().make_audio_decoder(p, &options()).map_err(words)?;
                    (self.track, self.base) = (t.id, t.time_base);
                    continue;
                }
                Err(Error::DecodeError(_)) if self.broken < 1000 => {
                    self.broken += 1;
                    self.place = None;
                    continue;
                }
                Err(e) => return Err(words(e)),
            };
            if packet.track_id != self.track {
                continue;
            }
            let time = self.seconds(packet.pts);
            // far before the place somebody jumped to: not worth the work
            if self.from.zip(time).is_some_and(|(from, t)| t < from - 0.3) {
                continue;
            }
            let sound = match self.decoder.decode(&packet) {
                Ok(s) => s,
                Err(Error::DecodeError(_) | Error::IoError(_)) if self.broken < 1000 => {
                    self.broken += 1;
                    self.place = None;
                    continue;
                }
                Err(Error::ResetRequired) => {
                    self.decoder.reset();
                    continue;
                }
                Err(e) => return Err(words(e)),
            };
            let (rate, channels, frames) = (sound.spec().rate(), sound.spec().channels().count(), sound.frames());
            if channels == 0 || rate == 0 || frames == 0 {
                continue;
            }
            if channels != self.channels {
                self.mix = mixed(sound.spec().channels());
            }
            (self.rate, self.channels) = (rate, channels);
            sound.copy_to_vec_interleaved(&mut self.raw);
            let hz = rate as f64;
            let base = self.base;
            let count = |d: Duration| match base.and_then(|b| b.calc_time(Timestamp::new(d.get() as i64))) {
                Some(t) if !d.is_zero() => ((t.as_secs_f64() * hz).round() as usize).min(frames),
                _ => 0,
            };
            let early = self.early.filter(|_| time.is_some_and(|t| t < 0.0)).map(|e| -e);
            let start = self.place.or(early).or(time).unwrap_or(self.at);
            self.place = Some(start + frames as f64 / hz);
            // what is before the beginning, or before the place somebody jumped to, is left out
            let until = |t: f64| ((t - start) * hz).round().clamp(0.0, frames as f64) as usize;
            let first = count(packet.trim_start).max(until(self.from.unwrap_or(0.0)));
            let last = (frames - count(packet.trim_end)).min(self.until.map_or(frames, until));
            if first >= last {
                continue;
            }
            self.from = None;
            self.raw.truncate(last * channels);
            self.raw.drain(..first * channels);
            self.at = (start + first as f64 / hz).max(0.0);
            return Ok(true);
        }
        self.raw.clear();
        self.ended = true;
        Ok(false)
    }

    /// Is there a next piece? It is in `raw` then, and `rate` is its rate.
    pub fn peek(&mut self) -> Answer<bool> {
        Ok(!self.raw.is_empty() || self.piece()?)
    }

    /// The next piece, left and right in turn. False at the end.
    pub fn next(&mut self, out: &mut Vec<f32>) -> Answer<bool> {
        if !self.peek()? {
            return Ok(false);
        }
        out.reserve(self.raw.len() / self.channels * 2);
        for f in self.raw.chunks_exact(self.channels) {
            let (l, r) = f.iter().zip(&self.mix).fold((0.0, 0.0), |a, (s, m)| (a.0 + s * m.0, a.1 + s * m.1));
            // damaged files can hold anything, and this goes to somebody's ears
            out.push(if l.is_finite() { l.clamp(-1.0, 1.0) } else { 0.0 });
            out.push(if r.is_finite() { r.clamp(-1.0, 1.0) } else { 0.0 });
        }
        self.at += (self.raw.len() / self.channels) as f64 / self.rate as f64;
        self.raw.clear();
        Ok(true)
    }

    pub fn seek(&mut self, to: f64) -> Answer<()> {
        let to = to.clamp(0.0, self.length.map_or(1e6, |l| (l - 0.05).max(0.0)));
        // some files cannot be used any more after their end
        if self.ended {
            self.format = Self::reader(&self.path)?;
        }
        // sounds need what was before them to be right
        let time = Time::try_from_secs_f64((to + self.lead - 0.12).max(0.0)).ok_or("there is no such place")?;
        let there = self.format.seek(SeekMode::Accurate, SeekTo::Time { time, track_id: Some(self.track) });
        self.fresh(to);
        if there.is_ok_and(|t| self.seconds(t.actual_ts).is_none_or(|t| t < to + 0.01)) && self.piece() == Ok(true) && self.at < to + 0.1 {
            return Ok(());
        }
        // Where that does not work, a new start and a walk do. Nothing is decoded on the way.
        self.format = Self::reader(&self.path)?;
        self.fresh(to);
        self.piece()?;
        self.at = self.at.max(to);
        Ok(())
    }

    fn fresh(&mut self, to: f64) {
        self.decoder.reset();
        self.raw.clear();
        (self.at, self.from, self.place, self.ended) = (to, Some(to), None, false);
    }
}
