//! Reads and writes tar: the old one, ustar, pax, and the long names and big numbers of GNU.

use std::io::{self, Read, Write};

use crate::places::{Res, no, pour};

pub struct Item {
    /// all of the header, also what stands before it for a long name
    pub raw: Vec<u8>,
    /// where the header itself is in it
    main: usize,
    pax: Vec<(Vec<u8>, Vec<u8>)>,
    global: Vec<u8>,
    pub path: Vec<u8>,
    /// d folder, f file, h another name of a file in this archive, l link, o something else
    pub kind: u8,
    pub size: u64,
    pub time: i64,
    pub mode: u32,
    pub link: Vec<u8>,
}

fn number(f: &[u8]) -> Option<u64> {
    if f[0] & 0x80 != 0 {
        // GNU: a binary number, and only those that can be a size or a time
        if f[0] != 0x80 || f[1..f.len() - 8].iter().any(|&b| b != 0) {
            return None;
        }
        return Some(u64::from_be_bytes(f[f.len() - 8..].try_into().ok()?));
    }
    let s = std::str::from_utf8(f).ok()?.trim_matches([' ', '\0']);
    let s = s.split(['\0', ' ']).next()?;
    if s.is_empty() { Some(0) } else { u64::from_str_radix(s, 8).ok() }
}

fn text(f: &[u8]) -> &[u8] {
    &f[..f.iter().position(|&b| b == 0).unwrap_or(f.len())]
}

/// Is this the beginning of a tar?
pub fn is_header(b: &[u8]) -> bool {
    if b.len() < 512 || b[0] == 0 {
        return false;
    }
    let sum = |sign: bool| b[..512].iter().enumerate().map(|(i, &c)| if (148..156).contains(&i) { 32 } else if sign { c as i8 as i64 } else { c as i64 }).sum::<i64>();
    number(&b[148..156]).is_some_and(|n| n as i64 == sum(false) || n as i64 == sum(true))
}

/// The records of a pax header: `LENGTH KEY=VALUE\n`
fn records(mut b: &[u8]) -> Vec<(&[u8], &[u8])> {
    let mut all = Vec::new();
    while let Some(sp) = b.iter().position(|&c| c == b' ') {
        let Some(n) = std::str::from_utf8(&b[..sp]).ok().and_then(|s| s.parse::<usize>().ok()) else { break };
        if n <= sp + 1 || n > b.len() {
            break;
        }
        let r = &b[sp + 1..n - 1];
        if let Some(eq) = r.iter().position(|&c| c == b'=') {
            all.push((&r[..eq], &r[eq + 1..]))
        }
        b = &b[n..]
    }
    all
}

