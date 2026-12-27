"""Word, Excel and PowerPoint files, pictures, music and program text for the document engine of dn: office_oxide,
image, resvg, Symphonia, Tree-sitter with grammars.py, and office/src in one static library, which pdf.py puts into libdnrpdf.a. build.py calls build().
"""
from pathlib import Path

import grammars

HERE = Path(__file__).resolve().parent
OXIDE, REPO, COMMIT = "0.1.17", "https://github.com/yfedoseev/office_oxide", "5f4ce46a4e66ea5159b0728d06936de287d507c6"

# (file, what is there, what takes its place). The engine has one thread with a big stack: Free Pascal links it, and
# knows nothing of thread-local storage.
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
# Variables of a thread become calls of __emutls_get_address, which is in office/src/lib.rs
FLAGS = "-Ztls-model=emulated"


def build(name, t, zigexe, work, checkout, cargo, unpack):
    """The library for one platform, and the folders with its source and that of office_oxide"""
    base = work / f"office-{name}"
    oxide = checkout(REPO, COMMIT, base / "office_oxide")
    for f, old, new in CHANGES:
        text = (oxide / f).read_text("utf-8")
        if text.count(old) == 1:
            (oxide / f).write_text(text.replace(old, new), "utf-8")
        elif new not in text:
            raise SystemExit(f"office_oxide changed: look at {f}")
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