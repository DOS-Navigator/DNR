//! Fonts: those inside dn, and those of this computer where a document asks for one that is there.

use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::sync::atomic::{AtomicPtr, AtomicUsize, Ordering};

/// The fonts inside dn: sans, semibold, mono and one for more languages. dn tells where they are.
static OWN: [(AtomicPtr<u8>, AtomicUsize); 4] = [const { (AtomicPtr::new(std::ptr::null_mut()), AtomicUsize::new(0)) }; 4];
const SANS: usize = 0;
const SEMI: usize = 1;
const MONO: usize = 2;
const MORE: usize = 3;

/// # Safety
/// The bytes stay where they are as long as the program runs.
pub unsafe fn own(which: usize, data: *const u8, len: usize) {
    if let Some((p, n)) = OWN.get(which) {
        p.store(data.cast_mut(), Ordering::Relaxed);
        n.store(len, Ordering::Relaxed);
    }
}

pub fn given(which: usize) -> Option<&'static [u8]> {
    let (p, n) = OWN.get(which)?;
    let p = p.load(Ordering::Relaxed);
    // SAFETY: see own
    (!p.is_null()).then(|| unsafe { std::slice::from_raw_parts(p, n.load(Ordering::Relaxed)) })
}

fn u16_at(d: &[u8], at: usize) -> usize {
    d.get(at..at + 2).map_or(0, |b| u16::from_be_bytes([b[0], b[1]]) as usize)
}

fn u32_at(d: &[u8], at: usize) -> usize {
    d.get(at..at + 4).map_or(0, |b| u32::from_be_bytes([b[0], b[1], b[2], b[3]]) as usize)
}

pub struct Face {
    pub data: Vec<u8>,
    cmap: usize,
    wide: bool, // the table for all of Unicode
    hmtx: usize,
    metrics: usize,
    upm: f32,
    pub ascent: f32,
    pub descent: f32,
    /// what was drawn, for the PDF
    pub used: BTreeMap<u16, char>,
}

impl Face {
    /// A TrueType font, or the first of a collection
    pub fn parse(mut data: Vec<u8>) -> Option<Face> {
        if data.starts_with(b"ttcf") {
            data = first_of(&data)?;
        }
        let tables: HashMap<[u8; 4], usize> = (0..u16_at(&data, 4))
            .filter_map(|i| Some((data.get(12 + 16 * i..16 + 16 * i)?.try_into().ok()?, u32_at(&data, 20 + 16 * i))))
            .collect();
        let get = |name: &[u8; 4]| tables.get(name).copied();
        get(b"glyf")?;
        let (head, hhea, hmtx, cmap) = (get(b"head")?, get(b"hhea")?, get(b"hmtx")?, get(b"cmap")?);
        let mut best = None;
        for i in 0..u16_at(&data, cmap + 2) {
            let at = cmap + u32_at(&data, cmap + 8 + 8 * i);
            match u16_at(&data, at) {
                12 => best = Some((at, true)),
                4 if best.is_none() => best = Some((at, false)),
                _ => {}
            }
        }
        let (cmap, wide) = best?;
        let upm = u16_at(&data, head + 18).max(16) as f32;
        let signed = |at| u16_at(&data, at) as u16 as i16 as f32 / upm;
        Some(Face {
            cmap,
            wide,
            hmtx,
            metrics: u16_at(&data, hhea + 34).max(1),
            upm,
            ascent: signed(hhea + 4),
            descent: -signed(hhea + 6),
            used: BTreeMap::new(),
            data,
        })
    }

