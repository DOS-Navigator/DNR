//! Archives as folders: zip, 7z, tar and what compresses it, and single compressed files. Changing one writes a new one
//! beside it, which takes its place when it is complete.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufReader, BufWriter, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, sync_channel};
use std::sync::{Arc, Mutex};

use chrono::{Datelike, Local, TimeZone, Timelike};
use sevenz_rust2 as seven;

use crate::places::{Notes, Res, Row, ask, begin, begin_file, bytes, dress, free_name, no, pack, path as local, pour, rows, safe_name, seconds, step};
use crate::tar;

#[derive(Clone, Copy, PartialEq, Debug)]
enum Press {
    None,
    Gz,
    Bz2,
    Xz,
    Lzma,
    Lz,
    Zst,
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Kind {
    Zip,
    Seven,
    Tar(Press),
    /// one file, and no name but that of the archive
    One(Press),
}

struct Entry {
    /// with slashes between the names and none at the ends
    path: String,
    /// d folder, f file, h another name of a file in this archive, l link, o something else
    kind: u8,
    size: u64,
    time: Option<i64>,
    mode: u32,
    link: String,
    locked: bool,
    /// there is a later one of the same name, which counts
    old: bool,
}

pub struct Archive {
    file: PathBuf,
    kind: Kind,
    entries: Vec<Entry>,
    stamp: (u64, Option<std::time::SystemTime>),
    password: Option<String>,
    /// not even the names can be read without the password; only 7z has that
    hidden: bool,
    checked: bool,
    /// it can be read up to somewhere
    damaged: bool,
    comment: Vec<u8>,
}

impl From<zip::result::ZipError> for crate::places::No {
    fn from(e: zip::result::ZipError) -> Self {
        use zip::result::ZipError::*;
        let code = match e {
            Io(e) => return e.into(),
            InvalidPassword => "password",
            UnsupportedArchive(_) | CompressionMethodNotSupported(_) => "unsupported",
            _ => "damaged",
        };
        Self { code, text: e.to_string() }
    }
}

impl From<seven::Error> for crate::places::No {
    fn from(e: seven::Error) -> Self {
        use seven::Error::*;
        let code = match e {
            Io(e, _) | FileOpen(e, _) => return e.into(),
            PasswordRequired | MaybeBadPassword(_) => "password",
            UnsupportedVersion { .. } | ExternalUnsupported | UnsupportedCompressionMethod(_) | Unsupported(_) => "unsupported",
            MaxMemLimited { .. } => "memory",
            _ => "damaged",
        };
        Self { code, text: e.to_string() }
    }
}

const HIGH_866: &str = "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмноп░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀рстуфхцчшщъыьэюяЁёЄєЇїЎў°∙·√№¤■\u{a0}";
const HIGH_437: &str = "ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{a0}";

/// Names are in UTF-8, or in what DOS had in the west or in the east
fn decode(b: &[u8]) -> String {
    if let Ok(s) = std::str::from_utf8(b) {
        return s.into();
    }
    let (mut high, mut low) = (0, 0);
    for word in b.split(|c| !c.is_ascii_alphabetic() && *c < 128) {
        let h = word.iter().filter(|c| **c >= 128).count();
        if h > 0 {
            high += h;
            low += word.len() - h
        }
    }
    let table: Vec<char> = if high > low { HIGH_866 } else { HIGH_437 }.chars().collect();
    b.iter().map(|&c| if c < 128 { c as char } else { table[c as usize - 128] }).collect()
}

/// A path that stays where it is put
fn tidy(p: &str) -> String {
    // some programs of Windows write these the other way round
    let parts: Vec<_> = p.split(|c| c == '/' || cfg!(windows) && c == '\\').filter(|n| !n.is_empty() && *n != ".").map(|n| if n == ".." { "_" } else { n }).collect();
    parts.join("/")
}

/// Counts what is read of a file, which is how far a stream is
struct Counted(File);
impl Read for Counted {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        let n = self.0.read(b)?;
        step(n as u64)?;
        Ok(n)
    }
}

/// Zstandard in as many frames as there are
type Frame<R> = ruzstd::decoding::StreamingDecoder<io::Chain<io::Cursor<[u8; 4]>, R>, ruzstd::decoding::FrameDecoder>;
struct Frames<R: Read> {
    now: Option<Frame<R>>,
    rest: Option<R>,
}
impl<R: io::BufRead> Read for Frames<R> {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        loop {
            if let Some(d) = &mut self.now {
                let n = d.read(b)?;
                if n > 0 || b.is_empty() {
                    return Ok(n);
                }
                let sum = d.decoder.get_checksum_from_data();
                if sum.is_some() && sum != d.decoder.get_calculated_checksum() {
                    return Err(io::ErrorKind::InvalidData.into());
                }
                self.rest = self.now.take().map(|d| d.into_inner().into_inner().1)
            }
            let Some(mut r) = self.rest.take() else { return Ok(0) };
            if r.fill_buf()?.is_empty() {
                return Ok(0);
            }
            let mut magic = [0; 4];
            r.read_exact(&mut magic)?;
            if matches!(magic, [0x50..=0x5F, 0x2A, 0x4D, 0x18]) {
                // something for others
                let mut n = [0; 4];
                r.read_exact(&mut n)?;
                io::copy(&mut (&mut r).take(u32::from_le_bytes(n) as u64), &mut io::sink())?;
                self.rest = Some(r);
                continue;
            }
            let d = Frame::new(io::Cursor::new(magic).chain(r)).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e.to_string()))?;
            self.now = Some(d)
        }
    }
}

fn unpress(press: Press, from: Counted) -> io::Result<Box<dyn Read>> {
    let from = BufReader::with_capacity(1 << 16, from);
    // more than any dictionary that is used, and less than what stops the computer
    const LIMIT: u32 = 2 << 20;
    Ok(match press {
        Press::None => Box::new(from),
        Press::Gz => Box::new(flate2::bufread::MultiGzDecoder::new(from)),
        Press::Bz2 => Box::new(bzip2::bufread::MultiBzDecoder::new(from)),
        Press::Xz => Box::new(lzma_rust2::XzReader::new_mem_limit(from, true, LIMIT)),
        Press::Lzma => Box::new(lzma_rust2::LzmaReader::new_mem_limit(from, LIMIT, None)?),
        Press::Lz => Box::new(lzma_rust2::LzipReader::new(from)),
        Press::Zst => Box::new(Frames { now: None, rest: Some(from) }),
    })
}

