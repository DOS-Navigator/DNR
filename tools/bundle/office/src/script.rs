//! The user's own commands: Lua, with a table `dn` for what is on the screen.
//!
//! `dn --tool script` is asked in the way of places.rs:
//!
//!     run FILE FOLDER OTHER CURRENT EDITED TEXT CHOSEN FILES...
//!
//! CURRENT is the file under the cursor, EDITED the one in the editor, with its TEXT and the CHOSEN part of it.
//! While it runs it asks `line`, `choose`, `yes` and `trash`; an answer begins with `+`, and with `-` when the
//! user has left it. Its answer is what dn should do now, one thing in each row:
//!
//!     say TEXT | show TITLE TEXT | open FILE LINE | go PATH | text TEXT | put TEXT
//!
//! A script may do what the user may do. The standard library is there, but for what would talk on the line
//! that dn itself listens on: `print` and `io.write` are collected and shown at the end.

use std::cell::RefCell;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::rc::Rc;
use std::time::Duration;

use mlua::{Error, HookTriggers, IntoLua, Lua, MultiValue, Table, Value, Variadic, VmState};

use crate::places::{self, No, Res, ask, begin, begin_file, bytes, no, pack, path, step, stopped};

type Lres<T> = mlua::Result<T>;
type Str = mlua::LuaString;

const LEFT: &str = "a script leaves";

#[derive(Default)]
struct Said {
    rows: Vec<Vec<Vec<u8>>>,
    printed: Vec<u8>,
}
type Out = Rc<RefCell<Said>>;

fn fail<T>(x: impl ToString) -> Lres<T> {
    Err(Error::runtime(x.to_string()))
}

fn sad(p: &Path, e: std::io::Error) -> Error {
    Error::runtime(format!("{}: {e}", p.display()))
}

fn from(e: No) -> Error {
    Error::runtime(if e.text.is_empty() { e.code.to_string() } else { e.text })
}

/// A path, from the folder the script was started in
fn at(s: &Str) -> PathBuf {
    path(&s.as_bytes())
}

fn lua_path(lua: &Lua, p: &Path) -> Lres<Str> {
    lua.create_string(bytes(p.as_os_str()))
}

/// None when the user has left the question
fn answer(kind: &str, text: &str) -> Lres<Option<String>> {
    let a = ask(kind, text).map_err(from)?;
    Ok(a.strip_prefix('+').map(str::to_string))
}

fn one_line(s: &str) -> String {
    s.replace(['\r', '\n'], " ")
}

fn info(lua: &Lua, p: &Path) -> Lres<Option<Table>> {
    let Ok(m) = std::fs::metadata(p).or_else(|_| std::fs::symlink_metadata(p)) else { return Ok(None) };
    let t = lua.create_table()?;
    t.set("path", lua_path(lua, p)?)?;
    t.set("name", lua.create_string(p.file_name().map(bytes).unwrap_or_default())?)?;
    t.set("ext", p.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default())?;
    t.set("folder", m.is_dir())?;
    t.set("size", m.len())?;
    t.set("time", places::seconds(m.modified()))?;
    Ok(Some(t))
}

/// Everything in it too when it is a folder
fn copy(a: &Path, b: &Path) -> Lres<()> {
    if stopped() {
        return fail("stopped");
    }
    let m = std::fs::symlink_metadata(a).map_err(|e| sad(a, e))?;
    if m.is_dir() {
        std::fs::create_dir_all(b).map_err(|e| sad(b, e))?;
        // what is there now: a copy into the folder itself has an end
        let all: Vec<_> = std::fs::read_dir(a).map_err(|e| sad(a, e))?.filter_map(Result::ok).collect();
        for e in all {
            if e.path() != b {
                copy(&e.path(), &b.join(e.file_name()))?;
            }
        }
        return Ok(());
    }
    #[cfg(unix)]
    if m.is_symlink() && a.is_dir() {
        return std::fs::read_link(a).and_then(|to| std::os::unix::fs::symlink(to, b)).map_err(|e| sad(b, e));
    }
    // what is there is replaced when its replacement is complete, also when both are the same file
    let mut name = b.file_name().unwrap_or_default().to_os_string();
    name.push(format!(".dn-{}", std::process::id()));
    let part = b.with_file_name(name);
    std::fs::copy(a, &part).map_err(|e| sad(a, e)).and_then(|_| std::fs::rename(&part, b).map_err(|e| sad(b, e))).inspect_err(|_| drop(std::fs::remove_file(&part)))
}

