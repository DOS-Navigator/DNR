#!/usr/bin/env python3
# reuse-override: compiles TMSU from source for ten platforms, it does not wrap its commands
"""Builds the programs that dn carries inside itself, for any platform, on Linux x86_64.

    python3 tools/bundle/build.py TARGET...     # writes build/tools/TARGET/{fd,tmsu,exiftool,elinks,himalaya}.pak and libdnrpdf.a
    python3 tools/bundle/build.py --list

fd        The project's own release files, or built from source where there is none.
TMSU      github.com/Foadsf/TMSU: the official version with fixes for Windows paths.
          Built without its virtual file system, which dn does not use.
ExifTool  The project's own files. For Windows they include Perl. For all other
          systems a static Perl is built with perl-cross.
ELinks    Built from source, without scripting. Its licence rules out OpenSSL, so
          elinks/ has the code to use Mbed TLS instead. It needs no other library.

Himalaya  Built from source, with the parts that dn uses.
PDFium    A library that is linked into dn, see pdf.py.

Zig is the C compiler and linker for every target, so no SDK or sysroot is needed.
Everything downloaded is pinned by SHA-256 or commit. ZIG and GO can name programs
that are already there, DNR_DOWNLOADS a folder that already holds some of the files.
Needed: gcc, make, patch, git, tar, meson, ninja, and cargo with rustup.
"""
import hashlib
import http.client
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pdf

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WORK = Path(os.environ.get("DNR_BUNDLE_WORK", ROOT / "build" / "bundle"))

FD, EXIF, PERL, CROSS, GO = "10.5.2", "13.71", "5.42.0", "1.6.5", "1.25.7"
ELINKS, MBEDTLS, ZLIB, CACERT = "0.20.1.1", "3.6.8", "1.4", "2026-12-03"
TMSU_REPO, TMSU_COMMIT = "https://github.com/Foadsf/TMSU", "824c94638fa1200553e55bad8467eafe4c2c946b"
HIMALAYA, HIMALAYA_COMMIT = "3.0.0", "24f28e0f0a98d646cc72f68680891e8e1aa5ff29"
FD_COMMIT = "b2a287b3993768e0ec52f0852916917f23fb2a38"

FD_URL = f"https://github.com/sharkdp/fd/releases/download/v{FD}/"
EXIF_URL = "https://downloads.sourceforge.net/project/exiftool/"
FILES = {
    f"Image-ExifTool-{EXIF}.tar.gz": (EXIF_URL, "1311af6c025f3bb998a73c874a29df5684e99b2aa2f6c6cac975fa5d287bff85"),
    f"exiftool-{EXIF}_64.zip": (EXIF_URL, "5f3fbd6803f8e5850aa7c998e3d482b7c3cd6bd2729d642cfa3d7fd85953bd09"),
    f"exiftool-{EXIF}_32.zip": (EXIF_URL, "7ca41832abf7fd2a0217ca5652dbfcd94e003cc8477074fb8b4eaf28d6e8ac8d"),
    f"perl-{PERL}.tar.xz": ("https://www.cpan.org/src/5.0/",
                            "73cf6cc1ea2b2b1c110a18c14bbbc73a362073003893ffcedc26d22ebdbdd0c3"),
    f"perl-cross-{CROSS}.tar.gz": (f"https://github.com/arsv/perl-cross/releases/download/{CROSS}/",
                                   "81130cd4b8c6d9eb2a1959f37d44391a46ad6a6794fc41fed5441f74e85e3dd0"),
    f"go{GO}.linux-amd64.tar.gz": ("https://go.dev/dl/",
                                   "12e6d6a191091ae27dc31f6efc630e3a3b8ba409baf3573d955b196fdf086005"),
    f"elinks-{ELINKS}.tar.xz": (f"https://github.com/rkd77/elinks/releases/download/v{ELINKS}/",
                                "ea41cf073277ca2870e1f078a28dded7d45b52f67833dc38b4fef134e3f64860"),
    f"mbedtls-{MBEDTLS}.tar.bz2": (f"https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-{MBEDTLS}/",
                                   "bc54b818e87f49c0b3281dd85d24adaede0e63b4e822e3fbd49c005a38b9595b"),
    f"zlib-{ZLIB}.tar.xz": (f"https://github.com/madler/zlib/releases/download/v{ZLIB}/",
                            "4f11c512053d7bab8d9e9b89bde3575add3e4c50a383b42ef6cb837035fc5a7c"),
    f"cacert-{CACERT}.pem": ("https://curl.se/ca/", "e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12"),
    f"fd-v{FD}-x86_64-unknown-linux-musl.tar.gz":
        (FD_URL, "7e2d07fa2b8807642aaec67b7e2972a9fbe4db26fcb340a7372392db42b26694"),
    f"fd-v{FD}-aarch64-unknown-linux-musl.tar.gz":
        (FD_URL, "63ea52cb31586e6d98efa2f06d73d542f16c7d0c4af0f07b579aaf9714cf907a"),
    f"fd-v{FD}-i686-unknown-linux-musl.tar.gz":
        (FD_URL, "98e61a903fd3e58f92bc268e37b2cd0668195b9383d696693a1fca0b39d5a1f0"),
    f"fd-v{FD}-arm-unknown-linux-musleabihf.tar.gz":
        (FD_URL, "fb409ddd899e983a1141200ce94a93f3c10a809328ab7e5cb07162c675822f93"),
    f"fd-v{FD}-aarch64-apple-darwin.tar.gz":
        (FD_URL, "81bf98a16d3d7230e4a9123fcede243d71ea31a577113476ed43f1cdf4773162"),
    f"fd-v{FD}-x86_64-apple-darwin.tar.gz":
        (FD_URL, "0f02e6000a8c896cd254cf4dccc7da1e604e77a32c6783609eed5e4cb07785e3"),
    f"fd-v{FD}-x86_64-pc-windows-msvc.zip":
        (FD_URL, "7edac75ef96b7e9a01ebb251a21ee86ea365a09adcfb865f1ec3346a906153b6"),
    f"fd-v{FD}-i686-pc-windows-msvc.zip":
        (FD_URL, "71f6a859426fa23807d3c962114ceef3e57a20db0b85669c3c5c1a514cd67651"),
}


