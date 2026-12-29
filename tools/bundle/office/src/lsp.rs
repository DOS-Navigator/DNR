//! What the language servers on this computer know of a program: `dn --tool lsp CONFIG`. It talks with dn as places.rs
//! does, and with the servers in the Language Server Protocol 3.17. No server comes with dn. One is started when dn finds
//! it in PATH, or CONFIG names it, and only for a folder whose owner has said yes: a server reads the project, and some
//! run its build scripts.
//!
//! Lines and columns count from 0 and columns are letters, not bytes. Requests, with what comes back:
//!
//! ```text
//! about FILE                    name, program, folder, may (yes, no or ask), state
//! allow FOLDER yes|no
//! open FILE TEXT, text FILE TEXT, saved FILE, close FILE
//! news                          s NAME FOLDER STATE TEXT; d FILE COUNT, then p LINE COL LINE COL SEVERITY SOURCE TEXT
//! hover FILE LINE COL           text
//! def|type|impl|uses FILE LINE COL,  find FILE WORDS
//!                               FILE LINE COL LINE COL TEXT KIND
//! complete FILE LINE COL        first the column where the word begins, then NUMBER LABEL KIND DETAIL
//! pick NUMBER FILE LINE COL     e FILE LINE COL LINE COL TEXT, from the end of the file to its beginning
//! format FILE TAB SPACES        the same
//! rename FILE LINE COL NAME, fix NUMBER
//!                               FILE COUNT: what `apply` would change
//! fixes FILE LINE COL LINE COL  NUMBER TITLE
//! apply                         e ... for the files that are open, w FILE for those that were changed on the disk
//! ```

use std::collections::{BTreeMap, HashMap};
use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use serde_json::{Value, json};
use url::Url;

use crate::places::{Res, no, pack, path, stopped};

/// Names of files, what the language is called, the servers in the order they are tried, and what is in the folder of a project
type Known = (&'static str, &'static str, &'static [&'static str], &'static [&'static str]);

