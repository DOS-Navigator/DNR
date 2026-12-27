"""The engine of dn: PDFium, the library of office.py, Perl for ExifTool and pdfium/dnrpdf.cc in one library, libdnrpdf.a,
that Free Pascal links into dn. It holds all that is needed, also the C and C++ libraries of Zig.

build.py calls build(). PDFium is compiled without Google's build system: these are the lists
of its BUILD.gn files, for drawing with AGG and FreeType, without JavaScript and XFA forms.
"""
import hashlib
import os
import shutil
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import coff

HERE = Path(__file__).resolve().parent
RELEASE = "8230"  # branch chromium/8230
GOOGLE = "https://chromium.googlesource.com/"
# folder: (repository, commit), the commits are those in the DEPS file of the release
SOURCES = {
    "": ("https://pdfium.googlesource.com/pdfium", "2be387ab2df44893ceeafda0a692c20c48bad941"),
    "third_party/abseil-cpp": (GOOGLE + "chromium/src/third_party/abseil-cpp.git", "2ff965e713ee3f268495ae3f07e45611837d4810"),
    "third_party/dragonbox/src": (GOOGLE + "external/github.com/jk-jeon/dragonbox.git", "beeeef91cf6fef89a4d4ba5e95d47ca64ccb3a44"),
    "third_party/fast_float/src": (GOOGLE + "external/github.com/fastfloat/fast_float.git", "dd25733fc73159330a883da357632ca517e17703"),
    "third_party/freetype/src": (GOOGLE + "chromium/src/third_party/freetype2.git", "28c9638df3886c45ef9ff59c2d2179d627c0301d"),
    "third_party/highway/src": (GOOGLE + "external/github.com/google/highway.git", "2607d3b5b0113992fe84d3848859eae13b3b52c1"),
    "third_party/icu": (GOOGLE + "chromium/deps/icu.git", "d3c612f4414600bd06a68db89944df130b5bc248"),
    "third_party/libjpeg_turbo": (GOOGLE + "chromium/deps/libjpeg_turbo.git", "640f254ad0fa03f6b1f29f89b7dd9366f2f6e533"),
    "third_party/zlib": (GOOGLE + "chromium/src/third_party/zlib.git", "02826dbec8efeccfcd8960142c75fd704f0ddd03"),
}
SPARSE = {"third_party/icu": ["/LICENSE", "/source/common/"]}   # the rest of ICU is big, and not needed

# (file, what is there, what takes its place): this release does not compile for Windows without these
CHANGES = [("core/fxge/win32/cgdi_display_driver.h", "\nstruct FXDIB_ResampleOptions;\n", "\n#include \"core/fxge/dib/fx_dib.h\"\n"),
           ("core/fxge/win32/cfx_psrenderer.h", "\nnamespace fxge {\nstruct FXDIB_ResampleOptions;\n}\n", "\n#include \"core/fxge/dib/fx_dib.h\"\n")]

FREETYPE = """base/ftbase base/ftbitmap base/ftdebug base/ftfstype base/ftglyph base/ftinit base/ftmm base/ftsystem cff/cff
cid/type1cid psaux/psaux pshinter/pshinter psnames/psmodule raster/raster sfnt/sfnt smooth/smooth truetype/truetype type1/type1""".split()
# Character properties and text direction, whose tables are compiled in
ICU = """uchar ubidi ubidiln ubidiwrt ubidi_props utrie2 ucase uinvchar cmemory cstring utf_impl udataswp utrace ustring uobject umutex
uarrsort ucptrie""".split()
# JPEG with 8, 12 and 16 bits comes from the same files, compiled again
JPEG16 = "jcapistd jccolor jcdiffct jclossls jcmainct jcprepct jcsample jdapistd jdcolor jddiffct jdlossls jdmainct jdpostct jdsample jutils".split()
JPEG12 = JPEG16 + "jccoefct jcdctmgr jdcoefct jddctmgr jdmerge jfdctfst jfdctint jidctflt jidctfst jidctint jidctred jquant1 jquant2".split()
JPEG = JPEG12 + """jcapimin jchuff jcicc jcinit jclhuff jcmarker jcmaster jcomapi jcparam jcphuff jctrans jdapimin jdatadst jdatasrc jdhuff jdicc
jdinput jdlhuff jdmarker jdmaster jdphuff jdtrans jerror jfdctflt jmemmgr jmemnobs jpeg_nbits""".split()
ZLIB = "adler32 compress crc32 deflate inffast inflate inftrees trees uncompr zutil cpu_features".split()