class T:
    def __init__(self, zig, go, rust, gnu=None, exif=None, **goenv):
        self.zig, self.rust, self.gnu, self.exif = zig, rust, gnu, exif
        self.go = dict(zip(("GOOS", "GOARCH"), go.split("/")), **goenv)
        self.exe = ".exe" if "windows" in zig else ""


# Named as Free Pascal names them: the build scripts look for build/tools/<os>-<cpu>
TARGETS = {
    "linux-x86_64": T("x86_64-linux-musl", "linux/amd64", "x86_64-unknown-linux-musl", "x86_64-linux-musl"),
    "linux-aarch64": T("aarch64-linux-musl", "linux/arm64", "aarch64-unknown-linux-musl", "aarch64-linux-musl"),
    "linux-i386": T("x86-linux-musl", "linux/386", "i686-unknown-linux-musl", "i686-linux-musl"),
    "linux-arm": T("arm-linux-musleabihf", "linux/arm", "arm-unknown-linux-musleabihf",
                   "arm-linux-musleabihf", GOARM="7"),
    "linux-powerpc64": T("powerpc64le-linux-musl", "linux/ppc64le", "powerpc64le-unknown-linux-musl",
                         "powerpc64le-linux-musl"),
    "freebsd-x86_64": T("x86_64-freebsd", "freebsd/amd64", "x86_64-unknown-freebsd", "x86_64-unknown-freebsd"),
    "darwin-aarch64": T("aarch64-macos.11.0", "darwin/arm64", "aarch64-apple-darwin", "aarch64-apple-darwin"),
    "darwin-x86_64": T("x86_64-macos.10.13", "darwin/amd64", "x86_64-apple-darwin", "x86_64-apple-darwin"),
    "win64-x86_64": T("x86_64-windows-gnu", "windows/amd64", "x86_64-pc-windows-msvc", exif="64"),
    "win32-i386": T("x86-windows-gnu", "windows/386", "i686-pc-windows-msvc", exif="32"),
}

# The parts of Perl's library that ExifTool can reach
PERL_LIB = """AutoLoader.pm B.pm Carp.pm Carp Compress Config.pm Config_heavy.pl Cwd.pm Data Digest Digest.pm
Encode Encode.pm Errno.pm Exporter Exporter.pm Fcntl.pm File/Basename.pm File/Copy.pm File/Find.pm File/Glob.pm File/GlobMapper.pm File/Path.pm
File/Spec File/Spec.pm File/Temp.pm File/stat.pm FileHandle.pm IO IO.pm List Math MIME POSIX.pm PerlIO PerlIO.pm Scalar
SelectSaver.pm Storable.pm Sub Symbol.pm Tie Time UNIVERSAL.pm Unicode/Normalize.pm XSLoader.pm _charnames.pm attributes.pm
base.pm bigint.pm bytes.pm charnames.pm constant.pm encoding feature.pm fields.pm if.pm integer.pm lib.pm
locale.pm mro.pm overload.pm overloading.pm parent.pm re.pm strict.pm unicore/Name.pl unicore/Name.pm utf8.pm vars.pm
version version.pm warnings warnings.pm""".split()
# What ExifTool loads. The Linux build tries them all; the files are the same everywhere.
PERL_USES = """Compress::Zlib Data::Dumper Digest::MD5 Digest::SHA Encode Errno File::Glob File::Temp IO::Compress::RawDeflate
IO::File IO::Uncompress::Bunzip2 IO::Uncompress::RawInflate Math::BigInt POSIX Storable Time::HiRes Time::Local Time::Piece
Unicode::Normalize""".split()
# Not needed; some want libraries or systems that are not there, and "re" cannot be linked statically
PERL_WITHOUT = "DB_File,GDBM_File,NDBM_File,ODBM_File,SDBM_File,I18N-Langinfo,IPC-SysV,Sys-Syslog,Thread-Queue," \
               "threads,threads-shared,Socket,XS-APItest,XS-Typemap,Hash-Util,Hash-Util-FieldHash,File-DosGlob," \
               "re,Devel-Peek,PerlIO-mmap,PerlIO-via,Unicode-Collate,Sys-Hostname,Filter-Util-Call,Opcode"


