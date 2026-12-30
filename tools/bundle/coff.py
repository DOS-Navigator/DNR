"""Makes C and C++ code linkable by Free Pascal's own Windows linker.

Free Pascal links Windows programs itself, and its linker is particular: it cannot read
long member names or weak symbols, finds sections by name only and names by their first 255
characters, and import libraries of
others would add DLLs without which dn does not even start. So build()

1. takes the root objects and everything they need out of the other objects and the
   libraries, like a linker does, and writes that into one library under short names. On
   the way it switches off debugging sections and second copies of inline functions, and
   gives sections names of their own.
2. replaces the import libraries by a table, which the code fills when it is started:

       struct { const char *dll, *name; void **where; } dnr_imports[];   ends with NULL
"""

import hashlib
import struct
import sys
from pathlib import Path

DEBUG = (b".debug", b".llvm", b".gnu")
REMOVE = 0x800  # IMAGE_SCN_LNK_REMOVE
MACHINES = (b"\x64\x86", b"\x4c\x01")
TABLE = (b"dnr_imports", b"_dnr_imports")


def brief(name):
    """Free Pascal sees no more than 255 characters of a name, and templates have longer ones."""
    return name if len(name) < 200 else name[:60] + b"$" + hashlib.sha256(name).hexdigest()[:32].encode()


def members(data):
    """The files in an ar archive: (name, bytes)."""
    if data[:8] != b"!<arch>\n":
        raise SystemExit("not an archive")
    off, names = 8, b""
    while off + 60 <= len(data):
        head = data[off:off + 60]
        size = int(head[48:58])
        body = data[off + 60:off + 60 + size]
        name = head[:16].rstrip()
        off += 60 + size + (size & 1)
        if name == b"//":
            names = body
        elif name in (b"/", b"/SYM64/", b"/<ECSYMBOLS>/", b"/<XFGHASHMAP>/"):
            continue
        else:
            if name[:1] == b"/":
                at = int(name[1:])
                name = names[at:].replace(b"\0", b"\n").split(b"\n", 1)[0]
            if name[:3] == b"#1/":  # as BSD and macOS write long names
                at = int(name[3:])
                name, body = body[:at].rstrip(b"\0"), body[at:]
            if not name.startswith(b"__.SYMDEF"):
                yield name.rstrip(b"/").decode(), body


