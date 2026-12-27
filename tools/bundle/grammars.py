"""The languages that the editors of dn know: grammars for Tree-sitter, each a crate that is mostly one big table in C.

All tables together are 45 MB, and 3 MB when they are packed. So the tables are taken out of parser.c here, and
office/src/code.rs unpacks the one that it needs, in memory. office.py calls prepare().
"""
import hashlib
import re
import subprocess
import tomllib
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SITE = "https://static.crates.io/crates/"
# name, version, SHA-256 of the crate
CRATES = """
tree-sitter-asm 0.24.0 743a0377253cd5505841e61ba1093a04b3a949b2b751752ff956040dda14f1bc
tree-sitter-bash 0.25.1 9e5ec769279cc91b561d3df0d8a5deb26b0ad40d183127f409494d6d8fc53062
tree-sitter-batch 0.11.1 46fea9ee100103c3d5fc3c8243da6e8f95163657486040503b8514c9952b79da
tree-sitter-c 0.24.2 a9b2eb57a55fed6b00812912e730b7a275cf4fe98bfd6a5d76263d4438371728
tree-sitter-c-sharp 0.25.1 08c32d24994e063f731000657d74dec6910ee6b1bcffa5db3c8f5deba97e3830
tree-sitter-cmake 0.7.6 4af210143be775f7ceede9e5ff6340d348945b42a2bace67a93cb7808c0083f8
tree-sitter-containerfile 0.9.2 f4811d55a5a2c32bb024b441c32b7417c3ec1af1a080a25fa20d321627b65a2b
tree-sitter-cpp 0.23.4 df2196ea9d47b4ab4a31b9297eaa5a5d19a0b121dceb9f118f6790ad0ab94743
tree-sitter-css 0.25.0 a5cbc5e18f29a2c6d6435891f42569525cf95435a3e01c2f1947abcde178686f
tree-sitter-dart 0.3.0 973ff905142c61200ef0bf5e226f03a5f20a9a7d3a0ae2c4c86cdb42f98b63eb
tree-sitter-diff 0.1.0 dfe1e5ca280a65dfe5ba4205c1bcc84edf486464fed315db53dee6da9a335889
tree-sitter-elisp 1.7.2 6b8b82ab7474028f20d2119285566f219209ebdbeec767fa28025b70f94f8cf3
tree-sitter-go 0.25.0 c8560a4d2f835cc0d4d2c2e03cbd0dde2f6114b43bc491164238d333e28b16ea
tree-sitter-html 0.23.2 261b708e5d92061ede329babaaa427b819329a9d427a1d710abb0f67bbef63ee
tree-sitter-ini 1.4.0 387f79682cd53b7c0a5777c96e601a02b9965a787984ef86dbb8952bdab2d62f
tree-sitter-java 0.23.5 0aa6cbcdc8c679b214e616fd3300da67da0e492e066df01bcf5a5921a71e90d6
tree-sitter-javascript 0.25.0 68204f2abc0627a90bdf06e605f5c470aa26fdcb2081ea553a04bdad756693f5
tree-sitter-json 0.24.8 4d727acca406c0020cffc6cf35516764f36c8e3dc4408e5ebe2cb35a947ec471
tree-sitter-kotlin-ng 1.1.0 e800ebbda938acfbf224f4d2c34947a31994b1295ee6e819b65226c7b51b4450
tree-sitter-lua 0.5.0 8daaf5f4235188a58603c39760d5fa5d4b920d36a299c934adddae757f32a10c
tree-sitter-make 1.1.1 c5998dc7cbcbdab19fae8aefef982bf2d6544513d8d2e69cc44aec4c63810104
tree-sitter-md 0.5.4 8ed661bfe3c264961425f77cd89ad2998bf5d629e71ce8bab1e5d7e940d6246e
tree-sitter-nix 0.3.0 4952a9733f3a98f6683a0ccd1035d84ab7a52f7e84eeed58548d86765ad92de3
tree-sitter-pascal 0.10.2 adb51e9a57493fd237e4517566749f7f7453349261a72a427e5f11d3b34b72a8
tree-sitter-php 0.26.0 1fe289445372ee2671ec665866ea497f0677826bc1ab3221923d45a44c6b79b5
tree-sitter-powershell 0.26.6 fa49d15e5b291030a548447445e0547992eff1438e7cd9133bfec99a9ba962a9
tree-sitter-python 0.25.0 6bf85fd39652e740bf60f46f4cda9492c3a9ad75880575bf14960f775cb74a1c
tree-sitter-r 1.3.0 ffc9954ec870dcad6cffdd302b405306c68cf031ed79a78cd9746f6740d9fe20
tree-sitter-ruby 0.23.1 be0484ea4ef6bb9c575b4fdabde7e31340a8d2dbc7d52b321ac83da703249f95
tree-sitter-rust 0.24.2 439e577dbe07423ec2582ac62c7531120dbfccfa6e5f92406f93dd271a120e45
tree-sitter-sequel 0.3.13 711e236e1ae0708f911d8413c3b5656f522416cba683ea91589aebc49eda1b5a
tree-sitter-swift 0.7.4 2688c06564afa397313e0db17d140a73e2c6a47f3884794614246167c9dd5dfd
tree-sitter-toml-ng 0.7.0 e9adc2c898ae49730e857d75be403da3f92bb81d8e37a2f918a08dd10de5ebb1
tree-sitter-typescript 0.23.2 6c5f76ed8d947a75cc446d5fccd8b602ebf0cde64ccf2ffa434d873d7a575eff
tree-sitter-xml 0.7.0 e670041f591d994f54d597ddcd8f4ebc930e282c4c76a42268743b71f0c8b6b3
tree-sitter-yaml 0.7.2 53c223db85f05e34794f065454843b0668ebc15d240ada63e2b5939f43ce7c97
tree-sitter-zig 1.1.2 ab11fc124851b0db4dd5e55983bbd9631192e93238389dcd44521715e5d53e28
"""
LIST = [line.split() for line in CRATES.split("\n") if line.strip()]
FILES = {f"{n}-{v}.crate": (f"{SITE}{n}/", sha) for n, v, sha in LIST}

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

