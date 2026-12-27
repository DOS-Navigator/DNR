#!/usr/bin/env python3
"""Builds what dn carries inside itself, for any platform, on Linux x86_64.

    python3 tools/bundle/build.py TARGET...     # writes build/tools/TARGET/libdnrpdf.a
    python3 tools/bundle/build.py --list

It is one library that is linked into dn. Nothing in it is ever written to a disk: where a
program would be started, dn starts itself once more and calls the library there.

PDFium       PDF documents, see pdf.py.
dnroffice    A library in Rust, see office.py and office/src. It has Office files, pictures, music
             and program text, the tags, fd for searching, and Himalaya for mail.
ExifTool     The project's own files, compressed. Perl is linked in and takes its modules
             from memory, see perl/dnr_perl.c.
ELinks       Its licence does not let it become a part of dn. So it is WebAssembly, the same
             file on every system, which dn interprets, see office/src/wasi.rs and elinks/.

Zig is the C compiler and linker for every target, so no SDK or sysroot is needed.
Everything downloaded is pinned by SHA-256 or commit. ZIG can name a program
that is already there, DNR_DOWNLOADS a folder that already holds some of the files.
Needed: gcc, make, patch, git, tar, meson, ninja, and cargo with rustup.
"""
import hashlib
import http.client
import importlib.util
import inspect
import os
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import time
import tomllib
import urllib.request
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import grammars
import office
import pdf

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WORK = Path(os.environ.get("DNR_BUNDLE_WORK", ROOT / "build" / "bundle"))

EXIF, PERL, CROSS = "13.71", "5.42.0", "1.6.5"
ELINKS, ZLIB = "0.20.1.1", "1.4"
EXIF_URL = "https://downloads.sourceforge.net/project/exiftool/"
FILES = {
    f"Image-ExifTool-{EXIF}.tar.gz": (EXIF_URL, "1311af6c025f3bb998a73c874a29df5684e99b2aa2f6c6cac975fa5d287bff85"),
    f"perl-{PERL}.tar.xz": ("https://www.cpan.org/src/5.0/",
                            "73cf6cc1ea2b2b1c110a18c14bbbc73a362073003893ffcedc26d22ebdbdd0c3"),
    f"perl-cross-{CROSS}.tar.gz": (f"https://github.com/arsv/perl-cross/releases/download/{CROSS}/",
                                   "81130cd4b8c6d9eb2a1959f37d44391a46ad6a6794fc41fed5441f74e85e3dd0"),
    f"elinks-{ELINKS}.tar.xz": (f"https://github.com/rkd77/elinks/releases/download/v{ELINKS}/",
                                "ea41cf073277ca2870e1f078a28dded7d45b52f67833dc38b4fef134e3f64860"),
    f"zlib-{ZLIB}.tar.xz": (f"https://github.com/madler/zlib/releases/download/v{ZLIB}/",
                            "4f11c512053d7bab8d9e9b89bde3575add3e4c50a383b42ef6cb837035fc5a7c"),
}
FILES.update(grammars.FILES)


class T:
    def __init__(self, zig, rust, gnu=None):
        self.zig, self.rust, self.gnu = zig, rust, gnu
        self.exe = ".exe" if "windows" in zig else ""


# Named as Free Pascal names them: the build scripts look for build/tools/<os>-<cpu>
TARGETS = {
    "linux-x86_64": T("x86_64-linux-musl", "x86_64-unknown-linux-musl", "x86_64-linux-musl"),
    "linux-aarch64": T("aarch64-linux-musl", "aarch64-unknown-linux-musl", "aarch64-linux-musl"),
    "linux-i386": T("x86-linux-musl", "i686-unknown-linux-musl", "i686-linux-musl"),
    "linux-arm": T("arm-linux-musleabihf", "armv7-unknown-linux-musleabihf", "arm-linux-musleabihf"),
    "linux-powerpc64": T("powerpc64le-linux-musl", "powerpc64le-unknown-linux-musl", "powerpc64le-linux-musl"),
    "freebsd-x86_64": T("x86_64-freebsd", "x86_64-unknown-freebsd", "x86_64-unknown-freebsd"),
    "darwin-aarch64": T("aarch64-macos.11.0", "aarch64-apple-darwin", "aarch64-apple-darwin"),
    "darwin-x86_64": T("x86_64-macos.10.13", "x86_64-apple-darwin", "x86_64-apple-darwin"),
    # Rust for the GNU world, which is what Zig has
    "win64-x86_64": T("x86_64-windows-gnu", "x86_64-pc-windows-gnu"),
    "win32-i386": T("x86-windows-gnu", "i686-pc-windows-gnu"),
}

