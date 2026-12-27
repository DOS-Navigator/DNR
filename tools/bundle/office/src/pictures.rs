//! Pictures: reading, showing a part of one at any size, simple changes, and saving.
//!
//! What is shown is always sRGB with 8 bits; a colour profile in the file is applied while reading.
//! Changes are kept as steps, so taking one back means doing the others again from the picture that
//! was read. EXIF data goes along when a picture is saved, without the small picture inside it, which
//! would still show what was cut away.

use std::io::{BufRead, Cursor, Seek, Write};
use std::path::Path;
use std::rc::Rc;

use image::codecs::gif::{GifDecoder, GifEncoder, Repeat};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::{PngDecoder, PngEncoder};
use image::codecs::webp::{WebPDecoder, WebPEncoder};
use image::metadata::Orientation;
use image::{AnimationDecoder, Delay, DynamicImage, ExtendedColorType, Frame, ImageDecoder, ImageEncoder, ImageFormat, ImageReader, RgbImage, RgbaImage, imageops};
use resvg::{tiny_skia, usvg};

/// for all frames of an animation together
const MOST: usize = 400 << 20;
/// one side of a picture that is made larger
const LONGEST: u32 = 30_000;

#[derive(Clone)]
struct Shot {
    pixels: Rc<RgbaImage>,
    wait: u32, // milliseconds
}

#[derive(Clone, PartialEq)]
enum Step {
    Turn(u32),
    Flip(bool), // up and down
    Crop(u32, u32, u32, u32),
    Size(u32, u32),
    Light(i32, i32, i32), // brightness, contrast, colour: -100 to 100
    Grey,
}

pub struct Picture {
    first: Vec<Shot>,
    now: Vec<Shot>,
    steps: Vec<Step>,
    undone: Vec<Step>,
    saved: Vec<Step>,
    kind: String,
    bits: u16,
    exif: Option<Vec<u8>>,
    /// parts of a JPEG that say something about it, XMP and IPTC, as they are in the file
    said: Vec<u8>,
    /// what the file has and dn would not write back
    loses: &'static str,
    drawing: Option<usvg::Tree>,
    /// of the frame `of`: half as large, a quarter, and so on; colours multiplied with alpha
    halves: Vec<Rc<RgbaImage>>,
    of: usize,
}

type Sure<T> = Result<T, String>;

fn said(e: image::ImageError) -> String {
    match e {
        image::ImageError::Unsupported(_) => "dn does not know this kind of picture".into(),
        image::ImageError::Limits(_) => "it is too large".into(),
        e => e.to_string(),
    }
}

fn shots(frames: image::Frames<'_>) -> Vec<Shot> {
    let mut all = Vec::new();
    let mut room = MOST;
    for f in frames {
        // a file that ends too early still has its first frames
        let Ok(f) = f else { break };
        let (n, d) = f.delay().numer_denom_ms();
        // browsers do not go faster than this either
        let wait = if d == 0 || n / d < 20 { 100 } else { n / d };
        let pixels = f.into_buffer();
        let Some(left) = room.checked_sub(pixels.as_raw().len()) else { break };
        room = left;
        all.push(Shot { pixels: Rc::new(pixels), wait });
    }
    all
}

/// Colours of the profile in the file to those of the screen
fn to_srgb(img: DynamicImage, icc: Option<Vec<u8>>) -> RgbaImage {
    use moxcms::{ColorProfile, DataColorSpace, Layout, TransformOptions};
    let mut p = img.into_rgba8();
    let Some(profile) = icc.and_then(|i| ColorProfile::new_from_slice(&i).ok()) else { return p };
    if profile.color_space != DataColorSpace::Rgb {
        return p;
    }
    let srgb = ColorProfile::new_srgb();
    if let Ok(t) = profile.create_transform_8bit(Layout::Rgba, &srgb, Layout::Rgba, TransformOptions::default()) {
        let row = p.width() as usize * 4;
        let mut from = vec![0; row];
        for line in p.chunks_exact_mut(row) {
            from.copy_from_slice(line);
            if t.transform(&from, line).is_err() {
                line.copy_from_slice(&from);
            }
        }
    }
    p
}

