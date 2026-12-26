"""Small PDF documents for the tests, written here so that no other program is needed."""
import hashlib

PAD = bytes.fromhex("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A")
A4 = (595, 842)


def rc4(key, data):
    s, j = list(range(256)), 0
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) & 255
        s[i], s[j] = s[j], s[i]
    out, i, j = bytearray(), 0, 0
    for b in data:
        i = (i + 1) & 255
        j = (j + s[i]) & 255
        s[i], s[j] = s[j], s[i]
        out.append(b ^ s[(s[i] + s[j]) & 255])
    return bytes(out)


class Lock:
    """128 bit RC4, the way of PDF 1.4. allow: what the author lets others do."""

    def __init__(self, user, owner, allow):
        def twenty(key, data):
            for i in range(20):
                data = rc4(bytes(b ^ i for b in key), data)
            return data

        def stretched(data):
            data = hashlib.md5(data).digest()
            for _ in range(50):
                data = hashlib.md5(data).digest()
            return data

        self.id, self.allow = b"0123456789abcdef", allow
        user, owner = (user.encode() + PAD)[:32], (owner.encode() + PAD)[:32]
        self.o = twenty(stretched(owner), user)
        self.key = stretched(user + self.o + (allow & 0xFFFFFFFF).to_bytes(4, "little") + self.id)
        self.u = twenty(self.key, hashlib.md5(PAD + self.id).digest()) + bytes(16)

    def __call__(self, number, data):
        return rc4(hashlib.md5(self.key + number.to_bytes(3, "little") + b"\0\0").digest(), data)


def document(pages, outline=(), title="", lock=None, signed=False):
    """pages: dicts with size, text = [(x, y, size, words)], blue = [(x, y, w, h)] and
    links = [(x, y, w, h, page number or address)], all from the top left corner.
    outline: (title, page number). signed: with the field of a signature, whose value is worth nothing."""
    body = {}

    def text(number, s):
        s = s.encode("latin-1")
        return b"<" + (lock(number, s) if lock else s).hex().encode() + b">"

    first = 10 + len(outline)
    where = [first + 2 * i for i in range(len(pages))]
    for n, p in zip(where, pages):
        w, h = p.get("size", A4)
        data = "".join(f"BT /F1 {s} Tf {x} {h - y} Td ({t.translate({40: r'\(', 41: r'\)', 92: r'\\\\'})}) Tj ET\n" for x, y, s, t in p.get("text", ()))
        data += "".join(f"0.1 0.4 0.8 rg {x} {h - y - dy} {dx} {dy} re f\n" for x, y, dx, dy in p.get("blue", ()))
        data = data.encode("latin-1")
        if lock:
            data = lock(n + 1, data)
        links = b""
        for x, y, dx, dy, to in p.get("links", ()):
            links += b"<</Type/Annot/Subtype/Link/Border[0 0 0]/Rect[%d %d %d %d]" % (x, h - y - dy, x + dx, h - y)
            links += b"/Dest[%d 0 R/Fit]>>" % where[to - 1] if isinstance(to, int) else b"/A<</S/URI/URI%s>>>>" % text(n, to)
        body[n] = (b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 %d %d]/Resources<</Font<</F1 3 0 R>>>>/Contents %d 0 R/Annots[%s]>>"
                   % (w, h, n + 1, links))
        body[n + 1] = b"<</Length %d>>stream\n%s\nendstream" % (len(data), data)
    body[1] = b"<</Type/Catalog/Pages 2 0 R%s>>" % (b"/Outlines 5 0 R" if outline else b"")
    if signed:
        body[1] = body[1][:-2] + b"/AcroForm<</SigFlags 3/Fields[7 0 R]>>>>"
        body[7] = b"<</FT/Sig/T(Seal)/V<</Type/Sig/Filter/Adobe.PPKLite/SubFilter/adbe.pkcs7.detached/ByteRange[0 9 9 9]/Contents<00>>>>>"
    body[2] = b"<</Type/Pages/Count %d/Kids[%s]>>" % (len(pages), b" ".join(b"%d 0 R" % n for n in where))
    body[3] = b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>"
    body[4] = b"<</Title%s>>" % text(4, title)
    for i, (t, page) in enumerate(outline):
        n = 10 + i
        body[n] = b"<</Title%s/Parent 5 0 R/Dest[%d 0 R/Fit]" % (text(n, t), where[page - 1])
        body[n] += (b"/Prev %d 0 R" % (n - 1) if i else b"") + (b"/Next %d 0 R" % (n + 1) if i + 1 < len(outline) else b"") + b">>"
    if outline:
        body[5] = b"<</Type/Outlines/First 10 0 R/Last %d 0 R/Count %d>>" % (9 + len(outline), len(outline))
    extra = b""
    if lock:
        body[6] = b"<</Filter/Standard/V 2/R 3/Length 128/P %d/O<%s>/U<%s>>>" % (lock.allow, lock.o.hex().encode(), lock.u.hex().encode())
        extra = b"/Encrypt 6 0 R/ID[<%s><%s>]" % ((lock.id.hex().encode(),) * 2)
    out, at = b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n", {}
    for n in sorted(body):
        at[n] = len(out)
        out += b"%d 0 obj\n%s\nendobj\n" % (n, body[n])
    size, start = max(body) + 1, len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % size
    out += b"".join(b"%010d 00000 n \n" % at[n] if n in at else b"0000000000 00000 f \n" for n in range(1, size))
    return out + b"trailer\n<</Size %d/Root 1 0 R/Info 4 0 R%s>>\nstartxref\n%d\n%%%%EOF\n" % (size, extra, start)


def report(**kw):
    """Four pages: text with links, a table, a wide page, and one with only a blue picture"""
    story = "The boats lay still. "
    return document([
        {"text": [(72, 80, 24, "Harbour report"), (72, 130, 11, story * 4), (72, 144, 11, story * 4), (72, 158, 11, story * 2),
                  (72, 220, 11, "See the tides on page 3"), (72, 780, 11, "or visit example.org")],
         "links": [(70, 208, 140, 16, 3), (70, 768, 140, 16, "https://example.org/")]},
        {"text": [(72, 80, 18, "Figures")] + [(72 + 150 * c, 120 + 18 * r, 11, t) for r, row in enumerate(
            (("Month", "Ships", "Tons"), ("January", "12", "3400"), ("February", "9", "2950"))) for c, t in enumerate(row)]},
        {"size": (842, 595), "text": [(72, 80, 18, "Tide tables"), (72, 130, 11, "High water at noon. " + story)]},
        {"blue": [(100, 100, 300, 200)]},
    ], outline=[("Report", 1), ("Figures", 2), ("Tides", 3)], title="Harbour report 2026", **kw)