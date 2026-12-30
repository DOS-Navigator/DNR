#!/usr/bin/env python3
"""Build the macOS binaries on Linux: no Mac, no Xcode, no Apple SDK.

    sudo apt-get install fp-compiler fp-units-rtl fp-units-base fpc-source
    python3 tools/macos/build.py            # dist/dn-macos-{aarch64,x86_64,universal}
    python3 tools/macos/build.py --check dist/dn-macos-universal

1. The Free Pascal cross-compiler and the Darwin run-time units are compiled
   from the distribution's own fpc-source package.
2. Zig assembles and links; it carries the open-source libSystem stubs, and
   frameworks.py has those for CoreFoundation, Security and libiconv. dn links nothing
   else (gui/dngcocoa.inc loads AppKit at run time).
3. macho.py merges both binaries into a universal one, rcodesign signs them
   ad hoc (Apple Silicon refuses unsigned code) and --check inspects the result.

ZIG and RCODESIGN name existing programs; otherwise the pinned releases below
are downloaded into build/macos/tools and refused unless their SHA-256 matches.

The approach is that of https://github.com/Foadsf/floss-macos-gui-mwe (MIT).
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import frameworks  # noqa: E402
import macho  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "build" / "macos"
DIST = ROOT / "dist"

TOOLS = {
    "ZIG": (
        "https://ziglang.org/download/0.16.0/zig-x86_64-linux-0.16.0.tar.xz",
        "70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00",
        "zig-x86_64-linux-0.16.0/zig"),
    "RCODESIGN": (
        "https://github.com/indygreg/apple-platform-rs/releases/download/apple-codesign%2F0.29.0/"
        "apple-codesign-0.29.0-x86_64-unknown-linux-musl.tar.gz",
        "dbe85cedd8ee4217b64e9a0e4c2aef92ab8bcaaa41f20bde99781ff02e600002",
        "apple-codesign-0.29.0-x86_64-unknown-linux-musl/rcodesign"),
}

# cpu: (Free Pascal's define, extra compiler sources, oldest macOS that has the CPU and is supported)
ARCHS = {
    "aarch64": ("AARCH64", ["armgen"], "11.0"),
    "x86_64": ("X86_64", ["x86"], "10.13"),
}
# What dn uses, and the resource unit that the compiler adds to every program.
RTL_UNITS = ("strings unixtype baseunix unix unixutil sysctl initc ctypes dl dos sysutils sysconst rtlconsts "
             "classes types typinfo math termio errors getopts cthreads dynlibs unixcp cwstring fpintres fpextres "
             "zuncompr uregexpr dateutils").split()


def run(cmd, **kw):
    r = subprocess.run([str(c) for c in cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **kw)
    if r.returncode:
        lines = r.stdout.splitlines()
        bad = [s for s in lines if re.search(r"error|fatal", s, re.I)][:20]
        sys.exit("\n".join(["FAILED: " + " ".join(map(str, cmd))] + (bad or []) + ["..."] + lines[-15:]))
    return r.stdout


def tool(name):
    if os.environ.get(name):
        return Path(os.environ[name]).resolve()
    url, sha, member = TOOLS[name]
    exe = WORK / "tools" / member
    if not exe.exists():
        print(f"downloading {url}")
        with urllib.request.urlopen(url, timeout=120) as r:
            data = r.read()
        if hashlib.sha256(data).hexdigest() != sha:
            sys.exit(f"{url}: SHA-256 does not match")
        archive = WORK / "tools" / name.lower()
        archive.parent.mkdir(parents=True, exist_ok=True)
        archive.write_bytes(data)
        with tarfile.open(archive) as t:
            t.extractall(archive.parent, filter="data")
        archive.unlink()
    return exe


def fpc_source(version):
    src = Path(os.environ.get("FPCSRC", f"/usr/share/fpcsrc/{version}"))
    if not (src / "rtl" / "darwin").is_dir():
        sys.exit(f"no Free Pascal sources in {src}: install fpc-source, or set FPCSRC")
    return src


def build_compiler(cpu, src, version):
    """Free Pascal running here, generating Darwin code for cpu."""
    out = WORK / f"ppc-{cpu}"
    exe = out / f"ppc-{cpu}"
    if exe.exists():
        return exe
    define, extra, _ = ARCHS[cpu]
    units = out / "units"
    units.mkdir(parents=True, exist_ok=True)
    # The messages are compiled in. Debian ships them with the compiler, not with the source.
    msgs = [p for p in (src / "compiler/msg/errore.msg", *Path("/usr/lib").glob(f"*/fpc/{version}/msg/errore.msg"),
                        Path(f"/usr/lib/fpc/{version}/msg/errore.msg")) if p.exists()]
    if not msgs:
        sys.exit("errore.msg not found")
    run(["fpc", f"-FE{out}", f"-FU{out}", src / "compiler/utils/msg2inc.pp"])
    run([out / "msg2inc", msgs[0], "msg", "msg"], cwd=out)
    dirs = [cpu, *extra, "systems"]
    run(["fpc", f"-d{define}", "-dBROWSERLOG", *[f"-Fu{d}" for d in dirs], *[f"-Fi{d}" for d in dirs],
         f"-Fi{out}", f"-FU{units}", f"-FE{out}", "-Sg", "-O2", "-Xs", f"-o{exe}", "pp.pas"], cwd=src / "compiler")
    return exe


def write_shims(cpu, zig):
    """The two programs Free Pascal calls, under a prefix so that the host's own are never shadowed."""
    bindir = WORK / f"bin-{cpu}"
    bindir.mkdir(parents=True, exist_ok=True)
    target = f"{cpu}-macos.{ARCHS[cpu][2]}"
    for name, run_by, script in (("clang", "/bin/sh", "as.sh"), ("ld", sys.executable, "ld.py")):
        p = bindir / f"dnr-{name}"
        p.write_text(f'#!/bin/sh\nexec "{run_by}" "{HERE / script}" "{zig}" {target} "$@"\n')
        p.chmod(0o755)
    return bindir