fn one<D: ImageDecoder>(mut d: D) -> Sure<(Vec<Shot>, u16, Option<Vec<u8>>)> {
    let icc = d.icc_profile().ok().flatten();
    let mut exif = d.exif_metadata().ok().flatten();
    let way = d.orientation().unwrap_or(Orientation::NoTransforms);
    let color = d.color_type();
    let mut img = DynamicImage::from_decoder(d).map_err(said)?;
    img.apply_orientation(way);
    if let Some(e) = &mut exif {
        let _ = Orientation::remove_from_exif_chunk(e);
    }
    let bits = color.bits_per_pixel() / color.channel_count() as u16;
    Ok((vec![Shot { pixels: Rc::new(to_srgb(img, icc)), wait: 0 }], bits, exif))
}

/// The fonts inside dn, for the words in a drawing
fn fonts() -> usvg::fontdb::Database {
    let mut db = usvg::fontdb::Database::new();
    for i in 0..4 {
        if let Some(f) = crate::font::given(i) {
            db.load_font_source(usvg::fontdb::Source::Binary(std::sync::Arc::new(f)));
        }
    }
    let names: Vec<String> = db.faces().filter_map(|f| f.families.first().map(|n| n.0.clone())).collect();
    if let Some(sans) = names.first() {
        db.set_serif_family(sans);
        db.set_sans_serif_family(sans);
        db.set_cursive_family(sans);
        db.set_fantasy_family(sans);
    }
    if let Some(mono) = names.get(2) {
        db.set_monospace_family(mono);
    }
    db
}

fn drawing(data: &[u8]) -> Sure<usvg::Tree> {
    let fonts = usvg::FontdbResolver::new(fonts);
    let mut r = usvg::Resolvers { font: &fonts, ..Default::default() };
    // a drawing may not look at other files
    r.image_href.resolve_string = Box::new(|_, _, _| None);
    usvg::Tree::from_data(data, &usvg::Options { font_family: "sans-serif".into(), ..Default::default() }, &r).map_err(|e| e.to_string())
}
/// w, h: how large all of it is; the rest says which part
fn drawn(t: &usvg::Tree, w: u32, h: u32, x: i64, y: i64, pw: u32, ph: u32) -> Option<RgbaImage> {
    let mut map = tiny_skia::Pixmap::new(pw, ph)?;
    let s = t.size();
    let go = tiny_skia::Transform::from_scale(w as f32 / s.width(), h as f32 / s.height()).post_translate(-x as f32, -y as f32);
    resvg::render(t, go, &mut map.as_mut());
    RgbaImage::from_raw(pw, ph, map.take())
}

fn plain(mut p: RgbaImage) -> RgbaImage {
    for q in p.pixels_mut() {
        let a = q[3] as u32;
        if a > 0 && a < 255 {
            for c in &mut q.0[..3] {
                *c = ((*c as u32 * 255 + a / 2) / a).min(255) as u8;
            }
        }
    }
    p
}

fn multiplied(p: &RgbaImage) -> RgbaImage {
    let mut p = p.clone();
    for q in p.pixels_mut() {
        let a = q[3] as u32;
        if a < 255 {
            for c in &mut q.0[..3] {
                *c = ((*c as u32 * a + 127) / 255) as u8;
            }
        }
    }
    p
}

