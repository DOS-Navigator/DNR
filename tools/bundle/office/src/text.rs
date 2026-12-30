//! Letters of every alphabet for the window of dn: which way each part of a line runs, and which
//! glyphs of a font make a word. dn draws the glyphs itself, and knows which font has a letter.
//! It only asks for lines that need this, see ../../../src/pascal/gui/dngline.pas.
//!
//!   text-font N PATH          font N is this file, or one inside dn: own 0 to own 3
//!   text-line BASE PARTS TEXT the glyphs from left to right, a line "font glyph at wide dx dy level"
//!                             for each. PARTS: "font end font end", the bytes up to end are in this
//!                             font. at: the first byte of the letters it stands for. Distances are
//!                             in the units of the font. An odd level runs from right to left. BASE: 0
//!                             or 1 is that of the whole line, 2 goes by its first letter.

use std::collections::HashMap;
use std::fmt::Write;
use std::ops::Range;

use harfrust::{Buffer, Direction, Font, ShapeOptions, ShapePlan, ShapePlanKey, ShaperFont};
use unicode_bidi::{Level, ParagraphBidiInfo};
use unicode_script::{Script, UnicodeScript};

struct Known {
    font: Font,
    plans: Vec<ShapePlan>,
}

#[derive(Default)]
pub struct Text {
    fonts: HashMap<usize, Known>,
}

/// Where the script changes: a word in one is shaped for itself
fn scripts(text: &str, all: Range<usize>) -> Vec<Range<usize>> {
    let (mut list, mut from, mut now) = (Vec::new(), all.start, None);
    for (at, c) in text[all.clone()].char_indices() {
        let s = c.script();
        if matches!(s, Script::Common | Script::Inherited | Script::Unknown) {
            continue;
        }
        if now.is_some_and(|n| n != s) {
            list.push(from..all.start + at);
            from = all.start + at;
        }
        now = Some(s);
    }
    list.push(from..all.end);
    list
}

impl Known {
    fn shape(&mut self, text: &str, part: Range<usize>, rtl: bool) -> Option<Buffer> {
        let direction = if rtl { Direction::RightToLeft } else { Direction::LeftToRight };
        let mut buffer = Buffer::new();
        buffer.push_str(&text[part.clone()]);
        buffer.set_pre_context(&text[..part.start]);
        buffer.set_post_context(&text[part.end..]);
        buffer.set_direction(direction);
        buffer.guess_segment_properties();
        let key = ShapePlanKey::new(&self.font, buffer.script(), direction).language(buffer.language());
        let i = match self.plans.iter().position(|p| key.matches(p)) {
            Some(i) => i,
            None => {
                self.plans.push(ShapePlan::new(&self.font, direction, buffer.script(), buffer.language(), &[]));
                self.plans.len() - 1
            }
        };
        let plan = Some(&self.plans[i]);
        harfrust::shape(&ShaperFont::new(&self.font), &mut buffer, ShapeOptions::new().plan(plan)).ok()?;
        Some(buffer)
    }
}

impl Text {
    pub fn ask(&mut self, a: &[String]) -> Result<String, String> {
        let s = |i: usize| a.get(i).map_or("", String::as_str);
        match s(0) {
            "text-font" => {
                let bytes = match s(2).strip_prefix("own ") {
                    Some(k) => k.parse().ok().and_then(crate::font::given).ok_or("there is no such font")?.to_vec(),
                    None => std::fs::read(s(2)).map_err(|e| e.to_string())?,
                };
                let font = Font::new(bytes, 0).ok_or("this font cannot be read")?;
                self.fonts.insert(s(1).parse().map_err(|_| "a number is missing")?, Known { font, plans: Vec::new() });
                Ok(String::new())
            }
            "text-line" => self.line(s(1), s(2), s(3)),
            _ => Err("this request is not known".into()),
        }
    }

    fn line(&mut self, base: &str, parts: &str, text: &str) -> Result<String, String> {
        let base = match base {
            "0" => Some(Level::ltr()),
            "1" => Some(Level::rtl()),
            _ => None,
        };
        let info = ParagraphBidiInfo::new(text, base);
        let levels = info.reordered_levels(0..text.len());
        // pieces of one level, one font and one script
        let mut pieces: Vec<(Range<usize>, usize, Level)> = Vec::new();
        let (mut from, mut parts) = (0, parts.split(' '));
        while from < text.len() {
            let mut n = || parts.next().and_then(|x| x.parse::<usize>().ok());
            let (Some(font), Some(end)) = (n(), n()) else { return Err("the fonts are missing".into()) };
            if end <= from || !text.is_char_boundary(end) {
                return Err("the fonts do not fit the text".into());
            }
            while from < end {
                let level = levels[from];
                let to = (from..end).find(|&i| levels[i] != level).unwrap_or(end);
                pieces.extend(scripts(text, from..to).into_iter().map(|r| (r, font, level)));
                from = to;
            }
        }
        let order = ParagraphBidiInfo::reorder_visual(&pieces.iter().map(|p| p.2).collect::<Vec<_>>());
        let mut out = String::new();
        for i in order {
            let (part, font, level) = pieces[i].clone();
            let known = self.fonts.get_mut(&font).ok_or("this font is not known")?;
            let buffer = known.shape(text, part.clone(), level.is_rtl()).ok_or("this text cannot be shaped")?;
            for (g, p) in buffer.glyph_infos().iter().zip(buffer.glyph_positions()) {
                let _ = writeln!(out, "{font} {} {} {} {} {} {}", g.glyph_id, part.start + g.cluster as usize, p.x_advance, p.x_offset, p.y_offset, level.number());
            }
        }
        Ok(out)
    }
}