class Obj:
    """The symbols of a COFF object."""

    def __init__(self, name, data):
        self.name, self.data = name, bytearray(data)
        self.machine, self.nsec, _, self.symoff, self.nsym = struct.unpack_from("<HHIII", data, 0)
        optional = struct.unpack_from("<H", data, 16)[0]
        self.sections = 20 + optional
        self.strings = self.symoff + 18 * self.nsym
        self.defined, self.weak, self.undefined, self.common = {}, {}, set(), {}
        weak, self.was_weak = [], set()
        symbols, i = [], 0
        while i < self.nsym:
            at = self.symoff + 18 * i
            raw, value, sect, _type, cls, aux = struct.unpack_from("<8sIhHBB", data, at)
            name_ = self.string(struct.unpack_from("<I", raw, 4)[0]) if raw[:4] == b"\0\0\0\0" else raw.rstrip(b"\0")
            symbols.append((i, name_))
            if cls == 105:  # weak external: another symbol stands in when nobody defines it
                weak.append((name_, at, struct.unpack_from("<I", data, at + 18)[0]))
            elif cls == 2:
                if sect > 0:
                    self.defined[name_] = (at, sect)
                elif sect == 0 and value:
                    self.common[name_] = value
                elif sect == 0:
                    self.undefined.add(name_)
                else:
                    self.defined[name_] = (at, sect)
            i += 1 + aux
        by_index = dict(symbols)
        for name_, at, i in weak:
            value, sect = struct.unpack_from("<Ih", data, self.symoff + 18 * i + 8)
            if sect == 0:  # it stands for something in another object
                self.weak[name_] = by_index[i]
                continue
            # Free Pascal does not know weak symbols: give it a definition of its own
            struct.pack_into("<IhHB", self.data, at + 8, value, sect, 0x20, 2)
            self.defined[name_] = (at, sect)
            self.was_weak.add(name_)

    def string(self, off):
        at = self.strings + off
        return bytes(self.data[at:self.data.index(b"\0", at)])

    def section(self, n):
        """Offset of the header of section n, which counts from 1."""
        return self.sections + 40 * (n - 1)

    def comdat(self, n):
        return n > 0 and struct.unpack_from("<I", self.data, self.section(n) + 36)[0] & 0x1000

    def section_name(self, n):
        name = bytes(self.data[self.section(n):self.section(n) + 8]).rstrip(b"\0")
        return self.string(int(name[1:])) if name[:1] == b"/" else name

    def contents(self, name):
        """Of the first section with that name, and whether something in it depends on other places."""
        for n in range(1, self.nsec + 1):
            if self.section_name(n) == name:
                size, at = struct.unpack_from("<II", self.data, self.section(n) + 16)
                return bytes(self.data[at:at + size]), bool(struct.unpack_from("<H", self.data, self.section(n) + 32)[0])
        return b"", False

    def drop_debug(self):
        for n in range(1, self.nsec + 1):
            at, name = self.section(n), self.section_name(n)
            if name.startswith(b".CRT$XL"):
                # what Rust does when a thread ends, and the threads here end with the program: only a table
                self.data[at:at + 8] = b".rdata\0\0"
            elif name.startswith((b".CRT$X", b".ctors")):
                raise SystemExit(f"{self.name} has code that must run before main, and nobody would call it")
            if name.startswith(DEBUG):
                # no contents, no relocations, not part of the program
                struct.pack_into("<IIIIHHI", self.data, at + 16, 0, 0, 0, 0, 0, 0, REMOVE | 0x00100000)

    def own_names(self):
        """Free Pascal looks sections up by name, and Clang gives several the same one."""
        size = struct.unpack_from("<I", self.data, self.strings)[0]
        if self.strings + size != len(self.data):
            raise SystemExit(f"{self.name}: the names are not at the end")
        renamed, seen = {}, set()
        for n in range(1, self.nsec + 1):
            at, name = self.section(n), self.section_name(n)
            if name in seen or brief(name) != name:
                where = len(self.data) - self.strings
                self.data += b"%s$%d\0" % (name[:60], n)
                self.data[at:at + 8] = (b"/%d" % where).ljust(8, b"\0")
                renamed[n] = where
            seen.add(name)
        i = 0
        while i < self.nsym:
            at = self.symoff + 18 * i
            value, sect, _type, cls, aux = struct.unpack_from("<IhHBB", self.data, at + 8)
            if cls == 3 and aux and value == 0 and sect in renamed:
                struct.pack_into("<II", self.data, at, 0, renamed[sect])
            elif self.data[at:at + 4] == b"\0\0\0\0":
                name = self.string(struct.unpack_from("<I", self.data, at + 4)[0])
                if brief(name) != name:
                    struct.pack_into("<I", self.data, at + 4, len(self.data) - self.strings)
                    self.data += brief(name) + b"\0"
            i += 1 + aux
        struct.pack_into("<I", self.data, self.strings, len(self.data) - self.strings)

    def no_comdat(self):
        """Second copies are gone, and Free Pascal does not know every kind of them."""
        for n in range(1, self.nsec + 1):
            at = self.section(n) + 36
            struct.pack_into("<I", self.data, at, struct.unpack_from("<I", self.data, at)[0] & ~0x1000)

    def forget(self, name):
        """Makes a definition a mere mention of the one in another object."""
        at, _ = self.defined.pop(name)
        struct.pack_into("<Ih", self.data, at + 8, 0, 0)


def short_import(data):
    """(symbol, dll, name in the dll or None for a number) of an import library member."""
    machine, _, _, _, bits = struct.unpack_from("<HIIHH", data, 6)
    parts = data[20:].split(b"\0")
    symbol, dll = parts[0], parts[1]
    kind = bits >> 2 & 7
    if kind == 0:
        raise SystemExit(f"{symbol.decode()} is imported by number")
    name = symbol
    if kind >= 2:
        name = symbol.lstrip(b"?@_") if machine != 0x14C else symbol[1:] if symbol[:1] in b"?@_" else symbol
    if kind == 3:
        name = name.split(b"@")[0]
    if kind == 4:
        name = parts[2]
    return symbol, dll, name