fn half(p: &RgbaImage) -> RgbaImage {
    let (w, h) = p.dimensions();
    let (raw, row) = (p.as_raw(), w as usize * 4);
    let (nw, nh) = (w.div_ceil(2), h.div_ceil(2));
    let mut out = Vec::with_capacity(nw as usize * nh as usize * 4);
    for y in 0..nh as usize {
        let a = y * 2 * row;
        let b = (y * 2 + 1).min(h as usize - 1) * row;
        for x in 0..nw as usize {
            let l = x * 8;
            let r = (x * 2 + 1).min(w as usize - 1) * 4;
            for c in 0..4 {
                let sum = raw[a + l + c] as u32 + raw[a + r + c] as u32 + raw[b + l + c] as u32 + raw[b + r + c] as u32;
                out.push(((sum + 2) / 4) as u8);
            }
        }
    }
    RgbaImage::from_raw(nw, nh, out).unwrap_or_default()
}

impl Step {
    fn read(a: &[String]) -> Option<Step> {
        let n = |i: usize| a.get(i).and_then(|s| s.parse::<i64>().ok());
        let u = |i: usize| n(i).and_then(|v| u32::try_from(v).ok());
        let p = |i: usize| n(i).map(|v| v.clamp(-100, 100) as i32);
        Some(match a.first()?.as_str() {
            "turn" => Step::Turn(n(1)?.rem_euclid(360) as u32),
            "flip" => Step::Flip(a.get(1)? == "v"),
            "crop" => Step::Crop(u(1)?, u(2)?, u(3)?, u(4)?),
            "size" => Step::Size(u(1)?, u(2)?),
            "light" => Step::Light(p(1)?, p(2)?, p(3)?),
            "grey" => Step::Grey,
            _ => return None,
        })
    }

    fn check(&self, w: u32, h: u32) -> Sure<()> {
        match *self {
            Step::Crop(x, y, cw, ch) if cw == 0 || ch == 0 || x as u64 + cw as u64 > w as u64 || y as u64 + ch as u64 > h as u64 => Err("that is not inside the picture".into()),
            Step::Size(nw, nh) if nw == 0 || nh == 0 => Err("a picture needs a width and a height".into()),
            Step::Size(nw, nh) if nw > LONGEST || nh > LONGEST || nw as usize * nh as usize * 4 > MOST => Err("that would be too large".into()),
            Step::Turn(t) if t % 90 != 0 => Err("only by a quarter".into()),
            _ => Ok(()),
        }
    }

    fn apply(&self, p: &RgbaImage) -> RgbaImage {
        match *self {
            Step::Turn(90) => imageops::rotate90(p),
            Step::Turn(180) => imageops::rotate180(p),
            Step::Turn(270) => imageops::rotate270(p),
            Step::Turn(_) => p.clone(),
            Step::Flip(true) => imageops::flip_vertical(p),
            Step::Flip(false) => imageops::flip_horizontal(p),
            Step::Crop(x, y, w, h) => imageops::crop_imm(p, x, y, w, h).to_image(),
            // what is transparent must not colour what is beside it
            Step::Size(w, h) => plain(imageops::resize(&multiplied(p), w, h, imageops::FilterType::Lanczos3)),
            Step::Grey => {
                let mut p = p.clone();
                for q in p.pixels_mut() {
                    let g = grey(q[0] as f32, q[1] as f32, q[2] as f32).round() as u8;
                    q.0[..3].fill(g);
                }
                p
            }
            Step::Light(b, c, s) => {
                let mut p = p.clone();
                let c = if c > 0 { 1.0 + c as f32 / 50.0 } else { 1.0 + c as f32 / 100.0 };
                let s = if s > 0 { 1.0 + s as f32 / 50.0 } else { 1.0 + s as f32 / 100.0 };
                // brightness bends the curve, so that white stays white and black stays black
                let bend = 2f32.powf(-b as f32 / 60.0);
                let curve: Vec<f32> = (0..256).map(|v| ((v as f32 / 255.0).powf(bend) - 0.5) * c * 255.0 + 127.5).collect();
                for q in p.pixels_mut() {
                    let v = [curve[q[0] as usize], curve[q[1] as usize], curve[q[2] as usize]];
                    let g = grey(v[0], v[1], v[2]);
                    for i in 0..3 {
                        q[i] = (g + (v[i] - g) * s).round().clamp(0.0, 255.0) as u8;
                    }
                }
                p
            }
        }
    }
}