/// Something that compresses, and has an end
trait Pack: Write {
    fn end(self: Box<Self>) -> io::Result<BufWriter<File>>;
}
type Out = BufWriter<File>;
impl Pack for Out {
    fn end(self: Box<Self>) -> io::Result<Out> {
        Ok(*self)
    }
}
impl Pack for flate2::write::GzEncoder<Out> {
    fn end(self: Box<Self>) -> io::Result<Out> {
        self.finish()
    }
}
impl Pack for bzip2::write::BzEncoder<Out> {
    fn end(self: Box<Self>) -> io::Result<Out> {
        self.finish()
    }
}
impl Pack for lzma_rust2::XzWriter<Out> {
    fn end(self: Box<Self>) -> io::Result<Out> {
        self.finish()
    }
}
impl Pack for lzma_rust2::LzmaWriter<Out> {
    fn end(self: Box<Self>) -> io::Result<Out> {
        self.finish()
    }
}
impl Pack for lzma_rust2::LzipWriter<Out> {
    fn end(self: Box<Self>) -> io::Result<Out> {
        self.finish()
    }
}
/// The one who compresses here wants to read, so another thread gives it what is written
struct Zst(std::sync::mpsc::SyncSender<Vec<u8>>, std::thread::JoinHandle<io::Result<Out>>);
impl Write for Zst {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        self.0.send(b.to_vec()).map_err(|_| io::Error::other("zstd"))?;
        Ok(b.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}
impl Pack for Zst {
    fn end(self: Box<Self>) -> io::Result<Out> {
        let Zst(to, made) = *self;
        drop(to);
        made.join().map_err(|_| io::Error::other("zstd"))?
    }
}
struct Given(Receiver<Vec<u8>>, Vec<u8>, usize);
impl Read for Given {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        while self.2 == self.1.len() {
            match self.0.recv() {
                Ok(v) => (self.1, self.2) = (v, 0),
                Err(_) => return Ok(0),
            }
        }
        let n = b.len().min(self.1.len() - self.2);
        b[..n].copy_from_slice(&self.1[self.2..self.2 + n]);
        self.2 += n;
        Ok(n)
    }
}
/// It knows no errors, so they are kept for later
struct Careful(Out, Option<io::Error>);
impl Write for Careful {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        if self.1.is_none() {
            self.1 = self.0.write_all(b).err()
        }
        Ok(b.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn press(press: Press, into: Out) -> io::Result<Box<dyn Pack>> {
    Ok(match press {
        Press::None => Box::new(into),
        Press::Gz => Box::new(flate2::write::GzEncoder::new(into, flate2::Compression::new(6))),
        Press::Bz2 => Box::new(bzip2::write::BzEncoder::new(into, bzip2::Compression::best())),
        Press::Xz => Box::new(lzma_rust2::XzWriter::new(into, lzma_rust2::XzOptions::with_preset(6))?),
        Press::Lzma => Box::new(lzma_rust2::LzmaWriter::new_use_header(into, &lzma_rust2::LzmaOptions::with_preset(6), None)?),
        Press::Lz => Box::new(lzma_rust2::LzipWriter::new(into, lzma_rust2::LzipOptions::with_preset(6))),
        Press::Zst => {
            let (to, from) = sync_channel(16);
            let made = std::thread::spawn(move || {
                let mut c = ruzstd::encoding::FrameCompressor::new(ruzstd::encoding::CompressionLevel::Fastest);
                c.set_source(Given(from, Vec::new(), 0));
                c.set_drain(Careful(into, None));
                c.compress();
                let Careful(out, bad) = c.take_drain().unwrap();
                bad.map_or(Ok(out), Err)
            });
            // small pieces would cost more than they weigh
            Box::new(Wide(BufWriter::with_capacity(1 << 17, Zst(to, made))))
        }
    })
}
struct Wide(BufWriter<Zst>);
impl Write for Wide {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        self.0.write(b)
    }
    fn flush(&mut self) -> io::Result<()> {
        self.0.flush()
    }
}
impl Pack for Wide {
    fn end(self: Box<Self>) -> io::Result<Out> {
        Box::new(self.0.into_inner().map_err(|e| e.into_error())?).end()
    }
}

/// What a new archive of this name is to be
fn by_name(name: &str) -> Option<Kind> {
    let n = name.to_lowercase();
    for (press, ends) in [
        (Press::None, &[".tar"][..]),
        (Press::Gz, &[".tar.gz", ".tgz"]),
        (Press::Bz2, &[".tar.bz2", ".tbz2", ".tbz"]),
        (Press::Xz, &[".tar.xz", ".txz"]),
        (Press::Lzma, &[".tar.lzma", ".tlz"]),
        (Press::Lz, &[".tar.lz"]),
        (Press::Zst, &[".tar.zst", ".tzst"]),
    ] {
        if ends.iter().any(|e| n.ends_with(e)) {
            return Some(Kind::Tar(press));
        }
    }
    for (kind, end) in [
        (Kind::Zip, ".zip"),
        (Kind::Seven, ".7z"),
        (Kind::One(Press::Gz), ".gz"),
        (Kind::One(Press::Bz2), ".bz2"),
        (Kind::One(Press::Xz), ".xz"),
        (Kind::One(Press::Lzma), ".lzma"),
        (Kind::One(Press::Lz), ".lz"),
        (Kind::One(Press::Zst), ".zst"),
    ] {
        if n.ends_with(end) {
            return Some(kind);
        }
    }
    None
}

fn by_contents(file: &Path) -> Res<Kind> {
    let mut b = Vec::new();
    File::open(file)?.take(512).read_to_end(&mut b)?;
    let name = file.file_name().unwrap_or_default().to_string_lossy();
    let press = match &b[..] {
        [b'P', b'K', 3 | 5 | 7, ..] => return Ok(Kind::Zip),
        [b'7', b'z', 0xBC, 0xAF, 0x27, 0x1C, ..] => return Ok(Kind::Seven),
        [0x1F, 0x8B, ..] => Press::Gz,
        [b'B', b'Z', b'h', b'1'..=b'9', ..] => Press::Bz2,
        [0xFD, b'7', b'z', b'X', b'Z', 0, ..] => Press::Xz,
        [b'L', b'Z', b'I', b'P', ..] => Press::Lz,
        [0x28, 0xB5, 0x2F, 0xFD, ..] | [0x50..=0x5F, 0x2A, 0x4D, 0x18, ..] => Press::Zst,
        _ if tar::is_header(&b) => Press::None,
        // something before it, as in a program that unpacks itself
        _ => match by_name(&name) {
            Some(Kind::Zip) => return Ok(Kind::Zip),
            // an empty one is zeros
            Some(Kind::Tar(Press::None)) if b.iter().all(|&c| c == 0) => Press::None,
            Some(Kind::Tar(Press::Lzma) | Kind::One(Press::Lzma)) => Press::Lzma,
            _ => return no("format", ""),
        },
    };
    if press == Press::None {
        return Ok(Kind::Tar(press));
    }
    // what is inside?
    let mut b = Vec::new();
    unpress(press, Counted(File::open(file)?))?.take(512).read_to_end(&mut b)?;
    let empty = b.len() == 512 && b.iter().all(|&c| c == 0) && matches!(by_name(&name), Some(Kind::Tar(_)));
    Ok(if tar::is_header(&b) || empty { Kind::Tar(press) } else { Kind::One(press) })
}

/// The name of the file in a compressed one
fn one_name(file: &Path) -> String {
    let name = file.file_name().unwrap_or_default().to_string_lossy();
    match name.rsplit_once('.') {
        Some((stem, _)) if !stem.is_empty() => stem.into(),
        _ => format!("{name}.out"),
    }
}

/// A file that goes away again, unless it is kept
struct Temp(PathBuf);
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// The new file takes the place of the old one. On Windows a virus scanner or an indexer may be
/// reading the old one just then, which is over in a moment.
fn take_place(new: &Path, old: &Path) -> Res<()> {
    let mut tries = 0;
    loop {
        match fs::rename(new, old) {
            Err(e) if cfg!(windows) && tries < 40 && matches!(e.raw_os_error(), Some(5 | 32 | 33)) => {
                tries += 1;
                step(0)?;
                std::thread::sleep(std::time::Duration::from_millis(50));
            }
            done => return Ok(done?),
        }
    }
}

/// What comes new into an archive
struct New {
    path: String,
    from: PathBuf,
    kind: u8,
    size: u64,
    time: Option<i64>,
    mode: u32,
    link: String,
}

#[derive(Default)]
struct Plan {
    drop: HashSet<usize>,
    names: HashMap<usize, String>,
    add: Vec<New>,
}

/// Reads a file when it is its turn, and exactly as much as was said
struct Lazy {
    path: PathBuf,
    name: String,
    file: Option<File>,
    left: u64,
}
impl Lazy {
    fn new(n: &New) -> Lazy {
        Lazy { path: n.from.clone(), name: n.path.clone(), file: None, left: n.size }
    }
}
impl Read for Lazy {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        if self.left == 0 || b.is_empty() {
            return Ok(0);
        }
        let f = match &mut self.file {
            Some(f) => f,
            None => {
                begin_file(&self.name);
                self.file.insert(File::open(&self.path)?)
            }
        };
        let most = b.len().min(self.left.min(1 << 30) as usize);
        let n = f.read(&mut b[..most])?;
        if n == 0 {
            // someone else has made it shorter
            return Err(io::Error::other(format!("{} has changed", self.path.display())));
        }
        self.left -= n as u64;
        step(n as u64)?;
        Ok(n)
    }
}

