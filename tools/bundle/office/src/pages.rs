//! Word documents and presentations as pages.

use std::rc::Rc;

use office_oxide::convert_pptx::{convert_pptx_table, convert_text_body};
use office_oxide::ir::{DocumentIR, Element, HeaderFooter, Image as IrImage, PageSetup, Section};
use office_oxide::pptx::{GraphicContent, PlaceholderInfo, PptxDocument, Shape, ShapePosition};
use office_oxide::{Document, DocumentFormat};

use crate::blocks::{Block, Look, Maker, Para, Run, Spacing};
use crate::font::Fonts;
use crate::layout::{Book, Piece, Setter, Sheet};
use crate::pdf::{self, Op, Pictures, Rgb};
use crate::screen::Screen;

const TWIP: f32 = 1.0 / 20.0;
const EMU: f32 = 1.0 / 12700.0;
/// More pages than anyone reads: a file that asks for them is broken or means harm
const MOST: usize = 20_000;

pub struct Pages {
    sections: Vec<Vec<Block>>,
    book: Book,
    picture: String,
    pub pdf: Vec<u8>,
}

impl Pages {
    pub fn text(&self, page: usize, columns: usize) -> Option<String> {
        let parts = self.book.parts.get(page)?;
        Some(Screen { places: &self.book.places, picture: &self.picture }.page(&self.sections, parts, columns))
    }
}

/// picture, notes: these two words in the language of the user
pub fn make(doc: &Document, picture: &str, notes: &str) -> Pages {
    let ir = doc.to_ir();
    let mut fonts = Fonts::new();
    let mut pictures = Pictures::default();
    let mut set = Setter { fonts: &mut fonts, pictures: &mut pictures, word_picture: picture.to_string() };
    let (sections, book) = match doc.format() {
        DocumentFormat::Pptx => match doc.as_pptx() {
            Some(p) => slides(p, &mut set, notes),
            None => (Vec::new(), Book::default()),
        },
        DocumentFormat::Ppt => old_slides(&ir, &mut set, notes),
        _ => word(doc, &ir, &mut set),
    };
    let mut book = book;
    if book.pages.is_empty() {
        book.start(0, 595.0, 842.0);
    }
    let title = title(&ir.metadata.title.clone().unwrap_or_default(), &sections);
    let pdf = pdf::write(&book.pages, &mut fonts, &pictures, title.trim(), &book.places);
    book.pages = Vec::new(); // the PDF has them now
    Pages { sections, book, picture: picture.to_string(), pdf }
}

/// A document without a title in its properties comes with its first heading, but the title itself is
/// often a large line above that, which is no heading
fn title(given: &str, sections: &[Vec<Block>]) -> String {
    let words = |p: &Para| p.text().split_whitespace().collect::<Vec<_>>().join(" ");
    let mut large = None;
    for b in sections.iter().flatten().take(12) {
        let Block::Para(p) = b else { continue };
        let t = words(p);
        if p.level > 0 {
            if given.trim() == t {
                return large.unwrap_or(t);
            }
            break;
        }
        if large.is_none() && !t.is_empty() && t.len() < 200 && p.runs.iter().all(|r| r.size >= 20.0) {
            large = Some(t);
        }
    }
    if given.trim().is_empty() { large.unwrap_or_default() } else { given.trim().to_string() }
}

// ---- Word

fn sheet(p: Option<&PageSetup>, section: Option<&Section>) -> Sheet {
    let mut s = Sheet { w: 595.3, h: 841.9, left: 72.0, top: 72.0, right: 72.0, bottom: 72.0, columns: 1, between: 24.0 };
    if let Some(p) = p {
        let t = |v: u32| v as f32 * TWIP;
        s = Sheet {
            w: t(p.width_twips).clamp(72.0, 4000.0),
            h: t(p.height_twips).clamp(72.0, 4000.0),
            left: t(p.margin_left_twips + p.gutter_twips),
            top: t(p.margin_top_twips),
            right: t(p.margin_right_twips),
            bottom: t(p.margin_bottom_twips),
            ..s
        };
        if s.left + s.right > s.w * 0.8 {
            (s.left, s.right) = (s.w * 0.1, s.w * 0.1);
        }
        if s.top + s.bottom > s.h * 0.8 {
            (s.top, s.bottom) = (s.h * 0.1, s.h * 0.1);
        }
    }
    if let Some(c) = section.and_then(|s| s.columns.as_ref()) {
        s.columns = c.count.clamp(1, 8) as usize;
        s.between = c.space_twips.map_or(24.0, |v| v as f32 * TWIP).clamp(0.0, 100.0);
    }
    s
}