# The parts of Perl's library that ExifTool can reach
PERL_LIB = """AutoLoader.pm B.pm Carp.pm Carp Compress Config.pm Config_git.pl Config_heavy.pl Cwd.pm Data Digest Digest.pm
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
               "re,Devel-Peek,Devel-PPPort,PerlIO-mmap,PerlIO-via,Unicode-Collate,Sys-Hostname,Filter-Util-Call,Opcode"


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

# Zig has no stubs for these libraries, which Rust names in its macOS programs. A symbol that is missing here is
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
# 32-bit Windows: Rust wants names without a leading underscore, and Zig always adds one
RUST_DLLTOOL32 = """exec "%s" "%s" "$@\""""
# Rust's start file for 32-bit Windows tells libgcc where the tables for unwinding are. The programs here end at a panic
# instead, and Zig has no libgcc.
NO_UNWIND = "void __register_frame_info(const void *a, void *b) {}\nvoid *__deregister_frame_info(const void *a) { return 0; }\n"

def cargo(name, t, src, what, zigexe, *options, flags="", result=None):
    """Builds the program what, or the library result, and returns where it is"""
    rust = t.rust
    run(["rustup", "target", "add", rust], cwd=src)
    cc = script(WORK / "cc" / (name + "-rust"), RUST_CC % (zigexe, t.zig))
    ar = script(WORK / "cc" / (name + "-ar"), f'exec "{zigexe}" ar "$@"')
    var, low = "CARGO_TARGET_" + rust.upper().replace("-", "_"), rust.replace("-", "_")
    env = dict(os.environ, **{var + "_LINKER": str(cc), "CC_" + low: str(cc), "AR_" + low: str(ar),
                              "CARGO_TARGET_DIR": str(WORK / f"{what}-{name}"),
                              # every target is little-endian, but SQLite can take the __ppc__ of Clang for another machine
                              "LIBSQLITE3_FLAGS": "-DSQLITE_BYTEORDER=1234"})
    if "musl" in rust:
        # Zig brings the C start files, Rust must not add its own
        env[var + "_RUSTFLAGS"] = "-C link-self-contained=no -C target-feature=+crt-static"
    elif "windows" in rust:
        lib = script(WORK / "cc" / (name + "-dlltool"),
                     RUST_DLLTOOL32 % (sys.executable, HERE / "coff.py") if "i686" in rust else RUST_DLLTOOL % zigexe)
        env[var + "_RUSTFLAGS"] = f"-C link-self-contained=no -C dlltool={lib}"
        if "i686" in rust:
            c = WORK / "cc/no-unwind.c"
            c.write_text(NO_UNWIND)
            env[var + "_RUSTFLAGS"] += f" -C link-arg={c}"
    elif "apple" in rust:
        env[var + "_RUSTFLAGS"] = f"-C link-arg=-F{mac_stubs()}"
    if flags:  # those that Rust still calls unstable
        env.update({var + "_RUSTFLAGS": (env.get(var + "_RUSTFLAGS", "") + " " + flags).strip(), "RUSTC_BOOTSTRAP": "1"})
    run(["cargo", "build", "--release", "--locked", "--no-default-features", *options, "--target", rust], cwd=src, env=env,
        log=WORK / f"{what}-{name}.log")
    return WORK / f"{what}-{name}" / rust / "release" / (result or what + t.exe)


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


