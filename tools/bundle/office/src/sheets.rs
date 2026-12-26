//! Workbooks: the cells as Excel shows them, for a grid that is drawn elsewhere.

use std::fmt::Write;

use office_oxide::Document;
use office_oxide::core::theme::ColorRef;
use office_oxide::xls::{CellValue as OldValue, XlsDocument};
use office_oxide::xlsx::worksheet::HyperlinkTarget;
use office_oxide::xlsx::{CellRef, CellValue, SheetState, XlsxDocument};

use crate::pdf::Rgb;
use crate::screen::columns;

struct Cell {
    col: u32,
    text: String,
    /// l, r, c
    align: char,
    bold: bool,
    italic: bool,
    color: Option<Rgb>,
    back: Option<Rgb>,
    formula: Option<Box<str>>,
    number: Option<f64>,
}

#[derive(Default)]
struct Sheet {
    name: String,
    hidden: bool,
    chart: bool,
    /// by number, from 0
    rows: Vec<(u32, Vec<Cell>)>,
    /// how many characters a column needs
    widths: Vec<usize>,
    merged: Vec<(u32, u32, u32, u32)>,
    links: Vec<(u32, u32, u32, u32, String)>,
    notes: Vec<(u32, u32, String)>,
}

pub struct Workbook {
    sheets: Vec<Sheet>,
}

/// "B2:D9", or one cell
fn range(s: &str) -> Option<(u32, u32, u32, u32)> {
    let s = s.replace('$', "");
    let (a, b) = s.split_once(':').unwrap_or((&s, &s));
    let (a, b) = (CellRef::parse(a)?, CellRef::parse(b)?);
    Some((a.row, a.col, b.row, b.col))
}

fn note(author: Option<&str>, text: &str) -> String {
    match author.map(str::trim).filter(|a| !a.is_empty() && !text.starts_with(*a)) {
        Some(a) => format!("{a}: {}", text.trim()),
        None => text.trim().to_string(),
    }
}

impl Sheet {
    fn finish(&mut self) {
        self.rows.retain(|r| !r.1.is_empty());
        self.rows.sort_by_key(|r| r.0);
        let mut over = Vec::new();
        for (r, row) in &mut self.rows {
            row.sort_by_key(|c| c.col);
            for i in 0..row.len() {
                let c = &row[i];
                let n = c.col as usize;
                if n > 20_000 {
                    continue;
                }
                if self.widths.len() <= n {
                    self.widths.resize(n + 1, 0);
                }
                // what lies over several columns says nothing about the first of them
                if self.merged.iter().take(2000).any(|m| m.0 == *r && m.1 == c.col && m.3 > m.1) {
                    continue;
                }
                let mut w = c.text.lines().map(|l| l.chars().take(60).map(columns).sum()).max().unwrap_or(0);
                // a heading goes on over the empty cells beside it
                if c.align == 'l' && row.get(i + 1).is_some_and(|d| d.col > c.col + 1) || i > 0 && i + 1 == row.len() || row.len() == 1 {
                    over.push((n, w));
                    w = w.min(14);
                }
                self.widths[n] = self.widths[n].max(w);
            }
        }
        // nothing is in the way of the last column
        let last = self.widths.len().saturating_sub(1);
        for (n, w) in over {
            if n == last && n > 0 {
                self.widths[n] = self.widths[n].max(w);
            }
        }
    }

    /// Does the first row say what the columns are? It stays in sight then.
    fn headed(&self) -> bool {
        let Some((0, row)) = self.rows.first() else { return false };
        self.rows.len() > 2 && row.len() > 1 && !self.merged.iter().any(|m| m.0 == 0)
            && row.iter().enumerate().all(|(i, c)| c.col as usize == i && c.number.is_none() && !c.text.trim().is_empty() && c.text.chars().count() < 60)
            && self.rows[1].0 == 1 && self.rows[1].1.len() * 2 >= row.len()
    }

    fn filled(&self, r: u32, c: u32) -> bool {
        self.cell(r, c).is_some_and(|c| !c.text.is_empty())
    }

    fn cell(&self, r: u32, c: u32) -> Option<&Cell> {
        let row = &self.rows[self.rows.binary_search_by_key(&r, |r| r.0).ok()?].1;
        Some(&row[row.binary_search_by_key(&c, |c| c.col).ok()?])
    }

    fn size(&self) -> (u32, u32) {
        let edge = self.merged.iter().take(2000).fold((0, 0), |s, m| (s.0.max(m.2 + 1), s.1.max(m.3 + 1)));
        (self.rows.last().map_or(0, |r| r.0 + 1).max(edge.0).min(1 << 20), (self.widths.len() as u32).max(edge.1).min(1 << 14))
    }
}

