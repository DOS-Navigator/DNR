//! A document as this program lays it out: paragraphs, tables and pictures, one after the other.
//! office_oxide delivers a richer tree, and every kind of file a slightly different one.

use std::rc::Rc;

use office_oxide::ir::{self, Element, InlineContent, ListStyle, ParagraphAlignment};

use crate::numbers::{Label, take};
use crate::pdf::Rgb;

#[derive(Clone, Default)]
pub struct Run {
    pub text: String,
    pub size: f32,
    pub family: Option<Rc<str>>,
    pub bold: bool,
    pub italic: bool,
    pub under: bool,
    pub strike: bool,
    pub color: Option<Rgb>,
    pub back: Option<Rgb>,
    /// of the size, up
    pub raise: f32,
    pub link: Option<Rc<str>>,
}

#[derive(Clone, Copy, Default, PartialEq)]
pub enum Align {
    #[default]
    Left,
    Center,
    Right,
    Both,
}

#[derive(Clone, Copy)]
pub enum Spacing {
    Times(f32),
    Exact(f32),
    Least(f32),
}

pub type Edge = Option<(f32, Rgb)>;

#[derive(Clone)]
pub struct Para {
    pub runs: Vec<Run>,
    pub align: Align,
    pub left: f32,
    pub right: f32,
    pub first: f32,
    pub before: f32,
    pub after: f32,
    pub line: Spacing,
    pub tabs: Vec<(f32, Align)>,
    pub back: Option<Rgb>,
    pub over: Edge,
    pub below: Edge,
    /// a bullet or number, and how far left of the text it stands
    pub marker: Option<(Run, f32)>,
    /// of a heading, from 1
    pub level: u8,
    pub keep: bool,
    pub apart: bool, // begins a page
    pub name: Option<Rc<str>>, // where a "#name" link leads
}

impl Default for Para {
    fn default() -> Self {
        Para {
            runs: Vec::new(), align: Align::Left, left: 0.0, right: 0.0, first: 0.0, before: 0.0, after: 0.0, line: Spacing::Times(1.0), tabs: Vec::new(),
            back: None, over: None, below: None, marker: None, level: 0, keep: false, apart: false, name: None,
        }
    }
}

impl Para {
    pub fn text(&self) -> String {
        self.runs.iter().map(|r| r.text.as_str()).collect()
    }
}

#[derive(Clone, Default)]
pub struct Cell {
    pub blocks: Vec<Block>,
    pub cols: usize,
    pub rows: usize,
    pub back: Option<Rgb>,
    /// left, top, right, bottom
    pub edges: Option<[Edge; 4]>,
    pub middle: f32, // 0 top, 0.5 middle, 1 bottom
    pub width: f32,
}

#[derive(Clone, Default)]
pub struct Table {
    pub rows: Vec<Vec<Cell>>,
    pub heights: Vec<f32>,
    pub header: usize,
    pub widths: Vec<f32>,
    pub edges: Option<[Edge; 4]>,
    pub inner: Option<[Edge; 2]>, // between columns, between rows
    pub pad: f32,
    pub align: Align,
    /// only a frame around something else
    pub frame: bool,
}

#[derive(Clone)]
pub struct Image {
    pub data: Option<Rc<Vec<u8>>>,
    pub kind: String,
    pub w: f32,
    pub h: f32,
    pub name: String,
    pub link: Option<Rc<str>>,
    pub align: Align,
}

#[derive(Clone)]
pub enum Block {
    Para(Para),
    Table(Table),
    Image(Image),
    Rule,
    Page,
    Column,
}

/// How headings look where the document does not say it with the heading itself
#[derive(Clone, Default)]
pub struct Look {
    pub size: f32,
    pub color: Option<Rgb>,
    pub family: Option<Rc<str>>,
    pub bold: bool,
    pub italic: bool,
}