def perl_main(src, more=()):
    """The main program of Perl as a function, with what perl/dnr_perl.c adds"""
    text = (src / "perlmain.c").read_text()
    names = "".join(f'    newXS("{m}::bootstrap", boot_{m.replace("::", "__")}, __FILE__);\n' for m in more)
    if more:
        names += "    init_Win32CORE(aTHX);\n"
    for old, new in (("\nmain(int argc, char **argv, char **env)", "\nperl_main(int argc, char **argv, char **env)"),
                     ("\nmain(int argc, char **argv)", "\nperl_main(int argc, char **argv)"),
                     ("static void\nxs_init(pTHX)\n", "".join(f"EXTERN_C void boot_{m.replace('::', '__')} (pTHX_ CV* cv);\n" for m in more) +
                      ("EXTERN_C void init_Win32CORE(pTHX);\n" if more else "") + "static void dnr_names(pTHX);\nstatic void\nxs_init(pTHX)\n"),
                     ("    dXSUB_SYS;\n", "    dXSUB_SYS;\n    dnr_names(aTHX);\n" + names)):
        if text.count(old) != 1:
            sys.exit(f"The main program of Perl changed: {old}")
        text = text.replace(old, new)
    return text + (HERE / "perl/dnr_perl.c").read_text()


# the files of Perl itself, see win32/GNUmakefile there
WINDOWS_PERL = [f"{f}.c" for f in """toke regcomp regcomp_trie regcomp_debug regcomp_invlist regcomp_study regexec op sv pp pp_ctl pp_sys
pp_pack pp_hot gv perl utf8 dump hv av builtin caretx class deb doio doop dquote globals mro_core locale keywords mathoms mg numeric pad
peep perly pp_sort reentr run scope taint time64 universal util perlio win32/win32 win32/win32sck win32/win32thread win32/fcrypt""".split()]


