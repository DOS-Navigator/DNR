//! Writes the pages as a PDF, which PDFium then shows. It never leaves the memory.

use std::collections::HashMap;
use std::fmt::Write;
use std::rc::Rc;

use crate::font::Fonts;

pub type Rgb = [u8; 3];

/// One thing on a page. Places are points from the top left corner.
#[derive(Clone)]
pub enum Op {
    /// glyphs of one face: (glyph, distance to the next one)
    Text { x: f32, y: f32, face: usize, size: f32, thick: bool, slant: bool, color: Rgb, glyphs: Rc<Vec<(u16, f32)>> },
    Fill { x: f32, y: f32, w: f32, h: f32, color: Rgb },
    Line { x0: f32, y0: f32, x1: f32, y1: f32, width: f32, color: Rgb },
    Picture { x: f32, y: f32, w: f32, h: f32, id: usize },
    Link { x: f32, y: f32, w: f32, h: f32, url: Rc<str> },
    Head { y: f32, level: u8, title: Rc<str> },
}

impl Op {
    pub fn moved(&self, dx: f32, dy: f32) -> Op {
        let mut o = self.clone();
        match &mut o {
            Op::Text { x, y, .. } | Op::Fill { x, y, .. } | Op::Picture { x, y, .. } | Op::Link { x, y, .. } => {
                *x += dx;
                *y += dy;
            }
            Op::Line { x0, y0, x1, y1, .. } => {
                *x0 += dx;
                *x1 += dx;
                *y0 += dy;
                *y1 += dy;
            }
            Op::Head { y, .. } => *y += dy,
        }
        o
    }
}

#[derive(Default)]
pub struct Page {
    pub w: f32,
    pub h: f32,
    pub ops: Vec<Op>,
}

/// A picture as a PDF can hold it
pub struct Picture {
    pub w: u32,
    pub h: u32,
    dict: String,
    data: Vec<u8>,
    alpha: Option<Vec<u8>>,
}

#[derive(Default)]
pub struct Pictures {
    pub list: Vec<Picture>,
    seen: HashMap<(usize, u64), Option<usize>>,
}

fn pack(d: &[u8]) -> Vec<u8> {
    use std::io::Write;
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
    let _ = z.write_all(d);
    z.finish().unwrap_or_default()
}

/// Width, height and number of colours
fn jpeg_size(d: &[u8]) -> Option<(u32, u32, u8)> {
    let mut at = 2;
    while at + 9 < d.len() {
        if d[at] != 0xFF {
            return None;
        }
        let kind = d[at + 1];
        if kind == 0xFF {
            at += 1;
            continue;
        }
        if matches!(kind, 0xC0..=0xCF) && !matches!(kind, 0xC4 | 0xC8 | 0xCC) {
            let n = |i: usize| u32::from(d[at + i]) << 8 | u32::from(d[at + i + 1]);
            return Some((n(7), n(5), d[at + 9]));
        }
        at += 2 + (usize::from(d[at + 2]) << 8 | usize::from(d[at + 3]));
    }
    None
}

impl Pictures {
    /// None when it is of a kind that cannot be shown
    pub fn add(&mut self, d: &[u8]) -> Option<usize> {
        // a logo on every page is there once
        let hash = d.iter().step_by((d.len() / 5000).max(1)).fold(0xcbf2_9ce4_8422_2325u64, |h, b| (h ^ u64::from(*b)).wrapping_mul(0x100_0000_01b3));
        if let Some(i) = self.seen.get(&(d.len(), hash)) {
            return *i;
        }
        let made = Self::make(d);
        let i = made.map(|p| {
            self.list.push(p);
            self.list.len() - 1
        });
        self.seen.insert((d.len(), hash), i);
        i
    }