/// What the styles of a Word file say about its headings, which office_oxide does not repeat in each of them
fn looks(doc: &Document, make: &mut Maker) {
    let Some(d) = doc.as_docx() else { return };
    let Some(styles) = &d.styles else { return };
    let base = styles.effective_run_properties(None, None);
    if let Some(s) = base.font_size {
        make.size = s.0 as f32 / 2.0;
    }
    if let Some(f) = &base.font_name {
        make.family = Some(f.as_str().into());
    }
    let color = |c: &Option<office_oxide::core::theme::ColorRef>| c.as_ref().and_then(|c| c.resolve_opt(d.theme.as_ref())).map(|c| c.0);
    for (id, s) in &styles.styles {
        let name = s.name.as_deref().unwrap_or(id).to_lowercase();
        let Some(level) = name.strip_prefix("heading ").and_then(|n| n.parse::<usize>().ok()).filter(|n| (1..=9).contains(n)) else { continue };
        let r = styles.effective_run_properties(Some(id), None);
        make.looks[level - 1] = Look {
            size: r.font_size.map_or(make.size, |s| s.0 as f32 / 2.0).clamp(4.0, 200.0),
            color: color(&r.color).filter(|c| *c != [0, 0, 0]),
            family: r.font_name.as_deref().map(Rc::from),
            bold: r.bold.unwrap_or(false),
            italic: r.italic.unwrap_or(false),
        };
    }
}

fn word(doc: &Document, ir: &DocumentIR, set: &mut Setter) -> (Vec<Vec<Block>>, Book) {
    let old = ir.metadata.format == DocumentFormat::Doc;
    let mut make = if old { Maker::new(11.0, Some("Times New Roman"), 6.0) } else { Maker::new(11.0, Some("Calibri"), 0.0) };
    looks(doc, &mut make);
    if let Some(d) = doc.as_docx() {
        make.labels = crate::numbers::labels(d);
    }
    let mut sections: Vec<Vec<Block>> = Vec::new();
    let mut book = Book::default();
    let white = [255; 3];
    let last = ir.sections.len().saturating_sub(1);
    let mut y = None;
    let mut was: Option<(f32, f32)> = None;
    for (n, s) in ir.sections.iter().enumerate() {
        let mut blocks = make.blocks(&s.elements);
        if n == last && !make.notes.is_empty() {
            blocks.push(Block::Rule);
            blocks.append(&mut make.notes);
        }
        let mut paper = sheet(s.page_setup.as_ref(), Some(s));
        // headers and footers, which push the text away when they are high
        let (head_at, foot_at) = s.page_setup.as_ref().map_or((36.0, 36.0), |p| (p.header_distance_twips as f32 * TWIP, p.footer_distance_twips as f32 * TWIP));
        let width = paper.w - paper.left - paper.right;
        let mut side = |h: &Option<HeaderFooter>| -> Option<(Vec<Piece>, f32)> {
            let b = make.blocks(&h.as_ref()?.content);
            let p = set.blocks(&b, width, paper.h / 4.0, white, false);
            let high = p.iter().map(|p| p.h + p.gap).sum();
            p.iter().any(|p| !p.ops.is_empty()).then_some((p, high))
        };
        let heads = [side(&s.header), side(&s.first_page_header), side(&s.even_page_header)];
        let feet = [side(&s.footer), side(&s.first_page_footer), side(&s.even_page_footer)];
        let most = |l: &[Option<(Vec<Piece>, f32)>; 3]| l.iter().flatten().map(|h| h.1).fold(0.0, f32::max).min(paper.h / 4.0);
        let (head_high, foot_high) = (most(&heads), most(&feet));
        if head_high > 0.0 {
            paper.top = paper.top.max(head_at + head_high + 6.0);
        }
        if foot_high > 0.0 {
            paper.bottom = paper.bottom.max(foot_at + foot_high + 6.0);
        }
        let pieces = set.blocks(&blocks, paper.column(), paper.room(), white, true);
        let go_on = if s.break_type == office_oxide::ir::SectionBreakType::Continuous && was == Some((paper.w, paper.h)) { y } else { None };
        let first = book.pages.len();
        y = Some(book.fill(n, &paper, &pieces, go_on));
        was = Some((paper.w, paper.h));
        for p in first..book.pages.len() {
            // the first page of the section, one with an even number, any other
            let pick = |l: &'_ [Option<(Vec<Piece>, f32)>; 3], has: bool| if p == first && has && go_on.is_none() { 1 } else if (p + 1) % 2 == 0 && l[2].is_some() { 2 } else { 0 };
            let page = &mut book.pages[p];
            if let Some((pieces, _)) = &heads[pick(&heads, s.first_page_header.is_some())] {
                stamp(page, pieces, paper.left, head_at);
            }
            if let Some((pieces, high)) = &feet[pick(&feet, s.first_page_footer.is_some())] {
                stamp(page, pieces, paper.left, paper.h - foot_at - high);
            }
        }
        sections.push(blocks);
        if book.pages.len() > MOST {
            break;
        }
    }
    (sections, book)
}