/// What another thread takes out of a 7z, one file after the other
type Pieces = Arc<Mutex<Receiver<Option<Vec<u8>>>>>;
struct Piece(Pieces, Vec<u8>, usize, bool);
impl Read for Piece {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        while self.2 == self.1.len() {
            if self.3 {
                return Ok(0);
            }
            match self.0.lock().unwrap().recv() {
                Ok(Some(v)) => (self.1, self.2) = (v, 0),
                Ok(None) => self.3 = true,
                Err(_) => return Err(io::ErrorKind::InvalidData.into()),
            }
        }
        let n = b.len().min(self.1.len() - self.2);
        b[..n].copy_from_slice(&self.1[self.2..self.2 + n]);
        self.2 += n;
        Ok(n)
    }
}

fn stamp(file: &Path) -> Res<(u64, Option<std::time::SystemTime>)> {
    let m = file.metadata()?;
    Ok((m.len(), m.modified().ok()))
}

fn zip_time(z: &zip::read::ZipFile<'_, BufReader<File>>) -> Option<i64> {
    for f in z.extra_data_fields() {
        if let zip::extra_fields::ExtraField::ExtendedTimestamp(t) = f
            && let Some(t) = t.mod_time()
        {
            return Some(t as i64);
        }
    }
    let t = z.last_modified()?;
    Local.with_ymd_and_hms(t.year() as i32, t.month() as u32, t.day() as u32, t.hour() as u32, t.minute() as u32, t.second() as u32).earliest().map(|t| t.timestamp())
}

fn nt_time(t: seven::NtTime) -> Option<i64> {
    let t: std::time::SystemTime = t.into();
    seconds(Ok(t))
}

fn threads() -> u32 {
    std::thread::available_parallelism().map_or(1, |n| n.get()).min(4) as u32
}

impl Archive {
    fn new(file: PathBuf, kind: Kind, password: Option<String>) -> Archive {
        Archive { file, kind, entries: Vec::new(), stamp: (0, None), password, hidden: false, checked: false, damaged: false, comment: Vec::new() }
    }

    pub fn open(file: &Path, password: Option<String>) -> Res<Archive> {
        // a link stays one when what it leads to is changed
        let file = file.canonicalize()?;
        let kind = by_contents(&file)?;
        let mut a = Archive::new(file, kind, password);
        a.read()?;
        Ok(a)
    }

    /// Reads it again when somebody has changed it
    pub fn fresh(&mut self) -> Res<()> {
        if stamp(&self.file)? != self.stamp {
            self.kind = by_contents(&self.file)?;
            self.read()?
        }
        Ok(())
    }

    fn name(&self) -> String {
        self.file.file_name().unwrap_or_default().to_string_lossy().into_owned()
    }

    fn ask_password(&mut self) -> Res<()> {
        self.password = Some(ask(if self.password.is_some() { "wrong" } else { "password" }, &self.name())?);
        Ok(())
    }

    fn key(&self) -> seven::Password {
        self.password.as_deref().map_or_else(seven::Password::empty, seven::Password::from)
    }

    fn seven(&self) -> Res<seven::Archive> {
        Ok(seven::Archive::open_with_password(&self.file, &self.key())?)
    }

    fn zip(&self) -> Res<zip::ZipArchive<BufReader<File>>> {
        Ok(zip::ZipArchive::new(BufReader::new(File::open(&self.file)?))?)
    }

    fn read(&mut self) -> Res<()> {
        self.stamp = stamp(&self.file)?;
        self.checked = false;
        self.damaged = false;
        let mut all = Vec::new();
        match self.kind {
            Kind::Zip => {
                let mut z = self.zip()?;
                self.comment = decode(z.comment()).into_bytes();
                // some that are made on Windows have the slashes of Windows
                let back = !z.file_names_raw().any(|n| n.contains(&b'/'));
                for i in 0..z.len() {
                    step(0)?;
                    let e = z.by_index_raw(i)?;
                    let mut name = match e.name() {
                        // the one it is written in as well, in an extra field
                        Ok(n) if n.as_bytes() != e.name_raw() && std::str::from_utf8(e.name_raw()).is_err() && e.extra_data_fields().any(|f| matches!(f, zip::extra_fields::ExtraField::UnicodePath(..))) => n.into_owned(),
                        _ => decode(e.name_raw()),
                    };
                    if back {
                        name = name.replace('\\', "/")
                    }
                    let kind = if e.is_symlink() { b'l' } else if e.is_dir() || name.ends_with('/') { b'd' } else { b'f' };
                    let mut entry = Entry { path: tidy(&name), kind, size: e.size(), time: zip_time(&e), mode: e.unix_mode().unwrap_or(0) & 0o7777, link: String::new(), locked: e.encrypted(), old: false };
                    if kind == b'l' && !entry.locked && entry.size < 1 << 16 {
                        drop(e);
                        let mut v = Vec::new();
                        z.by_index(i)?.read_to_end(&mut v)?;
                        entry.link = decode(&v)
                    }
                    all.push(entry)
                }
            }
            Kind::Seven => {
                let first = seven::Archive::open(&self.file);
                self.hidden = matches!(first, Err(seven::Error::PasswordRequired));
                let a = if self.hidden {
                    if self.password.is_none() {
                        self.ask_password()?
                    }
                    loop {
                        // what a wrong password makes of the names is an error of any kind
                        match self.seven() {
                            Ok(a) => break a,
                            Err(_) => self.ask_password()?,
                        }
                    }
                } else {
                    first?
                };
                for (i, e) in a.files.iter().enumerate() {
                    let high = e.windows_attributes >> 16;
                    let mode = if e.has_windows_attributes && e.windows_attributes & 0x8000 != 0 { high } else { 0 };
                    let kind = if e.is_directory { b'd' } else if mode & 0o170000 == 0o120000 { b'l' } else { b'f' };
                    let time = e.has_last_modified_date.then(|| nt_time(e.last_modified_date)).flatten();
                    all.push(Entry { path: tidy(&e.name), kind, size: e.size, time, mode: mode & 0o7777, link: String::new(), locked: a.is_file_encrypted(i), old: false })
                }
            }
            Kind::Tar(press) => {
                begin(self.stamp.0, 0);
                let r = tar::walk(&mut *unpress(press, Counted(File::open(&self.file)?))?, &mut |i, _| {
                    all.push(Entry {
                        path: tidy(&decode(&i.path)),
                        kind: i.kind,
                        size: i.size,
                        time: Some(i.time),
                        mode: i.mode,
                        link: if i.kind == b'h' { tidy(&decode(&i.link)) } else { decode(&i.link) },
                        locked: false,
                        old: false,
                    });
                    Ok(true)
                });
                match r {
                    Err(e) if e.code == "damaged" && !all.is_empty() => self.damaged = true,
                    r => r?,
                }
            }
            Kind::One(press) => {
                begin(self.stamp.0, 1);
                let size = pour(&mut *unpress(press, Counted(File::open(&self.file)?))?, &mut io::sink(), false)?;
                let time = seconds(self.stamp.1.ok_or(io::Error::other("")));
                all.push(Entry { path: one_name(&self.file), kind: b'f', size, time, mode: 0, link: String::new(), locked: false, old: false })
            }
        }
        let mut last = HashMap::new();
        for i in 0..all.len() {
            // "./" is the archive itself
            if all[i].path.is_empty() {
                all[i].old = true
            } else if let Some(j) = last.insert(all[i].path.clone(), i) {
                all[j].old = true
            }
        }
        self.entries = all;
        Ok(())
    }

