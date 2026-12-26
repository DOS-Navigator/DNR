"""Small Word, Excel and PowerPoint files for the tests, new and old formats, written here so that no other
program is needed. They hold only what a reader has to have."""
import io
import struct
import zipfile
from xml.sax.saxutils import escape

HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PACKAGE = "http://schemas.openxmlformats.org/package/2006/"
TYPES = "application/vnd.openxmlformats-officedocument."
MONTHS = "January February March April May June July August September October November December".split()


def package(kind, main, parts):
    """parts: {name: (content type or None, content, {id: (type, target[, external])})}"""
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", HEAD + f'<Types xmlns="{PACKAGE}content-types">'
                   '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                   '<Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>'
                   + "".join(f'<Override PartName="/{n}" ContentType="{TYPES}{p[0]}+xml"/>' for n, p in parts.items() if p[0]) + "</Types>")
        z.writestr("_rels/.rels", HEAD + f'<Relationships xmlns="{PACKAGE}relationships"><Relationship Id="rId1" '
                   f'Type="{OFFICE}/officeDocument" Target="{main}"/></Relationships>')
        for name, (_, content, links) in parts.items():
            z.writestr(name, content if isinstance(content, bytes) else HEAD + content)
            if links:
                folder, _, last = name.rpartition("/")
                z.writestr(f"{folder}/_rels/{last}.rels", HEAD + f'<Relationships xmlns="{PACKAGE}relationships">' + "".join(
                    f'<Relationship Id="{i}" Type="{OFFICE}/{x[0]}" Target="{escape(x[1])}"' + (' TargetMode="External"/>' if x[2:] else "/>")
                    for i, x in links.items()) + "</Relationships>")
    return out.getvalue()


# ---- Word

def run(text, props=""):
    return f'<w:r>{props and f"<w:rPr>{props}</w:rPr>"}<w:t xml:space="preserve">{escape(text)}</w:t></w:r>'


def para(content, props=""):
    return f'<w:p>{props and f"<w:pPr>{props}</w:pPr>"}{content if content.startswith("<") else run(content)}</w:p>'


def docx(picture):
    """Two pages: headings, bold, a list, a link, a table with the months, and a picture."""
    ns = (f'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="{OFFICE}" '
          'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"')
    item = '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>'

    def row(*cells):
        return "<w:tr>" + "".join(f'<w:tc><w:tcPr><w:tcW w:w="2400" w:type="dxa"/></w:tcPr>{para(c)}</w:tc>' for c in cells) + "</w:tr>"

    body = (para("Harbour report", '<w:pStyle w:val="Heading1"/>')
            + para(run("This year the harbour handled more ") + run("container ships", "<w:b/>") + run(" than ever."))
            + para("Containers", item) + para("Bulk cargo", item)
            + para('<w:hyperlink r:id="rId3">' + run("The harbour on the web") + "</w:hyperlink>")
            + "<w:tbl><w:tblPr/>" + row("Month", "Ships") + "".join(row(m, str(100 + 7 * i)) for i, m in enumerate(MONTHS)) + "</w:tbl>"
            + para('<w:r><w:br w:type="page"/></w:r>') + para("Pictures", '<w:pStyle w:val="Heading1"/>')
            + para('<w:r><w:drawing><wp:inline><wp:extent cx="1800000" cy="900000"/><wp:docPr id="1" name="lights" descr="The new lights"/>'
                   '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr>'
                   '<pic:cNvPr id="1" name="lights"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId4"/></pic:blipFill>'
                   '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1800000" cy="900000"/></a:xfrm></pic:spPr></pic:pic>'
                   '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r>')
            + para("The Ålesund lights, Привет"))
    return package("word", "word/document.xml", {
        "word/document.xml": ("wordprocessingml.document.main", f'<w:document {ns}><w:body>{body}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
                              '<w:pgMar w:top="1417" w:right="1417" w:bottom="1417" w:left="1417"/></w:sectPr></w:body></w:document>',
                              {"rId1": ("styles", "styles.xml"), "rId2": ("numbering", "numbering.xml"),
                               "rId3": ("hyperlink", "https://harbour.example/", True), "rId4": ("image", "media/image1.png")}),
        "word/styles.xml": ("wordprocessingml.styles", f'<w:styles {ns}><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>'
                            '<w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="36"/></w:rPr></w:style></w:styles>', None),
        "word/numbering.xml": ("wordprocessingml.numbering", f'<w:numbering {ns}><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="1"/>'
                               '<w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/>'
                               '</w:num></w:numbering>', None),
        "word/media/image1.png": (None, picture, None)})


