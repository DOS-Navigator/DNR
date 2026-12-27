//! Program text for the two editors: its colours, what is defined in it, and what encloses a place. Tree-sitter reads it.
//!
//! The editor sends its text once, and after that only the lines that changed. Lines count from 0, places in them in bytes.
//!
//!   code-open NAME TEXT            NAME decides the language, or the first line does. Lines "name value":
//!                                  language, mark and end (what begins a comment, and ends it when a line does not)
//!   code-edit FIRST COUNT TEXT     COUNT lines from FIRST became the lines of TEXT, which ends with LF when there are any
//!   code-lines FIRST COUNT         a line for each one: "place length class" for each part that has a colour
//!   code-list                      "line depth kind name" for what is defined
//!   code-around LINE PLACE LINE PLACE    the next larger piece around this one, in the same form
//!   code-close
//!
//! The classes: 1 comment, 2 text, 3 number or fixed value, 4 keyword, 5 type, 6 function, 7 property, 8 heading.

use std::collections::HashMap;
use std::io::Read;
use std::ops::{ControlFlow, Range};
use std::rc::Rc;
use std::time::{Duration, Instant};

use tree_sitter::{InputEdit, Language, Node, ParseOptions, Parser, Point, Query, QueryCursor, QueryCursorOptions, StreamingIterator, Tree};

use crate::tables::TABLES;

type Answer<T> = Result<T, String>;

/// More than this in one line is no program that somebody reads
const WIDEST: usize = 20_000;

struct Kind {
    /// as it is shown
    title: &'static str,
    /// names of files or their extensions, and what other languages call it
    names: &'static str,
    /// of its table, see grammars.py
    table: &'static str,
    language: fn() -> Language,
    colours: &'static [&'static str],
    inside: &'static str,
    list: &'static str,
    /// comments
    mark: &'static str,
    end: &'static str,
}

macro_rules! kinds {
    ($($title:literal, $names:literal, $table:literal, $language:expr, [$($colours:expr),*], $inside:expr, $list:expr, $mark:literal, $end:literal;)*) => {
        &[$(Kind { title: $title, names: $names, table: $table, language: || $language.into(), colours: &[$($colours),*], inside: $inside, list: $list, mark: $mark, end: $end }),*]
    };
}

// The grammars that bring no list of what is defined get it here
const LIST_BASH: &str = "(function_definition name: (word) @name) @definition.function";
const LIST_CSS: &str = "(rule_set (selectors) @name) @definition.rule (keyframes_statement (keyframes_name) @name) @definition.rule";
const LIST_HEADINGS: &str = "(section (atx_heading (inline) @name)) @definition.heading (section (setext_heading (paragraph) @name)) @definition.heading";
const LIST_HTML: &str = "(element (start_tag (tag_name) @kind (#match? @kind \"^[hH][1-6]$\")) (text) @name) @definition.heading";
const LIST_INI: &str = "(section (section_name (text) @name)) @definition.section";
const LIST_MAKE: &str = "(rule (targets) @name) @definition.rule";
const LIST_PASCAL: &str = "(defProc header: (declProc name: (_) @name)) @definition.function
(declType name: (identifier) @name type: (declClass)) @definition.class
(declType name: (identifier) @name type: (declIntf)) @definition.interface";
const LIST_TOML: &str = "(table (bare_key) @name) @definition.section (table (dotted_key) @name) @definition.section
(table_array_element (bare_key) @name) @definition.section (table_array_element (dotted_key) @name) @definition.section";
const LIST_TS: &str = "(function_declaration name: (_) @name) @definition.function
(class_declaration name: (_) @name) @definition.class
(method_definition name: (_) @name) @definition.method";
const LIST_KOTLIN: &str = "(class_declaration name: (_) @name) @definition.class (object_declaration name: (_) @name) @definition.class
(function_declaration name: (_) @name) @definition.function";
const LIST_ZIG: &str = "(function_declaration name: (_) @name) @definition.function";
const LIST_SQL: &str = "(create_table (object_reference) @name) @definition.table (create_view (object_reference) @name) @definition.view
(create_function (object_reference) @name) @definition.function";
const LIST_POWERSHELL: &str = "(function_statement (function_name) @name) @definition.function (class_statement . (simple_name) @name) @definition.class";
const LIST_BATCH: &str = "(label) @name @definition.label";
const LIST_ASM: &str = "(label (ident) @name) @definition.label";

