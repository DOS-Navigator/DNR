//! The words of a file, whatever wrote it: what seek.rs looks in.

use std::fs::File;
use std::io::{BufReader, Read};
use std::path::Path;

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;

/// More of a file is not read, in bytes of text
pub const MOST: usize = 2 << 20;

pub struct Words {
    /// when it has a better name than its file: the subject of a letter, the title of a song
    pub title: String,
    pub text: String,
}

fn plain(text: String) -> Option<Words> {
    Some(Words { title: String::new(), text })
}

/// What a file is, by its name
pub fn kind_of(end: &str) -> &'static str {
    match end {
        "pdf" | "docx" | "docm" | "dotx" | "doc" | "xlsx" | "xlsm" | "xltx" | "xls" | "pptx" | "pptm" | "ppsx" | "ppt" | "odt" | "ods" | "odp" | "ott" | "rtf" | "epub" | "txt" | "md" | "markdown"
        | "htm" | "html" | "xhtml" | "mht" | "tex" | "csv" | "tsv" | "log" | "org" | "rst" | "adoc" | "djvu" | "mobi" | "azw3" | "fb2" | "pages" | "numbers" | "key" | "ics" | "vcf" | "nfo" | "diz" => "doc",
        "eml" | "msg" | "mbox" => "mail",
        "png" | "jpg" | "jpeg" | "jpe" | "gif" | "bmp" | "webp" | "tif" | "tiff" | "svg" | "svgz" | "ico" | "heic" | "heif" | "avif" | "jxl" | "psd" | "xcf" | "raw" | "cr2" | "cr3" | "nef" | "arw" | "dng" | "tga"
        | "pnm" | "ppm" | "pgm" | "pbm" | "qoi" | "hdr" | "dds" | "ai" | "eps" => "picture",
        "mp3" | "flac" | "ogg" | "oga" | "opus" | "wav" | "m4a" | "aac" | "wma" | "aif" | "aiff" | "alac" | "mid" | "midi" | "mka" | "caf" | "ape" => "sound",
        "mp4" | "mkv" | "avi" | "mov" | "webm" | "wmv" | "mpg" | "mpeg" | "m4v" | "flv" | "3gp" | "ogv" | "vob" => "video",
        "pas" | "inc" | "dpr" | "pp" | "lpr" | "c" | "h" | "cc" | "cpp" | "cxx" | "hpp" | "hh" | "cs" | "java" | "kt" | "kts" | "rs" | "go" | "py" | "pyw" | "rb" | "php" | "pl" | "pm" | "js" | "mjs" | "cjs" | "ts"
        | "tsx" | "jsx" | "css" | "scss" | "less" | "sh" | "bash" | "zsh" | "fish" | "bat" | "cmd" | "ps1" | "psm1" | "lua" | "swift" | "dart" | "r" | "jl" | "m" | "mm" | "f" | "f90" | "for" | "asm" | "s" | "sql"
        | "json" | "json5" | "yaml" | "yml" | "toml" | "ini" | "cfg" | "conf" | "xml" | "xsd" | "xsl" | "cmake" | "mk" | "zig" | "nim" | "hs" | "ml" | "ex" | "exs" | "erl" | "clj" | "scala" | "groovy" | "gradle"
        | "vb" | "vbs" | "vba" | "el" | "lisp" | "scm" | "tcl" | "awk" | "sed" | "proto" | "tf" | "nix" | "diff" | "patch" | "ipynb" | "v" | "sv" | "vhd" | "vhdl" | "ino" | "glsl" | "hlsl" | "wgsl" | "scad" => "code",
        _ => "other",
    }
}

/// Reading this one can go wrong in a way that ends the program
pub fn risky(end: &str) -> bool {
    matches!(
        end,
        "pdf" | "docx" | "docm" | "dotx" | "doc" | "xlsx" | "xlsm" | "xltx" | "xls" | "pptx" | "pptm" | "ppsx" | "ppt" | "odt" | "ods" | "odp" | "ott" | "epub"
    ) || kind_of(end) == "sound"
}

