#!/usr/bin/env python3
"""make_fonts.py -- regenerate the embedded GUI fonts (maintainers only).

The build itself needs ONLY Free Pascal: the subset fonts in RESOURCE/FONTS are
committed. Run this only to change coverage or upstream versions. Needs fontTools.

  python make_fonts.py --inter400 A.woff2 --inter600 B.woff2 --noto C.ttf --mono D.ttf

Every output is renamed ("DNR ...") because the SIL OFL forbids a modified font
from keeping an upstream Reserved Font Name. See RESOURCE/FONTS/README.md.
"""
import argparse, os
from fontTools import subset
from fontTools.ttLib import TTFont, newTable
from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = HERE

def rng(*pairs):
    s = set()
    for a, b in pairs: s.update(range(a, b + 1))
    return s

LATIN = rng((0x20, 0x7E), (0xA0, 0xFF), (0x2010, 0x2027), (0x2030, 0x203A)) | {0x131, 0x152, 0x153, 0x20AC, 0x2122, 0x2212}
WIDE = rng((0x20, 0x7E), (0xA0, 0x24F), (0x2B0, 0x2FF), (0x370, 0x3FF), (0x400, 0x52F), (0x1E00, 0x1EFF),
           (0x2010, 0x2027), (0x2030, 0x205E), (0x2070, 0x209F), (0x20A0, 0x20BF), (0x2100, 0x214F),
           (0x2190, 0x21FF), (0x2200, 0x22FF)) | {0xFFFD}
MONO = rng((0x20, 0x7E), (0xA0, 0x17F), (0x370, 0x3FF), (0x400, 0x45F), (0x490, 0x491), (0x2010, 0x2027),
           (0x2030, 0x203A), (0x2190, 0x2195), (0x2500, 0x25FF), (0x20AC, 0x20AC)) | {0x2116, 0x2122, 0xFFFD}

def pair_kerning(font):
    """Flatten GPOS pair adjustment into {(left, right): xAdvance}, first match wins."""
    if "GPOS" not in font: return {}
    gpos, out = font["GPOS"].table, {}
    want = set()
    for fr in gpos.FeatureList.FeatureRecord:
        if fr.FeatureTag == "kern": want.update(fr.Feature.LookupListIndex)
    for li in sorted(want):
        for st in gpos.LookupList.Lookup[li].SubTable:
            if st.LookupType == 9: st = st.ExtSubTable
            if st.LookupType != 2: continue
            cov = st.Coverage.glyphs
            if st.Format == 1:
                for g, ps in zip(cov, st.PairSet):
                    for r in ps.PairValueRecord:
                        out.setdefault((g, r.SecondGlyph), getattr(r.Value1, "XAdvance", 0) if r.Value1 else 0)
            else:
                c1, c2 = st.ClassDef1.classDefs, st.ClassDef2.classDefs
                for g in cov:
                    rec = st.Class1Record[c1.get(g, 0)].Class2Record
                    for h in font.getGlyphOrder():
                        v = rec[c2.get(h, 0)].Value1
                        out.setdefault((g, h), getattr(v, "XAdvance", 0) if v else 0)
    return out

def build(src, dst, family, style, unicodes, kern_chars=""):
    f = TTFont(src); f.flavor = None
    o = subset.Options()
    o.hinting = False; o.layout_features = ["kern"]; o.name_IDs = [0, 13, 14]; o.notdef_outline = True
    s = subset.Subsetter(o); s.populate(unicodes=unicodes); s.subset(f)
    pairs, cmap = pair_kerning(f), f.getBestCmap()
    keep = {cmap[ord(c)] for c in kern_chars if ord(c) in cmap}
    table = {k: v for k, v in pairs.items() if v and k[0] in keep and k[1] in keep}
    for t in ("GPOS", "GSUB", "GDEF", "STAT", "DSIG", "meta"):
        if t in f: del f[t]
    if table:
        k = newTable("kern"); k.version = 0
        t = KernTable_format_0(); t.coverage = 1; t.apple = False; t.version = 0; t.kernTable = table
        k.kernTables = [t]; f["kern"] = k
    for i, v in ((1, family), (2, style), (4, f"{family} {style}"), (6, f"{family}-{style}".replace(" ", ""))):
        f["name"].setName(v, i, 3, 1, 0x409)
    path = os.path.join(OUT, dst); f.save(path)
    print(f"{dst:18} {os.path.getsize(path):7} B  {len(cmap):5} chars  {len(table):5} kern pairs")

if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ("inter400", "inter600", "noto", "mono"): a.add_argument("--" + n, required=True)
    a = a.parse_args()
    letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.,-_:'/"
    build(a.inter400, "dnr-sans.ttf", "DNR Sans", "Regular", LATIN, letters)
    build(a.inter600, "dnr-sans-semi.ttf", "DNR Sans", "SemiBold", LATIN, letters)
    build(a.noto, "dnr-fallback.ttf", "DNR Fallback", "Regular", WIDE)
    build(a.mono, "dnr-mono.ttf", "DNR Mono", "Regular", MONO)
