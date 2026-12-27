//! The tools of dn that are programs elsewhere, such as fd and Himalaya. dn starts itself again for them, as it does
//! for the document engine, so nothing has to be unpacked: `dn --tool fd ...` ends up here.

use std::cell::UnsafeCell;
use std::ffi::{CStr, OsString, c_char};
use std::process::exit;

use crate::Only;

/// What to run. This is written before the C library is started, so it only keeps places.
struct Want {
    name: *const c_char,
    count: usize,
    values: *const *const c_char,
    /// what dn carries for this tool
    data: *const u8,
    size: usize,
}

static WANT: Only<Want> = Only(UnsafeCell::new(Want { name: std::ptr::null(), count: 0, values: std::ptr::null(), data: std::ptr::null(), size: 0 }));

/// # Safety
/// `values` are `count` texts in UTF-8 (on Unix whatever the system gave), `data` is `size` bytes long, and they
/// all stay there.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dnr_tool_set(name: *const c_char, count: usize, values: *const *const c_char, data: *const u8, size: usize) {
    unsafe { *WANT.0.get() = Want { name, count, values, data, size } };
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
    let data = if want.size == 0 { &[] } else { unsafe { std::slice::from_raw_parts(want.data, want.size) } };
    match &*name {
        "fd" => fd::main_with(args),
        "himalaya" => mail(args),
        "elinks" => exit(crate::wasi::main(data, args)),
        "tmsu" => exit(crate::tags::main(args)),
        _ => {
            eprintln!("dn has no tool {name}");
            exit(127)
        }
    }
    exit(0)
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