pub struct Maker {
    pub size: f32,
    pub family: Option<Rc<str>>,
    pub after: f32,
    pub looks: Vec<Look>,
    /// footnotes and the like, which follow at the end
    pub notes: Vec<Block>,
    /// the numbers of a Word file, in its order
    pub labels: std::collections::VecDeque<Label>,
    known: std::collections::HashMap<String, Rc<str>>,
}

const TWIP: f32 = 1.0 / 20.0;
const EMU: f32 = 1.0 / 12700.0;

fn align(a: &Option<ParagraphAlignment>) -> Align {
    match a {
        Some(ParagraphAlignment::Center) => Align::Center,
        Some(ParagraphAlignment::Right) => Align::Right,
        Some(ParagraphAlignment::Justify | ParagraphAlignment::Distribute) => Align::Both,
        _ => Align::Left,
    }
}

fn edge(l: &Option<ir::BorderLine>) -> Edge {
    let l = l.as_ref()?;
    if l.style == ir::BorderStyle::None {
        return None;
    }
    // eighths of a point
    Some((l.size.map_or(0.5, |s| s as f32 / 8.0).clamp(0.25, 6.0), l.color.unwrap_or([0, 0, 0])))
}

fn edges(b: &ir::TableBorder) -> [Edge; 4] {
    [edge(&b.left), edge(&b.top), edge(&b.right), edge(&b.bottom)]
}

pub fn number(style: &ListStyle, n: u32) -> String {
    let roman = |mut n: u32| {
        let mut s = String::new();
        for (v, t) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
            while n >= v && s.len() < 40 {
                s.push_str(t);
                n -= v;
            }
        }
        s
    };
    let alpha = |n: u32| {
        let n = n.max(1) - 1;
        String::from((b'a' + (n % 26) as u8) as char).repeat((n / 26 + 1).min(9) as usize)
    };
    match style {
        ListStyle::LowerRoman => roman(n),
        ListStyle::UpperRoman => roman(n).to_uppercase(),
        ListStyle::LowerAlpha => alpha(n),
        ListStyle::UpperAlpha => alpha(n).to_uppercase(),
        _ => n.to_string(),
    }
}

impl Maker {
    pub fn new(size: f32, family: Option<&str>, after: f32) -> Maker {
        let looks = [16.0, 14.0, 12.5, 11.5, 11.0, 11.0, 11.0, 11.0, 11.0].iter().map(|s| Look { size: *s, bold: true, ..Look::default() }).collect();
        Maker { size, family: family.map(Rc::from), after, looks, notes: Vec::new(), labels: Default::default(), known: Default::default() }
    }

    fn name(&mut self, s: &str) -> Rc<str> {
        if let Some(r) = self.known.get(s) {
            return r.clone();
        }
        let r: Rc<str> = s.into();
        self.known.insert(s.to_string(), r.clone());
        r
    }

    fn runs(&mut self, content: &[InlineContent]) -> Vec<Run> {
        let mut out: Vec<Run> = Vec::new();
        for c in content {
            match c {
                InlineContent::Text(t) => {
                    if t.text.is_empty() {
                        continue;
                    }
                    let caps = t.all_caps || t.small_caps;
                    let size = t.font_size_half_pt.map_or(self.size, |s| s as f32 / 2.0).clamp(1.0, 400.0);
                    out.push(Run {
                        text: if caps { t.text.to_uppercase() } else { t.text.clone() },
                        size: if t.small_caps { size * 0.8 } else { size },
                        family: t.font_name.as_deref().map(|n| self.name(n)).or_else(|| self.family.clone()),
                        bold: t.bold,
                        italic: t.italic,
                        under: t.underline.as_ref().is_some_and(|u| *u != ir::UnderlineStyle::None),
                        strike: t.strikethrough,
                        color: t.color,
                        back: t.highlight,
                        raise: match t.vertical_align {
                            Some(ir::VerticalAlign::Superscript) => 0.33,
                            Some(ir::VerticalAlign::Subscript) => -0.14,
                            _ => 0.0,
                        },
                        link: t.hyperlink.as_deref().filter(|u| !u.is_empty()).map(|u| self.name(u)),
                    });
                }
                InlineContent::LineBreak => match out.last_mut() {
                    Some(r) => r.text.push('\n'),
                    None => out.push(Run { text: "\n".into(), size: self.size, family: self.family.clone(), ..Run::default() }),
                },
                InlineContent::FootnoteRef(r) | InlineContent::EndnoteRef(r) => {
                    let end = matches!(c, InlineContent::EndnoteRef(_));
                    let mark = r.marker.clone().unwrap_or_else(|| r.note_id.to_string());
                    let size = out.last().map_or(self.size, |r| r.size);
                    let link = self.name(&format!("#{}note{}", if end { "end" } else { "foot" }, r.note_id));
                    out.push(Run { text: mark, size, family: self.family.clone(), raise: 0.33, link: Some(link), ..Run::default() });
                }
                _ => {}
            }
        }
        out
    }