def build_windows_perl(name, t, zigexe, host):
    """The same for Windows, where Perl has a build of its own that wants to run there. What that would
    generate is the same on all systems and comes from host, a finished build for this one."""
    src = WORK / f"perl-{name}"
    cc = script(WORK / f"bin-{name}/cc", f'exec "{zigexe}" cc -target {t.zig} -Wno-date-time "$@"')
    x64 = "x86_64" in t.zig
    flags = ["-DWIN32", *(["-DWIN64"] if x64 else []), "-DPERL_STATIC_SYMS", "-DPERL_TEXTMODE_SCRIPTS", "-DUSE_PERLIO",
             "-D__USE_MINGW_ANSI_STDIO", "-DWIN32_NO_REGISTRY", "-DNO_LOCALE", "-D_WIN32_WINNT=0x0601", "-fwrapv", "-fno-strict-aliasing", "-mms-bitfields",
             "-fno-sanitize=all", "-O2", "-w"]
    include = ["-I", src / "win32/include", "-I", src / "win32", "-I", src]

    def main():
        c, o = src / "dnr_perlmain.c", src / "dnr_perlmain.o"
        c.write_text(perl_main(host, ("Win32CORE", "Win32", "Win32API::File")))
        run([cc, "-c", *flags, *include, c, "-o", o])
        return src, static_lib(cc, zigexe, src / "libdnrperl.a", [], [], [o])

    done = src / ".complete"
    if done.exists() and done.read_text().splitlines() == flags:
        return main()
    shutil.rmtree(src, ignore_errors=True)
    unpack(f"perl-{PERL}.tar.xz", src)
    for f in ("uudmap.h", "bitcount.h", "mg_data.h", "git_version.h"):
        shutil.copy2(host / f, src)
    f = src / "win32/win32.h"
    f.chmod(0o644)
    f.write_text(re.sub(r"__declspec\(dll(im|ex)port\)", "", f.read_text()))   # nothing is in a DLL here
    f = src / "win32/win32.c"
    text = f.read_text("latin-1")
    if text.count("    InitCommonControls();\n") != 1:
        sys.exit("win32.c changed")
    f.chmod(0o644)
    f.write_text(text.replace("    InitCommonControls();\n", ""), "latin-1")   # for windows, which are not opened here
    shutil.copy2(src / "win32/win32iop.h", src / "win32/Win32iop.h")    # as it is called there, too
    # the description of the system: for its own config.h, and for Config.pm
    perl = [host / "perl", f"-I{src / 'win32'}", f"-I{host / 'lib'}"]
    options = {"INST_TOP": "C:\\dnr:", "INST_VER": "", "INST_ARCH": "", "archname": "MSWin32-x64" if x64 else "MSWin32-x86-64int",
               "cc": "gcc", "ld": "g++", "ccflags": "", "usecplusplus": "undef", "cf_email": "", "d_mymalloc": "undef", "i_quadmath": "undef",
               "libs": "", "incpath": "", "libperl": "libperl.a", "libpth": "", "libc": "", "make": "gmake", "_o": ".o", "obj_ext": ".o",
               "_a": ".a", "lib_ext": ".a", "static_ext": "", "usethreads": "undef", "useithreads": "undef", "usemultiplicity": "undef",
               "useperlio": "define", "use64bitint": "define", "uselongdouble": "undef", "usequadmath": "undef", "usesitecustomize": "undef",
               "default_inc_excludes_dot": "define", "LINK_FLAGS": "", "optimize": "-O2", "ARCHPREFIX": "", "WIN64": "define" if x64 else "undef",
               "SKIP_CCHOME_CHECK": "1"}
    run([*perl, "config_sh.PL", "-o", "../config.sh", *(f"{k}={v}" for k, v in options.items()), "config.gc"], cwd=src / "win32",
        log=WORK / f"perl-{name}-configure.log")
    run([host / "perl", "-I.", f"-I{host / 'lib'}", "configpm"], cwd=src)
    (src / "lib/CORE").mkdir(exist_ok=True)
    run([host / "perl", f"-I{src / 'lib'}", f"-I{host / 'lib'}", "config_h.PL", "CONFIG_H=config.h"], cwd=src / "win32")

    objs = fresh(src / "objs")
    (objs / "ext").mkdir()
    jobs = [(src / f, objs / (Path(f).stem + ".o"), ["-DPERL_CORE"], src) for f in WINDOWS_PERL]
    # the modules, as C files that the host made of them
    config = (host / "config.sh").read_text()
    mods = re.search(r"(?m)^fullpath_static_ext='([^']*)'", config)[1].split()
    for m in mods:
        for make in sorted((host / m).rglob("Makefile")):
            d, text = make.parent, make.read_text()
            var = {k: re.sub(r"\s+", " ", v.replace("\\\n", " ")).strip() for k, v in
                   re.findall(r"(?m)^(VERSION|XS_VERSION|INC|DEFINE)\s*=[ \t]*((?:.*\\\n)*.*)$", text)}
            more = [f'-DVERSION="{var["VERSION"]}"', f'-DXS_VERSION="{var["XS_VERSION"]}"', *var.get("INC", "").split()]
            # what the host has to measure times, Windows does in its own way
            more += [] if "HiRes" in str(d) else var.get("DEFINE", "").split()
            jobs += [(c, objs / "ext" / (str(c.relative_to(host)).replace("/", "_") + ".o"), more, d)
                     for c in sorted(o.with_suffix(".c") for o in d.glob("*.o"))]
    for d, xs, version in (("cpan/Win32", "Win32", None), ("cpan/Win32API-File", "File", None), ("ext/Win32CORE", "Win32CORE", None)):
        pm = (src / d / (xs + ".pm")).read_text("latin-1")
        version = re.search(r"\$VERSION\s*=\s*['\"]([\d._]+)", pm)[1]
        (src / d / "ppport.h").write_text("")   # for older versions of Perl
        c = src / d / (xs + ".c")
        if not c.exists():
            run([host / "perl", f"-I{host / 'lib'}", host / "lib/ExtUtils/xsubpp", "-output", c, "-typemap", host / "lib/ExtUtils/typemap",
                              *(["-typemap", src / d / "typemap"] if (src / d / "typemap").exists() else []), src / d / (xs + ".xs")])
        jobs.append((c, objs / "ext" / (Path(d).name + ".o"), [f'-DVERSION="{version}"', f'-DXS_VERSION="{version}"'], src / d))
    with ThreadPoolExecutor() as pool:
        list(pool.map(lambda j: run([cc, "-c", *flags, *j[2], *include, j[0], "-o", j[1]], cwd=j[3]), jobs))
    run([zigexe, "ar", "rcs", src / "libperl.a", *sorted(objs.rglob("*.o"))])
    done.write_text("\n".join(flags))
    return main()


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