fn new_kind(d: &XlsxDocument) -> Vec<Sheet> {
    let theme = d.theme.as_ref();
    let color = |c: &ColorRef| c.resolve_opt(theme).map(|c| c.0);
    d.worksheets.iter().map(|w| {
        let mut s = Sheet { name: w.name.clone(), hidden: w.state != SheetState::Visible, ..Sheet::default() };
        s.chart = matches!(w.kind, office_oxide::ir::SheetKind::Chart | office_oxide::ir::SheetKind::Dialog);
        s.merged = w.merged_cells.iter().filter_map(|m| range(m)).collect();
        for l in &w.hyperlinks {
            let (Some((a, b, c, d)), url) = (range(&l.cell_ref), match &l.target {
                HyperlinkTarget::External(u) => u.to_string(),
                HyperlinkTarget::Internal(p) => format!("#{p}"),
            }) else { continue };
            s.links.push((a, b, c, d, url));
        }
        for c in w.comments.iter() {
            if let Some((r, col, _, _)) = range(&c.cell_ref) {
                s.notes.push((r, col, note(c.author.as_deref(), &c.text)));
            }
        }
        for row in &w.rows {
            let mut cells = Vec::new();
            for c in &row.cells {
                let mut text = d.format_cell_value(c);
                let formula: Option<Box<str>> = c.formula().filter(|f| !f.is_empty()).map(|f| f.trim_start_matches('=').into());
                // no program has worked it out yet
                if let (true, Some(f)) = (text.is_empty(), &formula) {
                    text = format!("={f}");
                }
                let (mut bold, mut italic, mut fore, mut back) = (false, false, None, None);
                let mut align = match c.value {
                    CellValue::Number(_) | CellValue::Date(_) => 'r',
                    CellValue::Boolean(_) | CellValue::Error(_) => 'c',
                    _ => 'l',
                };
                if let (Some(st), Some(i)) = (&d.styles, c.style_index) {
                    if let Some(f) = st.font_for(i) {
                        (bold, italic) = (f.bold, f.italic);
                        fore = f.color.as_ref().and_then(color);
                    }
                    back = st.fill_for(i).and_then(|f| f.solid_color()).and_then(color);
                    align = match st.alignment_for(i).and_then(|a| a.horizontal.as_deref()) {
                        Some("left" | "justify" | "fill") => 'l',
                        Some("right") => 'r',
                        Some("center" | "centerContinuous" | "distributed") => 'c',
                        _ => align,
                    };
                }
                if text.is_empty() && formula.is_none() && back.is_none() {
                    continue;
                }
                let number = if let CellValue::Number(n) = c.value { Some(n) } else { None };
                cells.push(Cell { col: c.reference.col, text, align, bold, italic, color: fore, back, formula, number });
            }
            let n = row.cells.first().map_or(0, |c| c.reference.row);
            s.rows.push((n, cells));
        }
        s.finish();
        s
    }).collect()
}

fn old_kind(d: &XlsDocument) -> Vec<Sheet> {
    d.sheets.iter().map(|w| {
        let mut s = Sheet { name: w.name.clone(), hidden: w.hidden, ..Sheet::default() };
        s.chart = matches!(w.kind, office_oxide::ir::SheetKind::Chart | office_oxide::ir::SheetKind::Dialog);
        s.merged = w.merged_cells.iter().map(|m| (m.0.into(), m.2.into(), m.1.into(), m.3.into())).collect();
        s.links = w.hyperlinks.iter().map(|l| (l.row_first.into(), l.col_first.into(), l.row_last.into(), l.col_last.into(), l.target.clone())).collect();
        s.notes = w.comments.iter().map(|c| (c.row.into(), c.col.into(), note(c.author.as_deref(), &c.text))).collect();
        for (r, row) in w.rows.iter().enumerate() {
            let mut cells = Vec::new();
            for (c, v) in row.iter().enumerate() {
                let align = match v {
                    OldValue::Empty => continue,
                    OldValue::Number(_) => 'r',
                    OldValue::Bool(_) | OldValue::Error(_) => 'c',
                    OldValue::String(_) => 'l',
                };
                let text = w.display_text(r, c).map_or_else(|| v.as_text(), |t| t.into_owned());
                let number = if let OldValue::Number(n) = v { Some(*n) } else { None };
                cells.push(Cell { col: c as u32, text, align, bold: false, italic: false, color: None, back: None, formula: None, number });
            }
            s.rows.push((r as u32, cells));
        }
        s.finish();
        s
    }).collect()
}