/// Two names of one file, such as those of which only the letters are larger
fn same(a: &Path, b: &Path) -> bool {
    matches!((a.canonicalize(), b.canonicalize()), (Ok(x), Ok(y)) if x == y)
}

fn free(b: &Path, over: Option<bool>) -> Lres<()> {
    if !over.unwrap_or(false) && std::fs::symlink_metadata(b).is_ok() { fail(format!("{} is there already", b.display())) } else { Ok(()) }
}

/// Runs a program to its end. What it prints comes back, and nothing of it reaches the line of dn
fn run(c: &mut Command) -> Lres<(i32, Vec<u8>, Vec<u8>)> {
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(c, 0x0800_0000); // no window of its own
    let name = c.get_program().to_string_lossy().into_owned();
    let mut p = c.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e| Error::runtime(format!("{name}: {e}")))?;
    fn all(mut r: impl Read + Send + 'static) -> std::thread::JoinHandle<Vec<u8>> {
        std::thread::spawn(move || {
            let mut b = Vec::new();
            let _ = r.read_to_end(&mut b);
            b
        })
    }
    let (o, e) = (all(p.stdout.take().unwrap()), all(p.stderr.take().unwrap()));
    let mut nap = 1;
    let code = loop {
        if let Some(s) = p.try_wait().map_err(Error::external)? {
            break s.code().unwrap_or(-1);
        }
        if stopped() {
            let _ = p.kill();
            let _ = p.wait();
            return fail("stopped");
        }
        std::thread::sleep(Duration::from_millis(nap));
        nap = (nap * 2).min(20);
    };
    Ok((code, o.join().unwrap_or_default(), e.join().unwrap_or_default()))
}

fn shown(lua: &Lua, all: &[Value]) -> Lres<Vec<u8>> {
    let text: mlua::Function = lua.globals().get("tostring")?;
    let mut out = Vec::new();
    for (i, v) in all.iter().enumerate() {
        if i > 0 {
            out.push(b'\t')
        }
        out.extend(&*text.call::<Str>(v)?.as_bytes());
    }
    Ok(out)
}

struct Here<'a> {
    file: &'a Path,
    folder: PathBuf,
    words: &'a [Vec<u8>],
}