# (file, what is there, what takes its place). Each must be found exactly once.
EXIF_CHANGES = [
    # nothing is looked for beside the program, which is dn, or in ./lib, which would be the user's
    ("exiftool", "    unshift @INC, $incDir;\n", ""),
    ("exiftool", "$Image::ExifTool::exeDir = $exeDir;", "$Image::ExifTool::exeDir = '/dnr:';"),
    ("lib/Image/ExifTool/Geolocation.pm", '    open DATFILE, "< $datfile" or',
     "    my $dnr = DNR::file('Image/ExifTool/Geolocation.dat');\n    open DATFILE, '<', \\$dnr or"),
]


def errno_of(cc, text):
    """Errno.pm with the numbers of another system"""
    c = WORK / "errno.c"
    c.write_text("#include <errno.h>\n")
    found = re.findall(r"(?m)^#define (E[A-Z0-9]+) (\d+)$", run([cc, "-E", "-dM", c]))
    text, n = re.subn(r"(?s)(%err = \(\n).*?\n(\s*\);)", lambda m: m[1] + "".join(f"\t{k} => {v},\n" for k, v in sorted(found)) + m[2], text, count=1)
    text, k = re.subn(r'(?s)"\$Config\{\'archname\'\}-\$Config\{\'osvers\'\}" eq\n.*?;\n', "", text)
    if not n or not k or len(found) < 30:
        sys.exit("Errno.pm changed")
    return text


def build_exiftool(name, t, zigexe):
    """What is linked into dn for ExifTool, its files for memory, and the terms"""
    exif = unpack(f"Image-ExifTool-{EXIF}.tar.gz", WORK / "exiftool")
    win = "windows" in t.zig
    host = build_perl("linux-x86_64" if win else name, TARGETS["linux-x86_64"] if win else t, zigexe)
    lib = fresh(WORK / f"exiftool-{name}")
    copy_perl_lib(host, lib)
    if win:
        perl, mine = build_windows_perl(name, t, zigexe, host)
        libs = [mine, perl / "libperl.a"]
        more = {f: perl / f"lib/{f}" for f in ("Config.pm", "Config_heavy.pl")}
        more.update({"Win32.pm": perl / "cpan/Win32/Win32.pm", "Win32API/File.pm": perl / "cpan/Win32API-File/File.pm",
                     "Win32API/File/cFile.pc": perl / "cpan/Win32API-File/cFile.pc", "Win32/API.pm": HERE / "perl/API.pm"})
        for f, src in more.items():
            (lib / f).parent.mkdir(exist_ok=True)
            (lib / f).write_bytes(re.sub(rb"(?m)^__END__\n(?s:.*)", b"", src.read_bytes()) if f != "Config_heavy.pl" else src.read_bytes())
        (lib / "Errno.pm").write_text(errno_of(WORK / f"bin-{name}/cc", (lib / "Errno.pm").read_text()))
    else:
        libs = [host / "libperl.a", *sorted((host / "lib/auto").rglob("*.a"))]
        c, o = host / "dnr_perlmain.c", host / "dnr_perlmain.o"
        c.write_text(perl_main(host))
        flags = re.search(r"(?m)^ccflags='([^']*)'", (host / "config.sh").read_text())[1].split()
        run([WORK / f"bin-{name}/cc", "-c", *flags, "-O2", "-fno-strict-aliasing", "-w", "-I", host, c, "-o", o])
        libs.insert(0, static_lib(WORK / f"bin-{name}/cc", zigexe, host / "libdnrperl.a", [], [], [o]))
    files = {"exiftool": (exif / "exiftool").read_bytes()}
    files.update({f.relative_to(exif).as_posix(): f.read_bytes() for f in sorted((exif / "lib").rglob("*"))
                  if f.is_file() and f.suffix != ".pod" and f.name != "README"})
    files.update({"perllib/" + f.relative_to(lib).as_posix(): f.read_bytes() for f in sorted(lib.rglob("*")) if f.is_file()})
    for f, old, new in EXIF_CHANGES:
        if files[f].count(old.encode()) != 1:
            sys.exit(f"ExifTool changed: {old}")
        files[f] = files[f].replace(old.encode(), new.encode())
    data = b""
    for f, text in files.items():
        small = zlib.compress(text, 9)
        data += struct.pack("<H", len(f)) + f.encode() + struct.pack("<II", len(text), len(small)) + small
    print(f"ExifTool: {len(files)} files, {sum(map(len, files.values())):,} bytes, {len(data):,} compressed", flush=True)
    return libs, data, [(f"ExifTool {EXIF}, by Phil Harvey, under the same terms as Perl", "https://exiftool.org", []),
                        (f"Perl {PERL}", "https://www.cpan.org/src/5.0/", [host / "Artistic", host / "Copying"])]