fn grey(r: f32, g: f32, b: f32) -> f32 {
    0.2126 * r + 0.7152 * g + 0.0722 * b
}

impl Picture {
    pub fn open(path: &str) -> Sure<Picture> {
        let f = std::fs::File::open(path).map_err(|e| e.to_string())?;
        if f.metadata().is_ok_and(|m| m.len() > MOST as u64) {
            return Err("it is too large".into());
        }
        let data = std::fs::read(path).map_err(|e| e.to_string())?;
        Picture::of(data, &Path::new(path).extension().unwrap_or_default().to_string_lossy().to_lowercase())
    }

    /// From the bytes of a file, and the end of its name when that is known
    pub fn of(data: Vec<u8>, ext: &str) -> Sure<Picture> {
        if ext == "svg" || ext == "svgz" {
            return Picture::of_drawing(drawing(&data)?);
        }
        let mut r = ImageReader::new(Cursor::new(&data[..])).with_guessed_format().map_err(|e| e.to_string())?;
        if r.format().is_none() {
            // some kinds have no mark at the beginning
            r.set_format(ImageFormat::from_extension(ext).ok_or("dn does not know this kind of picture")?);
        }
        let format = r.format().ok_or("dn does not know this kind of picture")?;
        let moving = moving(format, &data);
        let (first, bits, exif) = if moving.len() > 1 { (moving, 8, None) } else { one(r.into_decoder().map_err(said)?)? };
        let kind = format!("{format:?}").to_uppercase();
        let mut me = Picture::with(first, kind, bits, exif);
        me.loses = match format {
            _ if bits > 8 => "bits",
            ImageFormat::Tiff if more_pages(&data) => "pages",
            ImageFormat::Ico if data.get(4).is_some_and(|&n| n > 1) => "sizes",
            ImageFormat::Png | ImageFormat::WebP if me.now.len() > 1 => "frames",
            _ => "",
        };
        if format == ImageFormat::Jpeg {
            me.said = kept(&data);
        }
        Ok(me)
    }

    fn with(first: Vec<Shot>, kind: String, bits: u16, exif: Option<Vec<u8>>) -> Picture {
        Picture { now: first.clone(), first, steps: Vec::new(), undone: Vec::new(), saved: Vec::new(), kind, bits, exif, said: Vec::new(), loses: "", drawing: None, halves: Vec::new(), of: 0 }
    }

    fn of_drawing(t: usvg::Tree) -> Sure<Picture> {
        let s = t.size();
        // as large as it says, but not so small that a change of it would be coarse
        let (w, h) = (s.width().max(1.0), s.height().max(1.0));
        let k = (512.0 / w.max(h)).max(1.0).min(8192.0 / w.max(h));
        let (w, h) = ((w * k).round().max(1.0) as u32, (h * k).round().max(1.0) as u32);
        let p = drawn(&t, w, h, 0, 0, w, h).ok_or("it is too large")?;
        let mut me = Picture::with(vec![Shot { pixels: Rc::new(plain(p)), wait: 0 }], "SVG".into(), 8, None);
        me.drawing = Some(t);
        Ok(me)
    }

    fn size(&self) -> (u32, u32) {
        self.now[0].pixels.dimensions()
    }

    /// Lines "name value"
    pub fn about(&self) -> String {
        let (w, h) = self.size();
        let clear = self.now.iter().take(1).any(|s| s.pixels.pixels().any(|p| p[3] < 255));
        let waits: Vec<String> = if self.now.len() > 1 { self.now.iter().map(|s| s.wait.to_string()).collect() } else { Vec::new() };
        format!("size {w} {h}\nkind {}\nbits {}\nclear {}\ndrawing {}\nwaits {}\nloses {}\nundo {}\nredo {}\ndirty {}\n",
                self.kind, self.bits, clear as u8, self.drawing.is_some() as u8, waits.join(","), self.loses, self.steps.len(), self.undone.len(), (whole(&self.steps) != whole(&self.saved)) as u8)
    }