static KINDS: &[Kind] = kinds! {
    "C", "c h", "c", tree_sitter_c::LANGUAGE, [tree_sitter_c::HIGHLIGHT_QUERY], "", tree_sitter_c::TAGS_QUERY, "//", "";
    "C++", "cpp cc cxx c++ hpp hh hxx h++ inl ipp ino", "cpp", tree_sitter_cpp::LANGUAGE, [tree_sitter_c::HIGHLIGHT_QUERY, tree_sitter_cpp::HIGHLIGHT_QUERY], "", tree_sitter_cpp::TAGS_QUERY, "//", "";
    "C#", "cs csx csharp c_sharp", "c_sharp", tree_sitter_c_sharp::LANGUAGE, [tree_sitter_c_sharp::HIGHLIGHTS_QUERY], "", tree_sitter_c_sharp::TAGS_QUERY, "//", "";
    "Java", "java", "java", tree_sitter_java::LANGUAGE, [tree_sitter_java::HIGHLIGHTS_QUERY], "", tree_sitter_java::TAGS_QUERY, "//", "";
    "Kotlin", "kt kts kotlin", "kotlin", tree_sitter_kotlin_ng::LANGUAGE, [KOTLIN], "", LIST_KOTLIN, "//", "";
    "Swift", "swift", "swift", tree_sitter_swift::LANGUAGE, [tree_sitter_swift::HIGHLIGHTS_QUERY], "", tree_sitter_swift::TAGS_QUERY, "//", "";
    "Go", "go golang", "go", tree_sitter_go::LANGUAGE, [tree_sitter_go::HIGHLIGHTS_QUERY], "", tree_sitter_go::TAGS_QUERY, "//", "";
    "Rust", "rs rust", "rust", tree_sitter_rust::LANGUAGE, [tree_sitter_rust::HIGHLIGHTS_QUERY], "", tree_sitter_rust::TAGS_QUERY, "//", "";
    "Zig", "zig zon", "zig", tree_sitter_zig::LANGUAGE, [tree_sitter_zig::HIGHLIGHTS_QUERY], "", LIST_ZIG, "//", "";
    "Dart", "dart", "dart", tree_sitter_dart::LANGUAGE, [tree_sitter_dart::HIGHLIGHTS_QUERY], "", tree_sitter_dart::TAGS_QUERY, "//", "";
    "Python", "py pyw pyi python python3 sconstruct", "python", tree_sitter_python::LANGUAGE, [tree_sitter_python::HIGHLIGHTS_QUERY], "", tree_sitter_python::TAGS_QUERY, "#", "";
    "Ruby", "rb rake gemspec ruby rakefile gemfile", "ruby", tree_sitter_ruby::LANGUAGE, [tree_sitter_ruby::HIGHLIGHTS_QUERY], "", tree_sitter_ruby::TAGS_QUERY, "#", "";
    "Lua", "lua luau", "lua", tree_sitter_lua::LANGUAGE, [tree_sitter_lua::HIGHLIGHTS_QUERY], "", tree_sitter_lua::TAGS_QUERY, "--", "";
    "R", "r rprofile", "r", tree_sitter_r::LANGUAGE, [tree_sitter_r::HIGHLIGHTS_QUERY], "", tree_sitter_r::TAGS_QUERY, "#", "";
    "PHP", "php php3 php4 php5 phtml", "php", tree_sitter_php::LANGUAGE_PHP, [tree_sitter_php::HIGHLIGHTS_QUERY], INSIDE_PHP, tree_sitter_php::TAGS_QUERY, "//", "";
    "JavaScript", "js mjs cjs jsx javascript node", "javascript", tree_sitter_javascript::LANGUAGE, [tree_sitter_javascript::HIGHLIGHT_QUERY, tree_sitter_javascript::JSX_HIGHLIGHT_QUERY], "", tree_sitter_javascript::TAGS_QUERY, "//", "";
    "TypeScript", "ts mts cts typescript", "typescript", tree_sitter_typescript::LANGUAGE_TYPESCRIPT, [tree_sitter_javascript::HIGHLIGHT_QUERY, tree_sitter_typescript::HIGHLIGHTS_QUERY], "", LIST_TS, "//", "";
    "TypeScript with JSX", "tsx", "tsx", tree_sitter_typescript::LANGUAGE_TSX, [tree_sitter_javascript::HIGHLIGHT_QUERY, tree_sitter_javascript::JSX_HIGHLIGHT_QUERY, tree_sitter_typescript::HIGHLIGHTS_QUERY], "", LIST_TS, "//", "";
    "Pascal", "pas pp dpr lpr dpk inc delphi", "pascal", tree_sitter_pascal::LANGUAGE, [PASCAL], "", LIST_PASCAL, "//", "";
    "Assembler", "asm s nasm", "asm", tree_sitter_asm::LANGUAGE, [tree_sitter_asm::HIGHLIGHTS_QUERY], "", LIST_ASM, ";", "";
    "Shell", "sh bash zsh ksh dash ash bashrc profile bash_profile zshrc zprofile pkgbuild apkbuild shell", "bash", tree_sitter_bash::LANGUAGE, [tree_sitter_bash::HIGHLIGHT_QUERY], "", LIST_BASH, "#", "";
    "PowerShell", "ps1 psm1 psd1 powershell pwsh", "powershell", tree_sitter_powershell::LANGUAGE, [tree_sitter_powershell::HIGHLIGHTS_QUERY], "", LIST_POWERSHELL, "#", "";
    "Batch", "bat cmd btm batch", "batch", tree_sitter_batch::LANGUAGE, [tree_sitter_batch::HIGHLIGHTS_QUERY], "", LIST_BATCH, "rem", "";
    "SQL", "sql ddl dml", "sql", tree_sitter_sequel::LANGUAGE, [tree_sitter_sequel::HIGHLIGHTS_QUERY], "", LIST_SQL, "--", "";
    "Emacs Lisp", "el emacs elisp", "elisp", tree_sitter_elisp::LANGUAGE, [tree_sitter_elisp::HIGHLIGHTS_QUERY], "", tree_sitter_elisp::TAGS_QUERY, ";", "";
    "Nix", "nix", "nix", tree_sitter_nix::LANGUAGE, [tree_sitter_nix::HIGHLIGHTS_QUERY], "", "", "#", "";
    "HTML", "html htm xhtml", "html", tree_sitter_html::LANGUAGE, [tree_sitter_html::HIGHLIGHTS_QUERY], tree_sitter_html::INJECTIONS_QUERY, LIST_HTML, "<!--", "-->";
    "CSS", "css", "css", tree_sitter_css::LANGUAGE, [tree_sitter_css::HIGHLIGHTS_QUERY], "", LIST_CSS, "/*", "*/";
    "XML", "xml svg xsd xsl xslt rss atom xaml csproj vbproj fsproj props targets resx plist kml gpx wsdl lpi lpk", "xml", tree_sitter_xml::LANGUAGE_XML, [tree_sitter_xml::XML_HIGHLIGHT_QUERY], "", "", "<!--", "-->";
    "JSON", "json jsonc json5 geojson webmanifest ipynb", "json", tree_sitter_json::LANGUAGE, [tree_sitter_json::HIGHLIGHTS_QUERY, "(pair key: (_) @property)"], "", "", "", "";
    "YAML", "yaml yml clang-format", "yaml", tree_sitter_yaml::LANGUAGE, [tree_sitter_yaml::HIGHLIGHTS_QUERY], "", "", "#", "";
    "TOML", "toml", "toml", tree_sitter_toml_ng::LANGUAGE, [tree_sitter_toml_ng::HIGHLIGHTS_QUERY], "", LIST_TOML, "#", "";
    "INI", "ini cfg conf desktop service socket timer editorconfig gitconfig gitmodules", "ini", tree_sitter_ini::LANGUAGE, [tree_sitter_ini::HIGHLIGHTS_QUERY], "", LIST_INI, ";", "";
    "Markdown", "md markdown mkd mdown", "markdown", tree_sitter_md::LANGUAGE, [tree_sitter_md::HIGHLIGHT_QUERY_BLOCK], tree_sitter_md::INJECTION_QUERY_BLOCK, LIST_HEADINGS, "<!--", "-->";
    "", "markdown_inline", "markdown_inline", tree_sitter_md::INLINE_LANGUAGE, [tree_sitter_md::HIGHLIGHT_QUERY_INLINE], "", "", "", "";
    "Makefile", "makefile gnumakefile mk mak make", "make", tree_sitter_make::LANGUAGE, [tree_sitter_make::HIGHLIGHTS_QUERY], "", LIST_MAKE, "#", "";
    "CMake", "cmake cmakelists.txt", "cmake", tree_sitter_cmake::LANGUAGE, [tree_sitter_cmake::HIGHLIGHTS_QUERY], "", "", "#", "";
    "Dockerfile", "dockerfile containerfile", "containerfile", tree_sitter_containerfile::LANGUAGE, [tree_sitter_containerfile::HIGHLIGHTS_QUERY], tree_sitter_containerfile::INJECTIONS_QUERY, "", "#", "";
    "Changes", "diff patch rej", "diff", tree_sitter_diff::LANGUAGE, [tree_sitter_diff::HIGHLIGHTS_QUERY], "", "", "", "";
};

