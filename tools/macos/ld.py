"""Stands in for Apple's ld when Free Pascal links for macOS; build.py calls it.

    ld.py ZIG TARGET <the arguments Free Pascal gives ld>

Zig links the objects against its libSystem stubs and those in frameworks.py. dn may use nothing else.
"""
import re
import struct
import subprocess
import sys
from pathlib import Path

import frameworks

LC_SYMTAB = 0x02


def symbols(path):
    """Name -> address of the symbols defined in a thin 64-bit Mach-O file."""
    data = Path(path).read_bytes()
    out, off = {}, 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<2I", data, off)
        if cmd == LC_SYMTAB:
            symoff, nsyms, stroff = struct.unpack_from("<3I", data, off + 8)
            for i in range(nsyms):
                strx, kind, _sect, _desc, value = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
                if not kind & 0xE0 and kind & 0x0E == 0x0E:  # not debugging, defined in a section
                    start = stroff + strx
                    out[data[start: data.index(b"\0", start)].decode("latin-1")] = value
        off += size
    return out


def out_of_order(exe, order_file):
    """Free Pascal finds the strings of a unit by walking from its START symbol to
    its END symbol. Apple's ld is told the order with -order_file. Zig keeps the
    order of the object files, which is the same, but does not promise to."""
    want = [s.strip() for s in Path(order_file).read_text().splitlines() if s.strip()]
    have = symbols(exe)
    found = [s for s in want if s in have]
    problems = [] if found else [f"none of the {len(want)} ordered symbols is in the file"]
    step = 0
    for a, b in zip(found, found[1:]):
        if re.search(r"END$", a):  # the next unit may be anywhere
            continue
        gap = have[b] - have[a]
        if re.search(r"START$", a):
            ok = gap >= 0
        else:
            step = step or gap
            ok = gap == step and gap > 0
        if not ok:
            problems.append(f"{a} and {b} are {gap} bytes apart, expected {step}")
    print(f"order of {len(found)} of {len(want)} symbols checked, {step} bytes each")
    return problems


def main():
    zig, target, args = sys.argv[1], sys.argv[2], sys.argv[3:]
    objs, out, order, i = [], None, None, 0
    while i < len(args):
        a = args[i]
        if a in ("-o", "-filelist", "-order_file", "-framework"):
            i += 1
            if a == "-o":
                out = args[i]
            elif a == "-order_file":
                order = args[i]
            elif a == "-filelist":
                objs += Path(args[i]).read_text().splitlines()
            else:
                sys.exit(f"dn may link only libSystem, not the framework {args[i]}")
        elif a.startswith("-l") and a not in ("-lc", "-lSystem"):
            sys.exit(f"dn may link only libSystem, not {a}")
        elif a.endswith((".o", ".a")):
            objs.append(a)
        i += 1
    # headerpad: room for the signature that rcodesign adds
    link = [zig, "cc", "-target", target, "-Wl,-headerpad,0x400", *[o for o in objs if o],
            *frameworks.write(Path(out).resolve().parent / "stubs")]
    if order:
        full = out + ".unstripped"
        if subprocess.call([*link, "-o", full]):
            sys.exit(1)
        problems = out_of_order(full, order)
        Path(full).unlink()
        if problems:
            sys.exit("\n".join(problems[:10]))
    sys.exit(subprocess.call([*link, "-s", "-o", out]))


if __name__ == "__main__":
    main()