    pub fn glyph(&self, c: char) -> u16 {
        let (d, at, c) = (&self.data, self.cmap, c as usize);
        if self.wide {
            let (mut a, mut b) = (0, u32_at(d, at + 12));
            while a < b {
                let m = (a + b) / 2;
                let g = at + 16 + 12 * m;
                if c < u32_at(d, g) {
                    b = m;
                } else if c > u32_at(d, g + 4) {
                    a = m + 1;
                } else {
                    return (u32_at(d, g + 8) + c - u32_at(d, g)) as u16;
                }
            }
            return 0;
        }
        if c > 0xFFFF {
            return 0;
        }
        let n = u16_at(d, at + 6);
        for i in (0..n).step_by(2) {
            if c > u16_at(d, at + 14 + i) {
                continue;
            }
            let start = u16_at(d, at + 16 + n + i);
            if c < start {
                return 0;
            }
            let delta = u16_at(d, at + 16 + 2 * n + i);
            let range_at = at + 16 + 3 * n + i;
            let range = u16_at(d, range_at);
            let g = if range == 0 { c } else { u16_at(d, range_at + range + 2 * (c - start)) };
            return if g == 0 { 0 } else { (g + delta) as u16 };
        }
        0
    }

    /// Of the size of the font
    pub fn advance(&self, g: u16) -> f32 {
        u16_at(&self.data, self.hmtx + 4 * (g as usize).min(self.metrics - 1)) as f32 / self.upm
    }
}

/// The first font of a collection as a file of its own
fn first_of(d: &[u8]) -> Option<Vec<u8>> {
    let at = u32_at(d, 12);
    let n = u16_at(d, at + 4);
    let mut out = d.get(at..at + 12)?.to_vec();
    let mut body = Vec::new();
    for i in 0..n {
        let e = at + 12 + 16 * i;
        let (off, len) = (u32_at(d, e + 8), u32_at(d, e + 12));
        out.extend_from_slice(d.get(e..e + 8)?);
        out.extend_from_slice(&((12 + 16 * n + body.len()) as u32).to_be_bytes());
        out.extend_from_slice(&(len as u32).to_be_bytes());
        body.extend_from_slice(d.get(off..off + len)?);
        body.resize(body.len().next_multiple_of(4), 0);
    }
    out.extend(body);
    Some(out)
}

/// A face, and what has to be done to it because the real bold or italic one is not there
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pick {
    pub face: usize,
    pub thick: bool,
    pub slant: bool,
}