fn stamp(page: &mut pdf::Page, pieces: &[Piece], x: f32, mut y: f32) {
    for p in pieces {
        y += p.gap;
        page.ops.extend(p.ops.iter().filter(|o| !matches!(o, Op::Head { .. })).map(|o| o.moved(x, y)));
        y += p.h;
    }
}

// ---- presentations

struct Place {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
}

/// All sizes and distances smaller, for text that is too much for its box
fn shrink(blocks: &mut [Block], f: f32) {
    for b in blocks {
        if let Block::Para(p) = b {
            p.runs.iter_mut().for_each(|r| r.size *= f);
            if let Some((m, hang)) = &mut p.marker {
                m.size *= f;
                *hang *= f;
            }
            for v in [&mut p.left, &mut p.right, &mut p.first, &mut p.before, &mut p.after] {
                *v *= f;
            }
            if let Spacing::Exact(h) | Spacing::Least(h) = &mut p.line {
                *h *= f;
            }
        } else if let Block::Table(t) = b {
            t.rows.iter_mut().flatten().for_each(|c| shrink(&mut c.blocks, f));
        }
    }
}

/// Puts blocks into a box. at: 0 at its top, 0.5 in the middle, 1 at its end
fn fit(set: &mut Setter, blocks: &[Block], b: &Place, at: f32, paper: Rgb, ops: &mut Vec<Op>) {
    let mut now = blocks.to_vec();
    let mut size = 1.0;
    loop {
        let pieces = set.blocks(&now, b.w.max(20.0), b.h.max(20.0), paper, false);
        let high: f32 = pieces.iter().map(|p| p.h + p.gap).sum();
        // a table brings some space of its own
        if high <= b.h + 14.0 || size < 0.42 {
            let mut y = b.y + ((b.h - high) * at).max(0.0);
            for (n, p) in pieces.iter().enumerate() {
                y += if n == 0 { 0.0 } else { p.gap };
                ops.extend(p.ops.iter().map(|o| o.moved(b.x, y)));
                y += p.h;
            }
            return;
        }
        shrink(&mut now, 0.9);
        size *= 0.9;
    }
}

fn is_title(p: Option<&PlaceholderInfo>) -> bool {
    matches!(p.and_then(|p| p.ph_type.as_deref()), Some("title" | "ctrTitle"))
}

fn real(p: Option<&ShapePosition>) -> Option<Place> {
    let p = p.filter(|p| p.cx > 0 && p.cy > 0)?;
    Some(Place { x: p.x as f32 * EMU, y: p.y as f32 * EMU, w: p.cx as f32 * EMU, h: p.cy as f32 * EMU })
}

