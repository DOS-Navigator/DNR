#!/usr/bin/env python3
"""Packs the programs that dn carries (fd, TMSU, ExifTool, ELinks, Himalaya) into its binary.

  pack.py pack OUT.pak FOLDER RUN [ARG...]
      Packs FOLDER. RUN is the program inside it, ARG its leading arguments;
      '@' at the start stands for the folder it will be unpacked to.
  pack.py rc DIR OUT.rc       resource script for Windows
  pack.py elf DIR OUT.s       assembler file for Linux and FreeBSD
  pack.py macho DIR OUT.s     assembler file for macOS
      Each embeds DIR/fd.pak, DIR/tmsu.pak, DIR/exiftool.pak, DIR/elinks.pak and DIR/himalaya.pak. All must be there.

The format is described in src/pascal/gui/dngpak.pas. Only the Python standard library is used.
"""
import hashlib
import os
import struct
import sys
import zlib

TOOLS = ("tmsu", "exiftool", "fd", "elinks", "himalaya")
MAGIC = b"DNRPAK1\n"


def entry(name, data, program):
    n = name.encode("utf-8")
    return struct.pack("<H", len(n)) + n + struct.pack("<BI", program, len(data)) + data


def pack(out, folder, run):
    files = []
    for base, dirs, names in os.walk(folder):
        dirs.sort()
        for n in names:
            p = os.path.join(base, n)
            files.append((os.path.relpath(p, folder).replace(os.sep, "/"), p))
    files.sort()
    known = {n for n, _ in files}
    first = run[0].lstrip("@")
    if not run[0].startswith("@") or first not in known:
        sys.exit("pack: %s is not in %s" % (first, folder))
    raw = [entry(".run", "".join(r + "\n" for r in run).encode("utf-8"), 0)]
    for name, path in files:
        with open(path, "rb") as f:
            raw.append(entry(name, f.read(), int(name == first)))
    raw = b"".join(raw)
    body = zlib.compress(raw, 9)
    with open(out, "wb") as f:
        f.write(MAGIC + hashlib.sha256(raw).hexdigest()[:16].encode() + struct.pack("<II", len(raw), len(body)) + body)
    print("%s: %d files, %.1f MB, %.1f MB packed" % (out, len(files), len(raw) / 1e6, len(body) / 1e6))


def paks(folder):
    for t in TOOLS:
        p = os.path.abspath(os.path.join(folder, t + ".pak"))
        with open(p, "rb") as f:
            if f.read(8) != MAGIC:
                sys.exit("pack: %s is not a pack" % p)
        yield t, p.replace("\\", "/")


def main(a):
    if len(a) >= 4 and a[0] == "pack":
        pack(a[1], a[2], a[3:])
    elif len(a) == 3 and a[0] == "rc":
        with open(a[2], "w", newline="\n") as f:
            for t, p in paks(a[1]):
                f.write('DNPAK_%s RCDATA "%s"\n' % (t.upper(), p))
    elif len(a) == 3 and a[0] in ("elf", "macho"):
        elf = a[0] == "elf"
        with open(a[2], "w", newline="\n") as f:
            f.write(".section .rodata\n" if elf else ".const\n")
            for t, p in paks(a[1]):
                # Free Pascal uses these names as they are, also on macOS, where C would add an underscore
                start = "dnr_pak_" + t
                f.write('.balign 16\n.globl %s\n%s:\n.incbin "%s"\n.globl %s_end\n%s_end:\n.byte 0\n'
                        % (start, start, p, start, start))
            if elf:
                f.write('.section .note.GNU-stack,"",%progbits\n')
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