    pub fn change(&mut self, a: &[String]) -> Sure<()> {
        let step = Step::read(a).ok_or("this change is not known")?;
        let (w, h) = self.size();
        step.check(w, h)?;
        if let Step::Size(nw, nh) = step
            && nw as usize * nh as usize * 4 * self.now.len() > MOST
        {
            return Err("that would be too large".into());
        }
        self.run(&step);
        self.steps.push(step);
        self.undone.clear();
        Ok(())
    }

    fn run(&mut self, step: &Step) {
        for s in &mut self.now {
            s.pixels = Rc::new(step.apply(&s.pixels));
        }
        self.halves.clear();
    }

    pub fn back(&mut self) -> Sure<()> {
        let s = self.steps.pop().ok_or("there is nothing to undo")?;
        self.undone.push(s);
        self.now = self.first.clone();
        for s in self.steps.clone() {
            self.run(&s);
        }
        self.halves.clear();
        Ok(())
    }

    pub fn again(&mut self) -> Sure<()> {
        let s = self.undone.pop().ok_or("there is nothing to redo")?;
        self.run(&s);
        self.steps.push(s);
        Ok(())
    }

    /// "width height" LF and B G R A for each pixel of the part x y pw ph, when all of the picture
    /// is w by h. What is transparent shows squares in two colours, and around it all there is a third one.
    #[allow(clippy::too_many_arguments)]
    pub fn view(&mut self, frame: usize, w: u32, h: u32, x: i64, y: i64, pw: u32, ph: u32, ground: [u32; 3], square: i64) -> Sure<Vec<u8>> {
        if w == 0 || h == 0 || pw == 0 || ph == 0 || pw as usize * ph as usize * 4 > MOST {
            return Err("there is nothing to show".into());
        }
        let sharp = match &self.drawing {
            Some(t) if self.steps.is_empty() => drawn(t, w, h, x, y, pw, ph),
            _ => None,
        };
        let part = match sharp {
            Some(p) => p,
            None => self.part(frame.min(self.now.len() - 1), w, h, x, y, pw, ph),
        };
        let mut out = format!("{pw} {ph}\n").into_bytes();
        out.reserve(part.as_raw().len());
        let (square, tone) = (square.max(1), ground.map(|g| [g & 255, g >> 8 & 255, g >> 16 & 255]));
        for (i, q) in part.pixels().enumerate() {
            let (a, r) = (255 - q[3] as u32, [q[2], q[1], q[0]]);
            if a == 0 {
                out.extend_from_slice(&[r[0], r[1], r[2], 255]);
                continue;
            }
            let (px, py) = (x + (i as u32 % pw) as i64, y + (i as u32 / pw) as i64);
            let inside = px >= 0 && py >= 0 && px < w as i64 && py < h as i64;
            let t = tone[if inside { ((px / square + py / square) & 1) as usize } else { 2 }];
            for c in 0..3 {
                out.push((r[c] as u32 + (t[c] * a + 127) / 255).min(255) as u8);
            }
            out.push(255);
        }
        Ok(out)
    }