    fn make(d: &[u8]) -> Option<Picture> {
        if d.starts_with(&[0xFF, 0xD8]) {
            let (w, h, n) = jpeg_size(d)?;
            let space = match n {
                1 => "/DeviceGray",
                3 => "/DeviceRGB",
                4 => "/DeviceCMYK /Decode [1 0 1 0 1 0 1 0]", // as Photoshop writes them
                _ => return None,
            };
            return (w > 0 && h > 0).then(|| Picture { w, h, dict: format!("/ColorSpace {space} /Filter /DCTDecode"), data: d.to_vec(), alpha: None });
        }
        let mut r = image::ImageReader::new(std::io::Cursor::new(d)).with_guessed_format().ok()?;
        let mut limits = image::Limits::default();
        limits.max_image_width = Some(20_000);
        limits.max_image_height = Some(20_000);
        limits.max_alloc = Some(400 << 20);
        r.limits(limits);
        let i = r.decode().ok()?;
        let (w, h) = (i.width(), i.height());
        let alpha = i.color().has_alpha().then(|| i.to_rgba8().pixels().map(|p| p.0[3]).collect::<Vec<u8>>()).filter(|a| a.iter().any(|v| *v != 255));
        let (space, data) = if i.color().has_color() { ("/DeviceRGB", i.to_rgb8().into_raw()) } else { ("/DeviceGray", i.to_luma8().into_raw()) };
        Some(Picture { w, h, dict: format!("/ColorSpace {space} /Filter /FlateDecode"), data: pack(&data), alpha: alpha.map(|a| pack(&a)) })
    }
}

fn text_string(s: &str) -> String {
    let mut o = String::from("<FEFF");
    s.encode_utf16().for_each(|u| write!(o, "{u:04X}").unwrap());
    o + ">"
}

struct Out {
    data: Vec<u8>,
    at: Vec<usize>,
}

impl Out {
    fn take(&mut self) -> usize {
        self.at.push(0);
        self.at.len()
    }
    fn put(&mut self, id: usize, body: &str) {
        self.at[id - 1] = self.data.len();
        self.data.extend(format!("{id} 0 obj\n{body}\nendobj\n").bytes());
    }
    fn stream(&mut self, id: usize, dict: &str, body: &[u8]) {
        self.at[id - 1] = self.data.len();
        self.data.extend(format!("{id} 0 obj\n<<{dict} /Length {}>>\nstream\n", body.len()).bytes());
        self.data.extend_from_slice(body);
        self.data.extend_from_slice(b"\nendstream\nendobj\n");
    }
}

fn color(c: Rgb) -> String {
    let f = |v: u8| f32::from(v) / 255.0;
    format!("{:.3} {:.3} {:.3}", f(c[0]), f(c[1]), f(c[2]))
}

/// A page number and a height for "#name" links
pub type Places = HashMap<String, (usize, f32)>;