# ---- ELinks

ELINKS_THREAD = "start_thread(void (*fn)(void *, int), void *ptr, int l)\n{\n	ELOG\n"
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
    ("src/protocol/map.cpp", '#ifdef HAVE_CONFIG_H\n', '#include <list>\n#include <map>\n#include <string>\n\n#ifdef HAVE_CONFIG_H\n'),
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
    # what dn does for it, see wasm/dnr_wasm.h
    ("meson.build", "compiler.has_header('sys/un.h')", "false"),   # for windows that share one program
    ("meson.build", "compiler.has_header('sys/eventfd.h')", "false"),
    ("src/network/dns.c", "	dnsquery->h = start_thread(async_dns_writer, dnsquery->name,\n"
     "				   strlen(dnsquery->name) + 1);", "	dnsquery->h = dnr_lookup(dnsquery->name);"),
    ("src/network/dns.c", '	if (!force_async && !get_opt_bool("connection.async_dns", NULL)) {', "	if (0) {"),
    ("src/osdep/osdep.c", ELINKS_THREAD + "	int p[2];\n	pid_t pid;\n", ELINKS_THREAD +
     "	/* only for programs: how to run it, the command, and a file to delete */\n"
     "	char *path = (char *)ptr;\n\n"
     "	return dnr_run(path + 1, path[0] == TERM_EXEC_BG, path + strlen(path + 1) + 2);\n}\n\n"
     "#if 0\n	int p[2];\n	pid_t pid;\n"),
    ("src/osdep/osdep.c", "	close(p[1]);\n	return p[0];\n}\n\n#endif\n\n#endif\n",
     "	close(p[1]);\n	return p[0];\n}\n#endif\n\n#endif\n\n#endif\n"),
    ("src/terminal/terminal.c", "#ifndef NO_FORK_ON_EXIT", "#if 0"),
    # WebAssembly calls a function only with the parameters that it has
    ("src/network/connection.c", "int\nregister_check_queue(void)\n",
     "static void\ncheck_queue_later(void *nothing)\n{\n	check_queue();\n}\n\nint\nregister_check_queue(void)\n"),
    ("src/network/connection.c", "register_bottom_half(check_queue, NULL)", "register_bottom_half(check_queue_later, NULL)"),
    # rights and owners of files, which it does not get to see
    ("src/osdep/unix/sysinfo.h", "#define FS_UNIX_RIGHTS\n", ""),
    ("src/osdep/unix/sysinfo.h", "#define FS_UNIX_USERS\n", ""),
    # dn hands over the HTML of a message there, and says what it is
    ("src/mime/mime.c", 'cached->content_type = stracpy("text/plain");', "cached->content_type = stracpy(get_default_mime_type());"),
]


