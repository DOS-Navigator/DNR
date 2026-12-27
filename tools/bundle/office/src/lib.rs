//! Word, Excel and PowerPoint files, pictures and music for the document engine of dn. office_oxide reads the
//! files of Office, image and resvg read pictures, Symphonia reads songs, Tree-sitter reads programs.
//!
//! Word documents and presentations are laid out as pages and handed to PDFium as a PDF in memory,
//! so they are read like any PDF. A workbook is a grid of cells that dn draws itself. This is linked
//! into dn and called by ../../pdfium/dnrpdf.cc, in a process of its own: a damaged or hostile file
//! can only end that one. There is one thread, and everything here relies on it.
//!
//! dnr_office_ask takes a verb and its arguments, with TAB between them. TAB, LF, CR and % inside an
//! argument are written %09 %0A %0D %25.
//!
//!   office PATH PICTURE NOTES "pages", or "sheets N". The two words are shown to the user.
//!   pdf                       the pages
//!   text PAGE COLUMNS         a page for the terminal, from 1
//!   sheets                    see sheets.rs for these; sheets, rows and columns count from 0
//!   widths SHEET
//!   cells SHEET ROW COLUMN ROWS COLUMNS
//!   cell SHEET ROW COLUMN
//!   look SHEET ROW COLUMN BACK TEXT
//!   copy SHEET ROW COLUMN LAST-ROW LAST-COLUMN
//!   sum SHEET ROW COLUMN LAST-ROW LAST-COLUMN
//!   edge SHEET ROW COLUMN DOWN RIGHT           these are -1, 0 or 1
//!
//!   picture PATH              see about
//!   about                     lines "name value": size, kind, bits, clear (something is transparent), drawing
//!                             (sharp at any size), waits (milliseconds of each frame), loses
//!                             (bits, pages, sizes, frames: what saving would not keep), undo, redo, dirty
//!   view FRAME WIDTH HEIGHT X Y W H COLOUR COLOUR SQUARE AROUND
//!                             the part X Y W H of the picture, when all of it is WIDTH by HEIGHT:
//!                             "W H" LF and B G R A for each pixel, on squares of two colours, RRGGBB,
//!                             and with a third one around the picture
//!   change turn DEGREES, flip h, flip v, crop X Y W H, size W H, light BRIGHTNESS CONTRAST COLOUR, grey
//!   back, again               undo and redo; these and change answer like about
//!   write PATH KIND QUALITY FRAME   the kind is an extension, like png
//!
//!   music and what begins with music-   see music.rs. dnr_office_tick keeps the music going.
//!   what begins with code-               see code.rs

mod blocks;
mod code;
mod font;
mod layout;
mod music;
mod numbers;
mod out;
mod pages;
mod pdf;
mod pictures;
#[cfg(target_os = "linux")]
mod pulse;
mod screen;
mod sheets;
mod song;
mod tables;

use std::cell::UnsafeCell;

use office_oxide::{Document, DocumentFormat};

enum Open {
    None,
    Pages(Box<pages::Pages>),
    Sheets(sheets::Workbook),
    Picture(Box<pictures::Picture>),
}

struct Only<T>(UnsafeCell<T>);
// there is one thread
unsafe impl<T> Sync for Only<T> {}

static OPEN: Only<Open> = Only(UnsafeCell::new(Open::None));
static PLAYER: Only<music::Player> = Only(UnsafeCell::new(music::Player::new()));
static CODE: Only<Option<code::Code>> = Only(UnsafeCell::new(None));
static ANSWER: Only<Vec<u8>> = Only(UnsafeCell::new(Vec::new()));

fn open(path: &str, picture: &str, notes: &str) -> Result<(Open, String), String> {
    let doc = Document::open(path).map_err(|e| {
        let e = e.to_string();
        let low = e.to_lowercase();
        if low.contains("encrypt") || low.contains("password") { "it is protected with a password, and dn cannot open that".into() } else { e }
    })?;
    match doc.format() {
        DocumentFormat::Xlsx | DocumentFormat::Xls => {
            let w = sheets::Workbook::new(&doc).ok_or("there are no sheets in it")?;
            let n = w.count();
            if n == 0 { Err("there are no sheets in it".into()) } else { Ok((Open::Sheets(w), format!("sheets {n}"))) }
        }
        _ => Ok((Open::Pages(Box::new(pages::make(&doc, picture, notes))), "pages".into())),
    }
}

fn unescape(s: &str) -> String {
    s.replace("%09", "\t").replace("%0A", "\n").replace("%0D", "\r").replace("%25", "%")
}