SMALL = 100_000     # tables below this stay as they are
TABLES = [r"static const uint16_t ts_parse_table\[LARGE_STATE_COUNT\]\[SYMBOL_COUNT\] = \{\n.*?\n\};\n",
          r"static const uint16_t ts_small_parse_table\[\] = \{\n.*?\n\};\n"]
# what is compiled and run here writes both tables
WRITER = """
#include <stdio.h>
int main(void) {
  unsigned long n[2] = {sizeof(ts_parse_table), sizeof(ts_small_parse_table)};
  printf("%lu %lu\\n", n[0], n[1]);
  fwrite(ts_parse_table, 1, n[0], stdout);
  fwrite(ts_small_parse_table, 1, n[1], stdout);
  return 0;
}
"""


def shrink(parser, zigexe):
    """Takes the tables out of one parser.c. Returns the name of its language when it did."""
    text = parser.read_text("utf-8")
    found = [re.search(t, text, re.S) for t in TABLES]
    if parser.stat().st_size < SMALL * 4 or None in found:
        return None
    name = re.search(r"\n(?:TS_PUBLIC|extern) const TSLanguage \*tree_sitter_(\w+)\(void\) \{", text).group(1)
    source, program = parser.with_name("tables.c"), parser.with_name("tables.exe")
    source.write_text(text[:found[1].end()] + WRITER, "utf-8")
    subprocess.run([zigexe, "cc", "-O0", "-w", "-I", parser.parent, "-o", program, source], check=True)
    head, _, data = subprocess.run([program], check=True, capture_output=True).stdout.partition(b"\n")
    big, small = map(int, head.split())
    assert len(data) == big + small, parser
    source.unlink()
    program.unlink()
    parser.with_name("tables.z").write_bytes(zlib.compress(data, 9))
    text = text.replace(found[0].group(), "static uint16_t ts_parse_table[LARGE_STATE_COUNT][SYMBOL_COUNT];\n")
    text = text.replace(found[1].group(), f"static uint16_t ts_small_parse_table[{small // 2}];\n")
    text += f"""
// dn fills them before it asks for the language
void *tree_sitter_{name}_table(int small, size_t *size) {{
  *size = small ? sizeof(ts_small_parse_table) : sizeof(ts_parse_table);
  return small ? (void *)ts_small_parse_table : (void *)ts_parse_table;
}}
"""
    parser.write_text(text, "utf-8")
    return name


def prepare(work, unpack, zigexe):
    """The grammars in work/grammars, and tables.rs for office/src"""
    top = work / "grammars"
    top.mkdir(parents=True, exist_ok=True)
    done = top / "done"
    key = CRATES + hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    if not done.exists() or done.read_text() != key:
        done.unlink(missing_ok=True)
        for name, version, _ in LIST:
            (top / name / ".unpacked").unlink(missing_ok=True)
            unpack(f"{name}-{version}.crate", top / name)
        parsers = sorted(top.glob("*/**/parser.c"))
        with ThreadPoolExecutor() as pool:
            names = list(pool.map(lambda p: shrink(p, zigexe), parsers))
        lines = [(n, p.with_name("tables.z").relative_to(top).as_posix()) for n, p in zip(names, parsers) if n]
        text = "// Written by grammars.py\n\nuse crate::code::Table;\n\nunsafe extern \"C\" {\n"
        text += "".join(f"    fn tree_sitter_{n}_table(small: i32, size: *mut usize) -> *mut u8;\n" for n, _ in lines)
        text += "}\n\npub static TABLES: &[(&str, Table, &[u8])] = &[\n"
        text += "".join(f'    ("{n}", tree_sitter_{n}_table, include_bytes!("../../../grammars/{p}")),\n' for n, p in lines) + "];\n"
        (top / "tables.rs").write_text(text, "utf-8")
        done.write_text(key)
    return top


def terms(work):
    """The licences, those with the same words together"""
    same = {}
    for name, version, _ in LIST:
        where = work / "grammars" / name
        files = sorted(f for f in where.iterdir() if f.name.lower().startswith(("licen", "copying")))
        if not files:   # half of them only say which one it is
            about = tomllib.loads((where / "Cargo.toml").read_text("utf-8"))["package"]
            assert about["license"] == "MIT", name
            by = ", ".join(re.sub(r" *<.*?>", "", a) for a in about.get("authors", [])) or "the authors of " + name
            files = [where / "LICENSE"]
            files[0].write_text(f"The MIT License (MIT)\n\nCopyright (c) {by}\n\n{MIT}", "utf-8")
        same.setdefault(tuple(f.read_text("utf-8", "replace").strip() for f in files), []).append((f"{name} {version}", files))
    return [(", ".join(n for n, _ in found), "https://crates.io", found[0][1]) for found in same.values()]