    /// The blocks of a list of elements
    pub fn blocks(&mut self, elements: &[Element]) -> Vec<Block> {
        let mut out = Vec::new();
        self.put(elements, 0.0, &mut out, 0);
        out
    }

    fn put(&mut self, elements: &[Element], indent: f32, out: &mut Vec<Block>, deep: u8) {
        if deep > 40 {
            return;
        }
        for e in elements {
            match e {
                Element::Heading(h) => {
                    let level = h.level.clamp(1, 9);
                    let mut runs = self.runs(&h.content);
                    let look = self.looks[level as usize - 1].clone();
                    for r in &mut runs {
                        // what the heading says of itself counts, if it says more than the text around it does
                        if (r.size - self.size).abs() < 0.1 || r.size < look.size {
                            r.size = look.size;
                        }
                        r.bold |= look.bold;
                        r.italic |= look.italic;
                        r.color = r.color.or(look.color);
                        if look.family.is_some() {
                            r.family = look.family.clone();
                        }
                    }
                    if runs.iter().all(|r| r.text.trim().is_empty()) {
                        continue;
                    }
                    let text: String = runs.iter().map(|r| r.text.as_str()).collect();
                    let label = take(&mut self.labels, &text).filter(|l| !l.mark.trim().is_empty());
                    out.push(Block::Para(Para {
                        runs,
                        level,
                        keep: true,
                        align: align(&h.alignment),
                        left: indent + h.indent_left_twips.unwrap_or(0) as f32 * TWIP,
                        right: h.indent_right_twips.unwrap_or(0) as f32 * TWIP,
                        first: h.first_line_indent_twips.unwrap_or(0) as f32 * TWIP,
                        before: h.space_before_twips.map_or(12.0, |s| s as f32 * TWIP).min(200.0),
                        after: h.space_after_twips.map_or(4.0, |s| s as f32 * TWIP).min(200.0),
                        line: spacing(&h.line_spacing),
                        back: h.background_color,
                        ..Para::default()
                    }));
                    if let (Some(l), Some(Block::Para(p))) = (label, out.last_mut()) {
                        numbered(p, &l.mark, indent + l.left, l.hang, self.size);
                    }
                }
                Element::Paragraph(p) => {
                    let runs = self.runs(&p.content);
                    let after = p.space_after_twips.map_or(self.after, |s| s as f32 * TWIP).min(200.0);
                    out.push(Block::Para(Para {
                        runs,
                        align: align(&p.alignment),
                        left: indent + (p.indent_left_twips.unwrap_or(0) as f32 * TWIP).max(-indent),
                        right: p.indent_right_twips.unwrap_or(0) as f32 * TWIP,
                        first: p.first_line_indent_twips.unwrap_or(0) as f32 * TWIP,
                        before: (p.space_before_twips.unwrap_or(0) as f32 * TWIP).min(200.0),
                        after,
                        line: spacing(&p.line_spacing),
                        tabs: p.tabs.iter().map(|t| (t.position_twips as f32 * TWIP, match t.alignment {
                            ir::TabAlignment::Center => Align::Center,
                            ir::TabAlignment::Right | ir::TabAlignment::Decimal => Align::Right,
                            _ => Align::Left,
                        })).collect(),
                        back: p.background_color,
                        over: p.border.as_ref().and_then(|b| edge(&b.top)),
                        below: p.border.as_ref().and_then(|b| edge(&b.bottom)),
                        keep: p.keep_with_next,
                        apart: p.page_break_before,
                        ..Para::default()
                    }));
                }
                Element::List(l) => self.list(l, indent, out, deep, &mut Vec::new()),
                Element::Table(t) => out.push(Block::Table(self.table(t, deep))),
                Element::Image(i) => {
                    // its paragraph is there too, empty, and has its place on the page
                    let mut place = Align::Left;
                    if let Some(Block::Para(p)) = out.last() {
                        if p.runs.is_empty() {
                            place = p.align;
                            if p.marker.is_none() {
                                out.pop();
                            }
                        }
                    }
                    let mut b = self.image(i);
                    b.align = place;
                    // two in one paragraph
                    if let (Some(Block::Image(before)), Align::Left) = (out.last(), place) {
                        b.align = before.align;
                    }
                    out.push(Block::Image(b));
                }
                Element::TextBox(b) => {
                    let mut inside = Vec::new();
                    self.put(&b.content, 0.0, &mut inside, deep + 1);
                    if let [Block::Image(_)] = inside.as_slice() {
                        out.append(&mut inside);
                    } else if !inside.is_empty() {
                        let line = Some((0.5, [0xB0, 0xB0, 0xB0]));
                        let width = b.width_emu.map_or(0.0, |w| w as f32 * EMU);
                        let cell = Cell { blocks: inside, cols: 1, rows: 1, edges: Some([line; 4]), width, ..Cell::default() };
                        out.push(Block::Table(Table { rows: vec![vec![cell]], heights: vec![0.0], widths: vec![width], pad: 5.0, frame: true, ..Table::default() }));
                    }
                }
                Element::ThematicBreak => out.push(Block::Rule),
                Element::PageBreak => out.push(Block::Page),
                Element::ColumnBreak => out.push(Block::Column),
                Element::Footnote(n) | Element::Endnote(n) => {
                    let end = matches!(e, Element::Endnote(_));
                    let mut inside = Vec::new();
                    self.put(&n.content, 0.0, &mut inside, deep + 1);
                    let mark = n.marker.clone().unwrap_or_else(|| n.id.to_string());
                    if let Some(Block::Para(p)) = inside.first_mut() {
                        p.runs.iter_mut().for_each(|r| r.size = r.size.min(self.size * 0.9));
                        p.marker = Some((Run { text: mark, size: self.size * 0.9, family: self.family.clone(), ..Run::default() }, 18.0));
                        p.left += 18.0;
                        p.name = Some(format!("{}note{}", if end { "end" } else { "foot" }, n.id).into());
                    }
                    self.notes.append(&mut inside);
                }
                Element::CodeBlock(c) => {
                    let family = self.name("Courier New");
                    for line in c.content.lines() {
                        out.push(Block::Para(Para {
                            runs: vec![Run { text: line.into(), size: self.size * 0.9, family: Some(family.clone()), ..Run::default() }],
                            left: indent, back: Some([0xF4, 0xF4, 0xF4]), ..Para::default()
                        }));
                    }
                }
                _ => {}
            }
        }
    }