def long_imports(objects):
    """(symbol, dll, name) of the objects that GNU dlltool makes, which hold the parts of an import table."""
    owner = {s: o for o in objects for s in o.defined}

    def dll(obj, left=4):
        text, moves = obj.contents(b".idata$7")
        if text and not moves:
            return text.split(b"\0")[0]
        there = [owner[u] for u in sorted(obj.undefined) if u in owner] if left else []
        return next(filter(None, (dll(o, left - 1) for o in there)), None)

    for obj in objects:
        for s in obj.defined:
            if s.startswith(b"__imp_"):
                name, where = obj.contents(b".idata$6")[0][2:].split(b"\0")[0], dll(obj)
                if not name or not where:
                    raise SystemExit(f"{s.decode()} is imported in a way that is not known here")
                yield s[6:], where, name


def write_ar(path, files):
    """An archive with an index and short names, the way GNU ar writes them."""
    index = [(s, k) for k, (_, _, syms) in enumerate(files) for s in syms]
    names = b"".join(s + b"\0" for s, _ in index)
    size = 4 + 4 * len(index) + len(names)
    off, where = 8 + 60 + size + (size & 1), []
    for _, data, _ in files:
        where.append(off)
        off += 60 + len(data) + (len(data) & 1)

    def head(name, n):
        return b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, 0, 0, 0, b"644", n)

    with open(path, "wb") as f:
        f.write(b"!<arch>\n" + head(b"/", size) + struct.pack(">I", len(index)))
        f.write(b"".join(struct.pack(">I", where[k]) for _, k in index) + names + b"\n" * (size & 1))
        for name, data, _ in files:
            f.write(head(name.encode() + b"/", len(data)) + data + b"\n" * (len(data) & 1))


def import_library(definition, dll, path):
    """What Rust asks dlltool for on 32-bit Windows, where Zig would put an underscore before every name."""
    files = []
    for f in Path(definition).read_text().split("EXPORTS", 1)[1].split():
        if "@" in f:
            raise SystemExit(f"{f} is not a plain name")
        names = f.encode() + b"\0" + dll.encode() + b"\0"
        # 5: only the pointer __imp_NAME, and NAME is what the DLL calls it
        files.append((f"i{len(files)}.o", struct.pack("<HHHHIIHH", 0, 0xFFFF, 0, 0x14C, 0, len(names), 0, 5) + names,
                      [b"__imp_" + f.encode()]))
    write_ar(path, files)


def collect(roots, objects, libs):
    """The objects that are needed, and the imports: symbol -> (dll, name)."""
    offers, imports, tables = {}, {}, []

    def offer(name, data):
        if data[:4] == b"\0\0\xff\xff" and data[6:8] in MACHINES:
            symbol, dll, inside = short_import(data)
            imports.setdefault(symbol, (dll, inside))
        elif data[:2] in MACHINES:
            obj = Obj(name, data)
            if any(obj.section_name(n).startswith(b".idata$") for n in range(1, obj.nsec + 1)):
                tables.append(obj)
                return
            for s in (*obj.defined, *obj.common, *obj.weak):
                offers.setdefault(s, obj)

    for p in objects:
        offer(p.name, p.read_bytes())
    for lib in libs:
        for name, data in members(lib.read_bytes()):
            offer(name, data)
    for symbol, dll, inside in long_imports(tables):
        imports.setdefault(symbol, (dll, inside))
    order = [Obj(p.name, p.read_bytes()) for p in roots]
    taken, have, wanted, used, alias, queue = set(), set(TABLE), set(), {}, {}, []
    for obj in order:
        have |= {*obj.defined, *obj.common}
        queue += [(s, obj.name) for s in sorted(obj.undefined)]
    missing = []
    while queue:
        s, by = queue.pop()
        if s in have or s in wanted:
            continue
        wanted.add(s)
        plain = s[6:] if s.startswith(b"__imp_") else s
        if s in offers:
            obj = offers[s]
            if id(obj) in taken:
                continue
            # an import library also holds objects that only give an import a second name
            if s in obj.weak and not any(n > 0 for _, n in obj.defined.values()):
                alias[s] = obj.weak[s]
                queue.append((obj.weak[s], obj.name))
                continue
            taken.add(id(obj))
            order.append(obj)
            have |= {*obj.defined, *obj.common}
            queue += [(u, obj.name) for u in sorted(obj.undefined | set(obj.weak.values()))]
        elif plain in imports:
            used[s] = imports[plain]
        else:
            missing.append(f"{s.decode()}, which {by} needs")
    if missing:
        raise SystemExit("nobody defines\n  " + "\n  ".join(missing[:40]))
    for s, t in alias.items():
        while t in alias:
            t = alias[t]
        if t not in used:
            raise SystemExit(f"{s.decode()} stands for {t.decode()}, which is not imported")
        used[s] = used[t]
    return order, used