fn answer(now: &mut Open, line: &str) -> Result<Vec<u8>, String> {
    let a: Vec<String> = line.split('\t').map(unescape).collect();
    let s = |i: usize| a.get(i).map_or("", String::as_str);
    let n = |i: usize| s(i).parse::<u32>().unwrap_or(0);
    let way = |i: usize| s(i).parse::<i64>().unwrap_or(0);
    let gone = || "there is no such page or sheet".to_string();
    if a[0] == "office" {
        *now = Open::None;
        let (o, reply) = open(s(1), s(2), s(3))?;
        *now = o;
        return Ok(reply.into());
    }
    if a[0].starts_with("code-") {
        return code::ask(unsafe { &mut *CODE.0.get() }, a).map(String::into_bytes);
    }
    if a[0].starts_with("music") && a[0] != "music-cover" {
        return unsafe { &mut *PLAYER.0.get() }.ask(&a).map(String::into_bytes);
    }
    if a[0] == "picture" || a[0] == "music-cover" {
        *now = Open::None;
        let p = if a[0] == "picture" { pictures::Picture::open(s(1))? } else { pictures::Picture::of(music::cover(s(1))?, "")? };
        let reply = p.about();
        *now = Open::Picture(Box::new(p));
        return Ok(reply.into());
    }
    if let Open::Picture(p) = now {
        match a[0].as_str() {
            "about" => {}
            "view" => {
                let ground = [8, 9, 11].map(|i| u32::from_str_radix(s(i), 16).unwrap_or(0));
                return p.view(n(1) as usize, n(2), n(3), way(4), way(5), n(6), n(7), ground, way(10));
            }
            "change" => p.change(&a[1..])?,
            "back" => p.back()?,
            "again" => p.again()?,
            "write" => p.write(s(1), s(2), n(3).min(100) as u8, n(4) as usize)?,
            _ => return Err("this request is not known".into()),
        }
        return Ok(p.about().into());
    }
    let text = match (now, a[0].as_str()) {
        (Open::Pages(p), "pdf") => return Ok(std::mem::take(&mut p.pdf)),
        (Open::Pages(p), "text") => p.text((n(1) as usize).wrapping_sub(1), n(2).clamp(20, 1000) as usize),
        (Open::Sheets(w), "sheets") => Some(w.list()),
        (Open::Sheets(w), "widths") => w.widths(n(1) as usize),
        (Open::Sheets(w), "cells") => w.cells(n(1) as usize, n(2), n(3), n(4), n(5)),
        (Open::Sheets(w), "cell") => w.cell(n(1) as usize, n(2), n(3)),
        (Open::Sheets(w), "look") => Some(w.look(n(1) as usize, n(2), n(3), n(4) != 0, s(5))),
        (Open::Sheets(w), "sum") => w.sum(n(1) as usize, n(2), n(3), n(4), n(5)),
        (Open::Sheets(w), "edge") => w.edge(n(1) as usize, n(2), n(3), way(4), way(5)),
        (Open::Sheets(w), "copy") => w.copy(n(1) as usize, n(2), n(3), n(4), n(5)),
        _ => return Err("this request is not known".into()),
    };
    text.map(String::into_bytes).ok_or_else(gone)
}

/// 1 when it was done, 0 with the reason. What comes back is there until the next call.
///
/// # Safety
/// `line` has `len` bytes, and nobody else calls this at the same time.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_office_ask(line: *const u8, len: usize, out: *mut *const u8, size: *mut usize) -> i32 {
    let line = String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(line, len) });
    let (now, keep) = unsafe { (&mut *OPEN.0.get(), &mut *ANSWER.0.get()) };
    let (ok, data) = match answer(now, &line) {
        Ok(d) => (1, d),
        Err(e) => (0, e.into_bytes()),
    };
    *keep = data;
    unsafe {
        *out = keep.as_ptr();
        *size = keep.len();
    }
    ok
}

/// Reads the music on, and says in how many milliseconds to come again, or -1
///
/// # Safety
/// Nobody else calls this or dnr_office_ask at the same time.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_office_tick() -> i32 {
    unsafe { &mut *PLAYER.0.get() }.tick()
}

/// Where a font of dn is: 0 sans, 1 semibold, 2 mono, 3 for more languages
///
/// # Safety
/// The bytes stay where they are.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_office_font(which: usize, data: *const u8, len: usize) {
    unsafe { font::own(which, data, len) }
}

/// Variables that every thread has for itself, for the one thread there is: Free Pascal links this
/// library, and does not know the usual way. See ../../office.py.
#[repr(C)]
pub struct Own {
    size: usize,
    align: usize,
    at: *mut u8,
    first: *const u8,
}

/// # Safety
/// Only code that the compiler makes calls this.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn __emutls_get_address(v: *mut Own) -> *mut u8 {
    unsafe {
        if (*v).at.is_null() {
            let layout = std::alloc::Layout::from_size_align_unchecked((*v).size.max(1), (*v).align.max(1));
            let p = std::alloc::alloc_zeroed(layout);
            if p.is_null() {
                std::process::abort();
            }
            if !(*v).first.is_null() {
                std::ptr::copy_nonoverlapping((*v).first, p, (*v).size);
            }
            (*v).at = p;
        }
        (*v).at
    }
}