/// Is there anything to read in it, by its name and size? What has no known name is looked at when it is small
pub fn readable(end: &str, size: u64) -> bool {
    match kind_of(end) {
        "picture" => end == "svg" && size < 4 << 20,
        "video" => false,
        "sound" => true,
        "doc" if risky(end) => size < 300 << 20,
        "doc" => !matches!(end, "djvu" | "mobi" | "azw3" | "pages" | "numbers" | "key"),
        "mail" => end == "eml",
        "code" => size < 8 << 20,
        _ => size > 0 && size < 1 << 20,
    }
}

/// None: there are no words in it, or they cannot be read
pub fn read(p: &Path, end: &str) -> Option<Words> {
    match end {
        "pdf" => plain(crate::tools::pdf_text(&std::fs::read(p).ok()?)?),
        "docx" | "docm" | "dotx" | "doc" | "xlsx" | "xlsm" | "xltx" | "xls" | "pptx" | "pptm" | "ppsx" | "ppt" => plain(crate::tools::office_text(p)?),
        "odt" | "ods" | "odp" | "ott" => plain(zipped(p, |n| n == "content.xml")?),
        "epub" => plain(zipped(p, |n| n.ends_with("html") || n.ends_with("htm"))?),
        "rtf" => plain(rtf(&start(p)?)),
        "htm" | "html" | "xhtml" | "mht" | "svg" | "fb2" => plain(untag(&decode(&start(p)?)?)),
        "eml" => Some(letter(&start(p)?)),
        _ if kind_of(end) == "sound" => crate::tools::song_text(p).map(|(title, text)| Words { title, text }),
        _ if is_letter(p) => Some(letter(&start(p)?)),
        _ => plain(decode(&start(p)?)?),
    }
}

/// In a Maildir the letters have names like 1700000000.M1P2.host:2,S
pub fn is_letter(p: &Path) -> bool {
    let up = p.parent().and_then(Path::file_name).is_some_and(|d| d == "cur" || d == "new");
    up && p.parent().and_then(Path::parent).is_some_and(|d| d.join("cur").is_dir() && d.join("new").is_dir())
}

fn start(p: &Path) -> Option<Vec<u8>> {
    let mut b = Vec::new();
    File::open(p).ok()?.take(MOST as u64).read_to_end(&mut b).ok()?;
    Some(b)
}

/// Text in any of the usual alphabets. None: it is none
pub fn decode(b: &[u8]) -> Option<String> {
    let wide = |from: fn([u8; 2]) -> u16| String::from_utf16_lossy(&b[2..].chunks_exact(2).map(|c| from([c[0], c[1]])).collect::<Vec<_>>());
    match b {
        [0xFF, 0xFE, ..] => return Some(wide(u16::from_le_bytes)),
        [0xFE, 0xFF, ..] => return Some(wide(u16::from_be_bytes)),
        _ => {}
    }
    let b = b.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(b);
    if b.iter().take(8192).any(|&c| c == 0) {
        return None;
    }
    let bad = b.iter().take(8192).filter(|&&c| c < 32 && !matches!(c, 9 | 10 | 12 | 13 | 27)).count();
    if bad * 50 > b.len().min(8192) {
        return None;
    }
    match std::str::from_utf8(b) {
        Ok(s) => Some(s.into()),
        // cut in the middle of a letter
        Err(e) if e.valid_up_to() + 4 > b.len() => Some(String::from_utf8_lossy(&b[..e.valid_up_to()]).into_owned()),
        Err(_) => Some(old_letters(b)),
    }
}

const WEST: [char; 32] = [
    '€', '\u{81}', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\u{8D}', 'Ž', '\u{8F}', '\u{90}', '‘', '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '\u{9D}', 'ž', 'Ÿ',
];

fn west(c: u8) -> char {
    if (128..160).contains(&c) { WEST[c as usize - 128] } else { c as char }
}