INCLUDE = [".", "third_party/abseil-cpp", "third_party/freetype/include", "third_party/freetype/src/include", "third_party/icu/source/common",
           "third_party/highway/src", "third_party/dragonbox/src/include", "third_party/fast_float/src/include", "third_party/libopenjpeg",
           "third_party/libjpeg_turbo/src", "third_party/zlib", "third_party/lcms/src/include"]
DEFINE = ["NDEBUG", "PDF_USE_AGG", "PDF_ENABLE_FREETYPE", "OPJ_STATIC", "FT2_BUILD_LIBRARY", "HWY_COMPILE_ONLY_STATIC", "HWY_DISABLED_TARGETS=0",
          'FT_CONFIG_MODULES_H="freetype-custom-config/ftmodule.h"', 'FT_CONFIG_OPTIONS_H="freetype-custom-config/ftoption.h"',
          "U_STATIC_IMPLEMENTATION", "U_COMMON_IMPLEMENTATION", "U_USING_ICU_NAMESPACE=0", "U_ENABLE_DYLOAD=0", "U_CHARSET_IS_UTF8=1"]


def sources(src, win):
    """The files of PDFium and its libraries that are compiled, relative to src."""
    def tree(folder, *no):
        for p in sorted((src / folder).rglob("*.c*")):
            r = p.relative_to(src).as_posix()
            if p.suffix in (".cpp", ".cc", ".c") and not any(n in r for n in ("test.", "_test_", "testing", "/test", "xfa", "/skia/", "/android/", "/apple/", *no)):
                yield r

    yield from tree("constants")
    # what is only for XFA forms, brotli and Skia, and what belongs to the other system
    other = ["_posix", "linux/", "mapped_data_bytes"] if win else ["_windows", "/win32/", "/win/", "printer"]
    yield from tree("core", "fxcodec/bmp/", "fxcodec/gif/", "fxcodec/png/", "fxcodec/tiff/", "fxcodec/brotli/", "progressive_decoder",
                    "cfx_codec_memory", "codec_memory_sk", "fxcodec/jpeg/libjpeg_jpeg", "fxcodec/jpeg/rust", "fx_memory_pa", "cfx_memorystream",
                    "cfx_cttnametable", "cpdf_fontsubsetter", "fx_libyuv", "fxcrt/css/", "fontations", *other)
    yield from tree("fpdfsdk")
    yield from ("fxjs/cjs_event_context_stub.cpp", "fxjs/cjs_runtimestub.cpp", "fxjs/ijs_runtime.cpp")
    yield from tree("third_party/agg23")
    yield from tree("third_party/lcms/src/src")
    yield from tree("third_party/libopenjpeg", "t1_generate_luts")
    yield from (f"third_party/freetype/src/src/{f}.c" for f in FREETYPE)
    yield from (f"third_party/icu/source/common/{f}.cpp" for f in ICU)
    for bits, names in (("", JPEG), ("@12", JPEG12), ("@16", JPEG16)):
        yield from (f"third_party/libjpeg_turbo/src/{f}.c{bits}" for f in names)
    yield from (f"third_party/zlib/{f}.c" for f in ZLIB)
    yield from tree("third_party/abseil-cpp/absl/base", "benchmark")
    yield from (f"third_party/abseil-cpp/absl/{f}.cc" for f in (
        "container/internal/raw_hash_set", "container/internal/hashtablez_sampler_force_weak_definition", "hash/internal/hash",
        "hash/internal/city", "numeric/int128"))