/// Where the layout of the slide, or the master, has a place like this
fn inherited(doc: &PptxDocument, layout: Option<usize>, want: &PlaceholderInfo) -> Option<Place> {
    let layout = doc.layouts.get(layout?)?;
    let master = layout.master_index.and_then(|m| doc.masters.get(m));
    let kind = |p: &PlaceholderInfo| match p.ph_type.as_deref() {
        Some("title" | "ctrTitle") => 1,
        Some("dt") => 3,
        Some("ftr") => 4,
        Some("sldNum") => 5,
        _ => 2,
    };
    let find = |shapes: &[Shape], same: &dyn Fn(&PlaceholderInfo) -> bool| {
        shapes.iter().find_map(|s| match s {
            Shape::AutoShape(a) if a.placeholder.as_ref().is_some_and(same) => real(a.position.as_ref()),
            _ => None,
        })
    };
    let by_number = |p: &PlaceholderInfo| p.idx.is_some() && p.idx == want.idx;
    let by_kind = |p: &PlaceholderInfo| kind(p) == kind(want);
    find(&layout.shapes, &by_number)
        .or_else(|| find(&layout.shapes, &|p| by_kind(p) && p.ph_type == want.ph_type))
        .or_else(|| find(&layout.shapes, &by_kind))
        .or_else(|| find(&master?.shapes, &by_kind))
}

struct Item {
    place: Option<Place>,
    blocks: Vec<Block>,
    title: bool,
    at: f32,
    inset: f32,
}

fn collect(doc: &PptxDocument, n: usize, shapes: &[Shape], make: &mut Maker, out: &mut Vec<Item>, deep: u8) {
    let layout = doc.slides[n].layout_index;
    for s in shapes {
        match s {
            Shape::Group(g) if deep < 30 => collect(doc, n, &g.children, make, out, deep + 1),
            Shape::AutoShape(a) => {
                let Some(body) = &a.text_body else { continue };
                let ph = a.placeholder.as_ref();
                // the date, the number and what else is at the foot of every slide
                if matches!(ph.and_then(|p| p.ph_type.as_deref()), Some("dt" | "sldNum" | "ftr")) {
                    continue;
                }
                let mut elements = Vec::new();
                convert_text_body(body, &mut elements);
                let title = is_title(ph);
                make.size = if title { 40.0 } else { 18.0 };
                let mut blocks = make.blocks(&elements);
                if blocks.iter().all(|b| matches!(b, Block::Para(p) if p.text().trim().is_empty())) {
                    continue;
                }
                if title {
                    for b in &mut blocks {
                        if let Block::Para(p) = b {
                            p.level = 1;
                            p.marker = None;
                        }
                    }
                }
                let place = real(a.position.as_ref()).or_else(|| ph.and_then(|p| inherited(doc, layout, p)));
                let shape = ph.is_none() && a.position.is_some();
                let at = match ph.and_then(|p| p.ph_type.as_deref()) {
                    Some("ctrTitle") => 1.0,
                    Some("title") => 0.5,
                    _ => if shape && !a.name.starts_with("Text") { 0.5 } else { 0.0 },
                };
                out.push(Item { place, blocks, title, at, inset: 7.2 });
            }
            Shape::Picture(p) => {
                let data = p.embed_rid.as_deref().and_then(|r| doc.slide_picture(n, r)).and_then(|b| b.bytes()).map(|b| b.to_vec());
                let i = IrImage { alt_text: p.alt_text.clone(), data, ..Default::default() };
                let mut blocks = make.blocks(&[Element::Image(i)]);
                sized(&mut blocks, p.position.as_ref(), p.format.as_deref());
                out.push(Item { place: real(p.position.as_ref()), blocks, title: false, at: 0.0, inset: 0.0 });
            }
            Shape::GraphicFrame(f) => {
                make.size = 18.0;
                let place = real(f.position.as_ref());
                match &f.content {
                    GraphicContent::Table(t) => {
                        let mut blocks = make.blocks(&[convert_pptx_table(t)]);
                        if let (Some(Block::Table(t)), Some(p)) = (blocks.first_mut(), &place) {
                            let n = t.rows.first().map_or(1, |r| r.iter().map(|c| c.cols).sum::<usize>()).max(1);
                            t.widths = vec![p.w / n as f32; n];
                            let high = p.h / t.rows.len().max(1) as f32;
                            t.heights.iter_mut().for_each(|h| *h = high * 0.96);
                            t.header = 0;
                            t.rows.iter_mut().flatten().for_each(|c| c.middle = 0.5);
                        }
                        out.push(Item { place, blocks, title: false, at: 0.0, inset: 0.0 });
                    }
                    // the words of charts and diagrams, which are not drawn
                    GraphicContent::Text(lines) => {
                        let blocks: Vec<Block> = lines.iter().filter(|l| !l.trim().is_empty())
                            .map(|l| Block::Para(Para { runs: vec![Run { text: l.to_string(), size: 14.0, ..Run::default() }], after: 3.0, ..Para::default() })).collect();
                        if !blocks.is_empty() {
                            let line = Some((0.75, [0xC4, 0xCC, 0xD0]));
                            let w = place.as_ref().map_or(300.0, |p| p.w);
                            let cell = crate::blocks::Cell { blocks, cols: 1, rows: 1, edges: Some([line; 4]), width: w, ..Default::default() };
                            let t = crate::blocks::Table { rows: vec![vec![cell]], heights: vec![place.as_ref().map_or(0.0, |p| p.h * 0.96)], widths: vec![w], pad: 8.0, frame: true, ..Default::default() };
                            out.push(Item { place, blocks: vec![Block::Table(t)], title: false, at: 0.0, inset: 0.0 });
                        }
                    }
                    GraphicContent::OleObject(o) => {
                        if let Some(d) = &o.preview_data {
                            let mut blocks = make.blocks(&[Element::Image(IrImage { data: Some(d.to_vec()), alt_text: o.name.clone(), ..Default::default() })]);
                            sized(&mut blocks, f.position.as_ref(), o.preview_format.as_deref());
                            out.push(Item { place, blocks, title: false, at: 0.0, inset: 0.0 });
                        }
                    }
                    GraphicContent::Unknown => {}
                }
            }
            _ => {}
        }
    }
}