def cross_flags(cpu, bindir):
    return ["-n", "-Tdarwin", f"-WM{ARCHS[cpu][2]}", "-XPdnr-", f"-FD{bindir}"]


def build_rtl(cpu, ppc, src, bindir):
    out = WORK / f"rtl-{cpu}"
    # Free Pascal 3.2.2 asks for AARCH64 in darwin/ptypes.inc where it means CPUAARCH64. Without it the number of a
    # file has half its size, and the size and the times of every file are read from the wrong place.
    define = ["-dAARCH64"] if cpu == "aarch64" else []
    want = [*RTL_UNITS, *define]
    done = out / "done"
    if done.exists() and done.read_text().split() == want:
        return out
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    rtl = src / "rtl"
    cpudirs = [cpu, "x86"] if cpu == "x86_64" else [cpu]
    inc = [rtl / "inc", *[rtl / c for c in cpudirs], rtl / "unix", rtl / "bsd", rtl / "bsd" / cpu,
           rtl / "darwin" / cpu, rtl / "darwin", rtl / "objpas", rtl / "objpas/sysutils", rtl / "objpas/classes"]
    units = [rtl / "darwin", rtl / "unix", rtl / "bsd", rtl / "inc", *[rtl / c for c in cpudirs], rtl / "objpas"]
    base = [ppc, *cross_flags(cpu, bindir), *define, "-dFPC_USE_LIBC", "-O2", "-Xs", f"-FU{out}", f"-FE{out}",
            *[f"-Fi{d}" for d in inc if d.is_dir()]]
    run([*base, "-Us", "-Sg", rtl / "bsd/system.pp"])
    run([*base, rtl / "darwin/sysinit.pas"])
    units += [src / "packages/paszlib/src", src / "packages/hash/src", src / "packages/regexpr/src",
              src / "packages/rtl-objpas/src/inc"]
    fu = [f"-Fu{d}" for d in units if d.is_dir()]
    run([*base, *fu, rtl / "objpas/objpas.pp"])
    every = out / "every.pas"
    size = 144 if cpu == "aarch64" else 120     # of struct stat; on Intel dn calls the older one
    every.write_text("unit every;\ninterface\nuses " + ", ".join(RTL_UNITS) + ";\n"
                     "type TFile = baseunix.stat;\n{$if sizeof(TFile) <> %d}{$fatal the record for files is wrong}{$endif}\n"
                     "implementation\nend.\n" % size)
    run([*base, "-Sg", *fu, every])
    done.write_text(" ".join(want))
    return out


def build_dn(cpu, ppc, rtl, bindir):
    env = dict(os.environ, TARGET_OS="darwin", TARGET_CPU=cpu, CROSS_FPC=str(ppc), KEEP_RESOURCES="1",
               OUT_DIR=f"build/macos/out-{cpu}",
               EXTRA_FPCFLAGS=" ".join(cross_flags(cpu, bindir) + [f"-Fu{rtl}"]))
    log = run(["sh", ROOT / "build.sh"], env=env)
    order = [s for s in log.splitlines() if s.startswith("order of")]
    if not order:
        sys.exit(f"{cpu}: ld.py did not check the symbol order")
    print(f"{cpu}: {order[0]}")
    dst = DIST / f"dn-macos-{cpu}"
    DIST.mkdir(exist_ok=True)
    shutil.move(WORK / f"out-{cpu}" / f"dn-darwin-{cpu}", dst)
    return dst


def check(path):
    """What Linux can tell about a Mac binary. Returns the problems found."""
    print(f"{path.name}: {path.stat().st_size:,} bytes")
    print(macho.describe(path))
    problems = macho.audit(path, ("/usr/lib/libSystem.B.dylib", *frameworks.PATHS))
    for s in macho.slices(path.read_bytes()):
        if not s.signed:
            problems.append(f"{s.arch}: not signed")
        if s.filetype != 2:
            problems.append(f"{s.arch}: not an executable (file type {s.filetype})")
        cpu = "aarch64" if s.arch == "arm64" else s.arch
        if s.minos != ARCHS[cpu][2] + ".0":
            problems.append(f"{s.arch}: needs macOS {s.minos}, expected {ARCHS[cpu][2]}")
    return [f"{path.name}: {p}" for p in problems]


def main():
    if sys.argv[1:2] == ["--check"]:
        problems = [p for f in sys.argv[2:] for p in check(Path(f))]
        sys.exit("\n".join(problems) or 0)
    zig, rcodesign = tool("ZIG"), tool("RCODESIGN")
    version = run(["fpc", "-iV"]).strip()
    src = fpc_source(version)

    def prepare(cpu):
        ppc = build_compiler(cpu, src, version)
        bindir = write_shims(cpu, zig)
        return cpu, ppc, build_rtl(cpu, ppc, src, bindir), bindir

    with ThreadPoolExecutor() as pool:
        resources = pool.submit(run, ["sh", ROOT / "build.sh", "resources"])
        ready = list(pool.map(prepare, ARCHS))
        resources.result()
        print("cross-compilers, run-time units and resources ready", flush=True)
        thin = list(pool.map(lambda r: build_dn(*r), ready))
    fat = DIST / "dn-macos-universal"
    macho.lipo(thin, fat)
    for f in (*thin, fat):
        run([rcodesign, "sign", "--binary-identifier", "org.dos-navigator.dn", f])
        f.chmod(0o755)
    sys.exit("\n".join([p for f in (*thin, fat) for p in check(f)]) or 0)


if __name__ == "__main__":
    main()