const INSIDE_PHP: &str = "((text) @injection.content (#set! injection.language \"html\") (#set! injection.combined))";
const KOTLIN: &str = include_str!("kotlin.scm");
const PASCAL: &str = include_str!("../../../grammars/tree-sitter-pascal/queries/highlights.scm");

/// The class of a capture. The grammars come from many hands, and so do the names.
fn class(name: &str) -> u8 {
    let first = name.split('.').next().unwrap_or("");
    match name {
        "variable.builtin" | "variable.member" | "variable.object.member" => return 7,
        "string.special.key" => return 7,
        "text.title" | "markup.heading" | "text.strong" | "text.emphasis" | "markup.bold" | "markup.italic" => return 8,
        "text.literal" | "text.uri" | "text.reference" | "markup.raw" | "markup.link" => return 2,
        "diff.plus" => return 2,
        "diff.minus" => return 4,
        _ => {}
    }
    match first {
        "comment" => 1,
        "string" | "character" | "escape" => 2,
        "number" | "boolean" | "float" | "constant" => 3,
        "keyword" | "conditional" | "repeat" | "include" | "import" | "exception" | "storageclass" | "preproc" | "tag" => 4,
        "type" | "constructor" | "namespace" | "module" => 5,
        "function" | "method" => 6,
        "property" | "field" | "attribute" | "label" => 7,
        "title" => 8,
        _ => 0,
    }
}