    fn writable(&self) -> bool {
        !matches!(self.kind, Kind::One(_)) && !self.damaged && self.file.metadata().is_ok_and(|m| !m.permissions().readonly())
    }

    /// FORMAT CHANGEABLE FILES FOLDERS BYTES PACKED LOCKED DAMAGED COMMENT
    pub fn about(&self) -> Vec<u8> {
        let live = || self.entries.iter().filter(|e| !e.old);
        let press = |p| match p {
            Press::None => "",
            Press::Gz => "gz",
            Press::Bz2 => "bz2",
            Press::Xz => "xz",
            Press::Lzma => "lzma",
            Press::Lz => "lz",
            Press::Zst => "zst",
        };
        let format = match self.kind {
            Kind::Zip => "zip".into(),
            Kind::Seven => "7z".into(),
            Kind::Tar(Press::None) => "tar".into(),
            Kind::Tar(p) => format!("tar.{}", press(p)),
            Kind::One(p) => press(p).to_string(),
        };
        let mut out = format!(
            "{format}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t",
            self.writable() as u8,
            live().filter(|e| e.kind != b'd').count(),
            live().filter(|e| e.kind == b'd').count(),
            live().map(|e| e.size).sum::<u64>(),
            self.stamp.0,
            live().any(|e| e.locked) as u8,
            self.damaged as u8
        )
        .into_bytes();
        pack(&mut out, &self.comment);
        out
    }

    /// Is this a folder, also when nothing in the archive says so but the names in it?
    fn is_dir(&self, path: &str) -> bool {
        path.is_empty() || self.entries.iter().any(|e| !e.old && (e.path == path && e.kind == b'd' || under(&e.path, path)))
    }

    /// Where a link in an archive leads, when that is in it
    fn target(&self, e: &Entry) -> Option<String> {
        if e.link.starts_with('/') {
            return None;
        }
        let mut at: Vec<_> = e.path.split('/').collect();
        at.pop();
        for n in e.link.split('/') {
            match n {
                "" | "." => {}
                ".." => {
                    at.pop()?;
                }
                n => at.push(n),
            }
        }
        Some(at.join("/"))
    }

    pub fn list(&self, dir: &str) -> Res<Vec<u8>> {
        let dir = tidy(dir);
        if !self.is_dir(&dir) {
            return no("missing", dir);
        }
        let mut all: BTreeMap<&str, Row> = BTreeMap::new();
        for e in self.entries.iter().filter(|e| !e.old) {
            let Some(rest) = below(&e.path, &dir) else { continue };
            let (name, deeper) = rest.split_once('/').map_or((rest, false), |(n, _)| (n, true));
            let row = all.entry(name).or_insert_with(|| Row { kind: b'd', size: 0, time: None, mode: 0, name: name.into(), link: Vec::new() });
            if deeper {
                row.size += e.size;
                continue;
            }
            row.time = e.time;
            row.mode = e.mode;
            match e.kind {
                b'd' => {}
                b'h' => {
                    row.kind = b'f';
                    row.size = self.entries.iter().find(|t| !t.old && t.path == e.link).map_or(0, |t| t.size)
                }
                b'l' => {
                    row.kind = if !e.link.is_empty() && self.target(e).is_some_and(|t| self.is_dir(&t)) { b'L' } else { b'l' };
                    row.size = e.size;
                    row.link = e.link.clone().into_bytes()
                }
                k => {
                    row.kind = k;
                    row.size = e.size
                }
            }
        }
        Ok(rows(all.into_values()))
    }

    /// The password, when one of these needs it, and that it is the right one
    fn unlock(&mut self, wanted: &dyn Fn(usize) -> bool) -> Res<()> {
        if self.checked {
            return Ok(());
        }
        let Some(i) = (0..self.entries.len()).filter(|&i| self.entries[i].locked && self.entries[i].size > 0 && wanted(i)).min_by_key(|&i| self.entries[i].size) else { return Ok(()) };
        if self.password.is_none() {
            self.ask_password()?
        }
        if self.kind == Kind::Seven {
            // files lie one behind the other in a block, so the one that is reached first is tried
            let a = self.seven()?;
            let (mut far, mut best) = (HashMap::new(), (u64::MAX, i));
            for k in (0..self.entries.len()).filter(|&k| self.entries[k].locked) {
                let sum: &mut u64 = far.entry(a.stream_map.file_block_index[k]).or_default();
                *sum += self.entries[k].size;
                if wanted(k) && *sum < best.0 && self.entries[k].size > 0 {
                    best = (*sum, k)
                }
            }
            while let Err(e) = self.walk(&|k| k == best.1, &mut |_, r| {
                pour(r, &mut io::sink(), false)?;
                Ok(())
            }) {
                if !["damaged", "password", "failed"].contains(&e.code) {
                    return Err(e);
                }
                self.ask_password()?
            }
            self.checked = true;
            return Ok(());
        }
        loop {
            let good = match self.zip()?.by_index_decrypt(i, self.password.as_deref().unwrap_or("").as_bytes()) {
                Err(zip::result::ZipError::InvalidPassword) => false,
                Err(e) => return Err(e.into()),
                // the old way of locking lets one wrong password in 256 pass until the sum at the end
                Ok(mut e) if e.size() < 1 << 24 => pour(&mut e, &mut io::sink(), false).is_ok(),
                Ok(_) => true,
            };
            step(0)?;
            if good {
                break;
            }
            self.ask_password()?
        }
        self.checked = true;
        Ok(())
    }

    /// Gives the contents of what is wanted, in the order they are in
    fn walk(&self, wanted: &dyn Fn(usize) -> bool, each: &mut dyn FnMut(usize, &mut dyn Read) -> Res<()>) -> Res<()> {
        match self.kind {
            Kind::Zip => {
                let mut z = self.zip()?;
                for i in (0..self.entries.len()).filter(|&i| wanted(i)) {
                    match &self.password {
                        Some(p) if self.entries[i].locked => each(i, &mut z.by_index_decrypt(i, p.as_bytes())?)?,
                        _ => each(i, &mut z.by_index(i)?)?,
                    }
                }
            }
            Kind::Seven => {
                let pass = self.key();
                let a = self.seven()?;
                let mut f = File::open(&self.file)?;
                let has = |i: usize| a.stream_map.file_block_index.get(i).copied().flatten().filter(|_| a.files[i].has_stream);
                for i in (0..a.files.len()).filter(|&i| wanted(i) && has(i).is_none()) {
                    each(i, &mut io::empty())?
                }
                for b in 0..a.blocks.len() {
                    let mut left = (0..a.files.len()).filter(|&i| wanted(i) && has(i) == Some(b)).count();
                    if left == 0 {
                        continue;
                    }
                    let mut bad = None;
                    let base = a.files.as_ptr() as usize;
                    let r = seven::BlockDecoder::new(threads(), b, &a, &pass, &mut f).for_each_entries(&mut |e, r| {
                        let i = (std::ptr::from_ref(e) as usize - base) / size_of::<seven::ArchiveEntry>();
                        if e.has_stream {
                            if wanted(i) {
                                left -= 1;
                                if let Err(n) = each(i, r) {
                                    bad = Some(n);
                                    return Err(seven::Error::Other("each".into()));
                                }
                            }
                            if left > 0 {
                                pour(r, &mut io::sink(), false)?;
                            }
                        }
                        Ok(left > 0)
                    });
                    if let Some(n) = bad {
                        return Err(n);
                    }
                    r?;
                }
            }
            Kind::Tar(press) => {
                let mut i = 0;
                let last = (0..self.entries.len()).rev().find(|&i| wanted(i));
                tar::walk(&mut *unpress(press, Counted(File::open(&self.file)?))?, &mut |_, r| {
                    if wanted(i) {
                        each(i, r)?
                    }
                    i += 1;
                    Ok(Some(i - 1) != last)
                })?
            }
            Kind::One(press) => {
                if wanted(0) {
                    each(0, &mut *unpress(press, Counted(File::open(&self.file)?))?)?
                }
            }
        }
        Ok(())
    }