# ---- Excel

def xlsx():
    """Traffic: a heading, twelve months, a sum, a note and a link. Long: 500 rows. Hidden: not among the tabs."""
    ns = f'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="{OFFICE}"'

    def words(at, s, style=0):
        return f'<c r="{at}" s="{style}" t="inlineStr"><is><t>{escape(s)}</t></is></c>'

    def num(at, v, style=0, formula=""):
        return f'<c r="{at}" s="{style}">{formula and f"<f>{escape(formula)}</f>"}<v>{v}</v></c>'

    def sheet(rows, rest=""):
        return ("spreadsheetml.worksheet", f"<worksheet {ns}><sheetData>"
                + "".join(f'<row r="{i + 1}">{r}</row>' for i, r in enumerate(rows)) + f"</sheetData>{rest}</worksheet>")

    rows = [words("A1", "Month", 1) + words("B1", "Ships", 1) + words("C1", "Tonnes", 1) + words("D1", "Share", 1) + words("E1", "Date", 1)]
    for i, m in enumerate(MONTHS):
        r = i + 2
        rows.append(words(f"A{r}", m) + num(f"B{r}", 100 + 7 * i) + num(f"C{r}", 54000.5 + 1300 * i, 2) + num(f"D{r}", 0.071 + i / 100, 3) + num(f"E{r}", 46025 + 31 * i, 4))
    rows.append(words("A14", "Total", 1) + num("B14", sum(100 + 7 * i for i in range(12)), 1, "SUM(B2:B13)"))
    rows.append(words("A15", "All about the harbour, in more words than fit into a cell"))
    ends = '<mergeCells count="1"><mergeCell ref="A15:D15"/></mergeCells><hyperlinks><hyperlink ref="A2" r:id="rId1"/></hyperlinks>'
    fmt = '<numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy\\-mm\\-dd"/></numFmts>'
    fonts = '<fonts count="2"><font><sz val="11"/></font><font><b/><sz val="11"/></font></fonts>'
    xfs = "".join(f'<xf numFmtId="{n}" fontId="{f}" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>'
                  for n, f in ((0, 0), (0, 1), (4, 0), (10, 0), (164, 0)))
    return package("xl", "xl/workbook.xml", {
        "xl/workbook.xml": ("spreadsheetml.sheet.main", f'<workbook {ns}><sheets><sheet name="Traffic" sheetId="1" r:id="rId1"/>'
                            '<sheet name="Hidden" sheetId="2" state="hidden" r:id="rId2"/><sheet name="Long" sheetId="3" r:id="rId3"/></sheets></workbook>',
                            {**{f"rId{i}": ("worksheet", f"worksheets/sheet{i}.xml") for i in (1, 2, 3)}, "rId4": ("styles", "styles.xml")}),
        "xl/styles.xml": ("spreadsheetml.styles", f'<styleSheet {ns}>{fmt}{fonts}<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
                          f'<borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
                          f'<cellXfs count="5">{xfs}</cellXfs></styleSheet>', None),
        "xl/worksheets/sheet1.xml": (*sheet(rows, ends), {"rId1": ("hyperlink", "https://harbour.example/", True), "rId2": ("comments", "../comments1.xml")}),
        "xl/worksheets/sheet2.xml": (*sheet([words("A1", "secret")]), None),
        "xl/worksheets/sheet3.xml": (*sheet([words("A1", "Number", 1) + words("B1", "Square", 1)] + [num(f"A{i + 1}", i) + num(f"B{i + 1}", i * i) for i in range(1, 500)]), None),
        "xl/comments1.xml": ("spreadsheetml.comments", f'<comments {ns}><authors><author>Harbour</author></authors><commentList><comment ref="B3" authorId="0">'
                             "<text><r><t>Two were late</t></r></text></comment></commentList></comments>", None)})


# ---- PowerPoint