    fn image(&mut self, i: &ir::Image) -> Image {
        let (mut w, mut h) = (i.display_width_emu.unwrap_or(0) as f32 * EMU, i.display_height_emu.unwrap_or(0) as f32 * EMU);
        if w < 1.0 || h < 1.0 {
            (w, h) = (0.0, 0.0); // as big as it is
        }
        Image {
            data: i.data.clone().map(Rc::new),
            kind: i.format.as_ref().map_or(String::new(), |f| format!("{f:?}").to_uppercase()),
            w,
            h,
            name: i.alt_text.clone().unwrap_or_default().trim().to_string(),
            link: i.hyperlink.as_deref().filter(|u| !u.is_empty()).map(|u| self.name(u)),
            align: Align::Left,
        }
    }

    fn list(&mut self, l: &ir::List, indent: f32, out: &mut Vec<Block>, deep: u8, above: &mut Vec<u32>) {
        if deep > 40 {
            return;
        }
        let mut n = l.start_number.unwrap_or(1);
        let mut count = 0; // those with a number
        for item in &l.items {
            let mut inside = Vec::new();
            self.put(&item.content, 0.0, &mut inside, deep + 1);
            // Word's own bullet styles are bullets, whatever a damaged definition says
            let bullet = !l.ordered || matches!(item.content.first(), Some(Element::Paragraph(p)) if p.style.as_deref().is_some_and(|s| s.starts_with("List Bullet")));
            let style = l.style.clone().unwrap_or(if bullet { ListStyle::Bullet } else { ListStyle::Decimal });
            if !bullet {
                n = l.start_number.unwrap_or(1).saturating_add(count);
                count += 1;
            }
            above.push(n);
            let mark = if bullet {
                match style {
                    ListStyle::Dash => "\u{2013}".into(),
                    ListStyle::Square => "\u{25AA}".into(),
                    ListStyle::Circle => "o".into(),
                    _ => (if deep % 2 == 0 { "\u{2022}" } else { "\u{2013}" }).to_string(),
                }
            } else {
                match &l.marker_pattern {
                    Some(p) => {
                        let mut s = p.clone();
                        for (i, v) in above.iter().enumerate() {
                            let v = if i + 1 == above.len() { number(&style, *v) } else { v.to_string() };
                            s = s.replace(&format!("%{}", i + 1), &v);
                        }
                        s
                    }
                    None => number(&style, n) + ".",
                }
            };
            let mut first = true;
            let mut place: Option<(f32, f32)> = None; // of the text, and how far left the number is
            for mut b in inside {
                if let (Block::Para(p), true) = (&mut b, first) {
                    if let Some(l) = take(&mut self.labels, &p.text()) {
                        place = Some((indent + l.left, l.hang));
                        p.first = 0.0;
                        numbered(p, &l.mark, indent + l.left, l.hang, self.size);
                        first = false;
                        out.push(b);
                        continue;
                    }
                }
                if let (Block::Para(p), Some((left, _))) = (&mut b, place) {
                    p.left = left;
                    p.first = 0.0;
                } else if let Block::Para(p) = &mut b {
                    let size = p.runs.first().map_or(self.size, |r| r.size);
                    // "List Bullet 2" is one step further in
                    let deeper = match item.content.first() {
                        Some(Element::Paragraph(q)) if deep == 0 => q.style.as_deref().filter(|s| s.starts_with("List ")).and_then(|s| s.chars().last()?.to_digit(10)).map_or(0, |d| d.saturating_sub(1)),
                        _ => 0,
                    };
                    let step = (size * 1.05).max(18.0);
                    let indent = indent * step / 18.0 + deeper as f32 * step;
                    // some files give the place of the text, others leave it to the reader
                    let own = p.left;
                    p.left = if own > 1.0 && indent < 1.0 { own } else { indent + own + step };
                    let hang = if p.first < 0.0 { -p.first } else { step };
                    p.first = 0.0;
                    if first {
                        let like = p.runs.first().cloned().unwrap_or(Run { size: self.size, family: self.family.clone(), ..Run::default() });
                        p.marker = Some((Run { text: mark.clone(), link: None, under: false, strike: false, back: None, raise: 0.0, ..like }, hang.min(p.left)));
                        first = false;
                    }
                }
                out.push(b);
            }
            if let Some(sub) = &item.nested {
                self.list(sub, place.map_or(indent + 18.0, |p| p.0), out, deep + 1, above);
            }
            above.pop();
        }
    }