    #[allow(clippy::too_many_arguments)]
    fn part(&mut self, frame: usize, w: u32, h: u32, x: i64, y: i64, pw: u32, ph: u32) -> RgbaImage {
        if self.halves.is_empty() || self.of != frame {
            self.halves = vec![Rc::new(multiplied(&self.now[frame].pixels))];
            self.of = frame;
        }
        let mut level = 0;
        while {
            let (sw, sh) = self.halves[level].dimensions();
            sw >= w * 2 && sh >= h * 2 || sw >= w * 4 && sw > 1 || sh >= h * 4 && sh > 1
        } {
            level += 1;
            if self.halves.len() == level {
                self.halves.push(Rc::new(half(&self.halves[level - 1])));
            }
        }
        let from = self.halves[level].clone();
        let (sw, sh) = from.dimensions();
        let (kx, ky) = (sw as f64 / w as f64, sh as f64 / h as f64);
        // someone who looks so closely wants to see the pixels
        let blocks = kx < 0.34;
        let raw = from.as_raw();
        let mut out = RgbaImage::new(pw, ph);
        let along: Vec<Option<(usize, usize, u32)>> = (0..pw as i64).map(|i| spot(x + i, w, kx, sw, blocks)).collect();
        for (j, line) in out.chunks_exact_mut(pw as usize * 4).enumerate() {
            let Some((t, b, fy)) = spot(y + j as i64, h, ky, sh, blocks) else { continue };
            let (t, b) = (t * sw as usize * 4, b * sw as usize * 4);
            for (q, a) in line.chunks_exact_mut(4).zip(&along) {
                let Some((l, r, fx)) = *a else { continue };
                let (l, r) = (l * 4, r * 4);
                for c in 0..4 {
                    let up = raw[t + l + c] as u32 * (256 - fx) + raw[t + r + c] as u32 * fx;
                    let low = raw[b + l + c] as u32 * (256 - fx) + raw[b + r + c] as u32 * fx;
                    q[c] = ((up * (256 - fy) + low * fy + 32768) >> 16) as u8;
                }
            }
        }
        out
    }

    /// ext: which kind. quality: of a JPEG, up to 100. dn puts the new file in the place of the old one.
    pub fn write(&mut self, path: &str, ext: &str, quality: u8, frame: usize) -> Sure<()> {
        let kind = ImageFormat::from_extension(ext).ok_or("dn cannot write this kind. It can write png, jpg, webp, gif, tif, bmp, ico, tga, pnm and qoi")?;
        if self.loses == "frames" && self.now.len() > 1 && format!("{kind:?}").to_uppercase() == self.kind {
            return Err("dn can save moving pictures only as gif".into());
        }
        let shot = &self.now[frame.min(self.now.len() - 1)];
        let (w, h) = shot.pixels.dimensions();
        let clear = shot.pixels.pixels().any(|p| p[3] < 255);
        let exif = self.exif.clone().map(|mut e| {
            if !self.steps.is_empty() {
                forget_small(&mut e);
            }
            e
        });
        let made = (|| -> image::ImageResult<()> {
            let mut to = std::io::BufWriter::new(std::fs::File::create(path)?);
            let raw = shot.pixels.as_raw();
            match kind {
                ImageFormat::Jpeg => {
                    let mut e = JpegEncoder::new_with_quality(&mut to, quality.clamp(1, 100));
                    if let Some(x) = exif {
                        let _ = e.set_exif_metadata(x);
                    }
                    let rgb = solid(&shot.pixels);
                    e.write_image(rgb.as_raw(), w, h, ExtendedColorType::Rgb8)?;
                    if !self.said.is_empty() {
                        // after the mark at the beginning, and after JFIF, which has to be the first
                        drop(to);
                        let mut b = std::fs::read(path)?;
                        let at = if b.get(2..4) == Some(&[0xFF, 0xE0]) { 4 + (b[4] as usize) * 256 + b[5] as usize } else { 2 };
                        b.splice(at..at, self.said.iter().copied());
                        to = std::io::BufWriter::new(std::fs::File::create(path)?);
                        to.write_all(&b)?;
                    }
                }
                ImageFormat::Png => {
                    let mut e = PngEncoder::new(&mut to);
                    if let Some(x) = exif {
                        let _ = e.set_exif_metadata(x);
                    }
                    narrow(e, &shot.pixels, clear)?;
                }
                ImageFormat::WebP => {
                    let mut e = WebPEncoder::new_lossless(&mut to);
                    if let Some(x) = exif {
                        let _ = e.set_exif_metadata(x);
                    }
                    narrow(e, &shot.pixels, clear)?;
                }
                ImageFormat::Gif => {
                    let mut e = GifEncoder::new_with_speed(&mut to, 10);
                    if self.now.len() > 1 {
                        e.set_repeat(Repeat::Infinite)?;
                    }
                    for s in &self.now {
                        e.encode_frame(Frame::from_parts((*s.pixels).clone(), 0, 0, Delay::from_numer_denom_ms(s.wait, 1)))?;
                    }
                }
                ImageFormat::Ico if w > 256 || h > 256 => {
                    let small = DynamicImage::ImageRgba8((*shot.pixels).clone()).resize(256, 256, imageops::FilterType::Lanczos3);
                    to.write_all(&in_memory(&small, kind)?)?;
                }
                _ => {
                    // an icon always has to tell what is transparent
                    let img = if kind == ImageFormat::Ico || clear && matches!(kind, ImageFormat::Tiff | ImageFormat::Tga | ImageFormat::Qoi) {
                        image::ImageBuffer::from_raw(w, h, raw.clone()).map(DynamicImage::ImageRgba8)
                    } else {
                        Some(DynamicImage::ImageRgb8(solid(&shot.pixels)))
                    };
                    to.write_all(&in_memory(&img.unwrap_or_default(), kind)?)?;
                }
            }
            to.flush()?;
            to.into_inner().map_err(|e| std::io::Error::other(e.to_string()))?.sync_all()?;
            Ok(())
        })();
        made.map_err(said)?;
        self.saved = self.steps.clone();
        Ok(())
    }
}

