"""Small songs for the tests. Those without loss are written here, so that no other program is needed; the ones in
sounds are the same two tones for a second, 440 Hz to the left and 880 Hz to the right, written by ffmpeg:
  ffmpeg -f lavfi -i "aevalsrc=0.5*sin(2*PI*440*t)|0.5*sin(2*PI*880*t):s=44100:d=1" -b:a 64k tones.mp3

Sound is a list with an array of whole numbers for every channel."""
import array
import math
import struct
from pathlib import Path

SOUNDS = Path(__file__).with_name("sounds")


def tones(seconds=1.0, rate=44100, left=440, right=880, top=16000):
    n = int(seconds * rate)
    return [array.array("i", (round(top * math.sin(2 * math.pi * f * i / rate)) for i in range(n))) for f in (left, right)]


def mixed(sound):
    """One after the other, as nearly every kind of file has them"""
    a = array.array("i", bytes(8 * len(sound[0])))
    a[0::2], a[1::2] = sound
    return a


def chunk(name, data, order="<"):
    return name + struct.pack(order + "I", len(data)) + data + b"\0" * (len(data) & 1)


def wav(sound, rate=44100, bits=16, title=""):
    """32 bits are floating point"""
    m = mixed(sound)
    if bits == 32:
        data = struct.pack("<%df" % len(m), *(v / 32768 for v in m))
    elif bits == 24:
        data = b"".join((v * 256).to_bytes(3, "little", signed=True) for v in m)
    else:
        data = struct.pack("<%dh" % len(m), *m)
    size = bits // 8 * 2
    form = struct.pack("<HHIIHH", 3 if bits == 32 else 1, 2, rate, rate * size, size, bits)
    info = chunk(b"LIST", b"INFO" + chunk(b"INAM", title.encode() + b"\0")) if title else b""
    return chunk(b"RIFF", b"WAVE" + chunk(b"fmt ", form) + info + chunk(b"data", data))


def aiff(sound, rate=44100):
    m = mixed(sound)
    exp = rate.bit_length() - 1
    long = struct.pack(">HQ", 16383 + exp, rate << (63 - exp))
    comm = struct.pack(">hIh", 2, len(sound[0]), 16) + long
    return chunk(b"FORM", b"AIFF" + chunk(b"COMM", comm, ">") + chunk(b"SSND", bytes(8) + struct.pack(">%dh" % len(m), *m), ">"), ">")


def crc(data, poly, bits):
    r, top, mask = 0, 1 << (bits - 1), (1 << bits) - 1
    for b in data:
        r ^= b << (bits - 8)
        for _ in range(8):
            r = (r << 1 ^ (poly if r & top else 0)) & mask
    return r


def flac(sound, rate=44100, cover=b"", **tags):
    """Without any packing, which the format allows"""
    n, step = len(sound[0]), 4096
    info = struct.pack(">HH6x", step, step) + (rate << 44 | 1 << 41 | 15 << 36 | n).to_bytes(8, "big") + bytes(16)
    words = [("%s=%s" % (k.upper(), v)).encode("utf-8") for k, v in tags.items()]
    blocks = [(0, info), (4, struct.pack("<I", 0) + struct.pack("<I", len(words)) + b"".join(struct.pack("<I", len(w)) + w for w in words))]
    if cover:
        blocks.append((6, struct.pack(">II", 3, 9) + b"image/png" + struct.pack(">IIIIII", 0, 0, 0, 0, 0, len(cover)) + cover))
    out = b"fLaC" + b"".join(bytes([kind | (128 if i == len(blocks) - 1 else 0)]) + len(b).to_bytes(3, "big") + b for i, (kind, b) in enumerate(blocks))
    for number, at in enumerate(range(0, n, step)):
        size = min(step, n - at)
        assert number < 128, "a longer number takes more bytes"
        head = bytes([0xFF, 0xF8, 0x70, 0x18, number]) + struct.pack(">H", size - 1)
        frame = head + bytes([crc(head, 0x07, 8)]) + b"".join(b"\x02" + struct.pack(">%dh" % size, *c[at:at + size]) for c in sound)
        out += frame + struct.pack(">H", crc16(frame))
    return out


TABLE = [crc(bytes([i]), 0x8005, 16) for i in range(256)]


def crc16(data):
    r = 0
    for b in data:
        r = (r << 8 & 0xFFFF) ^ TABLE[r >> 8 ^ b]
    return r


def turns(heard, channel, rate):
    """The pitch of one channel of what was heard, by counting how often it goes up through nothing"""
    c = heard[channel::2]
    up = [i for i in range(1, len(c)) if c[i - 1] < 0 <= c[i]]
    return (len(up) - 1) * rate / (up[-1] - up[0]) if len(up) > 2 else 0


def damaged(data, how, chance):
    """A copy that was cut off, or in which some bytes are others"""
    d = bytearray(data)
    if how % 3 == 0:
        return bytes(d[:chance.randrange(len(d))])
    last = len(d) if how % 3 == 1 else min(len(d), 400)
    for _ in range(chance.choice((1, 4, 30))):
        d[chance.randrange(last)] = chance.choice((0, 255, chance.randrange(256)))
    return bytes(d)