    /// What a walk through these is measured in
    fn measure(&self, wanted: &dyn Fn(usize) -> bool) -> (u64, u64, bool) {
        let of = || (0..self.entries.len()).filter(|&i| wanted(i));
        match self.kind {
            Kind::Zip | Kind::Seven => (of().map(|i| self.entries[i].size).sum(), of().count() as u64, true),
            _ => (self.stamp.0, of().count() as u64, false),
        }
    }

    /// Puts the files and folders with these names in `dir` into the folder `to`, which is there and empty
    pub fn get(&mut self, to: &Path, dir: &str, names: &[Vec<u8>]) -> Res<Vec<u8>> {
        let dir = tidy(dir);
        let mut notes = Notes::default();
        let mut wanted: HashMap<usize, Vec<PathBuf>> = HashMap::new();
        let mut links = Vec::new();
        let mut dirs: Vec<(PathBuf, Option<i64>, u32)> = Vec::new();
        let find: HashMap<&str, usize> = self.entries.iter().enumerate().filter(|(_, e)| !e.old).map(|(i, e)| (&*e.path, i)).collect();
        for name in names {
            let name = String::from_utf8_lossy(name).into_owned();
            let top = join(&dir, &name);
            if !find.contains_key(&*top) && !self.is_dir(&top) {
                return no("missing", name);
            }
            for (i, e) in self.entries.iter().enumerate() {
                if e.old || e.path != top && !under(&e.path, &top) {
                    continue;
                }
                let mut at = to.to_path_buf();
                at.extend(below(&e.path, &dir).unwrap_or(&e.path).split('/').map(safe_name));
                match e.kind {
                    b'd' => dirs.push((at, e.time, e.mode)),
                    b'f' => wanted.entry(i).or_default().push(at),
                    b'h' => match find.get(&*e.link) {
                        Some(&t) if self.entries[t].kind == b'f' => wanted.entry(t).or_default().push(at),
                        _ => notes.add("link", e.path.as_bytes(), &e.link),
                    },
                    b'l' if self.kind == Kind::Seven || e.locked => links.push((i, at)),
                    // Windows lets few make links, so it gets what they lead to
                    b'l' if cfg!(windows) => match self.target(e).and_then(|t| find.get(&*t)) {
                        Some(&t) if self.entries[t].kind == b'f' => wanted.entry(t).or_default().push(at),
                        _ => notes.add("link", e.path.as_bytes(), &e.link),
                    },
                    b'l' => links.push((i, at)),
                    _ => notes.add("special", e.path.as_bytes(), ""),
                }
            }
            if !find.contains_key(&*top) {
                dirs.push((to.join(safe_name(&name)), None, 0))
            }
        }
        drop(find);
        // the contents of these say where they lead
        let read: HashSet<usize> = links.iter().map(|l| l.0).filter(|&i| self.entries[i].link.is_empty()).collect();
        self.unlock(&|i| wanted.contains_key(&i) || read.contains(&i))?;
        let mut found = HashMap::new();
        if !read.is_empty() {
            self.walk(&|i| read.contains(&i), &mut |i, r| {
                let mut v = Vec::new();
                r.take(1 << 16).read_to_end(&mut v)?;
                found.insert(i, String::from_utf8_lossy(&v).into_owned());
                Ok(())
            })?
        }
        for d in &dirs {
            fs::create_dir_all(&d.0)?
        }
        let (total, files, count) = self.measure(&|i| wanted.contains_key(&i));
        begin(total, files);
        self.walk(&|i| wanted.contains_key(&i), &mut |i, r| {
            let e = &self.entries[i];
            begin_file(&e.path);
            let mut first: Option<PathBuf> = None;
            for p in &wanted[&i] {
                fs::create_dir_all(p.parent().unwrap_or(to))?;
                // two names that are one here
                let p = free_name(p.clone());
                let mut f = OpenOptions::new().write(true).create_new(true).open(&p)?;
                match &first {
                    None => {
                        let n = pour(r, &mut f, count)?;
                        if n != e.size {
                            return no("damaged", &e.path);
                        }
                    }
                    Some(q) => {
                        pour(&mut File::open(q)?, &mut f, false)?;
                    }
                }
                drop(f);
                dress(&p, e.time, e.mode);
                first = first.or(Some(p))
            }
            Ok(())
        })?;
        for (i, at) in links {
            let e = &self.entries[i];
            let link = found.get(&i).unwrap_or(&e.link);
            if !(cfg!(unix) && inside(&at, to, link) && make_link(link, &at, to)) {
                notes.add("link", e.path.as_bytes(), link)
            }
        }
        // the deepest first, since what is put into one changes its time
        dirs.sort_by_key(|d| std::cmp::Reverse(d.0.components().count()));
        for (p, time, mode) in dirs {
            // a folder nobody may write into could not be moved from here
            dress(&p, time, if mode == 0 { 0 } else { mode | 0o700 })
        }
        Ok(notes.done())
    }

    /// Reads all of it, which finds what is damaged
    pub fn test(&mut self) -> Res<Vec<u8>> {
        let files: Vec<bool> = self.entries.iter().map(|e| e.kind == b'f').collect();
        let wanted = |i: usize| files[i];
        self.unlock(&wanted)?;
        let (total, n, count) = self.measure(&wanted);
        begin(total, n);
        if let Kind::Tar(press) = self.kind {
            // to the very end, where the sum is
            pour(&mut *unpress(press, Counted(File::open(&self.file)?))?, &mut io::sink(), false)?;
            return if self.damaged { no("damaged", self.name()) } else { Ok(n.to_string().into_bytes()) };
        }
        let mut at = String::new();
        let r = self.walk(&wanted, &mut |i, r| {
            at = self.entries[i].path.clone();
            begin_file(&at);
            if pour(r, &mut io::sink(), count)? != self.entries[i].size { no("damaged", "") } else { Ok(()) }
        });
        match r {
            Err(e) if e.code != "full" => no(e.code, format!("{at}: {}", e.text)),
            Err(e) => Err(e),
            Ok(()) => Ok(n.to_string().into_bytes()),
        }
    }