/// One of the two tables of a grammar
pub type Table = unsafe extern "C" fn(small: i32, size: *mut usize) -> *mut u8;

/// Unpacks the tables of a grammar. The bigger ones are packed, and they are the most of it.
fn fill(name: &str) {
    let Some((_, table, packed)) = TABLES.iter().find(|t| t.0 == name) else { return };
    let mut all = flate2::read::ZlibDecoder::new(*packed);
    for small in [0, 1] {
        let mut size = 0;
        // there is one thread, and nobody has asked for this language before
        let place = unsafe {
            let at = table(small, &mut size);
            std::slice::from_raw_parts_mut(at, size)
        };
        let _ = all.read_exact(place);
        // they are numbers of two bytes, written with the lower one first
        if cfg!(target_endian = "big") {
            place.chunks_exact_mut(2).for_each(|n| n.swap(0, 1));
        }
    }
}

struct Grammar {
    language: Language,
    colours: Query,
    classes: Vec<u8>,
    inside: Option<Query>,
    list: Option<Query>,
}

impl Grammar {
    fn new(k: &Kind) -> Answer<Self> {
        fill(k.table);
        let language = (k.language)();
        let query = |s: &str| Query::new(&language, s).map_err(|e| format!("{}: {e}", k.title));
        let colours = query(&k.colours.join("\n"))?;
        let classes = colours.capture_names().iter().map(|n| class(n)).collect();
        let maybe = |s: &str| if s.is_empty() { Ok(None) } else { query(s).map(Some) };
        Ok(Grammar { classes, colours, inside: maybe(k.inside)?, list: maybe(k.list)?, language })
    }
}

