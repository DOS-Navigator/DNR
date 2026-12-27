"""Mach-O inspection and universal ("fat") binary assembly.

lipo() writes the same bytes as llvm-lipo: slices sorted by alignment, each
aligned to the smallest power of two that divides every segment's vmaddr
(capped at 2**15), exactly as llvm-lipo computes it.

Taken from https://github.com/Foadsf/floss-macos-gui-mwe (tools/macpack);
LC_VERSION_MIN_MACOSX, which x86_64 files for macOS before 10.14 carry, is added.
Copyright (c) 2026 Foad S. Farimani. SPDX-License-Identifier: MIT
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
CPU_TYPE_X86_64 = 0x01000007
CPU_TYPE_ARM64 = 0x0100000C
CPU_NAMES = {CPU_TYPE_X86_64: "x86_64", CPU_TYPE_ARM64: "arm64"}

LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_UPWARD_DYLIB = 0x80000023
LC_RPATH = 0x8000001C
LC_BUILD_VERSION = 0x32
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_MACOSX = 0x24
DYLIB_COMMANDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB}
MAX_SECTION_ALIGNMENT = 15


@dataclass
class Slice:
    arch: str
    cputype: int
    cpusubtype: int
    filetype: int
    dylibs: list[str] = field(default_factory=list)
    rpaths: list[str] = field(default_factory=list)
    minos: str = ""
    sdk: str = ""
    signed: bool = False
    p2align: int = 12


def _version(v: int) -> str:
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"


def parse_thin(data: bytes) -> Slice:
    magic, cputype, cpusubtype, filetype, ncmds, _sizeofcmds, _flags, _res = struct.unpack_from("<8I", data, 0)
    if magic != MH_MAGIC_64:
        raise ValueError(f"not a 64-bit little-endian Mach-O (magic {magic:#x})")
    s = Slice(CPU_NAMES.get(cputype, f"cpu{cputype:#x}"), cputype, cpusubtype, filetype)
    off, p2min = 32, MAX_SECTION_ALIGNMENT
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, off)
        if cmd == LC_SEGMENT_64:
            vmaddr = struct.unpack_from("<Q", data, off + 24)[0]
            if vmaddr:
                p2min = min(p2min, (vmaddr & -vmaddr).bit_length() - 1)
        elif cmd in DYLIB_COMMANDS:
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            s.dylibs.append(data[off + name_off: off + cmdsize].split(b"\0", 1)[0].decode())
        elif cmd == LC_RPATH:
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            s.rpaths.append(data[off + name_off: off + cmdsize].split(b"\0", 1)[0].decode())
        elif cmd == LC_BUILD_VERSION:
            _platform, minos, sdk = struct.unpack_from("<3I", data, off + 8)
            s.minos, s.sdk = _version(minos), _version(sdk)
        elif cmd == LC_VERSION_MIN_MACOSX:
            minos, sdk = struct.unpack_from("<2I", data, off + 8)
            s.minos, s.sdk = _version(minos), _version(sdk)
        elif cmd == LC_CODE_SIGNATURE:
            s.signed = True
        off += cmdsize
    s.p2align = max(2, min(p2min, MAX_SECTION_ALIGNMENT))
    return s


def slices(data: bytes) -> list[Slice]:
    """All architecture slices of a thin or fat Mach-O."""
    if struct.unpack_from(">I", data, 0)[0] == FAT_MAGIC:
        n = struct.unpack_from(">I", data, 4)[0]
        out = []
        for i in range(n):
            _cpu, _sub, offset, size, _align = struct.unpack_from(">5I", data, 8 + 20 * i)
            out.append(parse_thin(data[offset: offset + size]))
        return out
    return [parse_thin(data)]


def lipo(inputs: list[Path], output: Path) -> None:
    """Merge thin Mach-O files into one universal binary (llvm-lipo compatible layout)."""
    parts = []
    for p in inputs:
        data = p.read_bytes()
        parts.append((parse_thin(data), data))
    # llvm-lipo orders slices by alignment (stable), and puts arm64 last on ties like Apple's lipo
    parts.sort(key=lambda t: (t[0].p2align, t[0].cputype == CPU_TYPE_ARM64))
    header = struct.pack(">2I", FAT_MAGIC, len(parts))
    offset = 8 + 20 * len(parts)
    layout = []
    for s, data in parts:
        align = 1 << s.p2align
        offset = (offset + align - 1) & ~(align - 1)
        layout.append((s, data, offset))
        header += struct.pack(">5I", s.cputype, s.cpusubtype, offset, len(data), s.p2align)
        offset += len(data)
    out = bytearray(header)
    for _s, data, off in layout:
        out += b"\0" * (off - len(out))
        out += data
    output.write_bytes(bytes(out))


SYSTEM_PREFIXES = ("/usr/lib/", "/System/Library/")


def audit(path: Path, allowed: tuple[str, ...] = ("/usr/lib/libSystem.B.dylib",)) -> list[str]:
    """Return a list of portability problems (empty list = monolithic and portable)."""
    problems = []
    for s in slices(path.read_bytes()):
        for d in s.dylibs:
            if d not in allowed:
                problems.append(f"{s.arch}: links {d} (only {', '.join(allowed)} is allowed)")
        for r in s.rpaths:
            problems.append(f"{s.arch}: has LC_RPATH {r}")
    return problems


def describe(path: Path) -> str:
    lines = []
    for s in slices(path.read_bytes()):
        lines.append(
            f"{s.arch:7s} minos={s.minos} sdk={s.sdk} signed={'yes' if s.signed else 'no'} "
            f"align=2^{s.p2align} dylibs={','.join(s.dylibs) or '-'}"
        )
    return "\n".join(lines)