    /// What is to come into the archive of these files
    fn collect(&self, dir: &str, names: Vec<(PathBuf, Vec<u8>)>, notes: &mut Notes) -> Res<Vec<New>> {
        let mut all = Vec::new();
        let mut todo: Vec<(PathBuf, String)> = names.into_iter().rev().map(|(p, n)| (p, join(dir, &String::from_utf8_lossy(&n)))).collect();
        let own = self.file.canonicalize().ok();
        while let Some((p, path)) = todo.pop() {
            step(0)?;
            let mut m = p.symlink_metadata()?;
            let mut link = String::new();
            if m.is_symlink() {
                if cfg!(windows) {
                    match p.metadata() {
                        Ok(t) if t.is_file() => m = t,
                        _ => {
                            notes.add("link", &bytes(p.as_os_str()), "");
                            continue;
                        }
                    }
                } else {
                    link = p.read_link()?.to_string_lossy().into_owned()
                }
            }
            #[cfg(unix)]
            let mode = std::os::unix::fs::PermissionsExt::mode(&m.permissions()) & 0o7777;
            #[cfg(not(unix))]
            let mode = if m.is_dir() { 0o755 } else { 0o644 };
            let time = seconds(m.modified());
            let kind = if m.is_dir() { b'd' } else if m.is_symlink() { b'l' } else if m.is_file() { b'f' } else { b'o' };
            if kind == b'o' {
                notes.add("special", &bytes(p.as_os_str()), "");
                continue;
            }
            if kind == b'f' {
                // not into itself
                if own.is_some() && p.canonicalize().ok() == own {
                    notes.add("itself", &bytes(p.as_os_str()), "");
                    continue;
                }
                if let Err(e) = File::open(&p) {
                    notes.add("denied", &bytes(p.as_os_str()), &e.to_string());
                    continue;
                }
            }
            if kind == b'd' {
                let mut in_it = Vec::new();
                match fs::read_dir(&p) {
                    Ok(d) => {
                        for e in d {
                            let e = e?;
                            in_it.push((e.path(), format!("{path}/{}", e.file_name().to_string_lossy())))
                        }
                    }
                    Err(e) => {
                        notes.add("denied", &bytes(p.as_os_str()), &e.to_string());
                        continue;
                    }
                }
                in_it.sort_by(|a, b| b.1.cmp(&a.1));
                todo.extend(in_it)
            }
            let size = match kind {
                b'f' => m.len(),
                b'l' => link.len() as u64,
                _ => 0,
            };
            all.push(New { path, from: p, kind, size, time, mode, link })
        }
        Ok(all)
    }

    /// Takes these files and folders into `dir`, under the names beside them
    pub fn put(&mut self, skip: bool, dir: &str, names: Vec<(PathBuf, Vec<u8>)>) -> Res<Vec<u8>> {
        let dir = tidy(dir);
        self.may()?;
        // among files with a password the new ones get it too
        let locked = |k: &Entry| k.locked || k.kind != b'f' || k.size == 0;
        if self.entries.iter().any(|e| e.locked) && self.entries.iter().all(locked) {
            self.unlock(&|_| true)?
        }
        let mut notes = Notes::default();
        let mut plan = Plan { add: self.collect(&dir, names, &mut notes)?, ..Default::default() };
        let mut here: HashMap<&str, Vec<usize>> = HashMap::new();
        for (i, e) in self.entries.iter().enumerate() {
            here.entry(&e.path).or_default().push(i)
        }
        let mut left = Vec::new();
        for n in plan.add {
            let same = here.get(&*n.path);
            // folders become one
            if n.kind == b'd' && self.is_dir(&n.path) {
                continue;
            }
            if n.kind != b'd' && self.is_dir(&n.path) || self.is_below_file(&n.path) || n.kind == b'd' && same.is_some() {
                return no("kind", n.path);
            }
            if let Some(same) = same {
                if skip {
                    notes.add("there", n.path.as_bytes(), "");
                    continue;
                }
                plan.drop.extend(same)
            }
            left.push(n)
        }
        plan.add = left;
        if plan.add.iter().any(|n| n.kind == b'f') {
            // what comes into a locked archive is locked as well
            if self.entries.iter().any(|e| e.locked) {
                self.unlock(&|_| true)?
            }
        }
        if !plan.add.is_empty() {
            self.rewrite(plan)?
        }
        Ok(notes.done())
    }

    fn is_below_file(&self, path: &str) -> bool {
        self.entries.iter().any(|e| !e.old && e.kind != b'd' && under(path, &e.path))
    }

    fn may(&self) -> Res<()> {
        if self.writable() { Ok(()) } else { no("readonly", self.name()) }
    }

    pub fn delete(&mut self, paths: &[Vec<u8>]) -> Res<Vec<u8>> {
        self.may()?;
        // what lies in one block with it is packed again
        if self.kind == Kind::Seven {
            self.unlock(&|_| true)?
        }
        let mut plan = Plan::default();
        for p in paths {
            let p = tidy(&String::from_utf8_lossy(p));
            let n = plan.drop.len();
            plan.drop.extend(self.entries.iter().enumerate().filter(|(_, e)| e.path == p || under(&e.path, &p)).map(|(i, _)| i));
            if p.is_empty() || plan.drop.len() == n {
                return no("missing", p);
            }
        }
        // a folder that nothing but its files spoke of stays when it is empty
        let mut keep: Vec<String> = Vec::new();
        for p in paths {
            let p = tidy(&String::from_utf8_lossy(p));
            if let Some((up, _)) = p.rsplit_once('/')
                && !keep.iter().any(|k| k == up)
                && !self.entries.iter().enumerate().any(|(i, e)| !e.old && !plan.drop.contains(&i) && (e.path == up || under(&e.path, up)))
                && !paths.iter().any(|q| under(up, &tidy(&String::from_utf8_lossy(q))) || q == up.as_bytes())
            {
                keep.push(up.into())
            }
        }
        plan.add = keep.into_iter().map(folder).collect();
        self.rewrite(plan)?;
        Ok(Vec::new())
    }

    /// The old path and the new one, and again
    pub fn rename(&mut self, pairs: &[Vec<u8>]) -> Res<Vec<u8>> {
        self.may()?;
        let pairs: Vec<_> = pairs.chunks_exact(2).map(|p| [&p[0], &p[1]].map(|p| tidy(&String::from_utf8_lossy(p)))).filter(|[a, b]| a != b).collect();
        let mut names = HashMap::new();
        for [from, to] in &pairs {
            if to.is_empty() || from.is_empty() || !self.is_dir(from) && !self.entries.iter().any(|e| e.path == *from) {
                return no("missing", from);
            }
            if under(to, from) || self.is_below_file(to) {
                return no("kind", to);
            }
            for (i, e) in self.entries.iter().enumerate().filter(|(_, e)| e.path == *from || under(&e.path, from)) {
                names.insert(i, format!("{to}{}", &e.path[from.len()..]));
            }
        }
        // two of them may change places, so only the end of it counts
        for (n, [_, to]) in pairs.iter().enumerate() {
            let there = |p: &str| p == to || under(p, to);
            if pairs[..n].iter().any(|p| p[1] == *to) || self.entries.iter().enumerate().any(|(i, e)| !e.old && !names.contains_key(&i) && there(&e.path)) {
                return no("exists", to);
            }
        }
        if !names.is_empty() {
            self.rewrite(Plan { names, ..Default::default() })?
        }
        Ok(Vec::new())
    }

    pub fn mkdir(&mut self, path: &str) -> Res<Vec<u8>> {
        let path = tidy(path);
        self.may()?;
        if path.is_empty() || self.is_dir(&path) || self.entries.iter().any(|e| !e.old && e.path == path) {
            return no("exists", path);
        }
        if self.is_below_file(&path) {
            return no("kind", path);
        }
        self.rewrite(Plan { add: vec![folder(path)], ..Default::default() })?;
        Ok(Vec::new())
    }