const KNOWN: &[Known] = &[
    ("rs", "rust", &["rust-analyzer"], &["Cargo.toml", "rust-project.json"]),
    ("go", "go", &["gopls"], &["go.work", "go.mod"]),
    ("py pyi pyw", "python", &["basedpyright-langserver --stdio", "pyright-langserver --stdio", "ty server", "pylsp", "jedi-language-server"], &["pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "pyrightconfig.json"]),
    ("c h", "c", &["clangd", "ccls"], &["compile_commands.json", "compile_flags.txt", ".clangd", "CMakeLists.txt", "meson.build", "Makefile"]),
    ("cc cpp cxx c++ hh hpp hxx h++ ipp inl", "cpp", &["clangd", "ccls"], &["compile_commands.json", "compile_flags.txt", ".clangd", "CMakeLists.txt", "meson.build", "Makefile"]),
    ("ts mts cts", "typescript", &["vtsls --stdio", "typescript-language-server --stdio"], &["tsconfig.json", "package.json"]),
    ("tsx", "typescriptreact", &["vtsls --stdio", "typescript-language-server --stdio"], &["tsconfig.json", "package.json"]),
    ("js mjs cjs", "javascript", &["vtsls --stdio", "typescript-language-server --stdio"], &["jsconfig.json", "package.json"]),
    ("jsx", "javascriptreact", &["vtsls --stdio", "typescript-language-server --stdio"], &["jsconfig.json", "package.json"]),
    ("vue", "vue", &["vue-language-server --stdio"], &["package.json"]),
    ("svelte", "svelte", &["svelteserver --stdio"], &["package.json"]),
    ("pas pp inc lpr dpr dpk", "pascal", &["pasls"], &["*.lpi", "*.dproj"]),
    ("java", "java", &["jdtls"], &["pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle"]),
    ("cs", "csharp", &["csharp-ls", "roslyn-language-server --stdio", "OmniSharp -lsp"], &["*.sln", "*.slnx", "*.csproj"]),
    ("fs fsx fsi", "fsharp", &["fsautocomplete"], &["*.sln", "*.fsproj"]),
    ("php", "php", &["intelephense --stdio", "phpactor language-server"], &["composer.json"]),
    ("rb", "ruby", &["ruby-lsp", "solargraph stdio"], &["Gemfile"]),
    ("lua", "lua", &["lua-language-server", "emmylua_ls"], &[".luarc.json", ".luarc.jsonc"]),
    ("sh bash", "shellscript", &["bash-language-server start"], &[]),
    ("html htm", "html", &["vscode-html-language-server --stdio", "superhtml lsp"], &["package.json"]),
    ("css", "css", &["vscode-css-language-server --stdio"], &["package.json"]),
    ("scss", "scss", &["vscode-css-language-server --stdio"], &["package.json"]),
    ("less", "less", &["vscode-css-language-server --stdio"], &["package.json"]),
    ("json", "json", &["vscode-json-language-server --stdio"], &["package.json"]),
    ("yaml yml", "yaml", &["yaml-language-server --stdio"], &[]),
    ("toml", "toml", &["taplo lsp stdio", "tombi lsp"], &[]),
    ("cmake CMakeLists.txt", "cmake", &["neocmakelsp stdio", "cmake-language-server"], &["CMakeLists.txt"]),
    ("dockerfile Dockerfile Containerfile", "dockerfile", &["docker-langserver --stdio"], &[]),
    ("swift", "swift", &["sourcekit-lsp"], &["Package.swift"]),
    ("kt kts", "kotlin", &["kotlin-lsp --stdio", "kotlin-language-server"], &["settings.gradle.kts", "build.gradle.kts", "pom.xml"]),
    ("scala sbt", "scala", &["metals"], &["build.sbt", "build.sc"]),
    ("dart", "dart", &["dart language-server"], &["pubspec.yaml"]),
    ("zig zon", "zig", &["zls"], &["build.zig"]),
    ("nix", "nix", &["nixd", "nil"], &["flake.nix"]),
    ("md markdown", "markdown", &["marksman server"], &[".marksman.toml"]),
    ("hs lhs", "haskell", &["haskell-language-server-wrapper --lsp"], &["cabal.project", "stack.yaml", "*.cabal"]),
    ("ml mli", "ocaml", &["ocamllsp"], &["dune-project"]),
    ("ex exs", "elixir", &["expert --stdio", "elixir-ls"], &["mix.exs"]),
    ("erl hrl", "erlang", &["elp server", "erlang_ls"], &["rebar.config"]),
    ("gleam", "gleam", &["gleam lsp"], &["gleam.toml"]),
    ("clj cljs cljc edn", "clojure", &["clojure-lsp"], &["deps.edn", "project.clj"]),
    ("pl pm", "perl", &["perlnavigator --stdio"], &[]),
    ("r", "r", &["R --no-echo -e languageserver::run()"], &["DESCRIPTION"]),
    ("jl", "julia", &["jetls --stdio"], &["Project.toml"]),
    ("tf tfvars", "terraform", &["terraform-ls serve", "tofu-ls serve"], &[".terraform"]),
    ("tex bib", "latex", &["texlab"], &[".latexmkrc"]),
    ("typ", "typst", &["tinymist lsp"], &["typst.toml"]),
    ("adb ads", "ada", &["ada_language_server"], &["*.gpr"]),
    ("f f90 f95 f03 f08", "fortran", &["fortls"], &[".fortls"]),
    ("v sv svh", "verilog", &["verible-verilog-ls", "svls"], &[]),
    ("asm s nasm", "asm", &["asm-lsp"], &[".asm-lsp.toml"]),
    ("nim", "nim", &["nimlangserver"], &["*.nimble"]),
    ("gd", "gdscript", &[], &["project.godot"]),
    ("sql", "sql", &["sqls"], &[]),
    ("graphql gql", "graphql", &["graphql-lsp server -m stream"], &[]),
    ("proto", "proto", &["buf beta lsp"], &["buf.yaml"]),
];

fn hold<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The same file has the same key, however its name is written
fn key(p: &Path) -> String {
    let s = p.to_string_lossy();
    if cfg!(windows) { s.strip_prefix(r"\\?\").unwrap_or(&s).replace('/', "\\").to_lowercase() } else { s.into_owned() }
}

fn uri(p: &Path) -> String {
    Url::from_file_path(p).map_or_else(|()| String::new(), String::from)
}

fn file_of(u: &str) -> Option<PathBuf> {
    Url::parse(u).ok()?.to_file_path().ok()
}

// ---- the settings ----

#[derive(Default)]
struct Config {
    file: PathBuf,
    /// extensions, and what to start for them; nothing: `off`
    servers: Vec<(Vec<String>, String)>,
    folders: Vec<(PathBuf, bool)>,
}

const HEADER: &str = "# Language servers of dn. dn finds the usual ones by itself. Here others can be named, or one\n# can be left out, such as:\n#\n#   pas pp = C:\\tools\\pasls.exe\n#   py = off\n\n[servers]\n";

impl Config {
    fn read(file: &Path) -> Config {
        let mut c = Config { file: file.into(), ..Config::default() };
        let mut part = String::from("servers");
        for l in std::fs::read_to_string(file).unwrap_or_default().trim_start_matches('\u{feff}').lines().map(str::trim) {
            if l.is_empty() || l.starts_with('#') || l.starts_with(';') {
                continue;
            }
            if let Some(p) = l.strip_prefix('[').and_then(|l| l.strip_suffix(']')) {
                part = p.trim().to_lowercase();
                continue;
            }
            // the name of a folder may have = in it
            let Some((name, what)) = (if part == "folders" { l.rsplit_once('=') } else { l.split_once('=') }) else { continue };
            let (name, what) = (name.trim(), what.trim());
            if part == "folders" {
                c.folders.push((PathBuf::from(name), what == "yes"));
            } else {
                c.servers.push((name.split([' ', ',']).filter(|x| !x.is_empty()).map(|x| x.trim_start_matches(['*', '.']).to_lowercase()).collect(), what.into()));
            }
        }
        c
    }

    fn may(&self, root: &Path) -> &'static str {
        // the nearest folder decides
        let best = self.folders.iter().filter(|(f, _)| Path::new(&key(root)).starts_with(key(f))).max_by_key(|(f, _)| f.components().count());
        match best {
            Some((_, true)) => "yes",
            Some((f, false)) if key(f) == key(root) => "no",
            _ => "ask",
        }
    }

    fn allow(&mut self, root: &Path, yes: bool) -> Res<()> {
        // somebody may have written into it in the meantime
        let old = std::fs::read_to_string(&self.file).unwrap_or_else(|_| HEADER.into());
        let line = format!("{} = {}", root.display(), if yes { "yes" } else { "no" });
        let mut out: Vec<String> = Vec::new();
        let (mut inside, mut done) = (false, false);
        for l in old.lines() {
            if l.trim().starts_with('[') {
                inside = l.trim().eq_ignore_ascii_case("[folders]");
            } else if inside && l.rsplit_once('=').is_some_and(|(n, _)| key(Path::new(n.trim())) == key(root)) {
                continue;
            }
            out.push(l.into());
            if inside && !done {
                out.push(line.clone());
                done = true;
            }
        }
        if !done {
            out.push(String::new());
            out.push("[folders]".into());
            out.push(line);
        }
        if let Some(d) = self.file.parent() {
            let _ = std::fs::create_dir_all(d);
        }
        let new = self.file.with_extension("new");
        std::fs::write(&new, out.join("\n") + "\n").and_then(|()| std::fs::rename(&new, &self.file)).or_else(|e| no("write", e))?;
        *self = Config::read(&self.file);
        Ok(())
    }
}

/// "C:\a b\x.exe" --stdio
fn split_command(s: &str) -> Vec<String> {
    let (mut out, mut word, mut quoted, mut any) = (Vec::new(), String::new(), false, false);
    for c in s.chars() {
        match c {
            '"' => {
                quoted = !quoted;
                any = true
            }
            ' ' | '\t' if !quoted => {
                if any || !word.is_empty() {
                    out.push(std::mem::take(&mut word))
                }
                any = false
            }
            _ => word.push(c),
        }
    }
    if any || !word.is_empty() {
        out.push(word)
    }
    out
}

/// A program in PATH. A folder there that is not named in full, such as `.`, is left out: a project must not bring its own.
fn program(name: &str) -> Option<PathBuf> {
    let there = |p: PathBuf| -> Option<PathBuf> {
        #[cfg(windows)]
        {
            if p.extension().is_some_and(|e| ["exe", "cmd", "bat", "com"].iter().any(|x| e.eq_ignore_ascii_case(x))) && p.is_file() {
                return Some(p);
            }
            ["exe", "cmd", "bat"].iter().map(|x| PathBuf::from(format!("{}.{x}", p.display()))).find(|p| p.is_file())
        }
        #[cfg(not(windows))]
        {
            use std::os::unix::fs::PermissionsExt;
            p.metadata().is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0).then_some(p)
        }
    };
    if Path::new(name).is_absolute() {
        return there(name.into());
    }
    if name.contains(['/', '\\']) {
        return None;
    }
    let mut dirs: Vec<PathBuf> = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect()).unwrap_or_default();
    // where those of a language are put, whether or not the shell knows it
    if let Some(home) = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from) {
        dirs.extend([".cargo/bin", "go/bin", ".local/bin", ".dotnet/tools"].map(|d| home.join(d)));
    }
    dirs.into_iter().filter(|d| d.is_absolute()).find_map(|d| there(d.join(name)))
}

fn has(dir: &Path, mark: &str) -> bool {
    match mark.strip_prefix('*') {
        None => dir.join(mark).exists(),
        Some(end) => std::fs::read_dir(dir).is_ok_and(|mut d| d.any(|e| e.is_ok_and(|e| e.file_name().to_string_lossy().ends_with(end)))),
    }
}

/// The folder of the project that a file belongs to: the outermost one with a mark, but not beyond its repository
fn root_of(file: &Path, marks: &[&str]) -> PathBuf {
    let own = file.parent().unwrap_or(file);
    let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from);
    let mut found = None;
    for d in own.ancestors() {
        if home.as_deref() == Some(d) || d.parent().is_none() {
            break;
        }
        if marks.iter().any(|m| has(d, m)) {
            found = Some(d);
        }
        if d.join(".git").exists() {
            return found.unwrap_or(d).into();
        }
    }
    found.unwrap_or(own).into()
}

struct Choice {
    name: String,
    program: PathBuf,
    args: Vec<String>,
    root: PathBuf,
    language: String,
}

