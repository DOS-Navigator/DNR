"""Small pictures for the tests, written here so that no other program is needed. A picture is a list of rows,
and a row is a list of (red, green, blue) or (red, green, blue, opacity)."""
import struct
import zlib

RED, GREEN, BLUE, WHITE, BLACK = (255, 0, 0), (0, 128, 0), (0, 0, 255), (255, 255, 255), (0, 0, 0)


def flag(w=60, h=40):
    """Four fields, so that it is seen how it was turned: red and green above blue and white"""
    return [[(RED if x < w // 2 else GREEN) if y < h // 2 else (BLUE if x < w // 2 else WHITE) for x in range(w)] for y in range(h)]


def png(rows, bits=8):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    n = len(rows[0][0])
    raw = b"".join(b"\0" + b"".join(bytes(p) if bits == 8 else b"".join(struct.pack(">H", v * 257) for v in p) for p in r) for r in rows)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", len(rows[0]), len(rows), bits, 2 if n == 3 else 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def bmp(rows):
    w, h = len(rows[0]), len(rows)
    raw = b"".join(b"".join(bytes(p[2::-1]) for p in r) + bytes(-3 * w % 4) for r in reversed(rows))
    return struct.pack("<2sI4xI", b"BM", 54 + len(raw), 54) + struct.pack("<I2i2H6I", 40, w, h, 1, 24, 0, len(raw), 0, 0, 0, 0) + raw


def ppm(rows):
    return b"P6 %d %d 255\n" % (len(rows[0]), len(rows)) + b"".join(bytes(p[:3]) for r in rows for p in r)


def gif(frames, wait=50):
    """A moving one. frames: colours, each fills a frame of 8 x 8; wait: hundredths of a second"""
    out = b"GIF89a" + struct.pack("<2H3B", 8, 8, 0x91, 0, 0) + b"".join(bytes(c) for c in (*frames, *[BLACK] * 4)[:4])
    out += b"\x21\xff\x0bNETSCAPE2.0\x03\x01\0\0\0"
    for i in range(len(frames)):
        # the same number again and again, with a "start over" (4) before each two, so that all have 3 bits
        codes, bits, n = [c for _ in range(32) for c in (4, i, i)] + [5], 0, 0
        for c in codes:
            bits |= c << n
            n += 3
        data = bits.to_bytes((n + 7) // 8, "little")
        out += b"\x21\xf9\x04\x04" + struct.pack("<H", wait) + b"\0\0" + b"\x2c" + struct.pack("<4HB", 0, 0, 8, 8, 0)
        out += b"\x02" + bytes([len(data)]) + data + b"\0"
    return out + b"\x3b"


def camera(jpeg, turned=6):
    """Adds to a JPEG what cameras and photo programs write: the maker, how it was held, and some words"""
    maker = b"Harbour Camera\0"
    tiff = b"II*\0\x08\0\0\0" + struct.pack("<H", 2) + struct.pack("<2H2I", 0x010F, 2, len(maker), 38) + struct.pack("<2HI2H", 0x0112, 3, 1, turned, 0)
    tiff += struct.pack("<I", 0) + maker
    parts = b""
    for d in (b"Exif\0\0" + tiff, b"http://ns.adobe.com/xap/1.0/\0<x:xmpmeta xmlns:x='adobe:ns:meta/'>Two boats</x:xmpmeta>"):
        parts += b"\xff\xe1" + struct.pack(">H", len(d) + 2) + d
    return jpeg[:2] + parts + jpeg[2:]


def held(jpeg):
    """How the camera was held, or 0 when that is not told"""
    i = jpeg.find(b"Exif\0\0")
    if i < 0:
        return 0
    t = jpeg[i + 6:]
    e = "<" if t[:2] == b"II" else ">"
    at, = struct.unpack_from(e + "I", t, 4)
    for k in range(struct.unpack_from(e + "H", t, at)[0]):
        tag, _, _, v = struct.unpack_from(e + "2HIH", t, at + 2 + 12 * k)
        if tag == 0x0112:
            return v
    return 0


SVG = (b'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="40" height="20">'
       b'<rect width="20" height="20" fill="#ff0000"/><text x="22" y="15" font-size="14">Ha</text></svg>')