#!/usr/bin/env python3
"""Opens the GUI in a REAL window and checks it, per platform:

  Linux    a private Xvfb display, real key events (needs: xvfb, libxtst6)
  Windows  a real window, keys posted to it, then a normal close
  macOS    the window server must report a window for the process

tests/test_gui_cli.py covers behaviour without a display; this file covers the
thin native layer underneath. Standard library only, about ten seconds.

  python tests/test_gui_window.py path/to/dn [screenshot-dir]
"""
import ctypes as c
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from pathlib import Path


def check(ok, what):
    print(("ok    " if ok else "FAIL  ") + what, flush=True)
    if not ok:
        raise SystemExit(1)


def until(cond, seconds=10):
    end = time.time() + seconds
    while time.time() < end:
        v = cond()
        if v:
            return v
        time.sleep(0.05)
    return cond()


def write_png(path, w, h, rows):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    raw = b"".join(b"\0" + r for r in rows)
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", w, h, 8, 2, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 1)) + chunk(b"IEND", b""))


def linux(dn, left, right, home, out):
    fb = home / "fb"
    fb.mkdir()
    display = ":" + str(next(n for n in range(90, 200) if not os.path.exists(f"/tmp/.X{n}-lock")))
    xvfb = subprocess.Popen(["Xvfb", display, "-screen", "0", "1280x800x24", "-fbdir", str(fb)],
                            stderr=subprocess.DEVNULL)
    app = None
    try:
        check(until(lambda: os.path.exists(f"/tmp/.X{display[1:]}-lock") and (fb / "Xvfb_screen0").exists())
              and not time.sleep(0.5) and xvfb.poll() is None, "Xvfb started")
        env = dict(os.environ, DISPLAY=display, HOME=str(home))
        for k in ("XAUTHORITY", "XDG_CONFIG_HOME"):
            env.pop(k, None)

        def frame():
            b = (fb / "Xvfb_screen0").read_bytes()
            h = struct.unpack(">25I", b[:100])
            return b, h[0] + h[19] * 12, h[4], h[5], h[12]

        def picture():
            b, o, w_, h_, bpl = frame()
            return b[o:o + bpl * h_]

        x11, xtst = c.CDLL("libX11.so.6"), c.CDLL("libXtst.so.6")
        x11.XOpenDisplay.restype = c.c_void_p
        x11.XStringToKeysym.restype = c.c_ulong
        d = c.c_void_p(x11.XOpenDisplay(display.encode()))
        # a letter as on German keyboards, which no shortcut knows, on a key code that has none
        low, high, per = c.c_int(), c.c_int(), c.c_int()
        x11.XDisplayKeycodes(d, c.byref(low), c.byref(high))
        x11.XGetKeyboardMapping.restype = c.POINTER(c.c_ulong)
        spare = next(k for k in range(high.value, low.value, -1)
                     if not x11.XGetKeyboardMapping(d, c.c_ubyte(k), 1, c.byref(per))[0])
        x11.XChangeKeyboardMapping(d, spare, 1, c.byref(c.c_ulong(0xF6)), 1)
        x11.XSync(d, 0)

        blank = picture()
        app = subprocess.Popen([dn, "--gui", str(left), str(right)], env=env, stderr=subprocess.PIPE)
        check(until(lambda: picture() != blank or app.poll() is not None) and app.poll() is None,
              "a window was drawn")
        time.sleep(0.7)

        def key(combo):
            codes = [x11.XKeysymToKeycode(d, c.c_ulong(x11.XStringToKeysym(k.encode()))) for k in combo.split("+")]
            for down in (1, 0):
                for code in codes if down else reversed(codes):
                    xtst.XTestFakeKeyEvent(d, code, down, c.c_ulong(0))
                    x11.XFlush(d)
            time.sleep(0.12)

        for k in ("Down", "Down", "space", "F5", "Return"):
            key(k)
        check(until(lambda: list(right.iterdir())), "keys arrive: space, F5, Enter copied a file")
        key("F7")
        for k in ("n", "e", "w"):
            key(k)
        key("Return")
        check(until((left / "new").is_dir), "typed text arrives: F7 made a folder")
        for k in ("F7", "odiaeresis", "l", "Return"):
            key(k)
        check(until((left / "\u00f6l").is_dir), "so does a first letter that is no shortcut: "
              + ", ".join(sorted(ascii(f.name) for f in left.iterdir())))
        if out:
            b, o, w_, h_, bpl = frame()
            rows = []
            for y in range(h_):
                line = b[o + y * bpl:o + y * bpl + w_ * 4]
                rgb = bytearray(w_ * 3)
                rgb[0::3], rgb[1::3], rgb[2::3] = line[2::4], line[1::4], line[0::4]
                rows.append(bytes(rgb))
            write_png(out / "window-linux.png", w_, h_, rows)

        def ticks():
            return sum(map(int, Path(f"/proc/{app.pid}/stat").read_text().rsplit(")", 1)[1].split()[11:13]))
        a = ticks()
        time.sleep(2)
        check(ticks() - a <= 4, "no work while idle")
        key("Alt_L+x")
        check(until(lambda: app.poll() is not None, 5) and app.returncode == 0, "Alt+X quits with code 0")
        check((home / ".config/dnr/gui.ini").is_file(), "settings were saved")
    finally:
        if app and app.poll() is None:
            app.kill()
        if app:
            sys.stderr.write(app.stderr.read().decode("utf-8", "replace"))
        xvfb.terminate()
        xvfb.wait()