fn sized(blocks: &mut [Block], p: Option<&ShapePosition>, kind: Option<&str>) {
    if let Some(Block::Image(i)) = blocks.first_mut() {
        if let Some(p) = real(p) {
            (i.w, i.h) = (p.w, p.h);
        }
        i.kind = kind.unwrap_or("").trim_start_matches('.').to_uppercase();
    }
}

/// The notes of the speaker, on a strip of paper below the slide
fn put_notes(set: &mut Setter, book: &mut Book, section: usize, blocks: &mut Vec<Block>, mut notes: Vec<Block>, word: &str, w: f32, h: f32) {
    if notes.iter().all(|b| matches!(b, Block::Para(p) if p.text().trim().is_empty())) {
        return;
    }
    let head = Block::Para(Para { runs: vec![Run { text: word.to_string(), size: 11.0, bold: true, color: Some([0x50, 0x5C, 0x64]), ..Run::default() }], before: 6.0, after: 3.0, ..Para::default() });
    notes.insert(0, head);
    let gray = [0xF4, 0xF6, 0xF7];
    let pieces = set.blocks(&notes, w - 72.0, 10_000.0, gray, false);
    let high: f32 = pieces.iter().map(|p| p.h + p.gap).sum::<f32>() + 24.0;
    let Some(page) = book.pages.last_mut() else { return };
    page.ops.push(Op::Fill { x: 0.0, y: h, w, h: high, color: gray });
    page.ops.push(Op::Line { x0: 0.0, y0: h, x1: w, y1: h, width: 0.75, color: [0xC4, 0xCC, 0xD0] });
    page.h = h + high;
    stamp(page, &pieces, 36.0, h + 10.0);
    let n = blocks.len();
    blocks.append(&mut notes);
    if let Some(parts) = book.parts.last_mut() {
        parts.extend((n..blocks.len()).map(|b| (section, b, 0, u32::MAX)));
    }
}