    /// Makes a new archive. What it is to be, its name says.
    pub fn create(file: &Path, password: Option<String>, from: &Path, names: &[Vec<u8>]) -> Res<Vec<u8>> {
        let name = file.file_name().unwrap_or_default().to_string_lossy().into_owned();
        let Some(kind) = by_name(&name) else { return no("format", name) };
        if password.is_some() && kind != Kind::Zip && kind != Kind::Seven {
            return no("nolock", name);
        }
        let a = Archive::new(file.into(), kind, password);
        let mut notes = Notes::default();
        let add = a.collect("", names.iter().map(|n| (from.join(local(n)), n.clone())).collect(), &mut notes)?;
        if matches!(kind, Kind::One(_)) && (add.len() != 1 || add[0].kind != b'f') {
            return no("one", name);
        }
        a.write(Plan { add, ..Default::default() }, false)?;
        Ok(notes.done())
    }

    fn rewrite(&mut self, plan: Plan) -> Res<()> {
        // what is only a name of something that goes away
        if let Some(e) = self.entries.iter().enumerate().find(|(i, e)| {
            e.kind == b'h' && !plan.drop.contains(i) && self.entries.iter().enumerate().any(|(j, t)| t.path == e.link && !t.old && t.kind == b'f' && plan.drop.contains(&j)) && !plan.add.iter().any(|n| n.path == e.link)
        }) {
            return no("linked", &e.1.path);
        }
        self.write(plan, true)?;
        self.read()
    }

    fn write(&self, plan: Plan, change: bool) -> Res<()> {
        let mut temp = self.file.as_os_str().to_owned();
        temp.push(format!(".{}.dn-new", std::process::id()));
        let temp = Temp(temp.into());
        let out = BufWriter::with_capacity(1 << 17, OpenOptions::new().read(true).write(true).create_new(true).open(&temp.0)?);
        let old = if !change {
            0
        } else if let Kind::Tar(_) = self.kind {
            self.stamp.0
        } else {
            (0..self.entries.len()).filter(|i| !plan.drop.contains(i)).map(|i| self.entries[i].size).sum()
        };
        begin(old + plan.add.iter().filter(|n| n.kind == b'f').map(|n| n.size).sum::<u64>(), plan.add.iter().filter(|n| n.kind == b'f').count() as u64);
        let mut out = match self.kind {
            Kind::Zip => self.write_zip(out, plan, change)?,
            Kind::Seven => self.write_seven(out, plan, change)?,
            Kind::Tar(p) => self.write_tar(press(p, out)?, plan, change)?,
            Kind::One(p) => {
                let mut to = press(p, out)?;
                pour(&mut Lazy::new(&plan.add[0]), &mut to, false)?;
                to.end()?
            }
        };
        out.flush()?;
        let f = out.into_inner().map_err(|e| e.into_error())?;
        f.sync_all()?;
        drop(f);
        step(0)?;
        if change {
            // somebody else was at it in the meantime
            if stamp(&self.file)? != self.stamp {
                return no("changed", self.name());
            }
            let _ = fs::set_permissions(&temp.0, self.file.metadata()?.permissions());
        }
        take_place(&temp.0, &self.file)
    }

    fn write_zip(&self, out: Out, plan: Plan, change: bool) -> Res<Out> {
        let mut w = zip::ZipWriter::new(out);
        if change {
            let mut z = self.zip()?;
            w.set_raw_comment(z.comment().into())?;
            for (i, e) in self.entries.iter().enumerate() {
                if plan.drop.contains(&i) || e.old {
                    continue;
                }
                let name = plan.names.get(&i).unwrap_or(&e.path);
                let f = z.by_index_raw(i)?;
                w.raw_copy_file_rename(f, if e.kind == b'd' { format!("{name}/") } else { name.clone() })?;
                step(e.size)?
            }
        }
        const PRESSED: [&str; 26] = ["zip", "7z", "gz", "bz2", "xz", "zst", "rar", "jpg", "jpeg", "png", "gif", "webp", "mp3", "ogg", "opus", "flac", "m4a", "mp4", "mkv", "webm", "mov", "docx", "xlsx", "pptx", "odt", "jar"];
        for n in &plan.add {
            let ext = n.path.rsplit_once('.').map_or(String::new(), |e| e.1.to_lowercase());
            let mut o = zip::write::SimpleFileOptions::default()
                .compression_method(if n.kind != b'f' || PRESSED.contains(&&*ext) { zip::CompressionMethod::Stored } else { zip::CompressionMethod::Deflated })
                .unix_permissions(n.mode)
                .large_file(n.size >= 0xF000_0000);
            if let Some(t) = n.time.and_then(|t| Local.timestamp_opt(t, 0).single())
                && let Ok(d) = zip::DateTime::from_date_and_time(t.year() as u16, t.month() as u8, t.day() as u8, t.hour() as u8, t.minute() as u8, t.second().min(59) as u8)
            {
                o = o.last_modified_time(d)
            }
            if let (Some(p), true) = (&self.password, n.kind == b'f') {
                o = o.with_aes_encryption(zip::AesMode::Aes256, p)
            }
            let time = n.time.and_then(|t| t.try_into().ok());
            let o = o.with_extended_timestamp(time, None, None)?;
            match n.kind {
                b'd' => w.add_directory(format!("{}/", n.path), o)?,
                b'l' => w.add_symlink(&*n.path, &*n.link, o)?,
                _ => {
                    w.start_file(&*n.path, o)?;
                    pour(&mut Lazy::new(n), &mut w, false)?;
                }
            }
        }
        Ok(w.finish()?)
    }

    fn write_tar(&self, mut out: Box<dyn Pack>, plan: Plan, change: bool) -> Res<Out> {
        if change && let Kind::Tar(press) = self.kind {
            let moved: HashMap<&str, &str> = plan.names.iter().map(|(i, n)| (&*self.entries[*i].path, &**n)).collect();
            let mut i = 0;
            tar::walk(&mut *unpress(press, Counted(File::open(&self.file)?))?, &mut |t, r| {
                let e = &self.entries[i];
                i += 1;
                if plan.drop.contains(&(i - 1)) {
                    return Ok(true);
                }
                let link = (t.kind == b'h').then(|| moved.get(&*e.link)).flatten();
                match (plan.names.get(&(i - 1)), link) {
                    (None, None) => out.write_all(&t.raw)?,
                    (n, l) => {
                        let mut n = n.unwrap_or(&e.path).clone();
                        if t.kind == b'd' {
                            n.push('/')
                        }
                        out.write_all(&t.renamed(&n, l.unwrap_or(&&*e.link)))?
                    }
                }
                pour(r, &mut out, false)?;
                tar::pad(&mut out, t.size)?;
                Ok(true)
            })?
        }
        for n in &plan.add {
            let (kind, path) = match n.kind {
                b'd' => (b'5', format!("{}/", n.path)),
                b'l' => (b'2', n.path.clone()),
                _ => (b'0', n.path.clone()),
            };
            let size = if n.kind == b'f' { n.size } else { 0 };
            tar::put(&mut out, &path, kind, size, n.time.unwrap_or(0), n.mode, &n.link)?;
            if size > 0 {
                pour(&mut Lazy::new(n), &mut out, false)?;
                tar::pad(&mut out, size)?
            }
        }
        // two empty blocks, and as many more as GNU has
        out.write_all(&[0; 1024])?;
        Ok(out.end()?)
    }