def pptx():
    """Two slides, the second with a list, a table and notes."""
    ns = (f'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="{OFFICE}" '
          'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"')

    def shape(n, kind, x, y, w, h, *lines):
        return (f'<p:sp><p:nvSpPr><p:cNvPr id="{n}" name="s{n}"/><p:cNvSpPr/><p:nvPr><p:ph type="{kind}"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm>'
                f'<a:off x="{x}" y="{y}"/><a:ext cx="{w}" cy="{h}"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/>'
                + "".join(f"<a:p><a:r><a:t>{escape(t)}</a:t></a:r></a:p>" for t in lines) + "</p:txBody></p:sp>")

    def tree(kind, *shapes):
        return (f'<p:{kind} {ns}><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
                + "".join(shapes) + f"</p:spTree></p:cSld></p:{kind}>")

    grid = ('<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="9" name="t"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="900000" y="4200000"/>'
            '<a:ext cx="6000000" cy="800000"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr/>'
            '<a:tblGrid><a:gridCol w="3000000"/><a:gridCol w="3000000"/></a:tblGrid>'
            + "".join('<a:tr h="400000">' + "".join(f"<a:tc><a:txBody><a:bodyPr/><a:p><a:r><a:t>{c}</a:t></a:r></a:p></a:txBody></a:tc>" for c in r) + "</a:tr>"
                      for r in (("Quay", "Cranes"), ("North", "4"))) + "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>")
    return package("ppt", "ppt/presentation.xml", {
        "ppt/presentation.xml": ("presentationml.presentation.main", f'<p:presentation {ns}><p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/>'
                                 '</p:sldIdLst><p:sldSz cx="9144000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>',
                                 {"rId1": ("slide", "slides/slide1.xml"), "rId2": ("slide", "slides/slide2.xml")}),
        "ppt/slides/slide1.xml": ("presentationml.slide", tree("sld", shape(2, "ctrTitle", 700000, 2100000, 7700000, 1400000, "Harbour plans"),
                                                               shape(3, "subTitle", 1300000, 3800000, 6400000, 1700000, "Port office")), None),
        "ppt/slides/slide2.xml": ("presentationml.slide", tree("sld", shape(2, "title", 450000, 270000, 8200000, 1100000, "What we want"),
                                                               shape(3, "body", 450000, 1600000, 8200000, 2400000, "A deeper channel", "Two cranes"), grid),
                                  {"rId1": ("notesSlide", "../notesSlides/notesSlide1.xml")}),
        "ppt/notesSlides/notesSlide1.xml": ("presentationml.notesSlide", tree("notes", shape(2, "body", 0, 0, 9, 9, "Mention the budget")),
                                            {"rId1": ("slide", "../slides/slide2.xml")})})


# ---- The old formats: streams in a compound file

def compound(streams):
    """Streams of 4096 bytes and more live in sectors of 512 bytes, so every stream is filled up to that."""
    END, FREE = 0xFFFFFFFE, 0xFFFFFFFF
    data, fat, entries = b"", [], []
    for name, s in streams.items():
        s = s.ljust(4096, b"\0")
        size, s = len(s), s + bytes(-len(s) % 512)
        first, n = len(fat), len(s) // 512
        fat += [*range(first + 1, first + n), END]
        data += s
        entries.append((name, 2, first, size))
    entries.sort(key=lambda e: (len(e[0]), e[0].upper()))

    def entry(name, kind, first, size, right=FREE, child=FREE):
        n = name.encode("utf-16-le")
        return struct.pack("<64sHBBIII16sIQQIQ", n, len(n) + 2, kind, 1, FREE, right, child, bytes(16), 0, 0, 0, first, size)

    folder = entry("Root Entry", 5, END, 0, child=1)
    for i, e in enumerate(entries):
        folder += entry(*e, right=i + 2 if i + 1 < len(entries) else FREE)
    while len(folder) % 512:
        folder += struct.pack("<64sHBBIII16sIQQIQ", b"", 0, 0, 0, FREE, FREE, FREE, bytes(16), 0, 0, 0, 0, 0)
    at, n = len(fat), len(folder) // 512
    fat += [*range(at + 1, at + n), END]
    tables = 1
    while (len(fat) + tables) > tables * 128:
        tables += 1
    first = len(fat)
    fat += [0xFFFFFFFD] * tables
    fat += [FREE] * (tables * 128 - len(fat))
    head = struct.pack("<8s16sHHHHH6sIIIIIIIII", bytes.fromhex("D0CF11E0A1B11AE1"), bytes(16), 0x3E, 3, 0xFFFE, 9, 6, bytes(6), 0, tables, at, 0, 4096, END, 0, END, 0)
    head += struct.pack("<109I", *range(first, first + tables), *[FREE] * (109 - tables))
    return head + data + folder + struct.pack(f"<{len(fat)}I", *fat)