fn table(lua: &Lua, here: &Here, out: &Out) -> Lres<Table> {
    let dn = lua.create_table()?;
    let word = |i: usize| here.words.get(i).map_or(&b""[..], |w| w);
    let given = |i: usize| -> Lres<Value> { if word(i).is_empty() { Ok(Value::Nil) } else { lua.create_string(word(i))?.into_lua(lua) } };
    dn.set("folder", given(2)?)?;
    dn.set("other", given(3)?)?;
    dn.set("file", given(4)?)?;
    dn.set("edited", given(5)?)?;
    if !word(5).is_empty() {
        dn.set("text", lua.create_string(word(6))?)?;
        dn.set("chosen", given(7)?)?;
    }
    dn.set("files", lua.create_sequence_from(here.words.iter().skip(8).map(|w| lua.create_string(w)).collect::<Lres<Vec<_>>>()?)?)?;
    dn.set("windows", cfg!(windows))?;

    // questions
    dn.set(
        "ask",
        lua.create_function(|_, (title, text): (String, Option<String>)| answer("line", &format!("{}\n{}", one_line(&title), one_line(&text.unwrap_or_default()))))?,
    )?;
    dn.set("confirm", lua.create_function(|_, text: String| Ok(answer("yes", &text)?.is_some()))?)?;
    dn.set(
        "choose",
        lua.create_function(|_, (title, list): (String, Table)| {
            let list = list.sequence_values::<Value>().collect::<Lres<Vec<_>>>()?;
            let mut text = one_line(&title);
            for v in &list {
                // of a table its name is shown
                let s = match v {
                    Value::Table(t) => t.get::<Option<String>>("name")?.unwrap_or_default(),
                    v => v.to_string()?,
                };
                text.push('\n');
                text.push_str(&one_line(&s));
            }
            if list.is_empty() {
                return Ok((Value::Nil, None));
            }
            let n = answer("choose", &text)?.and_then(|a| a.parse::<usize>().ok()).filter(|n| *n < list.len());
            Ok(n.map_or((Value::Nil, None), |n| (list[n].clone(), Some(n + 1))))
        })?,
    )?;

    // what dn does when the script has ended
    let row = |name: &'static str| {
        let out = out.clone();
        lua.create_function(move |lua, all: Variadic<Value>| {
            let mut r = vec![name.as_bytes().to_vec()];
            for v in all.iter() {
                r.push(shown(lua, std::slice::from_ref(v))?);
            }
            out.borrow_mut().rows.push(r);
            Ok(())
        })
    };
    dn.set("say", row("say")?)?;
    dn.set("replace", row("text")?)?;
    dn.set("insert", row("put")?)?;
    for name in ["open", "go"] {
        let (out, base) = (out.clone(), here.folder.clone());
        dn.set(
            name,
            lua.create_function(move |_, (p, line): (Str, Option<u32>)| {
                let p = base.join(at(&p));
                if std::fs::symlink_metadata(&p).is_err() {
                    return fail(format!("{} is not there", p.display()));
                }
                out.borrow_mut().rows.push(vec![name.into(), bytes(p.as_os_str()), line.unwrap_or(0).to_string().into()]);
                Ok(())
            })?,
        )?;
    }
    let (o, title) = (out.clone(), here.file.file_stem().unwrap_or_default().to_string_lossy().into_owned());
    dn.set(
        "show",
        lua.create_function(move |_, (text, name): (Str, Option<String>)| {
            o.borrow_mut().rows.push(vec![b"show".to_vec(), name.unwrap_or_else(|| title.clone()).into(), text.as_bytes().to_vec()]);
            Ok(())
        })?,
    )?;
    dn.set(
        "progress",
        lua.create_function(|_, (text, part, whole): (String, Option<f64>, Option<f64>)| {
            let whole = whole.unwrap_or(0.0).max(0.0) as u64;
            begin(whole, 0);
            begin_file(&one_line(&text));
            step((part.unwrap_or(0.0).max(0.0) as u64).min(whole)).map_err(|_| Error::runtime("stopped"))
        })?,
    )?;

    // files
    dn.set(
        "read",
        lua.create_function(|lua, p: Str| {
            let p = at(&p);
            lua.create_string(std::fs::read(&p).map_err(|e| sad(&p, e))?)
        })?,
    )?;
    dn.set(
        "write",
        lua.create_function(|_, (p, text): (Str, Str)| {
            let p = at(&p);
            std::fs::write(&p, &*text.as_bytes()).map_err(|e| sad(&p, e))
        })?,
    )?;
    dn.set("info", lua.create_function(|lua, p: Str| info(lua, &at(&p)))?)?;
    dn.set("exists", lua.create_function(|_, p: Str| Ok(std::fs::symlink_metadata(at(&p)).is_ok()))?)?;
    let base = here.folder.clone();
    dn.set(
        "list",
        lua.create_function(move |lua, p: Option<Str>| {
            let p = p.map_or_else(|| base.clone(), |p| at(&p));
            let mut all: Vec<_> = std::fs::read_dir(&p).map_err(|e| sad(&p, e))?.filter_map(|e| Some(e.ok()?.path())).collect();
            all.sort();
            let t = lua.create_table()?;
            for p in all {
                if let Some(i) = info(lua, &p)? {
                    t.push(i)?
                }
            }
            Ok(t)
        })?,
    )?;
    dn.set(
        "join",
        lua.create_function(|lua, (a, more): (Str, Variadic<Str>)| {
            let mut p = at(&a);
            for m in more.iter() {
                p.push(at(m));
            }
            lua_path(lua, &p)
        })?,
    )?;
    dn.set(
        "mkdir",
        lua.create_function(|_, p: Str| {
            let p = at(&p);
            std::fs::create_dir_all(&p).map_err(|e| sad(&p, e))
        })?,
    )?;
    dn.set(
        "copy",
        lua.create_function(|_, (a, b, over): (Str, Str, Option<bool>)| {
            let (a, b) = (at(&a), at(&b));
            free(&b, over)?;
            copy(&a, &b)
        })?,
    )?;
    dn.set(
        "move",
        lua.create_function(|_, (a, b, over): (Str, Str, Option<bool>)| {
            let (a, b) = (at(&a), at(&b));
            // only the letters change from small to large
            if !same(&a, &b) {
                free(&b, over)?;
            }
            let Err(e) = std::fs::rename(&a, &b) else { return Ok(()) };
            if e.kind() != std::io::ErrorKind::CrossesDevices {
                return Err(sad(&a, e));
            }
            copy(&a, &b)?;
            if a.is_dir() { std::fs::remove_dir_all(&a) } else { std::fs::remove_file(&a) }.map_err(|e| sad(&a, e))
        })?,
    )?;
    let base = here.folder.clone();
    dn.set(
        "trash",
        lua.create_function(move |_, p: Str| {
            let p = base.join(at(&p));
            if std::fs::symlink_metadata(&p).is_err() {
                return fail(format!("{} is not there", p.display()));
            }
            let a = ask("trash", &p.to_string_lossy()).map_err(from)?;
            if a.starts_with('+') { Ok(()) } else { fail(format!("{}: {}", p.display(), a.trim_start_matches('-'))) }
        })?,
    )?;

    // programs
    let base = here.folder.clone();
    dn.set(
        "run",
        lua.create_function(move |lua, (name, args): (Str, Variadic<Value>)| {
            let mut c = Command::new(at(&name));
            c.current_dir(&base);
            for a in args.iter() {
                match a {
                    Value::Table(t) => {
                        for v in t.sequence_values::<Str>() {
                            c.arg(at(&v?));
                        }
                    }
                    v => {
                        c.arg(path(&shown(lua, std::slice::from_ref(v))?));
                    }
                }
            }
            let (code, o, e) = run(&mut c)?;
            let t = lua.create_table()?;
            t.set("ok", code == 0)?;
            t.set("code", code)?;
            t.set("out", lua.create_string(o)?)?;
            t.set("err", lua.create_string(e)?)?;
            Ok(t)
        })?,
    )?;
    Ok(dn)
}