/// The alphabets that programs had before Unicode: Cyrillic as Windows and as DOS wrote it, and the West
fn old_letters(b: &[u8]) -> String {
    let high: Vec<u8> = b.iter().copied().filter(|&c| c >= 128).collect();
    let part = |r: std::ops::RangeInclusive<u8>| high.iter().filter(|c| r.contains(c)).count() * 100 / high.len().max(1);
    // in Cyrillic text whole words are high; in the West single letters are
    let pairs = b.windows(2).filter(|w| w[0] >= 128 && w[1] >= 128).count() * 100 / high.len().max(1);
    if pairs < 45 {
        return b.iter().map(|&c| west(c)).collect();
    }
    if part(0xC0..=0xFF) >= 80 {
        return b
            .iter()
            .map(|&c| match c {
                0xC0..=0xFF => char::from_u32(0x410 + (c as u32 - 0xC0)).unwrap_or(' '),
                0xA8 => 'Ё',
                0xB8 => 'ё',
                0xB9 => '№',
                0xA0..=0xBF => c as char,
                _ => west(c),
            })
            .collect();
    }
    b.iter()
        .map(|&c| match c {
            0x80..=0xAF => char::from_u32(0x410 + (c as u32 - 0x80)).unwrap_or(' '),
            0xE0..=0xEF => char::from_u32(0x440 + (c as u32 - 0xE0)).unwrap_or(' '),
            0xF0 => 'Ё',
            0xF1 => 'ё',
            0xFC => '№',
            128.. => ' ',
            _ => c as char,
        })
        .collect()
}

/// The text between the tags of a web page or anything like it
pub fn untag(s: &str) -> String {
    let mut out = String::with_capacity(s.len() / 2);
    let mut rest = s;
    while let Some(i) = rest.find('<') {
        entities(&rest[..i], &mut out);
        rest = &rest[i..];
        if let Some(r) = rest.strip_prefix("<!--") {
            rest = r.find("-->").map_or("", |e| &r[e + 3..]);
            continue;
        }
        let Some(e) = rest.find('>') else { return out };
        let tag = rest[1..e].trim_start_matches('/');
        let name = tag.split(|c: char| c.is_whitespace() || c == '/').next().unwrap_or("").to_ascii_lowercase();
        let closing = rest.starts_with("</");
        rest = &rest[e + 1..];
        if !closing && (name == "script" || name == "style") {
            let end = format!("</{name}");
            let at = rest.char_indices().find(|(i, c)| *c == '<' && rest.as_bytes().get(*i..*i + end.len()).is_some_and(|t| t.eq_ignore_ascii_case(end.as_bytes())));
            rest = at.map_or("", |(i, _)| &rest[i..]);
            continue;
        }
        match name.rsplit(':').next().unwrap_or("") {
            // inside a word
            "b" | "i" | "em" | "strong" | "span" | "a" | "u" | "font" | "sup" | "sub" | "small" | "s" | "tspan" => {}
            "p" | "br" | "div" | "h" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "li" | "tr" | "table-row" | "title" | "list-item" => {
                if !out.ends_with('\n') {
                    out.push('\n')
                }
            }
            _ => {
                if !out.ends_with([' ', '\n']) {
                    out.push(' ')
                }
            }
        }
    }
    entities(rest, &mut out);
    out
}

