"""Word, Excel and PowerPoint files, pictures, music and program text for the document engine of dn: office_oxide,
image, resvg, Symphonia, Tree-sitter with grammars.py, and office/src in one static library, which pdf.py puts into libdnrpdf.a. build.py calls build().
"""
from pathlib import Path

import grammars

HERE = Path(__file__).resolve().parent
OXIDE, REPO, COMMIT = "0.1.17", "https://github.com/yfedoseev/office_oxide", "5f4ce46a4e66ea5159b0728d06936de287d507c6"

# (file, what is there, what takes its place). The engine has one thread with a big stack.
CHANGES = [
    ("Cargo.toml", 'crate-type = ["rlib", "cdylib", "staticlib"]', 'crate-type = ["rlib"]'),
    ("src/lib.rs", '    !cfg!(target_arch = "wasm32")\n', "    false\n"),
    ("src/xlsx/worksheet.rs", """        let (parsed, open) = std::thread::scope(|scope| {
            let scan = (!whole).then(|| {
                std::thread::Builder::new()
                    .name("office_oxide sheet scan".into())
                    .spawn_scoped(scope, || open_elements_after(piece))
            });
            let parsed = parse.feed(piece).is_ok();
            let open = scan.map(|started| match started {
                Ok(handle) => handle.join().ok().flatten(),
                Err(_) => open_elements_after(piece),
            });
            (parsed, open)
        });
""", """        let parsed = parse.feed(piece).is_ok();
        let open = (!whole).then(|| open_elements_after(piece));
"""),
    # a slide is laid out here with the places of its shapes, which the general form of a document leaves out
    ("src/lib.rs", "\nmod convert_pptx;", "\npub mod convert_pptx;"),
    ("src/convert_pptx.rs", "\npub(crate) fn convert_text_body(", "\npub fn convert_text_body("),
    ("src/convert_pptx.rs", "\nfn convert_pptx_table(", "\npub fn convert_pptx_table("),
]
# fd becomes a library whose main function is given the arguments: where Rust looks for them they only are when
# the C library started the program
FD, FD_REPO, FD_COMMIT = "10.5.2", "https://github.com/sharkdp/fd", "b2a287b3993768e0ec52f0852916917f23fb2a38"
FD_CHANGES = [
    ("Cargo.toml", '[[bin]]\nname = "fd"\n', '[lib]\nname = "fd"\n'),
    ("src/main.rs", "fn main() {\n    let result = run();", "pub fn main_with(args: Vec<std::ffi::OsString>) {\n    let result = run(args);"),
    ("src/main.rs", "fn run() -> Result<ExitCode> {\n    let mut opts = Opts::parse();",
     "fn run(args: Vec<std::ffi::OsString>) -> Result<ExitCode> {\n    let mut opts = Opts::parse_from(args);"),
]
HIMALAYA, HIMALAYA_REPO, HIMALAYA_COMMIT = "3.0.0", "https://github.com/pimalaya/himalaya", "24f28e0f0a98d646cc72f68680891e8e1aa5ff29"
# Himalaya makes the names of attachments harmless, but not for Windows, where a:b.txt is a stream of
# the file a and con.txt is a device
HIMALAYA_CHANGES = [("src/unified/attachment/download.rs", "    path_component(stripped)\n}\n", """    let name = path_component(stripped);
    if cfg!(windows) {
        windows_name(&name)
    } else {
        name
    }
}

/// A name that Windows takes for an ordinary file.
fn windows_name(name: &str) -> String {
    let mut s: String = name
        .chars()
        .map(|c| if matches!(c, ':' | '*' | '?' | '"' | '<' | '>' | '|') { '_' } else { c })
        .collect();
    while s.ends_with('.') || s.ends_with(' ') {
        s.pop();
    }
    let stem = s.split('.').next().unwrap_or("").trim().to_ascii_uppercase();
    let port = stem.len() == 4
        && (stem.starts_with("COM") || stem.starts_with("LPT"))
        && stem.ends_with(|c: char| c.is_ascii_digit());
    if s.is_empty() || port || matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$") {
        s.insert(0, '_');
    }
    s
}
""")]
# Variables of a thread become calls of __emutls_get_address, which is in office/src/own.rs
FLAGS = "-Ztls-model=emulated"


def build(name, t, zigexe, work, checkout, cargo, unpack):
    """The library for one platform, and the folders with its source and that of office_oxide"""
    base = work / f"office-{name}"
    oxide = checkout(REPO, COMMIT, base / "office_oxide")
    checkout(FD_REPO, FD_COMMIT, base / "fd")
    checkout(HIMALAYA_REPO, HIMALAYA_COMMIT, base / "himalaya")
    for what, changes in (("office_oxide", CHANGES), ("fd", FD_CHANGES), ("himalaya", HIMALAYA_CHANGES)):
        for f, old, new in changes:
            text = (base / what / f).read_text("utf-8")
            if new in text:
                continue
            if text.count(old) != 1:
                raise SystemExit(f"{what} changed: look at {f}")
            (base / what / f).write_text(text.replace(old, new), "utf-8")
    crate, mine = base / "dnroffice", HERE / "office"
    (crate / "src").mkdir(parents=True, exist_ok=True)
    files = {p.relative_to(mine): p.read_bytes() for p in (*mine.glob("Cargo.*"), *mine.glob("src/*.rs"), *mine.glob("src/*.scm"))}
    files[Path("src/tables.rs")] = (grammars.prepare(work, unpack, zigexe) / "tables.rs").read_bytes()
    for old in crate.glob("src/*.rs"):
        if old.relative_to(crate) not in files:
            old.unlink()
    for f, data in files.items():  # Cargo goes by the time of a file, so only what is new gets a new one
        if not (crate / f).exists() or (crate / f).read_bytes() != data:
            (crate / f).write_bytes(data)
    return cargo(name, t, crate, "dnroffice", zigexe, flags=FLAGS, result="libdnroffice.a"), crate, oxide