def static_lib(cc, zigexe, lib, sources, flags, objects=()):
    objs, done, what = lib.with_suffix(".o.d"), lib.with_suffix(".complete"), " ".join(map(str, [zigexe, *flags, *sources]))
    if done.exists() and done.read_text() == what and not objects:
        return lib
    fresh(objs)
    with ThreadPoolExecutor() as pool:
        list(pool.map(lambda c: run([cc, "-c", "-O2", *flags, c, "-o", objs / (c.stem + ".o")]), sources))
    lib.unlink(missing_ok=True)
    run([zigexe, "ar", "rcs", lib, *sorted(objs.glob("*.o")), *objects])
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


def build_elinks(zigexe, base):
    """One file for all systems: it is WebAssembly, which dn runs. See tools/bundle/office/src/wasi.rs."""
    src, shim = base / "src", HERE / "elinks/wasm"
    target = "wasm32-wasi -Wno-date-time -D_GNU_SOURCE -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID " \
             f"-D_WASI_EMULATED_PROCESS_CLOCKS -I{shim} -include {shim}/dnr_wasm.h"
    cc = script(WORK / "cc/elinks", ZIG_FOR_MESON % ((zigexe, "cc", target) * 2))
    cxx = script(WORK / "cc/elinks++", ZIG_FOR_MESON % ((zigexe, "c++", target + " -fno-exceptions") * 2))
    ar = script(WORK / "cc/elinks-ar", f'exec "{zigexe}" ar "$@"')
    fresh(base / "build")
    shutil.rmtree(src, ignore_errors=True)
    z = unpack(f"zlib-{ZLIB}.tar.xz", base / "zlib")
    unpack(f"elinks-{ELINKS}.tar.xz", src)

    for f, old, new in ELINKS_CHANGES:
        text = (src / f).read_text("utf-8")
        if text.count(old) != 1:
            sys.exit(f"ELinks changed: {text.count(old)} times in {f}: {old}")
        (src / f).write_text(text.replace(old, new), "utf-8")
    for f in (HERE / "elinks").glob("*.[ch]"):
        shutil.copy2(f, src / ("src/viewer/dump" if "dump" in f.name else "src/network/ssl") / f.name)
    (src / "src/network/ssl/meson.build").write_text("srcs += files('dnr_tls.c')\n")

    libs = [static_lib(cc, zigexe, base / "libdnr.a", [shim / "dnr_wasm.c"], []),
            static_lib(cc, zigexe, base / "libz.a", sorted(z.glob("*.c")), ["-I", z, "-DHAVE_UNISTD_H"])]
    link = [*libs, "-lwasi-emulated-signal", "-lwasi-emulated-getpid", "-lwasi-emulated-process-clocks", "-s",
            "-Wl,-z,stack-size=4194304"]

    def args(a):
        return "[" + ", ".join(f"'{x}'" for x in a) + "]"

    (base / "cross.txt").write_text(f"""[binaries]
c = '{cc}'
cpp = '{cxx}'
ar = '{ar}'
strip = 'true'
[built-in options]
c_args = {args(["-I" + str(z), "-O2"])}
cpp_args = {args(["-O2"])}
c_link_args = {args(link)}
cpp_link_args = {args(link)}
[host_machine]
system = 'linux'
cpu_family = 'wasm32'
cpu = 'wasm32'
endian = 'little'
""")
    run(["meson", "setup", base / "build", src, "--cross-file", base / "cross.txt", "--prefix=/dnr", "--buildtype=plain",
         "--wrap-mode=nodownload", *[f"-D{k}={str(v).lower()}" for k, v in ELINKS_OPTIONS.items()]], log=WORK / "elinks-setup.log")
    run(["ninja", "-k", "0", "-l", os.cpu_count(), "-C", base / "build", "src/elinks"], log=WORK / "elinks.log")
    return base / "build/src/elinks"


# ---- everything together