fn choose(c: &Config, file: &Path) -> Res<Choice> {
    let name = file.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let ext = file.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let known = KNOWN.iter().find(|k| k.0.split(' ').any(|x| x == name || !ext.is_empty() && x == ext));
    let marks = known.map_or(&[][..], |k| k.3);
    let language = known.map_or(ext.clone(), |k| k.1.into());
    let make = |command: &str| -> Option<Choice> {
        let mut args = split_command(command);
        if args.is_empty() {
            return None;
        }
        let first = args.remove(0);
        let program = program(&first)?;
        let name = Path::new(&first).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or(first);
        Some(Choice { name, program, args, root: root_of(file, marks), language: language.clone() })
    };
    if let Some((_, what)) = c.servers.iter().find(|(e, _)| e.iter().any(|x| *x == ext || *x == name.to_lowercase())) {
        if what.is_empty() || what.eq_ignore_ascii_case("off") {
            return no("off", "");
        }
        return make(what).map_or_else(|| no("missing", what), Ok);
    }
    let Some(known) = known else { return no("unknown", "") };
    known.2.iter().find_map(|s| make(s)).map_or_else(|| no("missing", known.2.iter().map(|s| s.split(' ').next().unwrap_or("")).collect::<Vec<_>>().join(", ")), Ok)
}

// ---- one server ----

#[derive(Default)]
struct Heard {
    answers: HashMap<i64, Result<Value, String>>,
    /// what is wrong in a file: as the server wrote it
    wrong: BTreeMap<String, (PathBuf, Vec<Value>)>,
    fresh: Vec<String>,
    edits: Vec<Value>,
    state: &'static str,
    text: String,
    news: bool,
    work: Vec<(String, String)>,
    last_words: String,
}

impl Heard {
    fn now(&mut self, state: &'static str, text: &str) {
        if self.state != state || self.text != text {
            self.state = state;
            self.text = text.into();
            self.news = true;
        }
    }
}

type Shared = Arc<(Mutex<Heard>, Condvar)>;
type Pipe = Arc<Mutex<Box<dyn Write + Send>>>;

struct Text {
    path: PathBuf,
    language: String,
    version: i64,
    lines: Vec<String>,
    whole: String,
    /// the server has it
    told: bool,
}

struct Server {
    name: String,
    root: PathBuf,
    child: Child,
    to: Pipe,
    heard: Shared,
    next: i64,
    can: Value,
    ready: bool,
    began: Instant,
    texts: HashMap<String, Text>,
}

fn write(to: &Pipe, v: &Value) -> bool {
    let body = v.to_string();
    let mut to = hold(to);
    write!(to, "Content-Length: {}\r\n\r\n{body}", body.len()).and_then(|()| to.flush()).is_ok()
}

fn read_one(from: &mut impl BufRead) -> Option<Value> {
    let mut size = None;
    loop {
        let mut l = String::new();
        if from.read_line(&mut l).ok()? == 0 {
            return None;
        }
        let l = l.trim();
        if l.is_empty() {
            if size.is_some() {
                break;
            }
            continue;
        }
        if let Some((k, v)) = l.split_once(':')
            && k.eq_ignore_ascii_case("content-length")
        {
            size = v.trim().parse::<usize>().ok().filter(|n| *n < 512 << 20);
            size?;
        }
    }
    let mut b = vec![0; size?];
    from.read_exact(&mut b).ok()?;
    Some(serde_json::from_slice(&b).unwrap_or(Value::Null))
}

fn text_at<'a>(v: &'a Value, k: &str) -> &'a str {
    v[k].as_str().unwrap_or("")
}

/// What the server says by itself, and what it asks. This runs beside the talk with dn, so a server never waits for it.
fn listen(from: impl Read, to: Pipe, heard: Shared, folders: Value, errors_end: Receiver<()>) {
    let mut from = BufReader::new(from);
    while let Some(m) = read_one(&mut from) {
        let method = m["method"].as_str().unwrap_or("");
        let id = &m["id"];
        if method.is_empty() {
            if let Some(id) = id.as_i64() {
                let a = if m["error"].is_object() { Err(text_at(&m["error"], "message").to_string()) } else { Ok(m["result"].clone()) };
                hold(&heard.0).answers.insert(id, a);
                heard.1.notify_all();
            }
            continue;
        }
        let p = &m["params"];
        if !id.is_null() {
            let result = match method {
                "workspace/configuration" => Value::Array(vec![Value::Null; p["items"].as_array().map_or(1, Vec::len)]),
                "workspace/workspaceFolders" => folders.clone(),
                "workspace/applyEdit" => {
                    hold(&heard.0).edits.push(p["edit"].clone());
                    json!({"applied": true})
                }
                "client/registerCapability" | "client/unregisterCapability" | "window/workDoneProgress/create" | "window/showMessageRequest" => Value::Null,
                "window/showDocument" => json!({"success": false}),
                m if m.starts_with("workspace/") && m.ends_with("/refresh") => Value::Null,
                _ => {
                    write(&to, &json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601, "message": "dn does not know this"}}));
                    continue;
                }
            };
            write(&to, &json!({"jsonrpc": "2.0", "id": id, "result": result}));
            continue;
        }
        let mut h = hold(&heard.0);
        match method {
            "textDocument/publishDiagnostics" => {
                if let Some(f) = file_of(text_at(p, "uri")) {
                    let k = key(&f);
                    let new = p["diagnostics"].as_array().cloned().unwrap_or_default();
                    if new.is_empty() && !h.wrong.contains_key(&k) {
                        continue;
                    }
                    if !h.fresh.contains(&k) {
                        h.fresh.push(k.clone())
                    }
                    h.wrong.insert(k, (f, new));
                }
            }
            "$/progress" => {
                let token = p["token"].to_string();
                let v = &p["value"];
                let was = h.work.iter().position(|w| w.0 == token);
                match text_at(v, "kind") {
                    "begin" => h.work.push((token, text_at(v, "title").into())),
                    "end" => {
                        if let Some(i) = was {
                            h.work.remove(i);
                        }
                    }
                    _ => {}
                }
                let mut t = h.work.last().map(|w| w.1.clone()).unwrap_or_default();
                if !t.is_empty()
                    && let Some(n) = v["percentage"].as_f64()
                {
                    t += &format!(" {n:.0} %");
                }
                if h.state != "start" {
                    h.now(if t.is_empty() { "ready" } else { "work" }, &t);
                }
            }
            "window/showMessage" if p["type"].as_i64() == Some(1) => h.last_words = text_at(p, "message").into(),
            _ => {}
        }
    }
    // its last words come by another pipe, which something it has started may keep open
    let _ = errors_end.recv_timeout(Duration::from_millis(500));
    let mut h = hold(&heard.0);
    let why = h.last_words.clone();
    h.now("dead", &why);
    heard.1.notify_all();
}

/// UTF-16 units before the letter `col`, and the reverse
fn units(line: &str, col: usize) -> usize {
    line.chars().take(col).map(char::len_utf16).sum()
}
fn letters(line: &str, units: usize) -> usize {
    let mut n = 0;
    line.chars().take_while(|c| {
        n += c.len_utf16();
        n <= units
    }).count()
}

fn lines_of(text: &str) -> Vec<String> {
    text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l).to_string()).collect()
}