fn entities(s: &str, out: &mut String) {
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let end = rest.bytes().take(12).position(|c| c == b';');
        let known = end.and_then(|e| {
            let n = &rest[1..e];
            let c = match n {
                "amp" => '&',
                "lt" => '<',
                "gt" => '>',
                "quot" => '"',
                "apos" => '\'',
                "nbsp" => ' ',
                "auml" => 'ä',
                "ouml" => 'ö',
                "uuml" => 'ü',
                "Auml" => 'Ä',
                "Ouml" => 'Ö',
                "Uuml" => 'Ü',
                "szlig" => 'ß',
                "eacute" => 'é',
                "egrave" => 'è',
                "euml" => 'ë',
                "iuml" => 'ï',
                "agrave" => 'à',
                "ccedil" => 'ç',
                "ndash" => '–',
                "mdash" => '—',
                "euro" => '€',
                _ => {
                    let n = n.strip_prefix('#')?;
                    let v = n.strip_prefix(['x', 'X']).map_or_else(|| n.parse().ok(), |h| u32::from_str_radix(h, 16).ok())?;
                    char::from_u32(v)?
                }
            };
            Some((c, e + 1))
        });
        let (c, n) = known.unwrap_or(('&', 1));
        out.push(c);
        rest = &rest[n..];
    }
    out.push_str(rest);
}

/// The text of some files in a .zip, as far as it is wanted
fn zipped(p: &Path, wanted: impl Fn(&str) -> bool) -> Option<String> {
    let mut z = zip::ZipArchive::new(BufReader::new(File::open(p).ok()?)).ok()?;
    let mut out = String::new();
    for i in 0..z.len() {
        let Ok(e) = z.by_index(i) else { continue };
        if !e.name().is_ok_and(|n| wanted(&n.to_ascii_lowercase())) {
            continue;
        }
        let mut b = Vec::new();
        let _ = e.take(8 * MOST as u64).read_to_end(&mut b);
        out.push_str(&untag(&String::from_utf8_lossy(&b)));
        out.push('\n');
        if out.len() > MOST {
            break;
        }
    }
    Some(out)
}

/// Text of WordPad and its like
fn rtf(b: &[u8]) -> String {
    let mut out = String::new();
    // is this group to be read, and how many letters stand for one of \u
    let mut deep = vec![(true, 1usize)];
    let (mut i, mut skip) = (0, 0usize);
    let put = |out: &mut String, c: char, on: bool, skip: &mut usize| {
        if *skip > 0 {
            *skip -= 1
        } else if on {
            out.push(c)
        }
    };
    while i < b.len() {
        let (on, wide) = *deep.last().unwrap_or(&(true, 1));
        match b[i] {
            b'{' => {
                deep.push((on, wide));
                skip = 0
            }
            b'}' => {
                if deep.len() > 1 {
                    deep.pop();
                }
                skip = 0
            }
            b'\r' | b'\n' => {}
            b'\\' => {
                i += 1;
                match b.get(i) {
                    Some(b'\'') => {
                        let c = b.get(i + 1..i + 3).and_then(|h| std::str::from_utf8(h).ok()).and_then(|h| u8::from_str_radix(h, 16).ok());
                        put(&mut out, c.map_or(' ', west), on, &mut skip);
                        i += 2
                    }
                    Some(b'*') => deep.last_mut().unwrap().0 = false,
                    Some(c) if c.is_ascii_alphabetic() => {
                        let a = i;
                        while b.get(i).is_some_and(u8::is_ascii_alphabetic) {
                            i += 1
                        }
                        let word = &b[a..i];
                        let n = i;
                        if b.get(i) == Some(&b'-') {
                            i += 1
                        }
                        while b.get(i).is_some_and(u8::is_ascii_digit) {
                            i += 1
                        }
                        let value = std::str::from_utf8(&b[n..i]).ok().and_then(|v| v.parse::<i32>().ok());
                        if b.get(i) != Some(&b' ') {
                            i -= 1
                        }
                        match word {
                            b"par" | b"line" | b"row" | b"sect" | b"page" if on => out.push('\n'),
                            b"tab" | b"cell" if on => out.push('\t'),
                            b"u" => {
                                let v = value.unwrap_or(32);
                                if on {
                                    out.push(char::from_u32(if v < 0 { v + 65536 } else { v } as u32).unwrap_or(' '))
                                }
                                skip = wide
                            }
                            b"uc" => deep.last_mut().unwrap().1 = value.unwrap_or(1).max(0) as usize,
                            b"fonttbl" | b"colortbl" | b"stylesheet" | b"info" | b"pict" | b"object" | b"header" | b"footer" => deep.last_mut().unwrap().0 = false,
                            b"bin" => i += value.unwrap_or(0).max(0) as usize,
                            _ => {}
                        }
                    }
                    Some(b'~') => put(&mut out, ' ', on, &mut skip),
                    Some(&c @ (b'\\' | b'{' | b'}')) => put(&mut out, c as char, on, &mut skip),
                    _ => {}
                }
            }
            c => put(&mut out, west(c), on, &mut skip),
        }
        i += 1
    }
    out
}