fn clean(s: &str) -> String {
    s.chars().filter(|c| *c != '\r').map(|c| if c.is_control() { ' ' } else { c }).collect()
}

fn hex(c: Option<Rgb>) -> String {
    c.map_or("-".into(), |c| format!("{:02X}{:02X}{:02X}", c[0], c[1], c[2]))
}

impl Workbook {
    pub fn new(doc: &Document) -> Option<Workbook> {
        let sheets = match (doc.as_xlsx(), doc.as_xls()) {
            (Some(d), _) => new_kind(d),
            (_, Some(d)) => old_kind(d),
            _ => return None,
        };
        Some(Workbook { sheets })
    }

    pub fn count(&self) -> usize {
        self.sheets.len()
    }

    /// "rows columns flags name" for each sheet. Flags: h hidden, c a chart, t the first row is a heading, - none
    pub fn list(&self) -> String {
        self.sheets.iter().fold(String::new(), |mut o, s| {
            let (r, c) = s.size();
            let flags: String = [(s.hidden, 'h'), (s.chart, 'c'), (s.headed(), 't'), (true, '-')].iter().filter(|f| f.0).map(|f| f.1).collect();
            let _ = writeln!(o, "{r} {c} {flags} {}", clean(&s.name));
            o
        })
    }

    /// How many characters wide the columns would like to be
    pub fn widths(&self, sheet: usize) -> Option<String> {
        Some(self.sheets.get(sheet)?.widths.iter().map(usize::to_string).collect::<Vec<_>>().join(" "))
    }

    /// Lines "row column style colour paper text", and "m row column last-row last-column" for cells that are one.
    /// Style: l, r or c, then b for bold, i for italic, f with a formula, n with a note, u with a link.
    pub fn cells(&self, sheet: usize, r0: u32, c0: u32, rows: u32, cols: u32) -> Option<String> {
        let s = self.sheets.get(sheet)?;
        let (r1, c1) = (r0.saturating_add(rows), c0.saturating_add(cols));
        let mut o = String::new();
        for m in s.merged.iter().filter(|m| m.0 < r1 && m.2 >= r0 && m.1 < c1 && m.3 >= c0) {
            let _ = writeln!(o, "m {} {} {} {}", m.0, m.1, m.2, m.3);
            // it is seen when only its end is on the screen
            if m.0 < r0 || m.1 < c0 {
                if let Some(c) = s.cell(m.0, m.1) {
                    self.put(s, m.0, c, &mut o);
                }
            }
        }
        let from = s.rows.partition_point(|r| r.0 < r0);
        for (r, row) in s.rows[from..].iter().take_while(|r| r.0 < r1) {
            let at = row.partition_point(|c| c.col < c0);
            // text goes on into empty cells, so the last one before the screen counts too
            if let Some(c) = at.checked_sub(1).map(|a| &row[a]).filter(|c| c.align == 'l' && c.text.chars().count() > 8) {
                self.put(s, *r, c, &mut o);
            }
            row[at..].iter().take_while(|c| c.col < c1).for_each(|c| self.put(s, *r, c, &mut o));
        }
        Some(o)
    }

    fn put(&self, s: &Sheet, r: u32, c: &Cell, o: &mut String) {
        let mut style = String::from(c.align);
        let on = |l: &(u32, u32, u32, u32, String)| r >= l.0 && c.col >= l.1 && r <= l.2 && c.col <= l.3;
        for (yes, f) in [(c.bold, 'b'), (c.italic, 'i'), (c.formula.is_some(), 'f'), (s.notes.iter().any(|n| n.0 == r && n.1 == c.col), 'n'), (s.links.iter().any(on), 'u')] {
            if yes {
                style.push(f);
            }
        }
        let text: String = clean(&c.text).chars().take(400).collect();
        let _ = writeln!(o, "{r} {} {style} {} {} {text}", c.col, hex(c.color), hex(c.back));
    }

    /// Everything about one cell: lines "text ...", "formula ...", "link ...", "note ..."
    pub fn cell(&self, sheet: usize, r: u32, c: u32) -> Option<String> {
        let s = self.sheets.get(sheet)?;
        let mut o = String::new();
        if let Some(cell) = s.cell(r, c) {
            let _ = writeln!(o, "text {}", clean(&cell.text));
            if let Some(f) = &cell.formula {
                let _ = writeln!(o, "formula ={}", clean(f));
            }
        }
        for l in s.links.iter().filter(|l| r >= l.0 && c >= l.1 && r <= l.2 && c <= l.3) {
            let _ = writeln!(o, "link {}", clean(&l.4));
        }
        for n in s.notes.iter().filter(|n| n.0 == r && n.1 == c) {
            let _ = writeln!(o, "note {}", clean(&n.2));
        }
        Some(o)
    }