/// What is in the file, by its name or by the program that its first line asks for
fn kind_of(name: &str, first: &str) -> Option<usize> {
    let name = name.rsplit(['/', '\\']).next().unwrap_or("").to_lowercase();
    let known = |w: &str| if w.is_empty() { None } else { KINDS.iter().position(|k| k.names.split(' ').any(|n| n == w)) };
    let whole = name.trim_start_matches('.');
    let ext = name.rsplit_once('.').map_or("", |(_, e)| e);
    known(whole).or_else(|| known(ext)).or_else(|| if whole.starts_with("dockerfile") || whole.starts_with("makefile") { known(&whole[..whole.len().min(if whole.starts_with('d') { 10 } else { 8 })]) } else { None }).or_else(|| {
        let line = first.strip_prefix("#!")?;
        let mut words = line.split([' ', '/', '\t']).filter(|w| !w.is_empty() && !w.starts_with('-') && !w.contains('='));
        let program = words.by_ref().skip_while(|w| ["usr", "bin", "local", "env"].contains(w)).next()?;
        known(program.trim_end_matches(|c: char| c.is_ascii_digit() || c == '.'))
    }).or_else(|| if first.starts_with("<?xml") { known("xml") } else if first.starts_with("<?php") { known("php") } else { None })
}

/// Text in another language, like the scripts in a web page
struct Part {
    kind: usize,
    ranges: Vec<tree_sitter::Range>,
    tree: Tree,
}

pub struct Code {
    text: String,
    /// where every line begins
    lines: Vec<usize>,
    kind: usize,
    tree: Option<Tree>,
    known: HashMap<usize, Option<Rc<Grammar>>>,
    /// what was found inside already, until the next change
    parts: HashMap<(usize, usize, usize), Option<Rc<Part>>>,
}

/// Ends a search or a reading that takes longer than this. What nobody wrote by hand, like a hundred
/// thousand brackets in each other, could take minutes otherwise
fn limit<T>(seconds: f32) -> impl FnMut(&T) -> ControlFlow<()> {
    let end = Instant::now() + Duration::from_secs_f32(seconds);
    move |_| if Instant::now() < end { ControlFlow::Continue(()) } else { ControlFlow::Break(()) }
}

fn parse(p: &mut Parser, text: &str, old: Option<&Tree>, seconds: f32) -> Option<Tree> {
    let mut late = limit(seconds);
    p.parse_with_options(&mut |at, _| &text.as_bytes()[at.min(text.len())..], old, Some(ParseOptions::new().progress_callback(&mut late)))
}

fn starts(text: &str) -> Vec<usize> {
    std::iter::once(0).chain(text.bytes().enumerate().filter(|(_, b)| *b == b'\n').map(|(i, _)| i + 1)).collect()
}

impl Code {
    fn grammar(&mut self, kind: usize) -> Option<Rc<Grammar>> {
        self.known.entry(kind).or_insert_with(|| Grammar::new(&KINDS[kind]).map(Rc::new).ok()).clone()
    }

    pub fn open(name: &str, text: String) -> Answer<Self> {
        let kind = kind_of(name, text.split('\n').next().unwrap_or("")).ok_or("this language is not known")?;
        let mut c = Code { lines: starts(&text), text, kind, tree: None, known: HashMap::new(), parts: HashMap::new() };
        c.known.insert(kind, Some(Rc::new(Grammar::new(&KINDS[kind])?)));
        c.read(None)?;
        Ok(c)
    }

    pub fn about(&self) -> String {
        let k = &KINDS[self.kind];
        format!("language {}\nmark {}\nend {}\n", k.title, k.mark, k.end)
    }

    fn read(&mut self, old: Option<Tree>) -> Answer<()> {
        let g = self.grammar(self.kind).ok_or("this language is not known")?;
        let mut p = Parser::new();
        p.set_language(&g.language).map_err(|e| e.to_string())?;
        self.tree = parse(&mut p, &self.text, old.as_ref(), 10.0);
        self.parts.clear();
        self.tree.as_ref().map(|_| ()).ok_or("this text is too hard to read".into())
    }

    fn place(&self, at: usize) -> Point {
        let row = self.lines.partition_point(|l| *l <= at) - 1;
        Point { row, column: at - self.lines[row] }
    }

    fn start(&self, line: usize) -> usize {
        self.lines.get(line).copied().unwrap_or(self.text.len())
    }