def compile_all(src, objs, cc, cxx, flags, win, run):
    # COMPILER_MSVC is only about how to get aligned memory: the GNU way is not there
    flags = [*flags, *(["-DUNICODE", "-D_UNICODE", "-DNOMINMAX", "-DWIN32_LEAN_AND_MEAN", "-DCOMPILER_MSVC"] if win else []), "-O2", "-g0", "-Wno-everything", "-ffunction-sections",
             "-fdata-sections", "-fno-sanitize=all", "-I", HERE / "pdfium", *(x for i in INCLUDE for x in ("-I", src / i)), *("-D" + d for d in DEFINE)]
    plus = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics", "-DUCHAR_TYPE=char16_t"]

    objs = objs / hashlib.sha256(repr([list(map(str, flags)), plus]).encode()).hexdigest()[:12]
    objs.mkdir(parents=True, exist_ok=True)

    def one(f):
        o = objs / (f.replace(str(HERE), "dnr").replace("/", "_") + ".o")
        if not o.exists() or o.stat().st_mtime < (src / f.partition("@")[0]).stat().st_mtime:
            tmp = o.with_suffix(".tmp")
            f, _, bits = f.partition("@")
            c = f.endswith(".c")
            run([cc if c else cxx, "-c", *flags, *(["-DUCHAR_TYPE=uint16_t"] if c else plus), *(["-DBITS_IN_JSAMPLE=" + bits] if bits else []),
                 # the engine has one thread, and Free Pascal knows nothing of what C calls thread-local
                 *(["-Dthread_local="] if win and "/absl/" in f else []),
                 *(["-Wglobal-constructors", "-Werror"] if f.startswith(str(HERE)) else []), src / f, "-o", tmp])
            tmp.rename(o)
        return o

    with ThreadPoolExecutor(int(os.environ.get("DNR_JOBS", os.cpu_count()))) as pool:
        return list(pool.map(one, dict.fromkeys([*sources(src, win), *map(str, sorted((HERE / "pdfium").glob("*.cc")))])))

# ---- the C and C++ libraries

START = """#include <string>
#include <cmath>
#include <cstdio>
int main(int c, char **v) { std::string s(v[0]); std::puts(s.c_str()); return (int)std::sin((double)c); }
"""


def runtime(work, cxx, flags, run):
    """Zig builds its libraries when it links. With a cache of its own they are easy to find."""
    done = work / ("libraries" + "".join(flags))
    if not done.exists():
        shutil.rmtree(work / "cache", ignore_errors=True)
        (work / "start.cc").write_text(START)
        env = dict(os.environ, ZIG_GLOBAL_CACHE_DIR=str(work / "cache"), ZIG_LOCAL_CACHE_DIR=str(work / "cache"))
        run([cxx, "-s", work / "start.cc", "-o", work / "start.out", *flags], env=env)
        found = [p for p in (work / "cache").rglob("*") if p.suffix in (".a", ".lib") and "ubsan" not in p.name]
        done.write_text("\n".join(map(str, sorted(found))))
    return [Path(p) for p in done.read_text().split("\n")]


# ---- licences

def licence_files(src, zig, target):
    """(what, source, files) of everything that is in the library"""
    lib, third = Path(zig).resolve().parent / "lib", src / "third_party"
    yield f"PDFium {RELEASE}", "https://pdfium.googlesource.com/pdfium", [src / "LICENSE"]
    yield "Abseil", "https://abseil.io", [third / "abseil-cpp/LICENSE"]
    yield "Anti-Grain Geometry 2.3", "https://agg.sourceforge.net", [third / "agg23/copying"]
    yield "Dragonbox, under the Boost licence", "https://github.com/jk-jeon/dragonbox", [third / "dragonbox/src/LICENSE-Boost"]
    yield "fast_float, under the Boost licence", "https://github.com/fastfloat/fast_float", [third / "fast_float/src/LICENSE-BOOST"]
    yield "FreeType, under the FreeType licence", "https://freetype.org", [third / "freetype/FTL.TXT"]
    yield "Highway", "https://github.com/google/highway", [third / "highway/src/LICENSE"]
    yield "ICU", "https://icu.unicode.org", [third / "icu/LICENSE"]
    yield "libjpeg-turbo", "https://libjpeg-turbo.org", [third / "libjpeg_turbo/LICENSE.md", third / "libjpeg_turbo/README.ijg"]
    yield "Little CMS", "https://www.littlecms.com", [third / "lcms/src/LICENSE"]
    yield "OpenJPEG", "https://www.openjpeg.org", [third / "libopenjpeg/src/LICENSE"]
    yield "zlib, as changed by Chromium", "https://zlib.net", [third / "zlib/LICENSE"]
    yield "libc++, libc++abi and compiler-rt of LLVM", "https://llvm.org", [lib / "libcxx/LICENSE.TXT"]
    if "linux" in target:
        yield "musl", "https://musl.libc.org", [lib / "libc/musl/COPYRIGHT"]
    if "windows" in target:
        yield "mingw-w64", "https://www.mingw-w64.org", [lib / "libc/mingw/COPYING"]
    if "freebsd" in target:
        yield "The C library of FreeBSD", "https://www.freebsd.org", [lib / "libc/freebsd/COPYRIGHT"]