def windows(dn, left, right, home, out):
    from ctypes import wintypes as w
    u = c.WinDLL("user32")
    u.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
    u.GetWindowThreadProcessId.argtypes = [w.HWND, c.POINTER(w.DWORD)]
    u.IsWindowVisible.argtypes = u.IsWindow.argtypes = [w.HWND]
    proto = c.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
    before, found = set(), []

    def windows_():
        got = []

        def each(h, _):
            name = c.create_unicode_buffer(64)
            u.GetClassNameW(w.HWND(h), name, 64)
            if name.value == "DNRevivedGui":
                got.append(h)
            return True
        u.EnumWindows(proto(each), 0)
        return got

    before = set(windows_())
    t = time.time()
    p = subprocess.run([dn, "--gui", str(left), str(right)], env=dict(os.environ, APPDATA=str(home)), timeout=20)
    check(p.returncode == 0 and time.time() - t < 5, "the shell gets its prompt back")

    def mine():
        found[:] = [h for h in windows_() if h not in before and u.IsWindowVisible(h)]
        return found
    check(until(mine), "a window was opened")
    h = found[0]
    try:
        for vk in (0x28, 0x28, 0x20, 0x74, 0x0D):      # Down Down Space F5 Enter
            u.PostMessageW(h, 0x100, vk, 0)
            u.PostMessageW(h, 0x101, vk, 0xC0000001)
            time.sleep(0.15)
        check(until(lambda: list(right.iterdir())), "keys arrive: space, F5, Enter copied a file")
        # the decimal key is a point or a comma and no shortcut; 0xE7 is what the emoji panel and the touch keyboard
        # send; a character without a key comes from an input method
        for i, first in enumerate((((0x100, 0x6E, 0x530001),), ((0x100, 0xE7, 1), (0x102, 0xF6, 1)), ((0x102, 0xF6, 1),))):
            for m, wp, lp in ((0x100, 0x76, 1), *first, (0x100, 0x30 + i, 1), (0x100, 0x0D, 1)):       # F7 ... Enter
                u.PostMessageW(h, m, wp, lp)
                time.sleep(0.15)
            check(until(lambda: [f for f in left.iterdir() if len(f.name) == 2 and f.name[1] == str(i)], 5),
                  "so does a first character that is no shortcut: " + ", ".join(sorted(ascii(f.name) for f in left.iterdir())))
    finally:
        u.PostMessageW(h, 0x10, 0, 0)
    check(until(lambda: not u.IsWindow(h), 5), "the window closes normally")
    check(until((home / "DNR" / "gui.ini").is_file, 3), "settings were saved")


def macos(dn, left, right, home, out):
    cg = c.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    cf = c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    p_, l_ = c.c_void_p, c.c_long
    cg.CGWindowListCopyWindowInfo.restype, cg.CGWindowListCopyWindowInfo.argtypes = p_, [c.c_uint32, c.c_uint32]
    cf.CFArrayGetCount.restype, cf.CFArrayGetCount.argtypes = l_, [p_]
    cf.CFArrayGetValueAtIndex.restype, cf.CFArrayGetValueAtIndex.argtypes = p_, [p_, l_]
    cf.CFDictionaryGetValue.restype, cf.CFDictionaryGetValue.argtypes = p_, [p_, p_]
    cf.CFNumberGetValue.argtypes = [p_, l_, p_]
    cf.CFRelease.argtypes = [p_]
    pid_key = p_.in_dll(cg, "kCGWindowOwnerPID")
    app = subprocess.Popen([dn, "--gui", str(left), str(right)], env=dict(os.environ, HOME=str(home)),
                           stderr=subprocess.PIPE)

    def has_window():
        if app.poll() is not None:
            return True
        arr = cg.CGWindowListCopyWindowInfo(1, 0)       # on-screen windows only
        if not arr:
            return False
        try:
            for i in range(cf.CFArrayGetCount(arr)):
                num, v = cf.CFDictionaryGetValue(cf.CFArrayGetValueAtIndex(arr, i), pid_key), c.c_int32()
                if num and cf.CFNumberGetValue(num, 3, c.byref(v)) and v.value == app.pid:
                    return True
        finally:
            cf.CFRelease(arr)
        return False
    try:
        check(until(has_window, 15) and app.poll() is None, "the window server shows our window")
        time.sleep(2)
        if out:
            subprocess.run(["screencapture", "-x", str(out / "window-macos.png")], check=False)
        check(app.poll() is None, "still running after two seconds")
    finally:
        if app.poll() is None:
            app.terminate()
            app.wait(5)
        sys.stderr.write(app.stderr.read().decode("utf-8", "replace"))


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    dn = str(Path(sys.argv[1]).resolve())
    out = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None
    if out:
        out.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="dnr-window-"))
    try:
        left, right, home = tmp / "left", tmp / "right", tmp / "home"
        for d in (left / "Charts", right, home):
            d.mkdir(parents=True)
        for n in ("alpha.txt", "beta.pas", "gamma.png"):
            (left / n).write_text("begin\n  x := 1; { note }\nend.\n")
        {"win32": windows, "darwin": macos}.get(sys.platform, linux)(dn, left, right, home, out)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