/// Turns that follow each other as one, and none when they come to nothing
fn whole(steps: &[Step]) -> Vec<Step> {
    let mut out: Vec<Step> = Vec::new();
    for s in steps {
        if let (Some(Step::Turn(a)), Step::Turn(b)) = (out.last(), s) {
            let t = (a + b) % 360;
            out.pop();
            if t != 0 {
                out.push(Step::Turn(t));
            }
        } else {
            out.push(s.clone());
        }
    }
    out
}

/// Where a pixel of the screen is in the picture: two neighbours, and how much of the second
fn spot(at: i64, size: u32, k: f64, there: u32, blocks: bool) -> Option<(usize, usize, u32)> {
    if at < 0 || at >= size as i64 {
        return None;
    }
    let v = (at as f64 + 0.5) * k;
    if blocks {
        let i = (v as usize).min(there as usize - 1);
        return Some((i, i, 0));
    }
    let v = (v - 0.5).clamp(0.0, there as f64 - 1.0);
    let i = v as usize;
    Some((i, (i + 1).min(there as usize - 1), ((v - i as f64) * 256.0) as u32))
}

fn moving(format: ImageFormat, data: &[u8]) -> Vec<Shot> {
    fn try_<R: BufRead + Seek>(format: ImageFormat, r: R) -> image::ImageResult<Vec<Shot>> {
        Ok(match format {
            ImageFormat::Gif => shots(GifDecoder::new(r)?.into_frames()),
            ImageFormat::Png => {
                let d = PngDecoder::new(r)?;
                if d.is_apng()? { shots(d.apng()?.into_frames()) } else { Vec::new() }
            }
            ImageFormat::WebP => {
                let d = WebPDecoder::new(r)?;
                if d.has_animation() { shots(d.into_frames()) } else { Vec::new() }
            }
            _ => Vec::new(),
        })
    }
    try_(format, Cursor::new(data)).unwrap_or_default()
}