    pub fn edit(&mut self, first: usize, count: usize, new: &str) -> Answer<()> {
        // only what is different, so that most of the tree stays as it is
        let (mut from, mut to) = (self.start(first), self.start(first.saturating_add(count)));
        let mut new = new;
        if from == self.text.len() && first >= self.lines.len() {
            return Err("there is no such line".into());
        }
        let same = self.text[from..to].bytes().zip(new.bytes()).take_while(|(a, b)| a == b).count();
        let same = (0..=same).rev().find(|n| self.text.is_char_boundary(from + n) && new.is_char_boundary(*n)).unwrap_or(0);
        (from, new) = (from + same, &new[same..]);
        let same = self.text[from..to].bytes().rev().zip(new.bytes().rev()).take_while(|(a, b)| a == b).count();
        let same = (0..=same).rev().find(|n| self.text.is_char_boundary(to - n) && new.is_char_boundary(new.len() - n)).unwrap_or(0);
        (to, new) = (to - same, &new[..new.len() - same]);
        if from == to && new.is_empty() {
            return Ok(());
        }
        let (start_position, old_end_position) = (self.place(from), self.place(to));
        self.text.replace_range(from..to, new);
        self.lines = starts(&self.text);
        let end = from + new.len();
        let change = InputEdit { start_byte: from, old_end_byte: to, new_end_byte: end, start_position, old_end_position, new_end_position: self.place(end) };
        let mut old = self.tree.take();
        if let Some(t) = &mut old {
            t.edit(&change);
        }
        self.read(old)
    }

    /// Paints the classes of one tree over what is in `out`, which is for the bytes of `r`
    fn paint(&self, g: &Grammar, tree: &Tree, r: &Range<usize>, out: &mut [u8]) {
        let mut cursor = QueryCursor::new();
        cursor.set_match_limit(1 << 16);
        cursor.set_byte_range(r.clone());
        let mut all: Vec<(usize, usize, usize, u8)> = Vec::new();
        let mut late = limit(0.5);
        let mut it = cursor.captures_with_options(&g.colours, tree.root_node(), self.text.as_bytes(), QueryCursorOptions::new().progress_callback(&mut late));
        while let Some((m, i)) = it.next() {
            let c = m.captures()[*i];
            let n = c.node.byte_range();
            if n.start < r.end && n.end > r.start && !g.colours.capture_names()[c.index as usize].starts_with('_') {
                all.push((n.start, usize::MAX - n.end, m.pattern_index, g.classes[c.index as usize]));
            }
        }
        // the inner one wins, and of those for the same piece the last one that has a colour
        all.sort();
        for group in all.chunk_by(|a, b| (a.0, a.1) == (b.0, b.1)) {
            let class = group.iter().rev().map(|x| x.3).find(|c| *c > 0).unwrap_or(0);
            let (from, to) = (group[0].0.max(r.start), (usize::MAX - group[0].1).min(r.end));
            out[from - r.start..to - r.start].fill(class);
        }
    }

    /// The parts in another language that touch the bytes of `r`
    fn inside(&mut self, kind: usize, tree: &Tree, r: &Range<usize>) -> Vec<Rc<Part>> {
        let Some(g) = self.grammar(kind) else { return Vec::new() };
        let Some(q) = &g.inside else { return Vec::new() };
        let (names, text) = (q.capture_names(), self.text.as_bytes());
        let mut found: Vec<(usize, Vec<Node>)> = Vec::new();
        let mut one: HashMap<usize, Vec<Node>> = HashMap::new();
        for together in [false, true] {
            // what belongs together, like the HTML around PHP, is read as a whole
            let set = |p: usize, key: &str| q.property_settings(p).iter().find(|s| &*s.key == key);
            if together && !(0..q.pattern_count()).any(|p| set(p, "injection.combined").is_some()) {
                break;
            }
            let mut cursor = QueryCursor::new();
            if !together {
                cursor.set_byte_range(r.clone());
            }
            let mut late = limit(0.5);
            let mut it = cursor.matches_with_options(q, tree.root_node(), text, QueryCursorOptions::new().progress_callback(&mut late));
            while let Some(m) = it.next() {
                if set(m.pattern_index, "injection.combined").is_some() != together {
                    continue;
                }
                let (mut content, mut language) = (Vec::new(), None);
                for c in m.captures() {
                    match names[c.index as usize] {
                        "injection.content" => content.push(c.node),
                        "injection.language" => language = self.text.get(c.node.byte_range()).map(str::to_string),
                        _ => {}
                    }
                }
                let language = set(m.pattern_index, "injection.language").and_then(|s| s.value.as_deref().map(str::to_string)).or(language);
                let Some(kind) = language.and_then(|l| kind_of(&l.to_lowercase(), "")) else { continue };
                if together {
                    one.entry(kind).or_default().extend(content);
                } else {
                    found.extend(content.into_iter().filter(|n| n.start_byte() < r.end && n.end_byte() > r.start).map(|n| (kind, vec![n])));
                }
            }
        }
        found.extend(one);
        let mut parts = Vec::new();
        for (kind, nodes) in found.into_iter().take(500) {
            let key = (kind, nodes[0].start_byte(), nodes.last().map_or(0, |n| n.end_byte()));
            if !self.parts.contains_key(&key) {
                let p = self.part(kind, &nodes);
                self.parts.insert(key, p.map(Rc::new));
            }
            parts.extend(self.parts[&key].clone());
        }
        parts
    }

