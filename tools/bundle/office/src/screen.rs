//! The same document in a grid of characters, for the terminal. Bold text and links are written as
//! escape sequences, the way ELinks writes them.

use std::rc::Rc;

use crate::blocks::{Align, Block, Para, Table};
use crate::layout::Part;
use crate::pdf::Places;

#[derive(Clone, PartialEq)]
struct Ch {
    c: char,
    bold: bool,
    link: Option<Rc<str>>,
}

type Line = Vec<Ch>;

pub fn columns(c: char) -> usize {
    match c as u32 {
        0x300..=0x36F | 0x200B..=0x200F | 0xFE00..=0xFE0F => 0,
        0x1100..=0x115F | 0x2E80..=0xA4CF | 0xAC00..=0xD7A3 | 0xF900..=0xFAFF | 0xFE30..=0xFE6F | 0xFF00..=0xFF60 | 0xFFE0..=0xFFE6 | 0x1F300..=0x1FAFF | 0x20000..=0x3FFFF => 2,
        _ => 1,
    }
}

fn wide(l: &[Ch]) -> usize {
    l.iter().map(|c| columns(c.c)).sum()
}

fn plain(s: &str, bold: bool) -> Line {
    s.chars().map(|c| Ch { c, bold, link: None }).collect()
}

pub struct Screen<'a> {
    pub places: &'a Places,
    pub picture: &'a str,
}

