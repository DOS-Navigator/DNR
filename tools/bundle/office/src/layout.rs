//! Puts blocks on pages: breaks lines, sizes tables, turns pages.

use std::rc::Rc;

use crate::blocks::{Align, Block, Cell, Edge, Image, Para, Run, Spacing, Table};
use crate::font::{Fonts, Pick};
use crate::pdf::{Op, Page, Pictures, Places, Rgb};

const GRID: Edge = Some((0.5, [0xB4, 0xBC, 0xC2]));
const LINK: Rgb = [0x0B, 0x57, 0xA4];

/// Something that is not divided: a line, a row of a table, a picture
#[derive(Clone, Default)]
pub struct Piece {
    pub h: f32,
    /// space above it, which the top of a page does not need
    pub gap: f32,
    pub ops: Vec<Op>,
    pub keep: bool,
    pub turn: Turn,
    /// what of the document it is, for the terminal: block, and characters or rows of it
    pub part: Option<(usize, u32, u32)>,
    pub name: Option<Rc<str>>,
    /// rows that are repeated when a table goes on
    pub again: Option<Rc<Vec<Piece>>>,
}

#[derive(Clone, Copy, Default, PartialEq)]
pub enum Turn {
    #[default]
    No,
    Page,
    Column,
}

pub struct Setter<'a> {
    pub fonts: &'a mut Fonts,
    pub pictures: &'a mut Pictures,
    pub word_picture: String,
}

struct Glyph {
    c: char,
    run: usize,
    face: usize,
    g: u16,
    w: f32,
}

fn is_rtl(c: char) -> bool {
    matches!(c as u32, 0x590..=0x8FF | 0xFB1D..=0xFDFF | 0xFE70..=0xFEFF)
}

fn is_ideograph(c: char) -> bool {
    matches!(c as u32, 0x2E80..=0xA4CF | 0xAC00..=0xD7A3 | 0xF900..=0xFAFF | 0xFE30..=0xFE4F | 0xFF00..=0xFF60 | 0x20000..=0x3FFFF)
}

fn light(c: Rgb) -> f32 {
    let f = |v: u8| {
        let v = f32::from(v) / 255.0;
        if v <= 0.03928 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2])
}

/// The colour, unless it cannot be read on this paper. That happens where the shape behind the text is not known.
fn readable(c: Option<Rgb>, paper: Rgb) -> Rgb {
    let p = light(paper);
    let plain = if p > 0.35 { [0, 0, 0] } else { [255, 255, 255] };
    let Some(c) = c else { return plain };
    let (a, b) = (light(c).max(p), light(c).min(p));
    if (a + 0.05) / (b + 0.05) < 1.5 { plain } else { c }
}

/// The places of glyphs for eyes that read from the left: an order of their numbers
fn seen_order(g: &[Glyph]) -> Option<(Vec<usize>, bool)> {
    if !g.iter().any(|g| is_rtl(g.c)) {
        return None;
    }
    let kind = |c: char| if is_rtl(c) { Some(true) } else if c.is_alphanumeric() { Some(false) } else { None };
    let base = g.iter().find_map(|g| if g.c.is_numeric() { None } else { kind(g.c) }).unwrap_or(false);
    let mut dir: Vec<Option<bool>> = g.iter().map(|g| kind(g.c)).collect();
    let mut i = 0;
    while i < dir.len() {
        if dir[i].is_some() {
            i += 1;
            continue;
        }
        let e = (i..dir.len()).find(|j| dir[*j].is_some()).unwrap_or(dir.len());
        let (a, b) = (if i > 0 { dir[i - 1] } else { Some(base) }, if e < dir.len() { dir[e] } else { Some(base) });
        dir[i..e].fill(if a == b { a } else { Some(base) });
        i = e;
    }
    let mut order: Vec<usize> = (0..g.len()).collect();
    if base {
        order.reverse();
    }
    let mut i = 0;
    while i < order.len() {
        let e = (i..order.len()).find(|j| dir[order[*j]] != dir[order[i]]).unwrap_or(order.len());
        if dir[order[i]] != Some(base) {
            order[i..e].reverse();
        }
        i = e;
    }
    Some((order, base))
}