    fn table(&mut self, t: &ir::Table, deep: u8) -> Table {
        let after = std::mem::replace(&mut self.after, 0.0);
        let mut out = Table {
            widths: t.column_widths_twips.iter().map(|w| *w as f32 * TWIP).collect(),
            edges: t.border.as_ref().map(edges),
            inner: t.border.as_ref().map(|b| [edge(&b.inside_v), edge(&b.inside_h)]),
            pad: t.cell_padding_twips.map_or(5.0, |p| p as f32 * TWIP).clamp(1.0, 30.0),
            align: match t.alignment {
                Some(ir::TableAlignment::Center) => Align::Center,
                Some(ir::TableAlignment::Right) => Align::Right,
                _ => Align::Left,
            },
            ..Table::default()
        };
        for (n, r) in t.rows.iter().enumerate() {
            if (r.is_header || r.repeat_as_header) && out.header == n && n < 4 {
                out.header = n + 1;
            }
            out.heights.push(r.height_twips.map_or(0.0, |h| h as f32 * TWIP).min(600.0));
            let mut row = Vec::new();
            for c in &r.cells {
                let mut blocks = Vec::new();
                self.put(&c.content, 0.0, &mut blocks, deep + 1);
                if c.text_align.is_some() {
                    for b in &mut blocks {
                        if let Block::Para(p) = b {
                            p.align = align(&c.text_align);
                        }
                    }
                }
                row.push(Cell {
                    blocks,
                    cols: c.col_span.clamp(1, 1000) as usize,
                    rows: c.row_span.clamp(1, 60000) as usize,
                    back: c.background_color,
                    edges: c.border.as_ref().map(edges),
                    middle: match c.vertical_align {
                        Some(ir::CellVerticalAlign::Center) => 0.5,
                        Some(ir::CellVerticalAlign::Bottom) => 1.0,
                        _ => 0.0,
                    },
                    width: c.width_twips.unwrap_or(0) as f32 * TWIP,
                });
            }
            out.rows.push(row);
        }
        self.after = after;
        out
    }
}