// ---- letters

fn charset(b: &[u8], name: &str) -> String {
    let n = name.to_ascii_lowercase();
    match n.as_str() {
        "utf-8" | "utf8" | "us-ascii" | "" => std::str::from_utf8(b).map_or_else(|_| old_letters(b), str::to_string),
        _ if n.contains("1251") || n.contains("866") || n.contains("koi8") => {
            if n.contains("koi8") {
                const K: &str = "юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ";
                let k: Vec<char> = K.chars().collect();
                b.iter().map(|&c| if c >= 0xC0 { k[c as usize - 0xC0] } else { c as char }).collect()
            } else {
                old_letters(b)
            }
        }
        _ => std::str::from_utf8(b).map_or_else(|_| b.iter().map(|&c| west(c)).collect(), str::to_string),
    }
}

fn quoted(b: &[u8], header: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'=' => {
                if let Some(v) = b.get(i + 1..i + 3).and_then(|h| std::str::from_utf8(h).ok()).and_then(|h| u8::from_str_radix(h, 16).ok()) {
                    out.push(v);
                    i += 2
                } else {
                    // the line goes on
                    while b.get(i + 1).is_some_and(|c| *c == b'\r' || *c == b' ') {
                        i += 1
                    }
                    if b.get(i + 1) == Some(&b'\n') {
                        i += 1
                    }
                }
            }
            b'_' if header => out.push(b' '),
            c => out.push(c),
        }
        i += 1
    }
    out
}

fn unbase(b: &[u8]) -> Vec<u8> {
    let clean: Vec<u8> = b.iter().copied().filter(|c| c.is_ascii_alphanumeric() || *c == b'+' || *c == b'/').collect();
    let n = clean.len() / 4 * 4;
    let mut out = B64.decode(&clean[..n]).unwrap_or_default();
    let mut last = clean[n..].to_vec();
    if last.len() > 1 {
        last.resize(4, b'=');
        out.extend(B64.decode(&last).unwrap_or_default())
    }
    out
}

/// =?utf-8?Q?...?= in the head of a letter
fn header(s: &str) -> String {
    let mut out = String::new();
    let mut rest = s;
    let mut after = false;
    while let Some(i) = rest.find("=?") {
        let between = &rest[..i];
        let parts: Vec<&str> = rest[i + 2..].splitn(4, '?').collect();
        let [set, how, text, tail] = parts[..] else { break };
        let Some(tail) = tail.strip_prefix('=') else {
            out.push_str(&rest[..i + 2]);
            rest = &rest[i + 2..];
            continue;
        };
        if !(after && between.trim().is_empty()) {
            out.push_str(between)
        }
        let b = if how.eq_ignore_ascii_case("b") { unbase(text.as_bytes()) } else { quoted(text.as_bytes(), true) };
        out.push_str(&charset(&b, set.split('*').next().unwrap_or("")));
        rest = tail;
        after = true
    }
    out.push_str(rest);
    out
}