/// Nothing of the standard library may read or write the line of dn
fn quiet(lua: &Lua, here: &Here, out: &Out) -> Lres<()> {
    let g = lua.globals();
    let o = out.clone();
    g.set(
        "print",
        lua.create_function(move |lua, all: Variadic<Value>| {
            let mut s = shown(lua, &all)?;
            s.push(b'\n');
            o.borrow_mut().printed.extend(s);
            Ok(())
        })?,
    )?;
    let io: Table = g.get("io")?;
    let o = out.clone();
    io.set(
        "write",
        lua.create_function(move |lua, all: Variadic<Value>| {
            for v in all.iter() {
                let s = shown(lua, std::slice::from_ref(v))?;
                o.borrow_mut().printed.extend(s);
            }
            Ok(())
        })?,
    )?;
    let o = out.clone();
    let pen = lua.create_table()?;
    pen.set(
        "write",
        lua.create_function(move |lua, (me, all): (Table, Variadic<Value>)| {
            for v in all.iter() {
                let s = shown(lua, std::slice::from_ref(v))?;
                o.borrow_mut().printed.extend(s);
            }
            Ok(me)
        })?,
    )?;
    for name in ["flush", "setvbuf", "close"] {
        pen.set(name, lua.create_function(|_, _: MultiValue| Ok(true))?)?;
    }
    io.set("stdout", pen.clone())?;
    io.set("stderr", pen)?;
    for name in ["read", "stdin", "input", "output", "close", "popen"] {
        io.set(name, Value::Nil)?;
    }
    let lines: mlua::Function = io.get("lines")?;
    io.set("lines", lua.create_function(move |_, (name, how): (Str, Variadic<Value>)| lines.call::<MultiValue>((name, how)))?)?;

    let os: Table = g.get("os")?;
    let (o, base) = (out.clone(), here.folder.clone());
    os.set(
        "execute",
        lua.create_function(move |_, line: Option<Str>| {
            let Some(line) = line else { return Ok((Some(true), "exit", 0)) };
            #[cfg(windows)]
            let mut c = {
                let mut c = Command::new("cmd");
                std::os::windows::process::CommandExt::raw_arg(&mut c, format!("/s /c \"{}\"", line.to_string_lossy()));
                c
            };
            #[cfg(not(windows))]
            let mut c = {
                let mut c = Command::new("/bin/sh");
                c.arg("-c").arg(at(&line));
                c
            };
            let (code, a, b) = run(c.current_dir(&base))?;
            o.borrow_mut().printed.extend(a);
            o.borrow_mut().printed.extend(b);
            Ok((if code == 0 { Some(true) } else { None }, "exit", code))
        })?,
    )?;
    os.set("exit", lua.create_function(|_, _: MultiValue| fail::<()>(LEFT))?)?;
    // parts that several commands share are beside them, in lib
    let package: Table = g.get("package")?;
    let lib = here.file.parent().unwrap_or(Path::new(".")).join("lib").join("?.lua");
    package.set("path", lua_path(lua, &lib)?)
}

