//! Where the sound goes: the sound server on Linux (pulse.rs), the system elsewhere (../../pdfium/sound.cc),
//! or a file for the tests.

use std::fs::File;
use std::io::Write;
use std::time::Instant;

/// It takes left and right in turn, about two seconds ahead, and never waits.
pub trait Out {
    /// How many pairs it takes now, in one go
    fn room(&mut self) -> usize;
    fn write(&mut self, sound: &[f32]);
    /// How many pairs were not heard yet
    fn waiting(&mut self) -> f64;
    /// False when it cannot stop in the middle: then what was not heard yet has to be given again.
    fn pause(&mut self, on: bool) -> bool;
    /// Forgets what was not heard yet
    fn flush(&mut self);
    /// 0 to 1, in even steps to the ear
    fn volume(&mut self, v: f32);
    fn lost(&mut self) -> Option<String>;
}

pub fn open(rate: u32, volume: f32) -> Result<Box<dyn Out>, String> {
    if let Ok(t) = std::env::var("DNR_SOUND") {
        if let Some((speed, path)) = t.strip_prefix("test:").and_then(|t| t.split_once(':')) {
            return Ok(Box::new(Test::open(speed.parse().unwrap_or(1.0), path, rate, volume)?));
        }
    }
    #[cfg(target_os = "linux")]
    return Ok(Box::new(crate::pulse::Pulse::open(rate, volume)?));
    #[cfg(not(target_os = "linux"))]
    return Ok(Box::new(system::System::open(rate, volume)?));
}

/// DNR_SOUND=test:SPEED:PATH writes what would be heard to a file, as fast as it would be heard
/// or SPEED times that, and what happened to it to PATH.log
struct Test {
    file: File,
    log: File,
    rate: f64,
    ahead: Vec<f32>,
    since: Instant,
    paused: bool,
    volume: f32,
}

impl Test {
    fn open(speed: f64, path: &str, rate: u32, volume: f32) -> Result<Test, String> {
        let add = |p: &str| File::options().create(true).append(true).open(p).map_err(|e| e.to_string());
        let (file, mut log) = (add(path)?, add(&format!("{path}.log"))?);
        let _ = writeln!(log, "open {rate} {volume:.2}");
        Ok(Test { file, log, rate: rate as f64 * speed, ahead: Vec::new(), since: Instant::now(), paused: false, volume })
    }

    fn play(&mut self) {
        let n = (self.since.elapsed().as_secs_f64() * self.rate) as usize;
        if self.paused || self.ahead.is_empty() {
            self.since = Instant::now();
        } else if n > 0 {
            self.since += std::time::Duration::from_secs_f64(n as f64 / self.rate);
            let v = self.volume;
            let heard: Vec<u8> = self.ahead.drain(..(n * 2).min(self.ahead.len())).flat_map(|s| (s * v).to_le_bytes()).collect();
            let _ = self.file.write_all(&heard);
        }
    }
}

impl Out for Test {
    fn room(&mut self) -> usize {
        self.play();
        (self.rate as usize * 2).saturating_sub(self.ahead.len() / 2).min(2048)
    }
    fn write(&mut self, sound: &[f32]) {
        self.play();
        self.ahead.extend(sound);
    }
    fn waiting(&mut self) -> f64 {
        self.play();
        self.ahead.len() as f64 / 2.0
    }
    fn pause(&mut self, on: bool) -> bool {
        self.play();
        self.paused = on;
        let _ = writeln!(self.log, "{}", if on { "pause" } else { "go on" });
        true
    }
    fn flush(&mut self) {
        self.play();
        self.ahead.clear();
        let _ = writeln!(self.log, "flush");
    }
    fn volume(&mut self, v: f32) {
        self.play();
        self.volume = v;
        let _ = writeln!(self.log, "volume {v:.2}");
    }
    fn lost(&mut self) -> Option<String> {
        None
    }
}

#[cfg(not(target_os = "linux"))]
mod system {
    use std::ffi::{CStr, c_char, c_int};

    // see ../../pdfium/sound.cc
    unsafe extern "C" {
        fn dnr_sound_open(rate: c_int) -> *const c_char;
        fn dnr_sound_room() -> c_int;
        fn dnr_sound_write(sound: *const f32, pairs: c_int);
        fn dnr_sound_waiting() -> f64;
        fn dnr_sound_pause(on: c_int) -> c_int;
        fn dnr_sound_flush();
        fn dnr_sound_volume(v: f32);
        fn dnr_sound_lost() -> c_int;
        fn dnr_sound_close();
    }

    /// There is one at a time
    pub struct System;

    impl System {
        pub fn open(rate: u32, volume: f32) -> Result<System, String> {
            let why = unsafe { dnr_sound_open(rate as c_int) };
            if !why.is_null() {
                return Err(unsafe { CStr::from_ptr(why) }.to_string_lossy().into_owned());
            }
            unsafe { dnr_sound_volume(volume) };
            Ok(System)
        }
    }

    impl Drop for System {
        fn drop(&mut self) {
            unsafe { dnr_sound_close() }
        }
    }

    impl super::Out for System {
        fn room(&mut self) -> usize {
            unsafe { dnr_sound_room() }.max(0) as usize
        }
        fn write(&mut self, sound: &[f32]) {
            unsafe { dnr_sound_write(sound.as_ptr(), (sound.len() / 2) as c_int) }
        }
        fn waiting(&mut self) -> f64 {
            unsafe { dnr_sound_waiting() }
        }
        fn pause(&mut self, on: bool) -> bool {
            unsafe { dnr_sound_pause(on as c_int) != 0 }
        }
        fn flush(&mut self) {
            unsafe { dnr_sound_flush() }
        }
        fn volume(&mut self, v: f32) {
            unsafe { dnr_sound_volume(v) }
        }
        fn lost(&mut self) -> Option<String> {
            (unsafe { dnr_sound_lost() } != 0).then(|| "the sound device is gone".into())
        }
    }
}