fn heads(b: &[u8]) -> (Vec<(String, String)>, &[u8]) {
    let mut list: Vec<(String, String)> = Vec::new();
    let mut at = 0;
    while at < b.len() {
        let e = b[at..].iter().position(|&c| c == b'\n').map_or(b.len(), |i| at + i + 1);
        let l = &b[at..e];
        at = e;
        let l = l.trim_ascii_end();
        if l.is_empty() {
            break;
        }
        let s = charset(l, "");
        match (s.starts_with([' ', '\t']), list.last_mut()) {
            (true, Some(h)) => {
                h.1.push(' ');
                h.1.push_str(s.trim())
            }
            _ => {
                let (n, v) = s.split_once(':').unwrap_or((&s, ""));
                list.push((n.trim().to_ascii_lowercase(), v.trim().into()))
            }
        }
    }
    (list, &b[at..])
}

fn param(v: &str, name: &str) -> String {
    let find = v.split(';').skip(1).find_map(|p| p.trim().split_once('=').filter(|(n, _)| n.trim().eq_ignore_ascii_case(name)).map(|(_, v)| v.trim().trim_matches('"').to_string()));
    find.unwrap_or_default()
}

fn body(b: &[u8], out: &mut String, deep: usize) {
    let (h, rest) = heads(b);
    part(&h, rest, out, deep)
}

fn part(h: &[(String, String)], b: &[u8], out: &mut String, deep: usize) {
    let of = |n: &str| h.iter().find(|x| x.0 == n).map_or("", |x| x.1.as_str());
    let kind = of("content-type").split(';').next().unwrap_or("").trim().to_ascii_lowercase();
    if out.len() > MOST || deep > 8 {
        return;
    }
    if kind.starts_with("multipart/") {
        let mark = format!("--{}", param(of("content-type"), "boundary"));
        if mark.len() < 3 {
            return;
        }
        let mut parts: Vec<(usize, usize)> = Vec::new();
        let (mut at, mut from) = (0, None);
        while at < b.len() {
            let e = b[at..].iter().position(|&c| c == b'\n').map_or(b.len(), |i| at + i + 1);
            if b[at..e].starts_with(mark.as_bytes()) {
                if let Some(f) = from {
                    parts.push((f, at))
                }
                from = Some(e)
            }
            at = e
        }
        // one that was cut off
        if let Some(f) = from.filter(|f| *f < b.len()) {
            parts.push((f, b.len()))
        }
        // the same twice, as text and as a web page: the text is enough
        let text = kind == "multipart/alternative" && parts.iter().any(|p| heads(&b[p.0..p.1]).0.iter().any(|h| h.0 == "content-type" && h.1.to_ascii_lowercase().starts_with("text/plain")));
        for (f, t) in parts {
            let (h, rest) = heads(&b[f..t]);
            if text && h.iter().any(|h| h.0 == "content-type" && !h.1.to_ascii_lowercase().starts_with("text/plain")) {
                continue;
            }
            part(&h, rest, out, deep + 1)
        }
        return;
    }
    // the names of what is attached can be found too
    let name = header(&param(of("content-disposition"), "filename"));
    if !name.is_empty() {
        out.push_str(&name);
        out.push('\n');
    }
    if kind == "message/rfc822" {
        return body(b, out, deep + 1);
    }
    if !(kind.is_empty() || kind.starts_with("text/")) || of("content-disposition").to_ascii_lowercase().starts_with("attachment") {
        return;
    }
    let raw = match of("content-transfer-encoding").trim().to_ascii_lowercase().as_str() {
        "base64" => unbase(b),
        "quoted-printable" => quoted(b, false),
        _ => b.to_vec(),
    };
    let t = charset(&raw, &param(of("content-type"), "charset"));
    out.push_str(&if kind == "text/html" { untag(&t) } else { t });
    out.push('\n')
}

fn letter(b: &[u8]) -> Words {
    let (h, rest) = heads(b);
    let of = |n: &str| header(h.iter().find(|x| x.0 == n).map_or("", |x| x.1.as_str()));
    let mut text = String::new();
    for n in ["from", "to", "cc", "date"] {
        let v = of(n);
        if !v.is_empty() {
            text.push_str(&v);
            text.push('\n')
        }
    }
    text.push('\n');
    part(&h, rest, &mut text, 0);
    Words { title: of("subject"), text }
}