/// "name.lua:12: what is wrong"
fn wrong(e: &Error, name: &str) -> String {
    let (mut text, mut trace, mut e) = (String::new(), String::new(), e);
    loop {
        match e {
            Error::CallbackError { traceback, cause } => {
                if trace.is_empty() {
                    trace.clone_from(traceback)
                }
                e = cause;
            }
            Error::WithContext { cause, .. } => e = cause,
            Error::RuntimeError(s) => {
                text.push_str(s);
                break;
            }
            Error::SyntaxError { message, .. } => {
                text.push_str(message);
                break;
            }
            e => {
                text.push_str(&e.to_string());
                break;
            }
        }
    }
    if let Some(i) = text.find("\nstack traceback:") {
        if trace.is_empty() {
            trace = text[i..].to_string()
        }
        text.truncate(i)
    }
    let mark = format!("{name}:");
    if !text.starts_with(&mark) {
        // what dn itself refuses does not say where that was
        let line = trace.split(&mark).nth(1).map(|s| s.chars().take_while(char::is_ascii_digit).collect::<String>()).filter(|s| !s.is_empty());
        if let Some(line) = line {
            text = format!("{mark}{line}: {text}")
        }
    }
    text
}

fn start(words: &[Vec<u8>]) -> Res<Vec<u8>> {
    let file = path(words.get(1).map_or(&[], |w| w));
    let text = std::fs::read(&file)?;
    let text = text.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&text);
    let name = file.file_name().unwrap_or_default().to_string_lossy().into_owned();
    let folder = path(words.get(2).map_or(&[], |w| w));
    // a script speaks of files as if it was in the folder of the panel
    if !folder.as_os_str().is_empty() {
        std::env::set_current_dir(&folder)?;
    }
    let here = Here { file: &file, folder, words };
    let out = Out::default();
    let lua = Lua::new();
    let made = (|| {
        lua.set_global_hook(HookTriggers::new().every_nth_instruction(20_000), |_, _| if stopped() { fail("stopped") } else { Ok(VmState::Continue) })?;
        lua.globals().set("dn", table(&lua, &here, &out)?)?;
        quiet(&lua, &here, &out)?;
        lua.load(text).set_name(format!("@{name}")).exec()
    })();
    if let Err(e) = made
        && !e.to_string().contains(LEFT)
    {
        return no("script", wrong(&e, &name));
    }
    let mut said = out.borrow_mut();
    if !said.printed.is_empty() {
        let printed = std::mem::take(&mut said.printed);
        said.rows.push(vec![b"show".to_vec(), file.file_stem().unwrap_or_default().to_string_lossy().into_owned().into(), printed]);
    }
    let mut body = Vec::new();
    for r in &said.rows {
        for (i, w) in r.iter().enumerate() {
            if i > 0 {
                body.push(b'\t')
            }
            pack(&mut body, w)
        }
        body.push(b'\n')
    }
    Ok(body)
}

pub fn main(_: &[String]) -> i32 {
    places::serve(&mut |words| match words.first().map(|w| &**w) {
        Some(b"run") => start(words),
        w => no("request", String::from_utf8_lossy(w.unwrap_or(b""))),
    })
}