fn spacing(s: &Option<ir::LineSpacing>) -> Spacing {
    match s {
        Some(ir::LineSpacing::Auto(n)) => Spacing::Times((*n as f32 / 240.0).clamp(0.5, 5.0)),
        Some(ir::LineSpacing::Multiple(n)) => Spacing::Times((*n as f32 / 240.0).clamp(0.5, 5.0)),
        Some(ir::LineSpacing::Exact(n)) => Spacing::Exact((*n as f32 * TWIP).clamp(1.0, 300.0)),
        Some(ir::LineSpacing::AtLeast(n)) => Spacing::Least((*n as f32 * TWIP).clamp(0.0, 300.0)),
        None => Spacing::Times(1.0),
    }
}

/// Puts a number or bullet in front of a paragraph
fn numbered(p: &mut Para, mark: &str, left: f32, hang: f32, size: f32) {
    let mark: String = mark.chars().map(|c| if ('\u{F000}'..='\u{F0FF}').contains(&c) { '\u{2022}' } else { c }).collect();
    let like = p.runs.first().cloned().unwrap_or(Run { size, ..Run::default() });
    let run = Run { link: None, under: false, strike: false, back: None, raise: 0.0, text: mark, ..like };
    p.left = left;
    p.first = 0.0;
    if run.text.trim().is_empty() {
        return;
    }
    if hang > 1.0 {
        p.marker = Some((run, hang));
    } else {
        // it stands in the first line like a word
        p.first = -hang;
        p.runs.insert(0, Run { text: run.text.clone() + "  ", ..run });
    }
}