pub fn write(pages: &[Page], fonts: &mut Fonts, pictures: &Pictures, title: &str, places: &Places) -> Vec<u8> {
    let mut o = Out { data: b"%PDF-1.7\n".to_vec(), at: Vec::new() };
    let (catalog, tree, info, outline, resources) = (o.take(), o.take(), o.take(), o.take(), o.take());
    let ids: Vec<(usize, usize)> = pages.iter().map(|_| (o.take(), o.take())).collect();
    let mut heads: Vec<(u8, Rc<str>, usize, f32)> = Vec::new();

    for (n, page) in pages.iter().enumerate() {
        let mut s = String::new();
        let mut notes = String::new();
        let top = page.h;
        for op in &page.ops {
            let _ = match op {
                Op::Fill { x, y, w, h, color: c } => writeln!(s, "{} rg {x:.2} {:.2} {w:.2} {h:.2} re f", color(*c), top - y - h),
                Op::Line { x0, y0, x1, y1, width, color: c } => {
                    writeln!(s, "{} RG {width:.2} w {x0:.2} {:.2} m {x1:.2} {:.2} l S", color(*c), top - y0, top - y1)
                }
                Op::Picture { x, y, w, h, id } => writeln!(s, "q {w:.2} 0 0 {h:.2} {x:.2} {:.2} cm /I{id} Do Q", top - y - h),
                Op::Text { x, y, face, size, thick, slant, color: c, glyphs } => {
                    let c = color(*c);
                    let _ = write!(s, "BT {c} rg /F{face} {size:.2} Tf 1 0 {} 1 {x:.2} {:.2} Tm ", if *slant { "0.21" } else { "0" }, top - y);
                    if *thick {
                        let _ = write!(s, "2 Tr {c} RG {:.2} w ", size * 0.03);
                    }
                    s.push_str("[<");
                    for (i, (g, step)) in glyphs.iter().enumerate() {
                        let _ = write!(s, "{g:04X}");
                        // what a place differs from the one that the widths give
                        let off = (fonts.faces[*face].advance(*g) - step / size) * 1000.0;
                        if off.abs() > 0.5 && i + 1 < glyphs.len() {
                            let _ = write!(s, ">{off:.0}<");
                        }
                    }
                    s.push_str(">] TJ ");
                    if *thick {
                        s.push_str("0 Tr ");
                    }
                    writeln!(s, "ET")
                }
                Op::Link { x, y, w, h, url } => {
                    let go = match url.strip_prefix('#') {
                        Some(name) => places.get(name).filter(|p| p.0 < pages.len()).map(|(p, at)| format!("/Dest [{} 0 R /XYZ 0 {:.1} 0]", ids[*p].0, pages[*p].h - at)),
                        None => Some(format!("/A <</S /URI /URI ({})>>", url.replace('\\', "\\\\").replace('(', "\\(").replace(')', "\\)").replace(['\r', '\n'], ""))),
                    };
                    if let Some(go) = go {
                        let _ = write!(notes, "<</Type /Annot /Subtype /Link /Border [0 0 0] /Rect [{x:.1} {:.1} {:.1} {:.1}] {go}>> ", top - y - h, x + w, top - y);
                    }
                    Ok(())
                }
                Op::Head { y, level, title } => {
                    heads.push((*level, title.clone(), n, *y));
                    Ok(())
                }
            };
        }
        o.put(ids[n].0, &format!("<</Type /Page /Parent {tree} 0 R /MediaBox [0 0 {:.2} {:.2}] /Resources {resources} 0 R /Contents {} 0 R /Annots [{notes}]>>", page.w, page.h, ids[n].1));
        o.stream(ids[n].1, "/Filter /FlateDecode", &pack(s.as_bytes()));
    }

    let mut names = String::from("<</Font <<");
    for (n, f) in fonts.faces.iter().enumerate().filter(|(_, f)| !f.used.is_empty()) {
        let (font, low, about, file, map) = (o.take(), o.take(), o.take(), o.take(), o.take());
        let _ = write!(names, "/F{n} {font} 0 R ");
        let mut w = String::new();
        let mut m = String::from("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /X def /CMapType 2 def\n1 begincodespacerange <0000> <FFFF> endcodespacerange\n");
        for chunk in f.used.iter().collect::<Vec<_>>().chunks(100) {
            let _ = writeln!(m, "{} beginbfchar", chunk.len());
            for (g, c) in chunk {
                let _ = write!(w, "{g} [{:.0}] ", f.advance(**g) * 1000.0);
                let _ = write!(m, "<{g:04X}> <");
                c.encode_utf16(&mut [0; 2]).iter().for_each(|u| write!(m, "{u:04X}").unwrap());
                m.push_str(">\n");
            }
            m.push_str("endbfchar\n");
        }
        m.push_str("endcmap CMapName currentdict /CMap defineresource pop end end");
        o.put(font, &format!("<</Type /Font /Subtype /Type0 /BaseFont /DNR{n} /Encoding /Identity-H /DescendantFonts [{low} 0 R] /ToUnicode {map} 0 R>>"));
        o.put(low, &format!("<</Type /Font /Subtype /CIDFontType2 /BaseFont /DNR{n} /CIDSystemInfo <</Registry (Adobe) /Ordering (Identity) /Supplement 0>> /CIDToGIDMap /Identity /FontDescriptor {about} 0 R /DW 500 /W [{w}]>>"));
        o.put(about, &format!("<</Type /FontDescriptor /FontName /DNR{n} /Flags 4 /FontBBox [-500 {:.0} 2000 {:.0}] /ItalicAngle 0 /Ascent {:.0} /Descent {:.0} /CapHeight 700 /StemV 80 /FontFile2 {file} 0 R>>",
            f.descent * -1000.0, f.ascent * 1000.0, f.ascent * 1000.0, f.descent * -1000.0));
        o.stream(file, &format!("/Length1 {}", f.data.len()), &f.data);
        o.stream(map, "", m.as_bytes());
    }
    names.push_str(">> /XObject <<");
    for (n, p) in pictures.list.iter().enumerate() {
        let id = o.take();
        let _ = write!(names, "/I{n} {id} 0 R ");
        let mask = p.alpha.as_ref().map(|a| {
            let m = o.take();
            o.stream(m, &format!("/Type /XObject /Subtype /Image /Width {} /Height {} /BitsPerComponent 8 /ColorSpace /DeviceGray /Filter /FlateDecode", p.w, p.h), a);
            format!(" /SMask {m} 0 R")
        });
        o.stream(id, &format!("/Type /XObject /Subtype /Image /Width {} /Height {} /BitsPerComponent 8 {}{}", p.w, p.h, p.dict, mask.unwrap_or_default()), &p.data);
    }
    names.push_str(">>>>");
    o.put(resources, &names);

    // the contents: every heading below the last one of a higher rank
    let first = outline_items(&mut o, outline, &heads, &ids, pages);
    o.put(outline, &first);
    let kids: String = ids.iter().fold(String::new(), |s, (p, _)| s + &format!("{p} 0 R "));
    o.put(tree, &format!("<</Type /Pages /Count {} /Kids [{kids}]>>", pages.len()));
    o.put(info, &format!("<</Title {}>>", text_string(title)));
    o.put(catalog, &format!("<</Type /Catalog /Pages {tree} 0 R /Outlines {outline} 0 R>>"));
    let start = o.data.len();
    let mut end = format!("xref\n0 {}\n0000000000 65535 f \n", o.at.len() + 1);
    o.at.iter().for_each(|a| write!(end, "{a:010} 00000 n \n").unwrap());
    let _ = write!(end, "trailer\n<</Size {} /Root {catalog} 0 R /Info {info} 0 R>>\nstartxref\n{start}\n%%EOF\n", o.at.len() + 1);
    o.data.extend(end.bytes());
    o.data
}