MIT = """Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""


def crates(src, rust, apache):
    """The licences of the libraries in a Rust program, those with the same text together. Some come without
    a text. Most of those can be had under the Apache licence, and the text of MIT is always the same."""
    tree = run(["cargo", "tree", "--locked", "--no-default-features", "--target", rust,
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
        if not files:
            files = [apache]
            if licence == "MIT":
                authors = tomllib.loads((folder / "Cargo.toml").read_text("utf-8"))["package"]["authors"]
                files = [WORK / "licences" / f"{name}.txt"]
                files[0].parent.mkdir(parents=True, exist_ok=True)
                files[0].write_text("".join(f"Copyright (c) {a}\n" for a in authors) + "\n" + MIT, "utf-8")
            elif "Apache-2.0" not in licence:
                sys.exit(f"{name} has no text of its licence, {licence}")
        # one licence is enough where there is a choice, and Apache is the long one
        short = [f for f in files if "apache" not in f.name.lower()] if " OR " in licence or "/" in licence else files
        texts = tuple(f.read_text("utf-8", "replace").strip() for f in short or files)
        same.setdefault((licence, texts), []).append((f"{name} {version[1:]}", short or files))
    return [(", ".join(n for n, _ in found) + f" ({licence})", "https://crates.io", found[0][1])
            for (licence, _), found in same.items()]


def elinks_file(zigexe):
    """ELinks and its terms. The same for all targets, so it is made once."""
    base = WORK / "elinks-wasm"
    base.mkdir(exist_ok=True)
    how = repr((ELINKS, ZLIB, ELINKS_OPTIONS, ELINKS_CHANGES, inspect.getsource(build_elinks)))
    mine = sorted(f for f in (HERE / "elinks").rglob("*") if f.is_file())
    what = hashlib.sha256(b"".join([how.encode(), *(f.read_bytes() for f in mine)])).hexdigest()
    done, out = base / ".complete", base / "elinks.wasm"
    if not done.exists() or done.read_text() != what:
        shutil.copy2(build_elinks(zigexe, base), out)
        done.write_text(what)
    lib = Path(zigexe).resolve().parent / "lib"
    return out.read_bytes(), [
        (f"ELinks {ELINKS}, changed to run inside dn, which is not a part of it", "https://github.com/rkd77/elinks/releases/tag/"
         f"v{ELINKS}, with the changes in tools/bundle of DNR, https://github.com/DOS-Navigator/DNR", [base / "src/COPYING"]),
        (f"zlib {ZLIB}, part of ELinks", "https://zlib.net", [base / "zlib/LICENSE"]),
        ("The C library of WASI, part of ELinks", "https://github.com/WebAssembly/wasi-libc",
         [f for f in (lib / "libc/wasi/LICENSE", lib / "libc/wasi/LICENSE-MIT") if f.exists()][-1:])]


def build(name):
    t = TARGETS[name]
    z = zig()
    cc = script(WORK / "cc" / name, f'exec "{z}" cc -target {t.zig} "$@"')
    cxx = script(WORK / "cc" / (name + "++"), f'exec "{z}" c++ -target {t.zig} "$@"')
    dst = ROOT / "build/tools" / name
    dst.mkdir(parents=True, exist_ok=True)
    perl, exiftool, exif_terms = build_exiftool(name, t, z)
    elinks, elinks_terms = elinks_file(z)
    rust, crate, oxide = office.build(name, t, z, WORK, checkout, cargo, unpack)
    terms = [(f"office_oxide {office.OXIDE}, under the MIT licence", office.REPO, [oxide / "LICENSE-MIT"]),
             (f"fd {office.FD}, under the MIT licence", office.FD_REPO, [oxide.parent / "fd/LICENSE-MIT"]),
             (f"Himalaya {office.HIMALAYA}, under the MIT licence", office.HIMALAYA_REPO, [oxide.parent / "himalaya/LICENSE-MIT"]),
             *exif_terms, *elinks_terms, ("SQLite, in the public domain", "https://sqlite.org", []),
             *crates(crate, t.rust, oxide.parent / "fd/LICENSE-APACHE"), *grammars.terms(WORK)]
    print(pdf.build(name, t.zig, z, cc, cxx, WORK, dst, checkout, licences, run, [rust, *perl], terms,
                    {"exiftool": exiftool, "elinks": zlib.compress(elinks, 9)}), flush=True)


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