    /// Where the block of cells ends that goes on this way, or the next one begins: "row column"
    pub fn edge(&self, sheet: usize, r: u32, c: u32, down: i64, right: i64) -> Option<String> {
        let s = self.sheets.get(sheet)?;
        let (rows, cols) = s.size();
        let next = |(r, c): (u32, u32)| {
            let (r, c) = (r as i64 + down.signum(), c as i64 + right.signum());
            (r >= 0 && c >= 0 && r < rows as i64 && c < cols as i64).then_some((r as u32, c as u32))
        };
        let mut at = (r, c);
        if down != 0 || right != 0 {
            let along = s.filled(r, c) && next(at).is_some_and(|n| s.filled(n.0, n.1));
            while let Some(n) = next(at) {
                let full = s.filled(n.0, n.1);
                if along && !full {
                    break;
                }
                at = n;
                if !along && full {
                    break;
                }
            }
        }
        Some(format!("{} {}", at.0, at.1))
    }

    /// "filled numbers sum" of a range
    pub fn sum(&self, sheet: usize, r0: u32, c0: u32, r1: u32, c1: u32) -> Option<String> {
        let s = self.sheets.get(sheet)?;
        let (mut n, mut k, mut sum) = (0u32, 0u32, 0f64);
        for (_, row) in s.rows[s.rows.partition_point(|r| r.0 < r0)..].iter().take_while(|r| r.0 <= r1) {
            for c in row.iter().filter(|c| c.col >= c0 && c.col <= c1 && !c.text.is_empty()) {
                n += 1;
                if let Some(v) = c.number {
                    k += 1;
                    sum += v;
                }
            }
        }
        // as many digits as a sheet shows
        let mut t = format!("{:.10}", sum);
        if sum.abs() >= 1e15 || sum != 0.0 && sum.abs() < 1e-6 {
            t = format!("{sum:e}");
        } else if t.contains('.') {
            t = t.trim_end_matches('0').trim_end_matches('.').to_string();
        }
        // 1234567.5 is hard to read
        if !t.contains('e') {
            let mut i = t.find('.').unwrap_or(t.len());
            let first = t.starts_with('-') as usize;
            while i > first + 3 {
                i -= 3;
                t.insert(i, ',');
            }
        }
        Some(format!("{n} {k} {t}"))
    }

    /// The next cell with this text after (or before) this one, through all sheets: "sheet row column", or "none"
    pub fn look(&self, sheet: usize, r: u32, c: u32, back: bool, text: &str) -> String {
        let want = text.to_lowercase();
        let n = self.sheets.len();
        if want.is_empty() || n == 0 {
            return "none".into();
        }
        for k in 0..=n {
            let i = if back { (sheet + 2 * n - k) % n } else { (sheet + k) % n };
            let s = &self.sheets[i];
            // the sheet that it starts in comes twice, first one part of it and at the end the other
            let after = |a: (u32, u32)| if back { a < (r, c) } else { a > (r, c) };
            let ok = |a: (u32, u32)| (k > 0 || after(a)) && (k < n || !after(a));
            let mut hits = s.rows.iter().flat_map(|(r, row)| row.iter().map(|c| ((*r, c.col), c)))
                .filter(|(a, c)| ok(*a) && (c.text.to_lowercase().contains(&want) || c.formula.as_ref().is_some_and(|f| f.to_lowercase().contains(&want))));
            if let Some((a, _)) = if back { hits.last() } else { hits.next() } {
                return format!("{i} {} {}", a.0, a.1);
            }
        }
        "none".into()
    }

    /// A range as other programs take it from the clipboard
    pub fn copy(&self, sheet: usize, r0: u32, c0: u32, r1: u32, c1: u32) -> Option<String> {
        let s = self.sheets.get(sheet)?;
        let (rows, cols) = s.size();
        let mut o = String::new();
        for r in r0..=r1.min(rows.saturating_sub(1)) {
            for c in c0..=c1.min(cols.saturating_sub(1)) {
                if c > c0 {
                    o.push('\t');
                }
                if let Some(cell) = s.cell(r, c) {
                    let several = cell.text.contains(['\n', '\t', '"']);
                    if several && (r0, c0) != (r1, c1) {
                        let _ = write!(o, "\"{}\"", cell.text.replace('"', "\"\""));
                    } else {
                        o.push_str(&cell.text);
                    }
                }
            }
            if r < r1 {
                o.push('\n');
            }
            if o.len() > 64 << 20 {
                break;
            }
        }
        Some(o)
    }
}