def table(used, machine):
    """Assembler text: the pointers, the functions that jump through them, the table."""
    x64 = machine == 0x8664
    ptr, jump = (".quad", "jmp *{}(%rip)") if x64 else (".long", "jmp *{}")
    under = "" if x64 else "_"
    pointers = {}
    text, data, rows, names = [], [], [], {}

    def literal(b):
        return names.setdefault(b, f"Ls{len(names)}")

    for s, (dll, name) in sorted(used.items()):
        plain = s[6:] if s.startswith(b"__imp_") else s
        pointers.setdefault(plain, (dll, name, set()))[2].add(s)
    for plain, (dll, name, symbols) in pointers.items():
        cell = "__imp_" + plain.decode()
        data.append(f'.globl "{cell}"\n"{cell}": {ptr} 0')
        rows.append(f'{ptr} {literal(dll)}, {literal(name)}, "{cell}"')
        if plain in symbols:
            jmp = jump.format(f'"{cell}"')
            text.append(f'.globl "{plain.decode()}"\n"{plain.decode()}": {jmp}')
    strings = [f'{label}: .asciz "{b.decode()}"' for b, label in names.items()]
    return "\n".join([".text", *text, ".data", ".p2align 3", *data, f".globl {under}dnr_imports",
                      f"{under}dnr_imports:", *rows, f"{ptr} 0, 0, 0", *strings]) + "\n"


def build(out, roots, objects, libs, assemble):
    """Writes the library. assemble(source, object) runs the assembler."""
    order, used = collect(roots, objects, libs)
    seen, files, twice = {}, [], []
    for k, obj in enumerate(order):
        obj.drop_debug()
        for s, (_, sect) in list(obj.defined.items()):
            if s in seen:
                if not obj.comdat(sect) and s not in obj.was_weak:
                    twice.append(f"{s.decode()} is in {seen[s]} and in {obj.name}")
                obj.forget(s)
            else:
                seen[s] = obj.name
        obj.no_comdat()
        obj.own_names()
        files.append((f"m{k}.o", bytes(obj.data), [brief(s) for s in obj.defined]))
    if twice:
        raise SystemExit("\n".join(twice[:40]))
    source, imports = out.with_suffix(".s"), out.with_suffix(".o")
    source.write_text(table(used, order[0].machine))
    assemble(source, imports)
    obj = Obj("imports.o", imports.read_bytes())
    files.append(("imports.o", bytes(obj.data), list(obj.defined)))
    write_ar(out, files)
    source.unlink()
    imports.unlink()
    print(f"{out}: {len(files)} objects, {sum(len(f[1]) for f in files):,} bytes, {len(used)} imports from "
          + " ".join(sorted({d.decode() for d, _ in used.values()})))


if __name__ == "__main__":  # as dlltool, see RUST_DLLTOOL32 in build.py
    args = dict(zip(sys.argv, sys.argv[1:]))
    import_library(args["-d"], args["-D"], args["-l"])
