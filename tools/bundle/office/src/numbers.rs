//! The numbers and bullets of a Word file, counted the way Word does. The general form of a document
//! has them too, but without the levels above: "2.1" would be read as something else there, and in a
//! contract that matters.

use std::collections::{HashMap, HashSet, VecDeque};

use office_oxide::docx::document::BlockElement;
use office_oxide::docx::numbering::NumberFormat;
use office_oxide::docx::paragraph::{Paragraph, ParagraphContent, RunContent};
use office_oxide::docx::{DocxDocument, StyleSheet};
use office_oxide::ir::ListStyle;

use crate::blocks::number;

pub struct Label {
    key: String,
    pub mark: String,
    /// of the text, and how far left of it the number stands
    pub left: f32,
    pub hang: f32,
}

/// What two readings of the same paragraph have in common
pub fn key(text: &str) -> String {
    text.chars().filter(|c| c.is_alphanumeric()).take(60).collect()
}

pub fn labels(d: &DocxDocument) -> VecDeque<Label> {
    let mut w = Walk { d, none: StyleSheet::default(), counts: HashMap::new(), begun: HashSet::new(), out: VecDeque::new() };
    w.blocks(&d.body.elements, 0);
    w.out
}

/// The next label that belongs to this text. Those before it are done with.
pub fn take(list: &mut VecDeque<Label>, text: &str) -> Option<Label> {
    let k = key(text);
    if k.is_empty() {
        return None;
    }
    let at = list.iter().take(100).position(|l| l.key == k)?;
    list.drain(..at);
    list.pop_front()
}

struct Walk<'a> {
    d: &'a DocxDocument,
    none: StyleSheet,
    counts: HashMap<u32, [Option<u32>; 9]>,
    begun: HashSet<(u32, u8)>,
    out: VecDeque<Label>,
}

impl Walk<'_> {
    fn blocks(&mut self, list: &[BlockElement], deep: u8) {
        for b in list {
            match b {
                BlockElement::Paragraph(p) => self.para(p),
                BlockElement::Table(t) if deep < 30 => t.rows.iter().flat_map(|r| &r.cells).for_each(|c| self.blocks(&c.content, deep + 1)),
                _ => {}
            }
        }
    }

    fn para(&mut self, p: &Paragraph) {
        let d = self.d;
        let Some(defs) = &d.numbering else { return };
        let all = d.styles.as_ref().unwrap_or(&self.none).effective_paragraph_properties(p.properties.as_ref());
        let Some(r) = &all.numbering_ref else { return };
        let (id, at) = (r.num_id, r.ilvl.min(8));
        let Some(instance) = defs.instances.get(&id) else { return };
        let Some(level) = defs.resolve_level(id, at) else { return };
        let start = |l: u8| defs.resolve_start(id, l).or_else(|| defs.resolve_level(id, l).map(|v| v.start)).unwrap_or(1);

        // lists with the same definition go on counting together, unless one says that it starts anew
        let count = self.counts.entry(instance.abstract_num_id).or_default();
        if self.begun.insert((id, at)) && instance.start_overrides.contains_key(&at) {
            count[at as usize] = None;
        }
        let n = count[at as usize].map_or_else(|| start(at), |n| n.saturating_add(1));
        count[at as usize] = Some(n);
        count[at as usize + 1..].fill(None);
        let mark = match level.format {
            NumberFormat::Bullet => level.level_text.clone(),
            NumberFormat::None => String::new(),
            _ => {
                let mut s = level.level_text.clone();
                for l in 0..=at {
                    let hole = format!("%{}", l + 1);
                    if s.contains(&hole) {
                        let style = match defs.resolve_level(id, l).map(|v| &v.format) {
                            Some(NumberFormat::LowerLetter) => ListStyle::LowerAlpha,
                            Some(NumberFormat::UpperLetter) => ListStyle::UpperAlpha,
                            Some(NumberFormat::LowerRoman) => ListStyle::LowerRoman,
                            Some(NumberFormat::UpperRoman) => ListStyle::UpperRoman,
                            _ => ListStyle::Decimal,
                        };
                        s = s.replace(&hole, &number(&style, count[l as usize].unwrap_or_else(|| start(l))));
                    }
                }
                s
            }
        };
        let mut text = String::new();
        for c in &p.content {
            let runs = match c {
                ParagraphContent::Run(r) => std::slice::from_ref(r),
                ParagraphContent::Hyperlink(h) => h.runs.as_slice(),
            };
            for c in runs.iter().flat_map(|r| &r.content) {
                if let RunContent::Text(t) = c {
                    text.push_str(t);
                }
            }
        }
        // the paragraph's own indent counts most, then that of the level, then that of the style
        let own = p.properties.as_ref().and_then(|p| p.indent.as_ref());
        let kinds = [own, level.indent.as_ref(), all.indent.as_ref()];
        let left = kinds.iter().flatten().find_map(|i| i.left).map_or(18.0, |v| v.0 as f32 / 20.0);
        let hang = kinds.iter().flatten().find_map(|i| i.hanging.map(|v| v.0 as f32 / 20.0).or(i.first_line.map(|v| -v.0 as f32 / 20.0))).unwrap_or(18.0);
        self.out.push_back(Label { key: key(&text), mark, left: left.clamp(0.0, 400.0), hang: hang.clamp(-200.0, 200.0) });
    }
}