    fn part(&mut self, kind: usize, nodes: &[Node]) -> Option<Part> {
        let g = self.grammar(kind)?;
        let mut ranges: Vec<tree_sitter::Range> = Vec::new();
        for n in nodes {
            // without the pieces that belong to the outer language, like the > of a quotation
            let (mut at, mut point) = (n.start_byte(), n.start_position());
            let mut add = |from, a, to, b| if to > from { ranges.push(tree_sitter::Range { start_byte: from, end_byte: to, start_point: a, end_point: b }) };
            for c in n.named_children(&mut n.walk()) {
                add(at, point, c.start_byte(), c.start_position());
                (at, point) = (c.end_byte(), c.end_position());
            }
            add(at, point, n.end_byte(), n.end_position());
        }
        let mut p = Parser::new();
        p.set_language(&g.language).ok()?;
        p.set_included_ranges(&ranges).ok()?;
        let tree = parse(&mut p, &self.text, None, 1.0)?;
        Some(Part { kind, ranges, tree })
    }

    fn all(&mut self, kind: usize, tree: &Tree, r: &Range<usize>, out: &mut [u8], depth: usize) {
        let Some(g) = self.grammar(kind) else { return };
        self.paint(&g, tree, r, out);
        if depth == 0 {
            return;
        }
        for p in self.inside(kind, tree, r) {
            let mut inner = out.to_vec();
            self.all(p.kind, &p.tree, r, &mut inner, depth - 1);
            for x in &p.ranges {
                let (from, to) = (x.start_byte.max(r.start), x.end_byte.min(r.end));
                if from < to {
                    out[from - r.start..to - r.start].copy_from_slice(&inner[from - r.start..to - r.start]);
                }
            }
        }
    }

    pub fn colours(&mut self, first: usize, count: usize) -> String {
        let mut s = String::new();
        let Some(tree) = self.tree.clone() else { return s };
        let last = first.saturating_add(count).min(self.lines.len());
        // a file that is one long line is not worth the time
        let mut line = first;
        while line < last {
            let mut end = line;
            while end < last && self.start(end + 1) - self.start(line) <= WIDEST.max(200 * (end + 1 - line)) {
                end += 1;
            }
            if end == line {
                s += "\n";
                line += 1;
                continue;
            }
            let r = self.start(line)..self.start(end);
            let mut out = vec![0; r.len()];
            self.all(self.kind, &tree, &r, &mut out, 3);
            for l in line..end {
                let from = self.start(l);
                let line = self.text[from..self.start(l + 1)].trim_end_matches(['\n', '\r']);
                let bytes = &out[from - r.start..][..line.len()];
                let mut at = 0;
                for run in bytes.chunk_by(|a, b| a == b) {
                    if run[0] > 0 {
                        s += &format!("{} {} {} ", at, run.len(), run[0]);
                    }
                    at += run.len();
                }
                s += "\n";
            }
            line = end;
        }
        s
    }