/// Reads a block, or says that there is none
fn block(from: &mut dyn Read, b: &mut [u8; 512]) -> io::Result<bool> {
    let mut n = 0;
    while n < 512 {
        match from.read(&mut b[n..]) {
            Ok(0) if n == 0 => return Ok(false),
            Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Ok(k) => n += k,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
    Ok(true)
}

/// Goes through all of it. `each` gets the header and the contents, of which it reads what it wants, and says whether to go on.
pub fn walk(from: &mut dyn Read, each: &mut dyn FnMut(Item, &mut dyn Read) -> Res<bool>) -> Res<()> {
    let mut b = [0; 512];
    let mut raw = Vec::new();
    let (mut name, mut link, mut size, mut time) = (None::<Vec<u8>>, None::<Vec<u8>>, None::<u64>, None::<i64>);
    let (mut pax, mut global) = (Vec::new(), Vec::new());
    let mut sparse = false;
    let mut first = true;
    loop {
        // some end without the empty blocks that belong there
        if !block(from, &mut b)? || b.iter().all(|&c| c == 0) {
            if !raw.is_empty() {
                return no("damaged", "");
            }
            // the sum of what is compressed comes last
            pour(from, &mut io::sink(), false)?;
            return Ok(());
        }
        if !is_header(&b) {
            return no(if first { "format" } else { "damaged" }, "");
        }
        first = false;
        raw.extend(b);
        let kind = b[156];
        let mut n = match (size, number(&b[124..136])) {
            (Some(n), _) if !matches!(kind, b'L' | b'K' | b'x' | b'g' | b'X') => n,
            (_, Some(n)) => n,
            _ => return no("damaged", ""),
        };
        let pad = |n: u64| (512 - n % 512) % 512;
        if matches!(kind, b'L' | b'K' | b'x' | b'g' | b'X') {
            if n > 1 << 24 {
                return no("damaged", "");
            }
            let mut v = vec![0; (n + pad(n)) as usize];
            from.read_exact(&mut v)?;
            raw.extend(&v);
            v.truncate(n as usize);
            match kind {
                b'L' => name = Some(text(&v).to_vec()),
                b'K' => link = Some(text(&v).to_vec()),
                // what a global one says is about all, and never a name
                b'g' => global.extend(&raw[raw.len() - 512 - v.len() - pad(n) as usize..]),
                _ => {
                    for (k, v) in records(&v) {
                        let s = String::from_utf8_lossy(v);
                        match k {
                            b"path" => name = name.or(Some(v.to_vec())),
                            b"GNU.sparse.name" => name = Some(v.to_vec()),
                            b"linkpath" => link = Some(v.to_vec()),
                            b"size" => size = s.parse().ok(),
                            b"mtime" => time = s.parse::<f64>().ok().map(|t| t.floor() as i64),
                            _ => {}
                        }
                        sparse |= k.starts_with(b"GNU.sparse.");
                        if k != b"path" && k != b"linkpath" {
                            pax.push((k.to_vec(), v.to_vec()))
                        }
                    }
                }
            }
            continue;
        }
        let main = raw.len() - 512;
        if kind == b'S' {
            // GNU: a file with holes, and more headers that say where they are
            sparse = true;
            let mut more = b[482] != 0;
            while more {
                let mut m = [0; 512];
                from.read_exact(&mut m)?;
                raw.extend(m);
                more = m[504] != 0
            }
        }
        let path = name.take().unwrap_or_else(|| {
            let (n, p) = (text(&b[..100]), text(&b[345..500]));
            if &b[257..263] == b"ustar\0" && !p.is_empty() { [p, b"/", n].concat() } else { n.to_vec() }
        });
        let what = match kind {
            _ if sparse => b'o',
            b'5' => b'd',
            b'0' | 0 | b'7' if path.ends_with(b"/") => b'd',
            b'0' | 0 | b'7' => b'f',
            b'1' => b'h',
            b'2' => b'l',
            _ => b'o',
        };
        // these have no contents, whatever they say
        if matches!(kind, b'1'..=b'6') {
            n = 0
        }
        let item = Item {
            raw: std::mem::take(&mut raw),
            main,
            pax: std::mem::take(&mut pax),
            global: std::mem::take(&mut global),
            path,
            kind: what,
            size: n,
            time: time.take().unwrap_or(number(&b[136..148]).unwrap_or(0) as i64),
            mode: number(&b[100..108]).unwrap_or(0) as u32 & 0o7777,
            link: link.take().unwrap_or_else(|| text(&b[157..257]).to_vec()),
        };
        (size, sparse) = (None, false);
        let mut data = from.take(n);
        if !each(item, &mut data)? {
            return Ok(());
        }
        let left = data.limit();
        if pour(&mut data, &mut io::sink(), false)? != left {
            return no("damaged", "");
        }
        from.read_exact(&mut b[..pad(n) as usize])?
    }
}

fn field(b: &mut [u8], n: u64) {
    let w = b.len() - 1;
    let s = format!("{n:0w$o}");
    // what does not fit is in the pax header as well
    if s.len() == w {
        b[..w].copy_from_slice(s.as_bytes())
    }
}

impl Item {
    /// The same header with another name, and everything else it says
    pub fn renamed(&self, path: &str, link: &str) -> Vec<u8> {
        let mut out = self.global.clone();
        let mut pax = Vec::new();
        for (k, v) in &self.pax {
            record(&mut pax, k, if k == b"GNU.sparse.name" { path.as_bytes() } else { v })
        }
        let mut b: [u8; 512] = self.raw[self.main..self.main + 512].try_into().unwrap();
        let mut set = |at: usize, key: &[u8], s: &str| {
            let n = s.len().min(100);
            b[at..at + 100].fill(0);
            b[at..at + n].copy_from_slice(&s.as_bytes()[..n]);
            if s.len() > 100 || !s.is_ascii() {
                record(&mut pax, key, s.as_bytes())
            }
        };
        set(0, b"path", path);
        set(157, b"linkpath", link);
        // here GNU has something else
        if &b[257..263] == b"ustar\0" {
            b[345..500].fill(0)
        }
        check(&mut b);
        if !pax.is_empty() {
            let n = pax.len() as u64;
            out.extend(header(b"PaxHeaders/dn", b'x', n, self.time, 0o644, b""));
            out.extend(pax);
            let _ = pad(&mut out, n);
        }
        out.extend(b);
        out.extend(&self.raw[self.main + 512..]);
        out
    }
}

/// The length at the beginning counts its own digits
fn record(pax: &mut Vec<u8>, k: &[u8], v: &[u8]) {
    let base = k.len() + v.len() + 3;
    let mut n = base + 1;
    while base + n.to_string().len() != n {
        n = base + n.to_string().len()
    }
    pax.extend([n.to_string().as_bytes(), b" ", k, b"=", v, b"\n"].concat())
}

fn check(b: &mut [u8; 512]) {
    b[148..156].fill(b' ');
    let sum: u64 = b.iter().map(|&c| c as u64).sum();
    b[148..154].copy_from_slice(format!("{sum:06o}").as_bytes());
    b[154] = 0
}

fn header(path: &[u8], kind: u8, size: u64, time: i64, mode: u32, link: &[u8]) -> [u8; 512] {
    let mut b = [0; 512];
    let n = path.len().min(100);
    b[..n].copy_from_slice(&path[..n]);
    field(&mut b[100..108], mode as u64);
    field(&mut b[108..116], 0);
    field(&mut b[116..124], 0);
    field(&mut b[124..136], size);
    field(&mut b[136..148], time.max(0) as u64);
    b[156] = kind;
    let n = link.len().min(100);
    b[157..157 + n].copy_from_slice(&link[..n]);
    b[257..265].copy_from_slice(b"ustar\x0000");
    check(&mut b);
    b
}

/// Writes the header of something. A folder's path ends with a slash.
pub fn put(into: &mut dyn Write, path: &str, kind: u8, size: u64, time: i64, mode: u32, link: &str) -> io::Result<()> {
    let mut pax = Vec::new();
    let mut add = |k: &str, v: &str| record(&mut pax, k.as_bytes(), v.as_bytes());
    if path.len() > 100 || !path.is_ascii() {
        add("path", path)
    }
    if link.len() > 100 || !link.is_ascii() {
        add("linkpath", link)
    }
    if size >= 1 << 33 {
        add("size", &size.to_string())
    }
    if time < 0 {
        add("mtime", &time.to_string())
    }
    if !pax.is_empty() {
        into.write_all(&header(b"PaxHeaders/dn", b'x', pax.len() as u64, time, 0o644, b""))?;
        into.write_all(&pax)?;
        pad(into, pax.len() as u64)?
    }
    into.write_all(&header(path.as_bytes(), kind, size, time, mode, link.as_bytes()))
}

pub fn pad(into: &mut dyn Write, size: u64) -> io::Result<()> {
    into.write_all(&[0; 512][..((512 - size % 512) % 512) as usize])
}
