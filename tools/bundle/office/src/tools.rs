//! The tools of dn that are programs elsewhere, such as fd and Himalaya. dn starts itself again for them, as it does
//! for the document engine, so nothing is unpacked: `dn --tool fd ...` ends up here.

use std::cell::UnsafeCell;
use std::ffi::{CStr, OsString, c_char, c_int};
use std::process::exit;

use crate::Only;

/// What to run. This is written before the C library is started, so it only keeps places.
struct Want {
    name: *const c_char,
    count: usize,
    values: *const *const c_char,
}

static WANT: Only<Want> = Only(UnsafeCell::new(Want { name: std::ptr::null(), count: 0, values: std::ptr::null() }));

// What pdf.py puts into the engine: the files of ExifTool, for perl/dnr_perl.c, and the program of ELinks
unsafe extern "C" {
    static dnr_exiftool_data: u8;
    static dnr_exiftool_size: u32;
    static dnr_elinks_data: u8;
    static dnr_elinks_size: u32;
    fn dnr_pdf_words(data: *const u8, size: usize, give: extern "C" fn(*mut Vec<u16>, *const u16, c_int), to: *mut Vec<u16>) -> c_int;
    fn dnr_perl_run(count: c_int, values: *mut *mut c_char, data: *const u8, size: usize) -> c_int;
}

/// Opens what zlib compressed. Says 1 when it is exactly `m` bytes long.
///
/// # Safety
/// `from` has `n` bytes and `into` room for `m`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_inflate(from: *const u8, n: usize, into: *mut u8, m: usize) -> c_int {
    // a buffer that is empty may have no address
    let (from, into) = if m == 0 { return 1 } else { unsafe { (std::slice::from_raw_parts(from, n), std::slice::from_raw_parts_mut(into, m)) } };
    let mut z = flate2::Decompress::new(true);
    let done = z.decompress(from, into, flate2::FlushDecompress::Finish);
    (matches!(done, Ok(flate2::Status::StreamEnd)) && z.total_out() == m as u64).into()
}

/// # Safety
/// `values` are `count` texts in UTF-8 (on Unix whatever the system gave), and they all stay there.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_tool_set(name: *const c_char, count: usize, values: *const *const c_char) {
    unsafe { *WANT.0.get() = Want { name, count, values } };
}

#[cfg(unix)]
fn text(s: &CStr) -> OsString {
    std::os::unix::ffi::OsStringExt::from_vec(s.to_bytes().to_vec())
}
#[cfg(windows)]
fn text(s: &CStr) -> OsString {
    s.to_string_lossy().into_owned().into()
}

/// Runs the tool that was asked for and ends the program, or comes back when there was none.
#[unsafe(no_mangle)]
pub extern "C" fn dnr_tool_run() -> i32 {
    let want = unsafe { &*WANT.0.get() };
    if want.name.is_null() {
        return -1;
    }
    let name = unsafe { CStr::from_ptr(want.name) }.to_string_lossy();
    let mut args = vec![OsString::from(&*name)];
    args.extend((0..want.count).map(|i| text(unsafe { CStr::from_ptr(*want.values.add(i)) })));
    match &*name {
        "fd" => fd::main_with(args),
        "himalaya" => mail(args),
        "elinks" => {
            let mut program = Vec::new();
            let packed = unsafe { std::slice::from_raw_parts(&raw const dnr_elinks_data, dnr_elinks_size as usize) };
            std::io::Read::read_to_end(&mut flate2::read::ZlibDecoder::new(packed), &mut program).expect("ELinks is damaged");
            exit(crate::wasi::main(&program, args))
        }
        "exiftool" => {
            let mut values: Vec<*mut c_char> = vec![want.name.cast_mut()];
            values.extend((0..want.count).map(|i| unsafe { (*want.values.add(i)).cast_mut() }));
            exit(unsafe { dnr_perl_run(values.len() as c_int, values.as_mut_ptr(), &raw const dnr_exiftool_data, dnr_exiftool_size as usize) })
        }
        "tmsu" => exit(crate::tags::main(args)),
        "places" => exit(crate::places::main()),
        "git" => {
            let args: Vec<String> = args.iter().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
            exit(crate::git::main(&args))
        }
        "lsp" => {
            let args: Vec<String> = args.iter().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
            exit(crate::lsp::main(&args))
        }
        "script" => exit(crate::script::main(&[])),
        "seek" => {
            let args: Vec<String> = args.iter().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
            exit(crate::seek::main(&args))
        }
        "day" => {
            let args: Vec<String> = args.iter().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
            exit(crate::day::main(&args))
        }
        _ => {
            eprintln!("dn has no tool {name}");
            exit(127)
        }
    }
    exit(0)
}

/// All text of a PDF, by PDFium, see dnrpdf.cc
pub fn pdf_text(b: &[u8]) -> Option<String> {
    extern "C" fn give(to: *mut Vec<u16>, text: *const u16, n: c_int) {
        let (to, text) = unsafe { (&mut *to, std::slice::from_raw_parts(text, n.max(0) as usize)) };
        // enough of it
        if to.len() < crate::words::MOST {
            to.extend_from_slice(text);
            to.push(10)
        }
    }
    let mut all = Vec::new();
    let good = unsafe { dnr_pdf_words(b.as_ptr(), b.len(), give, &mut all) };
    (good != 0).then(|| String::from_utf16_lossy(&all))
}

pub fn office_text(p: &std::path::Path) -> Option<String> {
    office_oxide::Document::open(p).ok().map(|d| d.plain_text())
}

/// ARTIST - TITLE, and all that is written about it
pub fn song_text(p: &std::path::Path) -> Option<(String, String)> {
    let l = crate::song::Song::open(p.to_str()?).ok()?.look;
    let name: Vec<&str> = [&*l.artist, &*l.title].into_iter().filter(|s| !s.is_empty()).collect();
    let name = if l.title.is_empty() { String::new() } else { name.join(" - ") };
    Some((name, [&*l.title, &*l.artist, &*l.album, &*l.year, &*l.genre].into_iter().filter(|s| !s.is_empty()).collect::<Vec<_>>().join("\n")))
}

/// What the main function of Himalaya does, apart from a word of welcome
fn mail(args: Vec<OsString>) {
    use himalaya::{cli::Cli, error, session};
    use pimalaya_cli::{clap::parse_from, error::ErrorReport, log::Logger, printer::StdoutPrinter};
    let _ = simd_cpu::SimdCpu::install_detected();
    let cli = parse_from::<Cli, _>(args);
    let mut printer = StdoutPrinter::new(&cli.json);
    let account = session::SessionAccount { config_paths: &cli.config.paths, name: cli.account.name.as_deref(), backend: cli.backend };
    let result = Logger::try_init(&cli.log).and_then(|_| match cli.cmd {
        Some(cmd) => cmd.execute(&mut printer, &mut session::Session { account, ..Default::default() }),
        None => Err(anyhow::anyhow!("A command is required, see --help")),
    });
    ErrorReport::<error::ErrorCode>::eval_coded(&mut printer, result.map_err(error::coded));
}