    fn write_seven(&self, out: Out, plan: Plan, change: bool) -> Res<Out> {
        use seven::encoder_options::Lzma2Options;
        let mut w = seven::ArchiveWriter::new(out)?;
        let total: u64 = plan.add.iter().map(|n| n.size).sum();
        let lzma = if total > 32 << 20 { Lzma2Options::from_level_mt(5, threads(), 32 << 20) } else { Lzma2Options::from_level(5) };
        let mut how = vec![lzma.into()];
        if let Some(p) = &self.password
            && (!change || self.hidden || self.checked)
        {
            how.insert(0, seven::encoder_options::AesEncoderOptions::new(p.as_str().into()).into())
        }
        w.set_content_methods(how);
        w.set_encrypt_header(self.hidden);
        if change {
            let pass = self.key();
            let a = self.seven()?;
            let mut f = File::open(&self.file)?;
            let name = |i: usize| plan.names.get(&i).unwrap_or(&a.files[i].name).clone();
            let gone = |i: usize| plan.drop.contains(&i) || self.entries[i].old;
            let base = a.files.as_ptr() as usize;
            let index = |e: &seven::ArchiveEntry| (std::ptr::from_ref(e) as usize - base) / size_of::<seven::ArchiveEntry>();
            for (i, e) in a.files.iter().enumerate().filter(|(i, e)| !e.has_stream && !gone(*i)) {
                w.push_archive_entry(seven::ArchiveEntry { name: name(i), ..e.clone() }, None::<&[u8]>)?;
            }
            for b in 0..a.blocks.len() {
                let of: Vec<usize> = (0..a.files.len()).filter(|&i| a.files[i].has_stream && a.stream_map.file_block_index[i] == Some(b)).collect();
                let stay: Vec<usize> = of.iter().copied().filter(|&i| !gone(i)).collect();
                if stay.is_empty() {
                    continue;
                }
                let size = stay.iter().map(|&i| a.files[i].size).sum();
                if stay.len() == of.len() {
                    f.seek(SeekFrom::Start(0))?;
                    w.push_raw_block(&a, b, &mut f, |e| name(index(e)))?;
                    step(size)?;
                    continue;
                }
                // some of it goes, so the rest is compressed anew
                let (to, from) = sync_channel(8);
                let from = Arc::new(Mutex::new(from));
                let new = stay.iter().map(|&i| seven::ArchiveEntry { name: name(i), ..a.files[i].clone() }).collect();
                let read = stay.iter().map(|_| Piece(from.clone(), Vec::new(), 0, false).into()).collect();
                drop(from);
                std::thread::scope(|s| -> Res<()> {
                    let (a, pass, stay) = (&a, &pass, &stay);
                    let file = &self.file;
                    let made = s.spawn(move || -> Res<()> {
                        let mut f = File::open(file)?;
                        let mut left = stay.len();
                        seven::BlockDecoder::new(1, b, a, pass, &mut f).for_each_entries(&mut |e, r| {
                            if e.has_stream {
                                let keep = stay.contains(&((std::ptr::from_ref(e) as usize - base) / size_of::<seven::ArchiveEntry>()));
                                loop {
                                    let mut v = vec![0; 1 << 16];
                                    let n = r.read(&mut v)?;
                                    if n == 0 {
                                        break;
                                    }
                                    v.truncate(n);
                                    step(if keep { n as u64 } else { 0 })?;
                                    if keep && to.send(Some(v)).is_err() {
                                        return Ok(false);
                                    }
                                }
                                if keep {
                                    left -= 1;
                                    if to.send(None).is_err() {
                                        return Ok(false);
                                    }
                                }
                            }
                            Ok(left > 0)
                        })?;
                        Ok(())
                    });
                    let r = w.push_archive_entries(new, read).map(|_| ());
                    // the first thing that went wrong is what to tell
                    made.join().unwrap_or(no("damaged", ""))?;
                    Ok(r?)
                })?
            }
        }
        let (full, empty): (Vec<&New>, Vec<&New>) = plan.add.iter().partition(|n| n.size > 0);
        let entry = |n: &New| {
            let mut e = if n.kind == b'd' { seven::ArchiveEntry::new_directory(&n.path) } else { seven::ArchiveEntry::new_file(&n.path) };
            e.has_stream = n.size > 0;
            e.size = n.size;
            if let Some(t) = n.time.filter(|t| *t >= 0)
                && let Ok(t) = (std::time::UNIX_EPOCH + std::time::Duration::from_secs(t as u64)).try_into()
            {
                e.has_last_modified_date = true;
                e.last_modified_date = t
            }
            let (kind, dos) = match n.kind {
                b'd' => (0o040000, 0x10),
                b'l' => (0o120000, 0x20),
                _ => (0o100000, 0x20),
            };
            e.has_windows_attributes = true;
            e.windows_attributes = if cfg!(unix) { (kind | n.mode) << 16 | 0x8000 | dos } else { dos };
            e
        };
        for n in empty {
            w.push_archive_entry(entry(n), None::<&[u8]>)?;
        }
        if usize::BITS < 64 && full.iter().any(|n| n.size > u32::MAX as u64) {
            return no("big", "");
        }
        // together they get smaller, and in pieces one of them is found sooner
        let mut at = 0;
        while at < full.len() {
            let (mut end, mut size) = (at, 0);
            while end < full.len() && (end == at || size + full[end].size <= 64 << 20) {
                size += full[end].size;
                end += 1
            }
            let read = full[at..end].iter().map(|n| {
                    let r: Box<dyn Read> = if n.kind == b'l' { Box::new(io::Cursor::new(n.link.clone().into_bytes())) } else { Box::new(Lazy::new(n)) };
                    r.into()
                });
            let read = read.collect();
            w.push_archive_entries(full[at..end].iter().map(|n| entry(n)).collect(), read)?;
            at = end
        }
        Ok(w.finish()?)
    }
}

fn folder(path: String) -> New {
    New { path, from: PathBuf::new(), kind: b'd', size: 0, time: seconds(Ok(std::time::SystemTime::now())), mode: 0o755, link: String::new() }
}

fn under(path: &str, dir: &str) -> bool {
    path.len() > dir.len() && path.starts_with(dir) && path.as_bytes()[dir.len()] == b'/'
}

fn below<'a>(path: &'a str, dir: &str) -> Option<&'a str> {
    if dir.is_empty() { Some(path) } else { under(path, dir).then(|| &path[dir.len() + 1..]) }
}

fn join(dir: &str, name: &str) -> String {
    if dir.is_empty() { name.into() } else { format!("{dir}/{name}") }
}

/// Does a link at `at` stay in `root`? The folders above it are real ones, so its steps up are those of the names,
/// as long as they all come first.
fn inside(at: &Path, root: &Path, link: &str) -> bool {
    let Ok(rest) = at.strip_prefix(root) else { return false };
    if link.is_empty() || link.starts_with('/') {
        return false;
    }
    let mut depth = rest.components().count() - 1;
    let mut down = false;
    for n in link.split('/') {
        match n {
            "" | "." => {}
            ".." if down || depth == 0 => return false,
            ".." => depth -= 1,
            _ => down = true,
        }
    }
    true
}

#[cfg(unix)]
fn make_link(link: &str, at: &Path, root: &Path) -> bool {
    // no folder on the way may be a link that was made just now
    let Some(up) = at.parent() else { return false };
    let free = up.ancestors().take_while(|a| *a != root).all(|a| !a.is_symlink());
    free && fs::create_dir_all(up).is_ok() && std::os::unix::fs::symlink(link, free_name(at.into())).is_ok()
}
#[cfg(not(unix))]
fn make_link(_: &str, _: &Path, _: &Path) -> bool {
    false
}