impl Server {
    fn start(c: &Choice) -> Res<Server> {
        let mut cmd = Command::new(&c.program);
        cmd.args(&c.args).current_dir(&c.root).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x0800_0000); // no window
        }
        let mut child = cmd.spawn().or_else(|e| no("start", format!("{}: {e}", c.program.display())))?;
        let to: Pipe = Arc::new(Mutex::new(Box::new(child.stdin.take().expect("a pipe"))));
        let heard: Shared = Shared::default();
        hold(&heard.0).now("start", "");
        let folder = json!([{"uri": uri(&c.root), "name": c.root.file_name().unwrap_or(c.root.as_os_str()).to_string_lossy()}]);
        let (out, err) = (child.stdout.take().expect("a pipe"), child.stderr.take().expect("a pipe"));
        let (errors, errors_end) = channel::<()>();
        std::thread::spawn({
            let (to, heard, folder) = (to.clone(), heard.clone(), folder.clone());
            move || listen(out, to, heard, folder, errors_end)
        });
        std::thread::spawn({
            let heard = heard.clone();
            move || {
                let _errors = errors; // is dropped at the end, which listen() waits for
                let mut from = BufReader::new(err);
                let mut l = Vec::new();
                while from.read_until(b'\n', &mut l).is_ok_and(|n| n > 0) {
                    let t = String::from_utf8_lossy(&l).trim().to_string();
                    if !t.is_empty() {
                        hold(&heard.0).last_words = t.chars().take(300).collect();
                    }
                    l.clear();
                }
            }
        });
        let mut s = Server { name: c.name.clone(), root: c.root.clone(), child, to, heard, next: 1, can: Value::Null, ready: false, began: Instant::now(), texts: HashMap::new() };
        s.send("initialize", json!({
            "processId": std::process::id(),
            "clientInfo": {"name": "DOS Navigator Revived"},
            "rootPath": c.root.to_string_lossy(), "rootUri": uri(&c.root), "workspaceFolders": folder,
            "capabilities": {
                "general": {"positionEncodings": ["utf-16"]},
                "window": {"workDoneProgress": true},
                "workspace": {"applyEdit": true, "configuration": true, "workspaceFolders": true, "symbol": {},
                    "workspaceEdit": {"documentChanges": true, "resourceOperations": ["create", "rename"]}},
                "textDocument": {
                    "synchronization": {"didSave": true},
                    "publishDiagnostics": {"relatedInformation": false, "versionSupport": false},
                    "hover": {"contentFormat": ["plaintext", "markdown"]},
                    "completion": {"contextSupport": true, "completionItem": {"snippetSupport": false, "insertReplaceSupport": false, "documentationFormat": ["plaintext"],
                        "resolveSupport": {"properties": ["additionalTextEdits"]}}},
                    "definition": {"linkSupport": true}, "typeDefinition": {"linkSupport": true}, "implementation": {"linkSupport": true}, "references": {},
                    "formatting": {}, "rename": {"prepareSupport": false},
                    "codeAction": {"dataSupport": true, "resolveSupport": {"properties": ["edit"]},
                        "codeActionLiteralSupport": {"codeActionKind": {"valueSet": ["", "quickfix", "refactor", "source"]}}}
                }
            }
        }));
        Ok(s)
    }

    /// The number of the question
    fn send(&mut self, method: &str, params: Value) -> i64 {
        let id = self.next;
        self.next += 1;
        write(&self.to, &json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params}));
        id
    }
    fn tell(&self, method: &str, params: Value) {
        write(&self.to, &json!({"jsonrpc": "2.0", "method": method, "params": params}));
    }

    fn wait(&self, id: i64, most: Duration) -> Res<Value> {
        let until = Instant::now() + most;
        let mut h = hold(&self.heard.0);
        loop {
            if let Some(a) = h.answers.remove(&id) {
                // rust-analyzer says this while it reads the project
                return a.or_else(|why| if why.contains("content modified") { no("busy", "") } else { no("server", why) });
            }
            if h.state == "dead" {
                return no("dead", &h.text);
            }
            let over = Instant::now() >= until;
            if stopped() || over {
                drop(h);
                self.tell("$/cancelRequest", json!({"id": id}));
                return if over { no("late", "") } else { no("stopped", "") };
            }
            h = self.heard.1.wait_timeout(h, Duration::from_millis(15)).unwrap_or_else(PoisonError::into_inner).0;
        }
    }

    /// The first talk is over: tells it what is open. False: not yet
    fn greet(&mut self, most: Duration) -> Res<bool> {
        if self.ready {
            return Ok(true);
        }
        if most.is_zero() && !hold(&self.heard.0).answers.contains_key(&1) {
            return Ok(false);
        }
        self.can = self.wait(1, most)?["capabilities"].take();
        self.ready = true;
        self.tell("initialized", json!({}));
        self.tell("workspace/didChangeConfiguration", json!({"settings": {}}));
        {
            let mut h = hold(&self.heard.0);
            if h.state == "start" {
                h.now("ready", "")
            }
        }
        let keys: Vec<_> = self.texts.keys().cloned().collect();
        for k in keys {
            self.show(&k)
        }
        Ok(true)
    }

    fn show(&mut self, k: &str) {
        if !self.ready {
            return;
        }
        let t = self.texts.get_mut(k).expect("it is open");
        let m = if t.told {
            json!({"jsonrpc": "2.0", "method": "textDocument/didChange", "params": {"textDocument": {"uri": uri(&t.path), "version": t.version}, "contentChanges": [{"text": t.whole}]}})
        } else {
            t.told = true;
            json!({"jsonrpc": "2.0", "method": "textDocument/didOpen", "params": {"textDocument": {"uri": uri(&t.path), "languageId": t.language, "version": t.version, "text": t.whole}}})
        };
        write(&self.to, &m);
    }

    fn question(&mut self, method: &str, params: Value) -> Res<Value> {
        self.greet(Duration::from_secs(60))?;
        let id = self.send(method, params);
        self.wait(id, Duration::from_secs(30))
    }

    fn does(&self, what: &str) -> bool {
        !matches!(self.can[what], Value::Null | Value::Bool(false))
    }

    /// The place of a letter in a text that is open
    fn place(&self, k: &str, line: usize, col: usize) -> Value {
        json!({"line": line, "character": self.texts[k].lines.get(line).map_or(0, |l| units(l, col))})
    }
    fn at(&self, k: &str, line: usize, col: usize) -> Value {
        json!({"textDocument": {"uri": uri(&self.texts[k].path)}, "position": self.place(k, line, col)})
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        if self.ready {
            let id = self.send("shutdown", Value::Null);
            let until = Instant::now() + Duration::from_millis(700);
            while Instant::now() < until && !hold(&self.heard.0).answers.contains_key(&id) && hold(&self.heard.0).state != "dead" {
                std::thread::sleep(Duration::from_millis(5));
            }
        }
        self.tell("exit", Value::Null);
        *hold(&self.to) = Box::new(std::io::sink());
        let until = Instant::now() + Duration::from_millis(700);
        while Instant::now() < until {
            if matches!(self.child.try_wait(), Ok(Some(_))) {
                return;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

// ---- changes ----

/// In letters: from, to, the new text
type Edit = (usize, usize, usize, usize, String);

fn number(v: &Value) -> usize {
    v.as_u64().unwrap_or(0) as usize
}

fn edits_of(v: &Value, lines: &[String]) -> Vec<Edit> {
    let col = |p: &Value| {
        let l = number(&p["line"]);
        // a place behind the last line is its end
        match lines.get(l) {
            Some(t) => (l, letters(t, number(&p["character"]))),
            None => (lines.len().saturating_sub(1), lines.last().map_or(0, |t| t.chars().count())),
        }
    };
    let mut out: Vec<Edit> = v.as_array().into_iter().flatten().map(|e| {
        let r = if e["range"].is_object() { &e["range"] } else { &e["replace"] };
        let (a, b) = (col(&r["start"]), col(&r["end"]));
        (a.0, a.1, b.0, b.1, text_at(e, "newText").replace("\r\n", "\n"))
    }).collect();
    out.sort_by_key(|e| (e.0, e.1));
    // those at one place are one
    out.dedup_by(|e, last| {
        let same = (e.0, e.1) == (last.0, last.1);
        if same {
            (last.2, last.3) = (last.2, last.3).max((e.2, e.3));
            last.4 += &e.4;
        }
        same
    });
    // from the end to the beginning, so that each one leaves the places of the others alone
    out.reverse();
    out
}

fn apply(lines: &mut Vec<String>, edits: &[Edit]) {
    let cut = |l: &str, col: usize| l.char_indices().nth(col).map_or(l.len(), |c| c.0);
    for (y0, x0, y1, x1, new) in edits {
        let y1 = (*y1).min(lines.len() - 1);
        let y0 = (*y0).min(y1);
        let head = lines[y0][..cut(&lines[y0], *x0)].to_string();
        let tail = lines[y1][cut(&lines[y1], *x1)..].to_string();
        let new: Vec<String> = format!("{head}{new}{tail}").split('\n').map(str::to_string).collect();
        lines.splice(y0..=y1, new);
    }
}

enum Change {
    Edit(PathBuf, Value),
    Create(PathBuf),
    Rename(PathBuf, PathBuf),
}

fn changes_of(e: &Value, into: &mut Vec<Change>) {
    if let Some(list) = e["documentChanges"].as_array() {
        for d in list {
            let f = |k: &str| file_of(text_at(d, k));
            match text_at(d, "kind") {
                "create" => into.extend(f("uri").map(Change::Create)),
                "rename" => into.extend(f("oldUri").zip(f("newUri")).map(|(a, b)| Change::Rename(a, b))),
                "delete" => {}
                _ => into.extend(file_of(text_at(&d["textDocument"], "uri")).map(|p| Change::Edit(p, d["edits"].clone()))),
            }
        }
    } else if let Some(m) = e["changes"].as_object() {
        into.extend(m.iter().filter_map(|(u, v)| Some(Change::Edit(file_of(u)?, v.clone()))));
    }
}

// ---- words ----

/// Markdown as plain text
fn plain(s: &str) -> String {
    let mut out: Vec<String> = Vec::new();
    let mut code = false;
    for l in s.lines() {
        if l.trim_start().starts_with("```") {
            code = !code;
            continue;
        }
        if code {
            out.push(l.trim_end().into());
            continue;
        }
        let t = l.trim_end();
        if ["---", "***", "___"].contains(&t.trim()) {
            out.push(String::new());
            continue;
        }
        let mut r = String::new();
        let mut rest = t.trim_start_matches('#').trim_start_matches(if t.starts_with('#') { ' ' } else { '\0' });
        while let Some(c) = rest.chars().next() {
            // [words](address)
            if c == '['
                && let Some((words, after)) = rest[1..].split_once("](")
                && !words.contains('[')
                && let Some((_, after)) = after.split_once(')')
            {
                r += words.trim_matches('`');
                rest = after;
                continue;
            }
            if let Some(after) = rest.strip_prefix("**") {
                rest = after;
                continue;
            }
            rest = &rest[c.len_utf8()..];
            match c {
                '`' => {}
                '\\' if rest.starts_with(|c: char| c.is_ascii_punctuation()) => {
                    let c = rest.chars().next().unwrap();
                    r.push(c);
                    rest = &rest[c.len_utf8()..];
                }
                _ => r.push(c),
            }
        }
        out.push(r.replace("&nbsp;", " ").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&"));
    }
    out.dedup_by(|a, b| a.is_empty() && b.is_empty());
    out.join("\n").trim().to_string()
}

fn words_of(v: &Value) -> String {
    match v {
        Value::String(s) => plain(s),
        Value::Array(a) => a.iter().map(words_of).filter(|s| !s.is_empty()).collect::<Vec<_>>().join("\n\n"),
        Value::Object(o) if o.contains_key("language") => text_at(v, "value").trim().into(),
        Value::Object(_) if text_at(v, "kind") == "plaintext" => text_at(v, "value").trim().into(),
        Value::Object(_) => plain(text_at(v, "value")),
        _ => String::new(),
    }
}

const ITEMS: [&str; 26] = ["", "text", "method", "function", "constructor", "field", "variable", "class", "interface", "module", "property", "unit", "value", "enum", "keyword", "snippet", "color", "file",
    "reference", "folder", "member", "constant", "struct", "event", "operator", "type"];
const SYMBOLS: [&str; 27] = ["", "file", "module", "namespace", "package", "class", "method", "property", "field", "constructor", "enum", "interface", "function", "variable", "constant", "string", "number",
    "boolean", "array", "object", "key", "null", "member", "struct", "event", "operator", "type"];

fn one_line(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// How well `word` fits to what was typed: the smaller, the better
fn fits(word: &str, typed: &str) -> Option<u32> {
    if typed.is_empty() || word.starts_with(typed) {
        return Some(0);
    }
    let (w, t) = (word.to_lowercase(), typed.to_lowercase());
    if w.starts_with(&t) {
        return Some(1);
    }
    if let Some(i) = w.find(&t) {
        // at the beginning of a part of the name
        let part = word[..i.min(word.len())].ends_with(['_', '.', ':']) || word.get(i..).is_some_and(|x| x.starts_with(char::is_uppercase));
        return Some(if part { 2 } else { 4 });
    }
    let mut left = t.chars().peekable();
    let begins = w.chars().next() == left.peek().copied();
    for c in w.chars() {
        if left.peek() == Some(&c) {
            left.next();
        }
    }
    (left.peek().is_none() && begins).then_some(5)
}

fn row<const N: usize>(out: &mut Vec<u8>, words: [&str; N]) {
    for (i, w) in words.iter().enumerate() {
        if i > 0 {
            out.push(b'\t')
        }
        pack(out, w.as_bytes());
    }
    out.push(b'\n');
}

fn edit_rows(out: &mut Vec<u8>, p: &Path, edits: &[Edit]) {
    for e in edits {
        row(out, ["e", &p.to_string_lossy(), &e.0.to_string(), &e.1.to_string(), &e.2.to_string(), &e.3.to_string(), &e.4]);
    }
}

// ---- the talk with dn ----

struct Items {
    file: String,
    line: usize,
    start: usize,
    /// the server may know more when more is typed
    part: bool,
    all: Vec<Value>,
}

struct Desk {
    config: Config,
    servers: Vec<Server>,
    /// of a file that is open: where it is in `servers`, by folder and name
    of: HashMap<String, (PathBuf, String)>,
    items: Option<Items>,
    fixes: (String, Vec<Value>),
    waiting: Vec<Change>,
}

fn letter_of_word(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

impl Desk {
    fn server(&mut self, k: &str) -> Res<&mut Server> {
        let Some((root, name)) = self.of.get(k) else { return no("closed", "") };
        match self.servers.iter_mut().find(|s| s.root == *root && s.name == *name) {
            Some(s) => Ok(s),
            None => no("closed", ""),
        }
    }

    fn open(&mut self, f: &Path, text: String) -> Res<()> {
        let c = choose(&self.config, f)?;
        match self.config.may(&c.root) {
            "yes" => {}
            "no" => return no("off", ""),
            _ => return no("ask", format!("{}\t{}\t{}", c.name, c.program.display(), c.root.display())),
        }
        // one that has ended is started anew, with all that is open
        let mut old = HashMap::new();
        if let Some(i) = self.servers.iter().position(|s| s.root == c.root && s.name == c.name && hold(&s.heard.0).state == "dead") {
            old = std::mem::take(&mut self.servers[i].texts);
            self.servers.remove(i);
        }
        let i = match self.servers.iter().position(|s| s.root == c.root && s.name == c.name) {
            Some(i) => i,
            None => {
                let mut s = Server::start(&c)?;
                s.texts = old;
                s.texts.values_mut().for_each(|t| t.told = false);
                self.servers.push(s);
                self.servers.len() - 1
            }
        };
        let k = key(f);
        let s = &mut self.servers[i];
        let was = s.texts.remove(&k);
        let (version, told) = was.map_or((1, false), |t| (t.version + 1, t.told));
        s.texts.insert(k.clone(), Text { path: f.into(), language: c.language, version, lines: lines_of(&text), whole: text, told });
        self.of.insert(k.clone(), (c.root, c.name));
        s.show(&k);
        Ok(())
    }

    /// Rows for places in files
    fn places(&self, v: &Value) -> Vec<u8> {
        let mut out = Vec::new();
        let mut files: HashMap<String, Vec<String>> = HashMap::new();
        let list: Vec<&Value> = match v {
            Value::Array(a) => a.iter().collect(),
            Value::Object(_) => vec![v],
            _ => vec![],
        };
        let mut seen = std::collections::HashSet::new();
        for l in list.into_iter().take(5000) {
            // a symbol has its place inside
            let (at, name, kind) = if l["location"].is_object() { (&l["location"], text_at(l, "name"), SYMBOLS.get(number(&l["kind"])).copied().unwrap_or("")) } else { (l, "", "") };
            let (u, r) = if at["targetUri"].is_string() { (text_at(at, "targetUri"), &at["targetSelectionRange"]) } else { (text_at(at, "uri"), &at["range"]) };
            let Some(f) = file_of(u) else { continue };
            let k = key(&f);
            let open = self.servers.iter().find_map(|s| s.texts.get(&k)).map(|t| &t.lines);
            let lines = match open {
                Some(l) => l,
                None => files.entry(k).or_insert_with(|| std::fs::read(&f).map(|b| lines_of(&String::from_utf8_lossy(&b))).unwrap_or_default()),
            };
            let line = |p: &Value| lines.get(number(&p["line"])).map_or("", String::as_str);
            let (a, b) = (&r["start"], &r["end"]);
            let n = [number(&a["line"]), letters(line(a), number(&a["character"])), number(&b["line"]), letters(line(b), number(&b["character"]))];
            if !seen.insert((f.clone(), n)) {
                continue;
            }
            let n = n.map(|n| n.to_string());
            let mut text = line(a).trim().to_string();
            if !name.is_empty() {
                text = name.into();
                if !text_at(l, "containerName").is_empty() {
                    text += &format!(" ({})", text_at(l, "containerName"));
                }
            }
            row(&mut out, [&f.to_string_lossy(), &n[0], &n[1], &n[2], &n[3], &text.chars().take(300).collect::<String>(), kind]);
        }
        out
    }

    fn complete(&mut self, k: &str, line: usize, col: usize) -> Res<Vec<u8>> {
        let s = self.server(k)?;
        let l: Vec<char> = s.texts[k].lines.get(line).map(|l| l.chars().take(col).collect()).unwrap_or_default();
        let start = l.len() - l.iter().rev().take_while(|c| letter_of_word(**c)).count();
        let typed: String = l[start..].iter().collect();
        let same = self.items.as_ref().is_some_and(|i| i.file == k && i.line == line && i.start == start && !i.part);
        if !same {
            let s = self.server(k)?;
            if s.ready && !s.does("completionProvider") {
                return no("cannot", "");
            }
            let mut p = s.at(k, line, col);
            let sign = l.last().map(char::to_string).unwrap_or_default();
            let sign_of_it = start == l.len() && s.can["completionProvider"]["triggerCharacters"].as_array().is_some_and(|a| a.iter().any(|c| c.as_str() == Some(&sign)));
            p["context"] = if sign_of_it { json!({"triggerKind": 2, "triggerCharacter": sign}) } else { json!({"triggerKind": 1}) };
            let mut v = s.question("textDocument/completion", p)?;
            let part = v["isIncomplete"].as_bool().unwrap_or(false);
            let all = match if v.is_array() { v } else { v["items"].take() } {
                Value::Array(a) => a,
                _ => vec![],
            };
            self.items = Some(Items { file: k.into(), line, start, part, all });
        }
        let all = &self.items.as_ref().expect("it was just made").all;
        let mut good: Vec<(u32, &str, usize)> = Vec::new();
        for (i, v) in all.iter().enumerate() {
            let label = text_at(v, "label");
            let word = v["filterText"].as_str().unwrap_or(label);
            if let Some(n) = fits(word, &typed).or_else(|| fits(label, &typed)) {
                good.push((n, v["sortText"].as_str().unwrap_or(label), i));
            }
        }
        good.sort();
        let mut out = Vec::new();
        row(&mut out, [&start.to_string()]);
        for (_, _, i) in good.into_iter().take(300) {
            let v = &all[i];
            let mut detail = text_at(v, "detail").to_string();
            if detail.is_empty() {
                detail = format!("{} {}", text_at(&v["labelDetails"], "detail"), text_at(&v["labelDetails"], "description"));
            }
            row(&mut out, [&i.to_string(), one_line(text_at(v, "label")).as_str(), ITEMS.get(number(&v["kind"])).copied().unwrap_or(""), &one_line(&detail)]);
        }
        Ok(out)
    }

    fn pick(&mut self, n: usize, k: &str, line: usize, col: usize) -> Res<Vec<u8>> {
        let Some((start, mut v)) = self.items.as_ref().and_then(|i| Some((i.start, i.all.get(n)?.clone()))) else { return no("closed", "") };
        let s = self.server(k)?;
        // it may have to write something else as well, such as an import
        if v["additionalTextEdits"].is_null() && s.can["completionProvider"]["resolveProvider"].as_bool() == Some(true) {
            let id = s.send("completionItem/resolve", v.clone());
            if let Ok(full) = s.wait(id, Duration::from_millis(1500))
                && full.is_object()
            {
                v = full
            }
        }
        let e = &v["textEdit"];
        let mut new = e["newText"].as_str().or(v["insertText"].as_str()).unwrap_or(text_at(&v, "label")).to_string();
        if v["insertTextFormat"].as_i64() == Some(2) {
            new = without_stops(&new)
        }
        let mut from = start;
        let r = if e["range"].is_object() { &e["range"] } else { &e["replace"] };
        let t = &s.texts[k];
        if r.is_object() && number(&r["start"]["line"]) == line {
            from = t.lines.get(line).map_or(start, |l| letters(l, number(&r["start"]["character"])));
        }
        let mut all = edits_of(&v["additionalTextEdits"], &t.lines);
        all.push((line, from.min(col), line, col, new.replace("\r\n", "\n")));
        all.sort_by_key(|e| std::cmp::Reverse((e.0, e.1)));
        let mut out = Vec::new();
        edit_rows(&mut out, &t.path, &all);
        self.items = None;
        Ok(out)
    }

    /// What `apply` would do
    fn plan(&mut self, edits: &[Value]) -> Res<Vec<u8>> {
        self.waiting.clear();
        for e in edits {
            changes_of(e, &mut self.waiting)
        }
        let mut out = Vec::new();
        let mut count: Vec<(PathBuf, usize)> = Vec::new();
        for c in &self.waiting {
            let (f, n) = match c {
                Change::Edit(f, v) => (f, v.as_array().map_or(0, Vec::len)),
                Change::Create(f) | Change::Rename(f, _) => (f, 1),
            };
            match count.iter_mut().find(|x| x.0 == *f) {
                Some(x) => x.1 += n,
                None if n > 0 => count.push((f.clone(), n)),
                None => {}
            }
        }
        if count.is_empty() {
            return no("nothing", "");
        }
        for (f, n) in count {
            row(&mut out, [f.to_string_lossy().as_ref(), &n.to_string()]);
        }
        Ok(out)
    }

    fn apply(&mut self) -> Res<Vec<u8>> {
        let mut out = Vec::new();
        for c in std::mem::take(&mut self.waiting) {
            match c {
                Change::Edit(f, v) => {
                    let k = key(&f);
                    if let Some(t) = self.servers.iter().find_map(|s| s.texts.get(&k)) {
                        edit_rows(&mut out, &t.path, &edits_of(&v, &t.lines));
                        continue;
                    }
                    let old = std::fs::read(&f).or_else(|e| no("read", format!("{}: {e}", f.display())))?;
                    let Ok(old) = String::from_utf8(old) else { return no("read", format!("{} is not UTF-8", f.display())) };
                    let end = if old.contains("\r\n") { "\r\n" } else { "\n" };
                    let mut lines = lines_of(&old);
                    let edits = edits_of(&v, &lines);
                    apply(&mut lines, &edits);
                    // it takes the place of the old one when it is whole
                    let new = f.with_file_name(format!(".{}.dn-new", f.file_name().unwrap_or_default().to_string_lossy()));
                    let done = std::fs::write(&new, lines.join(end)).and_then(|()| std::fs::set_permissions(&new, std::fs::metadata(&f)?.permissions())).and_then(|()| std::fs::rename(&new, &f));
                    if let Err(e) = done {
                        let _ = std::fs::remove_file(&new);
                        return no("write", format!("{}: {e}", f.display()));
                    }
                    row(&mut out, ["w", &f.to_string_lossy()]);
                }
                Change::Create(f) => {
                    if !f.exists() {
                        std::fs::write(&f, "").or_else(|e| no("write", format!("{}: {e}", f.display())))?;
                    }
                }
                Change::Rename(a, b) => {
                    if b.exists() {
                        return no("write", format!("{} is there already", b.display()));
                    }
                    std::fs::rename(&a, &b).or_else(|e| no("write", format!("{}: {e}", a.display())))?;
                    row(&mut out, ["w", &b.to_string_lossy()]);
                }
            }
        }
        Ok(out)
    }

    fn news(&mut self) -> Vec<u8> {
        let mut out = Vec::new();
        for s in &mut self.servers {
            let _ = s.greet(Duration::ZERO);
            if !s.ready && s.began.elapsed() > Duration::from_secs(90) {
                hold(&s.heard.0).now("dead", "it does not answer");
            }
            let mut h = hold(&s.heard.0);
            if std::mem::take(&mut h.news) {
                row(&mut out, ["s", &s.name, &s.root.to_string_lossy(), h.state, &h.text]);
            }
            for k in std::mem::take(&mut h.fresh) {
                let Some((f, list)) = h.wrong.get(&k) else { continue };
                let read;
                let lines = match s.texts.get(&k) {
                    Some(t) => &t.lines,
                    None if list.is_empty() => &vec![],
                    None => {
                        read = std::fs::read(f).map(|b| lines_of(&String::from_utf8_lossy(&b))).unwrap_or_default();
                        &read
                    }
                };
                row(&mut out, ["d", &f.to_string_lossy(), &list.len().min(1000).to_string()]);
                for d in list.iter().take(1000) {
                    let n = |p: &Value| [number(&p["line"]).to_string(), lines.get(number(&p["line"])).map_or(0, |l| letters(l, number(&p["character"]))).to_string()];
                    let (a, b) = (n(&d["range"]["start"]), n(&d["range"]["end"]));
                    let grade = d["severity"].as_i64().unwrap_or(1).clamp(1, 4).to_string();
                    row(&mut out, ["p", &a[0], &a[1], &b[0], &b[1], &grade, text_at(d, "source"), text_at(d, "message").trim()]);
                }
                if list.is_empty() {
                    h.wrong.remove(&k);
                }
            }
        }
        out
    }

    fn answer(&mut self, w: &[Vec<u8>]) -> Res<Vec<u8>> {
        let text = |i: usize| w.get(i).map(|s| String::from_utf8_lossy(s).into_owned()).unwrap_or_default();
        let num = |i: usize| text(i).parse::<usize>().unwrap_or(0);
        let file = w.get(1).map(|s| path(s)).unwrap_or_default();
        let k = key(&file);
        let verb = text(0);
        let mut out = Vec::new();
        match verb.as_str() {
            "about" => {
                self.config = Config::read(&self.config.file);
                let c = choose(&self.config, &file)?;
                let state = self.servers.iter().find(|s| s.root == c.root && s.name == c.name).map_or("", |s| hold(&s.heard.0).state);
                row(&mut out, [&c.name, &c.program.to_string_lossy(), &c.root.to_string_lossy(), self.config.may(&c.root), state]);
            }
            "allow" => {
                let yes = text(2) == "yes";
                self.config.allow(&file, yes)?;
                if !yes {
                    self.servers.retain(|s| s.root != file);
                    self.of.retain(|_, (r, _)| *r != file);
                }
            }
            "open" => self.open(&file, text(2))?,
            "text" => {
                let s = self.server(&k)?;
                let t = s.texts.get_mut(&k).expect("it is open");
                let new = text(2);
                if new != t.whole {
                    t.version += 1;
                    t.lines = lines_of(&new);
                    t.whole = new;
                    s.show(&k);
                }
            }
            "saved" => {
                let s = self.server(&k)?;
                if s.ready {
                    s.tell("textDocument/didSave", json!({"textDocument": {"uri": uri(&file)}, "text": s.texts[&k].whole}));
                }
            }
            "close" => {
                if let Ok(s) = self.server(&k) {
                    if s.ready {
                        s.tell("textDocument/didClose", json!({"textDocument": {"uri": uri(&file)}}));
                    }
                    s.texts.remove(&k);
                    let (root, name) = self.of.remove(&k).expect("it is open");
                    // nobody needs it now. It takes long to start some, so one stays for the next file
                    let idle: Vec<_> = self.servers.iter().filter(|s| s.texts.is_empty() && !(s.root == root && s.name == name)).map(|s| (s.root.clone(), s.name.clone())).collect();
                    self.servers.retain(|s| !idle.contains(&(s.root.clone(), s.name.clone())));
                }
            }
            "news" => return Ok(self.news()),
            "hover" => {
                let s = self.server(&k)?;
                let p = s.at(&k, num(2), num(3));
                let v = s.question("textDocument/hover", p)?;
                return Ok(words_of(&v["contents"]).into_bytes());
            }
            "def" | "type" | "impl" | "uses" => {
                let s = self.server(&k)?;
                let mut p = s.at(&k, num(2), num(3));
                let (method, can) = match verb.as_str() {
                    "def" => ("definition", "definitionProvider"),
                    "type" => ("typeDefinition", "typeDefinitionProvider"),
                    "impl" => ("implementation", "implementationProvider"),
                    _ => ("references", "referencesProvider"),
                };
                if verb == "uses" {
                    p["context"] = json!({"includeDeclaration": true});
                }
                s.greet(Duration::from_secs(60))?;
                if !s.does(can) {
                    return no("cannot", "");
                }
                let v = s.question(&format!("textDocument/{method}"), p)?;
                return Ok(self.places(&v));
            }
            "find" => {
                let s = self.server(&k)?;
                s.greet(Duration::from_secs(60))?;
                if !s.does("workspaceSymbolProvider") {
                    return no("cannot", "");
                }
                let v = s.question("workspace/symbol", json!({"query": text(2)}))?;
                return Ok(self.places(&v));
            }
            "complete" => return self.complete(&k, num(2), num(3)),
            "pick" => {
                let k = key(&path(&w.get(2).cloned().unwrap_or_default()));
                return self.pick(num(1), &k, num(3), num(4));
            }
            "format" => {
                let s = self.server(&k)?;
                s.greet(Duration::from_secs(60))?;
                if !s.does("documentFormattingProvider") {
                    return no("cannot", "");
                }
                let v = s.question("textDocument/formatting", json!({"textDocument": {"uri": uri(&file)},
                    "options": {"tabSize": num(2).clamp(1, 16), "insertSpaces": text(3) != "no", "trimTrailingWhitespace": true, "insertFinalNewline": true}}))?;
                edit_rows(&mut out, &file, &edits_of(&v, &s.texts[&k].lines));
            }
            "rename" => {
                let s = self.server(&k)?;
                s.greet(Duration::from_secs(60))?;
                if !s.does("renameProvider") {
                    return no("cannot", "");
                }
                let mut p = s.at(&k, num(2), num(3));
                p["newName"] = text(4).into();
                let v = s.question("textDocument/rename", p)?;
                return self.plan(&[v]);
            }
            "fixes" => {
                let s = self.server(&k)?;
                s.greet(Duration::from_secs(60))?;
                if !s.does("codeActionProvider") {
                    return no("cannot", "");
                }
                let (a, b) = (s.place(&k, num(2), num(3)), s.place(&k, num(4), num(5)));
                // what is wrong in these lines
                let (y0, y1) = (num(2), num(4));
                let wrong: Vec<Value> = hold(&s.heard.0).wrong.get(&k).map(|w| w.1.iter().filter(|d| number(&d["range"]["start"]["line"]) <= y1 && number(&d["range"]["end"]["line"]) >= y0).cloned().collect()).unwrap_or_default();
                let v = s.question("textDocument/codeAction", json!({"textDocument": {"uri": uri(&file)}, "range": {"start": a, "end": b}, "context": {"diagnostics": wrong, "triggerKind": 1}}))?;
                let mut list: Vec<Value> = v.as_array().cloned().unwrap_or_default().into_iter().filter(|a| a["disabled"].is_null()).collect();
                list.sort_by_key(|a| (a["isPreferred"].as_bool() != Some(true), !text_at(a, "kind").starts_with("quickfix")));
                for (i, a) in list.iter().enumerate() {
                    row(&mut out, [&i.to_string(), one_line(text_at(a, "title")).as_str()]);
                }
                self.fixes = (k, list);
            }
            "fix" => {
                let (k, list) = (self.fixes.0.clone(), &self.fixes.1);
                let Some(mut a) = list.get(num(1)).cloned() else { return no("closed", "") };
                let s = self.server(&k)?;
                hold(&s.heard.0).edits.clear();
                if a["edit"].is_null() && a["command"].is_null() && s.can["codeActionProvider"]["resolveProvider"].as_bool() == Some(true) {
                    a = s.question("codeAction/resolve", a)?;
                }
                let mut edits = Vec::new();
                if a["edit"].is_object() {
                    edits.push(a["edit"].take())
                }
                // it is a command itself, or has one
                let c = if a["command"].is_string() { a } else { a["command"].take() };
                if c["command"].is_string() {
                    s.question("workspace/executeCommand", json!({"command": c["command"], "arguments": c["arguments"]}))?;
                    edits.append(&mut hold(&s.heard.0).edits);
                }
                return self.plan(&edits);
            }
            "apply" => return self.apply(),
            _ => return no("request", verb),
        }
        Ok(out)
    }
}

/// `add(${1:a}, ${2:b})$0` as `add(a, b)`, from a server that writes them all the same
fn without_stops(s: &str) -> String {
    let mut out = String::new();
    let mut c = s.chars().peekable();
    let mut depth = 0;
    while let Some(x) = c.next() {
        match x {
            '\\' => out.extend(c.next()),
            '$' if c.peek() == Some(&'{') => {
                c.next();
                while c.peek().is_some_and(char::is_ascii_digit) {
                    c.next();
                }
                match c.next() {
                    Some(':') => depth += 1,
                    Some('|') => {
                        // one of several: the first
                        let all: String = c.by_ref().take_while(|x| *x != '}').collect();
                        out += all.split([',', '|']).next().unwrap_or("");
                    }
                    _ => {}
                }
            }
            '$' if c.peek().is_some_and(char::is_ascii_digit) => {
                while c.peek().is_some_and(char::is_ascii_digit) {
                    c.next();
                }
            }
            '}' if depth > 0 => depth -= 1,
            _ => out.push(x),
        }
    }
    out
}

pub fn main(args: &[String]) -> i32 {
    let Some(file) = args.first() else {
        eprintln!("dn --tool lsp CONFIG");
        return 2;
    };
    let mut d = Desk { config: Config::read(Path::new(file)), servers: Vec::new(), of: HashMap::new(), items: None, fixes: Default::default(), waiting: Vec::new() };
    crate::places::serve(&mut |w| d.answer(w))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn letters_and_units() {
        let l = "a\u{1f600}b\u{e9}";
        assert_eq!(units(l, 2), 3);
        assert_eq!(letters(l, 3), 2);
        assert_eq!(letters(l, 99), 4);
    }

    #[test]
    fn edits_from_the_end() {
        let mut l = lines_of("one\r\ntwo\r\nthree");
        let at = |a, b, c, d| json!({"start": {"line": a, "character": b}, "end": {"line": c, "character": d}});
        let e = edits_of(&json!([{"range": at(0, 0, 0, 3), "newText": "1"}, {"range": at(1, 3, 2, 0), "newText": ""}, {"range": at(0, 0, 0, 0), "newText": "#"}, {"range": at(9, 0, 9, 0), "newText": "\nend"}]), &l);
        apply(&mut l, &e);
        assert_eq!(l, ["1#", "twothree", "end"]);
    }

    #[test]
    fn words() {
        assert_eq!(plain("```rust\nfn a()\n```\n---\nSee [the `book`](http://x) and **this** \\*"), "fn a()\n\nSee the book and this *");
        assert_eq!(without_stops("add(${1:a}, ${2|x,y|})$0"), "add(a, x)");
        assert!(fits("read_line", "rl").is_some() && fits("read_line", "line") < fits("read_line", "ine") && fits("abc", "x").is_none());
    }
}