impl Screen<'_> {
    /// The parts of the document that are on one page
    pub fn page(&self, sections: &[Vec<Block>], parts: &[Part], width: usize) -> String {
        let mut out: Vec<Line> = Vec::new();
        for (s, b, from, to) in parts {
            let Some(block) = sections.get(*s).and_then(|s| s.get(*b)) else { continue };
            // tables and headings stand apart from what is above
            let apart = match block {
                Block::Para(p) => p.level > 0 || *from == 0 && p.before + p.after > 3.0 && p.marker.is_none(),
                Block::Table(_) | Block::Image(_) => true,
                _ => false,
            };
            if apart && out.last().is_some_and(|l| !l.is_empty()) {
                out.push(Vec::new());
            }
            self.block(block, width, *from, *to, &mut out);
            if matches!(block, Block::Table(_)) {
                out.push(Vec::new());
            }
        }
        while out.last().is_some_and(Vec::is_empty) {
            out.pop();
        }
        let mut s = String::new();
        for l in &out {
            self.write(l, &mut s);
        }
        s
    }

    fn write(&self, l: &[Ch], s: &mut String) {
        let n = l.iter().rposition(|c| c.c != ' ').map_or(0, |n| n + 1);
        let (mut bold, mut link): (bool, Option<&Rc<str>>) = (false, None);
        for c in &l[..n] {
            if c.link.as_ref() != link {
                if link.is_some() {
                    s.push_str("\x1b]8;;\x1b\\");
                }
                link = c.link.as_ref();
                if let Some(u) = link {
                    let to = match u.strip_prefix('#') {
                        Some(name) => self.places.get(name).map(|(p, y)| format!("#{} {y:.0}", p + 1)),
                        None => Some(u.chars().filter(|c| !c.is_control()).collect()),
                    };
                    match to {
                        Some(t) => *s += &format!("\x1b]8;;{t}\x1b\\"),
                        None => link = None,
                    }
                }
            }
            if c.bold != bold {
                bold = c.bold;
                s.push_str(if bold { "\x1b[1m" } else { "\x1b[22m" });
            }
            s.push(c.c);
        }
        if link.is_some() {
            s.push_str("\x1b]8;;\x1b\\");
        }
        if bold {
            s.push_str("\x1b[22m");
        }
        s.push('\n');
    }

    fn block(&self, b: &Block, width: usize, from: u32, to: u32, out: &mut Vec<Line>) {
        match b {
            Block::Para(p) => self.para(p, width, from, to, out),
            Block::Table(t) => self.table(t, width, from as usize, to as usize, out),
            Block::Image(i) => {
                let name = if i.name.is_empty() { format!("[{}]", self.picture) } else { format!("[{}: {}]", self.picture, i.name) };
                let mut l = plain(&name.chars().take(width).collect::<String>(), false);
                l.iter_mut().for_each(|c| c.link = i.link.clone());
                out.push(l);
            }
            Block::Rule => out.push(plain(&"\u{2500}".repeat(width), false)),
            Block::Page | Block::Column => {}
        }
    }

    fn para(&self, p: &Para, width: usize, from: u32, to: u32, out: &mut Vec<Line>) {
        let mut text: Line = Vec::new();
        let mut raised = Vec::new(); // 10 to the 8th must not look like 108
        // big letters are bold ones here
        let title = p.runs.iter().all(|r| r.size >= 18.0 || r.text.trim().is_empty());
        for r in &p.runs {
            if r.raise > 0.0 && !text.is_empty() && r.text.chars().all(|c| c.is_ascii_digit() || c == '-') {
                raised.push(text.len());
            }
            for c in r.text.chars() {
                text.push(Ch { c, bold: r.bold || p.level > 0 || title, link: r.link.clone() });
            }
        }
        let (a, b) = ((from as usize).min(text.len()), (to as usize).min(text.len()));
        let mut text = text[a..b.max(a)].to_vec();
        for at in raised.into_iter().rev().filter(|n| *n > a && *n < b) {
            let up = Ch { c: '^', ..text[at - a].clone() };
            text.insert(at - a, up);
        }
        // about as far in as on paper
        let mut left = (p.left.max(0.0) / 9.0) as usize;
        let mut mark = String::new();
        if let Some((m, _)) = &p.marker {
            mark = m.text.trim().chars().map(|c| if ('\u{F000}'..='\u{F0FF}').contains(&c) { '\u{2022}' } else { c }).collect::<String>() + " ";
            left = left.max(mark.chars().count());
        }
        left = left.min(width / 3);
        let first = if p.marker.is_none() && from == 0 { ((p.left + p.first).max(0.0) / 9.0) as usize } else { left }.min(width / 3);
        let mut at = 0;
        let start = out.len();
        loop {
            let begin = if out.len() == start { first } else { left };
            let room = (width - begin).max(5);
            let (mut e, mut w, mut cut, mut hard) = (at, 0, None, false);
            let mut line: Line = Vec::new();
            let mut kept = 0; // how much of the line belongs to the cut
            while e < text.len() {
                let c = &text[e];
                let shown = match c.c {
                    '\n' | '\u{B}' => {
                        hard = true;
                        break;
                    }
                    '\t' => ' ',
                    '\u{A0}' | '\u{2007}' | '\u{202F}' => '\u{A0}',
                    '\u{AD}' | '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}' | '\u{FEFF}' | '\r' => {
                        e += 1;
                        continue;
                    }
                    '\u{F000}'..='\u{F0FF}' => '\u{2022}',
                    c if c.is_control() => ' ',
                    c => c,
                };
                let n = columns(shown);
                if w + n > room && shown != ' ' {
                    break;
                }
                line.push(Ch { c: if shown == '\u{A0}' { ' ' } else { shown }, ..c.clone() });
                w += n;
                if c.c == '\t' {
                    // to the next stop of the terminal
                    while (begin + w) % 8 != 0 && w < room {
                        line.push(Ch { c: ' ', ..c.clone() });
                        w += 1;
                    }
                }
                e += 1;
                if shown == ' ' || n == 2 || matches!(shown, '-' | '/' | '\u{2013}' | '\u{2014}') {
                    cut = Some(e);
                    kept = line.len();
                }
            }
            let last = e >= text.len();
            if !hard && !last {
                if let Some(c) = cut {
                    e = c;
                    line.truncate(kept);
                }
                if e == at {
                    e += 1; // a character wider than the window
                }
            }
            while line.last().is_some_and(|c| c.c == ' ') {
                line.pop();
            }
            let free = room.saturating_sub(wide(&line));
            let push = begin + match p.align {
                Align::Center => free / 2,
                Align::Right => free,
                _ => 0,
            };
            let mut l = plain(&" ".repeat(push), false);
            if out.len() == start && from == 0 && !mark.is_empty() {
                let n = mark.chars().count();
                if push >= n {
                    l.splice(push - n.., plain(&mark, false));
                }
            }
            l.append(&mut line);
            out.push(l);
            at = if hard { e + 1 } else { e };
            if at >= text.len() {
                break;
            }
        }
    }

    fn wishes(&self, blocks: &[Block]) -> (usize, usize) {
        let (mut least, mut most) = (1, 1);
        for b in blocks {
            match b {
                Block::Para(p) => {
                    let extra = p.marker.as_ref().map_or(0, |m| m.0.text.chars().count() + 1);
                    let t = p.text();
                    for l in t.split(['\n', '\u{B}']) {
                        most = most.max(l.chars().map(columns).sum::<usize>() + extra);
                        least = least.max(l.split([' ', '\t', '-', '/']).map(|w| w.chars().map(columns).sum::<usize>()).max().unwrap_or(0) + 1);
                    }
                }
                Block::Image(i) => {
                    most = most.max(self.picture.chars().count() + 4 + i.name.chars().count());
                    least = least.max(4);
                }
                Block::Table(_) => {
                    most = most.max(40);
                    least = least.max(12);
                }
                _ => {}
            }
        }
        (least, most.max(least))
    }

    fn table(&self, t: &Table, width: usize, from: usize, to: usize, out: &mut Vec<Line>) {
        let count = t.rows.len();
        if count == 1 && t.rows[0].len() == 1 && !t.frame {
            for b in &t.rows[0][0].blocks {
                self.block(b, width, 0, u32::MAX, out);
            }
            return;
        }
        // which cell is in each place of the grid: (row, number in the row)
        let mut grid: Vec<Vec<Option<(usize, usize)>>> = vec![Vec::new(); count];
        let mut n = 1;
        for (r, row) in t.rows.iter().enumerate() {
            let mut at = 0;
            for (k, c) in row.iter().enumerate() {
                while grid[r].get(at).is_some_and(Option::is_some) {
                    at += 1;
                }
                for g in grid[r..(r + c.rows).min(count)].iter_mut() {
                    if g.len() < at + c.cols {
                        g.resize(at + c.cols, None);
                    }
                    g[at..at + c.cols].fill(Some((r, k)));
                }
                at += c.cols;
                n = n.max(at);
            }
        }
        grid.iter_mut().for_each(|g| g.resize(n, None));

        let (mut least, mut most) = (vec![1usize; n], vec![1usize; n]);
        for (r, row) in t.rows.iter().enumerate().take(500) {
            for (k, c) in row.iter().enumerate() {
                if let (1, Some(at)) = (c.cols, grid[r].iter().position(|g| *g == Some((r, k)))) {
                    let (a, b) = self.wishes(&c.blocks);
                    least[at] = least[at].max(a);
                    most[at] = most[at].max(b);
                }
            }
        }
        let around = 3 * n + 1;
        if width < around + 3 * n {
            // too many columns for a grid: one line for each cell
            for row in &t.rows[from.min(count)..to.min(count)] {
                for c in row {
                    c.blocks.iter().for_each(|b| self.block(b, width, 0, u32::MAX, out));
                }
                out.push(Vec::new());
            }
            return;
        }
        let room = width - around;
        let (a, b): (usize, usize) = (least.iter().sum(), most.iter().sum());
        let mut w: Vec<usize> = if b <= room {
            most
        } else if a <= room {
            (0..n).map(|i| least[i] + (most[i] - least[i]) * (room - a) / (b - a)).collect()
        } else {
            (0..n).map(|i| (least[i] * room / a).max(3)).collect()
        };
        while w.iter().sum::<usize>() > room {
            let i = (0..n).max_by_key(|i| w[*i]).unwrap_or(0);
            w[i] -= 1;
        }

        let rows = from.min(count)..to.min(count);
        let mut before: Option<usize> = None; // the row above the line
        let mut was = 1;
        for r in rows.clone() {
            // what the cells that begin here say
            let mut texts: Vec<(usize, usize, Vec<Line>, Align)> = Vec::new();
            for (k, c) in t.rows[r].iter().enumerate() {
                let Some(at) = grid[r].iter().position(|g| *g == Some((r, k))) else { continue };
                let e = (at + c.cols).min(n);
                let inner = w[at..e].iter().sum::<usize>() + 3 * (e - at - 1);
                let mut lines = Vec::new();
                c.blocks.iter().for_each(|b| self.block(b, inner, 0, u32::MAX, &mut lines));
                while lines.last().is_some_and(Vec::is_empty) {
                    lines.pop();
                }
                if r < t.header {
                    lines.iter_mut().flatten().for_each(|c| c.bold = true);
                }
                texts.push((at, e, lines, Align::Left));
            }
            let high = texts.iter().map(|t| t.2.len()).max().unwrap_or(1).max(1);
            if before.is_none() || r <= t.header || high > 1 || was > 1 {
                out.push(self.border(&grid, &w, before, Some(r)));
            }
            for l in 0..high {
                let mut line = plain("\u{2502}", false);
                let mut at = 0;
                while at < n {
                    let mine = texts.iter().find(|t| t.0 == at);
                    let e = mine.map_or_else(|| (at + 1..n).find(|e| grid[r][*e].is_none() || grid[r][*e] != grid[r][at]).unwrap_or(n), |t| t.1);
                    let inner = w[at..e].iter().sum::<usize>() + 3 * (e - at - 1);
                    let text: Line = mine.and_then(|t| t.2.get(l)).cloned().unwrap_or_default();
                    let mut used = 0;
                    let text: Line = text.into_iter().take_while(|c| { used += columns(c.c); used <= inner }).collect();
                    let free = inner - wide(&text).min(inner);
                    line.extend(plain(" ", false));
                    line.extend(text);
                    line.extend(plain(&" ".repeat(free + 1), false));
                    line.extend(plain("\u{2502}", false));
                    at = e;
                }
                out.push(line);
            }
            before = Some(r);
            was = high;
        }
        if before.is_some() {
            out.push(self.border(&grid, &w, before, None));
        }
    }

    /// The line between two rows, or at an end
    fn border(&self, grid: &[Vec<Option<(usize, usize)>>], w: &[usize], up: Option<usize>, down: Option<usize>) -> Line {
        let n = w.len();
        // is there a wall left of column i, and a floor under column i
        let wall = |r: Option<usize>, i: usize| r.is_some_and(|r| i == 0 || i == n || grid[r][i].is_none() || grid[r][i] != grid[r][i - 1]);
        let floor = |i: usize| match (up, down) {
            (Some(a), Some(b)) => grid[a][i].is_none() || grid[a][i] != grid[b][i],
            _ => true,
        };
        let mut s = String::new();
        for i in 0..=n {
            let key = (wall(up, i), wall(down, i), i > 0 && floor(i - 1), i < n && floor(i));
            s.push(match key {
                (true, true, true, true) => '\u{253C}',
                (true, true, true, false) => '\u{2524}',
                (true, true, false, true) => '\u{251C}',
                (true, true, false, false) => '\u{2502}',
                (true, false, true, true) => '\u{2534}',
                (false, true, true, true) => '\u{252C}',
                (true, false, true, false) => '\u{2518}',
                (true, false, false, true) => '\u{2514}',
                (false, true, true, false) => '\u{2510}',
                (false, true, false, true) => '\u{250C}',
                (_, _, false, false) => ' ',
                _ => '\u{2500}',
            });
            if i < n {
                s.push_str(&(if floor(i) { "\u{2500}" } else { " " }).repeat(w[i] + 2));
            }
        }
        plain(&s, false)
    }
}