LICENCE = """extern "C" const char* dnr_pdf_licence() {
  static const unsigned char text[] = {
#embed "LICENSES.txt"
      , 0};
  return reinterpret_cast<const char*>(text);
}
"""
# What the tools need, which is only opened in memory
DATA = """extern "C" {
extern const unsigned char dnr_%s_data[] = {
#embed "%s.bin"
};
extern const unsigned dnr_%s_size = sizeof(dnr_%s_data);
}
"""


def build(name, zig_target, zig, cc, cxx, work, out, checkout, licences, run, others, terms, data):
    """out/libdnrpdf.a for one platform. others: libraries that go into it, terms: their licences, data: {name: bytes} for the tools"""
    win, linux = "windows" in zig_target, "linux" in zig_target
    src = checkout(*SOURCES[""], work / "pdfium-src")
    for folder, (repo, commit) in SOURCES.items():
        if folder:
            checkout(repo, commit, src / folder, SPARSE.get(folder))
    for f, old, new in CHANGES:
        text = (src / f).read_text("utf-8")
        if old in text:
            (src / f).write_text(text.replace(old, new), "utf-8")
        elif new not in text:
            raise SystemExit(f"PDFium changed: look at {f}")
    here = work / f"pdfium-{name}"
    here.mkdir(parents=True, exist_ok=True)
    objs = compile_all(src, here / "obj", cc, cxx, [], win, run)
    licences(here, *licence_files(src, zig, zig_target), *terms)
    (here / "licence.cc").write_text(LICENCE)
    run([cxx, "-c", "-O2", "-g0", "-std=c++23", "-Wno-everything", here / "licence.cc", "-o", here / "licence.o"])
    objs.append(here / "licence.o")
    for k, b in data.items():
        (here / f"{k}.bin").write_bytes(b)
        (here / f"data_{k}.cc").write_text(DATA % (k, k, k, k))
        run([cxx, "-c", "-O2", "-g0", "-std=c++23", "-Wno-everything", here / f"data_{k}.cc", "-o", here / f"data_{k}.o"])
        objs.append(here / f"data_{k}.o")
    libs = runtime(here, cxx, ["-static"] if linux else [f"-l{x}" for x in "gdi32 ws2_32 ole32 version userenv crypt32 bcrypt".split()] if win else [], run)
    lib = out / "libdnrpdf.a"
    if win:
        # Free Pascal's own linker reads only simple objects
        mine = [p for p in libs if "mingw" in p.name or "zigc" in p.name or "compiler_rt" in p.name or "c++" in p.name or "unwind" in p.name]
        coff.build(lib, [p for p in objs if "dnrpdf" in p.name or "licence" in p.name], objs, others + mine + [p for p in libs if p not in mine],
                   lambda s, o: run([cc, "-c", s, "-o", o]))
        return lib
    # names in an archive can be the same, files in a folder cannot
    all_ = here / "all"
    shutil.rmtree(all_, ignore_errors=True)
    all_.mkdir()
    for p in objs:
        shutil.copy(p, all_ / f"p_{p.name}")
    for k, p in enumerate([*others, *libs]):
        for i, (_, data) in enumerate(coff.members(p.read_bytes())):
            (all_ / f"l{k}_{i}.o").write_bytes(data)
    lib.unlink(missing_ok=True)
    run([zig, "ar", "rcs", lib, *sorted(all_.glob("*.o"))])
    return lib