def run(cmd, log=None, **kw):
    r = subprocess.run([str(c) for c in cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                       errors="replace", stdin=subprocess.DEVNULL, **kw)
    if log:
        Path(log).write_text(r.stdout)
    if r.returncode:
        lines = r.stdout.splitlines()
        bad = [s for s in lines if re.search(r"error|undefined|no rule", s, re.I)][:25]
        sys.exit("\n".join(["FAILED: " + " ".join(map(str, cmd)), *bad, "...", *lines[-15:]]))
    return r.stdout


def fetch(name):
    url, sha = FILES[name]
    path = Path(os.environ.get("DNR_DOWNLOADS", WORK / "downloads")) / name
    if not path.exists():
        print("downloading", url + name, flush=True)
        path.parent.mkdir(parents=True, exist_ok=True)
        req = urllib.request.Request(url + name, headers={"User-Agent": "Wget/1.21"})
        for wait in (5, 20, 60, 0):     # a server can be busy for a moment
            try:
                with urllib.request.urlopen(req, timeout=180) as r:
                    data = r.read()
                break
            except (OSError, http.client.HTTPException) as e:
                if not wait or getattr(e, "code", 500) in (403, 404, 410):
                    raise
                print(f"{e}, trying again in {wait} s", flush=True)
                time.sleep(wait)
        if hashlib.sha256(data).hexdigest() != sha:
            sys.exit(f"{name}: SHA-256 does not match")
        path.write_bytes(data)
    elif hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        sys.exit(f"{path}: SHA-256 does not match")
    return path


def unpack(name, into):
    """Into a new folder, without the archive's top folder."""
    if (into / ".unpacked").exists():
        return into
    shutil.rmtree(into, ignore_errors=True)
    tmp = fresh(into.with_name(f"{into.name}.{os.getpid()}"))
    src = fetch(name)
    if src.suffix == ".zip":
        with zipfile.ZipFile(src) as z:
            z.extractall(tmp)
    else:
        with tarfile.open(src) as t:
            t.extractall(tmp, filter="data")
    top = list(tmp.iterdir())
    if len(top) == 1 and top[0].is_dir():
        top[0].rename(into)
        tmp.rmdir()
    else:
        tmp.rename(into)
    (into / ".unpacked").touch()
    return into


def checkout(repo, commit, into, only=None):
    """The source at that commit. only: the folders that are wanted of a big repository"""
    if not (into / ".git").exists():
        into.mkdir(parents=True, exist_ok=True)
        run(["git", "init", "-q", into])
        run(["git", "-C", into, "remote", "add", "origin", repo])
        run(["git", "-C", into, "fetch", "-q", "--depth", "1", *(["--filter=blob:none"] if only else []), "origin", commit])
        if only:
            run(["git", "-C", into, "sparse-checkout", "set", "--no-cone", *only])
        run(["git", "-C", into, "checkout", "-q", "--detach", "FETCH_HEAD"])
    if run(["git", "-C", into, "rev-parse", "HEAD"]).strip() != commit:
        sys.exit(f"{into} is not at {commit}")
    return into


def macos(name):
    spec = importlib.util.spec_from_file_location("macos_" + name, ROOT / f"tools/macos/{name}.py")
    mod = sys.modules[spec.name] = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def zig():
    return macos("build").tool("ZIG")


def script(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/sh\n" + text + "\n")
    path.chmod(0o755)
    return path


def fresh(p):
    shutil.rmtree(p, ignore_errors=True)
    p.mkdir(parents=True)
    return p


def words(f):
    """A text of any age: those that are not UTF-8 are Latin-1"""
    b = Path(f).read_bytes().replace(b"\r\n", b"\n")
    try:
        return b.decode("utf-8")
    except UnicodeDecodeError:
        return b.decode("latin-1")


def licences(out, *parts):
    """LICENSES.txt, which dn --licenses prints: (what it is, where its source is, the files with its terms)"""
    text = ""
    for what, source, files in parts:
        text += f"{what}\nSource: {source}\n\n" + "\n".join(words(f).strip() + "\n" for f in files) + "\n"
    (out / "LICENSES.txt").write_text(text, "utf-8")


# ---- What macOS brings

# Zig has no stubs for these libraries, which Go and Rust name in their macOS programs. A symbol that is missing here is
# reported when the program is linked.
TBD = """--- !tapi-tbd
tbd-version: 4
targets: [ x86_64-macos, arm64-macos ]
install-name: '%s'
exports:
  - targets: [ x86_64-macos, arm64-macos ]
    symbols: [ %s ]
...
"""
FRAMEWORKS = {
    "CoreFoundation": """CFArrayCreate CFDataCreate CFDateCreate CFErrorCopyDescription CFErrorGetCode CFRelease
        CFStringCreateWithBytes CFStringGetBytes CFStringGetCStringPtr CFStringGetLength CFTimeZoneCopySystem
        CFTimeZoneGetName CFTimeZoneResetSystem kCFAbsoluteTimeIntervalSince1970 kCFAllocatorDefault
        kCFTypeArrayCallBacks""",
    "Security": """SecCertificateCopySubjectSummary SecCertificateCreateWithData SecCopyErrorMessageString
        SecPolicyCreateSSL SecTrustCreateWithCertificates SecTrustEvaluateWithError SecTrustSetAnchorCertificates
        SecTrustSetAnchorCertificatesOnly SecTrustSetOCSPResponse SecTrustSetVerifyDate""",
}


def mac_stubs():
    folder = WORK / "stubs"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "libresolv.tbd").write_text(
        TBD % ("/usr/lib/libresolv.9.dylib", "_res_9_nclose, _res_9_ninit, _res_9_nsearch"))
    for name, symbols in FRAMEWORKS.items():
        (folder / f"{name}.framework").mkdir(exist_ok=True)
        (folder / f"{name}.framework/{name}.tbd").write_text(
            TBD % (f"/System/Library/Frameworks/{name}.framework/Versions/A/{name}", ", ".join("_" + s for s in symbols.split())))
    return folder


# ---- Rust

RUST_CC = """# What Rust says to a C compiler, in the words of Zig
for a; do
    shift
    case "$a" in
    --target=*) ;; # Zig has its own name for it, below
    -lkvm|-lmemstat|-lprocstat|-ldevstat) ;; # Rust's libc crate asks for these on FreeBSD, and nothing here calls them
    -m32|-Wl,-melf_i386|-Wl,--large-address-aware|-lmsvcrt) ;; # settled by the target, or not known to Zig
    -lsynchronization) set -- "$@" -lapi-ms-win-core-synch-l1-2-0 ;; # what that library stands for
    -liconv) ;; # the same with macOS
    -Wl,-Bdynamic) set -- "$@" -Wl,-search_paths_first ;; # Zig would no longer look at the libraries that Rust brings
    -lgcc_eh|-lgcc_s|-l:libpthread.a|-lgcc) set -- "$@" -lunwind ;;
    *) set -- "$@" "$a" ;;
    esac
done
exec "%s" cc -target %s "$@\""""
RUST_DLLTOOL = """for a; do
    shift
    if [ "$skip" ]; then skip=; continue; fi
    case "$a" in
    --no-leading-underscore) ;; # not known to Zig, which never adds one
    --temp-prefix|-f) skip=1 ;;
    *) set -- "$@" "$a" ;;
    esac
done
exec "%s" dlltool "$@\""""
# 32-bit Windows: Rust wants names without a leading underscore, and Zig always adds one. So each function gets an object
# of its own here, with everything Windows needs to find it.
RUST_DLLTOOL32 = r"""while [ $# -gt 0 ]; do
    case "$1" in
    -d) def=$2; shift ;;
    -D) dll=$2; shift ;;
    -l) lib=$2; shift ;;
    esac
    shift
done
t=$(mktemp -d) || exit 1
n=0
for f in $(grep -v "^EXPORTS" "$def"); do
    case "$f" in *@*) echo "dlltool: $f is not a plain name" >&2; exit 1 ;; esac
    n=$((n + 1))
    printf '%%s\n' '.section .idata$2,"dw"' '.rva Llist' '.long 0, 0' '.rva Ldll' ".rva __imp_$f" \
        '.section .idata$4,"dw"' 'Llist: .rva Lname' '.long 0' \
        '.section .idata$5,"dw"' ".globl __imp_$f" "__imp_$f: .rva Lname" '.long 0' \
        '.section .idata$6,"dw"' '.p2align 1' 'Lname: .short 0' ".asciz \"$f\"" \
        '.section .idata$7,"dw"' "Ldll: .asciz \"$dll\"" > "$t/$n.s"
    "%s" cc -target x86-windows-gnu -c "$t/$n.s" -o "$t/$n.o" || exit 1
done
rm -f "$lib" && "%s" ar rcs "$lib" "$t"/*.o
s=$?; rm -r "$t"; exit $s"""
# Rust's start file for 32-bit Windows tells libgcc where the tables for unwinding are. The programs here end at a panic
# instead, and Zig has no libgcc.
NO_UNWIND = "void __register_frame_info(const void *a, void *b) {}\nvoid *__deregister_frame_info(const void *a) { return 0; }\n"
# The names above are those of fd's own files. Windows is built for the GNU world here, which is what Zig has.
RUST_OWN = {"x86_64-pc-windows-msvc": "x86_64-pc-windows-gnu", "i686-pc-windows-msvc": "i686-pc-windows-gnu",
            "arm-unknown-linux-musleabihf": "armv7-unknown-linux-musleabihf"}


def cargo(name, t, src, what, zigexe, *options):
    """Builds the program what and returns where it is"""
    rust = RUST_OWN.get(t.rust, t.rust)
    run(["rustup", "target", "add", rust], cwd=src)
    cc = script(WORK / "cc" / (name + "-rust"), RUST_CC % (zigexe, t.zig))
    ar = script(WORK / "cc" / (name + "-ar"), f'exec "{zigexe}" ar "$@"')
    var, low = "CARGO_TARGET_" + rust.upper().replace("-", "_"), rust.replace("-", "_")
    env = dict(os.environ, **{var + "_LINKER": str(cc), "CC_" + low: str(cc), "AR_" + low: str(ar),
                              "CARGO_TARGET_DIR": str(WORK / f"{what}-{name}")})
    if "musl" in rust:
        # Zig brings the C start files, Rust must not add its own
        env[var + "_RUSTFLAGS"] = "-C link-self-contained=no -C target-feature=+crt-static"
    elif "windows" in rust:
        lib = script(WORK / "cc" / (name + "-dlltool"),
                     RUST_DLLTOOL32 % (zigexe, zigexe) if "i686" in rust else RUST_DLLTOOL % zigexe)
        env[var + "_RUSTFLAGS"] = f"-C link-self-contained=no -C dlltool={lib}"
        if "i686" in rust:
            c = WORK / "cc/no-unwind.c"
            c.write_text(NO_UNWIND)
            env[var + "_RUSTFLAGS"] += f" -C link-arg={c}"
    elif "apple" in rust:
        env[var + "_RUSTFLAGS"] = f"-C link-arg=-F{mac_stubs()}"
    run(["cargo", "build", "--release", "--locked", "--no-default-features", *options, "--target", rust], cwd=src, env=env,
        log=WORK / f"{what}-{name}.log")
    return WORK / f"{what}-{name}" / rust / "release" / (what + t.exe)


# ---- fd

def build_fd(name, t, out, zigexe):
    asset = [f for f in FILES if f.startswith(f"fd-v{FD}-{t.rust}.")]
    if asset:
        exe = unpack(asset[0], WORK / f"fd-{name}") / ("fd" + t.exe)
    else:
        src = checkout("https://github.com/sharkdp/fd", FD_COMMIT, WORK / f"fd-src-{name}")
        exe = cargo(name, t, src, "fd", zigexe)
    shutil.copy2(exe, out / ("fd" + t.exe))
    where = WORK / f"fd-{name}" if asset else src
    licences(out, (f"fd {FD}", "https://github.com/sharkdp/fd", [where / "LICENSE-MIT"]))
    return ["@fd" + t.exe]


# ---- TMSU

def tmsu_source(name):
    """A copy for each target, without what the Windows version leaves out too: tags mounted as folders."""
    src = WORK / f"tmsu-{name}"
    shutil.rmtree(src, ignore_errors=True)
    shutil.copytree(checkout(TMSU_REPO, TMSU_COMMIT, WORK / "tmsu-src"), src, ignore=shutil.ignore_patterns(".git"))
    for f in ("cli/mount.go", "cli/unmount.go", "cli/vfs.go", "cli/commands.go", "vfs/fusevfs.go", "vfs/mtable.go"):
        (src / f).unlink()
    win = src / "cli/commands_windows.go"
    text = win.read_text()
    if "// +build windows" not in text:
        sys.exit("TMSU changed: look at cli/commands_windows.go")
    (src / "cli/commands_all.go").write_text(text.replace("// +build windows", ""))
    win.unlink()
    return src


def build_tmsu(name, t, out, cc):
    src = tmsu_source(name)
    if "macos" in t.zig:
        stubs = mac_stubs()
        cc = script(WORK / "cc" / (name + "-go"), f'exec "{cc}" -L"{stubs}" -F"{stubs}" "$@"')
    go = Path(os.environ["GO"]) if os.environ.get("GO") else \
        unpack(f"go{GO}.linux-amd64.tar.gz", WORK / "go") / "bin/go"
    env = {k: v for k, v in os.environ.items() if not k.startswith("GO")}
    # Every target is little-endian, but this SQLite takes the __ppc__ of Clang for a big-endian machine
    cflags = "-O2 -D_LARGEFILE64_SOURCE -DSQLITE_BYTEORDER=1234"
    env.update(t.go, CC=str(cc), CGO_ENABLED="1", CGO_CFLAGS=cflags, GOFLAGS="-mod=mod -modcacherw",
               GOTOOLCHAIN="local", GOPATH=str(WORK / "gopath"), GOCACHE=str(WORK / "gocache"))
    run([go, "build", "-trimpath", "-ldflags", "-s -w -linkmode external", "-o", out / ("tmsu" + t.exe), "."], cwd=src,
        env=env, log=WORK / f"tmsu-{name}.log")
    mod = WORK / "gopath/pkg/mod"
    licences(out, ("TMSU, with fixes for Windows and without its virtual file system",
                   f"{TMSU_REPO}/tree/{TMSU_COMMIT}, built by tools/bundle/build.py of DNR", [src / "COPYING.md"]),
             ("go-sqlite3, part of TMSU", "https://github.com/mattn/go-sqlite3",
              list(mod.glob("github.com/mattn/go-sqlite3@*/LICENSE"))),
             ("Go cryptography, part of TMSU", "https://golang.org/x/crypto", list(mod.glob("golang.org/x/crypto@*/LICENSE"))))
    return ["@tmsu" + t.exe]


# ---- ExifTool

READELF_FOR_MACHO = r"""# perl-cross reads the size of a variable from an ELF symbol table; this gives it for macOS
"%s" -S -o try.s try.c 2>/dev/null; sed -n \
  -e 's/^[[:space:]]*\.zerofill .*,_foo,\([0-9]*\),.*/ 1: 00000000 \1 OBJECT foo/p' \
  -e 's/^[[:space:]]*\.comm[[:space:]]*_foo,\([0-9]*\).*/ 1: 00000000 \1 OBJECT foo/p' try.s"""


CPP_STDIN = """# Zig forgets the target when it reads from standard input
t=$(mktemp -d) && cat > "$t/stdin.c" && "%s" -E "$t/stdin.c"
s=$?; rm -r "$t"; exit $s"""


def build_perl(name, t, zigexe):
    """A static Perl with the modules ExifTool uses. Returns its source folder."""
    src = WORK / f"perl-{name}"
    b = WORK / f"bin-{name}"
    mac = "macos" in t.zig
    # Perl shows its build date, which Zig forbids unless told otherwise
    cc = script(b / "cc", f'exec "{zigexe}" cc -target {t.zig} -Wno-date-time "$@"')
    cpp = script(b / "cpp", CPP_STDIN % cc)
    ar = script(b / "ar", f'exec "{zigexe}" ar "$@"')
    ranlib = script(b / "ranlib", f'exec "{zigexe}" ranlib "$@"')
    readelf = script(b / "readelf", READELF_FOR_MACHO % cc) if mac else "readelf"
    order = "1234" if name in ("linux-i386", "linux-arm") else "12345678"
    flags = [f"--target={t.gnu}", f"--with-cc={cc}", f"--with-cpp={cc} -E", f"--with-ranlib={ranlib}",
             f"--with-readelf={readelf}", "--with-objdump=objdump", "--host-cc=gcc", f"-Dar={ar}", "-Dnm=nm",
             f"-Dreadelf={readelf}", f"-Dbyteorder={order}", f"-Dcppstdin={cpp}", "-Uusedl", "--all-static", "--prefix=/dnr",
             f"--disable-mod={PERL_WITHOUT}", "-Doptimize=-O2 -fno-strict-aliasing", "-Aldflags=-s"]
    # ExifTool does without locales, and every C library writes the name of a mixed one differently
    ccflags = "-DNO_LOCALE"
    if "linux" in t.zig:
        ccflags += " -D_GNU_SOURCE"
    else:
        # perl-cross does not look for these, it has them written down for Linux only
        flags += [f"-D{k}=define" for k in ("d_nanosleep", "d_voidsig", "d_clock", "d_clock_gettime", "d_clock_getres",
                                            "d_fcntl_can_lock", "usemallocwrap")]
        flags += ["-Dst_ino_size=8", "-Dst_ino_sign=1", "-Dlibswanted=m"]
    if mac:
        flags += ["-Dosname=darwin"]
        ccflags += " -DPERL_DARWIN -DTIME_HIRES_CLOCKID_T"
    if "freebsd" in t.zig:
        flags += ["-Dosname=freebsd"]
    flags += ["-Accflags=" + ccflags]  # once: perl-cross keeps only the last -A of a name
    done = src / ".complete"
    if done.exists() and done.read_text().splitlines() == flags:
        return src
    shutil.rmtree(src, ignore_errors=True)
    unpack(f"perl-{PERL}.tar.xz", src)
    run(["tar", "xf", fetch(f"perl-cross-{CROSS}.tar.gz"), "-C", src, "--strip-components=1"])
    # The error numbers must come from the target's headers, not from /usr/include
    errno = src / "ext/Errno/Errno_pm.PL"
    errno.chmod(0o644)
    errno.write_text(errno.read_text().replace("$^O eq 'linux'", "$^O eq 'not here'"))
    env = dict(os.environ, LC_ALL="C")
    run(["./configure", *flags], cwd=src, env=env, log=WORK / f"perl-{name}-configure.log")
    run(["make", f"-j{os.cpu_count()}"], cwd=src, env=env, log=WORK / f"perl-{name}-make.log")
    # perl-cross links the compiled modules, but leaves their .pm files where they are until "make install"
    mods = re.search(r"(?m)^fullpath_static_ext='([^']*)'", (src / "config.sh").read_text())[1].split()

    def modules(d):
        (src / d / "pm_to_blib").unlink(missing_ok=True)
        run(["make", "-C", d, "PERL_CORE=1", "LIBPERL=libperl.a", "LINKTYPE=static"], cwd=src, env=env)

    with ThreadPoolExecutor() as pool:
        list(pool.map(modules, mods))
    done.write_text("\n".join(flags))
    return src


def copy_perl_lib(src, dst):
    for item in PERL_LIB:
        p = src / "lib" / item
        if item == "re.pm":  # its flags work without the compiled part
            (dst / item).write_bytes((src / "ext/re/re.pm").read_bytes())
            continue
        if p.is_dir():
            files = [f for f in p.rglob("*") if f.suffix in (".pm", ".pl", ".al", ".ix")]
        elif p.exists():
            files = [p]
        else:
            print("  not in this Perl:", item)
            continue
        for f in files:
            to = dst / f.relative_to(src / "lib")
            to.parent.mkdir(parents=True, exist_ok=True)
            text = f.read_bytes()
            # without its manual a module is a fraction of the size
            if f.name not in ("Config_heavy.pl", "Name.pl"):
                text = re.sub(rb"(?ms)^=(?!cut\b)[a-zA-Z]\w*.*?(^=cut\b[^\n]*\n|\Z)", b"\n", text)
            to.write_bytes(text)


def build_exiftool(name, t, out, zigexe):
    terms = unpack(f"perl-{PERL}.tar.xz", WORK / "perl-terms")
    licences(out, (f"ExifTool {EXIF}, by Phil Harvey, under the same terms as Perl", "https://exiftool.org", []),
             ("Perl", "https://www.cpan.org/src/5.0/" if not t.exif else
              "https://strawberryperl.com, see Licenses_Strawberry_Perl.zip beside this file in exiftool_files",
              [terms / "Artistic", terms / "Copying"]))
    if t.exif:
        src = unpack(f"exiftool-{EXIF}_{t.exif}.zip", WORK / f"exiftool-{name}")
        shutil.copy2(src / "exiftool(-k).exe", out / "exiftool.exe")
        shutil.copytree(src / "exiftool_files", out / "exiftool_files")
        return ["@exiftool.exe"]
    exif = unpack(f"Image-ExifTool-{EXIF}.tar.gz", WORK / f"exiftool-{name}")
    perl = build_perl(name, t, zigexe)
    shutil.copy2(perl / "perl", out / "perl")
    shutil.copy2(exif / "exiftool", out / "exiftool")
    shutil.copytree(exif / "lib", out / "lib", ignore=shutil.ignore_patterns("*.pod"))
    copy_perl_lib(perl, out / "perllib")
    if name == "linux-x86_64":
        run([out / "perl", "-f", "-I", out / "perllib", *["-M" + m for m in PERL_USES], "-e", "1"])
        if run([out / "perl", "-f", "-I", out / "perllib", "-I", out / "lib", out / "exiftool", "-ver"]).strip() != EXIF:
            sys.exit("ExifTool does not run")
    # -f: no site customisation; the two folders come before the compiled-in ones, which do not exist
    return ["@perl", "-f", "-I", "@perllib", "-I", "@lib", "@exiftool"]


# ---- ELinks

ELINKS_OPTIONS = {
    # what it can do
    "cookies": True, "formhist": True, "globhist": True, "bookmarks": True, "css": True, "ftp": True,
    "data": True, "mouse": True, "zlib": True, "ipv6": True, "utf-8": True, "256-colors": True, "true-color": True,
    "mailcap": True, "mimetypes": True, "marks": True, "leds": True, "uri-rewrite": True, "static": True,
    # what it does without: other programs' libraries, scripting, sharing files, its manuals,
    # and translations, which are mostly out of date (a tenth of the Russian one is left)
    "nls": False, "openssl": False, "gnutls": False, "libcurl": False, "sftp": False, "libcss": False, "xbel": False, "tre": False,
    "idn": False, "gpm": False, "bittorrent": False, "backtrace": False, "doc": False, "htmldoc": False, "pdfdoc": False,
    "apidoc": False, "test-js": False,
}
# (file, what is there, what takes its place). Each must be found exactly once.
ELINKS_CHANGES = [
    # all headings bold, not only the largest
    ("src/document/html/parser/general.c", "	if (!par_elformat.align) par_elformat.align = default_align;\n",
     "	if (!par_elformat.align) par_elformat.align = default_align;\n	elformat.style.attr |= AT_BOLD;\n"),
    ("meson.build", "if conf_data.get('CONFIG_GNUTLS') or conf_data.get('CONFIG_OPENSSL')", "if true"),
    ("meson.build", "if conf_data.get('CONFIG_GZIP')\n    zdeps", "if false\n    zdeps"),  # it is on the command line
    # A whole TLS record must fit. select() does not tell about what is left of one.
    ("src/network/socket.c", "	if (!rb->freespace) {", "	if (rb->freespace < (socket->ssl ? 16384 : 1)) {"),
    ("src/network/state.h", "	S_NO_FORCED_DNS		= -100019,\n",
     "	S_NO_FORCED_DNS		= -100019,\n	S_SSL_WRONG_NAME	= -100020,\n"
     "	S_SSL_EXPIRED		= -100021,\n	S_SSL_UNTRUSTED		= -100022,\n"),
    ("src/network/state.c", '	{S_SSL_ERROR,		N_("SSL error")},\n', """	{S_SSL_ERROR,		N_("The encrypted connection failed")},
	{S_SSL_WRONG_NAME,	N_("The certificate of this site belongs to another site. Someone may be\\n"
				"intercepting the connection, or the site is set up wrongly.")},
	{S_SSL_EXPIRED,		N_("The certificate of this site has expired or is not valid yet.\\n"
				"The date of this computer may be wrong too.")},
	{S_SSL_UNTRUSTED,	N_("The certificate of this site was not issued by anyone this computer trusts.\\n"
				"Someone may be intercepting the connection.")},
"""),
    # Windows with the headers that Zig has: one is missing, others clash with macros of ELinks
    ("src/osdep/win32/win32.c", "#include <fcntl.h>\n", "#include <errno.h>\n#include <fcntl.h>\n"),
    ("src/protocol/map.cpp", '#ifdef HAVE_CONFIG_H\n', '#include <list>\n#include <map>\n#include <string>\n\n#ifdef HAVE_CONFIG_H\n'),
    # file:///C:/folder is the form that everything else on Windows uses
    ("src/protocol/uri.c", "		const char *pos;\n\n		assertm(!wants(URI_FILENAME)", """		const char *pos;

#ifdef CONFIG_OS_WIN32
		if (uri->protocol == PROTOCOL_FILE && uri->datalen > 2 && filename[0] == '/' && filename[2] == ':')
			filename++;
#endif
		assertm(!wants(URI_FILENAME)"""),
    # a folder that is named in full needs no HOME, which Windows does not have
    ("src/config/home.c", '	pa = get_cmd_opt_str("config-dir");\n', """	pa = get_cmd_opt_str("config-dir");
	if (pa && *pa) {
		xdg_config_home = test_confdir(NULL, pa, NULL);
		if (xdg_config_home) goto end;
	}
"""),
    # these are never the names of files
    ("src/protocol/uri.c", "		case PROTOCOL_UNKNOWN:\n		case PROTOCOL_PROXY:\n			/* Mysteriously", """		case PROTOCOL_UNKNOWN:
			if (!c_strncasecmp(rel, "mailto:", 7) || !c_strncasecmp(rel, "tel:", 4) || !c_strncasecmp(rel, "sms:", 4))
				return stracpy(rel);
			/* fall through */
		case PROTOCOL_PROXY:
			/* Mysteriously"""),
    ("src/viewer/dump/meson.build", "files('dump.c')", "files('dump.c', 'dnr_dump.c')"),
    ("src/viewer/dump/dump.c", '#include "viewer/dump/dump.h"\n', '#include "viewer/dump/dnr_dump.h"\n#include "viewer/dump/dump.h"\n'),
    ("src/viewer/dump/dump.c", "	out = dump_output_alloc(fd, NULL, o.cp);",
     "	out = dnr_dump(fd, formatted.document, cached) ? NULL : dump_output_alloc(fd, NULL, o.cp);"),
    # "Link: preconnect" and the like at the top of a page are of no use to a reader
    ("src/config/options.inc", '"link_display", OPT_ZERO, 0, 5, 2,', '"link_display", OPT_ZERO, 0, 5, 0,'),
    # Every terminal that dn runs in does UTF-8, frames and colours
    ("src/config/options.inc", '"type", OPT_ZERO, 0, 5, 0,', '"type", OPT_ZERO, 0, 5, 2,'),
    ("src/config/options.inc", '"utf_8_io", OPT_ZERO, 0,', '"utf_8_io", OPT_ZERO, 1,'),
    ("src/config/options.inc", '"colors", OPT_ZERO, 0, COLOR_MODES - 1, 0,', '"colors", OPT_ZERO, 0, COLOR_MODES - 1, 3,'),
]


def static_lib(cc, zigexe, lib, sources, flags):
    objs, done, what = lib.with_suffix(".o.d"), lib.with_suffix(".complete"), " ".join(map(str, [zigexe, *flags, *sources]))
    if done.exists() and done.read_text() == what:
        return lib
    fresh(objs)
    with ThreadPoolExecutor() as pool:
        list(pool.map(lambda c: run([cc, "-c", "-O2", *flags, c, "-o", objs / (c.stem + ".o")]), sources))
    lib.unlink(missing_ok=True)
    run([zigexe, "ar", "rcs", lib, *sorted(objs.glob("*.o"))])
    done.write_text(what)
    return lib


ZIG_FOR_MESON = """# Meson asks for the linker by name and knows this one, which is what Zig has inside
case " $* " in
*" -Wl,--version "*) echo "LLD 21.0.0 (compatible with GNU linkers)"; exit 0 ;;
*" - ") # Zig forgets the target when it reads from standard input
    t=$(mktemp -d); trap 'rm -r "$t"' EXIT; cat > "$t/stdin.c"
    for a; do shift; [ "$a" = - ] && a="$t/stdin.c"; set -- "$@" "$a"; done
    "%s" %s -target %s "$@"; exit $? ;;
esac
exec "%s" %s -target %s "$@\""""


def build_elinks(name, t, out, zigexe):
    base = WORK / f"elinks-{name}"
    src = base / "src"
    win, mac = "windows" in t.zig, "macos" in t.zig
    cc = script(WORK / "cc" / (name + "-elinks"), ZIG_FOR_MESON % ((zigexe, "cc", t.zig + " -Wno-date-time") * 2))
    cxx = script(WORK / "cc" / (name + "-elinks++"), ZIG_FOR_MESON % ((zigexe, "c++", t.zig) * 2))
    ar = script(WORK / "cc" / (name + "-ar"), f'exec "{zigexe}" ar "$@"')
    fresh(base / "build")
    shutil.rmtree(src, ignore_errors=True)
    tls = unpack(f"mbedtls-{MBEDTLS}.tar.bz2", base / "mbedtls")
    z = unpack(f"zlib-{ZLIB}.tar.xz", base / "zlib")
    unpack(f"elinks-{ELINKS}.tar.xz", src)

    for f, old, new in ELINKS_CHANGES:
        text = (src / f).read_text("utf-8")
        if text.count(old) != 1:
            sys.exit(f"ELinks changed: {text.count(old)} times in {f}: {old}")
        (src / f).write_text(text.replace(old, new), "utf-8")
    for f in (HERE / "elinks").glob("*.[ch]"):
        shutil.copy2(f, src / ("src/viewer/dump" if "dump" in f.name else "src/network/ssl") / f.name)
    pem = fetch(f"cacert-{CACERT}.pem").read_bytes() + b"\0"
    (src / "src/network/ssl/dnr_ca.c").write_text(
        "#include <stddef.h>\nextern const unsigned char dnr_ca_pem[];\nextern const size_t dnr_ca_pem_size;\n"
        "const unsigned char dnr_ca_pem[] = {" + ",".join(map(str, pem)) + "};\nconst size_t dnr_ca_pem_size = sizeof(dnr_ca_pem);\n")
    (src / "src/network/ssl/meson.build").write_text("srcs += files('ssl.c', 'socket.c', 'dnr_ca.c')\n")

    libs = [static_lib(cc, zigexe, base / "libmbedtls.a", sorted((tls / "library").glob("*.c")),
                       ["-I", tls / "include", "-I", tls / "library",
                        *(["-include", "strings.h"] if "freebsd" in t.zig else [])]),  # explicit_bzero
            static_lib(cc, zigexe, base / "libz.a", sorted(z.glob("*.c")), ["-I", z, *([] if win else ["-DHAVE_UNISTD_H"])])]
    link = ["-s", *(["-lws2_32"] if win else [])]
    system, cpu = ("windows" if win else "darwin" if mac else "freebsd" if "freebsd" in t.zig else "linux"), t.zig.split("-")[0]

    def args(a):
        return "[" + ", ".join(f"'{x}'" for x in a) + "]"

    if win:
        # file names in UTF-8, whatever the language of the system
        shutil.copy2(HERE / "elinks/elinks.manifest", base)
        (base / "elinks.rc").write_text('1 24 "elinks.manifest"\n')
        run([zigexe, "rc", "elinks.rc", "elinks.res"], cwd=base)
        libs.append(base / "elinks.res")

    # only for the program itself: Meson links some two hundred others to find out what there is
    f = src / "src/meson.build"
    f.write_text(f.read_text().replace("link_args: static_link_args,", "link_args: static_link_args + " +
                                       args([*libs, *(["-lbcrypt", "-lcrypt32"] if win else [])]) + ","))
    (base / "cross.txt").write_text(f"""[binaries]
c = '{cc}'
cpp = '{cxx}'
ar = '{ar}'
strip = 'true'
[built-in options]
c_args = {args(["-I" + str(tls / "include"), "-I" + str(z), "-O2"])}
c_link_args = {args(link)}
cpp_link_args = {args(link)}
[host_machine]
system = '{system}'
cpu_family = '{"ppc64" if "powerpc" in cpu else cpu}'
cpu = '{cpu}'
endian = 'little'
""")
    options = dict(ELINKS_OPTIONS, **({"static": False} if mac or "freebsd" in t.zig else {}), **({"win32-vt100-native": True} if win else {}))
    run(["meson", "setup", base / "build", src, "--cross-file", base / "cross.txt", "--prefix=/dnr", "--buildtype=plain",
         "--wrap-mode=nodownload", *[f"-D{k}={str(v).lower()}" for k, v in options.items()]], log=WORK / f"elinks-{name}-setup.log")
    run(["ninja", "-l", os.cpu_count(), "-C", base / "build", "src/elinks" + t.exe], log=WORK / f"elinks-{name}.log")
    shutil.copy2(base / "build/src" / ("elinks" + t.exe), out / ("elinks" + t.exe))
    if name == "linux-x86_64":
        page = base / "test.html"
        page.write_text("<title>T</title><p>One <a href='https://example.com/'>two</a>")
        if "One [1]two" not in run([out / "elinks", "-no-home", "-dump", "1", page]):
            sys.exit("ELinks does not run")
    licences(out, (f"ELinks {ELINKS}, changed to use Mbed TLS", "https://github.com/rkd77/elinks/releases/tag/"
                   f"v{ELINKS}, with the changes in tools/bundle of DNR, https://github.com/DOS-Navigator/DNR", [src / "COPYING"]),
             (f"Mbed TLS {MBEDTLS}, part of ELinks, here under the GPL, version 2", "https://github.com/Mbed-TLS/mbedtls", []),
             (f"zlib {ZLIB}, part of ELinks", "https://zlib.net", [z / "LICENSE"]),
             (f"List of certificate authorities by Mozilla, {CACERT}, under the MPL 2.0, https://mozilla.org/MPL/2.0/",
              "https://curl.se/docs/caextract.html", []))
    return ["@elinks" + t.exe]


# ---- Himalaya

HIMALAYA_PARTS = "rustls-ring,imap,smtp,jmap,maildir"


def crates(src, rust, features):
    """The licences of the libraries in a Rust program, those with the same text together"""
    tree = run(["cargo", "tree", "--locked", "--no-default-features", "--features", features, "--target", rust,
                "-e", "normal", "--prefix", "none", "--format", "{p}|{l}"], cwd=src)
    home = Path(os.environ.get("CARGO_HOME") or Path.home() / ".cargo")
    same = {}
    for line in sorted({s for s in tree.splitlines() if "|" in s}):
        name, licence = line.replace(" (*)", "").split("|")
        if "(/" in name:
            continue
        name, version = name.split()[:2]
        folder = next(home.glob(f"registry/src/*/{name}-{version[1:]}"))
        files = sorted(f for f in folder.iterdir() if f.is_file() and f.name.lower().startswith(("licen", "copying", "notice")))
        # one licence is enough where there is a choice, and Apache is the long one
        short = [f for f in files if "apache" not in f.name.lower()] if " OR " in licence or "/" in licence else files
        texts = tuple(f.read_text("utf-8", "replace").strip() for f in short or files)
        same.setdefault((licence, texts), []).append((f"{name} {version[1:]}", short or files))
    return [(", ".join(n for n, _ in found) + f" ({licence})", "https://crates.io", found[0][1])
            for (licence, _), found in same.items()]

# Himalaya makes the names of attachments harmless, but not for Windows, where a:b.txt is a stream of
# the file a and con.txt is a device
WINDOWS_NAMES = """    let name = path_component(stripped);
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
"""


def build_himalaya(name, t, out, zigexe):
    src = checkout("https://github.com/pimalaya/himalaya", HIMALAYA_COMMIT, WORK / f"himalaya-src-{name}")
    f = src / "src/unified/attachment/download.rs"
    text = f.read_text("utf-8")
    if WINDOWS_NAMES not in text:
        old = "    path_component(stripped)\n}\n"
        if text.count(old) != 1:
            sys.exit("Himalaya names attachments in another way now")
        f.write_text(text.replace(old, WINDOWS_NAMES), "utf-8")
    # what people have mail in: any IMAP and SMTP server, JMAP, and folders on this computer
    exe = cargo(name, t, src, "himalaya", zigexe, "--features", HIMALAYA_PARTS)
    shutil.copy2(exe, out / ("himalaya" + t.exe))
    if name == "linux-x86_64" and HIMALAYA not in run([out / "himalaya", "--version"]):
        sys.exit("Himalaya does not run")
    licences(out, (f"Himalaya {HIMALAYA}, under the MIT licence", "https://github.com/pimalaya/himalaya", [src / "LICENSE-MIT"]),
             *crates(src, RUST_OWN.get(t.rust, t.rust), HIMALAYA_PARTS))
    return ["@himalaya" + t.exe]


def build(name):
    t = TARGETS[name]
    z = zig()
    cc = script(WORK / "cc" / name, f'exec "{z}" cc -target {t.zig} "$@"')
    dst = ROOT / "build/tools" / name
    dst.mkdir(parents=True, exist_ok=True)
    only = os.environ.get("DNR_ONLY", "").split()  # to try out one of them
    if not only or "pdf" in only:
        cxx = script(WORK / "cc" / (name + "++"), f'exec "{z}" c++ -target {t.zig} "$@"')
        print(pdf.build(name, t.zig, z, cc, cxx, WORK, dst, checkout, licences, run), flush=True)
    for tool, make in (("fd", lambda o: build_fd(name, t, o, z)), ("tmsu", lambda o: build_tmsu(name, t, o, cc)),
                       ("exiftool", lambda o: build_exiftool(name, t, o, z)),
                       ("elinks", lambda o: build_elinks(name, t, o, z)),
                       ("himalaya", lambda o: build_himalaya(name, t, o, z))):
        if only and tool not in only:
            continue
        out = fresh(WORK / "out" / name / tool)
        start = make(out)
        if name == "darwin-aarch64" and not all(
                s.signed for s in macos("macho").slices((out / start[0][1:]).read_bytes())):
            sys.exit(f"{tool} is not signed, and Apple Silicon starts nothing that is not")
        print(run([sys.executable, HERE / "pack.py", "pack", dst / (tool + ".pak"), out, *start]).strip(), flush=True)


def main():
    if sys.argv[1:] == ["--list"] or len(sys.argv) < 2:
        print("\n".join(TARGETS))
        return
    for n in sys.argv[1:]:
        if n not in TARGETS:
            sys.exit(f"{n} is not one of: " + " ".join(TARGETS))
    for n in sys.argv[1:]:
        build(n)


if __name__ == "__main__":
    main()