// name in a document, regular, bold, italic, bold italic: on Windows, on macOS and with the free fonts of the same width
const KNOWN: &[(&[&str], [&str; 4])] = &[
    (&["arial", "helvetica", "helveticaneue", "liberationsans", "arimo"],
     ["arial.ttf|Arial.ttf|LiberationSans-Regular.ttf|Arimo-Regular.ttf", "arialbd.ttf|Arial Bold.ttf|LiberationSans-Bold.ttf|Arimo-Bold.ttf",
      "ariali.ttf|Arial Italic.ttf|LiberationSans-Italic.ttf|Arimo-Italic.ttf", "arialbi.ttf|Arial Bold Italic.ttf|LiberationSans-BoldItalic.ttf|Arimo-BoldItalic.ttf"]),
    (&["timesnewroman", "times", "timesroman", "liberationserif", "tinos"],
     ["times.ttf|Times New Roman.ttf|LiberationSerif-Regular.ttf|Tinos-Regular.ttf", "timesbd.ttf|Times New Roman Bold.ttf|LiberationSerif-Bold.ttf|Tinos-Bold.ttf",
      "timesi.ttf|Times New Roman Italic.ttf|LiberationSerif-Italic.ttf|Tinos-Italic.ttf", "timesbi.ttf|Times New Roman Bold Italic.ttf|LiberationSerif-BoldItalic.ttf|Tinos-BoldItalic.ttf"]),
    (&["couriernew", "courier", "liberationmono", "cousine"],
     ["cour.ttf|Courier New.ttf|LiberationMono-Regular.ttf|Cousine-Regular.ttf", "courbd.ttf|Courier New Bold.ttf|LiberationMono-Bold.ttf|Cousine-Bold.ttf",
      "couri.ttf|Courier New Italic.ttf|LiberationMono-Italic.ttf|Cousine-Italic.ttf", "courbi.ttf|Courier New Bold Italic.ttf|LiberationMono-BoldItalic.ttf|Cousine-BoldItalic.ttf"]),
    (&["calibri", "carlito", "aptos", "calibrilight", "aptosdisplay"],
     ["calibri.ttf|Calibri.ttf|Carlito-Regular.ttf", "calibrib.ttf|Calibri Bold.ttf|Carlito-Bold.ttf", "calibrii.ttf|Calibri Italic.ttf|Carlito-Italic.ttf",
      "calibriz.ttf|Calibri Bold Italic.ttf|Carlito-BoldItalic.ttf"]),
    (&["cambria", "caladea", "cambriamath"],
     ["cambria.ttc|Cambria.ttc|Caladea-Regular.ttf", "cambriab.ttf|Cambria Bold.ttf|Caladea-Bold.ttf", "cambriai.ttf|Cambria Italic.ttf|Caladea-Italic.ttf",
      "cambriaz.ttf|Cambria Bold Italic.ttf|Caladea-BoldItalic.ttf"]),
    (&["verdana"], ["verdana.ttf|Verdana.ttf|DejaVuSans.ttf", "verdanab.ttf|Verdana Bold.ttf|DejaVuSans-Bold.ttf", "verdanai.ttf|Verdana Italic.ttf|DejaVuSans-Oblique.ttf",
      "verdanaz.ttf|Verdana Bold Italic.ttf|DejaVuSans-BoldOblique.ttf"]),
    (&["tahoma"], ["tahoma.ttf|Tahoma.ttf", "tahomabd.ttf|Tahoma Bold.ttf", "", ""]),
    (&["segoeui"], ["segoeui.ttf", "segoeuib.ttf", "segoeuii.ttf", "segoeuiz.ttf"]),
    (&["georgia"], ["georgia.ttf|Georgia.ttf", "georgiab.ttf|Georgia Bold.ttf", "georgiai.ttf|Georgia Italic.ttf", "georgiaz.ttf|Georgia Bold Italic.ttf"]),
    (&["consolas"], ["consola.ttf|Consolas.ttf", "consolab.ttf|Consolas Bold.ttf", "consolai.ttf|Consolas Italic.ttf", "consolaz.ttf|Consolas Bold Italic.ttf"]),
    (&["trebuchetms"], ["trebuc.ttf|Trebuchet MS.ttf", "trebucbd.ttf|Trebuchet MS Bold.ttf", "trebucit.ttf|Trebuchet MS Italic.ttf", "trebucbi.ttf|Trebuchet MS Bold Italic.ttf"]),
];
// For what dn has no letters of: Chinese, Japanese, Korean, Arabic, Hebrew, Indian and Thai ones
const RARE: &[&str] = &[
    "msyh.ttc", "malgun.ttf", "YuGothR.ttc", "segoeui.ttf", "Nirmala.ttf", "Nirmala.ttc", "LeelawUI.ttf", "seguisym.ttf", "Arial Unicode.ttf",
    "DroidSansFallbackFull.ttf", "DroidSansFallback.ttf", "wqy-microhei.ttc", "DejaVuSans.ttf",
];

fn folders() -> Vec<PathBuf> {
    if cfg!(windows) {
        let root = std::env::var_os("SystemRoot").unwrap_or_else(|| "C:\\Windows".into());
        return vec![PathBuf::from(root).join("Fonts")];
    }
    let mut out: Vec<PathBuf> = ["/System/Library/Fonts/Supplemental", "/Library/Fonts", "/System/Library/Fonts"].iter().map(PathBuf::from).collect();
    // two levels are enough for every distribution that is known
    for root in ["/usr/share/fonts", "/usr/local/share/fonts", "/usr/share/fonts/truetype", "/usr/share/fonts/TTF"] {
        out.push(root.into());
        if let Ok(list) = std::fs::read_dir(root) {
            out.extend(list.flatten().map(|e| e.path()).filter(|p| p.is_dir()).take(300));
        }
    }
    out
}

/// "Times New Roman" and "TimesNewRoman,Bold" are the same
fn plain(name: &str) -> String {
    name.split(',').next().unwrap_or("").chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
}