fn mirrored(c: char) -> char {
    match c {
        '(' => ')', ')' => '(', '[' => ']', ']' => '[', '{' => '}', '}' => '{', '<' => '>', '>' => '<', '«' => '»', '»' => '«',
        _ => c,
    }
}

impl Setter<'_> {
    fn glyphs(&mut self, runs: &[Run]) -> (Vec<Glyph>, Vec<Pick>) {
        let picks: Vec<Pick> = runs.iter().map(|r| self.fonts.pick(r.family.as_deref(), r.bold, r.italic)).collect();
        let mut out = Vec::new();
        for (n, r) in runs.iter().enumerate() {
            let size = if r.raise != 0.0 { r.size * 0.65 } else { r.size };
            for c in r.text.chars() {
                let c = match c {
                    '\u{A0}' | '\u{2007}' | '\u{202F}' => '\u{A0}',
                    '\u{2011}' => '-',
                    '\r' | '\u{B}' => '\n',
                    // symbol fonts, which mostly draw bullets
                    '\u{F000}'..='\u{F0FF}' => '\u{2022}',
                    c => c,
                };
                if c == '\n' || c == '\t' || c == '\u{AD}' || matches!(c, '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}' | '\u{FEFF}' | '\u{FE00}'..='\u{FE0F}') || c.is_control() {
                    out.push(Glyph { c, run: n, face: picks[n].face, g: u16::MAX, w: 0.0 });
                    continue;
                }
                let (face, g) = self.fonts.glyph(picks[n].face, c);
                out.push(Glyph { c, run: n, face, g, w: self.fonts.faces[face].advance(g) * size });
            }
        }
        (out, picks)
    }

    /// Draws glyphs from x on, all on one line. Returns where they end.
    #[expect(clippy::too_many_arguments)]
    fn draw(&mut self, g: &[Glyph], runs: &[Run], picks: &[Pick], order: Option<&[usize]>, x: f32, y: f32, space: f32, paper: Rgb, ops: &mut Vec<Op>) -> f32 {
        let mut at = x;
        let mut i = 0;
        let n = g.len();
        let pos = |i: usize| order.map_or(i, |o| o[i]);
        while i < n {
            let a = &g[pos(i)];
            if a.g == u16::MAX {
                i += 1;
                continue;
            }
            let r = &runs[a.run];
            let size = if r.raise != 0.0 { r.size * 0.65 } else { r.size };
            let from = at;
            let mut list = Vec::new();
            while i < n {
                let b = &g[pos(i)];
                if b.g == u16::MAX {
                    i += 1;
                    continue;
                }
                if b.run != a.run || b.face != a.face {
                    break;
                }
                let mut id = b.g;
                let mut c = b.c;
                if order.is_some() && mirrored(c) != c && is_rtl(g.iter().find(|g| g.c.is_alphabetic()).map_or(' ', |g| g.c)) {
                    c = mirrored(c);
                    id = self.fonts.glyph(b.face, c).1;
                }
                let w = b.w + if b.c == ' ' { space } else { 0.0 };
                self.fonts.faces[b.face].used.entry(id).or_insert(c);
                list.push((id, w));
                at += w;
                i += 1;
            }
            let base = y - r.raise * r.size;
            let paper = r.back.unwrap_or(paper);
            let color = readable(r.color.or(r.link.is_some().then_some(LINK)), paper);
            if let Some(b) = r.back {
                ops.push(Op::Fill { x: from, y: y - r.size * 0.9, w: at - from, h: r.size * 1.15, color: b });
            }
            let own = a.face == picks[a.run].face;
            ops.push(Op::Text { x: from, y: base, face: a.face, size, thick: if own { picks[a.run].thick } else { r.bold }, slant: if own { picks[a.run].slant } else { r.italic }, color, glyphs: Rc::new(list) });
            let line = |y: f32| Op::Line { x0: from, y0: y, x1: at, y1: y, width: (size * 0.06).max(0.4), color };
            if r.under || r.link.is_some() && r.raise == 0.0 {
                ops.push(line(base + size * 0.12));
            }
            if r.strike {
                ops.push(line(base - size * 0.28));
            }
            if let Some(u) = &r.link {
                ops.push(Op::Link { x: from, y: y - r.size * 0.95, w: at - from, h: r.size * 1.25, url: u.clone() });
            }
        }
        at
    }

    pub fn para(&mut self, p: &Para, width: f32, paper: Rgb, block: Option<usize>) -> Vec<Piece> {
        let paper = p.back.unwrap_or(paper);
        let (g, picks) = self.glyphs(&p.runs);
        let left = p.left.clamp(-36.0, width * 0.8);
        let right = width - p.right.clamp(0.0, width * 0.5);
        let right = right.max(left + 20.0);
        let mut out: Vec<Piece> = Vec::new();
        let mut from = 0;
        let fallback = p.runs.first().or(p.marker.as_ref().map(|m| &m.0)).map_or(11.0, |r| r.size);
        loop {
            // how far this line goes
            let start = if out.is_empty() { left + p.first.clamp(-left.max(0.0) - 36.0, width * 0.5) } else { left };
            let mut x = start;
            let mut cut = None; // after a space or a hyphen
            let mut e = from;
            let mut hard = false;
            let mut tabs: Vec<(usize, f32)> = Vec::new();
            while e < g.len() {
                let c = g[e].c;
                if c == '\n' {
                    hard = true;
                    break;
                }
                if c == '\t' {
                    let stop = p.tabs.iter().find(|t| t.0 > x + 0.5 && t.0 <= right + 1.0).copied().unwrap_or(((x / 36.0 + 1.001).floor() * 36.0, Align::Left));
                    let rest: f32 = g[e + 1..].iter().take_while(|g| g.c != '\t' && g.c != '\n').map(|g| g.w).sum();
                    let to = match stop.1 {
                        Align::Center => stop.0 - rest / 2.0,
                        Align::Right => stop.0 - rest,
                        _ => stop.0,
                    };
                    let to = to.max(x + 2.0);
                    if to > right && e > from {
                        cut = Some(e + 1);
                        e += 1;
                        break;
                    }
                    tabs.push((e, to));
                    x = to;
                    cut = Some(e + 1);
                    e += 1;
                    continue;
                }
                if x + g[e].w > right + 0.01 && c != ' ' && e > from {
                    break;
                }
                x += g[e].w;
                e += 1;
                if c == ' ' || matches!(c, '-' | '\u{2010}' | '\u{2013}' | '\u{2014}' | '/' | '\u{AD}' | '\u{200B}') && e < g.len() && g[e].c.is_alphabetic() {
                    cut = Some(e);
                } else if is_ideograph(c) && g.get(e).is_some_and(|n| !matches!(n.c, '、' | '。' | '，' | '．' | '）' | '」' | '』' | '！' | '？' | '：' | '；' | ')' | ',' | '.')) {
                    cut = Some(e);
                } else if g.get(e).is_some_and(|n| is_ideograph(n.c)) {
                    cut = Some(e);
                }
            }
            let last = hard || e >= g.len();
            if !last {
                if let Some(c) = cut.filter(|c| *c > from) {
                    e = c;
                }
            }
            tabs.retain(|t| t.0 < e);
            let mut end = e;
            while end > from && g[end - 1].c == ' ' {
                end -= 1;
            }
            let line = &g[from..end];

            // how high it is
            let (mut up, mut down) = (0.0f32, 0.0f32);
            let mut tall = |face: usize, size: f32| {
                let f = &self.fonts.faces[face];
                up = up.max(f.ascent * size);
                down = down.max(f.descent * size);
            };
            for l in line {
                tall(l.face, p.runs[l.run].size);
            }
            if line.is_empty() {
                let r = g.get(from.min(g.len().saturating_sub(1))).map_or(0, |g| g.run);
                tall(picks.get(r).map_or(0, |p| p.face), p.runs.get(r).map_or(fallback, |r| r.size));
            }
            let natural = up + down;
            let h = match p.line {
                Spacing::Times(t) => natural * t,
                Spacing::Exact(h) => h,
                Spacing::Least(h) => natural.max(h),
            };
            let base = (h - natural).max(if matches!(p.line, Spacing::Exact(_)) { h - natural } else { 0.0 }) + up;

            let mut piece = Piece { h, keep: p.keep, part: block.map(|b| (b, from as u32, e as u32)), ..Piece::default() };
            if let Some(b) = p.back {
                piece.ops.push(Op::Fill { x: left - 2.0, y: 0.0, w: right - left + 4.0, h: h + 0.3, color: b });
            }
            if out.is_empty() {
                piece.gap = p.before;
                piece.name = p.name.clone();
                if p.level > 0 {
                    let title: String = p.text().split_whitespace().collect::<Vec<_>>().join(" ").chars().take(200).collect();
                    piece.ops.push(Op::Head { y: 0.0, level: p.level, title: title.into() });
                }
                if p.apart {
                    piece.turn = Turn::Page;
                }
                if let Some((m, hang)) = &p.marker {
                    let (mg, mp) = self.glyphs(std::slice::from_ref(m));
                    let w: f32 = mg.iter().map(|g| g.w).sum();
                    // a wide number goes to the left, not into the text
                    let x = (left - hang).min(left - w - 2.0).max(-36.0);
                    self.draw(&mg, std::slice::from_ref(m), &mp, None, x, base, 0.0, paper, &mut piece.ops);
                }
            }
            let wide: f32 = if tabs.is_empty() { line.iter().map(|g| g.w).sum() } else { x - start };
            let order = seen_order(line);
            let rtl = order.as_ref().is_some_and(|o| o.1);
            let room = right - start - wide;
            let spaces = line.iter().filter(|g| g.c == ' ').count();
            let (mut x, mut space) = (start, 0.0);
            if tabs.is_empty() {
                match p.align {
                    Align::Center => x += room / 2.0,
                    Align::Right if !rtl => x += room,
                    Align::Left | Align::Right if rtl => x += if p.align == Align::Left { room } else { 0.0 },
                    Align::Both if !last && spaces > 0 && room > 0.0 => space = room / spaces as f32,
                    Align::Both if rtl => x += room,
                    _ => {}
                }
                self.draw(line, &p.runs, &picks, order.as_ref().map(|o| o.0.as_slice()), x, base, space, paper, &mut piece.ops);
            } else {
                let mut a = from;
                for t in tabs.iter().copied().chain([(end, 0.0)]) {
                    let part = &g[a.min(t.0)..t.0];
                    self.draw(part, &p.runs, &picks, seen_order(part).as_ref().map(|o| o.0.as_slice()), x, base, 0.0, paper, &mut piece.ops);
                    a = t.0 + 1;
                    x = t.1;
                }
            }
            out.push(piece);
            from = if hard { e + 1 } else { e };
            if from >= g.len() && !(hard && from == g.len() && from > 0) {
                break;
            }
            if from > g.len() || hard && from == g.len() {
                break;
            }
        }
        let n = out.len();
        if let Some((w, c)) = p.over {
            out[0].ops.push(Op::Line { x0: left, y0: 0.0, x1: right, y1: 0.0, width: w, color: c });
        }
        let end = &mut out[n - 1];
        if let Some((w, c)) = p.below {
            end.h += 2.0;
            end.ops.push(Op::Line { x0: left, y0: end.h, x1: right, y1: end.h, width: w, color: c });
        }
        end.h += p.after;
        // no lonely first or last line
        if n > 1 {
            out[0].keep = true;
            out[n - 2].keep = true;
        }
        out
    }

    pub fn image(&mut self, i: &Image, width: f32, most: f32, block: Option<usize>) -> Vec<Piece> {
        let id = i.data.as_ref().and_then(|d| self.pictures.add(d));
        let (mut w, mut h) = (i.w, i.h);
        if w == 0.0 {
            // as many points as an ordinary screen gives its pixels
            (w, h) = id.map_or((180.0, 60.0), |id| (self.pictures.list[id].w as f32 * 0.75, self.pictures.list[id].h as f32 * 0.75));
        }
        let small = (width / w).min(most / h).min(1.0);
        w *= small;
        h *= small;
        let x = match i.align {
            Align::Center => (width - w) / 2.0,
            Align::Right => width - w,
            _ => 0.0,
        };
        let mut p = Piece { h: h + 4.0, part: block.map(|b| (b, 0, 1)), ..Piece::default() };
        match id {
            Some(id) => p.ops.push(Op::Picture { x, y: 0.0, w, h, id }),
            None => {
                // it says what is missing
                p.ops.push(Op::Fill { x, y: 0.0, w, h, color: [0xF2, 0xF4, 0xF5] });
                let c = [0xC4, 0xCC, 0xD0];
                for (a, b, d, e) in [(0.0, 0.0, w, 0.0), (0.0, h, w, h), (0.0, 0.0, 0.0, h), (w, 0.0, w, h)] {
                    p.ops.push(Op::Line { x0: x + a, y0: b, x1: x + d, y1: e, width: 0.5, color: c });
                }
                let text = format!("{}{}", self.word_picture, if i.kind.is_empty() { String::new() } else { format!(" ({})", i.kind) });
                let note = Para {
                    runs: vec![Run { text: if i.name.is_empty() { text } else { format!("{text}: {}", i.name) }, size: 9.0, color: Some([0x50, 0x5C, 0x64]), ..Run::default() }],
                    align: Align::Center,
                    ..Para::default()
                };
                let lines = self.para(&note, (w - 8.0).max(30.0), [255; 3], None);
                let tall: f32 = lines.iter().map(|l| l.h).sum();
                let mut y = ((h - tall) / 2.0).max(0.0);
                for l in lines.iter().take_while(|l| l.h <= h) {
                    p.ops.extend(l.ops.iter().map(|o| o.moved(x + 4.0, y)));
                    y += l.h;
                }
            }
        }
        if let Some(u) = &i.link {
            p.ops.push(Op::Link { x, y: 0.0, w, h, url: u.clone() });
        }
        vec![p]
    }

    /// The longest word and the longest line, as text would like to have them
    fn wishes(&mut self, blocks: &[Block]) -> (f32, f32) {
        let (mut least, mut most) = (8.0f32, 8.0f32);
        for b in blocks {
            match b {
                Block::Para(p) => {
                    let (g, _) = self.glyphs(&p.runs);
                    let (mut word, mut line) = (0.0f32, 0.0f32);
                    for g in &g {
                        if g.c == '\n' {
                            line = 0.0;
                        }
                        line += g.w;
                        if g.c == ' ' || g.c == '\n' || is_ideograph(g.c) { word = 0.0 } else { word += g.w }
                        least = least.max(word + p.left.max(0.0) + 1.0);
                        most = most.max(line + p.left.max(0.0) + p.right.max(0.0) + 1.0);
                    }
                }
                Block::Image(i) => {
                    let w = if i.w > 0.0 { i.w } else { 120.0 };
                    least = least.max(w.min(60.0));
                    most = most.max(w);
                }
                Block::Table(t) => {
                    let w: f32 = t.widths.iter().sum();
                    most = most.max(if w > 0.0 { w } else { 200.0 });
                    least = least.max(60.0);
                }
                _ => {}
            }
        }
        (least, most)
    }

    /// Where the cells of a table begin: (row, first column, cell)
    fn places(t: &Table) -> (Vec<Vec<usize>>, usize) {
        let mut busy: Vec<usize> = Vec::new(); // rows that a column is still taken for
        let mut out = Vec::new();
        for row in &t.rows {
            let mut at = 0;
            let mut cols = Vec::new();
            for c in row {
                while busy.get(at).is_some_and(|b| *b > 0) {
                    at += 1;
                }
                cols.push(at);
                if busy.len() < at + c.cols {
                    busy.resize(at + c.cols, 0);
                }
                busy[at..at + c.cols].iter_mut().for_each(|b| *b = c.rows);
                at += c.cols;
            }
            busy.iter_mut().for_each(|b| *b = b.saturating_sub(1));
            out.push(cols);
        }
        (out, busy.len().max(1))
    }

    fn columns(&mut self, t: &Table, places: &[Vec<usize>], n: usize, width: f32) -> Vec<f32> {
        let mut w = vec![0.0f32; n];
        if t.widths.len() >= n && t.widths.iter().take(n).all(|w| *w > 1.0) {
            w.copy_from_slice(&t.widths[..n]);
        } else {
            for (row, cols) in t.rows.iter().zip(places) {
                for (c, at) in row.iter().zip(cols) {
                    if c.cols == 1 && c.width > 1.0 {
                        w[*at] = w[*at].max(c.width);
                    }
                }
            }
        }
        if w.iter().any(|w| *w <= 1.0) {
            // from what is in them
            let (mut least, mut most) = (vec![10.0f32; n], vec![10.0f32; n]);
            for (row, cols) in t.rows.iter().zip(places).take(400) {
                for (c, at) in row.iter().zip(cols) {
                    let (a, b) = self.wishes(&c.blocks);
                    let k = c.cols as f32;
                    for i in *at..at + c.cols {
                        least[i] = least[i].max(((a + 2.0 * t.pad) / k).min(width));
                        if c.cols == 1 {
                            most[i] = most[i].max(b + 2.0 * t.pad);
                        }
                    }
                }
            }
            (0..n).for_each(|i| most[i] = most[i].max(least[i]));
            let (a, b): (f32, f32) = (least.iter().sum(), most.iter().sum());
            for i in 0..n {
                w[i] = if b <= width { most[i] } else if a >= width { least[i] * width / a } else { least[i] + (most[i] - least[i]) * (width - a) / (b - a) };
            }
        }
        let sum: f32 = w.iter().sum();
        if sum > width + 0.5 {
            w.iter_mut().for_each(|w| *w *= width / sum);
        }
        w
    }

    pub fn table(&mut self, t: &Table, width: f32, most: f32, paper: Rgb, block: Option<usize>) -> Vec<Piece> {
        let (places, n) = Self::places(t);
        let w = self.columns(t, &places, n, width);
        let total: f32 = w.iter().sum();
        let left = match t.align {
            Align::Center => (width - total) / 2.0,
            Align::Right => width - total,
            _ => 0.0,
        };
        let x: Vec<f32> = std::iter::once(left).chain(w.iter().scan(left, |s, w| { *s += w; Some(*s) })).collect();
        let pad = t.pad.min(total / n as f32 / 4.0);
        let above = 2.0;

        // the contents, and how high the rows have to be
        let mut inside: Vec<Vec<Vec<Piece>>> = Vec::new();
        let mut high = vec![0.0f32; t.rows.len()];
        let tall = |p: &[Piece]| p.iter().map(|p| p.h + p.gap).sum::<f32>() + 2.0 * above;
        for (r, (row, cols)) in t.rows.iter().zip(&places).enumerate() {
            let mut cells = Vec::new();
            for (c, at) in row.iter().zip(cols) {
                let room = x[(at + c.cols).min(n)] - x[*at] - 2.0 * pad;
                let pieces = self.blocks(&c.blocks, room.max(6.0), most, c.back.unwrap_or(paper), false);
                if c.rows == 1 {
                    high[r] = high[r].max(tall(&pieces));
                }
                cells.push(pieces);
            }
            high[r] = high[r].max(t.heights.get(r).copied().unwrap_or(0.0)).max(6.0);
            inside.push(cells);
        }
        for (r, (row, cells)) in t.rows.iter().zip(&inside).enumerate() {
            for (c, pieces) in row.iter().zip(cells).filter(|(c, _)| c.rows > 1) {
                let e = (r + c.rows).min(t.rows.len());
                let have: f32 = high[r..e].iter().sum();
                high[e - 1] += (tall(pieces) - have).max(0.0);
            }
        }

        let mut out: Vec<Piece> = Vec::new();
        let mut open = 0; // rows that belong to the one above
        for (r, (row, cells)) in t.rows.iter().zip(inside).enumerate() {
            let part = block.map(|b| (b, r as u32, r as u32 + 1));
            let spans = row.iter().map(|c| c.rows).max().unwrap_or(1).min(t.rows.len() - r);
            open = open.max(spans);
            let keep = open > 1 || r + 1 == t.header;
            open -= 1;
            // a row that does not fit on any page is divided between its lines
            let parts = if high[r] > most && spans == 1 { Self::divide(cells, most - 2.0 * above) } else { vec![(cells, high[r])] };
            let count = parts.len();
            for (k, (cells, h)) in parts.into_iter().enumerate() {
                let mut p = Piece { h, keep: keep && count == 1, part: part.filter(|_| k == 0), ..Piece::default() };
                for ((c, at), pieces) in row.iter().zip(&places[r]).zip(&cells) {
                    let (x0, x1) = (x[*at], x[(at + c.cols).min(n)]);
                    let e = (r + c.rows).min(t.rows.len());
                    let h = if c.rows > 1 { high[r..e].iter().sum() } else { h };
                    if let Some(b) = c.back {
                        p.ops.push(Op::Fill { x: x0, y: 0.0, w: x1 - x0, h, color: b });
                    }
                    let mut y = above + ((h - tall(pieces)) * c.middle).max(0.0);
                    for piece in pieces {
                        y += piece.gap;
                        p.ops.extend(piece.ops.iter().filter(|o| !matches!(o, Op::Head { .. })).map(|o| o.moved(x0 + pad, y)));
                        y += piece.h;
                    }
                    for (x0, y0, x1, y1, l) in self.edges(t, c, r, *at, n, e, x0, x1, h) {
                        if let Some((width, color)) = l {
                            p.ops.push(Op::Line { x0, y0, x1, y1, width, color });
                        }
                    }
                }
                out.push(p);
            }
        }
        // the heading rows come back on every page
        if t.header > 0 && t.header < t.rows.len() && out[..t.header].iter().map(|p| p.h).sum::<f32>() < most / 4.0 {
            let mut again: Vec<Piece> = out[..t.header].to_vec();
            again.iter_mut().for_each(|p| p.part = None);
            let again = Rc::new(again);
            out[t.header..].iter_mut().for_each(|p| p.again = Some(again.clone()));
        }
        if let Some(p) = out.last_mut() {
            p.keep = false;
            p.h += 8.0;
        }
        if let Some(p) = out.first_mut() {
            p.gap = 2.0;
        }
        out
    }

    #[expect(clippy::too_many_arguments)]
    fn edges(&self, t: &Table, c: &Cell, r: usize, at: usize, n: usize, e: usize, x0: f32, x1: f32, h: f32) -> [(f32, f32, f32, f32, Edge); 4] {
        let around = t.edges.unwrap_or([GRID; 4]);
        let inner = t.inner.unwrap_or([GRID; 2]);
        // where nothing at all is said, thin lines help the eye
        let own = c.edges.unwrap_or([
            if at == 0 { around[0] } else { inner[0] },
            if r == 0 { around[1] } else { inner[1] },
            if at + c.cols >= n { around[2] } else { inner[0] },
            if e >= t.rows.len() { around[3] } else { inner[1] },
        ]);
        [(x0, 0.0, x0, h, own[0]), (x0, 0.0, x1, 0.0, own[1]), (x1, 0.0, x1, h, own[2]), (x0, h, x1, h, own[3])]
    }

    fn divide(cells: Vec<Vec<Piece>>, room: f32) -> Vec<(Vec<Vec<Piece>>, f32)> {
        let n = cells.len();
        let mut out: Vec<(Vec<Vec<Piece>>, f32)> = Vec::new();
        for (c, pieces) in cells.into_iter().enumerate() {
            let (mut k, mut y) = (0, 0.0);
            for p in pieces {
                if y > 0.0 && y + p.h + p.gap > room {
                    k += 1;
                    y = 0.0;
                }
                y += p.h + p.gap;
                if out.len() <= k {
                    out.push((vec![Vec::new(); n], 6.0));
                }
                out[k].0[c].push(p);
                out[k].1 = out[k].1.max(y + 4.0);
            }
        }
        out
    }

    /// mark: the pieces remember which block they came from
    pub fn blocks(&mut self, blocks: &[Block], width: f32, most: f32, paper: Rgb, mark: bool) -> Vec<Piece> {
        let mut out = Vec::new();
        for (n, b) in blocks.iter().enumerate() {
            let block = mark.then_some(n);
            match b {
                Block::Para(p) => out.extend(self.para(p, width, paper, block)),
                Block::Table(t) if !t.rows.is_empty() => out.extend(self.table(t, width, most, paper, block)),
                Block::Table(_) => {}
                Block::Image(i) => out.extend(self.image(i, width, most, block)),
                Block::Rule => out.push(Piece {
                    h: 10.0,
                    ops: vec![Op::Line { x0: 0.0, y0: 5.0, x1: width, y1: 5.0, width: 0.75, color: [0xA0, 0xA8, 0xAE] }],
                    part: block.map(|b| (b, 0, 1)),
                    ..Piece::default()
                }),
                Block::Page => out.push(Piece { turn: Turn::Page, ..Piece::default() }),
                Block::Column => out.push(Piece { turn: Turn::Column, ..Piece::default() }),
            }
        }
        out
    }
}