fn slides(doc: &PptxDocument, set: &mut Setter, word: &str) -> (Vec<Vec<Block>>, Book) {
    let (mut sections, mut book) = (Vec::new(), Book::default());
    let size = |v: i64, d: f32| if v > 0 { (v as f32 * EMU).clamp(72.0, 4032.0) } else { d };
    let (w, h) = doc.presentation.slide_size.as_ref().map_or((720.0, 540.0), |s| (size(s.cx, 720.0), size(s.cy, 540.0)));
    let mut make = Maker::new(18.0, Some("Calibri"), 0.0);
    for (n, s) in doc.slides.iter().enumerate().take(MOST) {
        let mut items = Vec::new();
        collect(doc, n, &s.shapes, &mut make, &mut items, 0);
        book.start(n, w, h);
        let paper = s.background_rgb.unwrap_or([255; 3]);
        let mut ops = vec![Op::Fill { x: 0.0, y: 0.0, w, h, color: paper }];
        // those without a place share what is free below the title
        let mut free = h * 0.22;
        for i in &mut items {
            if i.place.is_none() {
                let high = if i.title { h * 0.16 } else { (h * 0.95 - free).max(40.0) };
                i.place = Some(Place { x: w * 0.06, y: if i.title { h * 0.04 } else { free }, w: w * 0.88, h: high });
                if !i.title {
                    free += high / 2.0;
                }
            }
        }
        for i in &items {
            if let Some(p) = &i.place {
                let b = Place { x: p.x + i.inset, y: p.y + i.inset / 2.0, w: p.w - 2.0 * i.inset, h: p.h - i.inset };
                fit(set, &i.blocks, &b, i.at, paper, &mut ops);
            }
        }
        if let Some(p) = book.pages.last_mut() {
            p.ops = ops;
        }
        // read the title first, and the rest from the top
        items.sort_by(|a, b| {
            let key = |i: &Item| i.place.as_ref().map_or((0.0, 0.0), |p| ((p.y / 12.0).floor(), p.x));
            b.title.cmp(&a.title).then(key(a).partial_cmp(&key(b)).unwrap_or(std::cmp::Ordering::Equal))
        });
        let mut blocks: Vec<Block> = items.into_iter().flat_map(|i| i.blocks).collect();
        if let Some(parts) = book.parts.last_mut() {
            parts.extend((0..blocks.len()).map(|b| (n, b, 0, u32::MAX)));
        }
        if let Some(body) = &s.notes {
            let mut elements = Vec::new();
            convert_text_body(body, &mut elements);
            make.size = 12.0;
            let notes = make.blocks(&elements);
            put_notes(set, &mut book, n, &mut blocks, notes, word, w, h);
        }
        sections.push(blocks);
    }
    (sections, book)
}

/// PowerPoint 97 to 2003: what is on the slides is known, but not where
fn old_slides(ir: &DocumentIR, set: &mut Setter, word: &str) -> (Vec<Vec<Block>>, Book) {
    let (mut sections, mut book) = (Vec::new(), Book::default());
    let mut make = Maker::new(18.0, Some("Arial"), 0.0);
    for (n, s) in ir.sections.iter().enumerate().take(MOST) {
        let paper = sheet(s.page_setup.as_ref(), None);
        let (w, h) = if s.page_setup.is_some() { (paper.w, paper.h) } else { (720.0, 540.0) };
        book.start(n, w, h);
        let back = s.background_rgb.unwrap_or([255; 3]);
        let mut ops = vec![Op::Fill { x: 0.0, y: 0.0, w, h, color: back }];
        let mut blocks = make.blocks(&s.elements);
        for b in &mut blocks {
            if let Block::Para(p) = b {
                p.after = p.after.max(4.0);
            }
        }
        let title = blocks.iter().take_while(|b| matches!(b, Block::Para(p) if p.level > 0)).count().min(1);
        let top = Place { x: w * 0.06, y: h * 0.05, w: w * 0.88, h: h * 0.16 };
        // a slide with nothing but a title and a line or two is one that opens a talk
        let opens = title > 0 && blocks.len() <= title + 2 && blocks[title..].iter().all(|b| matches!(b, Block::Para(p) if p.align == crate::blocks::Align::Center));
        let y = if opens { h * 0.5 } else if title > 0 { h * 0.24 } else { h * 0.06 };
        fit(set, &blocks[..title], &Place { y: if opens { h * 0.3 } else { top.y }, ..top }, if opens { 1.0 } else { 0.5 }, back, &mut ops);
        fit(set, &blocks[title..], &Place { x: w * 0.06, y, w: w * 0.88, h: h * 0.95 - y }, 0.0, back, &mut ops);
        if let Some(p) = book.pages.last_mut() {
            p.ops = ops;
        }
        if let Some(parts) = book.parts.last_mut() {
            parts.extend((0..blocks.len()).map(|b| (n, b, 0, u32::MAX)));
        }
        if let Some(e) = &s.speaker_notes {
            let size = std::mem::replace(&mut make.size, 12.0);
            let notes = make.blocks(e);
            make.size = size;
            put_notes(set, &mut book, n, &mut blocks, notes, word, w, h);
        }
        sections.push(blocks);
    }
    (sections, book)
}