fn more_pages(d: &[u8]) -> bool {
    let n = |at: usize, len: usize| -> Option<usize> {
        let b = d.get(at..at.checked_add(len)?)?;
        Some(if d[0] == b'I' { b.iter().rev().fold(0, |v, &x| v << 8 | x as usize) } else { b.iter().fold(0, |v, &x| v << 8 | x as usize) })
    };
    // the large kind of TIFF is laid out in another way; better to ask once too often
    n(2, 2) != Some(42) || n(4, 4).and_then(|f| n(f + 2 + n(f, 2)? * 12, 4)).is_some_and(|next| next != 0)
}

/// XMP, IPTC and comments of a JPEG file. EXIF and the colour profile go another way.
fn kept(d: &[u8]) -> Vec<u8> {
    let (mut out, mut at) = (Vec::new(), 2);
    while let Some(&[0xFF, kind, a, b]) = d.get(at..at + 4) {
        let end = at + 2 + (a as usize) * 256 + b as usize;
        let Some(part) = d.get(at..end) else { break };
        match kind {
            0xE1 if part[4..].starts_with(b"http://ns.adobe.com/xap/1.0/\0") => {
                let mut p = part.to_vec();
                // the picture stands upright now
                for mark in [&b"tiff:Orientation=\""[..], b"tiff:Orientation>"] {
                    if let Some(i) = p.windows(mark.len()).position(|w| w == mark) {
                        if let Some(c @ b'1'..=b'8') = p.get_mut(i + mark.len()) {
                            *c = b'1';
                        }
                    }
                }
                out.extend_from_slice(&p);
            }
            0xED | 0xFE => out.extend_from_slice(part),
            0xDA | 0xD9 => break,
            _ => {}
        }
        at = end;
    }
    out
}

fn in_memory(img: &DynamicImage, kind: ImageFormat) -> image::ImageResult<Vec<u8>> {
    let mut v = Cursor::new(Vec::new());
    img.write_to(&mut v, kind)?;
    Ok(v.into_inner())
}

/// On white
fn solid(p: &RgbaImage) -> RgbImage {
    let mut out = RgbImage::new(p.width(), p.height());
    for (q, o) in p.pixels().zip(out.pixels_mut()) {
        let a = q[3] as u32;
        for c in 0..3 {
            o[c] = ((q[c] as u32 * a + 255 * (255 - a) + 127) / 255) as u8;
        }
    }
    out
}

fn narrow<E: ImageEncoder>(e: E, p: &RgbaImage, clear: bool) -> image::ImageResult<()> {
    if clear {
        e.write_image(p.as_raw(), p.width(), p.height(), ExtendedColorType::Rgba8)
    } else {
        e.write_image(solid(p).as_raw(), p.width(), p.height(), ExtendedColorType::Rgb8)
    }
}

/// Takes the small picture out of EXIF data: it is in the second list, which the first one points to
fn forget_small(e: &mut [u8]) {
    let little = match e.get(..4) {
        Some(b"II*\0") => true,
        Some(b"MM\0*") => false,
        _ => return,
    };
    let word = |e: &[u8], at: usize, n: usize| -> Option<usize> {
        let b = e.get(at..at.checked_add(n)?)?;
        Some(if little { b.iter().rev().fold(0, |v, &x| v << 8 | x as usize) } else { b.iter().fold(0, |v, &x| v << 8 | x as usize) })
    };
    let _ = (|| {
        let first = word(e, 4, 4)?;
        let next = first + 2 + word(e, first, 2)? * 12;
        let second = word(e, next, 4)?;
        if second == 0 {
            return None;
        }
        let (mut at, mut size) = (0, 0);
        for i in 0..word(e, second, 2)? {
            let tag = second + 2 + i * 12;
            match word(e, tag, 2)? {
                0x201 | 0x111 => at = word(e, tag + 8, 4)?,
                0x202 | 0x117 => size = word(e, tag + 8, 4)?,
                _ => {}
            }
        }
        let end = at.checked_add(size)?.min(e.len());
        if at > 0 && at < end {
            e[at..end].fill(0);
        }
        e.get_mut(next..next + 4)?.fill(0);
        Some(())
    })();
}