fn outline_items(o: &mut Out, root: usize, heads: &[(u8, Rc<str>, usize, f32)], ids: &[(usize, usize)], pages: &[Page]) -> String {
    let ns: Vec<usize> = heads.iter().map(|_| o.take()).collect();
    let mut parent = vec![usize::MAX; heads.len()];
    let mut way: Vec<usize> = Vec::new();
    for i in 0..heads.len() {
        while way.last().is_some_and(|j| heads[*j].0 >= heads[i].0) {
            way.pop();
        }
        parent[i] = way.last().copied().unwrap_or(usize::MAX);
        way.push(i);
    }
    let mut kids: HashMap<usize, Vec<usize>> = HashMap::new();
    parent.iter().enumerate().for_each(|(i, p)| kids.entry(*p).or_default().push(i));
    let ends = |i: usize| kids.get(&i).map_or(String::new(), |k| format!("/First {} 0 R /Last {} 0 R /Count {}", ns[k[0]], ns[k[k.len() - 1]], k.len()));
    for list in kids.values() {
        for (at, i) in list.iter().enumerate() {
            let (_, title, page, y) = &heads[*i];
            let up = if parent[*i] == usize::MAX { root } else { ns[parent[*i]] };
            let mut s = format!("<</Title {} /Parent {up} 0 R /Dest [{} 0 R /XYZ 0 {:.1} 0] {}", text_string(title), ids[*page].0, pages[*page].h - y, ends(*i));
            if at > 0 {
                let _ = write!(s, " /Prev {} 0 R", ns[list[at - 1]]);
            }
            if at + 1 < list.len() {
                let _ = write!(s, " /Next {} 0 R", ns[list[at + 1]]);
            }
            o.put(ns[*i], &(s + ">>"));
        }
    }
    format!("<</Type /Outlines {}>>", ends(usize::MAX))
}