/// The paper and where the text is on it
#[derive(Clone)]
pub struct Sheet {
    pub w: f32,
    pub h: f32,
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
    pub columns: usize,
    pub between: f32,
}

impl Sheet {
    pub fn column(&self) -> f32 {
        let n = self.columns as f32;
        ((self.w - self.left - self.right - self.between * (n - 1.0)) / n).max(30.0)
    }
    pub fn room(&self) -> f32 {
        (self.h - self.top - self.bottom).max(40.0)
    }
}

/// What of the document is on a page: section, block, from, to
pub type Part = (usize, usize, u32, u32);

#[derive(Default)]
pub struct Book {
    pub pages: Vec<Page>,
    pub parts: Vec<Vec<Part>>,
    pub places: Places,
    /// the section of each page, and its number within it
    pub from: Vec<(usize, usize)>,
}

impl Book {
    pub fn start(&mut self, section: usize, w: f32, h: f32) {
        let nth = self.from.iter().rev().take_while(|f| f.0 == section).count();
        self.pages.push(Page { w, h, ops: Vec::new() });
        self.parts.push(Vec::new());
        self.from.push((section, nth));
    }

    fn put(&mut self, section: usize, p: &Piece, x: f32, y: f32) {
        let n = self.pages.len() - 1;
        self.pages[n].ops.extend(p.ops.iter().map(|o| o.moved(x, y)));
        if let Some(name) = &p.name {
            self.places.entry(name.to_string()).or_insert((n, y));
        }
        if let Some((b, from, to)) = p.part {
            match self.parts[n].last_mut() {
                Some(l) if l.0 == section && l.1 == b && l.3 == from => l.3 = to,
                _ => self.parts[n].push((section, b, from, to)),
            }
        }
    }