    /// What is defined: functions, classes, headings
    pub fn list(&mut self) -> String {
        let (Some(g), Some(tree)) = (self.grammar(self.kind), &self.tree) else { return String::new() };
        let Some(q) = &g.list else { return String::new() };
        let mut found: Vec<(usize, usize, usize, &str, String)> = Vec::new();
        let mut cursor = QueryCursor::new();
        let mut late = limit(3.0);
        let mut it = cursor.matches_with_options(q, tree.root_node(), self.text.as_bytes(), QueryCursorOptions::new().progress_callback(&mut late));
        while let Some(m) = it.next() {
            let (mut kind, mut whole, mut name) = ("", None, None);
            for c in m.captures() {
                match q.capture_names()[c.index as usize].split_once('.') {
                    Some(("definition", k)) => (kind, whole) = (k, Some(c.node)),
                    None if q.capture_names()[c.index as usize] == "name" => name = Some(c.node),
                    _ => {}
                }
            }
            if let (Some(w), Some(n)) = (whole, name) {
                let text = self.text.get(n.byte_range()).unwrap_or("").split_whitespace().collect::<Vec<_>>().join(" ");
                found.push((w.start_byte(), usize::MAX - w.end_byte(), n.start_byte(), kind, text.chars().take(200).collect()));
            }
            if found.len() > 50_000 {
                break;
            }
        }
        // Rules for a method and for a function may both fit: what it is called comes from the wider one, where it is from the other
        found.sort_by_key(|f| (f.2, f.0, f.1));
        found.dedup_by(|b, a| {
            let same = a.2 == b.2;
            if same {
                (a.0, a.1) = (b.0, b.1);
            }
            same
        });
        found.sort();
        let mut open: Vec<usize> = Vec::new();
        let mut s = String::new();
        for (from, end, name, kind, text) in found {
            while open.last().is_some_and(|e| *e <= from) {
                open.pop();
            }
            s += &format!("{} {} {kind} {text}\n", self.place(name).row, open.len());
            open.push(usize::MAX - end);
        }
        s
    }

    pub fn around(&mut self, from: (usize, usize), to: (usize, usize)) -> Answer<String> {
        let at = |(l, p): (usize, usize)| (self.start(l) + p).min(self.start(l + 1));
        let (a, b) = (at(from), at(to));
        let tree = self.tree.clone().ok_or("nothing is open")?;
        let mut best = Self::larger(&tree, a, b);
        let (mut kind, mut tree) = (self.kind, tree);
        for _ in 0..3 {
            let near = a..(b.max(a + 1)).min(self.text.len());
            let Some(p) = self.inside(kind, &tree, &near).into_iter().find(|p| p.ranges.iter().any(|r| r.start_byte <= a && b <= r.end_byte)) else { break };
            best = Self::larger(&p.tree, a, b).or(best);
            (kind, tree) = (p.kind, p.tree.clone());
        }
        let r = best.ok_or("there is nothing around it")?;
        let (x, y) = (self.place(r.start), self.place(r.end));
        Ok(format!("{} {} {} {}\n", x.row, x.column, y.row, y.column))
    }

    fn larger(tree: &Tree, a: usize, b: usize) -> Option<Range<usize>> {
        let mut n = tree.root_node().named_descendant_for_byte_range(a, b)?;
        while n.start_byte() >= a && n.end_byte() <= b {
            n = n.parent()?;
        }
        Some(n.byte_range())
    }
}

pub fn ask(now: &mut Option<Code>, mut a: Vec<String>) -> Answer<String> {
    let n = |i: usize| a.get(i).and_then(|s| s.parse::<usize>().ok()).unwrap_or(0);
    let (p, q, r, s) = (n(1), n(2), n(3), n(4));
    let text = a.pop().unwrap_or_default();
    match (a.first().map_or(text.as_str(), String::as_str), &mut *now) {
        ("code-open", _) => {
            *now = None;
            let c = Code::open(a.get(1).map_or("", String::as_str), text)?;
            let about = c.about();
            *now = Some(c);
            Ok(about)
        }
        ("code-close", _) => {
            *now = None;
            Ok(String::new())
        }
        ("code-edit", Some(c)) => c.edit(p, q, &text).map(|_| String::new()),
        ("code-lines", Some(c)) => Ok(c.colours(p, q)),
        ("code-list", Some(c)) => Ok(c.list()),
        ("code-around", Some(c)) => c.around((p, q), (r, s)),
        _ => Err("this request is not known, or nothing is open".into()),
    }
}