pub struct Fonts {
    pub faces: Vec<Face>,
    folders: Vec<PathBuf>,
    files: HashMap<&'static str, Option<usize>>,
    picks: HashMap<(String, bool, bool), Pick>,
    glyphs: HashMap<(usize, char), (usize, u16)>,
}

impl Fonts {
    pub fn new() -> Fonts {
        let mut faces = Vec::new();
        for (p, n) in &OWN {
            let (p, n) = (p.load(Ordering::Relaxed), n.load(Ordering::Relaxed));
            let data = if p.is_null() { Vec::new() } else { unsafe { std::slice::from_raw_parts(p, n) }.to_vec() };
            // an empty one has no letters, and nothing breaks
            faces.push(Face::parse(data).unwrap_or(Face {
                data: Vec::new(), cmap: 0, wide: true, hmtx: 0, metrics: 1, upm: 1000.0, ascent: 0.95, descent: 0.25, used: BTreeMap::new(),
            }));
        }
        Fonts { faces, folders: folders(), files: HashMap::new(), picks: HashMap::new(), glyphs: HashMap::new() }
    }

    fn file(&mut self, names: &'static str) -> Option<usize> {
        if let Some(f) = self.files.get(names) {
            return *f;
        }
        let data = names.split('|').filter(|n| !n.is_empty()).find_map(|n| self.folders.iter().find_map(|d| std::fs::read(d.join(n)).ok()));
        let found = data.and_then(Face::parse).map(|f| {
            self.faces.push(f);
            self.faces.len() - 1
        });
        self.files.insert(names, found);
        found
    }

    pub fn pick(&mut self, family: Option<&str>, bold: bool, italic: bool) -> Pick {
        let key = (plain(family.unwrap_or("")), bold, italic);
        if let Some(p) = self.picks.get(&key) {
            return *p;
        }
        let name = key.0.as_str();
        let has = |words: &[&str]| words.iter().any(|w| name.contains(w));
        let known = KNOWN.iter().find(|(names, _)| names.contains(&name)).map(|k| &k.1);
        let mono = has(&["mono", "code", "courier", "consol", "typewriter"]);
        // one that is not there gives way to one of its kind
        let files = known.or_else(|| {
            let like = if name.is_empty() {
                return None;
            } else if mono {
                2
            } else if has(&["roman", "serif", "times", "garamond", "palatino", "bookman", "century", "baskerville", "didot", "bodoni", "minion", "antiqua", "constantia"])
                && !has(&["sans", "gothic"])
            {
                1
            } else {
                0
            };
            Some(&KNOWN[like].1)
        });
        let mut pick = Pick { face: if mono { MONO } else if bold { SEMI } else { SANS }, thick: mono && bold, slant: italic };
        if let Some(files) = files {
            for (i, thick, slant) in [(bold as usize + 2 * italic as usize, false, false), (bold as usize, false, italic), (0, bold, italic)] {
                if let Some(face) = self.file(files[i]) {
                    pick = Pick { face, thick, slant };
                    break;
                }
            }
        }
        self.picks.insert(key, pick);
        pick
    }

    /// The face that has this character, and its number in there
    pub fn glyph(&mut self, face: usize, c: char) -> (usize, u16) {
        if let Some(g) = self.glyphs.get(&(face, c)) {
            return *g;
        }
        let mut found = None;
        for f in [face, SANS, MORE, MONO] {
            let g = self.faces[f].glyph(c);
            if g != 0 {
                found = Some((f, g));
                break;
            }
        }
        if found.is_none() && !c.is_control() {
            for name in RARE {
                if let Some(f) = self.file(name) {
                    let g = self.faces[f].glyph(c);
                    if g != 0 {
                        found = Some((f, g));
                        break;
                    }
                }
            }
        }
        let g = found.unwrap_or_else(|| (SANS, self.faces[SANS].glyph('\u{FFFD}').max(self.faces[SANS].glyph('?'))));
        self.glyphs.insert((face, c), g);
        g
    }
}