def doc(paragraphs):
    text = "".join(p + "\r" for p in paragraphs).encode("cp1252")
    pieces = struct.pack("<II", 0, len(text)) + struct.pack("<HIH", 0, 2048 * 2 | 0x40000000, 0)
    clx = b"\x02" + struct.pack("<I", len(pieces)) + pieces
    fib = bytearray(2048)
    struct.pack_into("<HHHHHH", fib, 0, 0xA5EC, 0xC1, 0, 0x409, 0, 0x1200)
    struct.pack_into("<HI", fib, 12, 0xBF, 0)
    struct.pack_into("<II", fib, 24, 2048, 2048 + len(text))
    struct.pack_into("<H", fib, 32, 14)
    struct.pack_into("<H", fib, 62, 22)
    struct.pack_into("<I", fib, 64, 2048 + len(text))
    struct.pack_into("<I", fib, 76, len(text))
    struct.pack_into("<H", fib, 152, 93)
    struct.pack_into("<II", fib, 418, 0, len(clx))
    return compound({"WordDocument": bytes(fib) + text, "1Table": clx})


def xls(sheets):
    """sheets: {name: rows of words and numbers}"""
    def record(kind, data):
        return struct.pack("<HH", kind, len(data)) + data

    def bof(kind):
        return record(0x809, struct.pack("<HHHHII", 0x600, kind, 0x0DBB, 1996, 0, 6))

    def short(s, size):
        return struct.pack(size, len(s)) + b"\0" + s.encode("latin-1")

    parts = []
    for rows in sheets.values():
        p = bof(0x10)
        for r, row in enumerate(rows):
            for c, v in enumerate(row):
                at = struct.pack("<HHH", r, c, 0)
                p += record(0x204, at + short(v, "<H")) if isinstance(v, str) else record(0x203, at + struct.pack("<d", v))
        parts.append(p + record(10, b""))
    names = [record(0x85, bytes(6) + short(n, "<B")) for n in sheets]
    at = len(bof(5)) + sum(map(len, names)) + 4
    out = bof(5)
    for n, name in enumerate(sheets):
        out += record(0x85, struct.pack("<IBB", at, 0, 0) + short(name, "<B"))
        at += len(parts[n])
    return compound({"Workbook": out + record(10, b"") + b"".join(parts)})


def ppt(slides):
    """slides: (title, body)"""
    def record(kind, data, version=0, instance=0):
        return struct.pack("<HHI", version | instance << 4, kind, len(data)) + data

    def text(kind, s):
        return record(0xF9F, struct.pack("<I", kind)) + record(0xFA8, s.encode("latin-1"))

    size = struct.pack("<iiiiiiIIHHBBBB", 5760, 4320, 4320, 5760, 1, 2, 0, 0, 1, 0, 0, 0, 0, 1)
    items = b"".join(record(0x3F3, struct.pack("<IIiII", 2 + i, 0, 2, 256 + i, 0)) + text(0, t) + text(1, b) for i, (t, b) in enumerate(slides))
    data, where = b"", []
    for part in [record(0x3E8, record(0x3E9, size, 1) + record(0xFF0, items, 15) + record(0x3EA, b""), 15)] + [
            record(0x3EE, record(0x3EF, struct.pack("<I8sIIHH", 0, b"\1\2", 0, 0, 7, 0), 2), 15) for _ in slides]:
        where.append(len(data))
        data += part
    persist = len(data)
    data += record(0x1772, struct.pack(f"<I{len(where)}I", len(where) << 20 | 1, *where))
    edit = len(data)
    data += record(0xFF5, struct.pack("<IHBBIIIIHH", 256, 0, 0, 3, 0, persist, 1, len(where) + 1, 1, 0))
    user = record(0xFF6, struct.pack("<IIIHHBBH", 20, 0xE391C05F, edit, 4, 0x3F4, 3, 0, 0) + b"Port" + struct.pack("<I", 8))
    return compound({"Current User": user, "PowerPoint Document": data})