    /// Fills pages with the pieces of a section. go_on: on the page of the one before, from there
    pub fn fill(&mut self, section: usize, sheet: &Sheet, pieces: &[Piece], go_on: Option<f32>) -> f32 {
        let (top, end) = (sheet.top, sheet.h - sheet.bottom);
        let step = sheet.column() + sheet.between;
        let mut column = 0;
        let mut y = match go_on {
            Some(y) if y + 40.0 < end => y,
            _ => {
                self.start(section, sheet.w, sheet.h);
                top
            }
        };
        let mut high = y; // where the columns of this page begin
        let mut fresh = go_on.is_none();
        let mut lowest = y;
        let mut i = 0;
        while i < pieces.len() {
            let p = &pieces[i];
            // everything that must stay together with the next
            let mut need = p.h + if fresh { 0.0 } else { p.gap };
            let mut j = i;
            while pieces[j].keep && j + 1 < pieces.len() && j - i < 40 && pieces[j + 1].turn == Turn::No {
                j += 1;
                need += pieces[j].h + pieces[j].gap;
            }
            if need > end - top {
                need = p.h + p.gap;
            }
            let turn = p.turn != Turn::No && !(fresh && p.turn == Turn::Page && y == top && self.pages.last().is_none_or(|p| p.ops.is_empty()));
            if turn || (y + need > end + 0.5 && !fresh) {
                lowest = lowest.max(y);
                if column + 1 < sheet.columns && p.turn != Turn::Page {
                    column += 1;
                } else {
                    column = 0;
                    self.start(section, sheet.w, sheet.h);
                    high = top;
                    lowest = top;
                }
                y = high;
                fresh = true;
                if let Some(again) = &p.again {
                    for a in again.iter() {
                        self.put(section, a, sheet.left + column as f32 * step, y);
                        y += a.h;
                    }
                }
            }
            if !fresh {
                y += p.gap;
            }
            self.put(section, p, sheet.left + column as f32 * step, y);
            y += p.h;
            if p.h > 0.0 {
                fresh = false;
            }
            i += 1;
        }
        lowest.max(y)
    }
}
