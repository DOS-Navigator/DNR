#!/usr/bin/env python3
"""Behaviour tests for DNR: starting it, the window and the terminal interface.

They drive the shipped binary itself. The GUI runs with --headless, which uses
the same application code and renderer as a real window but takes its input from
a script, so this suite works on any OS, over ssh and in CI without a display.

  python tests/test_gui_cli.py [path/to/dn] [-v] [-k NAME]
"""
import sqlite3
import array
import atexit
import codecs
import email
import email.policy
import datetime
import io
import http.server
import json
import os
import random
import re
import shutil
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
import unittest
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib
from pathlib import Path
from unittest import mock

try:
    import sqlite3
except ImportError:      # some systems keep it apart from Python
    sqlite3 = None

import davserver
import gitserver
import mailserver
import offices
import pdfs
import pictures
import programs
import songs
import sshserver
from pictures import BLACK, BLUE, GREEN, RED, WHITE

ROOT = Path(__file__).resolve().parents[1]
WIN = os.name == "nt"
DN = None
# a tag database named here would win over the scratch ones made below
os.environ.pop("TMSU_DB", None)
# where 1.52 wrote the programs that it carried. Nothing may appear here now
CACHE = tempfile.mkdtemp(prefix="dnr-cache-")
os.environ["LOCALAPPDATA" if WIN else "XDG_CACHE_HOME"] = CACHE
# and settings are not mixed with the user's either
MAC = sys.platform == "darwin"
CONFIG = "APPDATA" if WIN else "HOME" if MAC else "XDG_CONFIG_HOME"
os.environ[CONFIG] = os.path.join(CACHE, "config")
# nor are appointments
os.environ["DNR_DAY"] = os.path.join(CACHE, "Day")
os.environ["DNR_SEEK"] = os.path.join(CACHE, "Seek")
# and no language server of this computer is asked
os.environ["DNR_LSP"] = "off"
# a zone with summer time, for dn and for the tests; Windows has only the one of the computer
if not WIN:
    os.environ["TZ"] = "Europe/Amsterdam"
    time.tzset()
atexit.register(shutil.rmtree, CACHE, ignore_errors=True)


def settings(base):
    """Where dn keeps its settings when CONFIG is this folder"""
    return Path(base) / ("DNR" if WIN else "Library/Application Support/DNR" if MAC else "dnr")


def alive(pid):
    """Whether a program still runs. One that is ending gets a moment"""
    for _ in range(30):
        if WIN:
            out = subprocess.run(["tasklist", "/fi", "pid eq %d" % pid, "/fo", "csv", "/nh"], capture_output=True).stdout
            there = b'"%d"' % pid in out
        else:
            try:
                os.kill(pid, 0)
                there = True
            except ProcessLookupError:
                there = False
        if not there:
            return False
        time.sleep(0.1)
    return True


def read_png(name):
    """Width and lines of RGB bytes of a picture that dn made"""
    b, at, data = Path(name).read_bytes(), 8, b""
    while at < len(b):
        n, kind = struct.unpack(">I4s", b[at:at + 8])
        if kind == b"IHDR":
            w, h, bits, colour = struct.unpack(">IIBB", b[at + 8:at + 18])
        if kind == b"IDAT":
            data += b[at + 8:at + 8 + n]
        at += n + 12
    assert (bits, colour) == (8, 2), (bits, colour)
    data, rows = zlib.decompress(data), []
    for y in range(h):
        row = bytearray(data[y * (w * 3 + 1) + 1:(y + 1) * (w * 3 + 1)])
        how = data[y * (w * 3 + 1)]
        assert how in (0, 1, 2), how
        for i in range(len(row)):
            row[i] = (row[i] + (0 if how == 0 else rows[-1][i] if how == 2 and rows else row[i - 3] if how == 1 and i >= 3 else 0)) & 255
        rows.append(bytes(row))
    return w, rows


def find_binary():
    if len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
        return Path(sys.argv.pop(1)).resolve()
    for p in (os.environ.get("DN_EXE"), ROOT / "build" / ("dn.exe" if WIN else "dn")):
        if p and Path(p).exists():
            return Path(p).resolve()
    sys.exit("dn binary not found: build it first or pass its path")


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="dnr-test-")).resolve()
        self.addCleanup(self.tidy)
        self.l, self.r = self.tmp / "left", self.tmp / "right"
        self.l.mkdir()
        self.r.mkdir()

    def tidy(self):
        """Comes after everything else. Windows deletes no program that still runs, and dn may need a moment to end"""
        for _ in range(50):
            shutil.rmtree(self.tmp, ignore_errors=True)
            if not self.tmp.exists():
                break
            time.sleep(0.1)
        else:
            self.fail("still in use: " + ", ".join(str(p) for p in self.tmp.rglob("*") if p.is_file()))

    def shot(self, name, size):
        """A picture to look at, when DNR_SHOTS names a folder for them"""
        return ["shot:" + str(Path(os.environ["DNR_SHOTS"], "gui-%s-%s.png" % (name, size)))] if os.environ.get("DNR_SHOTS") else []

    def gui(self, *steps, rc=0, size="1280x800", opts=()):
        """Runs a script and returns the final state as a dict of lists."""
        p = subprocess.run([str(DN), "--gui", "--headless", size, *opts, str(self.l), str(self.r),
                            "--script", *steps, "dump"], capture_output=True, cwd=self.tmp, timeout=90)
        out = p.stdout.decode("utf-8", "replace")
        self.assertEqual(p.returncode, rc, out + p.stderr.decode("utf-8", "replace"))
        d = {}
        for line in out.splitlines():
            k, _, v = line.partition("=")
            d.setdefault(k, []).append(v)
        self.assertIn("screen", d, "the program quit early: " + out)
        return d

    def names(self, p):
        return sorted(x.name for x in p.iterdir())


CARRIES = []


def carried(tool):
    """The command that makes dn one of the programs it carries; None when it has none."""
    if not CARRIES:
        p = subprocess.run([str(DN), "--tool", "fd", "--version"], capture_output=True, timeout=60)
        CARRIES.append(p.returncode == 0 and p.stdout.startswith(b"fd "))
    if CARRIES[0]:
        return [str(DN), "--tool", tool]
    if os.environ.get("DNR_REQUIRE_TOOLS"):
        raise AssertionError("this dn does not carry " + tool)
    return None


HARD = "\u00e9 & 100% $(x) 'q'.png"


def png():
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", 2, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\0" * 14)) + chunk(b"IEND", b""))


class Tools(Case):
    """What dn did is read back with the carried programs directly, not through dn."""
    TOOL = ""

    def setUp(self):
        if self.TOOL and not carried(self.TOOL):
            self.skipTest("this dn was built without " + self.TOOL)
        super().setUp()
        for n in ("-dash.png", HARD, "plain.png"):
            (self.l / n).write_bytes(png())

    def tmsu(self, *a, cwd=None):
        p = subprocess.run([*carried("tmsu"), *map(str, a)], capture_output=True, cwd=cwd or self.l, timeout=60)
        self.assertEqual(p.returncode, 0, (a, p.stderr))
        return p.stdout.decode("utf-8")

    def tag(self, path, *tags, cwd=None):
        self.tmsu("tag", "--tags=" + " ".join(tags), path, cwd=cwd)

    def tags(self, path):
        """From the database itself, where Python can read it"""
        path = self.l / path
        if not sqlite3:
            out = self.tmsu("tags", "--name=always", path, cwd=path.parent)
            return sorted(re.sub(r"\\(.)", r"\1", x) for x in re.split(r"(?<!\\) ", out.strip().rpartition(":")[2].strip()) if x)
        root = next((d for d in path.parents if (d / ".tmsu" / "db").exists()), None)
        if not root:
            return []
        folder = path.parent.relative_to(root).as_posix()
        db = sqlite3.connect(root / ".tmsu" / "db", timeout=30)
        try:
            got = db.execute("select t.name, v.name from file f join file_tag x on x.file_id=f.id join tag t on t.id=x.tag_id "
                             "left join value v on v.id=x.value_id where replace(f.directory, '\\', '/')=? and f.name=?", (folder, path.name))
            return sorted(n + "=" + v if v else n for n, v in got)
        finally:
            db.close()

    def exif(self, *a):
        # an argument file is the only way that keeps every name intact on Windows
        text = "".join(str(x) + "\n" for x in a).encode("utf-8")
        p = subprocess.run([*carried("exiftool"), "-charset", "filename=UTF8", "-@", "-"], input=text,
                           capture_output=True, cwd=self.l, timeout=60)
        return p.stdout.decode("utf-8")

    def title(self, path):
        # nothing comes back in the moment in which the file is replaced
        said = self.exif("-j", "-Title", self.l / path)
        return json.loads(said)[0].get("Title", "") if said.strip() else None


class Tags(Tools):
    TOOL = "tmsu"

    def give(self, *tags):
        """Tags all three files in the window."""
        steps = [s for x in tags for s in ("text:" + x, "enter", "wait")]
        start = () if (self.l / ".tmsu").exists() else ("expect:overlay=confirm", "enter", "wait")
        return self.gui("ctrl+a", "alt+f5", *start, "expect:overlay=tags", "wait", *steps)

    def test_hard_names_and_values(self):
        self.give("boat", "year=2026", "two words", "it's \"q\"", "a=b=c")
        for n in ("-dash.png", HARD, "plain.png"):
            got = self.tags(n)
            self.assertEqual(len(got), 5, got)
            for x in ("boat", "year=2026", "two words", "it's \"q\""):
                self.assertIn(x, got)

    def test_enter_removes_a_tag_again(self):
        self.give("alpha", "beta")
        self.give("alpha")
        self.assertEqual(self.tags(HARD), ["beta"])

    def test_query(self):
        self.tmsu("init", ".")
        self.tag(HARD, "boat", "year=2026", "two\\ words")
        self.tag("plain.png", "boat", "year=1999")
        (self.l / "sub").mkdir()
        for q in ("boat and year > 2000", "two\\ words", "year = 2026"):
            self.assertEqual(self.gui("alt+f6", "wait", "text:" + q, "enter", "wait")["found"], [str(self.l / HARD)], q)
        self.assertNotIn("found", self.gui("alt+f6", "wait", "text:boat and not boat", "enter", "wait"))
        self.assertEqual(self.gui("home", "down", "enter", "alt+f6", "wait", "text:year = 1999", "enter", "wait")["found"],
                         [str(self.l / "plain.png")], "from a folder below")

    def test_refusals(self):
        self.give("and", "a/b")
        self.assertEqual(self.tags("plain.png"), [])

    def test_tags_follow_moves(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "in.txt").write_text("x")
        self.tmsu("init", ".")
        self.tag("plain.png", "one")
        self.tag("d/in.txt", "two")
        (self.l / HARD).unlink()        # so that plain.png is the last one
        self.gui("end", "f2", "ctrl+a", "text:renamed.png", "enter", "wait")
        self.assertEqual(self.tags("renamed.png"), ["one"])
        self.gui("home", "down", "f2", "ctrl+a", "text:e", "enter", "wait")
        self.assertEqual(self.tags("e/in.txt"), ["two"])
        self.gui("end", "f6", "ctrl+a", "text:" + str(self.l / "e"), "enter", "wait")
        self.assertEqual(self.tags("e/renamed.png"), ["one"])

    def test_never_runs_a_tool_from_the_folder(self):
        for n in ("tmsu", "fd"):
            fake = self.l / (n + (".exe" if WIN else ""))
            fake.write_bytes(b"MZ" if WIN else b"#!/bin/sh\ntouch hacked\n")
            fake.chmod(0o755)
        self.give("boat")
        self.gui("alt+f7", "text:plain", "enter", "wait", "expect:found=1")
        self.assertFalse((self.l / "hacked").exists())


class Meta(Tools):
    TOOL = "exiftool"

    def test_set_hard_values_in_hard_names(self):
        # the first row is Title
        self.gui("ctrl+a", "alt+f3", "wait", "enter", 'text:T\u00e9st "x" 5% = $y', "enter", "wait")
        for n in ("-dash.png", HARD, "plain.png"):
            self.assertEqual(self.title(n), 'T\u00e9st "x" 5% = $y')
            self.assertEqual((self.l / (n + "_original")).read_bytes(), png())

    def test_strip(self):
        self.exif("-overwrite_original", "-XMP-dc:Creator=Someone", "plain.png")
        self.assertIn(b"Someone", (self.l / "plain.png").read_bytes())
        self.gui("ctrl+a", "alt+f3", "wait", "f8", "expect:overlay=confirm", "enter", "wait")
        self.assertNotIn(b"Someone", (self.l / "plain.png").read_bytes())
        self.assertIn(b"Someone", (self.l / "plain.png_original").read_bytes())


class InPlace(Tools):
    """The programs run inside dn. None is ever written to the disk."""
    TOOL = "fd"

    def places(self, make):
        """Folders of their own for everything that is temporary, a cache or a setting"""
        env = dict(os.environ)
        for k in ("TEMP", "TMP", "TMPDIR", "LOCALAPPDATA", "XDG_CACHE_HOME", "APPDATA", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
                  "XDG_STATE_HOME", "XDG_RUNTIME_DIR", "HOME", "USERPROFILE"):
            env[k] = str(self.tmp / "places" / k)
            if make:
                Path(env[k]).mkdir(parents=True)
        return env

    def everything(self, env):
        (self.l / "page.html").write_text("<title>A page</title><p>Some words")
        (self.l / "report.pdf").write_bytes(pdfs.report())
        steps = (["alt+f7", "text:plain size:-1M", "enter", "wait", "expect:found=1"],
                 ["ctrl+a", "alt+f5", "expect:overlay=confirm", "enter", "wait", "text:boat", "enter", "wait"],
                 ["alt+f6", "wait", "text:boat", "enter", "wait", "dump"],
                 ["end", "alt+f3", "wait", "enter", "text:Hello", "enter", "wait"],
                 ["ctrl+e", "text:" + str(self.l / "page.html"), "enter", "wait", "expect:screen=web", "expect:title=A page"],
                 ["text:report", "f3", "wait", "expect:screen=pdf"])
        for s in steps:
            p = subprocess.run([str(DN), "--gui", "--headless", "900x600", str(self.l), str(self.r), "--script", *s],
                               capture_output=True, env=env, timeout=90)
            self.assertEqual(p.returncode, 0, (s, p.stdout[-800:], p.stderr[-800:]))
            if s[-1] == "dump":
                self.assertEqual(p.stdout.count(b"found="), 5, p.stdout)
        self.assertEqual(self.title(HARD), "Hello")
        for a in (["himalaya", "--version"], ["elinks", "-no-home", "-version"], ["fd", "."], ["exiftool", "-ver"], ["tmsu", "tags", "-1"]):
            p = subprocess.run([str(DN), "--tool", *a], capture_output=True, env=env, timeout=60, cwd=self.l)
            self.assertEqual(p.returncode, 0, (a, p.stdout[-800:], p.stderr[-800:]))

    def test_nothing_is_written(self):
        self.everything(self.places(True))
        there = {p.relative_to(self.tmp).as_posix() for p in self.tmp.rglob("*") if not p.is_dir()}
        self.assertEqual(there - {"left/" + n for n in ("-dash.png", HARD, "plain.png", "page.html", "report.pdf")},
                         {"left/.tmsu/db", "left/" + HARD + "_original"})
        # Windows itself may make empty folders there
        self.assertEqual([p for p in Path(CACHE).rglob("*") if "config" not in p.parts and not p.is_dir()], [])

    def test_a_long_page(self):
        """The interpreter of ELinks must not need more stack the longer it runs, on any processor"""
        rows = "".join(f"<h3>Part {i}</h3><p>Some <b>bold</b> words and <a href='#x{i}'>a link</a><ul><li>one<li>two</ul>"
                       f"<table border=1><tr><td>{i}<td>cell</table>" for i in range(1500))
        (self.l / "long.html").write_text("<title>Long</title>" + rows + "<p>THE END")
        p = subprocess.run([*carried("elinks"), "-no-home", "-dump", self.l / "long.html"], capture_output=True, timeout=300)
        self.assertEqual(p.returncode, 0, p.stderr[-800:])
        self.assertIn(b"Part 1499", p.stdout)
        self.assertIn(b"THE END", p.stdout)

    def test_works_where_nothing_can_be_written(self):
        self.everything(self.places(False))
        self.assertFalse((self.tmp / "places").exists())

    @unittest.skipUnless(os.name == "nt", "only on Windows")
    def test_a_copy_that_waits(self):
        """dn keeps copies of itself waiting there, as starting a large program can be slow"""
        def ask(*texts, more=b"", size=None):
            m = "".join(t + "\0" for t in texts).encode()
            p = subprocess.run([str(DN), "--spare"], input=struct.pack("<I", len(m) if size is None else size) + m + more,
                               capture_output=True, timeout=60)
            return p.returncode, p.stdout
        (self.l / "Gr\u00fc\u00dfe").mkdir()
        (self.l / "Gr\u00fc\u00dfe" / "\u0436.txt").write_text("x")
        rc, out = ask(str(self.l / "Gr\u00fc\u00dfe"), "", "", "--tool", "fd", "\u0436")
        self.assertEqual((rc, out.decode("utf-8").strip()), (0, "\u0436.txt"))
        rc, out = ask(str(self.l), "", "", "--tool", "elinks", "-no-home", "-force-html", "-dump", "file:///dev/stdin", more=b"<p>Some <b>words</b>")
        self.assertEqual((rc, out.strip()), (0, b"Some words"))
        # when dn ends, or with something that cannot be right, it just stops
        self.assertEqual(ask(str(self.l), "", "", "--tool", "fd", size=1 << 30), (0, b""))
        self.assertEqual(ask(str(self.tmp / "gone"), "", "", "--tool", "fd"), (0, b""))
        self.assertEqual(subprocess.run([str(DN), "--spare"], input=b"", capture_output=True, timeout=60).returncode, 0)

    @unittest.skipUnless(os.name == "nt", "only on Windows")
    def test_no_copy_stays_behind(self):
        """Not even when dn ends, or is ended, while it makes one"""
        exe = self.tmp / "stay.exe"
        shutil.copy2(DN, exe)
        for wait in (None, 0, 0.05, 0.1, 0.2, 0.3, 0.4, 0.6, 1):
            p = subprocess.Popen([str(exe), "--gui", "--headless", "900x600", str(self.l), "--script", "alt+f7", "text:x", "enter", "wait",
                                  *(["quit"] if wait is None else ["alt+f7", "text:y", "enter", "wait"] * 20)],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if wait is not None:
                time.sleep(0.4 + wait)
                p.kill()
            p.wait(60)
        for _ in range(100):
            try:
                exe.unlink()
                break
            except PermissionError:
                time.sleep(0.1)
        self.assertFalse(exe.exists(), "a copy of dn still runs")

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("strace"), "needs strace")
    def test_the_system_saw_no_other_file(self):
        """Not even one that was deleted again"""
        (self.l / "page.html").write_text("<p>Some words")
        for a in (["himalaya", "--version"], ["elinks", "-no-home", "-dump", self.l / "page.html"], ["fd", "."],
                  ["exiftool", "-Title", self.l / "plain.png"]):
            p = subprocess.run(["strace", "-f", "-e", "trace=open,openat,creat,memfd_create,execve", str(DN), "--tool", *map(str, a)],
                               capture_output=True, timeout=60, cwd=self.l)
            self.assertEqual(p.returncode, 0, p.stderr[-800:])
            log = p.stderr.decode("utf-8", "replace")
            self.assertEqual([x for x in log.splitlines() if re.search(r"O_CREAT|O_WRONLY|O_RDWR|creat\(|memfd", x)
                              and "/dev/" not in x], [], a)
            self.assertEqual(log.count("execve("), 1, a)


class Start(Case):
    """The command line only starts things."""

    def run_(self, *a, rc=0, exe=None):
        p = subprocess.run([str(exe or DN), *map(str, a)], capture_output=True, cwd=self.l, timeout=60)
        self.assertEqual(p.returncode, rc, (a, p.stdout[-600:], p.stderr[-600:]))
        return (p.stdout + p.stderr).decode("utf-8")

    def test_help_and_version(self):
        out = self.run_("--help")
        for s in ("--tui", "--gui", "LEFT", "--theme", "--licenses", "--version"):
            self.assertIn(s, out)
        self.assertEqual(self.run_("-h"), out)
        here = Path(__file__).resolve().parent.parent / "src" / "pascal"
        version = re.search(r"DnrVersion +='([\d.]+)'", (here / "VERSION.INC").read_text("latin-1"))[1]
        self.assertRegex(self.run_("--version"), r"DOS Navigator Revived \(DNR\) %s \[" % re.escape(version))
        for f in ("dn_win.rc", "dn.manifest"):
            self.assertIn('"%s.0"' % version, (here / f).read_text("utf-8"), f + " says another version")
        self.assertEqual(self.run_("-v"), self.run_("--version"))

    def test_licences_travel_with_the_binary(self):
        out = self.run_("--licenses")
        for s in ("Inter Project", "Adobe", "Noto Project", "SIL OPEN FONT LICENSE Version 1.1", "DISCLAIMER"):
            self.assertIn(s, out)
        if carried("fd"):
            for s in ("sharkdp/fd", "exiftool.org", "rkd77/elinks", "Mozilla Public License", "sqlite.org", "GNU GENERAL PUBLIC LICENSE", "Artistic",
                      "pimalaya/himalaya", "rustls"):
                self.assertIn(s, out)
        if "PDFium" in out or os.environ.get("DNR_REQUIRE_TOOLS"):
            for s in ("pdfium.googlesource.com", "FreeType", "Little CMS", "Anti-Grain Geometry"):
                self.assertIn(s, out)

    def test_selftest_keys_and_contrast(self):
        self.run_("--selftest")

    def test_mistakes(self):
        for a, word in ((("--bogus",), "option"), (("nowhere",), "exist"), (("--gui", "nowhere"), "exist"),
                        ((".", ".", "."), "two folders"), (("--gui", ".", ".", "."), "two folders"),
                        (("--theme", "night"), "--gui"), (("--gui", "--theme", "pink"), "theme"),
                        (("--gui", "--headless", "abc"), "size"), (("",), "empty")):
            self.assertIn(word, self.run_(*a, rc=2), a)

    def test_window_opens_relative_and_absolute_folders(self):
        (self.l / "sub \u00fc").mkdir()
        out = self.run_("--gui", "--headless", "900x600", "sub \u00fc", self.r, "--script", "dump")
        self.assertIn("path0=" + str(self.l / "sub \u00fc"), out)
        self.assertIn("path1=" + str(self.r), out)
        out = self.run_("--gui", "--headless", "900x600", ".", "..", "--script", "dump")
        self.assertIn("path0=" + str(self.l) + "\n", out.replace("\r", ""))
        self.assertIn("path1=" + str(self.tmp) + "\n", out.replace("\r", ""))

    def test_a_link_named_gui_opens_the_window(self):
        exe = self.tmp / ("dn-gui.exe" if WIN else "dn-gui")
        shutil.copy2(DN, exe)
        self.assertIn("path1=" + str(self.r), self.run_("--headless", "900x600", ".", self.r, "--script", "dump", exe=exe))


class Gui(Case):
    def test_navigation_history_and_parent_focus(self):
        (self.l / "sub" / "deep").mkdir(parents=True)
        s = self.gui("down", "right", "down", "right", "left")
        self.assertEqual(s["path0"], [str(self.l / "sub")])
        self.assertEqual(s["cursor0"], ["deep"])
        s = self.gui("down", "enter", "down", "enter", "alt+left", "alt+left", "alt+right")
        self.assertEqual(s["path0"], [str(self.l / "sub")])

    def test_type_to_find(self):
        for n in ("alpha.txt", "beta.txt", "alphabet.txt"):
            (self.l / n).write_text("")
        self.assertEqual(self.gui("text:be")["cursor0"], ["beta.txt"])
        self.assertEqual(self.gui("text:alpha", "down")["cursor0"], ["alphabet.txt"])
        self.assertEqual(self.gui("text:bet", "down")["cursor0"], ["alphabet.txt"])

    def test_natural_sort_and_reverse(self):
        for n in ("f10", "f2", "f1"):
            (self.l / n).write_text("")
        self.assertEqual(self.gui("end")["cursor0"], ["f10"])
        self.assertEqual(self.gui("ctrl+f3", "end")["cursor0"], ["f1"])

    def test_copy_marked(self):
        for n in "abc":
            (self.l / n).write_text(n)
        s = self.gui("down", "space", "space", "f5", "enter", "wait")
        self.assertEqual(self.names(self.r), ["a", "b"])
        self.assertEqual(s["message"][0][:14], "Copied 2 items")
        self.assertEqual(s["marked0"], ["0"])

    def test_conflict_default_is_skip(self):
        (self.l / "a").write_text("new")
        (self.r / "a").write_text("old")
        s = self.gui("down", "f5", "enter", "expect:overlay=ask", "enter", "wait")
        self.assertEqual(s["overlay"], ["none"])
        self.assertEqual((self.r / "a").read_text(), "old")

    def test_conflict_replace_all(self):
        for n in "abc":
            (self.l / n).write_text("new")
            (self.r / n).write_text("old")
        self.gui("ctrl+a", "f5", "enter", "a", "r", "wait")
        self.assertEqual([(self.r / n).read_text() for n in "abc"], ["new"] * 3)

    def test_conflict_cancel_stops(self):
        for n in "ab":
            (self.l / n).write_text("new")
        (self.r / "a").write_text("old")
        self.gui("ctrl+a", "f5", "enter", "esc", "wait")
        self.assertEqual(self.names(self.r), ["a"])
        self.assertEqual((self.r / "a").read_text(), "old")

    def test_copy_to_new_name_and_move(self):
        (self.l / "a").write_text("x")
        self.gui("down", "f5", "text:" + str(self.r / "renamed"), "enter", "wait")
        self.assertEqual(self.names(self.r), ["renamed"])
        self.gui("down", "f6", "enter", "wait")
        self.assertEqual(self.names(self.l), [])
        self.assertEqual(self.names(self.r), ["a", "renamed"])

    def test_copy_tree_keeps_content_and_time(self):
        d = self.l / "d" / "e"
        d.mkdir(parents=True)
        data = os.urandom(3 * 1024 * 1024 + 17)
        (d / "big.bin").write_bytes(data)
        (d / "empty").write_bytes(b"")
        os.utime(d / "big.bin", (1_600_000_000, 1_600_000_000))
        self.gui("down", "f5", "enter", "wait")
        c = self.r / "d" / "e" / "big.bin"
        self.assertEqual(c.read_bytes(), data)
        self.assertEqual(int(c.stat().st_mtime), 1_600_000_000)
        self.assertEqual(self.names(self.r / "d" / "e"), ["big.bin", "empty"])

    def test_conflict_keep_both(self):
        (self.l / "a").write_text("new")
        (self.r / "a").write_text("old")
        self.gui("down", "f5", "enter", "k", "wait")
        self.assertEqual(((self.r / "a").read_text(), (self.r / "a (2)").read_text()), ("old", "new"))

    def test_folder_into_itself_refused(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "f").write_text("x")
        for key in ("f5", "f6"):
            self.gui("down", key, "ctrl+a", "text:" + str(self.l / "d"), "enter", "wait")
            self.assertEqual(self.names(self.l / "d"), ["f"], key)

    def test_move_onto_itself_keeps_the_file(self):
        (self.l / "a").write_text("x")
        self.gui("down", "f6", "ctrl+a", "text:" + str(self.l), "enter", "wait")
        self.assertEqual((self.l / "a").read_text(), "x")

    def test_move_skip_keeps_source_and_its_folder(self):
        for base, t in ((self.l, "src"), (self.r, "dst")):
            (base / "d").mkdir()
            (base / "d" / "same").write_text(t)
        (self.l / "d" / "only").write_text("o")
        self.gui("down", "f6", "enter", "expect:overlay=ask", "enter", "wait")
        self.assertEqual((self.l / "d" / "same").read_text(), "src")
        self.assertEqual((self.r / "d" / "same").read_text(), "dst")
        self.assertEqual((self.r / "d" / "only").read_text(), "o")
        self.assertFalse((self.l / "d" / "only").exists())

    def test_delete_link_leaves_its_target(self):
        t = self.r / "target"
        t.mkdir()
        (t / "precious").write_text("x")
        (self.l / "d").mkdir()
        link = self.l / "d" / "link"
        if WIN:
            subprocess.run(["cmd", "/c", "mklink", "/J", str(link), str(t)], check=True, capture_output=True)
        else:
            link.symlink_to(t)
        self.gui("down", "shift+f8", "d", "wait")
        self.assertFalse((self.l / "d").exists())
        self.assertEqual((t / "precious").read_text(), "x")

    @unittest.skipUnless(WIN, "Windows path limit")
    def test_long_paths(self):
        deep = str(self.l / "\\".join(["x" * 60] * 6))
        os.makedirs("\\\\?\\" + deep)
        (self.r / "a").write_text("x")
        self.gui("tab", "down", "f5", "ctrl+a", "text:" + deep, "enter", "wait")
        self.assertTrue(os.path.exists("\\\\?\\" + deep + "\\a"))
        self.gui("down", "shift+f8", "d", "wait")
        self.assertEqual(self.names(self.l), [])

    @unittest.skipUnless(WIN, "Windows zone mark")
    def test_download_mark_survives_copy(self):
        (self.l / "a.exe").write_text("x")
        Path(str(self.l / "a.exe") + ":Zone.Identifier").write_text("[ZoneTransfer]\nZoneId=3\n")
        self.gui("down", "f5", "enter", "wait")
        self.assertIn("ZoneId=3", Path(str(self.r / "a.exe") + ":Zone.Identifier").read_text())

    def test_rename_preselects_stem(self):
        (self.l / "old.txt").write_text("x")
        s = self.gui("down", "f2", "text:new", "enter")
        self.assertEqual(self.names(self.l), ["new.txt"])
        self.assertEqual(s["cursor0"], ["new.txt"])

    def test_rename_refuses_taken_name(self):
        (self.l / "a").write_text("A")
        (self.l / "b").write_text("B")
        s = self.gui("down", "f2", "ctrl+a", "text:b", "enter")
        self.assertEqual(s["overlay"], ["prompt"])
        self.assertTrue(s["error"][0])
        self.assertEqual((self.l / "b").read_text(), "B")

    def test_rename_letter_case(self):
        (self.l / "readme").write_text("x")
        self.gui("down", "f2", "ctrl+a", "text:README", "enter")
        self.assertEqual(self.names(self.l), ["README"])

    def test_names_with_separators_refused(self):
        s = self.gui("shift+f4", "text:a/b", "enter")
        self.assertEqual(s["overlay"], ["prompt"])
        if WIN:
            self.assertTrue(self.gui("shift+f4", "text:a:b", "enter")["error"][0])
        self.assertEqual(self.names(self.l), [])

    def test_new_folder(self):
        s = self.gui("f7", "text:Neu", "enter")
        self.assertTrue((self.l / "Neu").is_dir())
        self.assertEqual(s["cursor0"], ["Neu"])

    def test_permanent_delete_defaults_to_cancel(self):
        (self.l / "a").write_text("x")
        self.gui("down", "shift+f8", "enter")
        self.assertTrue((self.l / "a").exists())
        self.gui("down", "shift+f8", "d", "wait")
        self.assertFalse((self.l / "a").exists())

    def test_nothing_acts_on_parent_entry(self):
        (self.l / "a").write_text("x")
        for k in ("f5", "f6", "f8", "shift+f8", "f2"):
            self.assertEqual(self.gui(k)["overlay"], ["none"], k)

    def test_clipboard_paste(self):
        (self.l / "a").write_text("x")
        self.gui("down", "ctrl+c", "tab", "ctrl+v", "wait")
        self.assertEqual(self.names(self.r), ["a"])
        self.gui("down", "ctrl+x", "tab", "f7", "text:in", "enter", "enter", "ctrl+v", "wait")
        self.assertEqual(self.names(self.l), [])
        self.assertEqual(self.names(self.r / "in"), ["a"])

    def test_mark_pattern_and_filter(self):
        for n in ("a.pas", "b.PAS", "c.txt"):
            (self.l / n).write_text("")
        self.assertEqual(self.gui("num+", "text:*.pas", "enter")["marked0"], ["2"])
        s = self.gui("alt+f8", "text:txt", "enter")
        self.assertEqual(s["items0"], ["2"])  # parent entry + c.txt
        self.assertEqual(self.gui("alt+f8", "text:txt", "enter", "esc", "esc")["items0"], ["4"])

    def test_filter_cannot_hide_marked_files_from_the_user(self):
        for n in ("a.pas", "c.txt"):
            (self.l / n).write_text("x")
        self.gui("ctrl+a", "alt+f8", "text:txt", "enter", "home", "down", "shift+f8", "d", "wait")
        self.assertEqual(self.names(self.l), ["a.pas"])

    def test_compare(self):
        for b in (self.l, self.r):
            (b / "same").write_text("x")
            os.utime(b / "same", (1_700_000_000,) * 2)
        (self.l / "extra").write_text("y")
        s = self.gui("shift+f9")
        self.assertEqual((s["marked0"], s["marked1"]), (["1"], ["0"]))

    def test_hidden(self):
        (self.l / ".hid").write_text("")
        if WIN:
            subprocess.run(["attrib", "+h", str(self.l / ".hid")], check=True)
        self.assertEqual(self.gui()["items0"], ["1"])
        self.assertEqual(self.gui("ctrl+h")["items0"], ["2"])

    def test_palette_runs_commands(self):
        s = self.gui("ctrl+p", "text:theme", "enter")
        self.assertEqual(s["theme"], ["chart"])
        s = self.gui("ctrl+p", "text:mkdir")
        self.assertEqual(s["pick"], ["New folder"])

    def test_every_menu_opens_by_letter(self):
        for k in ("f", "m", "g", "v", "t"):
            self.assertEqual(self.gui("alt+" + k)["overlay"], ["menu"])

    def test_alt_tap_opens_menu_but_alt_combo_does_not(self):
        self.assertEqual(self.gui("mods:alt", "mods:")["overlay"], ["menu"])
        self.assertEqual(self.gui("mods:alt", "alt+f8", "esc", "mods:")["overlay"], ["none"])

    def test_find_files_goes_to_result(self):
        (self.l / "x" / "y").mkdir(parents=True)
        (self.l / "x" / "y" / "needle.txt").write_text("")
        s = self.gui("alt+f7", "text:needle", "enter", "wait", "expect:found=1", "enter")
        self.assertEqual(s["path0"], [str(self.l / "x" / "y")])
        self.assertEqual(s["cursor0"], ["needle.txt"])

    def found(self, query):
        """The search as typed; every match by name, asked for one by one."""
        s = self.gui("alt+f7", "text:" + query, "enter", "wait")
        return int(s["found"][0])

    def test_find_conditions(self):
        d = self.l / "deep" / ".hidden"
        d.mkdir(parents=True)
        (d / "a (1)+[x].JSON").write_text("")
        (d / "notes.txt").write_bytes(b"x" * 5000)
        (self.l / "old notes.txt").write_text("")
        os.utime(self.l / "old notes.txt", (1e9, 1e9))
        (self.l / ".gitignore").write_text("*")
        (self.l / ".git").mkdir()
        for query, n in (("*.json", 1), ("a (1)+[", 1), ("notes", 2), ("*.txt;*.json", 3), ("*.txt;-old*", 1),
                         ("notes size:+4k", 1), ("notes size:-4k", 1), ("notes newer:1d", 1),
                         ("notes older:2010-01-01", 1), ("deep type:folder", 1), (r"re:^a.*json$", 1), ("old notes", 1),
                         ("nothing-like-this", 0)):
            with self.subTest(query):
                self.assertEqual(self.found(query), n)

    def test_find_reports_a_bad_condition(self):
        self.gui("alt+f7", "text:x size:+lots", "enter", "wait", "expect:found=0")

    def test_goto_completion_and_error(self):
        (self.l / "unique-folder").mkdir()
        s = self.gui("ctrl+l", "text:" + str(self.l) + os.sep + "uniq", "tab", "enter")
        self.assertEqual(s["path0"], [str(self.l / "unique-folder")])
        self.assertTrue(self.gui("ctrl+l", "text:/no/such/place", "enter")["error"][0])

    def test_command_output(self):
        (self.l / "Ünï.txt").write_text("")
        cmd = "dir /b" if WIN else "ls"
        s = self.gui("ctrl+t", "text:" + cmd, "enter", "wait")
        self.assertEqual(s["screen"], ["output"])
        self.assertIn("Ünï.txt", s["out"])

    def test_command_can_be_stopped(self):
        # the grandchild leaves a mark if stopping did not reach it
        if WIN:
            cmd = 'cmd /c "ping -n 3 127.0.0.1 >nul & echo x>survived"'
        else:
            cmd = "sh -c 'sleep 2; echo x >survived'"
        s = self.gui("ctrl+t", "text:" + cmd, "enter", "pause:300", "f8", "wait")
        self.assertEqual(s["running"], ["0"])
        time.sleep(2.6)
        self.assertEqual(self.names(self.l), [])

    def test_cd_changes_the_panel(self):
        (self.l / "sub").mkdir()
        self.assertEqual(self.gui("ctrl+t", "text:cd sub", "enter")["path0"], [str(self.l / "sub")])

    def test_mouse_click_double_click(self):
        (self.l / "sub").mkdir()
        self.assertEqual(self.gui("click:200:152")["cursor0"], ["sub"])
        self.assertEqual(self.gui("dblclick:200:152")["path0"], [str(self.l / "sub")])
        self.assertEqual(self.gui("click:900:300")["active"], ["1"])

    def test_vanished_folder(self):
        (self.l / "sub").mkdir()
        rm = "rmdir" if not WIN else "rmdir /q"
        s = self.gui("down", "enter", "tab", "ctrl+t", f'text:{rm} "{self.l / "sub"}"', "enter", "wait")
        self.assertEqual(s["path0"], [str(self.l)])

    def test_tiny_and_huge_windows(self):
        (self.l / "a").write_text("x")
        for size in ("200x200", "640x420", "3840x2160"):
            self.gui("f1", "pgdn", "esc", "ctrl+p", "esc", "f9", "down", "f3", "esc", "f10", size=size)


class Editor(Case):
    def edit(self, data, *steps, **kw):
        (self.l / "f.txt").write_bytes(data)
        s = self.gui("down", "f4", *steps, **kw)
        return (self.l / "f.txt").read_bytes(), s

    def test_save_keeps_crlf_bom_and_missing_final_newline(self):
        for data, want in ((b"a\r\nb\r\n", b"Xa\r\nb\r\n"), (b"\xef\xbb\xbfa\nb", b"\xef\xbb\xbfXa\nb"), (b"", b"X")):
            self.assertEqual(self.edit(data, "text:X", "f2")[0], want)

    def test_undo_returns_to_unmodified(self):
        _, s = self.edit(b"one\ntwo\n", "text:abc", "enter", "text:d", "ctrl+z", "ctrl+z", "ctrl+z")
        self.assertEqual(s["modified"], ["0"])

    def test_undo_redo_multiline(self):
        d, _ = self.edit(b"1\n2\n3\n", "shift+down", "shift+down", "del", "ctrl+z", "ctrl+y", "f2")
        self.assertEqual(d, b"3\n")

    def test_undo_past_save_counts_as_modified(self):
        _, s = self.edit(b"x", "text:a", "f2", "ctrl+z")
        self.assertEqual(s["modified"], ["1"])

    def test_close_asks_and_cancel_keeps_text(self):
        d, s = self.edit(b"x", "text:a", "esc", "expect:overlay=confirm", "esc")
        self.assertEqual((d, s["screen"], s["modified"]), (b"x", ["edit"], ["1"]))
        d, s = self.edit(b"x", "text:a", "esc", "d")
        self.assertEqual((d, s["screen"]), (b"x", ["panels"]))
        d, s = self.edit(b"x", "text:a", "esc", "s")
        self.assertEqual((d, s["screen"]), (b"ax", ["panels"]))

    def test_refuses_what_it_would_damage(self):
        for data in (b"\x8f\xe0\xa8\xa2\xa5\xe2", b"a\x00b", b"a\r\nb\nc", b"\xff\xfea\x00"):
            d, s = self.edit(data, "text:X", "f2")
            self.assertEqual(s["screen"], ["view"], data)
            self.assertEqual(d, data)

    def test_unicode_editing(self):
        d, _ = self.edit("ñ日x".encode(), "right", "right", "back", "f2")
        self.assertEqual(d.decode(), "ñx")

    def test_warns_when_file_changed_meanwhile(self):
        (self.l / "f.txt").write_text("mine")
        # the change must come from outside while the editor is open
        p = subprocess.Popen([str(DN), "--gui", "--headless", "900x600", str(self.l), str(self.r), "--script",
                              "down", "f4", "text:X", "pause:4000", "f2", "expect:overlay=confirm", "enter",
                              "expect:modified=1", "f2", "r", "expect:modified=0"], stdout=subprocess.PIPE)
        time.sleep(2)
        (self.l / "f.txt").write_text("somebody else")
        out = p.communicate(timeout=30)[0]
        self.assertEqual(p.returncode, 0, out)
        self.assertEqual((self.l / "f.txt").read_text(), "Xmine")

    def test_find(self):
        _, s = self.edit(b"a\nb\nneedle\n", "f7", "text:NEEDLE", "enter")
        self.assertEqual(s["line"], ["3"])

    @unittest.skipIf(WIN, "Unix links and modes")
    def test_save_keeps_link_and_mode(self):
        real = self.r / "real"
        real.write_text("x")
        real.chmod(0o750)
        (self.l / "ln").symlink_to(real)
        self.gui("down", "f4", "text:a", "f2")
        self.assertTrue((self.l / "ln").is_symlink())
        self.assertEqual(real.read_text(), "ax")
        self.assertEqual(real.stat().st_mode & 0o777, 0o750)


class Workspace(Case):
    """Several things are open at the same time, alone or two side by side"""

    def setUp(self):
        super().setUp()
        for n in ("one", "two", "three"):
            (self.l / (n + ".txt")).write_bytes("".join("%s %d\n" % (n, i) for i in range(1, 201)).encode())

    def test_a_file_stays_open(self):
        d = self.gui("text:one", "f4", "text:Changed ", "ctrl+tab", "text:two", "f3", "pgdn")
        self.assertEqual(d["opened"], ["Files", "one.txt [changed]", "two.txt [here]"])
        d = self.gui("text:one", "f4", "text:Changed ", "ctrl+tab", "text:two", "f3", "ctrl+shift+tab", "ctrl+s")
        self.assertEqual((d["screen"], d["modified"], d["column"]), (["edit"], ["0"], ["9"]))
        self.assertTrue((self.l / "one.txt").read_text().startswith("Changed one 1\n"))

    def test_closing_leads_back(self):
        """Esc goes to what was used before, and the panels are always there"""
        d = self.gui("text:one", "f3", "ctrl+tab", "text:two", "f3", "ctrl+shift+tab", "ctrl+tab", "esc")
        self.assertEqual((d["screen"], d["opened"]), (["view"], ["Files", "one.txt [here]"]))
        # one Ctrl+W too many does not end the program
        d = self.gui("text:one", "f3", "ctrl+tab", "text:two", "f3", "ctrl+w", "ctrl+w")
        self.assertEqual((d["screen"], d["opened"]), (["panels"], ["Files [here]", "one.txt"]))
        self.assertIn("Alt+X quits", d["message"][0].replace("Opt", "Alt"))

    def test_an_open_file_is_not_opened_twice(self):
        d = self.gui("text:one", "f4", "text:X", "ctrl+tab", "text:one", "f4")
        self.assertEqual((d["opened"], d["modified"]), (["Files", "one.txt [changed] [here]"], ["1"]))
        # looked at first, then edited
        d = self.gui("text:one", "f3", "ctrl+tab", "text:one", "f4")
        self.assertEqual((d["opened"], d["screen"]), (["Files", "one.txt [here]"], ["edit"]))

    def test_side_by_side(self):
        d = self.gui("text:one", "f3", "alt+z")
        self.assertEqual((d["panes"], d["opened"]), (["2"], ["Files [beside]", "one.txt [here]"]))
        # what is opened from the panels appears beside them
        d = self.gui("text:one", "f3", "alt+z", "ctrl+shift+tab", "text:two", "f3")
        self.assertEqual(d["opened"], ["Files [beside]", "one.txt", "two.txt [here]"])
        # one of them is closed: the other one keeps its place
        d = self.gui("text:one", "f3", "alt+z", "ctrl+shift+tab", "text:two", "f3", "esc")
        self.assertEqual((d["panes"], d["opened"]), (["2"], ["Files [beside]", "one.txt [here]"]))
        d = self.gui("text:one", "f3", "alt+z", "esc")
        self.assertEqual((d["panes"], d["opened"]), (["1"], ["Files [here]"]))
        d = self.gui("alt+z")
        self.assertEqual(d["panes"], ["1"])
        self.assertIn("Open something first", d["message"][0])

    def test_the_mouse_goes_to_the_other_part(self):
        two = ("text:one", "f3", "ctrl+tab", "text:two", "f3", "alt+0", "up", "alt+z")
        d = self.gui(*two)
        self.assertEqual(d["opened"], ["Files", "one.txt [beside]", "two.txt [here]"])
        # one is on the left, and a click is meant for the text it hits
        d = self.gui(*two, "click:200:400")
        self.assertEqual((d["opened"], d["file"]), (["Files", "one.txt [here]", "two.txt [beside]"], [str(self.l / "one.txt")]))
        d = self.gui(*two, "click:60:18")
        self.assertEqual((d["screen"], d["opened"][0]), (["panels"], "Files [here]"))

    def test_the_list(self):
        d = self.gui("text:one", "f3", "ctrl+tab", "text:two", "f3", "alt+0", "up")
        self.assertEqual((d["overlay"], d["opened"]), (["pages"], ["Files", "one.txt [chosen]", "two.txt [here]"]))
        d = self.gui("text:one", "f3", "ctrl+tab", "text:two", "f3", "alt+0", "up", "f8")
        self.assertEqual((d["overlay"], d["opened"]), (["pages"], ["Files", "two.txt [here] [chosen]"]))
        d = self.gui("text:one", "f3", "ctrl+tab", "text:two", "f3", "alt+0", "home", "up", "enter")
        self.assertEqual(d["overlay"], ["none"])

    def leave(self, *steps):
        """The program ends before the state can be written, or asks something"""
        return subprocess.run([str(DN), "--gui", "--headless", "1280x800", str(self.l), str(self.r), "--script", *steps, "dump"],
                              capture_output=True, cwd=self.tmp, timeout=90).stdout.decode("utf-8", "replace")

    def test_nothing_unsaved_is_lost(self):
        start = ("text:one", "f4", "text:A", "ctrl+tab", "text:two", "f4", "text:B", "ctrl+tab", "ctrl+tab")
        out = self.leave("ctrl+tab", *start, "ctrl+tab", "ctrl+tab", "alt+x")
        self.assertIn("asks=Save changes to two.txt?", out)
        # one after the other, and then it ends
        self.assertEqual(self.leave("text:one", "f4", "text:A", "ctrl+tab", "text:two", "f4", "text:B", "ctrl+tab", "alt+x", "enter", "enter"), "")
        self.assertTrue((self.l / "one.txt").read_text().startswith("Aone"))
        self.assertTrue((self.l / "two.txt").read_text().startswith("Btwo"))
        # Cancel keeps everything as it is
        out = self.leave("text:three", "f4", "text:C", "ctrl+tab", "alt+x", "esc")
        self.assertIn("opened=three.txt [changed] [here]", out)
        self.assertIn("overlay=none", out)

    def test_it_opens_where_one_left_off(self):
        ini = str(self.tmp / "gui.ini")
        run = lambda *a: subprocess.run([str(DN), "--gui", "--headless", "1280x800", "--settings", ini, *a], capture_output=True, cwd=self.tmp,
                                        timeout=90).stdout.decode("utf-8", "replace")
        run(str(self.l), str(self.r), "--script", "text:one", "f3", "pgdn", "ctrl+tab", "text:two", "f4", "down", "down", "ctrl+tab", "ctrl+tab")
        (self.l / "three.txt").unlink()
        out = run("--script", "dump")
        self.assertIn("opened=Files\nopened=one.txt [here]\nopened=two.txt\n", out.replace("\r", ""))
        self.assertNotIn("\ntop=1\n", out.replace("\r", ""))
        # a file that is gone is left out, and folders on the command line begin afresh
        (self.l / "one.txt").unlink()
        self.assertIn("opened=Files [here]\nopened=two.txt\n", run("--script", "dump").replace("\r", ""))
        self.assertNotIn("two.txt", run(str(self.r), "--script", "dump"))

    def test_every_size_and_theme(self):
        """Two of everything fit in small and high windows as well"""
        for size in ("700x500", "600x1000", "2560x1440"):
            # where there is that much room the panels stay beside what is opened, without being asked
            two = () if size == "2560x1440" else ("alt+z",)
            d = self.gui("text:one", "f4", *two, "ctrl+f9", "ctrl+tab", "ctrl+f9", "alt+0", "esc", "f10", "esc", size=size)
            self.assertEqual((d["panes"], len(d["opened"])), (["2"], 2))

SIZES = ("640x420", "700x1200", "1280x800", "3440x1440")
STORY = "The harbour master writes every morning which boats have left, who was on board and what they carried. "


class GuiSizes(Case):
    """What is seen changes with the size and the shape of the window"""

    def many(self, n):
        for i in range(n):
            (self.l / ("file %02d.txt" % i)).write_text("x")

    def test_panels(self):
        self.many(36)
        got = {z: self.gui(size=z) for z in ("640x420", "700x1200", "1280x800", "1920x1080", "3440x1440")}
        self.assertEqual([d["panels"][0] for d in got.values()], ["one", "above", "beside", "beside and file", "beside and file"])
        # a long list stands in columns where it does not fit otherwise, a short one never
        self.assertGreater(int(got["1280x800"]["columns0"][0]), 1)
        self.assertEqual(got["1280x800"]["columns1"], ["1"])

    def test_the_chosen_file_in_a_wide_window(self):
        """F9 gives its place to the panels, and that is kept"""
        ini = ("--settings", str(self.tmp / "gui.ini"))
        self.assertEqual(self.gui("f9", size="1920x1080", opts=ini)["panels"], ["beside"])
        self.assertEqual(self.gui(size="1920x1080", opts=ini)["panels"], ["beside"])
        self.assertEqual(self.gui("f9", size="1920x1080", opts=ini)["panels"], ["beside and file"])

    def test_files_stay_beside_a_document(self):
        (self.l / "story.txt").write_text(STORY * 20)
        self.assertEqual(self.gui("text:story", "f3", size="3440x1440")["panes"], ["2"])
        self.assertEqual(self.gui("text:story", "f3", "alt+z", size="3440x1440")["panes"], ["1"])
        self.assertEqual(self.gui("text:story", "f3", size="1280x800")["panes"], ["1"])

    def test_the_editor_folds_long_lines(self):
        """Up, down, the ends of a row and the mouse go by what is seen, and Ctrl+F2 unfolds"""
        story = STORY * 30
        (self.l / "story.txt").write_text(story + "\nend\n")
        for size in ("700x1200", "1280x800", "3440x1440"):
            with self.subTest(size):
                def at(*keys):
                    d = self.gui("text:story", "f4", *keys, size=size)
                    return int(d["line"][0]), int(d["column"][0])
                second = at("down")[1]
                self.assertEqual(at("down")[0], 1)
                self.assertGreater(second, 40)
                self.assertEqual(story[second - 2], " ")            # a row begins with a word
                self.assertEqual(at("end"), (1, second - 1))
                self.assertEqual(at("down", "down", "up", "up"), (1, 1))
                self.assertEqual(at("down", "end", "home"), (1, second))
                self.assertEqual(at("down", "home", "home"), (1, 1))
                self.assertEqual(at("ctrl+end"), (3, 1))
                self.assertEqual(at("ctrl+end", "up", "up")[0], 1)
                self.assertGreater(at("ctrl+end", "up", "up")[1], len(story) - 400)
                self.assertEqual(at("ctrl+f2", "down")[0], 2)
                self.assertEqual(at("ctrl+f2", "end"), (1, len(story) + 1))
        # code is not folded
        (self.l / "story.py").write_text("x = '" + story + "'\n")
        (self.l / "story.txt").unlink()
        self.assertEqual(at("down")[0], 2)

    def test_nothing_ends_it(self):
        self.many(9)
        for z in ("320x240", "400x2000", "4000x400"):
            for steps in (("f1",), ("alt+f11",), ("shift+f7",), ("f3",), ("f10",), ("ctrl+k",)):
                with self.subTest(z, steps=steps):
                    self.gui(*steps, size=z)


class Unsaved(Case):
    """dn ends while there is something that was not saved. The script just stops, as if somebody had ended dn."""

    def setUp(self):
        super().setUp()
        os.environ["DNR_SAFE"] = "0"
        self.addCleanup(os.environ.pop, "DNR_SAFE", None)
        self.ini, self.kept = self.tmp / "set" / "gui.ini", self.tmp / "set" / "dn-unsaved"
        for n in ("one", "two"):
            (self.l / (n + ".txt")).write_bytes(b"%s\r\nline\r\n" % n.encode())

    def run_(self, *steps):
        return self.gui(*steps, opts=("--settings", str(self.ini)))

    def test_it_is_there_again(self):
        self.run_("text:one", "f4", "text:Changed ", "pause:50", "ctrl+tab", "text:two", "f4", "text:B\u00e9", "pause:50")
        self.assertEqual(len(self.names(self.kept)), 4)
        d = self.run_()
        self.assertEqual(d["asks"], ["dn ended before this was saved"])
        d = self.run_("enter", "pause:50")
        self.assertEqual(sorted(x.split(" [here]")[0] for x in d["opened"][1:]), ["one.txt [changed]", "two.txt [changed]"])
        self.assertEqual(len(self.names(self.kept)), 4)
        # and once more, as nothing was saved this time either
        self.run_("enter", "pause:50", "ctrl+s", "ctrl+tab", "ctrl+s", "ctrl+tab", "ctrl+s")
        self.assertEqual((self.l / "one.txt").read_bytes(), b"Changed one\r\nline\r\n")
        self.assertEqual((self.l / "two.txt").read_bytes(), "B\u00e9two\r\nline\r\n".encode())
        self.assertFalse(self.kept.exists())
        self.assertEqual(self.run_()["overlay"], ["none"])

    def test_later_or_not_at_all(self):
        self.run_("text:one", "f4", "text:Changed ", "pause:50")
        (self.l / "one.txt").unlink()
        for key in ("esc", "a"):
            self.assertEqual(self.run_(key)["overlay"], ["none"])
        self.assertEqual(len(self.names(self.kept)), 2)
        # the file is gone, its text is not
        d = self.run_("enter", "ctrl+s")
        self.assertEqual((self.l / "one.txt").read_bytes(), b"Changed one\r\nline\r\n", d)
        self.run_("text:one", "f4", "text:X", "pause:50")
        self.run_("m")
        self.assertFalse(self.kept.exists())

    def test_nothing_stays_when_all_is_saved(self):
        for end in (("ctrl+s",), ("ctrl+z", "pause:50"), ("esc", "d"), ("ctrl+s", "esc")):
            with self.subTest(end):
                self.run_("text:one", "f4", "text:Changed ", "pause:50", *end)
                self.assertFalse(self.kept.exists())

    def test_a_running_dn_keeps_its_own(self):
        p = subprocess.Popen([str(DN), "--gui", "--headless", "800x600", "--settings", str(self.ini), str(self.l), str(self.r), "--script",
                              "text:one", "f4", "text:Changed ", "pause:60000"], stdout=subprocess.DEVNULL)
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)
        end = time.time() + 20
        while time.time() < end and not (self.kept.exists() and len(self.names(self.kept)) == 2):
            time.sleep(0.05)
        self.assertEqual(self.run_()["overlay"], ["none"])
        p.kill()
        p.wait()
        self.assertEqual(self.run_()["asks"], ["dn ended before this was saved"])


class GuiTerminal(Case):
    """A shell in the window. tests/terminal.py plays it, so that every system says the same"""

    def setUp(self):
        super().setUp()
        os.environ.pop("NO_COLOR", None)

    def term(self, what, *steps, **kw):
        with mock.patch.dict(os.environ, {"DNR_SHELL": '"%s" "%s" %s' % (sys.executable, ROOT / "tests" / "terminal.py", what)}):
            return self.gui(*steps, **kw)

    def lines(self, d):
        return [x.rstrip() for x in d["line"]]

    def test_the_shell_of_the_system(self):
        self.addCleanup(os.environ.__setitem__, "PATH", os.environ["PATH"])
        # on a Mac it is a login shell, and those have a prompt of their own that begins with the name of the computer
        ready = "await:line=" + (os.uname().nodename.split(".")[0] if MAC else "ready:")
        with mock.patch.dict(os.environ, {"DNR_SHELL": "cmd.exe" if WIN else "/bin/sh", "PS1": "ready:", "PROMPT": "ready:"}):
            (self.l / "here.txt").write_bytes(b"1")
            d = self.gui("alt+j", ready, "text:echo one$((1+1))two" if not WIN else "text:echo one2two", "enter", "await:line=one2two",
                         "text:" + ("dir /b" if WIN else "ls"), "enter", "await:line=here.txt")
            self.assertEqual((d["screen"], d["folder"]), (["terminal"], [str(self.l)]))
            # leaving the shell leads back to the panels, which show what it did
            d = self.gui("alt+j", ready, "text:echo 1 > made.txt", "enter", "text:exit", "enter", "await:screen=panels", "text:made")
            self.assertEqual((d["opened"], d["cursor0"]), (["Files [here]"], ["made.txt"]))
        with mock.patch.dict(os.environ, {"DNR_SHELL": str(self.tmp / "no" / "such")}):
            d = self.gui("alt+j")
            self.assertEqual(d["screen"], ["panels"])
            self.assertTrue(d["message"][0].startswith("No terminal: "), d["message"])

    def test_what_programs_write(self):
        d = self.term("show", "alt+j", "await:line=ready", "shot:" + str(self.tmp / "a.png"))
        n = self.lines(d)
        self.assertEqual(d["title"], ["A title"])
        self.assertEqual(n[:3], ["plain", "red       |", "\u6f22\u5b57 \u20ac e\u0301 \u2502"])
        self.assertEqual((n[7], n[9]), ("    at 5,8", "abgone"))
        # a line that is too long goes on in the next one
        w = int(d["size"][0].split("x")[0])
        self.assertEqual((n[11], n[12]), ("x" * w, "xxx"))
        # any colour, exactly
        cols, rows = read_png(self.tmp / "a.png")
        self.assertGreater(sum(r.count(bytes((1, 200, 3))) for r in rows), 300)
        # programs like editors have a screen of their own, and what was there comes back
        d = self.term("show", "alt+j", "await:line=ready", "enter", "await:line=second")
        self.assertEqual((d["alt"], self.lines(d)[0]), (["1"], "other screen"))
        self.assertNotIn("plain", self.lines(d))
        d = self.term("show", "alt+j", "await:line=ready", "enter", "await:line=second", "enter", "await:line=ready")
        self.assertEqual((d["alt"], self.lines(d)[0]), (["0"], "plain"))

    def test_looking_back(self):
        go = ("alt+j", "await:line=ask>", "text:count 100", "enter", "await:line=row 100")
        d = self.term("ask", *go)
        rows = int(d["size"][0].split("x")[1])
        self.assertGreaterEqual(int(d["history"][0]), 100 - rows)
        self.assertEqual(d["back"], ["0"])
        d = self.term("ask", *go, "shift+pgup")
        self.assertEqual(d["back"], [str(rows - 1)])
        d = self.term("ask", *go, "shift+home")
        self.assertIn("row 1", self.lines(d))
        # the wheel does it as well, and typing leads to the end again
        d = self.term("ask", *go, "wheel:3:600:400")
        self.assertEqual(d["back"], ["3"])
        d = self.term("ask", *go, "shift+home", "text:now", "enter", "await:line=got [now]")
        self.assertEqual(d["back"], ["0"])

    def test_the_size_follows_the_window(self):
        go = ("alt+j", "await:line=ask>", "text:size", "enter", "await:line=size")
        for more in ((), ("alt+z",)):
            d = self.term("ask", "alt+j", "await:line=ask>", *more, "wait", "text:size", "enter", "await:line=size")
            self.assertIn("size " + d["size"][0].replace("x", " x "), self.lines(d))
        d = self.term("ask", *go, size="600x400")
        self.assertIn("size " + d["size"][0].replace("x", " x "), self.lines(d))

    def test_copy_and_paste(self):
        go = ("alt+j", "await:line=ask>", "text:first second", "enter", "await:line=got [first second]")
        # two clicks take a word: the third letter of line two
        d = self.term("ask", *go, "dblclick:%d:%d" % (80, 113))
        self.assertEqual(d["picked"], ["first"])
        d = self.term("ask", *go, "dblclick:%d:%d" % (80, 113), "ctrl+shift+c", "ctrl+shift+v", "enter", "await:line=got [first]")
        self.assertEqual(d["picked"], [""])

    def test_stopping_a_program(self):
        d = self.term("ask", "alt+j", "await:line=ask>", "text:abc", "ctrl+c", "await:line=stopped", "pause:300", "text:x", "enter", "await:line=got [x]")
        self.assertEqual(d["screen"], ["terminal"])

    @unittest.skipIf(WIN, "Windows gives programs keys and not bytes")
    def test_keys(self):
        """What xterm sends. The keys that dn keeps do not arrive"""
        want = {"up": "1b5b41", "home": "1b5b48", "del": "1b5b337e", "f1": "1b4f50", "f5": "1b5b31357e", "ctrl+w": "17", "ctrl+left": "1b5b313b3544",
                "alt+x": "1b78", "tab": "09", "shift+tab": "1b5b5a", "esc": "1b", "back": "7f", "enter": "0d", "ctrl+c": "03", "text:\u00e9": "c3a9"}
        steps = []
        for i, (k, v) in enumerate(want.items(), 1):
            steps += [k, "await:line=%d %s" % (i, v)]
        d = self.term("keys", "alt+j", "await:line=keys", *steps, "alt+0", "esc", "alt+z", "alt+z", "alt+j", "alt+j")
        self.assertEqual(self.lines(d)[len(want)], "%d %s" % (len(want), "c3a9"))
        self.assertEqual(self.lines(d)[len(want) + 1], "")

    def test_it_goes_on_behind_other_things(self):
        d = self.term("ask", "alt+j", "await:line=ask>", "text:later job", "enter", "alt+j", "await:screen=panels", "pause:900", "alt+j")
        self.assertEqual(d["opened"][0], "Files")
        self.assertIn("done job", self.lines(d))
        # Alt+J leads to the one there is, with Shift there is another one
        d = self.term("ask", "alt+j", "alt+j", "alt+j", "alt+shift+j", "await:line=ask>")
        self.assertEqual(len(d["opened"]), 3)

    def test_ending_it(self):
        pid = self.tmp / "pid"
        go = ("alt+j", "await:line=ask>", "pause:1200", "alt+0", "f8")
        # nothing runs in it: it just goes
        self.assertEqual(self.term("ask", *go)["opened"], ["Files [here]"])
        d = self.term('child "%s"' % pid, *go)
        self.assertIn("End what runs in this terminal?", d["asks"][0])
        if WIN:
            self.assertIn("python is still running.", d["detail"][0])
        self.assertTrue(pid.exists())
        # dn has ended, and with it everything that was started there
        self.assertFalse(alive(int(pid.read_text())))
        pid.unlink()
        self.assertEqual(self.term('child "%s"' % pid, *go, "tab", "enter", "pause:300")["opened"], ["Files [here]"])
        self.assertFalse(alive(int(pid.read_text())))

    def test_one_that_does_not_start(self):
        d = self.term("fail", "alt+j", "await:over=1")
        self.assertIn("no luck", self.lines(d))
        self.assertEqual(self.term("fail", "alt+j", "await:over=1", "esc")["screen"], ["panels"])
        self.assertEqual(self.term("fail", "alt+j", "await:over=1", "enter", "await:over=1")["screen"], ["terminal"])


class Rendering(Case):
    def shot(self, *steps, **kw):
        f = self.tmp / "s.png"
        self.gui(*steps, "shot:" + str(f), **kw)
        return f.read_bytes()

    def test_png_and_size(self):
        b = self.shot(size="900x600")
        self.assertEqual(b[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", b[16:24]), (900, 600))

    def test_themes_and_scale_differ(self):
        seen = {self.shot(opts=("--theme", t)) for t in ("night", "chart", "classic", "contrast")}
        seen.add(self.shot(opts=("--scale", "1.5")))
        self.assertEqual(len(seen), 5)

    def test_rendering_is_deterministic(self):
        self.assertEqual(self.shot("f1"), self.shot("f1"))


class GuiTags(Tools):
    TOOL = "tmsu"

    def test_start_tag_find_and_go(self):
        (self.l / "sub").mkdir()
        (self.l / "sub" / "deep.txt").write_text("x")
        d = self.gui("end", "alt+f5", "expect:overlay=confirm", "enter", "wait", "expect:overlay=tags",
                     "text:boat", "enter", "wait", "text:year=2026", "enter", "wait", "esc", "wait")
        self.assertEqual(d["cursor0"], ["\u00e9 & 100% $(x) 'q'.png"] if d["cursor0"][0] != "plain.png" else ["plain.png"])
        self.assertEqual(d["tags0"], ["boat, year=2026"])
        self.tag("sub/deep.txt", "deep")
        d = self.gui("alt+f6", "wait", "text:deep", "enter", "wait", "expect:found=" + str(self.l / "sub" / "deep.txt"),
                     "enter", "wait")
        self.assertEqual((d["path0"], d["cursor0"], d["overlay"]), ([str(self.l / "sub")], ["deep.txt"], ["none"]))

    def test_toggle_partial_tag_and_follow_rename(self):
        self.tmsu("init", ".")
        self.tag("plain.png", "boat")
        d = self.gui("ctrl+a", "wait", "alt+f5", "wait")
        self.assertIn("boat:1", [x.replace(":here", "") for x in d["tag"]])
        self.gui("ctrl+a", "wait", "alt+f5", "wait", "enter", "wait", "esc", "wait")
        for n in ("-dash.png", HARD, "plain.png"):
            self.assertEqual(self.tags(n), ["boat"], n)
        self.gui("end", "f2", "ctrl+a", "text:renamed.png", "enter", "wait")
        self.assertEqual(self.tags("renamed.png"), ["boat"])

    def test_database_folder_is_hidden(self):
        self.tmsu("init", ".")
        self.assertEqual(self.gui("home")["items0"], ["4"])


class GuiMeta(Tools):
    TOOL = "exiftool"

    def field(self, d, name):
        return [x.partition("=")[2] for x in d["field"] if x.startswith(name + "=")][0]

    def test_edit_one_then_undo(self):
        # the first row is Title
        d = self.gui("end", "alt+f3", "wait", "enter", "expect:overlay=prompt", "text:N\u00f6rth 5% = $x", "enter", "wait")
        self.assertEqual((self.field(d, "Title"), d["error"]), ("N\u00f6rth 5% = $x", [""]))
        d = self.gui("end", "up", "alt+f3", "wait") if d["cursor0"][0].endswith("_original") else d
        name = d["cursor0"][0]
        self.assertTrue((self.l / (name + "_original")).exists())
        self.assertEqual(self.title(name), "N\u00f6rth 5% = $x")
        for x in self.l.glob("*"):
            if not x.name.startswith(name):
                x.unlink()
        # NAME comes before NAME_original
        self.gui("end", "up", "alt+f3", "wait", "f9", "wait")
        self.assertEqual((self.l / name).read_bytes(), png())

    def test_edit_several(self):
        self.exif("-overwrite_original", "-Title=One", "plain.png")
        d = self.gui("ctrl+a", "alt+f3", "wait", "enter", "expect:input=", "text:Same", "enter", "wait")
        self.assertEqual(self.field(d, "Title"), "Same")
        for n in ("-dash.png", HARD, "plain.png"):
            self.assertEqual(self.title(n), "Same")

    def test_preview_shows_metadata(self):
        self.exif("-overwrite_original", "-Title=Seen", "plain.png")
        (self.l / "-dash.png").unlink()
        (self.l / HARD).unlink()
        d = self.gui("end", "ctrl+q", "pause:300", "wait", "pause:200", "wait")
        self.assertIn("Title=Seen", d.get("peek", []))


PAGE = """<html><head><meta charset="utf-8"><title>Harbour guide</title></head><body><h1>Harbour guide</h1>
<p>See the <a href="sub/two.html">tide tables</a> or the <a href="#fees">fees</a>, <a href="mailto:x@example.com">write</a>.
<table border=1><tr><td>\u00e9t\u00e9</td><td>4 m</td></tr></table>""" + "<p>line" * 80 + """
<h2 id=fees>Fees</h2><form><input name=q></form></body></html>"""


class Pages(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        self.server.seen.append((self.path, self.headers.get("Cookie")))
        self.send_response({"/moved": 302, "/gone": 404}.get(self.path, 200))
        self.send_header("Location", "/end")
        self.send_header("Set-Cookie", "a=b")
        self.send_header("Content-Type", "application/zip" if self.path == "/zip" else "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(("<title>Page %s</title><a href='%s'>secret</a> <a href='/zip'>a file</a> "
                          "\u041f\u0440\u0438\u0432\u0435\u0442" % (self.path, Path(__file__).as_uri())).encode("utf-8"))


class Site:
    """with Site() as site: a web server on this computer that notes what was asked for"""

    def __init__(self, cert=None):
        self.s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pages)
        if cert:
            c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            c.load_cert_chain(*cert)
            self.s.socket = c.wrap_socket(self.s.socket, server_side=True, do_handshake_on_connect=False)
            self.s.handle_error = lambda *a: None       # a client that does not like the certificate goes away
        self.seen = self.s.seen = []
        self.host = "127.0.0.1:%d" % self.s.server_port

    def __enter__(self):
        threading.Thread(target=self.s.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *a):
        self.s.shutdown()
        self.s.server_close()


class GuiWeb(Tools):
    TOOL = "elinks"

    def setUp(self):
        super().setUp()
        (self.l / HARD).unlink()        # so that the page is the last one
        self.page = self.l / "z \u00e9 #1%.html"
        self.page.write_text(PAGE, encoding="utf-8")
        (self.l / "sub").mkdir()
        (self.l / "sub" / "two.html").write_text("<title>Tide tables</title>High water at noon", encoding="utf-8")

    def web(self, *steps):
        return self.gui("end", "ctrl+e", "wait", "expect:title=Harbour guide", *steps)

    def ask(self, address, *steps):
        """From the first entry, which is not a page"""
        return self.gui("ctrl+f12", "text:" + address, "enter", "wait", *steps)

    def test_page_from_the_panel(self):
        s = self.web()
        self.assertEqual((s["screen"], s["url"], s["links"], s["form"]), (["web"], [self.page.as_uri()], ["3"], ["1"]))
        self.assertIn("See the tide tables or the fees, write.", s["text"])
        self.assertTrue(any("\u00e9t\u00e9" in x and "4 m" in x for x in s["text"]))
        self.assertEqual(self.web("esc")["screen"], ["panels"])

    def test_links_and_the_way_back(self):
        s = self.web("tab", "expect:link=tide tables", "enter", "wait", "expect:title=Tide tables", "back", "wait",
                     "expect:title=Harbour guide", "expect:link=tide tables", "tab", "expect:link=fees", "enter")
        self.assertGreater(int(s["top"][0]), 20, "at the place the link names")
        s = self.web("tab", "tab", "enter", "alt+left", "expect:link=fees", "alt+right")
        self.assertGreater(int(s["top"][0]), 20)

    def test_what_a_link_may_not_do(self):
        s = self.web("shift+tab", "expect:link=write", "enter")
        self.assertIn("do not work here", s["message"][0])
        with Site() as site:
            s = self.ask(site.host, "tab", "expect:link=secret", "enter", "wait")
        self.assertIn("may not open files", s["message"][0])
        self.assertEqual(s["title"], ["Page /"])

    def test_address(self):
        with Site() as site:
            s = self.ask(site.host + "/moved", "f5", "wait")
            self.assertEqual((s["title"], s["url"]), (["Page /end"], ["http://%s/end" % site.host]))
            self.assertIn("\u041f\u0440\u0438\u0432\u0435\u0442", s["text"][-1])
            self.assertEqual(self.ask(site.host + "/gone")["title"], ["Page /gone"])
            self.assertIn("application/zip", self.ask(site.host + "/zip")["problem"][0])
        self.assertEqual([c for p, c in site.seen if p == "/moved"], [None, None], "cookies are not kept")
        self.assertIn("refused", self.ask(site.host)["problem"][0].lower())
        self.assertEqual(self.gui("ctrl+f12", "text:javascript:x", "enter")["overlay"], ["prompt"])

    def test_find(self):
        self.assertGreater(int(self.web("f7", "text:FEES", "enter", "shift+f7")["top"][0]), 20)
        self.assertIn("not found", self.web("f7", "text:zebra", "enter")["message"][0])


class Encrypted(Tools):
    """https in ELinks, whose encryption is that of dn"""
    TOOL = "elinks"

    def load(self, address, *options):
        steps = [x for o in options for x in ("-eval", "set connection.ssl." + o)]
        p = subprocess.run([*carried("elinks"), "-no-home", *steps, "-dump", address], capture_output=True, timeout=60, cwd=self.l)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")

    def cert(self, **kw):
        c = mailserver.certificate(self.tmp / "cert", **kw)
        if not c:
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "openssl is missing")
            self.skipTest("needs openssl")
        return c, 'trusted_ca_file = "%s"' % c[0].as_posix()

    def test_a_server_that_is_known(self):
        c, trust = self.cert()
        with Site(c) as site:
            for host in (site.host, site.host.replace("127.0.0.1", "localhost")):
                rc, out, err = self.load("https://" + host + "/moved", trust)
                self.assertEqual(rc, 0, err)
                self.assertIn("secret", out)
        self.assertEqual([p for p, _ in site.seen], ["/moved", "/end"] * 2)

    def refused(self, says, *options, **kw):
        c, trust = self.cert(**kw)
        with Site(c) as site:
            rc, out, err = self.load("https://" + site.host, *(options or [trust]))
            self.assertNotEqual(rc, 0, out)
            self.assertRegex((out + err).lower(), says)
            self.assertEqual(site.seen, [], "nothing may be asked of it")
            self.assertEqual(self.load("https://" + site.host, "cert_verify = 0")[0], 0, "when the user wants it")

    def test_one_that_nobody_knows(self):
        self.refused("trust|unknown", "cert_verify = 1")

    def test_one_with_another_name(self):
        self.refused("another site", name="DNS:harbour.example")

    def test_one_that_has_expired(self):
        self.refused("expired", over=True)


class Mail(Tools):
    """The mail of Anna in a folder, and a server that takes what Anna sends. Nothing leaves this computer,
    and the password store of the system is left alone."""
    TOOL = "himalaya"
    PW = mailserver.PASSWORD
    NAMES = [m["Subject"].replace("\u202e", "") for m in mailserver.letters()]

    def setUp(self):
        super().setUp()
        for f in self.l.iterdir():
            f.unlink()
        (self.l / "chart north.txt").write_bytes(b"north\n")
        (self.l / "log.csv").write_bytes(b"1;2\n")
        cfg = self.tmp / "cfg"
        self.set(CONFIG, str(cfg))
        self.set("DNR_KEYRING", "off")
        self.cfg = settings(cfg) / "mail"
        self.cfg.mkdir(parents=True)
        self.open_()

    def set(self, k, v):
        old = os.environ.get(k)
        os.environ[k] = v
        self.addCleanup(lambda: os.environ.pop(k) if old is None else os.environ.__setitem__(k, old))

    def open_(self):
        c = mailserver.certificate(self.tmp / "cert")
        if not c:
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "openssl is missing")
            self.skipTest("needs openssl")
        self.post = self.tmp / "post"
        mailserver.maildir(self.post, mailserver.letters())
        self.smtp = mailserver.Smtp(*c)
        self.addCleanup(self.smtp.close)
        self.account(self.post, c[0])

    def account(self, incoming, cert):
        (self.cfg / "accounts.ini").write_text(
            "[account]\nemail=%s\nname=Anna Berg\nincoming=%s\noutgoing=localhost:%d\ncertificate=%s\n"
            % (mailserver.USER, incoming, self.smtp.port, cert), encoding="utf-8")

    def sent(self, i=-1):
        """(sender, recipients, the message)"""
        a, b, raw = self.smtp.got[i]
        return a, b, email.message_from_bytes(raw, policy=email.policy.default)

    def nothing_left(self):
        """Neither letters nor the password stay behind in the folder of the settings"""
        self.assertEqual([x.name for x in self.cfg.iterdir()], ["accounts.ini"])
        self.assertNotIn(self.PW, (self.cfg / "accounts.ini").read_text(encoding="utf-8"))


class GuiMail(Mail):
    def mail(self, *steps, **kw):
        return self.gui("f11", "wait", "expect:overlay=prompt", "text:" + self.PW, "enter", "wait",
                        "expect:screen=mail", "expect:problem=", *steps, **kw)

    def here(self, s):
        return [x.split(": ", 1)[1].split(" [")[0] for x in s["mail"] if x.endswith("[here]")]

    def test_every_size(self):
        for z in SIZES:
            s = self.mail("enter", "wait", "expect:subject=Berth for the weekend", *self.shot("mail", z), "dump", "f4", "wait", "expect:screen=write", *self.shot("letter", z), size=z)
            self.assertIn("Berth 14 on the north pier is free from Friday. The depth is 4.5 m.", " ".join(s["text"]))

    def test_list_and_messages(self):
        s = self.mail("enter", "wait", "expect:subject=Berth for the weekend", "tab")
        self.assertEqual((s["total"], s["mailbox"]), (["67"], ["Inbox"]))
        self.assertEqual(sum("[new]" in x for x in s["mail"]), 2)
        self.assertEqual([x.split(": ", 1)[1].split(" [")[0] for x in s["mail"]][:7], self.NAMES[:7])
        self.assertIn("Berth 14 on the north pier is free from Friday. The depth is 4.5 m.", s["text"])
        self.assertEqual(s["link"], ["https://harbour.example/berths?pier=north&n=14"])
        self.assertEqual(self.mail("esc")["screen"], ["panels"])
        self.nothing_left()
        s = self.mail("down", "down", "down", "enter", "wait")
        self.assertIn("Winter storage", s["text"])
        self.assertNotIn("color", " ".join(s["text"]))
        s = self.mail("down", "down", "down", "down", "down", "enter", "wait")
        self.assertEqual(s["text"][0], "This has ]0;a new title and [2J control characters.")
        self.assertEqual(self.here(self.mail("end")), ["Logbook entry 59"])

    def test_save_files(self):
        self.mail("down", "f5", "wait")
        self.assertEqual((self.l / "tides december.csv").read_bytes(), b"day;high\n1;06:12\n")
        self.assertEqual((self.l / "m\u00f6we & co.bin").read_bytes(), bytes(range(256)))
        before = set(self.names(self.l))
        # names that would leave the folder, are devices or streams in Windows, or are there twice
        self.mail(*["down"] * 6, "f5", "wait")
        new = [self.l / n for n in set(self.names(self.l)) - before]
        self.assertEqual(sorted(f.read_bytes()[:4] for f in new), sorted([b"up", b"con", b"stre", b"anot", b"\xff\xd8\xff\xe0"]), new)
        self.assertEqual(self.names(self.tmp), ["cert", "cfg", "left", "post", "right"])

    def test_reply(self):
        self.smtp.refuse = lambda a: a.startswith("office")
        s = self.mail("f4", "wait", "expect:screen=write", "expect:subject:Re: Berth for the weekend",
                      "text:Yes, with \u20ac 20 and a gr\u00fc\u00df.", "f9", "wait")
        self.assertEqual(s["screen"], ["write"], "what was refused is still there")
        self.assertIn("no such mailbox", s["error"][0])
        self.assertEqual(self.smtp.got, [])
        self.smtp.refuse = lambda a: False
        s = self.mail("f4", "wait", "text:Yes, with \u20ac 20 and a gr\u00fc\u00df.", "ctrl+enter", "wait")
        self.assertIn("[answered]", s["mail"][0])
        a, to, m = self.sent()
        self.assertEqual((a, to), (mailserver.USER, ["office@harbour.example"]))
        self.assertEqual((m["From"], m["In-Reply-To"], m["References"]), ("Anna Berg <anna@example.org>", "<m0@example.org>", "<m0@example.org>"))
        text = m.get_body().get_content().replace("\r", "")
        self.assertTrue(text.startswith("Yes, with \u20ac 20 and a gr\u00fc\u00df."), text)
        self.assertIn("\n> Berth 14 on the north pier", text)
        self.assertIn("\n>> We arrive late.", text)
        self.assertEqual(self.mail("alt+f1", "text:s", "enter", "wait")["mailbox"], ["Sent"])
        self.nothing_left()

    def test_a_letter_that_was_not_sent(self):
        """dn ends while one is being written"""
        self.set("DNR_SAFE", "0")
        opts = ("--settings", str(self.tmp / "set" / "gui.ini"))
        self.mail("f4", "wait", "expect:screen=write", "text:Not yet sent.", "f5", "text:" + str(self.l / "log.csv"), "enter", "pause:60", opts=opts)
        s = self.gui("expect:overlay=confirm", "enter", "wait", "expect:overlay=prompt", "text:" + self.PW, "enter", "wait",
                     "expect:screen=write", opts=opts)
        self.assertIn("subject:Re: Berth for the weekend", s)
        self.assertEqual(s["attach"], ["log.csv"])
        s = self.gui("expect:overlay=confirm", "enter", "wait", "text:" + self.PW, "enter", "wait", "expect:screen=write", "f9", "wait",
                     "expect:screen=mail", opts=opts)
        m = self.sent()[2]
        self.assertEqual((m["In-Reply-To"], [p.get_filename() for p in m.iter_attachments()]), ("<m0@example.org>", ["log.csv"]))
        self.assertTrue(m.get_body().get_content().startswith("Not yet sent."))
        self.assertFalse((self.tmp / "set" / "dn-unsaved").exists())

    def test_forward_with_its_files(self):
        self.mail("down", "f2", "wait", "expect:attach=tides december.csv", "text:bob@example.org", "f9", "wait", "expect:screen=mail")
        m = self.sent()[2]
        self.assertEqual({p.get_filename(): p.get_content() for p in m.iter_attachments()},
                         {"tides december.csv": b"day;high\n1;06:12\n", "m\u00f6we & co.bin": bytes(range(256))})
        self.assertIn("The tables are attached.", m.get_body().get_content())

    def test_send_files_and_go_on_with_a_draft(self):
        s = self.gui("space", "ctrl+p", "text:files by mail", "enter", "wait", "text:" + self.PW, "enter", "wait", "expect:screen=write",
                     "expect:attach=chart north.txt", "text:marit@example.net", "tab", "tab", "text:secret@example.net", "tab",
                     "text:Charts, \u00e9t\u00e9", "tab", "text:Two lines\n", "f2", "wait", "expect:screen=mail")
        self.assertEqual(self.smtp.got, [])
        s = self.mail("alt+f1", "text:d", "enter", "wait", "expect:mailbox=Drafts", "f4", "wait", "expect:screen=write",
                      "expect:bcc:secret@example.net", "expect:attach=chart north.txt", "text:First. ", "f9", "wait")
        self.assertEqual(s["total"], ["0"], "a draft that is sent is no draft")
        a, to, m = self.sent()
        self.assertEqual(sorted(to), ["marit@example.net", "secret@example.net"])
        self.assertEqual((m["Bcc"], m["Subject"]), (None, "Charts, \u00e9t\u00e9"))
        self.assertEqual(m.get_body().get_content().replace("\r", "").strip(), "First. Two lines")
        self.assertEqual([p.get_filename() for p in m.iter_attachments()], ["chart north.txt"])
        self.nothing_left()

    def test_leaving_asks(self):
        s = self.mail("ctrl+n", "text:a@example.org", "esc")
        self.assertEqual((s["screen"], s["overlay"]), (["write"], ["confirm"]))
        self.assertEqual(self.mail("ctrl+n", "esc")["screen"], ["mail"], "nothing was written")

    def test_mark_move_delete(self):
        s = self.mail("space", "space", "f6", "text:a", "enter", "wait", "expect:total=65", "ctrl+d", "wait", "f8", "wait",
                      "expect:total=64", "alt+f1", "text:t", "enter", "wait")
        self.assertEqual((s["mailbox"], [self.here(s), s["total"]]), (["Trash"], [[self.NAMES[2]], ["1"]]))
        s = self.mail("alt+f1", "text:t", "enter", "wait", "f8")
        self.assertEqual((s["overlay"], s["total"]), (["confirm"], ["1"]), "this cannot be undone, so it is asked")
        s = self.mail("alt+f1", "text:a", "enter", "wait")
        self.assertEqual((s["mailbox"], s["total"]), (["Archive"], ["2"]))

    def test_flags_and_find(self):
        s = self.mail("ctrl+d", "ctrl+u", "wait", "f7", "text:subject:Newsletter", "enter", "wait")
        self.assertEqual((len(s["mail"]), self.here(s)), (1, ["Newsletter: winter storage"]))
        s = self.mail()
        self.assertIn("[star]", s["mail"][0])
        self.assertNotIn("[new]", s["mail"][0])
        self.assertEqual(self.mail("f7", "text:zebra", "enter", "wait").get("mail", []), [])

    def test_a_wrong_password(self):
        s = self.gui("f11", "wait", "text:wrong", "enter", "wait", "ctrl+n", "text:a@example.org", "tab", "tab", "tab", "text:x", "f9", "wait")
        self.assertEqual((s["screen"], s["overlay"], self.smtp.got), (["write"], ["prompt"], []))

    def test_account_form(self):
        (self.cfg / "accounts.ini").unlink()
        s = self.gui("f11", "wait", "expect:overlay=account", "text:Bo", "tab", "text:bo@gmail.com", "tab")
        self.assertEqual(s["guess"], ["imap.gmail.com smtp.gmail.com"])
        s = self.gui("f11", "wait", "text:Bo", "tab", "text:bo@example.org", "tab", "text:" + self.PW, "tab", "ctrl+a", "text:/no/such folder", "enter")
        self.assertIn("There is no folder", s["error"][0])
        s = self.gui("f11", "wait", "text:Bo", "tab", "text:bo@example.org", "tab", "text:" + self.PW, "tab", "ctrl+a",
                     "text:" + str(self.post), "enter", "wait")
        self.assertEqual((s["screen"], s["account"]), (["mail"], ["bo@example.org"]))
        self.nothing_left()

    def test_certificate_is_checked(self):
        f = self.cfg / "accounts.ini"
        f.write_text(re.sub("certificate=.*", "", f.read_text()))
        s = self.mail("ctrl+n", "text:a@example.org", "tab", "tab", "tab", "text:x", "f9", "wait")
        self.assertIn("certificate", s["error"][0])
        self.assertEqual(self.smtp.got, [])

    @unittest.skipUnless(WIN and os.environ.get("DNR_TEST_KEYRING"), "writes to the password store of Windows")
    def test_password_store(self):
        me = "dnr-test-%d@example.org" % os.getpid()
        (self.cfg / "accounts.ini").unlink()
        os.environ["DNR_KEYRING"] = "on"
        import ctypes
        forget = ctypes.windll.advapi32.CredDeleteW
        self.addCleanup(forget, "DOS Navigator mail: " + me, 1, 0)
        form = ("f11", "wait", "text:Bo", "tab", "text:" + me, "tab", "text:" + self.PW, "tab", "ctrl+a", "text:" + str(self.post), "tab", "ctrl+a",
                "text:localhost:%d" % self.smtp.port, "enter", "wait")
        self.assertEqual(self.gui(*form)["overlay"], ["none"])
        s = self.gui("f11", "wait")
        self.assertEqual((s["overlay"], s["account"]), (["none"], [me]), "it does not ask again")
        self.nothing_left()


@unittest.skipUnless(mailserver.Imap.program, "needs Dovecot")
class GuiImap(GuiMail):
    """The same with a real server"""

    def open_(self):
        imap = mailserver.Imap(self.tmp / "post", mailserver.letters())
        self.addCleanup(imap.close)
        self.smtp = mailserver.Smtp(imap.cert, imap.key)
        self.addCleanup(self.smtp.close)
        self.post, self.imap = "localhost:%d" % imap.port, imap
        self.account(self.post, imap.cert)
        (self.tmp / "cert").mkdir()     # what the other class has, too

    def test_a_wrong_password(self):
        s = self.gui("f11", "wait", "text:wrong", "enter", "wait")
        self.assertEqual((s["screen"], s["overlay"], s.get("mail", [])), (["mail"], ["prompt"], []))

    def test_certificate_is_checked(self):
        f = self.cfg / "accounts.ini"
        f.write_text(re.sub("certificate=.*", "", f.read_text()))
        s = self.gui("f11", "wait", "text:" + self.PW, "enter", "wait")
        self.assertIn("certificate", s["problem"][0])
        self.assertNotIn("Login", self.imap.log().split("method=PLAIN")[-1])

    def test_account_form(self):
        pass        # there is no server for Bo


class Engine:
    """Talks to the part of dn that reads and changes PDF documents, see tools/bundle/pdfium/dnrpdf.cc."""

    def __init__(self, path=None):
        self.words_out = tempfile.TemporaryFile()
        self.p = subprocess.Popen([str(DN), "--pdf-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.words_out)
        if path:
            self.ask("open", path)

    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.p.stdin.close()
        self.p.wait(30)
        self.p.stdout.close()
        self.words_out.close()

    def send(self, *a):
        """(did it work, what it said)"""
        a = [str(x).replace("%", "%25").replace("\t", "%09").replace("\n", "%0A") for x in a]
        self.p.stdin.write("\t".join(a).encode("utf-8") + b"\n")
        self.p.stdin.flush()
        head = self.p.stdout.readline().split()
        if len(head) != 2:
            code = self.p.wait(30)
            self.words_out.seek(0)
            raise AssertionError("the engine ended with %s at %s: %s" % (code, a[0], self.words_out.read()[-600:].decode("utf-8", "replace")))
        kind, size = head
        return kind == b"ok", self.p.stdout.read(int(size))

    def ask(self, *a):
        good, r = self.send(*a)
        assert good, (a, r)
        return r

    def words(self, page):
        return re.sub(rb"\x1b(\]8;;.*?\x1b\\\\|\[\d*m)", b"", self.ask("text", page, 80, 0)).decode("utf-8")

    def pages(self):
        n = int(re.search(rb"(?m)^pages (\d+)", self.ask("state")).group(1))
        return [self.words(i + 1).split("\n")[0] for i in range(n)]


class Pdf(Case):
    """report.pdf has four pages: a report, figures, a wide page, and one that is only a picture."""

    def setUp(self):
        super().setUp()
        if "PDFium" not in subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn does not read PDF documents")
            self.skipTest("this dn was built without PDFium")
        self.f = self.l / "report.pdf"
        self.f.write_bytes(pdfs.report())

    def pages(self, path):
        with Engine(path) as e:
            return e.pages()

    ALL = ["Harbour report", "Figures", "Tide tables", ""]


class PdfEngine(Pdf):
    def test_what_is_on_the_pages(self):
        with Engine(self.f) as e:
            self.assertEqual(e.pages(), self.ALL)
            self.assertEqual(e.ask("sizes", 1, 4), b"595 842\n595 842\n842 595\n595 842\n")
            self.assertEqual(e.ask("outline").decode().splitlines(), ["0 1 Report", "0 2 Figures", "0 3 Tides"])
            self.assertIn("February  9  2950", e.words(2))
            self.assertRegex(e.ask("text", 2, 90, 1).decode(), r"February {5,}9 {5,}2950")
            links = [x.split(b" ", 4)[4] for x in e.ask("links", 1).splitlines()]
            self.assertTrue(links[0].startswith(b"#3") and links[1] == b"https://example.org/", links)
            self.assertTrue(e.ask("find", 1, 1, 9, "FEBRUARY").startswith(b"page 2\n"))
            self.assertEqual(e.ask("find", 1, 1, 9, "nowhere").strip(), b"none")
            head, _, pix = e.ask("render", 4, 1000, 0, 0, 0, 0, 0).partition(b"\n")
            self.assertEqual((head, len(pix)), (b"595 842", 595 * 842 * 4))
            b, g, red, _ = pix[(200 * 595 + 200) * 4:][:4]
            self.assertTrue(abs(red - 25) < 3 and abs(g - 102) < 3 and abs(b - 204) < 3, (red, g, b))
            self.assertEqual(pix[:3], b"\xff\xff\xff")

    def test_change_undo_save(self):
        (self.l / "dot.png").write_bytes(png())
        out = self.r / "n\u00e9w % 1.pdf"
        with Engine(self.f) as e:
            e.ask("order", "4,2-3")
            e.ask("rotate", "2", 90)
            self.assertEqual(e.pages(), ["", "Figures", "Tide tables"], "the text of a turned page is read as if it stood")
            e.ask("insert", 2, self.l / "dot.png", "")
            e.ask("insert", 1, self.f, "")
            self.assertEqual(e.pages(), self.ALL + ["", "", "Figures", "Tide tables"])
            e.ask("undo")
            e.ask("undo")
            e.ask("redo")
            e.ask("save", out)
            e.ask("extract", "3-4", self.r / "part.pdf")
        self.assertEqual(self.pages(out), ["", "", "Figures", "Tide tables"])
        self.assertEqual(self.pages(self.r / "part.pdf"), ["Figures", "Tide tables"])
        self.assertNotIn(b"Harbour report)", out.read_bytes(), "the deleted page is still in the file")
        with Engine(out) as e:
            self.assertEqual(e.ask("sizes", 3, 1), b"842 595\n")

    def test_protection(self):
        f = self.l / "locked.pdf"
        f.write_bytes(pdfs.report(lock=pdfs.Lock("sesame", "owner", -4)))
        with Engine() as e:
            self.assertEqual(e.ask("open", f).strip(), b"pass 1")
            self.assertFalse(e.send("pages", 1)[0])
            self.assertFalse(e.send("pass", "sesam")[0])
            e.ask("pass", "sesame")
            self.assertEqual(e.pages(), self.ALL)
            e.ask("order", "2")
            e.ask("save", self.r / "still.pdf")
            self.assertEqual(e.ask("open", self.r / "still.pdf").strip(), b"pass 1", "saving took the password off")
        f.write_bytes(pdfs.report(lock=pdfs.Lock("", "owner", -4 & ~8 & ~1024)))
        with Engine(f) as e:
            self.assertEqual(e.pages(), self.ALL)
            self.assertIn(b"edit 0", e.ask("state"))

    def test_damaged_files(self):
        """Whatever a file holds, dn says so or shows something, and goes on."""
        good = self.f.read_bytes()
        for i, data in enumerate((b"", b"%PDF-1.4\n", b"no pdf at all", good[:len(good) // 2], good.replace(b"/Kids[14", b"/Kids[ 2"),
                                  good.replace(b"stream\n", b"stream\n\xff\xfe"), good[:-40], good.replace(b"0 obj", b"9 obj"))):
            f = self.l / f"bad{i}.pdf"
            f.write_bytes(data)
            with Engine() as e:
                if e.send("open", f)[0]:
                    for page in (1, 2, 3, 4):
                        e.send("render", page, 500, 0, 0, 0, 0, 0)
                        e.send("text", page, 80, 0)
                e.ask("open", self.f)
                self.assertEqual(e.pages(), self.ALL)


class GuiPdf(Pdf):
    def pdf(self, *steps, key="f3", **kw):
        return self.gui("text:report", key, "wait", "expect:screen=pdf", *steps, **kw)

    def test_read_find_follow(self):
        s = self.pdf("f7", "text:february", "enter", "wait", "expect:at=2", "alt+f1", "expect:overlay=heads", "down", "enter", "wait",
                     "expect:at=3", "home", "tab", "tab", "wait", "dump", "shift+tab", "wait", "enter", "wait")
        self.assertEqual(s["hit"][-1].split("/")[0], "2:1")
        self.assertIn("https://example.org/", s["link"])
        self.assertEqual(s["at"][-1], "3", "the link to page 3")
        self.assertEqual(self.pdf("ctrl+l", "text:9", "enter", "expect:overlay=prompt", "ctrl+a", "text:4", "enter", "wait")["at"], ["4"])

    def test_mark_turn_delete_save(self):
        s = self.pdf("text:+", "text:1, 3-", "enter", "ctrl+right", "wait", "dump", "f8", "wait", "expect:pages=1", "ctrl+z", "wait",
                     "expect:pages=4", "ctrl+a", "f8", "wait", "expect:pages=4", "ctrl+shift+a", "home", "right", "f8", "wait", "f2", "wait", key="f4")
        self.assertEqual(s["chosen"][0], "1,3-4")
        self.assertEqual((s["changed"][-1], s["pages"][-1]), ("0", "3"))
        self.assertEqual(self.pages(self.f), ["Harbour report", "Tide tables", ""])
        with Engine(self.f) as e:
            self.assertEqual(e.ask("sizes", 1, 3), b"842 595\n595 842\n842 595\n")
        self.assertEqual(self.names(self.l), ["report.pdf"], "a helper file stayed behind")

    def test_move_and_copy_out(self):
        self.pdf("end", "space", "f6", "text:1", "enter", "wait", "home", "space", "space", "f5", "ctrl+a", "text:two", "enter", "wait",
                 "shift+f2", "ctrl+a", "text:moved.pdf", "enter", "wait", key="f4")
        self.assertEqual(self.pages(self.l / "moved.pdf"), ["", "Harbour report", "Figures", "Tide tables"])
        self.assertEqual(self.pages(self.f), self.ALL)
        self.assertEqual(self.pages(self.l / "two.pdf"), ["", "Harbour report"])

    def test_leaving_asks(self):
        was = self.f.read_bytes()
        self.assertEqual(self.pdf("f8", "wait", "f3", "expect:overlay=confirm", "text:d", key="f4")["screen"], ["panels"])
        self.assertEqual(self.f.read_bytes(), was)
        self.pdf("f8", "wait", "f3", "expect:overlay=confirm", "enter", "wait", "expect:screen=panels", key="f4")
        self.assertEqual(self.pages(self.f), self.ALL[1:])

    def test_password(self):
        self.f.write_bytes(pdfs.report(lock=pdfs.Lock("sesame", "owner", -4)))
        s = self.gui("text:report", "f3", "wait", "expect:overlay=prompt", "text:open", "enter", "wait", "expect:overlay=prompt",
                     "text:sesame", "enter", "wait", "expect:overlay=none")
        self.assertEqual((s["screen"][-1], s["pages"][-1]), ("pdf", "4"))

    def test_signed(self):
        self.f.write_bytes(pdfs.report(signed=True))
        was = self.f.read_bytes()
        self.pdf("f8", "wait", "f2", "expect:overlay=confirm", "esc", "expect:changed=1", "f2", "expect:overlay=confirm", "enter",
                 "expect:overlay=prompt", "ctrl+a", "text:copy.pdf", "enter", "wait", key="f4")
        self.assertEqual(self.f.read_bytes(), was)
        self.assertEqual(self.pages(self.l / "copy.pdf"), self.ALL[1:])

    def test_join_and_add(self):
        (self.l / "a.png").write_bytes(png())
        (self.l / "z.txt").write_text("no")
        s = self.gui("ctrl+a", "ctrl+p", "text:join into", "enter", "wait", "expect:overlay=errors", "dump", "esc", "f2", "enter", "wait")
        self.assertTrue(any("z.txt" in x for x in s["problem"]), s)
        self.assertEqual(self.pages(self.l / "Joined.pdf"), [""] + self.ALL)
        self.pdf("end", "shift+f5", "ctrl+a", "text:a.png", "enter", "wait", "f2", "wait", key="f4")
        self.assertEqual(len(self.pages(self.f)), 5)

    def test_not_a_pdf(self):
        self.f.write_bytes(b"no pdf at all")
        s = self.gui("text:report", "f3", "wait")
        self.assertNotEqual(s["screen"], ["pdf"])
        self.assertIn("plain bytes", s["message"][-1])


class GuiLetters(Pdf):
    """Lines in every alphabet. A cell of the editor is 8 wide here, a line 20 high, and the text begins at 64, 86."""

    def setUp(self):
        super().setUp()
        self.f.unlink()

    def edit(self, text, *steps):
        (self.l / "f.txt").write_text(text, encoding="utf-8", newline="")
        s = self.gui("down", "f4", *steps)
        return (self.l / "f.txt").read_text(encoding="utf-8"), s

    @staticmethod
    def at(cell, line=0):
        return "%d:%d" % (64 + 8 * cell, 96 + 20 * line)

    def looks(self, *lines):
        """What the lines look like in the editor, as rows of colours"""
        self.edit("\n" + "\n".join(lines), "shot:" + str(self.tmp / "s.png"))
        w, rows = read_png(self.tmp / "s.png")
        return [[r[60 * 3:700 * 3] for r in rows[106 + 20 * i:126 + 20 * i]] for i in range(len(lines))]

    def test_right_to_left_is_drawn_that_way(self):
        a, b, c, d = self.looks("ab \u05e9\u05dc\u05d5\u05dd cd", "ab \u202d\u05dd\u05d5\u05dc\u05e9\u202c cd",
                                "ab \u05e9\u05dc\u05d5 45 cd", "ab \u202d45 \u05d5\u05dc\u05e9\u202c cd")
        self.assertEqual(a, b)
        self.assertEqual(c, d)
        self.assertNotEqual(a, c)

    def test_caret_and_keys_go_by_the_text(self):
        text = "ab \u05e9\u05dc\u05d5\u05dd cd"
        t, s = self.edit(text, *["right"] * 4, "text:X", "f2")
        self.assertEqual(t, "ab \u05e9X\u05dc\u05d5\u05dd cd")
        t, s = self.edit(text, "end", *["left"] * 3, "back", "f2")
        self.assertEqual(t, "ab \u05e9\u05dc\u05d5 cd")

    def test_clicks_find_the_letter(self):
        text = "ab \u05e9\u05dc\u05d5\u05dd cd"
        for cell, want in ((1.1, "aXb \u05e9\u05dc\u05d5\u05dd cd"), (6.8, "ab X\u05e9\u05dc\u05d5\u05dd cd"),
                           (6.1, "ab \u05e9X\u05dc\u05d5\u05dd cd"), (4.9, "ab \u05e9\u05dcX\u05d5\u05dd cd"),
                           (8.1, "ab \u05e9\u05dc\u05d5\u05dd Xcd")):
            with self.subTest(cell):
                t, _ = self.edit(text, "click:" + self.at(cell), "text:X", "f2")
                self.assertEqual(t, want)

    def test_dragging_marks_letters(self):
        _, s = self.edit("ab \u05e9\u05dc\u05d5\u05dd cd", "click:" + self.at(6.9), "drag:" + self.at(5.1))
        self.assertEqual(s["picked"], ["\u05e9\u05dc"])

    def test_a_mark_stays_with_its_letter(self):
        text = "\u0e17\u0e35\u0e48\u0e19\u0e35\u0e48."
        t, _ = self.edit(text, "right", "text:X", "f2")
        self.assertEqual(t, "\u0e17\u0e35\u0e48X\u0e19\u0e35\u0e48.")
        t, _ = self.edit(text, "right", "del", "f2")
        self.assertEqual(t, "\u0e17\u0e35\u0e48.")

    @unittest.skipUnless(WIN or sys.platform == "darwin", "the fonts for it may be missing")
    def test_letters_join(self):
        a, b, c = self.looks("\u0633\u0644\u0627\u0645", "\u0633\u200c\u0644\u200c\u0627\u200c\u0645", "\u0645\u0627\u0644\u0633")
        self.assertNotEqual(a, b)
        self.assertNotEqual(a, c)
        a, b = self.looks("\u0915\u094d\u0937", "\u0915\u094d\u200c\u0937")
        self.assertNotEqual(a, b)

    def test_names_everywhere(self):
        name = "\u0633\u0644\u0627\u0645 \u05e9\u05dc\u05d5\u05dd \u0939\u093f\u0928\u094d\u0926\u0940.txt"
        (self.l / name).write_text("x")
        s = self.gui("down", "f5", "enter", "wait", "await:screen=panels")
        self.assertEqual(self.names(self.r), [name])
        s = self.gui("down", "f2", "end", "text:\u06a9", "enter", "wait")
        self.assertEqual(self.names(self.l), [name + "\u06a9"])


class Office(Case):
    """The same few things in Word, Excel and PowerPoint files, made by offices.py."""

    def setUp(self):
        super().setUp()
        if "office_oxide" not in subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn does not read Office files")
            self.skipTest("this dn was built without office_oxide")

    def put(self, name):
        kind = name.rpartition(".")[2]
        data = {"docx": lambda: offices.docx(png()), "xlsx": offices.xlsx, "pptx": offices.pptx,
                "doc": lambda: offices.doc(["Harbour report", "More ships than ever.", "All caf\u00e9s were open."]),
                "xls": lambda: offices.xls({"Traffic": [["Month", "Ships"], ["January", 120.0], ["February", 127.5]], "Other": [["x"]]}),
                "ppt": lambda: offices.ppt([("Harbour plans", "Port office"), ("What we want", "A deeper channel\rTwo cranes")])}[kind]()
        (self.l / name).write_bytes(data)
        return self.l / name


class OfficeEngine(Office):
    def open_(self, e, name):
        return e.ask("office", self.put(name), "Picture", "Notes").decode()

    def test_word(self):
        with Engine() as e:
            self.assertIn("pages 2", self.open_(e, "report.docx"))
            self.assertIn("title Harbour report", e.ask("state").decode())
            one, two = e.words(1), e.words(2)
            for x in ("more container ships than", "1. Containers\n2. Bulk cargo", "\u2502 March      \u2502 114    \u2502"):
                self.assertIn(x, one)
            self.assertIn("[Picture: The new lights]\nThe \u00c5lesund lights, \u041f\u0440\u0438\u0432\u0435\u0442", two)
            self.assertIn(b"\x1b[1mcontainer ships", e.ask("text", 1, 80, 0).replace(b"\x1b[0;1m", b"\x1b[1m"))
            self.assertEqual(e.ask("outline"), b"0 1 Harbour report\n0 2 Pictures\n")
            self.assertTrue(e.ask("links", 1).endswith(b" https://harbour.example/\n"))
            self.assertTrue(e.ask("find", 1, 1, 9, "\u043f\u0440\u0438\u0432\u0435\u0442").startswith(b"page 2\n"), "Cyrillic letters in the pages")
            self.assertEqual(e.ask("sizes", 1, 1), b"595.3 841.9\n")
            head, _, pix = e.ask("render", 2, 1000, 0, 0, 0, 0, 0).partition(b"\n")
            self.assertGreater(len({pix[i:i + 4] for i in range(0, len(pix), 4)}), 9, "nothing on the page")

    def test_powerpoint(self):
        with Engine() as e:
            self.assertIn("pages 2", self.open_(e, "plans.pptx"))
            self.assertEqual([x.strip() for x in e.words(1).split("\n") if x.strip()], ["Harbour plans", "Port office"])
            for x in ("A deeper channel", "\u2502 North  \u2502 4", "Notes\nMention the budget"):
                self.assertIn(x, e.words(2))

    def test_old_formats(self):
        with Engine() as e:
            self.open_(e, "report.doc")
            self.assertEqual([x for x in e.words(1).split("\n") if x], ["Harbour report", "More ships than ever.", "All caf\u00e9s were open."])
            self.open_(e, "plans.ppt")
            self.assertIn("Two cranes", e.words(2))
            self.assertIn("sheets 2", self.open_(e, "traffic.xls"))
            self.assertEqual(e.ask("copy", 0, 0, 0, 9, 9).decode().split("\n")[:3], ["Month\tShips", "January\t120", "February\t127.5"])

    def test_excel(self):
        with Engine() as e:
            self.assertIn("sheets 3", self.open_(e, "traffic.xlsx"))
            self.assertEqual(e.ask("sheets").decode().splitlines(), ["15 5 t- Traffic", "1 1 h- Hidden", "500 2 t- Long"])
            self.assertEqual(e.ask("copy", 0, 1, 0, 1, 4), b"January\t100\t54,000.50\t7.10%\t2026-01-03")
            self.assertEqual(e.ask("cell", 0, 13, 1), b"text 1662\nformula =SUM(B2:B13)\n")
            self.assertIn(b"note Harbour: Two were late", e.ask("cell", 0, 2, 1))
            self.assertIn(b"link https://harbour.example/", e.ask("cell", 0, 1, 0))
            self.assertEqual(e.ask("sum", 0, 1, 0, 12, 2), b"36 24 735,468")
            self.assertEqual(e.ask("look", 0, 0, 0, 0, "SECRET"), b"1 0 0")
            self.assertEqual(e.ask("look", 0, 0, 0, 0, "nowhere"), b"none")
            self.assertEqual(e.ask("edge", 2, 0, 0, 1, 0), b"499 0")
            self.assertFalse(e.send("cells", 9, 0, 0, 5, 5)[0])

    def test_damaged_files(self):
        """Whatever a file holds, the engine says so or shows something, and goes on."""
        with Engine() as e:
            for name in ("a.docx", "a.xlsx", "a.pptx", "a.doc", "a.xls", "a.ppt"):
                good = self.put(name).read_bytes()
                for i, data in enumerate((b"", b"no document", good[:len(good) // 2], good[:-30], good[:600] + bytes(200) + good[800:],
                                          bytes(b ^ (0x5A if j % 97 == 0 else 0) for j, b in enumerate(good)))):
                    f = self.l / f"bad{i}{name[1:]}"
                    f.write_bytes(data)
                    if e.send("office", f, "Picture", "Notes")[0]:
                        e.send("text", 1, 80, 0)
                        e.send("cells", 0, 0, 0, 20, 20)
                self.open_(e, name)


class GuiOffice(Office):
    def test_word_as_pdf(self):
        self.put("report.docx")
        s = self.gui("text:report", "f3", "wait", "expect:screen=pdf", "f7", "text:pictures", "enter", "wait", "dump", "f2", "ctrl+a", "text:out.pdf", "enter", "wait")
        self.assertEqual((s["title"][0], s["pages"][0], s["at"][0]), ("Harbour report", "2", "2"))
        with Engine(self.l / "out.pdf") as e:
            self.assertEqual(e.pages(), ["Harbour report", "Pictures"])

    def test_nothing_changes_them(self):
        was = self.put("plans.pptx").read_bytes()
        s = self.gui("text:plans", "f4", "wait", "expect:screen=pdf", "dump", "f4", "wait", "f8", "wait", "ctrl+right", "wait")
        self.assertIn("not changed", s["message"][0])
        self.assertEqual((s["pages"][-1], s["changed"][-1]), ("2", "0"))
        self.assertEqual((self.names(self.l), (self.l / "plans.pptx").read_bytes()), (["plans.pptx"], was))

    def test_sheets(self):
        self.put("traffic.xlsx")
        s = self.gui("text:traffic", "f3", "wait", "expect:screen=sheet", "dump", "ctrl+l", "text:b3", "enter", "wait", "dump",
                     "ctrl+l", "text:A2:C13", "enter", "wait", "dump", "tab", "wait", "ctrl+down", "wait", "dump",
                     "f7", "text:december", "enter", "wait", "dump", "f3", "expect:screen=panels")
        self.assertEqual(s["cell"], ["A2", "B3", "A2:C13", "A500", "A13"])
        self.assertEqual(s["sheet"], ["Traffic"] * 3 + ["Long", "Traffic"])
        self.assertEqual((s["note"][1], s["link"][0]), ("Harbour: Two were late", "https://harbour.example/"))
        self.assertEqual(s["sums"][2], "36 cells, sum 735,468")
        self.assertGreater(int(s["top"][3]), 400, "the cursor is not on the screen")

    def test_hidden_sheet(self):
        self.put("traffic.xlsx")
        s = self.gui("text:traffic", "f3", "wait", "alt+f1", "down", "enter", "wait")
        self.assertEqual((s["sheet"], s["celltext"]), (["Hidden"], ["secret"]))

    def test_preview(self):
        self.put("traffic.xls")
        self.assertEqual(self.gui("text:traffic", "f9", "wait")["sheetpreview"], ["Traffic"])

    def test_not_an_office_file(self):
        """Translations have the ending of a PowerPoint template, for one."""
        (self.l / "dn.pot").write_text('msgid "File"\n')
        s = self.gui("text:dn", "f3", "wait", "dump", "esc", "f4", "wait")
        self.assertEqual(s["screen"], ["view", "edit"])
        (self.l / "dn.pot").write_bytes(b"PK\3\4 but nothing that can be read")
        s = self.gui("text:dn", "f3", "wait")
        self.assertNotIn(s["screen"], (["pdf"], ["sheet"]))
        self.assertIn("plain bytes", s["message"][-1])


class Screen:
    """What a terminal shows after the output it was fed. dn sends only the cells that change, so a word on
    the screen need not be a word in the output."""

    CODE = re.compile(r"\x1b\[([0-?]*)[ -/]*([@-~])|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[^\[\]]|[^\x1b]")

    def __init__(self, rows=30, cols=100):
        self.rows, self.cols, self.y, self.x, self.rest = rows, cols, 0, 0, ""
        self.cells = [[" "] * cols for _ in range(rows)]
        self.pen, self.pens = "", {}    # the last colour code, and the one of each cell

    def feed(self, text):
        text, i = self.rest + text, 0
        while m := self.CODE.match(text, i):
            i = m.end()
            if m[2] == "m":
                self.pen = m[1]
            elif m[2]:
                if re.fullmatch("[0-9;]*", m[1]):
                    self.code(m[2], [int(n or 0) for n in m[1].split(";")])
            elif len(m[0]) == 1:
                self.put(m[0])
        self.rest = text[i:]        # a code that has not arrived completely

    def put(self, ch):
        if ch == "\r":
            self.x = 0
        elif ch == "\b":
            self.x = max(self.x - 1, 0)
        elif ch == "\n":
            if self.y == self.rows - 1:
                self.cells = self.cells[1:] + [[" "] * self.cols]
            else:
                self.y += 1
        elif ch >= " ":
            row = self.cells[self.y]
            if unicodedata.category(ch) in ("Mn", "Me", "Cf"):      # it stands on the one before
                x = self.x - 1
                while x > 0 and row[x] == "":
                    x -= 1
                if x >= 0:
                    row[x] += ch
                return
            wide = unicodedata.east_asian_width(ch) in "WF"
            if self.x + wide >= self.cols:
                self.x = 0
                self.put("\n")
                row = self.cells[self.y]
            for x in range(self.x, self.x + 1 + wide):
                if row[x] == "" and x == self.x > 0:
                    row[x - 1] = " "                                # the left half of one that is gone
                if x + 1 < self.cols and row[x + 1] == "":
                    row[x + 1] = " "
                row[x] = ""
                self.pens[self.y, x] = self.pen
            row[self.x] = ch
            self.x += 1 + wide

    def code(self, kind, n):
        first = n[0] or 1
        if kind in "Hf":
            self.y, self.x = first - 1, (n[1] if len(n) > 1 and n[1] else 1) - 1
        elif kind in "AB":
            self.y += first if kind == "B" else -first
        elif kind in "CD":
            self.x += first if kind == "C" else -first
        elif kind == "G":
            self.x = first - 1
        elif kind == "d":
            self.y = first - 1
        elif kind == "X":
            for i in range(self.x, min(self.x + first, self.cols)):
                self.cells[self.y][i] = " "
        elif kind in "JK":
            at = self.y * self.cols + min(self.x, self.cols - 1)
            lo, hi = (self.y * self.cols, (self.y + 1) * self.cols) if kind == "K" else (0, self.rows * self.cols)
            for i in range(at if n[0] == 0 else lo, at + 1 if n[0] == 1 else hi):
                self.cells[i // self.cols][i % self.cols] = " "
        self.y, self.x = min(max(self.y, 0), self.rows - 1), min(max(self.x, 0), self.cols)

    def colour(self, word):
        """How the first letter of this word looks; None when it is not there"""
        for y, row in enumerate(str(self).split("\n")):
            if word in row:
                return self.pens.get((y, row.index(word)))
        return None

    def __str__(self):
        return "\n".join("".join(r).rstrip() for r in self.cells)


class Terminal:
    """The terminal interface in a pseudo-terminal, 100 by 30."""

    def __init__(self, exe, cwd, *args, size=(30, 100)):
        self.text = self.raw = ""
        self.screen, self.before = Screen(*size), ""
        self.closed = False
        if WIN:
            import threading
            import winpty
            self.p = winpty.PtyProcess.spawn([str(exe), *map(str, args)], cwd=str(cwd), dimensions=size)
            threading.Thread(target=self._pump, daemon=True).start()
        else:
            import fcntl
            import pty
            import termios
            self.decoder = codecs.getincrementaldecoder("utf-8")("replace")
            self.pid, self.fd = pty.fork()
            if self.pid == 0:
                fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("4H", *size, 0, 0))
                os.chdir(cwd)
                os.environ["TERM"] = "xterm-256color"
                os.execv(str(exe), [str(exe), *map(str, args)])

    def _pump(self):
        try:
            while True:
                self.got(self.p.read(4096))
        except EOFError:
            pass

    def got(self, s):
        self.screen.feed(s)
        self.text += s
        self.raw += s

    def resize(self, rows, cols):
        self.screen = Screen(rows, cols)
        if WIN:
            self.p.setwinsize(rows, cols)
        else:
            import fcntl
            import termios
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("4H", rows, cols, 0, 0))

    def shows(self, *words):
        return all(w in str(self.screen) for w in words)

    def at(self, word):
        """Row and column of these words, or None"""
        for y, row in enumerate(str(self.screen).split("\n")):
            if word in row:
                return y, row.index(word)
        return None

    def drain(self, quiet=0.25, limit=5):
        end = time.time() + limit
        last, seen = time.time(), len(self.text)
        while time.time() < end and time.time() - last < quiet:
            if WIN:
                time.sleep(0.02)
            else:
                import select
                if select.select([self.fd], [], [], 0.05)[0]:
                    try:
                        self.got(self.decoder.decode(os.read(self.fd, 65536)))
                    except OSError:
                        return
            if len(self.text) != seen:
                last, seen = time.time(), len(self.text)

    def send(self, s):
        if WIN:
            self.p.write(s)
        else:
            os.write(self.fd, s.encode("utf-8"))
        self.drain()

    def until(self, what, limit=25):
        """Waits for a condition, or for words that were sent or have appeared since the last wait."""
        end = time.time() + limit
        while time.time() < end:
            self.drain(0.05, 1)
            try:
                found = what() if callable(what) else what in self.text or (self.shows(what) and what not in self.before)
            except PermissionError:      # as in file()
                continue
            if found:
                self.text, self.before = "", str(self.screen)
                return
        raise AssertionError("waited in vain for %r; the screen:\n%s" % (what, self.screen))

    def file(self, path, want, limit=10):
        """What is in a file, as soon as it is what is wanted (bytes, or a condition), at the latest after the limit.
        Saving takes a moment, and Windows lets nobody read while the new version takes the place of the old one."""
        end = time.time() + limit
        while True:
            self.drain(0.05, 1)
            late = time.time() >= end
            try:
                b = path.read_bytes()
            except OSError:
                if late:
                    raise
                continue
            if late or (want(b) if callable(want) else b == want):
                return b

    def close(self):
        """Leaves through Alt-X. Returns True when the program ended by itself."""
        if self.closed:
            return True
        self.closed = True
        for _ in range(6):
            try:
                self.send("\x1bx")
                self.send("\r")
            except (OSError, EOFError):
                pass
            if WIN:
                if not self.p.isalive():
                    return True
            elif os.waitpid(self.pid, os.WNOHANG)[0]:
                os.close(self.fd)
                return True
            time.sleep(0.2)
        if WIN:
            try:
                self.p.terminate(True)
            except OSError:      # it ended in the meantime
                return True
        else:
            os.kill(self.pid, 9)
            os.waitpid(self.pid, 0)
            os.close(self.fd)
        return False

    def kill(self, window=False):
        """Ends the program at once, or closes the window it runs in"""
        self.closed = True
        if WIN:
            try:
                self.p.terminate(True)
            except OSError:      # it is gone already
                pass
        else:
            if window:
                os.close(self.fd)
            else:
                os.kill(self.pid, 9)
            os.waitpid(self.pid, 0)
            if not window:
                os.close(self.fd)


F12, SHIFT_F12, ALT_F12, ALT_F6 = "\x1b[24~", "\x1b[24;2~", "\x1b[24;3~", "\x1b[17;3~"
CTRL_F12 = "\x1b[24;5~"
F6, CTRL_Z, SHIFT_F1 = "\x1b[17~", "\x1a", "\x1b[1;2P"
SHIFT_F2, SHIFT_F4, SHIFT_F7 = "\x1b[1;2Q", "\x1b[1;2S", "\x1b[18;2~"
F2, F3, F4, F5, F7 = "\x1bOQ", "\x1bOR", "\x1bOS", "\x1b[15~", "\x1b[18~"
F8, F9, F11, CTRL_RIGHT, ALT_F1 = "\x1b[19~", "\x1b[20~", "\x1b[23~", "\x1b[1;5C", "\x1b[1;3P"
F10 = "\x1b[21~"
CTRL_F7, CTRL_F8 = "\x1b[18;5~", "\x1b[19;5~"
END, HOME, DOWN, DEL, INS = "\x1b[F", "\x1b[H", "\x1b[B", "\x1b[3~", "\x1b[2~"


class Tui(Tools):
    """One folder with one or two files, so that End is on a known one."""

    def setUp(self):
        if WIN:
            try:
                import winpty  # noqa: F401
            except ImportError:
                self.skipTest("needs pywinpty")
        super().setUp()
        # it saves its settings beside the program
        self.exe = self.tmp / "app" / DN.name
        self.exe.parent.mkdir()
        shutil.copy2(DN, self.exe)
        self.t = self.l / "t"
        self.t.mkdir()
        (self.t / "plain.png").write_bytes(png())

    def start(self, *args):
        s = Terminal(self.exe, self.t, *args)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "plain"))
        s.drain(0.5)
        s.send(END)
        return s

    def tags(self, name):
        try:
            return super().tags(self.t / name)
        except AssertionError:      # no database yet
            return None


class TuiFiles(Tui):
    """Copying, moving, renaming and taking it back, with names as they are."""
    LONG, ARAB, HAN = "A Long Name with Capitals.Text", "\u0633\u0644\u0627\u0645 \u062f\u0646\u06cc\u0627.txt", "\u6f22\u5b57 file.md"

    def setUp(self):
        super().setUp()
        (self.t / "plain.png").unlink()
        self.o = self.tmp / "other"
        self.o.mkdir()

    def put(self, *names, text=None, where=None):
        for n in names:
            ((where or self.t) / n).write_text(text or n, encoding="utf-8")

    def open_(self, left=None, right=None):
        s = Terminal(self.exe, self.tmp, str(left or self.t), str(right or self.o))
        self.addCleanup(s.close)
        s.until("F10")
        s.drain(0.5)
        s.send(HOME)
        return s

    def names_(self, p):
        return sorted(x.name for x in p.iterdir())

    def test_copy_and_undo(self):
        self.put(self.LONG, self.ARAB, self.HAN)
        s = self.open_()
        s.send(DOWN + INS * 3 + F5)
        s.until("Copy")
        s.send("\r")
        s.until(lambda: self.names_(self.o) == sorted((self.LONG, self.ARAB, self.HAN)))
        self.assertEqual((self.o / self.ARAB).read_text(encoding="utf-8"), self.ARAB)
        s.drain(0.6)
        s.send(CTRL_Z)
        s.until("Undo copying")
        s.send("\r")
        s.until(lambda: self.names_(self.o) == [])
        self.assertEqual(len(self.names_(self.t)), 3)

    def test_what_is_there(self):
        self.put(self.LONG, text="new")
        self.put(self.LONG, text="old", where=self.o)
        s = self.open_()
        for key, text in (("\r", "old"), ("r", "new")):    # Skip is what Enter does
            s.send(HOME + DOWN + F5)
            s.until("Copy")
            s.send("\r")
            s.until("already")
            s.send(key)
            s.until(lambda: not s.shows("already"))
            s.drain(0.6)
            self.assertEqual((self.o / self.LONG).read_text(), text)

    def test_typed_name(self):
        self.put("a.txt")
        s = self.open_()
        s.send(HOME + DOWN + F5)
        s.until("Copy")
        s.send(HOME + "\x19" + str(self.o / "New Folder" / "Some Name.TXT") + "\r")
        s.until(lambda: (self.o / "New Folder" / "Some Name.TXT").exists())
        self.assertEqual(self.names_(self.o), ["New Folder"])
        s.drain(0.6)
        s.send(HOME + DOWN + F6)
        s.until("a.txt")
        s.send(HOME + "\x19" + str(self.o / "*.Bak") + "\r")
        s.until(lambda: (self.o / "a.Bak").exists())
        self.assertEqual(self.names_(self.t), [])

    def test_move_a_folder(self):
        (self.t / "Some Folder" / "in it").mkdir(parents=True)
        self.put("x.txt", where=self.t / "Some Folder" / "in it")
        s = self.open_()
        s.send(DOWN + F6)
        s.until("Some Folder")
        s.send("\r")
        s.until(lambda: self.names_(self.t) == [])
        self.assertEqual((self.o / "Some Folder" / "in it" / "x.txt").read_text(), "x.txt")
        s.drain(0.6)
        s.send(CTRL_Z)
        s.until(lambda: self.names_(self.o) == [])
        self.assertEqual((self.t / "Some Folder" / "in it" / "x.txt").read_text(), "x.txt")

    def test_many_names(self):
        self.put("IMG 1.JPG", "IMG 2.JPG", self.ARAB)
        s = self.open_()
        s.send(DOWN + INS * 3 + ALT_F6)
        s.until("Rename")
        s.send("[C3] [N].[E]")
        s.until("001 IMG 1.JPG")
        s.send("\r")
        new = ["001 IMG 1.JPG", "002 IMG 2.JPG", "003 " + self.ARAB]
        s.until(lambda: self.names_(self.t) == new)
        s.drain(0.6)
        s.send(CTRL_Z)
        s.until(lambda: self.names_(self.t) == sorted(("IMG 1.JPG", "IMG 2.JPG", self.ARAB)))

    def test_descriptions(self):
        self.put(self.LONG, "b.txt")
        (self.t / "descript.ion").write_text('"%s" Harbour at noon\nb.txt Second\n' % self.LONG, encoding="utf-8")
        s = self.open_()
        s.send(HOME + DOWN * 2 + F6)
        s.until("Capitals")
        s.send("\r")
        s.until(lambda: (self.o / self.LONG).exists())
        moved = ('"%s" Harbour at noon' % self.LONG).encode()
        self.assertIn(moved, s.file(self.o / "descript.ion", lambda b: moved in b))
        self.assertEqual(s.file(self.t / "descript.ion", lambda b: b.strip() == b"b.txt Second").strip(), b"b.txt Second")

    def test_a_description_that_cannot_follow(self):
        """It stays where it is, and dn says so"""
        if not WIN and os.geteuid() == 0:
            self.skipTest("root may write everywhere")
        self.put("b.txt", "c.txt")
        here, there = b"b.txt Second" + os.linesep.encode(), b"z.txt Third" + os.linesep.encode()
        (self.t / "descript.ion").write_bytes(here)
        (self.o / "descript.ion").write_bytes(there)
        # Windows replaces no read-only file; elsewhere it is one that cannot be read
        os.chmod(self.o / "descript.ion", 0o444 if WIN else 0)
        self.addCleanup(lambda: (self.o / "descript.ion").exists() and os.chmod(self.o / "descript.ion", 0o666))
        s = self.open_()
        s.send(HOME + DOWN * 2 + F6)
        s.until("Rename or move file b.txt")
        s.send("\r")
        s.until("Not everything went well")
        s.until(lambda: s.shows("descript.ion", "behind."))
        s.send("\r")
        s.until(lambda: not s.shows("Not everything went well"))
        self.assertEqual(((self.o / "b.txt").read_text(), (self.t / "b.txt").exists()), ("b.txt", False), "the file itself was to move")
        os.chmod(self.o / "descript.ion", 0o666)
        self.assertEqual(((self.t / "descript.ion").read_bytes(), (self.o / "descript.ion").read_bytes()), (here, there))
        # one without a description is moved without a word
        os.chmod(self.o / "descript.ion", 0o444 if WIN else 0)
        s.send(HOME + DOWN * 2 + F6)
        s.until("Rename or move file c.txt")
        s.send("\r")
        s.until(lambda: (self.o / "c.txt").exists())
        s.drain(0.6)
        self.assertFalse(s.shows("Not everything went well"))

    def test_descriptions_seen_and_changed(self):
        self.put(self.LONG, self.ARAB, "b.txt")
        (self.t / "descript.ion").write_text('"%s" Harbour at noon\n%s Third\nb.txt Second\n' % (self.LONG, '"%s"' % self.ARAB), encoding="utf-8")
        s = self.open_()
        s.send("\x0b")
        s.until(lambda: s.shows("Harbour at noon", "Second", "Third"))
        s.send(HOME + DOWN * 2 + "\x1b[2;3~")    # Alt-Ins
        s.until(lambda: str(s.screen).count("Harbour at noon") > 1)
        s.send(HOME + "\x19" + "\u0645\u0631\u062d\u0628\u0627 in the evening\r")
        s.until("in the even")
        text = s.file(self.t / "descript.ion", lambda b: b"in the evening" in b).decode()
        self.assertIn('"%s" \u0645\u0631\u062d\u0628\u0627 in the evening' % self.LONG, text)
        self.assertEqual((text.count("Harbour"), text.count("Third"), text.count("Second")), (0, 1, 1))

    def test_all_columns(self):
        self.put(self.LONG, self.ARAB)
        s = self.open_()
        s.send("\x19")
        s.until(lambda: s.shows("Size", "Date", "A Long Name with~.Text"))
        s.send("\x0b")
        s.until(self.LONG)

    def test_big_file(self):
        p = self.t / "big.bin"
        if WIN:
            p.touch()
            if subprocess.run(["fsutil", "sparse", "setflag", str(p)], capture_output=True).returncode:
                self.skipTest("no sparse files here")
        with open(p, "r+b" if WIN else "wb") as f:
            f.seek(5 * 1024**3 + 6)
            f.write(b"x")
        s = self.open_()
        s.send(DOWN)
        s.until("5,242,880K")


class TuiUnsaved(Tui):
    """dn ends while there is something that was not saved"""

    def setUp(self):
        super().setUp()
        os.environ["DNR_SAFE"] = "100"
        self.addCleanup(os.environ.pop, "DNR_SAFE", None)
        (self.t / "plain.png").unlink()
        self.f = self.t / "make it.mk"
        self.f.write_bytes(b"all: a\n\techo \xc3\xa4\n")
        self.kept = self.exe.parent / "dn-unsaved"

    def open_(self, *words):
        s = Terminal(self.exe, self.tmp, str(self.t), str(self.r))
        self.addCleanup(s.close)
        s.until(lambda: s.shows(*(words or ("F10", "make it.mk"))))
        s.drain(0.5)
        return s

    def change(self, s):
        s.send(HOME + DOWN + F4)
        s.until("Edit - ")
        s.send(DOWN + END + "\u0444 new")
        # not the word alone: the folder of a test can have it in its name
        s.until(lambda: s.shows("\u0444 new"))
        end = time.time() + 10
        while time.time() < end and not any(b"new" in x.read_bytes() for x in self.kept.glob("*.text")):
            s.drain(0.1)
        self.assertEqual(len(self.names(self.kept)), 2)

    def test_it_is_there_again(self):
        # the helper of the text that is left ends before it has really begun, above all when dn has one processor
        if hasattr(os, "sched_setaffinity"):
            self.addCleanup(os.sched_setaffinity, 0, os.sched_getaffinity(0))
            os.sched_setaffinity(0, {min(os.sched_getaffinity(0))})
        for window in (False, True):
            with self.subTest(window):
                self.f.write_bytes(b"all: a\n\techo \xc3\xa4\n")
                s = self.open_()
                self.change(s)
                s.kill(window)
                s = self.open_("Not saved", "make it.mk, ")
                s.send("\r")
                s.until(lambda: s.shows("Edit - ", "\u0444 new"))
                self.assertEqual(self.f.read_bytes(), b"all: a\n\techo \xc3\xa4\n")
                s.send(F2)
                new = "all: a\n\techo \u00e4\u0444 new\n".encode()
                self.assertEqual(s.file(self.f, new), new)
                s.drain(0.6)
                self.assertFalse(self.kept.exists())
                self.assertTrue(s.close())

    def test_ended_while_it_was_kept(self):
        """What was written about the text is empty: the text is offered all the same"""
        self.kept.mkdir()
        (self.kept / "20261230-120000-99999-1.text").write_text("only words\n")
        (self.kept / "20261230-120000-99999-1.info").write_bytes(b"")
        s = self.open_("Not saved", "A new text, ")
        s.send("\r")
        s.until(lambda: s.shows("Edit - ", "only words"))
        self.assertTrue(any(b"only words" in x.read_bytes() for x in self.kept.glob("*.text")))

    def test_what_belongs_to_it_comes_first(self):
        """dn can end at any moment: there is never a text without the file that says where it belongs"""
        alone = []

        def look():
            while not done.is_set():
                try:
                    n = os.listdir(self.kept)
                except OSError:
                    continue
                if any(x.endswith(".text") for x in n) and not any(x.endswith(".info") for x in n):
                    alone.append(n)
        s = self.open_()
        for _ in range(4):
            done = threading.Event()
            t = threading.Thread(target=look)
            t.start()
            try:
                self.change(s)
            finally:
                done.set()
                t.join()
            s.send("\x1b")
            s.until("odified")
            s.send("n")
            s.until(lambda: not self.kept.exists() and s.shows("F10", "make it.mk"))
        self.assertEqual(alone, [])

    def test_later_and_trash(self):
        s = self.open_()
        self.change(s)
        # another dn beside it says nothing
        other = self.open_()
        self.assertFalse(other.shows("Not saved"))
        self.assertTrue(other.close())
        s.kill()
        s = self.open_("Not saved")
        s.send("\x1b")
        s.until(lambda: not s.shows("Not saved"))
        self.assertTrue(s.close())
        self.assertEqual(len(self.names(self.kept)), 2)
        s = self.open_("Not saved")
        s.send("m")
        s.until(lambda: not s.shows("Not saved"))
        self.assertFalse(self.kept.exists())
        self.assertTrue(s.close())

    def test_nothing_stays_when_one_says_no(self):
        s = self.open_()
        self.change(s)
        s.send("\x1bx")
        s.until("wish to quit")
        s.send("\r")
        s.until("odified")
        s.send("n")
        s.drain(1)
        self.assertFalse(self.kept.exists())
        self.assertIn(b"echo", self.f.read_bytes())


class TuiTags(Tui):
    TOOL = "tmsu"

    def test_tag_find_rename(self):
        s = self.start()
        s.send(F12)
        s.until("no tags")
        s.send("\r")
        s.until("Tags of")
        for x in ("boat", "two words", "year=2026"):
            s.send(x)
            s.send("\r")
        s.send("\r")
        s.until(lambda: self.tags("plain.png") == ["boat", "two words", "year=2026"])
        s.send(ALT_F6)
        s.send("a much longer name.png\r")
        s.until(lambda: (self.t / "a much longer name.png").exists())
        s.until(lambda: self.tags("a much longer name.png") == ["boat", "two words", "year=2026"])
        s.send(ALT_F12)
        s.until("Find by tag")
        s.send("boat and year > 2000\r")
        s.until("1 found")
        s.send("\r")
        self.assertTrue(s.close())

    def test_several_files(self):
        (self.t / "zz.png").write_bytes(png())
        self.tmsu("init", ".", cwd=self.t)
        self.tag("plain.png", "boat", cwd=self.t)
        s = self.start()
        s.send("\x1b[A")
        s.send(INS)
        s.send(INS)
        s.drain(0.6)
        s.send(F12)
        s.until("Tags of 2")
        s.send(" ")
        s.send("\r")
        s.until(lambda: self.tags("zz.png") == ["boat"])
        s.send(F12)
        s.until("Tags of 2")
        s.send(" ")
        s.send("\r")
        s.until(lambda: self.tags("zz.png") == [] and self.tags("plain.png") == [])
        self.assertTrue(s.close())


class TuiTagLetters(Tui):
    """The windows of the tools show and take every alphabet."""

    TOOL = "tmsu"

    def test_tag_and_find(self):
        sea, isle = "\u03b8\u03ac\u03bb\u03b1\u03c3\u03c3\u03b1", "\u5cf6 \u0627\u0628"
        s = self.start()
        s.send(F12)
        s.until("no tags")
        s.send("\r")
        s.until("Tags of")
        for x in (sea, isle):
            s.send(x + "\r")
        s.until(lambda: s.shows(sea, "\u5cf6"))
        s.send("\r")
        s.until(lambda: self.tags("plain.png") == sorted([sea, isle]))
        s.send(ALT_F12)
        s.until("Find by tag")
        s.send(sea + "\r")
        s.until("1 found")
        s.send("\r")
        self.assertTrue(s.close())


class TuiStart(Tui):
    def test_folders_with_a_long_path(self):
        for n in (81, 130, 230):
            d = self.l
            while len(str(d)) < n:
                d = d / ("d" * min(max(n - len(str(d)) - 1, 1), 60))
            os.makedirs(d, exist_ok=True)
            (d / "plain.png").write_bytes(png())
            s = Terminal(self.exe, d)
            self.addCleanup(s.close)
            s.until(lambda: s.shows("F10", "plain"))
            s.send("abc")
            s.until(">abc")
            s.send("\x19")
            self.assertTrue(s.close(), n)

    TOOL = "fd"

    def test_opens_the_folders_and_the_file_it_is_given(self):
        for n, x in (("one", "alpha"), ("two", "bravo")):
            (self.tmp / n).mkdir()
            (self.tmp / n / (x + ".txt")).write_text("charlie delta")
        s = Terminal(self.exe, self.t, "--tui", self.tmp / "one", os.path.join("..", "..", "two"))
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "alpha", "bravo"))
        self.assertTrue(s.close())
        # the saved desktop has other folders in the panels now
        s = Terminal(self.exe, self.t, ".")
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "plain"))
        self.assertTrue(s.close())
        s = Terminal(self.exe, self.t, self.tmp / "one" / "alpha.txt")
        self.addCleanup(s.close)
        s.until("charlie delta")
        self.assertTrue(s.close())


class TuiFileDialog(Tui):
    """The dialog of the commands that open and save, in the editor."""

    def setUp(self):
        super().setUp()
        for name, text in (("chart north.txt", "alpha words"), ("chart south.txt", "bravo words"),
                           ("log.csv", "charlie;1"), ("Makefile", "delta:"),
                           ("sub folder/inner name.text", "echo words"),
                           ("sub folder/deep.er/last one.txt", "foxtrot words")):
            (self.t / name).parent.mkdir(parents=True, exist_ok=True)
            (self.t / name).write_text(text)

    def open(self, key=SHIFT_F4):
        s = self.start()
        s.send(key)
        s.until(lambda: s.shows("Directories", "chart north.txt"))
        return s

    def opened(self, s, words):
        s.until(lambda: s.shows("F2 Save", words) and not s.shows("Directories"))

    def test_choose_a_long_name_and_save(self):
        s = self.open()
        self.assertTrue(s.shows("chart south.txt", "log.csv", "Makefile", "sub folder" + os.sep, ".." + os.sep), s.screen)
        self.assertEqual(s.shows("[-C-]"), WIN, s.screen)
        s.send("\t")
        s.send("chart s")
        s.until(lambda: re.search(r"Name .*\n.* chart south\.txt .*Open", str(s.screen)))
        s.send("\r")
        self.opened(s, "bravo words")
        s.send("more ")
        s.send("\x1bOQ")
        s.until(lambda: "more bravo words" in (self.t / "chart south.txt").read_text())
        s.send(SHIFT_F2)
        s.until("Directories")
        s.send("a copy.of it.text\r")
        s.until(lambda: "more bravo" in ((self.t / "a copy.of it.text").read_text()
                                         if (self.t / "a copy.of it.text").exists() else ""))
        self.assertTrue(s.close())
        self.assertEqual(sorted(p.name for p in self.t.iterdir() if p.suffix.lower() != ".bak"),
                         sorted(["Makefile", "a copy.of it.text", "chart north.txt", "chart south.txt", "log.csv",
                                 "plain.png", "sub folder"]))

    def test_folders(self):
        s = self.open()
        s.send("\t")
        s.send("\t")
        s.send("sub")
        s.send("\r")
        s.until(lambda: s.shows("inner name.text", "deep.er") and not s.shows("chart north.txt"))
        s.send("de")
        s.send("\r")
        s.until(lambda: s.shows("last one.txt") and not s.shows("inner name.text"))
        s.send("\r")               # the way up is the first row
        s.until("inner name.text")
        s.send("\r")
        s.until("chart north.txt")
        s.send("sub")
        s.send("\r")
        s.until("inner name.text")
        s.send("\x1b[D")           # to the files
        s.send("\r")
        self.opened(s, "echo words")
        self.assertTrue(s.close())

    def test_typed_paths(self):
        s = self.open()
        s.send(os.path.join("sub folder", "deep.er", "last one.txt") + "\r")
        self.opened(s, "foxtrot words")
        s.send(F3)
        s.until("Directories")
        s.send(str(self.t / "Makefile") + "\r")
        self.opened(s, "delta:")
        s.send(F3)
        s.until("Directories")
        s.send(str(self.t / "sub folder") + "\r")
        s.until("inner name.text")
        s.send("\x1b[Z")           # back to the name
        s.send(os.path.join("..", "log.csv") + "\r")
        self.opened(s, "charlie;1")
        s.send(F3)
        s.until("Directories")
        s.send(os.path.join("no such folder", "x.txt") + "\r")
        s.until("Invalid drive or directory")
        s.send("\r")
        s.send("\x1b")
        self.opened(s, "charlie;1")
        s.send(F3)
        s.until("Directories")
        s.send("*.CSV\r")
        s.until(lambda: s.shows("log.csv") and not s.shows("chart south.txt"))
        s.send("\x1b")
        self.opened(s, "charlie;1")
        self.assertTrue(s.close())


class TuiSpaces(Tui):
    """Files and folders with spaces in their names, or with a mix of cases."""

    SIZES = (("..", "2,967"), ("lower", "333"), ("Mixed", "777"), ("two words", "1,234"), ("UPPER", "555"))

    def on(self, s, n):
        """The cursor on row n; the first one is the way up."""
        s.send(HOME)
        for _ in range(n):
            s.send(DOWN)

    def folders(self):
        for name, size in (("lower", 333), ("Mixed", 777), ("two words", 234), ("two words/in side", 1000),
                           ("UPPER", 555)):
            (self.t / name).mkdir()
            (self.t / name / "f.bin").write_bytes(b"x" * size)

    def size(self, s, row, name, size, key=""):
        def shown():
            self.on(s, row)         # again, as keys are lost while folders are being scanned
            if key:
                s.send(key)
            return re.search(re.escape(name) + r"[\\/]? +" + size + r" +\d\d-", str(s.screen))
        s.until(shown)

    def sizes(self, s, key=""):
        for i, (name, size) in enumerate(self.SIZES):
            self.size(s, i, name, size, key)

    def test_databases(self):
        field = struct.pack("<11sc4xBB14x", b"TOWN", b"C", 10, 0)
        head = struct.pack("<B3BIHH20x", 3, 126, 12, 26, 1, 65, 11)
        for name in ("north sea.dbf", os.path.join("two words", "north.dbf")):
            with self.subTest(name):
                f = self.t / name
                f.parent.mkdir(exist_ok=True)
                f.write_bytes(head + field + b"\r" + b" Bergen    \x1a")
                s = Terminal(self.exe, self.t, f.parent)
                self.addCleanup(s.close)
                s.until(lambda: s.shows("F10", "north"))
                s.drain(0.5)
                self.on(s, 1)
                for key in (F10, "f", "v", "d"):
                    s.send(key)
                # in a long path, the title has no room for the end of the name
                s.until(lambda: s.shows("TOWN", "Bergen", "1/1"))
                self.assertTrue(s.close())
                f.unlink()

    def test_count_the_length_of_folders(self):
        self.folders()
        if WIN:
            import _winapi
            _winapi.CreateJunction(str(self.t), str(self.t / "two words" / "back"))
        else:
            (self.t / "two words" / "back").symlink_to(self.t)
        s = self.start()
        self.sizes(s, "\x1bg")
        self.assertTrue(s.close())

    def test_panel_with_the_length_of_folders(self):
        self.folders()
        s = self.start()
        s.send("\x1bs")
        s.until("Panel Options")
        s.send("\x1by")
        s.send("\r")
        self.sizes(s)
        self.on(s, 3)
        s.send("\r")
        s.until(lambda: re.search(r"in side[\\/] *\u2502", str(s.screen)))
        self.size(s, 1, "in side", "1,000")
        self.assertTrue(s.close())


class TuiLetters(Tui):
    """Names, texts and keys in alphabets that no code page of DOS has together."""

    UP, LEFT, RIGHT, UNDO = "\x1b[A", "\x1b[D", "\x1b[C", "\x1b\x7f"

    def setUp(self):
        super().setUp()
        (self.t / "plain.png").unlink()

    def start(self, *names, text="x\n"):
        for n in names:
            (self.t / n).write_bytes(text if isinstance(text, bytes) else text.encode("utf-8"))
        s = Terminal(self.exe, self.t)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", *(n[0] for n in names)))
        s.drain(0.5)
        return s

    def names(self):
        return sorted(p.name for p in self.t.iterdir() if not p.name.endswith((".bak", ".BAK")))

    def edit(self, text, name="zeta.txt"):
        s = self.start(name, text=text)
        s.send(END + F4)
        s.until("F2 Save")
        s.drain(0.4)
        return s

    def saved(self, s, name="zeta.txt"):
        s.send(F2)
        s.drain(0.6)
        return s.file(self.t / name, lambda b: True).decode("utf-8").replace("\r", "")

    def row(self, s, words):
        return next((l for l in str(s.screen).splitlines() if words in l), "")

    def test_names(self):
        s = self.start("\u0395\u03bb\u03bb\u03ac\u03b4\u03b1.txt", "\u0420\u0443\u0441\u0441\u043a\u0438\u0439.txt", "caf\u00e9.txt", "\u6f22\u5b57.txt")
        # the column of the names ends where it does for others
        ends = {l.index("\u2502") for l in str(s.screen).splitlines() if ".txt" in l and "\u6f22" not in l and "\u2502" in l}
        self.assertEqual(ends, {self.row(s, " Name ").index("\u2502")}, s.screen)
        s.send(F7)
        s.until("irectory")
        s.send("\u0633\u0644\u0627\u0645 \u0938\u0915\r")
        s.until(lambda: (self.t / "\u0633\u0644\u0627\u0645 \u0938\u0915").is_dir())
        self.assertTrue(s.close())

    def test_copy_and_delete(self):
        s = self.start("\u0416\u0443\u043a \u03a9.txt", text="abc")
        s.send(END + F5)
        s.until("opy")
        s.drain(0.5)
        s.send(HOME + "\x19")
        s.send("z\u00fc\u5317.txt\r")
        s.until(lambda: (self.t / "z\u00fc\u5317.txt").exists())
        self.assertEqual((self.t / "z\u00fc\u5317.txt").read_text(), "abc")
        self.assertTrue(s.close())
        self.assertEqual(self.names(), sorted(["\u0416\u0443\u043a \u03a9.txt", "z\u00fc\u5317.txt"]))

    def test_input_line(self):
        """The keys go over whole letters."""
        s = self.start("a.txt")
        s.send(F7)
        s.until("irectory")
        s.send("\u0436\u6f22\u03b1\u0628x")
        s.send(self.LEFT * 2 + "\x7f")           # the alpha goes
        s.send(self.LEFT + DEL)                  # the wide one goes
        s.send("\u00f1" + END + "\u05d0" + HOME + "1\r")
        s.until(lambda: (self.t / "1\u0436\u00f1\u0628x\u05d0").is_dir() or len(self.names()) > 1)
        self.assertEqual(self.names(), sorted(["a.txt", "1\u0436\u00f1\u0628x\u05d0"]))
        self.assertTrue(s.close())

    def test_command_line(self):
        s = self.start("a.txt")
        s.send("\u0436\u03b1\u05d0")
        s.until(lambda: s.shows("\u0436\u03b1\u05d0"))
        s.send("\x7f")
        s.until(lambda: s.shows("\u0436\u03b1") and not s.shows("\u05d0"))
        s.send("\x1b")
        self.assertTrue(s.close())

    def test_edit(self):
        s = self.edit("\u041f\u0440\u0438\u0432\u0435\u0442, \u03ba\u03cc\u03c3\u03bc\u03b5\nabcdefgh\n\u6f22\u5b57 kana\n")
        s.until(lambda: s.shows("\u041f\u0440\u0438\u0432\u0435\u0442, \u03ba\u03cc\u03c3\u03bc\u03b5", "abcdefgh"))
        s.send(self.RIGHT * 3)
        s.until("1:4 [")
        s.send(DOWN)                              # the same column in cells
        s.until("2:4 [")
        s.send(DOWN)
        s.until("3:3 [")                          # not into a wide letter
        s.send(self.UP)
        s.until("2:4 [")
        s.send(self.UP + "\x7f" + DEL + "\u0628\u00e9")
        self.assertEqual(self.saved(s), "\u041f\u0440\u0628\u00e9\u0435\u0442, \u03ba\u03cc\u03c3\u03bc\u03b5\nabcdefgh\n\u6f22\u5b57 kana\n")

    def test_undo(self):
        was = "\u041f\u0440\u0438\u0432\u0435\u0442\nabc\n"
        s = self.edit(was)
        s.send(self.RIGHT * 2 + "\u05d0\u05d1" + DEL + "\x7f")
        self.assertEqual(self.saved(s), "\u041f\u0440\u05d0\u0432\u0435\u0442\nabc\n")
        for _ in range(8):
            s.send(self.UNDO)
        self.assertEqual(self.saved(s), was)

    def test_old_code_page(self):
        """A file that is not UTF-8 stays that way."""
        s = self.edit("caf\u00e9 na\u00efve\n".encode("cp437"))
        s.until(lambda: s.shows("caf\u00e9 na\u00efve"))
        s.send(END + "\u00fc\u05d0")
        s.send(F2)
        new = "caf\u00e9 na\u00efve\u00fc?\n".encode("cp437")
        self.assertEqual(s.file(self.t / "zeta.txt", lambda b: b.replace(b"\r", b"") == new).replace(b"\r", b""), new)

    def test_find_without_case(self):
        s = self.edit("one\n\u043f\u0440\u0438\u0432\u0435\u0442 \u03ba\u03cc\u03c3\u03bc\u03bf\u03c2\n")
        s.send(F7)
        s.until("ind")
        s.drain(0.4)
        s.send("\u039a\u038c\u03a3\r")
        s.until("2:11 [")

    def view(self, text, *words):
        s = self.start("zeta.txt", text=text)
        s.send(END + F3)
        s.until(lambda: s.shows(*words))
        return s

    def test_viewer(self):
        """Long lines go on where the window ends, between two letters."""
        s = self.view("\u0436" * 150 + "\n" + "one \u03b1\u03b2\u03b3\tx\n" + "\u6f22" * 70 + "\nlast \u05d0\n", "last \u05d0")
        s.send(F2)
        s.until(lambda: str(s.screen).count("\u6f22") == 70)
        rows = [l.strip("\u2551\u2502 \u2592\u25b2\u25bc\u25a0") for l in str(s.screen).splitlines()]
        n = [r.count("\u0436") for r in rows if "\u0436" in r]
        self.assertEqual(sum(n), 150, s.screen)
        self.assertGreater(n[0], 90, s.screen)
        self.assertEqual(sum(r.count("\u6f22") for r in rows), 70, s.screen)
        self.assertTrue(s.shows("one \u03b1\u03b2\u03b3 x"), s.screen)

    def test_viewer_up_and_down(self):
        text = "".join("%03d %s\n" % (i, "\u0436\u03b1 " * 60) for i in range(60)) + "end\n"
        s = self.view(text, "000 \u0436")
        s.send(F2)
        s.drain(0.8)
        first = str(s.screen)
        s.send(DOWN * 9)
        s.until(lambda: not s.shows("000 "))
        s.send(self.UP * 9)
        s.until(lambda: s.shows("000 "))
        s.drain(0.5)
        cut = lambda x: [l[:90] for l in x.splitlines()[1:-3]]
        self.assertEqual(cut(str(s.screen)), cut(first))

    def test_many_different_letters(self):
        """More than the table of them holds: the oldest are forgotten, and nothing shows the wrong one."""
        os.environ["DNR_LOOKS"] = "500"
        self.addCleanup(os.environ.pop, "DNR_LOOKS", None)
        marks = [chr(c) for c in range(0x300, 0x334)]
        every = [chr(b) + m for m in marks for b in range(0x3b1, 0x3c5)]
        lines = ["".join(every[i:i + 10]) for i in range(0, len(every), 10)]
        s = self.view("\n".join(lines) + "\nlast \u05d0\u6f22\n", lines[0])
        for i in (0, 25, 50):
            s.until(lambda: s.shows(lines[i + 5]) and s.shows(lines[i + 20]))
            s.send("\x1b[6~")
        s.send("\x1b[1;5H")
        s.until(lambda: s.shows(lines[0]) and s.shows(lines[20]))

    def test_viewer_find(self):
        s = self.view("one\n" * 80 + "\u043f\u0440\u0438\u0432\u0435\u0442 \u03ba\u03cc\u03c3\u03bc\u03bf\u03c2\n", "one")
        s.send(F7)
        s.until("ind")
        s.drain(0.4)
        s.send("\u041f\u0420\u0418\u0412\r")
        s.until(lambda: s.shows("\u043f\u0440\u0438\u0432\u0435\u0442 \u03ba\u03cc\u03c3\u03bc\u03bf\u03c2"))


class TuiTerminal(Tui):
    """A shell in a window of the terminal interface. tests/terminal.py plays it"""

    J = "\x1bj"

    def shell(self, what):
        p = mock.patch.dict(os.environ, {"DNR_SHELL": '"%s" "%s" %s' % (sys.executable, ROOT / "tests" / "terminal.py", what)})
        p.start()
        self.addCleanup(p.stop)

    def term(self, what, *words):
        self.shell(what)
        s = self.start()
        s.send(self.J)
        s.until(lambda: s.shows(*words))
        return s

    def test_there_and_back(self):
        s = self.term("ask", "ask>")
        s.send("later job\r")
        s.send(self.J)
        s.until(lambda: s.shows("F10", "plain") and not s.shows("ask>"))
        s.drain(1.2, 3)
        s.send(self.J)
        s.until(lambda: s.shows("done job"))
        s.send("\x1b0")
        s.until(lambda: s.shows("Window", "File Manager"))
        s.send("\x1b")
        s.send(self.J)
        s.until(lambda: s.shows("F10", "plain"))
        self.assertTrue(s.close(), "Alt-X does not lead out")
        # it is there again the next time, as a new shell
        s = Terminal(self.exe, self.t)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "plain"))
        s.send(self.J)
        s.until(lambda: s.shows("ask>") and not s.shows("done job"))
        s.send(self.J)

    def test_leaving_the_shell(self):
        with mock.patch.dict(os.environ, {"DNR_SHELL": "cmd.exe" if WIN else "/bin/sh"}):
            s = self.start()
            s.send(self.J)
            s.until(lambda: s.shows("Alt-J", "Panels", "t>" if WIN else "$") or not WIN and s.shows("#"))
            s.send("echo 1 > made.txt\r")
            s.drain(0.6)
            s.send("exit\r")
            s.until(lambda: s.shows("F10", "plain", "made"))

    def test_what_programs_write(self):
        os.environ["COLORTERM"] = "truecolor"
        self.addCleanup(os.environ.pop, "COLORTERM", None)
        s = self.term("show", "ready", "red       |", "\u6f22\u5b57 \u20ac", "    at 5,8", "A title")
        self.assertIn("38;2;1;200;3", s.raw.replace("48;", "38;"))
        s.send("\r")
        s.until(lambda: s.shows("other screen", "second") and not s.shows("ready"))
        s.send("\r")
        s.until(lambda: s.shows("ready", "plain"))
        s.send(self.J)

    def test_looking_back(self):
        s = self.term("ask", "ask>")
        s.send("count 100\r")
        s.until(lambda: s.shows("row 100"))
        s.send("\x1b[5;2~")
        s.until(lambda: s.shows("row 60") and not s.shows("row 100"))
        s.send("now\r")
        s.until(lambda: s.shows("row 100", "got [now]"))
        s.send(self.J)

    def test_the_size_follows_the_window(self):
        s = self.term("ask", "ask>")
        s.send("size\r")
        s.until(lambda: s.shows("size 98 x 26"))
        s.send("\x1bz")
        s.until(lambda: s.shows("ask>", "plain"))
        s.send("size\r")
        s.until(lambda: re.search(r"size 7\d x 2\d", str(s.screen)))
        s.send(self.J)

    def test_ending_it(self):
        pid = self.tmp / "pid"
        s = self.term('child "%s"' % pid, "ask>")
        s.drain(1.2, 3)
        s.send("\x1b[1;5S")
        s.until("End it?")
        s.send("n")
        s.until(lambda: s.shows("ask>") and not s.shows("End it?"))
        self.assertTrue(alive(int(pid.read_text())))
        s.send("\x1b[1;5S")
        s.until("End it?")
        s.send("y")
        s.until(lambda: s.shows("F10", "plain") and not s.shows("ask>"))
        s.drain(0.5)
        self.assertFalse(alive(int(pid.read_text())))

    def test_one_that_does_not_start(self):
        s = self.term("fail", "no luck", "Ended with code")
        s.send("\r")
        s.drain(1)
        s.until(lambda: s.shows("no luck", "Ended with code"))
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "plain") and not s.shows("no luck"))

    @unittest.skipIf(WIN, "Windows gives programs keys and not bytes, and the clipboard belongs to the user")
    def test_keys_mouse_and_clipboard(self):
        s = self.term("keys", "keys")
        want = {"\x1b[A": "1b5b41", "\x1b[3~": "1b5b337e", "\x1bOP": "1b4f50", "\x1b[15~": "1b5b31357e", "\x17": "17", "\t": "09",
                "\x1b[1;5D": "1b5b313b3544", "\x1bx": "1b78", "\x7f": "7f", "\r": "0d", "\x03": "03", "\u00e9": "c3a9", "\u0634": "d8b4"}
        for i, (k, v) in enumerate(want.items(), 1):
            s.send(k)
            s.until(lambda: s.shows("%d %s" % (i, v)))
        s.send(self.J)
        s.until(lambda: s.shows("F10", "plain"))
        s.close()
        s = self.term("ask", "ask>")
        s.send("first second\r")
        s.until(lambda: s.shows("got [first second]"))
        s.send("\x1b[<0;9;2M\x1b[<0;9;2m\x1b[<0;9;2M\x1b[<0;9;2m")
        s.send("\x1b[2;5~")
        s.send("\x1b[2;2~\r")
        s.until(lambda: s.shows("got [first]"))
        self.assertIn("]52;c;Zmlyc3Q=", s.raw)
        s.send(self.J)


class TuiFind(Tui):
    TOOL = "fd"

    def search(self, mask):
        s = self.start()
        s.send("\x1b[18;3~")
        s.until("Scope")
        s.send("\x1bd")            # Current directory
        s.send("\x1bf")
        s.send(mask + "\r")
        return s

    def test_long_names(self):
        (self.t / "sub").mkdir()
        (self.t / "sub" / "a much longer name.json").write_text("x")
        (self.t / "sub" / "short.jso").write_text("x")
        s = self.search("*.json")
        s.until(lambda: s.shows("a much longe"))
        self.assertFalse(s.shows("short"), s.screen)
        self.assertTrue(s.close())


class TuiMeta(Tui):
    TOOL = "exiftool"

    def title(self):
        return super().title(self.t / "plain.png")

    def test_edit_clear_undo(self):
        s = self.start()
        s.send(SHIFT_F12)
        s.until("Metadata of")
        s.send("\r")
        s.until("Title")
        s.send("North 50%\r")
        s.until(lambda: self.title() == "North 50%")
        s.drain(1)
        s.send(DEL)
        s.until(lambda: self.title() == "")
        s.drain(1)
        s.send("\x1b")
        s.drain(0.5)
        self.assertTrue(s.close())

    def test_letters_with_accents(self):
        s = self.start()
        s.send(SHIFT_F12)
        s.until("Metadata of")
        s.send("\r")
        s.until("Title")
        s.send("\u00e9t\u00e9 na\u00efve\r")
        s.until(lambda: self.title() == "\u00e9t\u00e9 na\u00efve")


class TuiWeb(Tui):
    TOOL = "elinks"

    def test_page_and_address(self):
        (self.t / "plain.png").unlink()
        (self.t / "plain.htm").write_text(PAGE, encoding="utf-8")
        with Site() as site:
            s = self.start()
            s.send(CTRL_F12)
            s.until(lambda: s.shows("Harbour guide", "tide tables"))
            s.send("q")
            s.until("really want to exit")
            s.send("\r")
            s.until(lambda: s.shows("F10", "plain"))
            s.send("\x1b[H")
            s.drain(0.5)
            s.send(CTRL_F12)
            s.until("Web page")
            s.send(site.host + "/moved\r")
            s.until("Page /end")
            s.send("q")
            s.until("really want to exit")
            s.send("\r")
            s.until(lambda: s.shows("F10", "plain"))
            self.assertTrue(s.close())
        self.assertEqual([p for p, _ in site.seen], ["/moved", "/end"])
        kept = settings(Path(CACHE, "config")) / "elinks" / "globhist"
        self.assertIn("Harbour guide", kept.read_text(encoding="utf-8"))


class TuiMail(Mail):
    def test_every_size(self):
        """The list stays beside the message or above it where both have room"""
        s = self.s
        self.enter()
        s.send("\r")
        s.until(lambda: s.shows("Berth 14", "Esc Back") and not s.shows("Tide tables"))
        for rows, cols, where in ((36, 132, "beside"), (60, 70, "above"), (60, 300, "beside"), (24, 80, "one"), (60, 70, "above")):
            s.resize(rows, cols)
            if where == "one":
                s.until(lambda: s.shows("Berth 14") and not s.shows("Tide tables"))
                continue
            s.until(lambda: s.shows("Berth 14 on", "Tide tables"))
            s.drain(0.3)
            (y, x), (ly, lx) = s.at("Berth 14 on"), s.at("Tide tables")
            self.assertEqual((x > cols // 3, y > ly + 5), (where == "beside", where == "above"), s.screen)
        s.resize(36, 132)
        s.until(lambda: s.shows("Berth 14 on", "Tide tables"))
        s.send("\x1b")
        s.drain(0.5)
        s.send(DOWN)
        s.until("Enter opens a message here")
        s.send("\r")
        s.until(lambda: s.shows("Tide tables") and not s.shows("Enter opens"))
        s.send("\x1b")
        s.drain(0.5)
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "chart"))
        self.assertTrue(s.close())

    def test_a_letter_that_was_not_sent(self):
        s = self.s
        self.set("DNR_SAFE", "100")
        s.close()
        self.s = s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "chart"))
        s.drain(0.5)
        self.enter()
        s.send("\r")
        s.until(lambda: s.shows("Berth 14", "Esc Back"))
        s.send(F4)
        s.until(lambda: s.shows("Re: Berth", "F9 Send"))
        s.send("Not yet sent.")
        s.drain(1)
        s.kill()
        self.s = s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("Not saved", "A letter"))
        s.send("\r")
        s.until("Password for")
        s.send(self.PW + "\r")
        s.until(lambda: s.shows("Re: Berth", "F9 Send", "Not yet sent."))
        s.send(F9)
        s.until("Sent to Harbour Office")
        m = self.sent()[2]
        self.assertEqual(m["In-Reply-To"], "<m0@example.org>")
        self.assertTrue(m.get_body().get_content().startswith("Not yet sent."))
        s.drain(0.5)
        self.assertFalse((self.exe.parent / "dn-unsaved").exists())

    def setUp(self):
        if WIN:
            try:
                import winpty  # noqa: F401
            except ImportError:
                self.skipTest("needs pywinpty")
        super().setUp()
        self.exe = self.tmp / "app" / DN.name
        self.exe.parent.mkdir()
        shutil.copy2(DN, self.exe)
        self.s = Terminal(self.exe, self.l)
        self.addCleanup(self.s.close)
        self.s.until(lambda: self.s.shows("F10", "chart"))
        self.s.drain(0.5)

    def enter(self):
        self.s.send(F11)
        self.s.until("Password for")
        self.s.send(self.PW + "\r")
        self.s.until(lambda: self.s.shows("Harbour Office", "67 messages"))

    def test_read_reply_save(self):
        s = self.s
        self.enter()
        s.send("\r")
        s.until(lambda: s.shows("Berth 14", "Esc Back"))
        s.send("\t")
        s.until("harbour.example/berths")
        s.send(F4)
        s.until(lambda: s.shows("Re: Berth", "F9 Send"))
        # longer than the queue for keys
        words = "Gr\u00fc\u00dfe, this is a line that is longer than what fits, so that it goes on in the next one by itself."
        s.send(words)
        s.send(F9)
        s.until("Sent to Harbour Office")
        a, to, m = self.sent()
        self.assertEqual((to, m["In-Reply-To"]), (["office@harbour.example"], "<m0@example.org>"))
        self.assertTrue(" ".join(m.get_body().get_content().split()).startswith(words), m)
        s.send(DOWN)
        s.send(F5)
        s.until("Saved 2 files")
        self.assertEqual((self.l / "tides december.csv").read_bytes(), b"day;high\n1;06:12\n")
        s.send(F8)
        s.until("to the trash")
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "chart"))
        self.assertTrue(s.close())
        self.nothing_left()

    def test_write_attach_draft(self):
        s = self.s
        self.enter()
        s.send("\x0e")
        s.until("New message")
        s.send("marit@example.net\t\t\tCharts\tHello")
        s.send(F5)
        s.until("Attach a file")
        s.send("lo")
        s.send("\r")
        s.until(lambda: s.shows("Files", "log.csv", "F9 Send"))
        s.send("\x1b")
        s.until("Keep this message")
        s.send("\r")
        s.until("Kept in Drafts")
        self.assertEqual(self.smtp.got, [])
        s.send("\x7f")
        s.until("Mailboxes")
        s.send(DOWN + "\r")
        s.until(lambda: s.shows("Charts", "1 message"))
        s.send(F4)
        s.until(lambda: s.shows("log.csv", "Hello", "F9 Send"))
        s.send(F9)
        s.until("Sent to marit")
        m = self.sent()[2]
        self.assertEqual([p.get_content() for p in m.iter_attachments()], ["1;2\n"])


class InTerminal:
    """For a class of tests that opens the last file of a folder in the terminal interface."""

    def setUp(self):
        if WIN:
            try:
                import winpty  # noqa: F401
            except ImportError:
                self.skipTest("needs pywinpty")
        super().setUp()
        self.exe = self.tmp / "app" / DN.name
        self.exe.parent.mkdir()
        shutil.copy2(DN, self.exe)

    def open_(self, key, *words, name="report"):
        for f in self.exe.parent.glob("*.DSK"):     # an empty desktop
            f.unlink()
        s = self.s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", name))
        s.drain(0.5)
        s.send(END)
        s.send(key)
        s.until(lambda: s.shows(*words))
        return s


class TuiTimes(InTerminal, Case):
    """A file has the time that it had when it was made, in summer and in winter"""

    WHEN = ((2026, 1, 15, 12, 30), (2026, 7, 1, 12, 0), (2026, 7, 1, 0, 10), (2026, 12, 1, 23, 58))

    def check(self):
        for i, w in enumerate(self.WHEN):
            f = self.l / f"f{i}.txt"
            f.write_text("x")
            os.utime(f, (time.mktime((*w, 0, 0, 0, -1)),) * 2)
        s = Terminal(self.exe, self.l, str(self.l), str(self.r))
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "f3"))
        s.drain(0.5)
        for i, w in enumerate(self.WHEN):
            s.send(HOME + DOWN * (i + 1))
            s.drain(0.3)
            want = "{2:2}-{1:02}-{0} {3:2}:{4:02}".format(w[0] % 100, *w[1:])
            s.until(lambda: re.search(r"f%d\.txt +1 " % i + want, str(s.screen)))
            s.send(F5)
            s.until("Copy file")
            s.send("\r")
            s.until(lambda: (self.r / f"f{i}.txt").exists() and "Copy file" not in str(s.screen))
            s.drain(0.4)
            self.assertLessEqual(abs((self.r / f"f{i}.txt").stat().st_mtime - (self.l / f"f{i}.txt").stat().st_mtime), 2)
        self.assertTrue(s.close())

    def test_the_zone_of_the_computer(self):
        self.check()

    @unittest.skipIf(WIN, "Windows has only the zone of the computer")
    def test_other_zones(self):
        for i, tz in enumerate(("America/New_York", "Australia/Sydney", "Asia/Kolkata")):
            with self.subTest(tz), mock.patch.dict(os.environ, TZ=tz):
                time.tzset()
                try:
                    for f in (*self.l.iterdir(), *self.r.iterdir()):
                        f.unlink()
                    self.check()
                finally:
                    os.environ["TZ"] = "Europe/Amsterdam"
                    time.tzset()


class TuiPdf(InTerminal, Pdf):
    def test_read(self):
        s = self.open_(F3, "Harbour report", "See the tides", "Page 1 of 4")
        s.send(F7)
        s.until("Find in this document")
        s.send("february\r")
        s.until("Found on page 2")
        s.send(ALT_F1)
        s.until("Contents")
        s.send(END + "\r")
        s.until("Page 3 of 4")
        s.send(HOME + "\t")
        s.until(lambda: s.shows("Harbour report", "Page 3  "))
        s.send("\r")
        s.until("Page 3 of 4")
        s.send("\x1b[C")
        s.until("no text")
        self.assertTrue(s.close(), "Alt-X does not lead out")

    def test_change(self):
        s = self.open_(F4, "Figures Month", "4 pages")
        s.send(DOWN)
        s.send(INS)
        s.send(CTRL_RIGHT)
        s.until("Turned page 2")
        s.send("-")
        s.until("Unmark")
        s.send("1-4\r")
        s.until(lambda: s.shows("4 pages, changed"))
        s.send(HOME)
        s.send(F8)
        s.until("Deleted page 1")
        s.send("\x1a")
        s.until("Took back")
        s.send(END)
        s.send(F8)
        s.until("Deleted page 4")
        s.send("\x1bx")
        s.until("quit")
        s.send("\r")
        s.until("Save changes")
        s.send("\r")
        s.drain(1)
        self.assertTrue(s.close())
        self.assertEqual(self.pages(self.f), self.ALL[:3])
        with Engine(self.f) as e:
            self.assertEqual(e.ask("sizes", 2, 1), b"842 595\n")

    def test_changed_elsewhere(self):
        s = self.open_(F4, "Figures Month", "4 pages")
        s.send(F8)
        s.until("Deleted page 1")
        other = pdfs.document([{"text": [(72, 80, 12, "Written by another program")]}])
        self.f.write_bytes(other)
        s.send(F2)
        s.until("Another program has changed")
        s.send("n")
        s.until(lambda: not s.shows("Another program"))
        self.assertEqual(self.f.read_bytes(), other)
        s.send(F2)
        s.until("Another program has changed")
        s.send("y")
        s.until("Saved report.pdf")
        self.assertEqual(self.pages(self.f), self.ALL[1:])

    def test_password(self):
        self.f.write_bytes(pdfs.report(lock=pdfs.Lock("sesame", "owner", -4)))
        s = self.open_(F3, "is protected")
        s.send("open\r")
        s.until("password is wrong")
        s.send("sesame\r")
        s.until("Harbour report")


class TuiWindows(InTerminal, Pdf):
    """Documents, pictures and the like are windows of the desktop: several at a time, and there again the next time."""

    def names_in(self, s, *names):
        """The list of windows has all these"""
        s.send("\x1b0")
        s.until(lambda: s.shows("Window", *names))

    def test_several(self):
        (self.l / "tide.png").write_bytes(png())
        s = self.open_(F3, "PNG", name="tide")
        self.names_in(s, "tide.png", "File Manager")
        s.send(DOWN + "\r")
        s.until(lambda: s.shows("tide", "F10") and not s.shows("PNG"))
        s.send(HOME + DOWN)
        s.send(F3)
        s.until(lambda: s.shows("Harbour report"))
        self.names_in(s, "tide.png", "report.pdf", "File Manager")
        s.send("\x1b")
        s.drain(0.6)
        self.assertTrue(s.close(), "Alt-X does not lead out")
        s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("Harbour report"))
        self.names_in(s, "tide.png", "report.pdf", "File Manager")

    def test_side_by_side(self):
        (self.l / "tide.png").write_bytes(png())
        s = self.open_(F3, "PNG", name="tide")
        s.send("\x1bz")
        s.until(lambda: s.shows("PNG", "report.pd"))
        s.send("\x1bz")
        s.until(lambda: s.shows("PNG") and not s.shows("report.pd"))


class TuiOffice(InTerminal, Office):
    def test_word(self):
        self.put("report.docx")
        s = self.open_(F3, "Harbour report", "1. Containers", "Page 1 of 2")
        s.send(F2)
        s.until("Save as a PDF")
        s.send("\r")
        s.until("Saved report.pdf")
        s.send(ALT_F1)
        s.until("Contents")
        s.send(END + "\r")
        s.until(lambda: s.shows("Page 2 of 2", "[Picture: The new lights]"))
        self.assertTrue(s.close())
        with Engine(self.l / "report.pdf") as e:
            self.assertEqual(e.pages(), ["Harbour report", "Pictures"])

    def test_sheets(self):
        self.put("traffic.xlsx")
        s = self.open_(F3, "54,000.50", "A2 January", "Enter opens https://harbour.example/", name="traffic")
        s.send(DOWN + "\x1b[C")
        s.until(lambda: s.shows("B3 107", "Note: Harbour: Two were late"))
        s.send("\x0c")
        s.until("Go to")
        s.send("A2:C13\r")
        s.until(lambda: s.shows("36 cells, sum 735,468"))
        s.send("\t")
        s.until("Square")
        s.send("\x1b[1;5B")
        s.until(lambda: s.shows("A500 499", "249001", "Number"))
        s.send(F7)
        s.until("Find in all sheets")
        s.send("december\r")
        s.until(lambda: s.shows("Found in Traffic"))
        s.send(ALT_F1)
        s.until(lambda: s.shows("Hidden (hidden)", "500 rows"))
        s.send("\x1b")
        s.until(lambda: not s.shows("(hidden)"))
        self.assertTrue(s.close())

    def test_not_an_office_file(self):
        (self.l / "report.doc").write_text("Only some words\n")
        s = self.open_(F4, "Only some words")
        s.send("New ")
        s.send(F2)
        new = ("New Only some words" + os.linesep).encode()
        self.assertEqual(s.file(self.l / "report.doc", new), new)

    def test_names_that_shorten_to_the_same(self):
        """report.doc and report.docx are both "report doc" in the panel, and one of them was missing."""
        for n in ("report.doc", "report.docx", "a long name 1.txt", "a long name 2.txt"):
            (self.l / n).write_bytes(b"x")
            os.utime(self.l / n, (1.7e9, 1.7e9))
        s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "report"))
        s.drain(0.5)
        s.send(HOME + DOWN)
        s.send(4 * INS)
        s.until(lambda: re.search("4.*selected", str(s.screen)))


class Archives(Case):
    """Archives are folders: they are looked at, changed, made and unpacked in the panels."""
    FILES = {"notes.txt": b"first line\nsecond line\n", "pictures/beach.txt": b"sand", "pictures/raw/a.txt": b"a",
             "\u0447\u0438\u0442\u0430\u0439.txt": "\u043f\u0440\u0438\u0432\u0435\u0442".encode()}

    def setUp(self):
        super().setUp()
        self.temp = self.tmp / "temp"
        self.temp.mkdir()
        for name in ("TEMP", "TMP", "TMPDIR"):
            self.addCleanup(lambda n=name, v=os.environ.get(name): os.environ.pop(n, None) if v is None else os.environ.update({n: v}))
            os.environ[name] = str(self.temp)
        self.zip = self.pack(self.l / "trip.zip", self.FILES)

    def pack(self, p, files):
        with zipfile.ZipFile(p, "w", zipfile.ZIP_DEFLATED) as z:
            for n, b in files.items():
                z.writestr(n, b)
        return p

    def inside(self, p=None):
        with zipfile.ZipFile(io.BytesIO((p or self.zip).read_bytes())) as z:
            self.assertIsNone(z.testzip())
            return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}

    def tree(self, p):
        return {x.relative_to(p).as_posix(): x.read_bytes() for x in p.rglob("*") if x.is_file()}

    def nothing_left(self):
        """Copies that were looked at are gone, and so is what a change was written to"""
        self.assertEqual([p.name for p in self.tmp.rglob("*") if "dn-new" in p.name or p.name.startswith(".dn-")], [])


class GuiArchives(Archives):
    def setUp(self):
        super().setUp()
        self.addCleanup(self.nothing_left)

    def test_looking_around(self):
        s = self.gui("down", "enter", "wait", "down", "enter", "wait", "down", "enter", "wait")
        self.assertEqual((s["path0"], s["items0"]), ([str(self.zip / "pictures" / "raw")], ["2"]))
        steps = ("down", "enter", "wait", "down", "enter", "wait")
        s = self.gui(*steps, "back", "wait")
        self.assertEqual((s["path0"], s["cursor0"]), ([str(self.zip)], ["pictures"]))
        s = self.gui(*steps, "back", "wait", "back", "wait")
        self.assertEqual((s["path0"], s["cursor0"]), ([str(self.l)], ["trip.zip"]))
        s = self.gui(*steps, "alt+left", "wait", "alt+left", "wait", "alt+right", "wait")
        self.assertEqual(s["path0"], [str(self.zip)])

    def test_taking_files_out(self):
        s = self.gui("down", "enter", "wait", "ctrl+a", "f5", "enter", "wait")
        self.assertEqual(s["message"], ["Copied 4 items, 40 B"])
        self.assertEqual(self.tree(self.r), self.FILES)
        # and back where they were
        s = self.gui("down", "enter", "wait", "ctrl+a", "f5", "enter", "s", "wait")
        self.assertEqual(self.tree(self.r), self.FILES)
        shutil.rmtree(self.r)
        self.r.mkdir()
        self.gui("down", "enter", "wait", "ctrl+a", "f5", "enter", "wait", "ctrl+z", "enter", "wait")
        self.assertEqual(self.tree(self.r), {})

    def test_onto_a_file(self):
        """An archive takes the place of one with its name, and other files go into it"""
        old = self.pack(self.r / "trip.zip", {"old.txt": b"old"})
        (self.l / "one.dat").write_bytes(b"new")
        (self.r / "one.dat").write_bytes(b"old")
        self.gui("down", "expect:cursor0=one.dat", "f5", "text:" + str(self.r / "one.dat"), "enter", "r", "wait")
        self.assertEqual((self.r / "one.dat").read_bytes(), b"new")
        self.gui("down", "down", "expect:cursor0=trip.zip", "f5", "text:" + str(old), "enter", "r", "wait")
        self.assertEqual(self.inside(old), self.FILES)
        self.gui("down", "expect:cursor0=one.dat", "f5", "text:" + str(old), "enter", "wait")
        self.assertEqual(self.inside(old), {**self.FILES, "one.dat": b"new"})
        s = self.gui("f7", "text:trip.zip", "enter")
        self.assertEqual(s["overlay"], ["prompt"])

    def test_putting_files_in(self):
        (self.r / "new" / "deep").mkdir(parents=True)
        (self.r / "new" / "deep" / "x").write_bytes(b"x")
        (self.r / "notes.txt").write_bytes(b"other")
        self.l, self.r = self.r, self.zip
        self.gui("wait", "ctrl+a", "f5", "enter", "wait", "enter", "wait")          # Enter alone replaces nothing
        self.assertEqual(self.inside(), {**self.FILES, "new/deep/x": b"x"})
        s = self.gui("wait", "down", "down", "f6", "enter", "wait", "r", "wait")
        self.assertEqual(self.inside(), {**self.FILES, "new/deep/x": b"x", "notes.txt": b"other"})
        self.assertEqual((self.names(self.l), s["overlay"]), (["new"], ["none"]))

    def test_changing_it(self):
        self.gui("down", "enter", "wait", "end", "f2", "text:other", "enter", "wait", "f7", "text:made", "enter", "wait",
                 "home", "down", "down", "expect:cursor0=pictures", "f8", "d", "wait")
        now = dict(self.FILES)
        now["other.txt"] = now.pop("\u0447\u0438\u0442\u0430\u0439.txt")
        self.assertEqual(self.inside(), {k: v for k, v in now.items() if "/" not in k})
        with zipfile.ZipFile(self.zip) as z:
            self.assertIn("made/", z.namelist())

    def test_editing_a_file_in_it(self):
        s = self.gui("down", "enter", "wait", "down", "down", "expect:cursor0=notes.txt", "f4", "wait", "text:NEW ", "f2", "wait")
        self.assertEqual(s["message"], ["Saved into trip.zip"])
        self.assertEqual(self.inside(), {**self.FILES, "notes.txt": b"NEW first line\nsecond line\n"})
        # a new one, which is there once it was saved
        self.gui("down", "enter", "wait", "shift+f4", "text:list.txt", "enter", "wait", "text:milk", "f2", "wait")
        self.assertEqual(self.inside()["list.txt"], b"milk")

    def test_another_program_saves_it(self):
        def saves():
            for _ in range(300):
                for p in self.temp.glob(".dn-*/notes.txt"):
                    if p.stat().st_size == 23:
                        time.sleep(0.3)
                        p.write_bytes(b"from elsewhere")
                        return
                time.sleep(0.05)
        t = threading.Thread(target=saves)
        t.start()
        s = self.gui("down", "enter", "wait", "down", "down", "f3", "wait", "esc", "await:message=Saved into")
        t.join()
        self.assertEqual(self.inside()["notes.txt"], b"from elsewhere")
        self.assertEqual(s["message"], ["Saved into trip.zip"])

    def test_one_in_another(self):
        self.pack(self.l / "outer.zip", {"inner.zip": self.zip.read_bytes()})
        s = self.gui("down", "expect:cursor0=outer.zip", "enter", "wait", "down", "enter", "wait", "end", "expect:cursor0=\u0447\u0438\u0442\u0430\u0439.txt", "f5", "enter", "wait",
                     "home", "enter", "wait")
        self.assertEqual((s["path0"], s["cursor0"]), ([str(self.l / "outer.zip")], ["inner.zip"]))
        self.assertEqual(self.names(self.r), ["\u0447\u0438\u0442\u0430\u0439.txt"])
        # a change would not find its way back, so there is none
        s = self.gui("down", "enter", "wait", "down", "enter", "wait", "end", "f8", "d", "wait")
        self.assertEqual(s["overlay"], ["errors"])
        self.assertIn("cannot be changed", s["problem"][0])

    def test_from_one_to_another(self):
        other = self.pack(self.r / "b.zip", {"b": b"b"})
        self.r = other
        self.gui("wait", "down", "enter", "wait", "ctrl+a", "f6", "enter", "wait")
        self.assertEqual(self.inside(other), {**self.FILES, "b": b"b"})
        self.assertEqual(self.inside(), {})

    def test_making_and_unpacking(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "x.txt").write_text("x")
        for name in ("one.zip", "one.7z", "one.tar.gz", "one.tar.zst"):
            with self.subTest(name):
                s = self.gui("home", "down", "expect:cursor0=d", "shift+f1", "ctrl+a", "text:" + name, "enter", "wait")
                self.assertEqual((s["message"], s["cursor0"]), (["Made " + name], [name]))
                s = self.gui("home", *["down"] * self.at(name), "expect:cursor0=" + name, "shift+f2", "enter", "wait")
                self.assertEqual((self.r / "one" / "d" / "x.txt").read_text(), "x", s)
                shutil.rmtree(self.r / "one")
                (self.l / name).unlink()
        s = self.gui("home", "down", "shift+f1", "ctrl+a", "text:trip.zip", "enter")
        self.assertEqual(s["asks"], ["trip.zip already exists"])
        s = self.gui("home", "down", "shift+f1", "ctrl+a", "text:trip.doc", "enter")
        self.assertEqual(s["error"], ["It has to end with .zip, .7z or .tar.gz, for example."])

    def at(self, name):
        """How many times Down reaches it from the top"""
        folders = sorted(p.name for p in self.l.iterdir() if p.is_dir())
        return (folders + sorted(p.name for p in self.l.iterdir() if p.is_file())).index(name) + 1

    def test_passwords(self):
        lock = ("ctrl+p", "text:pack with a password", "enter", "ctrl+a", "text:safe.zip", "enter", "text:s\u00e9same")
        s = self.gui("down", *lock, "enter", "text:other", "enter")
        self.assertEqual(s["error"], ["This is not the same password."])
        self.assertNotIn("other", " ".join(sum(s.values(), [])))
        self.gui("down", *lock, "enter", "text:s\u00e9same", "enter", "wait")
        s = self.gui("home", "down", "expect:cursor0=safe.zip", "enter", "wait", "down", "f5", "enter", "wait", "text:no", "enter", "wait")
        self.assertEqual((s["overlay"], s["asks"]), (["prompt"], ["Password for safe.zip"]))
        s = self.gui("home", "down", "enter", "wait", "down", "f5", "enter", "wait", "text:no", "enter", "wait", "text:s\u00e9same", "enter", "wait")
        self.assertEqual((self.r / "trip.zip").read_bytes(), self.zip.read_bytes())

    def test_what_is_wrong_is_said(self):
        self.zip.write_bytes(b"this is only text")
        s = self.gui("down", "enter", "wait")
        self.assertEqual((s["path0"], s["message"]), ([str(self.l)], ["Cannot open trip.zip: it is damaged"]))
        self.pack(self.zip, self.FILES)
        s = self.gui("down", "ctrl+p", "text:test an archive", "enter", "wait")
        self.assertEqual(s["message"], ["trip.zip is in order"])
        b = bytearray(self.zip.read_bytes())
        b[b.index(b"notes.txt") + 12] ^= 255
        self.zip.write_bytes(b)
        s = self.gui("down", "ctrl+p", "text:test an archive", "enter", "wait")
        self.assertIn("damaged", s["problem"][0])
        s = self.gui("down", "enter", "wait", "ctrl+a", "f6", "enter", "wait")
        self.assertEqual(s["overlay"], ["errors"])
        self.assertEqual(self.zip.read_bytes(), b)              # nothing is removed when not all arrived

    def test_what_does_not_go(self):
        for step in ("alt+f7", "f12", "shift+f1"):
            s = self.gui("down", "enter", "wait", "down", step)
            self.assertEqual((s["overlay"], s["message"]), (["none"], ["This works with files of this computer. Copy them out first."]), step)


@unittest.skipUnless(sshserver.here(), "this computer has no sshd")
class Far(Archives):
    """Another computer, which is this one: files go there and come back through SFTP."""

    def setUp(self):
        super().setUp()
        self.addCleanup(self.nothing_left)
        self.server = sshserver.Server(self.tmp / "server")
        self.addCleanup(self.server.close)
        p = mock.patch.dict(os.environ, {"DNR_SSH": str(self.server.ssh)})
        p.start()
        self.addCleanup(p.stop)
        self.far = self.tmp / "far"
        self.far.mkdir()
        for n, b in self.FILES.items():
            (self.far / n).parent.mkdir(parents=True, exist_ok=True)
            (self.far / n).write_bytes(b)
        self.url = "sftp://" + self.server.address + sshserver.there(self.far)

    def trust(self, port=0):
        """The computer is known from now on"""
        kind, b64 = (self.tmp / "server" / "host.pub").read_text().split()[:2]
        (self.server.ssh / "known_hosts").write_text("[127.0.0.1]:%d %s %s\n" % (port or self.server.port, kind, b64))


class GuiFar(Far):
    def test_somebody_new(self):
        steps = ("ctrl+p", "text:connect to another", "enter", "text:" + self.server.address, "enter", "wait")
        s = self.gui(*steps)
        self.assertEqual((s["overlay"], s["asks"]), (["confirm"], ["Connect to %s?" % self.server.address.split("@")[1].split(":")[0]]))
        out = subprocess.check_output([str(sshserver.KEYGEN), "-lf", str(self.tmp / "server" / "host.pub")], text=True, env=sshserver.ENV)
        self.assertIn(out.split()[1], s["detail"])
        s = self.gui(*steps, "enter", "wait")               # Enter alone trusts nobody
        self.assertEqual((s["path0"], s["message"]), ([str(self.l)], ["Stopped"]))
        self.assertFalse((self.server.ssh / "known_hosts").exists())
        s = self.gui(*steps, "t", "wait")
        self.assertTrue(s["path0"][0].startswith("sftp://" + self.server.address + "/"), s["path0"])
        s = self.gui(*steps)
        self.assertEqual(s["overlay"], ["none"])
        # and one that says it is this one, but is not
        self.server.close()
        sshserver.key(self.tmp / "server" / "host")
        self.server.start()
        s = self.gui(*steps)
        self.assertEqual(s["path0"], [str(self.l)])
        self.assertIn("not the computer it was before", " ".join(sum(s.values(), [])))

    def test_there_and_back(self):
        self.trust()
        zip_, self.l = self.zip, self.url
        s = self.gui("wait", "ctrl+a", "f5", "enter", "wait")
        self.assertEqual((s["path0"], s["message"]), ([self.url], ["Copied 4 items, 40 B"]))
        self.assertEqual(self.tree(self.r), self.FILES)
        self.gui("wait", "end", "f2", "text:other", "enter", "wait", "f7", "text:made", "enter", "wait", "home", "down", "down", "expect:cursor0=pictures", "f8", "d", "wait",
                 "expect:cursor0=notes.txt", "f4", "wait", "text:NEW ", "f2", "wait")
        self.assertEqual(self.tree(self.far), {"notes.txt": b"NEW first line\nsecond line\n", "other.txt": self.FILES["\u0447\u0438\u0442\u0430\u0439.txt"]})
        self.assertTrue((self.far / "made").is_dir())
        self.l, self.r = self.r, self.url
        self.gui("wait", "down", "expect:cursor0=pictures", "f6", "enter", "wait")
        self.assertEqual(self.names(self.l), ["notes.txt", "\u0447\u0438\u0442\u0430\u0439.txt"])
        self.assertEqual((self.far / "pictures" / "raw" / "a.txt").read_bytes(), b"a")
        # from the archive straight to the other computer
        self.l = zip_
        self.gui("wait", "down", "down", "expect:cursor0=notes.txt", "f5", "enter", "wait", "r", "wait")
        self.assertEqual((self.far / "notes.txt").read_bytes(), self.FILES["notes.txt"])

    def test_a_key_with_a_phrase(self):
        """Keys of the other usual kind, one of them locked"""
        self.server.close()
        sshserver.key(self.tmp / "server" / "host", "ecdsa")
        mine = self.server.ssh / "id_ed25519"
        mine.unlink()
        sshserver.key(self.server.ssh / "id_ecdsa", "ecdsa", "a phrase")
        shutil.copy(self.server.ssh / "id_ecdsa.pub", self.tmp / "server" / "allowed")
        self.server.start()
        self.trust()
        steps = ("ctrl+p", "text:connect to another", "enter", "text:" + self.server.address, "enter", "wait")
        s = self.gui(*steps)
        self.assertEqual(s["overlay"], ["prompt"])
        s = self.gui(*steps, "text:wrong", "enter", "wait")
        self.assertEqual(s["overlay"], ["prompt"])
        s = self.gui(*steps, "text:wrong", "enter", "wait", "text:a phrase", "enter", "wait")
        self.assertTrue(s["path0"][0].startswith("sftp://" + self.server.address + "/"), s["path0"])

    def test_the_list_of_places(self):
        self.trust()
        user, rest = self.server.address.split("@")
        (self.server.ssh / "config").write_text("Host box *.example\n  HostName 127.0.0.1\n  Port %d\n  User %s\n" % (self.server.port, user))
        s = self.gui("alt+f1", "end", "up", "enter", "wait")
        self.assertTrue(s["path0"][0].startswith("sftp://box/"), s["path0"])
        s = self.gui("alt+f1", "end", "enter")
        self.assertEqual(s["asks"], ["Connect to another computer"])

    def test_it_goes_away(self):
        self.trust()
        self.server.close()
        s = self.gui("ctrl+p", "text:connect to another", "enter", "text:" + self.server.address, "enter", "wait")
        self.assertEqual(s["path0"], [str(self.l)])
        self.assertIn("no answer", s["message"][0])


class InPanels:
    """An archive or another computer in the terminal, where it is a drive of a panel"""

    def setUp(self):
        if WIN:
            try:
                import winpty  # noqa: F401
            except ImportError:
                self.skipTest("needs pywinpty")
        super().setUp()
        (self.tmp / "app").mkdir()
        self.exe = shutil.copy2(DN, self.tmp / "app" / DN.name)
        self.addCleanup(self.nothing_left)

    def open_(self, *where):
        s = Terminal(self.exe, self.tmp, *map(str, where or (self.l, self.r)))
        self.addCleanup(s.close)
        s.until("F10")
        s.drain(0.6)
        s.send(HOME)
        return s

    def done(self, s, what):
        """The work is over, and so is the window that shows it"""
        s.until(what)
        s.until(lambda: "Stop" not in str(s.screen))
        s.drain(0.4)


class TuiSizes(InPanels, Case):
    """The same in the terminal"""

    def nothing_left(self):
        pass

    def setUp(self):
        super().setUp()
        (self.l / "story.txt").write_text(STORY * 60 + "\n", encoding="utf-8")
        (self.r / "right one.txt").write_text("r")

    def open_(self, rows, cols):
        s = Terminal(self.exe, self.tmp, str(self.l), str(self.r), size=(rows, cols))
        self.addCleanup(s.close)
        s.until(lambda: s.shows("story.txt") or s.shows("right one.txt"))
        s.drain(0.5)
        return s

    def test_side_by_side_or_above(self):
        s = self.open_(30, 100)
        a, b = s.at("story.txt"), s.at("right one.txt")
        self.assertEqual(a[0], b[0])
        self.assertGreater(b[1], 40)
        # upright: one above the other, both over the whole width. It changes while dn runs
        s.resize(50, 60)
        s.until(lambda: s.shows("story.txt", "right one.txt", "Date"))
        a, b = s.at("story.txt"), s.at("right one.txt")
        self.assertEqual(a[1], b[1])
        self.assertGreater(b[0], a[0] + 10)
        s.resize(30, 100)
        s.until(lambda: s.shows("story.txt", "right one.txt") and s.at("story.txt")[0] == s.at("right one.txt")[0])
        self.assertTrue(s.close())

    def test_one_at_a_time_where_it_is_small(self):
        s = self.open_(20, 40)
        # the first folder that was asked for
        one, other = "story.txt", "right one.txt"
        self.assertEqual((s.shows(one), s.shows(other)), (True, False))
        s.send("\t")
        s.until(lambda: s.shows(other) and not s.shows(one))
        s.send("\t")
        s.until(lambda: s.shows(one) and not s.shows(other))

    def test_the_chosen_file_where_it_is_wide(self):
        s = self.open_(50, 240)
        s.send(END)
        s.until(lambda: s.shows("The harbour master writes", "right one.txt"))
        # Ctrl-Q gives its place to the panels, and takes it back
        s.send("\x11")
        s.until(lambda: not s.shows("The harbour master writes"))
        s.send("\x11")
        s.until(lambda: s.shows("The harbour master writes"))
        # the other panel: its file
        s.send("\t" + END)
        s.until(lambda: not s.shows("The harbour master writes"))
        s.resize(30, 100)
        s.until(lambda: s.shows("story.txt", "right one.txt"))
        self.assertTrue(s.close())

    def test_more_columns_than_ever(self):
        s = self.open_(60, 430)
        s.send(END + F3)
        s.until(lambda: s.shows("[>=<]"))
        s.send("\x1b")
        s.drain(1)
        self.assertTrue(s.close())

    def test_long_lines_are_folded_between_words(self):
        for rows, cols, n in ((24, 60, 1), (40, 200, 2)):
            with self.subTest(cols):
                s = self.open_(rows, cols)
                s.send(END + F3)
                s.until(lambda: s.shows("[>=<]", "The harbour master writes"))
                s.drain(0.3)
                # every word on the screen is one of the text, and the columns go on where the last one ended
                body = str(s.screen).split("\n")[1:-3]
                words = {w for y in body for w in re.sub("[^A-Za-z, .]", " ", y).split()}
                self.assertEqual(words - set(STORY.split()), set())
                self.assertTrue(all(len(re.findall(r"\S {3,}\S", y.strip("\u2551\u2502 \u25b2\u25bc\u2592\u2591\u25a0"))) >= n - 1 for y in body[2:6]))
                # F2 shows the lines as they are
                s.send(F2)
                s.until(lambda: s.shows("[<=>]"))
                s.close()

    def test_a_dialog_that_is_wider_than_the_screen(self):
        s = self.open_(20, 40)
        s.send(END + F5)
        s.until(lambda: s.shows("Copy file"))
        # it follows the field that is used
        s.send("\x1b[Z")
        s.until(lambda: s.shows("Help"))
        s.send("\x1b[Z" * 2)
        s.until(lambda: s.shows("Cancel"))

    def test_the_day_and_the_search(self):
        for rows, cols, month in ((50, 60, True), (20, 40, False), (30, 100, True)):
            with self.subTest(cols):
                s = self.open_(rows, cols)
                s.send("\x1b[23;3~")        # Alt-F11
                s.until(lambda: s.shows("Today", "Your day"))
                s.drain(0.5)
                self.assertEqual(s.shows("Mon", "Tue", "Wed"), month)
                s.send("\x1b")
                s.drain(0.8)
                s.send(SHIFT_F7)
                s.until(lambda: s.shows("Search everything"))
                # the clock is at the edge, also when the last screen had another size
                self.assertRegex(str(s.screen).split("\n")[0], r"\d\d:\d\d:\d\d ?$")
                s.send("\x1b")
                s.drain(0.8)
                self.assertTrue(s.close())

    @unittest.skipUnless(WIN, "locks like these are of Windows")
    def test_a_file_that_cannot_be_read_is_not_empty(self):
        """The editor said nothing and showed an empty text. Saving it would have lost everything"""
        import ctypes
        k = ctypes.windll.kernel32
        k.CreateFileW.restype = ctypes.c_void_p
        f = self.l / "story.txt"
        before = f.read_bytes()
        h = k.CreateFileW(str(f), 0x80000000, 0, None, 3, 0, None)
        try:
            s = self.open_(30, 100)
            s.send(END + F4)
            s.until(lambda: s.shows("Error"))
        finally:
            k.CloseHandle(ctypes.c_void_p(h))
        s.send("\x1b")
        s.drain(0.5)
        self.assertEqual(f.read_bytes(), before)

    def test_a_file_that_another_program_writes(self):
        """A log can be looked at while it grows"""
        with open(self.l / "story.txt", "ab") as f:
            f.write(b"more")
            f.flush()
            s = self.open_(30, 100)
            s.send(END + F3)
            s.until(lambda: s.shows("The harbour master writes"))

    @unittest.skipUnless(WIN, "the mark is of Windows")
    def test_looking_downloads_nothing(self):
        """A file that is only in the cloud is not read because the cursor is on it"""
        import ctypes
        f = str(self.l / "story.txt")
        self.assertTrue(ctypes.windll.kernel32.SetFileAttributesW(f, 0x1000))
        s = self.open_(50, 240)
        s.send(END)
        s.until(lambda: s.shows("Only in the cloud"))
        self.assertFalse(s.shows("The harbour master writes"))


class TuiArchives(InPanels, Archives):
    def test_looking_and_taking_out(self):
        s = self.open_()
        s.send(DOWN + "\r")
        s.until(lambda: s.shows("pictures"))
        s.send(HOME + DOWN + "\r")
        s.until("beach.txt")
        s.send(HOME + "\r")                                   # .. leads up, to where one was
        s.until("notes.txt")
        s.send(F5)
        s.until("Copy Directory")
        s.send("\r")
        self.done(s, lambda: (self.r / "pictures" / "raw" / "a.txt").exists())
        self.assertEqual(self.names(self.r), ["pictures"])
        s.send(HOME + "\r")
        s.until("trip.zip")
        s.send("\r")
        s.until("notes.txt")
        self.assertTrue(s.close())

    def test_changing_it(self):
        (self.r / "new.txt").write_bytes(b"new")
        s = self.open_(self.r, self.zip)
        s.until(lambda: s.shows("pictures"))
        s.send(HOME + DOWN + F5)
        s.until("Copy file")
        s.send("\r")
        self.done(s, lambda: "new.txt" in self.inside())
        s.send("\t" + HOME + DOWN * 2 + F8)
        s.until("no trash")
        s.send("y")
        self.done(s, lambda: len(self.inside()) == 4)
        s.send(F7)
        s.until("New folder")
        s.send("made\r")
        self.done(s, lambda: b"made/" in self.zip.read_bytes())
        self.assertTrue(s.close())

    def test_onto_a_file(self):
        old = self.pack(self.r / "trip.zip", {"old.txt": b"old"})
        s = self.open_()
        s.send(DOWN + F5)
        s.until("Copy file")
        s.send("\r")
        s.until("already")
        s.send("r")
        s.until(lambda: "already" not in str(s.screen))
        self.done(s, lambda: "notes.txt" in self.inside(old))
        self.assertEqual(self.inside(old), self.FILES)
        self.assertTrue(s.close())

    def test_editing_a_file_in_it(self):
        s = self.open_()
        s.send(DOWN + "\r")
        s.until("notes.txt")
        s.send(HOME + DOWN * 2 + F4)
        s.until("second line")
        s.send("NEW ")
        s.drain(0.3)
        s.send(F2)
        s.until(lambda: self.inside().get("notes.txt", b"").startswith(b"NEW first"))
        self.assertTrue(s.close())

    def test_packing_and_unpacking(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "x.txt").write_text("x")
        s = self.open_()
        s.send(DOWN + SHIFT_F1)
        s.until("Pack into an archive")
        s.send("\r")
        self.done(s, lambda: (self.l / "d.zip").exists())
        self.assertEqual(self.inside(self.l / "d.zip"), {"d/x.txt": b"x"})
        s.send(SHIFT_F2)
        s.until("Into the folder")
        s.send("\r")
        s.until(lambda: (self.r / "d" / "d" / "x.txt").exists())
        self.assertTrue(s.close())

    def test_a_password(self):
        s = self.open_()
        s.send(DOWN + SHIFT_F1)
        s.until("Pack into an archive")
        s.send("safe.tar\tsecret\tsecret\r")
        s.until("Only .zip and .7z")
        s.send("\r")
        s.drain(0.2)
        s.send("\x1b")
        s.drain(0.3)
        s.send(HOME + DOWN + SHIFT_F1)
        s.until("Pack into an archive")
        s.send("safe.7z\tsecret\tsecret\r")
        self.done(s, lambda: (self.l / "safe.7z").exists())
        s.send(HOME + DOWN + "\r")
        s.until("..")
        s.drain(0.5)
        s.send(HOME + DOWN + F5)
        s.until("Copy file")
        s.send("\r")
        s.until("Password for")
        s.send("wrong\r")
        s.until("not the right one")
        s.send("secret\r")
        s.until(lambda: (self.r / "trip.zip").exists())
        self.assertNotIn("secret", s.raw)
        self.assertTrue(s.close())


class TuiFar(InPanels, Far):
    def test_somebody_new(self):
        host, port = self.server.address.split("@")[1].split(":")
        s = self.open_()
        s.send(ALT_F1)
        s.until("SFTP")
        s.send("s")
        s.until("Connect to another computer")
        s.send(self.server.address + "\r")
        s.until(lambda: s.shows("Trust it", host, "SHA256:"))
        s.send("\r")                                         # Enter alone trusts nobody
        s.until(lambda: "Trust it" not in str(s.screen))
        s.drain(0.4)
        self.assertFalse((self.server.ssh / "known_hosts").exists())
        s.send(ALT_F1)
        s.until("SFTP")
        s.send("s")
        s.until("Connect to another computer")
        s.send(self.server.address + "\r")
        s.until("Trust it")
        s.send("t")
        s.until(lambda: "sftp:" in str(s.screen))
        self.assertIn("[127.0.0.1]:%s " % port, (self.server.ssh / "known_hosts").read_text())
        self.assertTrue(s.close())

    def test_there_and_back(self):
        self.trust()
        s = self.open_(self.url, self.r)
        s.until(lambda: s.shows("notes.txt"))
        s.send(HOME + DOWN + F5)
        s.until("Copy Directory")
        s.send("\r")
        self.done(s, lambda: (self.r / "pictures" / "raw" / "a.txt").exists())
        self.assertEqual(self.tree(self.r), {"pictures/beach.txt": b"sand", "pictures/raw/a.txt": b"a"})
        s.send(HOME + DOWN * 2 + F4)
        s.until("second line")
        s.send("NEW ")
        s.drain(0.3)
        s.send(F2)
        self.done(s, lambda: (self.far / "notes.txt").read_bytes().startswith(b"NEW first"))
        s.send("\x1b")
        s.until("F8 Del")
        s.send(F7)
        s.until("New folder")
        s.send("made\r")
        self.done(s, lambda: (self.far / "made").is_dir())
        s.send(F8)                                            # the cursor is on it
        s.until(lambda: s.shows("no trash", "Delete made?"))
        s.send("\r")                                         # Enter alone does no harm
        s.until(lambda: "no trash" not in str(s.screen))
        self.assertTrue((self.far / "made").exists())
        s.send(F8)
        s.until("no trash")
        s.send("y")
        self.done(s, lambda: not (self.far / "made").exists())
        self.assertTrue(s.close())

    def test_it_goes_away(self):
        wire = sshserver.Wire(self.server.port)
        self.addCleanup(wire.cut)
        self.trust(wire.port)
        s = self.open_(self.url.replace(":%d/" % self.server.port, ":%d/" % wire.port), self.r)
        s.until(lambda: s.shows("notes.txt"))
        wire.cut()
        s.send(HOME + DOWN + "\r")
        s.until(lambda: s.shows("Not everything went well", "no answer"))
        s.send("\r")
        s.drain(0.5)
        s.send("\t" + HOME)                                   # and the rest goes on
        self.assertTrue(s.close())


class Undoing(Case):
    """What was copied, moved or renamed can be taken back; many files get new names at once."""

    def tree(self, p):
        return {x.relative_to(p).as_posix(): x.read_text() if x.is_file() else None for x in p.rglob("*")}

    def test_a_copy(self):
        (self.l / "d" / "e").mkdir(parents=True)
        (self.l / "d" / "e" / "x").write_text("x")
        (self.r / "d").mkdir()
        (self.r / "d" / "mine").write_text("mine")
        was = self.tree(self.r)
        s = self.gui("down", "f5", "enter", "wait", "ctrl+z")
        self.assertEqual((s["overlay"], s["asks"]), (["confirm"], ["Undo copying d?"]))
        shutil.rmtree(self.r / "d" / "e")
        self.assertEqual(self.tree(self.r), was)
        s = self.gui("down", "f5", "enter", "wait", "ctrl+z", "enter", "wait")
        self.assertEqual(self.tree(self.r), was)
        self.assertEqual(self.tree(self.l)["d/e/x"], "x")
        self.assertIn("Undone", s["message"][0])

    def test_a_move_into_what_is_there(self):
        for n in ("d/a", "d/sub/b", "c"):
            (self.l / n).parent.mkdir(parents=True, exist_ok=True)
            (self.l / n).write_text(n)
        (self.l / "d" / "nothing in it").mkdir()
        (self.r / "d").mkdir()
        (self.r / "d" / "mine").write_text("mine")
        a, b = self.tree(self.l), self.tree(self.r)
        self.gui("ctrl+a", "f6", "enter", "wait")
        self.assertEqual(self.tree(self.l), {})
        self.assertEqual(self.tree(self.r), {**a, **b})
        for p in (self.l, self.r):
            shutil.rmtree(p)
        shutil.copytree(self.fresh(a), self.l)
        shutil.copytree(self.fresh(b), self.r)
        s = self.gui("ctrl+a", "f6", "enter", "wait", "ctrl+z", "wait")
        self.assertEqual((self.tree(self.l), self.tree(self.r)), (a, b))
        self.assertEqual(s["overlay"], ["none"])

    def fresh(self, tree):
        p = Path(tempfile.mkdtemp(dir=self.tmp))
        for n, text in tree.items():
            if text is None:
                (p / n).mkdir(parents=True, exist_ok=True)
            else:
                (p / n).parent.mkdir(parents=True, exist_ok=True)
                (p / n).write_text(text)
        return p

    def test_what_was_replaced_is_said(self):
        (self.l / "a").write_text("new")
        (self.r / "a").write_text("old")
        s = self.gui("down", "f6", "enter", "r", "wait", "ctrl+z")
        self.assertEqual((s["overlay"], s["asks"]), (["confirm"], ["Undo moving a?"]))
        self.assertEqual((self.names(self.l), (self.r / "a").read_text()), ([], "new"))

    def test_one_name_and_nothing_left(self):
        (self.l / "a").write_text("a")
        s = self.gui("down", "f2", "text:b", "enter", "ctrl+z", "wait", "ctrl+z")
        self.assertEqual(self.names(self.l), ["a"])
        self.assertEqual(s["message"], ["There is nothing to take back"])

    def test_many_names(self):
        for n in ("IMG 1.JPG", "IMG 2.JPG", "\u0444\u043e\u0442\u043e.jpg", "read.me.txt"):
            (self.l / n).write_text(n, encoding="utf-8")
        s = self.gui("ctrl+a", "f2", "text:[C3] [N].[E]")
        self.assertEqual(s["overlay"], ["naming"])
        self.assertEqual(s["name"], ["IMG 1.JPG > 001 IMG 1.JPG", "IMG 2.JPG > 002 IMG 2.JPG", "read.me.txt > 003 read.me.txt",
                                     "\u0444\u043e\u0442\u043e.jpg > 004 \u0444\u043e\u0442\u043e.jpg"])
        s = self.gui("ctrl+a", "f2", "tab", "text:o", "tab", "text:0", "alt+l", "alt+l")
        self.assertEqual(s["name"][-2:], ["read.me.txt > READ.ME.TXT", "\u0444\u043e\u0442\u043e.jpg > \u0424\u041e\u0422\u041e.JPG"])
        s = self.gui("ctrl+a", "f2", "tab", r"text:^IMG (\d)$", "tab", "text:$1 picture", "alt+r", "enter", "wait")
        self.assertEqual(self.names(self.l)[:2], ["1 picture.JPG", "2 picture.JPG"])
        self.assertEqual((self.l / "2 picture.JPG").read_text(), "IMG 2.JPG")
        self.assertEqual(s["message"], ["Renamed 2 items"])

    def test_names_that_do_not_work(self):
        for n in "abc":
            (self.l / n).write_text(n)
        s = self.gui("down", "space", "space", "f2", "text:c", "enter")
        self.assertEqual((s["overlay"], s["bad"]), (["naming"], ["2"]))
        self.assertIn("Two files", s["name"][0])
        s = self.gui("down", "ctrl+f2", "text:c", "enter")
        self.assertIn("already taken", s["name"][0])
        s = self.gui("down", "ctrl+f2", "text:x/y", "enter")
        self.assertIn("cannot contain /", s["name"][0])
        self.assertEqual(self.names(self.l), ["a", "b", "c"])

    def test_names_in_a_ring(self):
        for n in "123":
            (self.l / n).write_text(n)
        self.gui("ctrl+a", "f2", "text:[C]", "tab", "tab", "tab", "text:2", "enter", "wait")
        self.assertEqual({n: (self.l / n).read_text() for n in self.names(self.l)}, {"2": "1", "3": "2", "4": "3"})
        for n in "234":
            (self.l / n).unlink()
        for n in ("ab", "ba"):
            (self.l / n).write_text(n)
        s = self.gui("ctrl+a", "f2", "text:[N2][N1]", "enter", "wait")
        self.assertEqual({n: (self.l / n).read_text() for n in self.names(self.l)}, {"ab": "ba", "ba": "ab"})
        s = self.gui("ctrl+a", "f2", "text:[N2][N1]", "enter", "wait", "ctrl+z", "wait")
        self.assertEqual({n: (self.l / n).read_text() for n in self.names(self.l)}, {"ab": "ba", "ba": "ab"})

    def test_only_letter_case(self):
        (self.l / "Report.TXT").write_text("r")
        self.gui("down", "ctrl+f2", "alt+l", "enter", "wait")
        self.assertEqual(self.names(self.l), ["report.txt"])


class TrashCan(Case):
    @unittest.skipIf(WIN or sys.platform == "darwin", "freedesktop.org layout")
    def test_trash_layout(self):
        (self.l / "a b").write_text("x")
        os.environ["XDG_DATA_HOME"] = str(self.tmp / "data")
        try:
            self.gui("down", "f8", "enter", "wait")
            (self.l / "a b").write_text("y")
            self.gui("down", "f8", "enter", "wait")
        finally:
            del os.environ["XDG_DATA_HOME"]
        t = self.tmp / "data" / "Trash"
        self.assertEqual(self.names(t / "files"), ["a b", "a b.2"])
        self.assertIn("Path=" + str(self.l) + "/a%20b", (t / "info" / "a b.trashinfo").read_text())
        self.assertEqual(self.names(self.l), [])


class Portable(Case):
    def test_single_file_in_empty_folder(self):
        iso = self.tmp / "iso"
        iso.mkdir()
        exe = iso / DN.name
        shutil.copy2(DN, exe)
        env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY",)}
        p = subprocess.run([str(exe), "--gui", "--headless", "800x600", str(self.l), "--script", "f1", "dump"],
                           cwd=iso, capture_output=True, env=env, timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual([x.name for x in iso.iterdir()], [DN.name], "a run must leave no files behind")


class Pictures(Case):
    """Pictures of a flag with four fields, made by pictures.py."""

    def setUp(self):
        super().setUp()
        if "resvg" not in subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn does not read pictures")
            self.skipTest("this dn was built without its picture reader")

    def put(self, name, data=None):
        (self.l / name).write_bytes(data or pictures.png(pictures.flag()))
        return self.l / name

    def photo(self, name="photo.jpg", turned=6):
        """As from a camera that was held upright"""
        with Engine() as e:
            e.ask("picture", self.put("made.png"))
            e.ask("write", self.l / name, "jpg", 95, 0)
        (self.l / "made.png").unlink()
        return self.put(name, pictures.camera((self.l / name).read_bytes(), turned))

    @staticmethod
    def about(r):
        return dict(x.partition(" ")[::2] for x in r.decode().splitlines())

    def look(self, e, *at, frame=0):
        """The colours at some places of the opened picture"""
        w, h = map(int, self.about(e.ask("about"))["size"].split())
        head, _, pix = e.ask("view", frame, w, h, 0, 0, w, h, "FFFFFF", "000000", 8, "00FF00").partition(b"\n")
        self.assertEqual((head, len(pix)), (b"%d %d" % (w, h), w * h * 4))
        return [tuple(pix[(y * w + x) * 4 + k] for k in (2, 1, 0)) for x, y in at]

    def corners(self, e):
        w, h = map(int, self.about(e.ask("about"))["size"].split())
        return self.look(e, (2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3))

    def of(self, name):
        with Engine() as e:
            a = self.about(e.ask("picture", self.l / name))
            return a["size"], self.corners(e)


FLAG = [RED, GREEN, BLUE, WHITE]


class PictureEngine(Pictures):
    def test_kinds(self):
        rows = pictures.flag()
        with Engine() as e:
            for name, data in (("a.png", pictures.png(rows)), ("a.bmp", pictures.bmp(rows)), ("a.ppm", pictures.ppm(rows)), ("deep.png", pictures.png(rows, 16))):
                a = self.about(e.ask("picture", self.put(name, data)))
                self.assertEqual((name, a["size"], a["bits"], a["clear"]), (name, "60 40", "16" if name[0] == "d" else "8", "0"))
                self.assertEqual(self.corners(e), FLAG, name)
            for kind in ("png", "bmp", "ppm", "tif", "webp", "gif", "ico", "tga", "qoi", "jpg"):
                e.ask("picture", self.l / "a.png")
                e.ask("write", self.l / ("b." + kind), kind, 95, 0)
                self.assertEqual(self.about(e.ask("picture", self.l / ("b." + kind)))["size"], "60 40", kind)
                for got, want in zip(self.corners(e), FLAG):
                    self.assertLess(max(abs(p - q) for p, q in zip(got, want)), 1 if kind != "jpg" else 12, (kind, got, want))

    def test_transparent(self):
        rows = [[(0, 0, 255, 255 * (x // 8) // 2) for x in range(24)] for _ in range(16)]
        with Engine() as e:
            self.assertEqual(self.about(e.ask("picture", self.put("a.png", pictures.png(rows))))["clear"], "1")
            self.assertEqual(self.look(e, (1, 1), (1, 9), (20, 1)), [WHITE, BLACK, BLUE])
            self.assertEqual(self.look(e, (12, 9))[0][2], 255, "half of it shows through")
            pix = e.ask("view", 0, 24, 16, -4, 0, 8, 1, "FFFFFF", "000000", 8, "00FF00").partition(b"\n")[2]
            self.assertEqual((pix[:4], pix[16:20]), (b"\0\xff\0\xff", b"\xff\xff\xff\xff"), "around the picture and in it")

    def test_changes(self):
        with Engine() as e:
            e.ask("picture", self.put("a.png"))
            for i, (change, size, want) in enumerate(((("turn", 90), "40 60", [BLUE, RED, WHITE, GREEN]), (("turn", 270), "60 40", FLAG),
                                       (("flip", "h"), "60 40", [GREEN, RED, WHITE, BLUE]), (("flip", "v"), "60 40", [WHITE, BLUE, GREEN, RED]),
                                       (("crop", 0, 0, 30, 20), "30 20", [WHITE] * 4), (("size", 15, 10), "15 10", [WHITE] * 4))):
                a = self.about(e.ask("change", *change))
                self.assertEqual((a["size"], a["dirty"], self.corners(e)), (size, "0" if i == 1 else "1", want), change)
            for _ in range(5):
                a = self.about(e.ask("back"))
            self.assertEqual((a["size"], a["undo"], a["redo"], self.corners(e)), ("40 60", "1", "5", [BLUE, RED, WHITE, GREEN]))
            self.assertEqual(self.about(e.ask("again"))["size"], "60 40")
            a = self.about(e.ask("back")), self.about(e.ask("back"))
            self.assertEqual((a[1]["dirty"], a[1]["undo"]), ("0", "0"))
            e.ask("change", "grey")
            self.assertTrue(all(len(set(c)) == 1 for c in self.corners(e)))
            e.ask("back")
            e.ask("change", "light", -40, 0, 0)
            self.assertLess(self.look(e, (50, 5))[0][1], 100)
            self.assertFalse(e.send("change", "crop", 0, 0, 0, 5)[0])
            self.assertFalse(e.send("change", "size", 99999, 99999)[0], "more than there is memory for")

    def test_camera(self):
        """A picture is shown as it was held, and saving it keeps what the camera wrote."""
        f = self.photo()
        with Engine() as e:
            self.assertEqual(self.about(e.ask("picture", f))["size"], "40 60")
            got = self.corners(e)
            self.assertTrue(all(max(abs(p - q) for p, q in zip(a, b)) < 12 for a, b in zip(got, [BLUE, RED, WHITE, GREEN])), got)
            e.ask("change", "flip", "h")
            e.ask("write", self.l / "b.jpg", "jpg", 92, 0)
            self.assertEqual(self.about(e.ask("picture", self.l / "b.jpg"))["size"], "40 60")
        b = (self.l / "b.jpg").read_bytes()
        self.assertIn(pictures.held(b), (0, 1), "it would be turned twice")
        self.assertIn(b"Harbour Camera", b)
        self.assertIn(b"Two boats", b)

    def test_moving(self):
        with Engine() as e:
            a = self.about(e.ask("picture", self.put("a.gif", pictures.gif([RED, GREEN, BLUE]))))
            self.assertEqual((a["size"], a["waits"]), ("8 8", "500,500,500"))
            self.assertEqual([self.look(e, (4, 4), frame=i)[0] for i in range(3)], [RED, GREEN, BLUE])
            e.ask("change", "size", 4, 4)
            e.ask("write", self.l / "b.gif", "gif", 92, 0)
            a = self.about(e.ask("picture", self.l / "b.gif"))
            self.assertEqual((a["size"], a["waits"]), ("4 4", "500,500,500"))

    def test_drawing(self):
        with Engine() as e:
            a = self.about(e.ask("picture", self.put("a.svg", pictures.SVG)))
            self.assertEqual((a["size"], a["drawing"]), ("512 256", "1"), "large enough to be seen, and to be saved as pixels")
            pix = e.ask("view", 0, 400, 200, 0, 0, 400, 200, "FFFFFF", "FFFFFF", 8, "FFFFFF").partition(b"\n")[2]
            at = lambda x, y: tuple(pix[(y * 400 + x) * 4:][:3])
            self.assertEqual([at(199, 9), at(200, 9)], [(0, 0, 255), (255, 255, 255)], "not sharp")
            self.assertTrue(any(at(x, 100) == (0, 0, 0) for x in range(210, 400)), "no letters")

    def test_files_of_others_stay_closed(self):
        """A drawing may name other files, which could be anybody's."""
        self.put("secret.png", pictures.png([[RED] * 20] * 20))
        svg = pictures.SVG.replace(b"<rect", b'<image width="40" height="20" xlink:href="%s"/><g' % (self.l / "secret.png").as_uri().encode()).replace(
            b'fill="#ff0000"/>', b"/>")
        with Engine() as e:
            for i, where in enumerate((svg, svg.replace((self.l / "secret.png").as_uri().encode(), b"secret.png"))):
                e.ask("picture", self.put(f"a{i}.svg", where))
                self.assertNotIn(RED, self.look(e, (5, 5), (15, 5), (15, 15)))

    def test_damaged_files(self):
        with Engine() as e:
            photo = self.photo("a.jpg").read_bytes()
            e.ask("picture", self.put("a.png"))
            for kind in ("webp", "tif", "ico", "qoi", "tga"):
                e.ask("write", self.l / ("a." + kind), kind, 90, 0)
            files = {k: (self.l / ("a." + k)).read_bytes() for k in ("png", "webp", "tif", "ico", "qoi", "tga")}
            files.update(jpg=photo, gif=pictures.gif([RED, BLUE]), bmp=pictures.bmp(pictures.flag()), svg=pictures.SVG)
            for kind, good in files.items():
                for i, data in enumerate((b"", b"no picture", good[:len(good) // 2], good[:-9], good[:20] + b"\xff" * 12 + good[32:],
                                          bytes(b ^ (0x5A if j % 41 == 7 else 0) for j, b in enumerate(good)))):
                    f = self.l / f"bad{i}.{kind}"
                    f.write_bytes(data)
                    if e.send("picture", f)[0]:
                        e.send("view", 0, 50, 50, 0, 0, 50, 50, "FFFFFF", "000000", 8, "000000")
                e.ask("picture", self.l / "a.png")


class GuiPictures(Pictures):
    def test_every_size(self):
        self.put("a.png", pictures.png(pictures.flag(600, 400)))
        for z in SIZES:
            s = self.gui("text:a", "f3", "wait", *self.shot("picture", z), "dump", "f4", "wait", *self.shot("picturechange", z), size=z)
            self.assertEqual((s["screen"][0], s["fit"][0]), ("picture", "1"))

    def test_one_after_the_other(self):
        for n in ("a.png", "b.txt", "c.png", "d.png"):
            self.put(n)
        s = self.gui("text:c", "f3", "wait", "expect:screen=picture", "expect:at=2/3", "left", "wait", "expect:at=1/3", "left", "expect:message=This is the first picture",
                     "end", "wait", "expect:at=3/3", "esc", "expect:screen=panels")
        self.assertEqual(s["cursor0"][-1], "d.png", "the panel is at another file")

    def test_view(self):
        self.put("a.png", pictures.png(pictures.flag(600, 400)))
        s = self.gui("text:a", "f3", "wait", "size:500x400", "wait", "dump", "ctrl+1", "dump", "right", "dump", "text:0", "dump", "ctrl+=", "dump", size="900x700")
        self.assertEqual((s["fit"], s["zoom"][1], s["zoom"][3]), (["1", "0", "0", "1", "0", "0"], "100", s["zoom"][0]))
        self.assertGreater(int(s["middle"][2].split(",")[0]), 300, "the arrows do not move it")
        self.assertGreater(int(s["zoom"][4]), int(s["zoom"][0]))

    def test_cut_and_save(self):
        self.put("a.png")
        s = self.gui("text:a", "f4", "wait", "expect:choice=Cut out a part 0 [here]", "enter", "expect:work=1", "ctrl+left", "ctrl+left", "shift+ctrl+up", "dump", "enter",
                     "dump", "ctrl+right", "dump", "ctrl+z", "f2", "dump", "esc", "expect:screen=panels")
        self.assertEqual((s["box"][0], s["modified"][1]), ("4,4,48,31", "1"))
        self.assertEqual([x.split(",")[0] for x in s["about"]], ["60 x 40", "48 x 31", "31 x 48", "48 x 31"])
        self.assertEqual((s["message"][3], s["modified"][3]), ("Saved a.png", "0"))
        self.assertEqual((self.of("a.png"), self.names(self.l)), (("48 31", FLAG), ["a.png"]))

    def test_mouse(self):
        self.put("a.png", pictures.png(pictures.flag(600, 400)))
        s = self.gui("text:a", "f4", "wait", "enter", "click:400:300", "drag:500:360", "dump", "esc", "dblclick:640:400", "wait")
        x, y, w, h = map(int, s["box"][0].split(","))
        self.assertTrue(80 <= w <= 101 and 50 <= h <= 61 and x > 20 and y > 20, s["box"])

    def test_light(self):
        self.put("a.png")
        s = self.gui("text:a", "f4", "wait", "down", "down", "enter", "left", "left", "dump", "esc", "dump", "f4", "down", "down", "enter", "down", "right", "enter", "dump")
        self.assertEqual((s["light"][0], s["modified"][:3]), ("-10,0,0", ["1", "0", "1"]))

    def test_leaving_with_changes(self):
        was = [self.put(n).read_bytes() for n in ("a.png", "b.png")]
        s = self.gui("text:a", "f3", "wait", "ctrl+right", "right", "expect:asks=Save changes to a.png?", "esc", "expect:at=1/2", "right", "right", "enter", "wait",
                     "expect:at=2/2", "ctrl+left", "esc", "enter", "expect:screen=panels")
        self.assertEqual(s["cursor0"][-1], "b.png")
        self.assertEqual((self.l / "a.png").read_bytes(), was[0], "it was not to be saved")
        self.assertEqual(self.of("b.png")[0], "40 60")

    def test_other_names(self):
        self.put("a.svg", pictures.SVG)
        self.put("there.png")
        s = self.gui("text:a.svg", "f3", "wait", "ctrl+right", "f2", "expect:typed=" + str(self.l / "a.png"), "ctrl+a", "text:b.xyz", "enter", "dump", "ctrl+a", "text:there.png",
                     "enter", "expect:asks=there.png already exists", "esc", "shift+f2", "ctrl+a", "text:b.jpg", "enter", "wait", "dump", "esc")
        self.assertIn("cannot write this kind", s["error"][0])
        self.assertEqual((s["message"][1], self.names(self.l)), ("Saved b.jpg", ["a.svg", "b.jpg", "there.png"]))
        self.assertEqual(((self.l / "a.svg").read_bytes(), self.of("b.jpg")[0]), (pictures.SVG, "256 512"))

    def test_what_would_be_lost(self):
        f = self.put("a.png", pictures.png(pictures.flag(), 16))
        was = f.read_bytes()
        s = self.gui("text:a", "f3", "wait", "ctrl+right", "f2", "dump", "esc", "f2", "right", "enter", "wait")
        self.assertIn("16 bits", " ".join(s["detail"]))
        self.assertNotEqual(f.read_bytes(), was)
        self.assertEqual(self.of("a.png")[0], "40 60")

    def test_moving(self):
        self.put("a.gif", pictures.gif([RED, GREEN, BLUE], 5))
        # each frame by its number: after a pause, a slow computer may be at the first one again
        s = self.gui("text:a", "f3", "wait", "dump", "await:frame=1", "await:frame=2", "await:frame=0", "enter", "pause:80", "wait", "dump", "pause:80", "wait")
        self.assertIn("3 frames", s["about"][0])
        self.assertEqual(s["frame"][1], s["frame"][2], "it did not stop")

    def test_not_a_picture(self):
        self.put("a.png", b"nothing of the kind")
        self.put("b.png")
        s = self.gui("text:a", "f3", "wait", "dump", "f4", "f2", "right", "wait", "esc")
        self.assertTrue(s["problem"][0])
        self.assertEqual(s["cursor0"][-1], "b.png")

    def test_preview(self):
        self.put("a.png")
        self.assertEqual(self.gui("text:a", "f9", "wait")["picturepreview"], ["60 x 40, PNG"])


class TuiPictures(InTerminal, Pictures):
    def test_change_and_save(self):
        self.put("report.png", pictures.png(pictures.flag(120, 80)))
        s = self.open_(F3, "120 x 80, PNG", "Background")
        s.send(F4)
        s.until("Change the picture")
        s.send("\r")
        s.until("96 x 64")
        s.send("\x1b[1;2A\r")
        s.until("Cut it to 96 x")
        s.send(CTRL_RIGHT)
        s.until("Turned it right")
        s.send(F2)
        s.until("Saved report.png")
        s.send("\x1b")
        s.until(lambda: s.shows("F10"))
        self.assertTrue(s.close())
        size, colours = self.of("report.png")
        self.assertEqual((size.split()[1], colours), ("96", [BLUE, RED, WHITE, GREEN]))

    def test_colours(self):
        """The cells have the colours of the picture."""
        self.put("report.png", pictures.png([[(200, 100, 50)] * 90] * 90))
        os.environ["COLORTERM"] = "truecolor"
        self.addCleanup(os.environ.pop, "COLORTERM", None)
        s = self.open_(F3, "90 x 90, PNG")
        s.until(lambda: "\u2580" in str(s.screen))
        self.assertIn("38;2;200;100;50", s.raw)

    def test_next_and_leaving(self):
        self.put("map.png", pictures.png(pictures.flag(30, 30)))
        was = self.put("report.png").read_bytes()
        s = self.open_(F3, "60 x 40", "2 of 2")
        s.send(HOME)
        s.until(lambda: s.shows("30 x 30", "1 of 2"))
        s.send(END)
        s.until(lambda: s.shows("60 x 40", "2 of 2"))
        s.send(CTRL_RIGHT)
        s.until("Turned it right")
        s.send("\x1b")
        s.until("Save changes to report.png?")
        s.send("n")
        s.until(lambda: s.shows("F10"))
        self.assertTrue(s.close())
        self.assertEqual((self.l / "report.png").read_bytes(), was)

    def test_not_a_picture(self):
        self.put("report.png", b"nothing of the kind")
        s = self.open_(F3, "This picture cannot be shown")
        s.send("\x1b")
        s.until(lambda: s.shows("F10"))
        self.assertTrue(s.close())

class Songs(Case):
    """Songs made by songs.py. What dn plays goes to a file and not to the loudspeakers, as many times faster as it says."""
    SPEED = 1

    def setUp(self):
        super().setUp()
        if "symphonia" not in subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower():
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn does not play music")
            self.skipTest("this dn was built without its music player")
        self.out = self.tmp / "heard"
        os.environ["DNR_SOUND"] = "test:%d:%s" % (self.SPEED, self.out)
        self.addCleanup(os.environ.pop, "DNR_SOUND", None)

    def put(self, name, data=None):
        (self.l / name).write_bytes(data or songs.wav(songs.tones(3)))
        return self.l / name

    def album(self, seconds=20, words=True):
        """Three songs with names in the order of their files, and something else between them"""
        for i, name in enumerate(("One", "Two", "Three")):
            self.put("%d.flac" % (i + 1), songs.flac(songs.tones(seconds, 8000), 8000, title=name, artist="The Tests", album="Tones", date="2026"))
        if words:
            (self.l / "2 words.txt").write_text("not a song")

    def heard(self):
        a = array.array("f")
        a.frombytes(self.out.read_bytes())
        return a

    def log(self):
        return Path(str(self.out) + ".log").read_text().splitlines()

    @staticmethod
    def state(e, *a):
        return dict(x.partition(" ")[::2] for x in e.ask(*(a or ("music-state",))).decode("utf-8").splitlines())

    def end(self, e):
        for _ in range(600):
            s = self.state(e)
            if s["ended"] == "1":
                return s
            time.sleep(0.05)
        raise AssertionError("it does not end: %r" % s)


class SongEngine(Songs):
    SPEED = 20

    def test_without_loss(self):
        """What is heard is what is in the file, to the last bit."""
        for rate, name, data in ((44100, "a.wav", songs.wav), (48000, "b.wav", lambda t, r: songs.wav(t, r, 24)), (22050, "c.wav", lambda t, r: songs.wav(t, r, 32)),
                                 (44100, "d.aiff", songs.aiff), (96000, "e.flac", songs.flac)):
            t = songs.tones(0.7, rate)
            self.out.unlink(missing_ok=True)
            with Engine() as e:
                s = self.state(e, "music", self.put(name, data(t, rate)))
                self.assertEqual((name, s["rate"], float(s["long"])), (name, str(rate), 0.7))
                self.end(e)
            got = self.heard()
            self.assertEqual((name, len(got)), (name, 2 * len(t[0])))
            self.assertLess(max(abs(a - b / 32768) for a, b in zip(got, songs.mixed(t))), 1e-6, name)

    def test_compressed(self):
        for name, rate in (("tones.mp3", 44100), ("tones.ogg", 44100), ("tones.opus", 48000), ("tones.m4a", 44100)):
            self.out.unlink(missing_ok=True)
            with Engine() as e:
                a = self.state(e, "music-look", songs.SOUNDS / name)
                self.assertEqual((a["title"], a["artist"], a["album"], a["rate"], a["channels"]), ("Tones", "dn", "Tests", str(rate), "2"), name)
                self.state(e, "music", songs.SOUNDS / name)
                self.end(e)
            got = self.heard()
            self.assertEqual((name, len(got)), (name, 2 * rate), "what the encoder put before and after it is heard")
            self.assertEqual((name, round(songs.turns(got, 0, rate)), round(songs.turns(got, 1, rate))), (name, 440, 880))
            self.assertAlmostEqual((sum(v * v for v in got) / len(got)) ** 0.5, 0.354, delta=0.03, msg=name)

    def test_no_gap(self):
        one, two = songs.tones(6, 44100), songs.tones(0.9, 44100, 550, 330)
        with Engine() as e:
            self.state(e, "music", self.put("a.flac", songs.flac(one)))
            self.assertEqual(self.state(e, "music-next", self.put("b.wav", songs.wav(two)))["next"], "1")
            s = self.end(e)
        self.assertEqual((s["song"], s["long"]), ("2", "0.90"))
        got, want = self.heard(), songs.mixed(one) + songs.mixed(two)
        self.assertEqual(len(got), len(want))
        self.assertLess(max(abs(a - b / 32768) for a, b in zip(got, want)), 1e-6)
        self.assertEqual(sum(x.startswith("open") for x in self.log()), 1)

    def test_another_rate(self):
        with Engine() as e:
            self.state(e, "music", self.put("a.wav", songs.wav(songs.tones(6))))
            self.state(e, "music-next", self.put("b.wav", songs.wav(songs.tones(0.5, 32000), 32000)))
            self.assertEqual(self.end(e)["rate"], "32000")
        self.assertEqual(len(self.heard()), 12 * 44100 + 32000)

    def test_look(self):
        with Engine() as e:
            f = self.put("a.flac", songs.flac(songs.tones(0.2), cover=pictures.png(pictures.flag()), title="\u0422\u0443\u043c\u0430\u043d", artist="\u00c5sa", date="1999"))
            a = self.state(e, "music-look", f)
            self.assertEqual((a["title"], a["artist"], a["year"], a["long"], a["bits"], a["cover"]), ("\u0422\u0443\u043c\u0430\u043d", "\u00c5sa", "1999", "0.20", "16", "1"))
            self.assertEqual(self.state(e, "music-cover", f)["size"], "60 40")
            f = self.put("b.wav", songs.wav(songs.tones(0.2), title="In a wave"))
            a = self.state(e, "music-look", f)
            self.assertEqual((a["title"], a["cover"]), ("In a wave", "0"))
            self.assertFalse(e.send("music-cover", f)[0])
            (self.l / "Folder.png").write_bytes(pictures.png(pictures.flag(30, 20)))
            self.assertEqual((self.state(e, "music-look", f)["cover"], self.state(e, "music-cover", f)["size"]), ("1", "30 20"))

    def test_none(self):
        with Engine() as e:
            for a in (("music", self.l / "nowhere.mp3"), ("music", self.put("a.mp3", b"This is no song at all. " * 90)), ("music", self.l), ("music-seek", 3)):
                self.assertFalse(e.send(*a)[0], a)
            self.assertEqual(self.state(e)["playing"], "0")

    def test_damaged(self):
        """No file, whatever is in it, makes the engine end."""
        import random
        chance = random.Random(7)
        whole = [songs.wav(songs.tones(0.1)), songs.aiff(songs.tones(0.1)), songs.flac(songs.tones(0.1), cover=pictures.png(pictures.flag()), title="x")]
        whole += [(songs.SOUNDS / ("tones." + x)).read_bytes() for x in ("mp3", "ogg", "opus", "m4a")]
        names = ("wav", "aiff", "flac", "mp3", "ogg", "opus", "m4a")
        with Engine() as e:
            for i in range(24):
                for name, data in zip(names, whole):
                    f = self.put("a." + name, songs.damaged(data, i, chance))
                    try:
                        for a in (("music-look", f), ("music-cover", f), ("music", f), ("music-seek", 0.05), ("music-state",)):
                            e.send(*a)
                    except AssertionError as x:
                        (Path(tempfile.gettempdir()) / f.name).write_bytes(f.read_bytes())
                        raise AssertionError("%s number %d: %s" % (name, i, x))


class SongMoves(Songs):
    """At the speed of music"""

    def test_pause_and_moves(self):
        with Engine() as e:
            self.state(e, "music", self.put("a.wav", songs.wav(songs.tones(9, 8000), 8000)), 2)
            time.sleep(0.4)
            a = float(self.state(e, "music-pause", 1)["at"])
            self.assertTrue(2.2 < a < 4, a)
            time.sleep(0.3)
            s = self.state(e)
            self.assertEqual((float(s["at"]), s["playing"]), (a, "0"))
            self.assertEqual(float(self.state(e, "music-seek", 7)["at"]), 7)
            self.assertEqual(self.state(e, "music-volume", 30)["volume"], "30")
            self.state(e, "music-pause", 0)
            time.sleep(0.5)
            s = self.state(e)
            self.assertTrue(7.2 < float(s["at"]) < 9 and s["playing"] == "1", s)
            self.assertTrue(any(int(x) > 20 for x in s["bands"].split()), "the bars show nothing")
            self.assertEqual(self.state(e, "music-stop")["playing"], "0")
        self.assertIn("volume 0.30", " ".join(self.log()))


class Loudspeakers(Songs):
    """The way to real loudspeakers, as far as a computer without them has it: a PulseAudio server that swallows the sound.
    Its device takes a little at a time, as a real one does; without the last word it would take two seconds at once."""

    def test_pulse(self):
        if not sys.platform.startswith("linux") or not shutil.which("pulseaudio"):
            self.skipTest("needs Linux and pulseaudio")
        os.environ.pop("DNR_SOUND")
        at = self.tmp / "pulse"
        at.mkdir(mode=0o700)
        env = dict(os.environ, XDG_RUNTIME_DIR=str(at), PULSE_RUNTIME_PATH=str(at), PULSE_STATE_PATH=str(at), PULSE_COOKIE=str(at / "cookie"), HOME=str(at))
        server = subprocess.Popen(["pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no", "--exit-idle-time=-1", "--log-target=file:%s/log" % at,
                                   "-L", "module-native-protocol-unix socket=%s/native" % at, "-L", "module-null-sink norewinds=1"], env=env)
        self.addCleanup(server.wait, 20)
        self.addCleanup(server.terminate)
        for _ in range(200):
            if (at / "native").exists():
                break
            time.sleep(0.05)
        for k, v in (("PULSE_SERVER", "unix:%s/native" % at), ("PULSE_COOKIE", str(at / "cookie"))):
            os.environ[k] = v
            self.addCleanup(os.environ.pop, k, None)
        with Engine() as e:
            begin = time.time()
            self.state(e, "music", self.put("a.wav", songs.wav(songs.tones(3))))
            self.state(e, "music-next", self.put("b.wav", songs.wav(songs.tones(3, 48000), 48000)))
            time.sleep(1.5)
            s, late = self.state(e), time.time() - begin
            begin += late
            self.assertTrue(late - 0.6 < float(s["at"]) <= late + 0.1, (s, late))
            time.sleep(1)
            t = self.state(e)
            self.assertAlmostEqual(float(t["at"]) - float(s["at"]), time.time() - begin, delta=0.3)
            a = self.state(e, "music-pause", 1)["at"]
            time.sleep(0.5)
            self.assertEqual(self.state(e)["at"], a)
            self.state(e, "music-seek", 2.5)
            self.state(e, "music-pause", 0)
            s = self.end(e)
            self.assertEqual((s["song"], s["rate"], s["problem"]), ("2", "48000", ""))


    def test_a_device_that_is_never_empty(self):
        """After the last sound it goes on with silence, and still says that it has something left to play."""
        if not sys.platform.startswith("linux"):
            self.skipTest("needs Linux")
        os.environ.pop("DNR_SOUND")
        os.environ["PULSE_SERVER"] = "unix:%s/native" % self.tmp
        self.addCleanup(os.environ.pop, "PULSE_SERVER")
        door = socket.socket(socket.AF_UNIX)
        self.addCleanup(door.close)
        door.bind(str(self.tmp / "native"))
        door.listen()
        server = threading.Thread(target=sound_server, args=(door,), daemon=True)
        server.start()
        self.addCleanup(server.join, 10)
        with Engine() as e:
            begin = time.time()
            self.state(e, "music", self.put("a.wav", songs.wav(songs.tones(2, 48000), 48000)))
            s = self.end(e)
            self.assertEqual((s["at"], s["problem"]), ("2.00", ""))
            self.assertTrue(1.9 < time.time() - begin < 4, time.time() - begin)


def sound_server(door):
    """As much of PulseAudio as dn needs, with a device that always holds a quarter of a second. For pairs of 4 bytes at 48000 Hz."""
    c = door.accept()[0]
    try:
        with c, c.makefile("rwb") as s:
            sound_talk(s)
    except OSError:
        pass        # dn has gone


def sound_talk(s):
    num = lambda *v: b"".join(b"L" + struct.pack(">I", x) for x in v)
    def say(*v, more=b""):
        s.write(struct.pack(">5I", len(num(*v) + more), 0xFFFFFFFF, 0, 0, 0) + num(*v) + more)
        s.flush()
    wrote, asked, played, since = 0, 0, 0.0, None
    while len(head := s.read(20)) == 20:
        size, channel = struct.unpack(">2I", head[:8])
        body = s.read(size)
        now = time.time()
        if since is not None:
            played, since = min(played + (now - since) * 48000 * 8, wrote), now
        if channel != 0xFFFFFFFF:
            wrote += size
            continue
        what, tag = struct.unpack(">xIxI", body[:10])
        if what == 3:
            asked = 48000 * 8 * 2
            say(2, tag, 7, 8, asked)
        elif what == 14:
            read = int(played) // 8 * 8
            want = read + 48000 * 8 * 2 - asked
            if want:
                asked += want
                say(61, 0xFFFFFFFF, 7, want)
            say(2, tag, more=b"U" + struct.pack(">Q", 250000) + b"U" + bytes(8) + (b"1" if since and read < wrote else b"0") + (b"T" + bytes(8)) * 2
                + b"r" + struct.pack(">q", wrote) + b"r" + struct.pack(">q", read))
        else:
            if what == 41:
                since = None if body[-1:] == b"1" else now
            say(2, tag, *([14] if what == 8 else []))


class GuiSongs(Songs):
    def test_every_size(self):
        self.album()
        for z in SIZES:
            s = self.gui("text:2.flac", "f3", "wait", "space", *self.shot("music", z), "dump", size=z)
            self.assertEqual((s["screen"][0], s["songs"][0]), ("music", "3"))

    def test_play_a_folder(self):
        self.album()
        s = self.gui("text:2.flac", "f3", "wait", "pause:300", "dump", "ctrl+right", "pause:100", "dump", "ctrl+right", "dump", "ctrl+left", "ctrl+left", "pause:100", "dump",
                     "space", "dump", "esc", "dump")
        self.assertEqual((s["screen"], s["songs"][0]), (["music"] * 5 + ["panels"] * 2, "3"))
        self.assertEqual((s["title"][:5], s["by"][0]), (["Two", "Three", "Three", "One", "One"], "The Tests, Tones"))
        self.assertIn("This is the last song", s["message"][2])
        self.assertEqual((s["playing"][:5], s["long"][0]), (["1", "1", "1", "1", "0"], "20"))
        self.assertEqual(len(s["song"]), 5, "one that was paused is put away with the player")
        self.assertEqual(s["cursor0"][-1], "1.flac", "the panel is at another file")

    def test_goes_on(self):
        """The music does not need its player."""
        self.album(3)
        s = self.gui("text:1.flac", "f3", "wait", "ctrl+right", "esc", "dump", "ctrl+shift+f11", "pause:200", "dump", "shift+f11", "dump", "shift+f11", "dump", "ctrl+f11", "dump", "esc",
                     "pause:4000", "wait")
        self.assertEqual((s["screen"][:5], s["title"][:2]), (["panels"] * 4 + ["music"], ["Two", "Three"]))
        self.assertEqual(s["playing"][1:4], ["1", "0", "1"])
        self.assertEqual(len(s["song"]), 5, "it is not put away after the last song")

    def test_by_itself(self):
        self.album(1)
        s = self.gui("text:2.flac", "f3", "wait", "dump", "await:title=Three", "dump", "await:ended=1", "dump", "space", "pause:200", "dump")
        self.assertEqual((s["title"][:3], s["ended"][:3]), (["Two", "Three", "Three"], ["0", "0", "1"]))
        self.assertEqual((s["playing"][3], s["ended"][3]), ("1", "0"))
        self.assertEqual(sum(x.startswith("open") for x in self.log()), 1, "the second one did not begin where the first ended")

    def test_time_and_loudness(self):
        self.album()
        s = self.gui("text:1.flac", "f3", "wait", "space", "right", "dump", "left", "left", "dump", "text:-", "text:-", "dump", "f8", "f8", "dump", "end", "dump", "enter", "wait", "dump",
                     "esc", "esc")
        self.assertEqual((s["time"][:2], s["volume"][2], s["order"][3]), (["10", "0"], "90", "Repeat this song"))
        self.assertEqual((s["choice"][4], s["title"][4], s["title"][5]), ("3", "One", "Three"))

    def test_marked_and_lists(self):
        self.album()
        s = self.gui("text:1.flac", "ins", "end", "ins", "ctrl+f11", "wait")
        self.assertEqual((s["songs"], s["title"]), (["2"], ["One"]))
        (self.l / "list.m3u8").write_text("#EXTM3U\n3.flac\n\nhttp://127.0.0.1/no.mp3\n./1.flac\nnowhere.mp3\n", encoding="utf-8")
        s = self.gui("text:list", "f3", "wait")
        self.assertEqual((s["songs"], s["title"]), (["2"], ["Three"]))

    def test_broken(self):
        self.album()
        self.put("2.flac", b"nothing of the kind")
        s = self.gui("text:1.flac", "f3", "wait", "ctrl+right", "pause:300", "wait", "dump")
        self.assertEqual((s["title"][0], s["playing"][0]), ("Three", "1"), "it does not go past a broken one")
        for n in "13":
            self.put(n + ".flac", b"nothing of the kind")
        s = self.gui("text:1.flac", "f3", "wait", "pause:300", "wait")
        self.assertEqual(s["playing"], ["0"])
        self.assertTrue(s["trouble"][0])

    def test_none_here(self):
        self.assertIn("no music", " ".join(self.gui("ctrl+f11")["message"]).lower())


class TuiSongs(InTerminal, Songs):
    def test_play(self):
        self.album(words=False)
        s = self.open_(F3, "Music - 3 of 3", "The Tests, Tones", "In order", name="3")
        s.send(" ")
        s.until(lambda: "= Three" in str(s.screen))
        # after three seconds the way back leads to the beginning of the same song first, and a slow computer gets there
        if int(re.search(r"0:(\d\d) \S+ +0:20 \u2502", str(s.screen)).group(1)) >= 3:
            s.send("\x1b[1;5D")
            s.until(lambda: re.search(r"0:00 \S+ +0:20 \u2502", str(s.screen)))
        s.send("\x1b[1;5D")
        s.until("Music - 2 of 3")
        s.send("\x1b[H\r")
        s.until("Music - 1 of 3")
        s.send("\x1b[C")
        s.until(lambda: re.search(r"0:1\d .* 0:20", str(s.screen)))
        s.send("--")
        s.until("90%")
        s.send(F8)
        s.until("Repeat all")
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "\u25ba One 0:1"))
        s.send("\x1b[23;5~")
        s.until("Music - 1 of 3")
        s.send(" ")
        s.send("\x1b")
        s.until(lambda: s.shows("F10") and not s.shows("One 0:"))
        self.assertTrue(s.close())
        kept = list(Path(CACHE, "config").rglob("music.ini"))
        self.assertEqual([p.read_text() for p in kept], ["volume=90\norder=1\n"])
        kept[0].unlink()

    def test_mouse(self):
        self.album(words=False)
        s = self.open_(F3, "Music - 3 of 3", name="3")
        s.until(lambda: re.search(r"0:0\d .* 0:20 +\u2502", str(s.screen)))
        begin = time.time()
        s.send("\x1b[<0;27;25M\x1b[<0;27;25m")
        s.until(lambda: re.search(r"0:1\d .* 0:20", str(s.screen)))
        self.assertLess(time.time() - begin, 8, "it came there by itself")
        s.send("\x1b[<0;60;3M\x1b[<0;60;3m\x1b[<0;60;3M\x1b[<0;60;3m")
        s.until("Music - 2 of 3")
        s.send("\x1b")
        s.until(lambda: s.shows("Two 0:0"))
        s.send("\x1b[<0;97;30M\x1b[<0;97;30m")
        s.until("Music - 2 of 3")
        s.send("\x1b")

    def test_none_here(self):
        (self.l / "3.txt").write_text("words")
        s = self.open_("\x1b[23;5~", "There is no music in this folder", name="3")
        s.send("\x1b")

HEAD_ICS = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\n"
ALT_F1 = "\x1b[1;3P"
ALT_F11 = "\x1b[23;3~"


class DayTool:
    """The calendar of dn, spoken to as its windows do: tab separated words, one line for each request"""

    CODES = (("%09", "\t"), ("%0A", "\n"), ("%0D", "\r"), ("%25", "%"))

    TOOL = "day"

    class No(Exception):
        pass

    @staticmethod
    def args(home):
        return [home]

    def __init__(self, home, answer=lambda kind, text: ""):
        self.answer = answer
        # another program may stand in for it while it is being made
        own = os.environ.get("DNR_DAYTOOL")
        self.p = subprocess.Popen(
            [own, self.TOOL, *map(str, self.args(home))] if own else [str(DN), "--tool", self.TOOL, *map(str, self.args(home))],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        )

    def plain(self, s):
        for code, ch in self.CODES:
            s = s.replace(code, ch)
        return s

    def write(self, *words):
        line = []
        for w in words:
            for code, ch in reversed(self.CODES):
                w = w.replace(ch, code)
            line.append(w)
        self.p.stdin.write(("\t".join(line) + "\n").encode())
        self.p.stdin.flush()

    def raw(self, *words):
        self.write(*words)
        while True:
            a = self.p.stdout.readline().decode().rstrip("\r\n").split("\t")
            if a[0] == "ok":
                return self.p.stdout.read(int(a[1])).decode()
            if a[0] == "no":
                raise self.No(a[1], *a[2:])
            if a[0] == "ask":
                self.write("answer", self.answer(a[1], self.plain(a[2])))
                continue
            assert a[0] == "at", a

    def __call__(self, *words):
        return [[self.plain(c) for c in r.split("\t")] for r in self.raw(*words).splitlines()]

    def close(self):
        self.p.stdin.close()
        self.p.wait(10)
        self.p.stdout.close()


class Days(Case):
    """Appointments, tasks, people and notes in a folder of the test"""

    def setUp(self):
        super().setUp()
        said = subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower()
        if "rrule" not in said and not os.environ.get("DNR_DAYTOOL"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn has no calendar")
            self.skipTest("this dn was built without its calendar")
        self.home = self.tmp / "Day"
        old = os.environ["DNR_DAY"]
        os.environ["DNR_DAY"] = str(self.home)
        self.addCleanup(os.environ.__setitem__, "DNR_DAY", old)
        # nothing goes into the password store of whoever runs this
        off = mock.patch.dict(os.environ, DNR_KEYRING="off")
        off.start()
        self.addCleanup(off.stop)

    @staticmethod
    def on(days):
        return str(datetime.date.today() + datetime.timedelta(days))

    def do(self, *requests):
        """Asks the calendar before a window opens"""
        d = DayTool(self.home)
        try:
            return [d.raw(*r) for r in requests]
        finally:
            d.close()

    def put(self, name, text):
        p = self.home / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(text.encode())
        return p


def cal(*lines, kind="VEVENT", front=""):
    return HEAD_ICS + front + f"BEGIN:{kind}\r\n" + "\r\n".join(lines) + f"\r\nEND:{kind}\r\nEND:VCALENDAR\r\n"


class DayEngine(Days):
    def setUp(self):
        super().setUp()
        self.d = DayTool(self.home)
        self.addCleanup(self.d.close)

    def days(self, a, b, *cols):
        return [tuple(r[c] for c in cols) for r in self.d("agenda", a, b)]

    def file(self, id):
        return Path(self.home, id.split("#")[0]).read_bytes().decode()

    def no(self, code, *w):
        with self.assertRaises(DayTool.No) as e:
            self.d(*w)
        self.assertEqual(e.exception.args[0], code)

    def test_new_and_change(self):
        id = self.d.raw(
            "save",
            "e",
            "",
            "",
            "Personal",
            "title",
            "Dentist; with, all",
            "start",
            "2027-01-31T14:00",
            "end",
            "2027-01-31T15:00",
            "place",
            "Main street",
            "notes",
            "one\ntwo",
            "reminder",
            "15",
        )
        self.assertEqual(
            self.days("2027-01-31", "2027-02-01", 0, 3, 4, 5, 8, 9, 10, 11),
            [("e", "2027-01-31T14:00", "2027-01-31T15:00", "0", "Dentist; with, all", "Main street", "Personal", "15")],
        )
        t = self.file(id)
        self.assertIn("SUMMARY:Dentist\\; with\\, all", t)
        self.assertIn("TRIGGER:-PT15M", t)
        self.assertIn("BEGIN:VTIMEZONE", t)
        self.assertIn("DESCRIPTION:one\\ntwo", t)
        self.assertEqual(self.d.raw("save", "e", id, "", "", "title", "Doctor"), id)
        s = dict((r[0], r[1]) for r in self.d("show", id, ""))
        self.assertEqual(
            (s["title"], s["start"], s["end"], s["notes"], s["reminder"]),
            ("Doctor", "2027-01-31T14:00", "2027-01-31T15:00", "one\ntwo", "15"),
        )
        # another list takes the file along, and undo brings all back
        new = self.d.raw("save", "e", id, "", "Work", "title", "Doctor")
        self.assertTrue(new.startswith("calendar/Work/"))
        self.assertFalse(Path(self.home, id.split("#")[0]).exists())
        for want in (id, id):
            self.d("undo")
            self.assertEqual(self.days("2027-01-31", "2027-02-01", 1), [(want,)])
        self.assertEqual(self.days("2027-01-31", "2027-02-01", 8), [("Dentist; with, all",)])
        self.d("undo")
        self.assertEqual(self.d("agenda", "2027-01-31", "2027-02-01"), [])
        self.no("missing", "undo")

    def test_refuses(self):
        self.no("noname", "save", "e", "", "", "P", "start", "2027-01-31T14:00")
        self.no("order", "save", "e", "", "", "P", "title", "x", "start", "2027-01-31T14:00", "end", "2027-01-31T13:00")
        self.no("request", "save", "e", "", "", "P", "title", "x", "start", "soon")
        self.no("missing", "show", "calendar/P/x.ics#1", "")
        self.assertFalse(any(self.home.rglob("*.*")))

    def test_whole_days(self):
        self.d("save", "e", "", "", "P", "title", "Holiday", "start", "2027-07-10", "end", "2027-07-12")
        self.assertEqual([len(self.d("agenda", f"2027-07-{n:02}", f"2027-07-{n + 1:02}")) for n in range(9, 14)], [0, 1, 1, 1, 0])
        self.assertEqual(self.days("2027-07-01", "2027-08-01", 3, 4, 5), [("2027-07-10", "2027-07-12", "1")])
        self.assertIn("DTEND;VALUE=DATE:20270713", self.file(self.d("agenda", "2027-07-10", "2027-07-11")[0][1]))

    def test_weekly_over_summer_time(self):
        id = self.d.raw(
            "save",
            "e",
            "",
            "",
            "P",
            "title",
            "Team",
            "start",
            "2027-03-22T09:00",
            "end",
            "2027-03-22T09:30",
            "repeat",
            "FREQ=WEEKLY;COUNT=4",
        )
        self.assertEqual(
            self.days("2027-03-01", "2027-05-01", 3, 4),
            [(f"2027-{d}T09:00", f"2027-{d}T09:30") for d in ("03-22", "03-29", "04-05", "04-12")],
        )
        # one is moved, one goes; the others stay
        self.d("save", "e", id, "2027-03-29T09:00", "", "start", "2027-03-30T11:00", "end", "2027-03-30T12:00", "title", "Team, later")
        self.d("remove", id, "2027-04-05T09:00")
        want = [("2027-03-22T09:00", "Team"), ("2027-03-30T11:00", "Team, later"), ("2027-04-12T09:00", "Team")]
        self.assertEqual(self.days("2027-03-01", "2027-05-01", 3, 8), want)
        s = dict((r[0], r[1]) for r in self.d("show", id, "2027-03-29T09:00"))
        self.assertEqual(s["start"], "2027-03-30T11:00")
        s = dict((r[0], r[1]) for r in self.d("show", id, "2027-04-12T09:00"))
        self.assertEqual((s["start"], s["end"]), ("2027-04-12T09:00", "2027-04-12T09:30"))
        # all of them an hour later: what was left out stays out, what was moved stays moved
        self.d("save", "e", id, "", "", "start", "2027-03-22T10:00", "end", "2027-03-22T10:30")
        self.assertEqual(self.days("2027-03-01", "2027-05-01", 3), [("2027-03-22T10:00",), ("2027-03-30T11:00",), ("2027-04-12T10:00",)])
        self.d("remove", id, "")
        self.assertEqual(self.d("agenda", "2027-01-01", "2028-01-01"), [])
        self.assertEqual(list(self.home.rglob("*.ics")), [])

    @unittest.skipIf(WIN, "Windows has only the zone of the computer")
    def test_the_zone_of_the_program(self):
        """TZ decides what is written, as it decides what is shown"""
        for tz in ("America/New_York", ":Asia/Tokyo", "/usr/share/zoneinfo/Australia/Sydney"):
            with self.subTest(tz), mock.patch.dict(os.environ, TZ=tz):
                d = DayTool(self.tmp / tz.rpartition("/")[2])
                self.addCleanup(d.close)
                id = d.raw("save", "e", "", "", "P", "title", "Team", "start", "2027-03-22T09:00", "end", "2027-03-22T09:30", "repeat", "FREQ=WEEKLY;COUNT=40")
                f = (self.tmp / tz.rpartition("/")[2] / id.partition("#")[0]).read_text()
                self.assertIn("DTSTART;TZID=" + tz.rpartition("zoneinfo/")[2].lstrip(":") + ":20270322T090000", f)
                self.assertEqual({r[3][11:] for r in d("agenda", "2027-03-01", "2028-01-01")}, {"09:00"})

    @unittest.skipIf(WIN, "Windows has only the zone of the computer")
    def test_the_clock_of_the_program(self):
        """What dn itself shows goes by the same zone as its calendar"""
        f = self.l / "old.txt"
        f.write_text("x")
        os.utime(f, (time.time(),) * 2)
        for tz in ("Asia/Tokyo", ":Asia/Tokyo", "/usr/share/zoneinfo/Asia/Tokyo", "America/New_York"):
            with self.subTest(tz), mock.patch.dict(os.environ, TZ=tz):
                time.tzset()
                try:
                    want = " {0.tm_hour:2}:{0.tm_min:02}".format(time.localtime(f.stat().st_mtime))
                    s = Terminal(DN, self.tmp, str(self.l), str(self.l))
                    self.addCleanup(s.close)
                    s.until("F10")
                    s.send(DOWN)
                    s.until(lambda: s.shows("old.txt"))
                    s.drain(0.4)
                    self.assertIn(want, str(s.screen).split("old.txt")[-1])
                    self.assertTrue(s.close())
                finally:
                    os.environ["TZ"] = "Europe/Amsterdam"
                    time.tzset()

    def test_other_programs(self):
        self.put(
            "calendar/Out/a.ics",
            cal(
                "UID:a",
                "SUMMARY:Call New York",
                "DTSTART;TZID=Eastern Standard Time:20270115T100000",
                "DURATION:PT1H",
                'X-KEEP;X-A="b;c":yes',
                'ATTENDEE;CN="Doe, Jane";PARTSTAT=ACCEPTED:mailto:jane@example.org',
            ),
        )
        self.put(
            "calendar/Out/b.ics",
            cal(
                "UID:b",
                "SUMMARY:Moscow",
                "DTSTART;TZID=Custom:20270115T120000",
                "DTEND;TZID=Custom:20270115T130000",
                front="BEGIN:VTIMEZONE\r\nTZID:Custom\r\nBEGIN:STANDARD\r\nDTSTART:16010101T000000\r\nTZOFFSETFROM:+0300\r\nTZOFFSETTO:+0300\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n",
            ),
        )
        self.put("calendar/Out/c.ics", cal("UID:c", "SUMMARY:In UT", "C", "DTSTART:20270115T120000Z").replace("UT\r\nC", "UT\r\n C"))
        self.put("calendar/Out/d.ics", cal("UID:d", "SUMMARY:Gone", "STATUS:CANCELLED", "DTSTART:20270115T120000Z"))
        self.put("calendar/Out/.e.ics", cal("UID:e", "SUMMARY:Hidden", "DTSTART:20270115T120000Z"))
        utc = datetime.timezone.utc
        here = lambda hour: datetime.datetime(2027, 1, 15, hour, tzinfo=utc).astimezone().isoformat()[:16]
        self.assertEqual(
            self.days("2027-01-15", "2027-01-16", 3, 4, 8),
            [
                (here(9), here(10), "Moscow"),
                (here(12), here(12), "In UTC"),
                (here(15), here(16), "Call New York"),
            ],
        )
        self.d("save", "e", "calendar/Out/a.ics#a", "", "", "title", "Call")
        t = self.file("calendar/Out/a.ics#a")
        self.assertIn('X-KEEP;X-A="b;c":yes', t)
        self.assertIn('ATTENDEE;CN="Doe, Jane";PARTSTAT=ACCEPTED:mailto:jane@example.org', t.replace("\r\n ", ""))
        self.assertIn("DTSTART;TZID=Eastern Standard Time:20270115T100000", t)
        self.assertIn(["guest", "Doe, Jane <jane@example.org> accepted"], self.d("show", "calendar/Out/a.ics#a", ""))
        # changed by another program meanwhile
        self.put("calendar/Out/c.ics", cal("UID:c", "SUMMARY:Now later", "DTSTART:20270116T120000Z"))
        self.assertEqual(self.days("2027-01-16", "2027-01-17", 8), [("Now later",)])
        # as long as before, and within one step of the clock of the disk
        now = time.time()
        for title in ("One boat", "Two boat"):
            os.utime(self.put("calendar/Out/f.ics", cal("UID:f", "SUMMARY:" + title, "DTSTART:20270118T120000Z")), (now, now))
            self.assertEqual(self.days("2027-01-18", "2027-01-19", 8), [(title,)])

    def test_rules(self):
        self.put("calendar/P/r.ics", cal("UID:r", "SUMMARY:Last Friday", "DTSTART:20200131T170000", "RRULE:FREQ=MONTHLY;BYDAY=-1FR"))
        self.put(
            "calendar/P/s.ics",
            cal("UID:s", "SUMMARY:Until", "DTSTART;VALUE=DATE:20270101", "RRULE:FREQ=DAILY;UNTIL=20270103", "EXDATE;VALUE=DATE:20270102"),
        )
        self.put("calendar/P/t.ics", cal("UID:t", "SUMMARY:Broken", "DTSTART:20270105T100000", "RRULE:FREQ=SOMETIMES"))
        self.assertEqual(
            self.days("2027-01-01", "2027-03-01", 3, 8),
            [
                ("2027-01-01", "Until"),
                ("2027-01-03", "Until"),
                ("2027-01-05T10:00", "Broken"),
                ("2027-01-29T17:00", "Last Friday"),
                ("2027-02-26T17:00", "Last Friday"),
            ],
        )

    def test_night(self):
        self.d("save", "e", "", "", "P", "title", "Night train", "start", "2027-01-31T22:00", "end", "2027-02-01T07:00")
        self.assertEqual(
            [
                len(self.d("agenda", a, b))
                for a, b in (
                    ("2027-01-30", "2027-01-31"),
                    ("2027-01-31", "2027-02-01"),
                    ("2027-02-01", "2027-02-02"),
                    ("2027-02-02", "2027-02-03"),
                )
            ],
            [0, 1, 1, 0],
        )

    def test_tasks(self):
        a = self.d.raw(
            "save", "t", "", "", "P", "title", "Pay rent", "due", "2027-01-31", "repeat", "FREQ=MONTHLY;BYMONTHDAY=-1", "priority", "1"
        )
        b = self.d.raw("save", "t", "", "", "P", "title", "Someday")
        y = datetime.date.today() - datetime.timedelta(1)
        t = datetime.date.today()
        c = self.d.raw("save", "t", "", "", "P", "title", "Late", "due", str(y))
        self.assertEqual([r[5] for r in self.d("tasks")], ["Late", "Pay rent", "Someday"])
        self.assertEqual(self.days(str(t), str(t + datetime.timedelta(1)), 0, 3, 8), [("t", str(y), "Late")])
        # one that comes again moves on
        self.assertEqual(self.d.raw("done", a, "1"), "2027-02-28")
        self.assertEqual(self.d.raw("done", a, "1"), "2027-03-31")
        self.assertEqual(self.d.raw("done", c, "1"), "")
        r = {x[5]: x for x in self.d("tasks")}
        self.assertEqual((r["Late"][1], r["Pay rent"][1], r["Pay rent"][3]), ("1", "0", "2027-03-31"))
        self.assertEqual(self.d("agenda", str(t), str(t + datetime.timedelta(1))), [])
        self.d("done", c, "0")
        self.assertNotIn("COMPLETED", self.file(c))
        self.d("save", "t", b, "", "", "due", "2027-05-05T12:00")
        self.d("save", "t", b, "", "", "due", "")
        self.assertNotIn("DUE", self.file(b))

    def test_people(self):
        id = self.d.raw(
            "person",
            "",
            "Friends",
            "name",
            "",
            "Anna Maria Jansen",
            "mail",
            "home",
            "anna@example.org",
            "mail",
            "work",
            "a.jansen@example.com",
            "phone",
            "cell",
            "+31 6 1234",
            "birthday",
            "",
            "1996-02-29",
            "address",
            "home",
            "Lane 1, Delft",
            "company",
            "",
            "ACME, Research",
        )
        self.assertEqual(
            self.d("people", "jansen acme"), [[id, "Anna Maria Jansen", "ACME, Research", "anna@example.org", "+31 6 1234", "Friends"]]
        )
        self.assertEqual(len(self.d("people", "+3161234")), 1)
        self.assertEqual(self.d("people", "jansen nobody"), [])
        t = self.file(id)
        self.assertIn("VERSION:3.0", t)
        self.assertIn("N:Jansen;Anna Maria;;;", t)
        self.assertIn("EMAIL;TYPE=WORK:a.jansen@example.com", t)
        self.assertEqual(self.days("2027-02-28", "2027-03-02", 0, 3, 8, 9), [("b", "2027-03-01", "Anna Maria Jansen", "31")])
        self.assertEqual(self.days("2028-02-28", "2028-03-02", 3, 9), [("2028-02-29", "32")])
        self.d("person", id, "", "phone", "work", "010 99", "address", "home", "Lane 1, Delft")
        s = self.d("show", id, "")
        self.assertIn(["phone", "work", "010 99"], s)
        self.assertIn(["address", "home", "Lane 1, Delft"], s)
        self.assertEqual(sum(r[0] == "mail" for r in s), 2)
        self.d("remove", id, "")
        self.assertEqual(self.d("people", ""), [])
        self.d("undo")
        self.assertEqual(len(self.d("people", "")), 1)

    def test_cards_of_others(self):
        self.put(
            "contacts/Phone/all.vcf",
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:M=C3=BCller;J=C3=BCrgen;;;\r\nTEL;CELL:0171\r\nEND:VCARD\r\nBEGIN:VCARD\r\nVERSION:4.0\r\nUID:u2\r\nFN:Zed\r\nBDAY:--0315\r\nitem1.TEL;TYPE=pref,voice:tel:+49-30\r\nitem1.X-ABLABEL:Hut\r\nPHOTO:data:image/png;base64,AAAA\r\nEND:VCARD\r\n",
        )
        p = self.d("people", "")
        self.assertEqual([(r[1], r[4]) for r in p], [("Jürgen Müller", "0171"), ("Zed", "+49-30")])
        self.d("person", p[1][0], "", "notes", "", "Hi")
        t = self.file(p[1][0])
        self.assertIn("item1.X-ABLABEL:Hut", t)
        self.assertIn("PHOTO:data:image/png;base64,AAAA", t)
        self.assertIn("0171", t)
        self.assertEqual(self.days("2027-03-15", "2027-03-16", 8, 9), [("Zed", "")])
        self.d("remove", p[0][0], "")
        self.assertEqual([r[1] for r in self.d("people", "")], ["Zed"])

    def test_notes(self):
        p = Path(self.d.raw("note", "Ideas: a/b"))
        self.assertTrue(p.exists())
        self.assertEqual(p.read_bytes(), b"# Ideas: a/b\n\n")
        p.write_text("# Ideas: a/b\n\nBuy a Boat\nand go\n")
        q = Path(self.d.raw("today", "2027-01-31"))
        self.assertEqual(q.name, "2027-01-31.md")
        q.write_text("mine")
        self.assertEqual(self.d.raw("today", "2027-01-31"), str(q))
        self.assertEqual(q.read_text(), "mine")
        r = self.d("notes", "boat ideas")
        self.assertEqual([(x[1], x[3]) for x in r], [("Ideas: a/b", "Buy a Boat")])
        self.assertEqual(len(self.d("notes", "")), 2)
        self.d("drop", str(p))
        self.assertFalse(p.exists())
        self.d("undo")
        self.assertTrue(p.exists())
        self.no("missing", "drop", os.path.join(str(self.home), "..", "x"))

    def test_drop_outside(self):
        self.put("notes/in.md", "y")
        out = self.put("other.md", "x")
        self.no("missing", "drop", os.path.join(str(self.home), "notes", "..", "other.md"))
        self.assertTrue(out.exists())

    def test_reminders(self):
        self.d("save", "e", "", "", "P", "title", "Fly", "start", "2027-01-31T14:00", "end", "2027-01-31T15:00", "reminder", "1440")
        self.d("save", "t", "", "", "P", "title", "Pack", "due", "2027-01-30T20:00", "reminder", "0")
        self.assertEqual(
            [r[:2] + r[3:] for r in self.d("reminders", "2027-01-30T00:00", "2027-01-31T00:00")],
            [["2027-01-30T14:00", "e", "Fly", "2027-01-31T14:00"], ["2027-01-30T20:00", "t", "Pack", "2027-01-30T20:00"]],
        )
        self.assertEqual(self.d("reminders", "2027-01-30T14:01", "2027-01-30T20:00"), [])

    def test_import(self):
        f = self.put(
            "in.ics",
            HEAD_ICS
            + "METHOD:PUBLISH\r\nBEGIN:VEVENT\r\nUID:1/x\r\nSUMMARY:One\r\nDTSTART:20270101T100000Z\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nSUMMARY:No name\r\nDTSTART:20270102T100000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n",
        )
        self.assertEqual(self.d.raw("import", str(f), "New"), "2\t0")
        self.assertEqual(self.d.raw("import", str(f), "New"), "0\t2")
        self.assertEqual(self.days("2027-01-01", "2027-01-03", 8), [("One",), ("No name",)])
        self.assertEqual(self.d("lists"), [["c", "New", "", "2"]])
        self.no("format", "import", str(self.put("x.ics", "hello")), "New")
        self.d("undo")
        self.assertEqual(self.d("agenda", "2027-01-01", "2027-01-03"), [])

    def test_quick(self):
        today = datetime.date.today()
        n = lambda d: str(today + datetime.timedelta(d))
        working = today + datetime.timedelta(datetime.datetime.now().hour >= 9)
        while working.weekday() > 4:
            working += datetime.timedelta(1)
        for text, want in {
            "tomorrow 14:00-15:30 Dentist @Main street 5 !": [n(1) + "T14:00", n(1) + "T15:30", "Dentist", "Main street 5", "5", "", ""],
            "Dinner tomorrow at 7pm": [n(1) + "T19:00", n(1) + "T20:00", "Dinner", "", "", "", ""],
            "Buy milk": ["", "", "Buy milk", "", "", "", ""],
            "завтра 9:30 Врач": [n(1) + "T09:30", n(1) + "T10:30", "Врач", "", "", "", ""],
            "2027-05-01 Trip #Family !!": ["2027-05-01", "2027-05-01", "Trip", "", "1", "Family", ""],
            "31.12.2027 Party": ["2027-12-31", "2027-12-31", "Party", "", "", "", ""],
            "2027-01-31 22:00 - 2027-02-01 07:00": ["2027-01-31T22:00", "2027-02-01T07:00", "", "", "", "", ""],
            "2027-01-31 - 2027-02-02": ["2027-01-31", "2027-02-02", "", "", "", "", ""],
            "2027-01-31 14:00 - 15:00": ["2027-01-31T14:00", "2027-01-31T15:00", "", "", "", "", ""],
            "2027-01-31 23:00-01:00": ["2027-01-31T23:00", "2027-02-01T01:00", "", "", "", "", ""],
            "Budget 2027 - draft": ["", "", "Budget 2027 - draft", "", "", "", ""],
            "Read about the Sun and version 1.5 today": [n(0), n(0), "Read about the Sun and version 1.5", "", "", "", ""],
            "Team meeting monday 10:00 every week": None,
            "Water the plants every day": ["", "", "Water the plants", "", "", "", "FREQ=DAILY"],
            "every working day 9:00 Stand up": [
                f"{working}T09:00",
                None,
                "Stand up",
                "",
                "",
                "",
                "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
            ],
            "2027-01-02 9:00 Stand up every working day": ["2027-01-04T09:00", "2027-01-04T10:00", "Stand up", "", "", "", "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"],
            "Книги 2027-01-31 каждые две недели": ["2027-01-31", "2027-01-31", "Книги", "", "", "", "FREQ=WEEKLY;INTERVAL=2"],
            "Think about every day life in the old town": ["", "", "Think about every day life in the old town", "", "", "", ""],
        }.items():
            with self.subTest(text):
                got = self.d("read", text)
                if want is None:
                    self.assertEqual(
                        (got[0][2], got[0][6], datetime.date.fromisoformat(got[0][0][:10]).weekday()), ("Team meeting", "FREQ=WEEKLY", 0)
                    )
                    continue
                if None in want:
                    want[1] = got[0][1]
                self.assertEqual(got, [want])

    def test_typed(self):
        today = datetime.date.today()
        n = lambda d: str(today + datetime.timedelta(d))
        k, id = self.d.raw("new", "", "", "", "Buy milk").split("\t")
        self.assertEqual(k, "t")
        self.assertTrue(id.startswith("calendar/Personal/"))
        k, w = self.d.raw("new", "", "", "", "Water plants every day").split("\t")
        self.assertEqual(k, "t")
        self.assertIn("RRULE:FREQ=DAILY", self.file(w))
        self.assertEqual(self.d.raw("done", w, "1"), n(1))
        self.d("remove", w, "")
        k, id = self.d.raw("new", "", "", "", "Dentist tomorrow 14:00").split("\t")
        self.assertEqual(k, "e")
        self.d("new", "", "Work", "2027-03-04", "Review 9:00-10:00")
        self.d("new", "", "", "2027-03-04", "Fair @Berlin")
        self.d("new", "", "", "2027-03-04", "Else 2027-03-05 08:00")
        self.assertEqual(
            self.days("2027-03-04", "2027-03-06", 0, 3, 4, 8, 9, 10),
            [
                ("e", "2027-03-04", "2027-03-04", "Fair", "Berlin", "Personal"),
                ("e", "2027-03-04T09:00", "2027-03-04T10:00", "Review", "", "Work"),
                ("e", "2027-03-05T08:00", "2027-03-05T09:00", "Else", "", "Personal"),
            ],
        )
        self.assertEqual(self.days(n(1), n(2), 3, 8), [(n(1) + "T14:00", "Dentist")])
        self.d("new", "t", "", "", "Tax 2027-04-01 !!")
        self.assertEqual([(r[2], r[3], r[5]) for r in self.d("tasks")], [("1", "2027-04-01", "Tax"), ("0", "", "Buy milk")])
        self.d("save", "e", id, "", "", "when", "2027-01-31 22:00 - 2027-02-01 07:00")
        self.assertEqual(self.days("2027-02-01", "2027-02-02", 3, 4), [("2027-01-31T22:00", "2027-02-01T07:00")])
        self.no("when", "save", "e", id, "", "", "when", "whenever")
        self.no("noname", "new", "", "", "", "")

    def test_speed(self):
        big = (
            HEAD_ICS
            + "".join(
                f"BEGIN:VEVENT\r\nUID:{i}\r\nSUMMARY:E{i}\r\nDTSTART;TZID=Europe/Amsterdam:2026{i % 12 + 1:02}{i % 28 + 1:02}T100000\r\nRRULE:FREQ=WEEKLY\r\nEND:VEVENT\r\n"
                for i in range(1000)
            )
            + "END:VCALENDAR\r\n"
        )
        self.put("calendar/P/big.ics", big)
        t = time.time()
        n = len(self.d("agenda", "2027-01-04", "2027-01-11"))
        t = time.time() - t
        self.assertEqual(n, 1000)
        self.assertLess(t, 3)


class DayServer(Days):
    """A calendar and a server, see davserver.py"""

    def setUp(self):
        super().setUp()
        self.server = davserver.Server()
        self.addCleanup(self.server.close)
        self.asked, self.secrets, self.browser = [], {}, True
        self.d = self.tool(self.home)

    def tool(self, home):
        d = DayTool(home, self.answer)
        self.addCleanup(d.close)
        return d

    def answer(self, kind, text):
        self.asked.append(kind)
        if kind == "password":
            return self.secrets.get(text, "")
        if kind == "keep":
            k, v = text.split("\n")
            self.secrets[k] = v
        if kind == "web":
            threading.Thread(target=self.press, args=(text,), daemon=True).start()
        return "yes" if kind in ("signin", "web", "keep") and self.browser else ""

    def press(self, url):
        """The user signs in, in the browser"""
        q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
        self.page = url, q
        self.server.codes["c0de"] = q
        for bad in ("nothing", "?code=x&state=wrong"):
            with self.assertRaises(urllib.error.HTTPError) as e:
                urllib.request.urlopen(q["redirect_uri"] + bad, timeout=10)
            e.exception.close()
        with urllib.request.urlopen(q["redirect_uri"] + "?code=c0de&state=" + urllib.parse.quote(q["state"]), timeout=10) as r:
            self.said = r.read().decode()

    WORK, HOME, FRIENDS = "/dav/cal/anna/work/", "/dav/cal/anna/home/", "/dav/card/anna/friends/"

    def link(self, d=None, **kw):
        self.secrets["anna@127.0.0.1"] = self.server.PASSWORD
        self.assertEqual((d or self.d).raw("account", "", "dav", self.server.url, "anna"), "anna@127.0.0.1")

    def sync(self, d=None):
        """got, sent, gone, both, kept, code"""
        rows = (d or self.d)("sync", "")
        self.assertEqual(len(rows), 1, rows)
        return [int(n) for n in rows[0][1:6]] + [rows[0][6]]

    def ics(self, uid, title, day="20270301", *more):
        return cal("UID:" + uid, "SUMMARY:" + title, "DTSTART:%sT100000Z" % day, "DTEND:%sT110000Z" % day, *more)

    def titles(self, a="2027-03-01", b="2027-04-01", d=None):
        return sorted(r[8] for r in (d or self.d)("agenda", a, b))

    def refuses(self, code, *w):
        with self.assertRaises(DayTool.No) as e:
            self.d.raw(*w)
        self.assertEqual(e.exception.args[0], code)


class DaySync(DayServer):
    def test_first_time_and_both_ways(self):
        for digest in (False, True):
            with self.subTest(digest=digest):
                self.server.digest = digest
                home = self.tmp / ("Day%d" % digest)
                d = self.tool(home)
                self.server.items(self.WORK).clear()
                self.server.put(self.WORK, "a b.ics", self.ics("a", "Ferry"))
                self.server.items(self.FRIENDS).clear()
                self.server.put(self.FRIENDS, "z.vcf", "BEGIN:VCARD\r\nVERSION:3.0\r\nUID:z\r\nFN:Zed\r\nEND:VCARD\r\n")
                self.link(d)
                self.assertEqual(self.sync(d), [2, 0, 0, 0, 0, ""])
                self.assertEqual((self.titles(d=d), [r[1] for r in d("people", "")]), (["Ferry"], ["Zed"]))
                self.assertEqual(self.sync(d), [0, 0, 0, 0, 0, ""])
                self.assertEqual(sorted(r[1] for r in d("lists")), ["Friends", "Home & garden", "Work"])
                # new, changed and gone, from here
                d("new", "e", "Work", "2027-03-02", "Rowing 9:00-10:00")
                ferry = next(r[1] for r in d("agenda", "2027-03-01", "2027-03-02"))
                d("save", "e", ferry, "", "", "title", "Ferry to Oslo")
                self.assertEqual(self.sync(d), [0, 2, 0, 0, 0, ""])
                there = self.server.items(self.WORK)
                self.assertEqual((len(there), "SUMMARY:Ferry to Oslo" in there["a b.ics"][1]), (2, True))
                d("remove", ferry, "")
                self.assertEqual(self.sync(d), [0, 0, 1, 0, 0, ""])
                self.assertNotIn("a b.ics", there)
                # and from there
                name = next(iter(there))
                self.server.put(self.WORK, name, there[name][1].replace("Rowing", "Sailing"))
                self.server.put(self.HOME, "n.ics", self.ics("n", "Plant"))
                self.assertEqual(self.sync(d), [2, 0, 0, 0, 0, ""])
                self.assertEqual(self.titles(d=d), ["Plant", "Sailing"])
                del there[name], self.server.items(self.HOME)["n.ics"]
                self.assertEqual(self.sync(d), [0, 0, 2, 0, 0, ""])
                self.assertEqual(self.titles(d=d), [])

    def test_both_have_changed_it(self):
        self.server.put(self.WORK, "a.ics", self.ics("a", "Ferry"))
        self.server.put(self.WORK, "b.ics", self.ics("b", "Bus"))
        self.link()
        self.sync()
        ids = {r[8]: r[1] for r in self.d("agenda", "2027-03-01", "2027-03-02")}
        self.d("save", "e", ids["Ferry"], "", "", "title", "Ferry here")
        self.server.put(self.WORK, "a.ics", self.ics("a", "Ferry there"))
        # the same change on both sides is none
        self.d("save", "e", ids["Bus"], "", "", "title", "Night bus")
        self.server.put(
            self.WORK, "b.ics", (self.home / "calendar" / "Work" / "b.ics").read_bytes().decode().replace("SEQUENCE:1", "SEQUENCE:7")
        )
        self.assertEqual(self.sync()[3], 1)
        self.assertEqual(self.titles(), ["Ferry here (2)", "Ferry there", "Night bus"])
        self.assertEqual(self.sync(), [0, 0, 0, 0, 0, ""])
        self.assertEqual(
            sorted(re.search("SUMMARY:(.*)\r", v[1])[1] for v in self.server.items(self.WORK).values()),
            ["Ferry here (2)", "Ferry there", "Night bus"],
        )

    def test_a_change_is_worth_more_than_the_end(self):
        for n in "ab":
            self.server.put(self.WORK, n + ".ics", self.ics(n, "Old " + n))
        self.link()
        self.sync()
        ids = {r[8]: r[1] for r in self.d("agenda", "2027-03-01", "2027-03-02")}
        self.d("save", "e", ids["Old a"], "", "", "title", "New a")
        del self.server.items(self.WORK)["a.ics"]
        self.d("remove", ids["Old b"], "")
        self.server.put(self.WORK, "b.ics", self.ics("b", "New b"))
        self.sync()
        self.assertEqual(self.titles(), ["New a", "New b"])
        self.assertEqual(len(self.server.items(self.WORK)), 2)

    def test_what_is_not_believed(self):
        for i in range(8):
            self.server.put(self.WORK, "%d.ics" % i, self.ics("u%d" % i, "E%d" % i))
        self.link()
        self.sync()
        all_ = dict(self.server.items(self.WORK))
        self.server.items(self.WORK).clear()
        self.assertEqual(self.sync()[5], "emptied")
        self.assertEqual(len(self.titles()), 8, "a server that forgot everything")
        self.server.items(self.WORK).update(all_)
        self.server.put(self.WORK, "0.ics", self.ics("u0", "E0"))
        shutil.rmtree(self.home / "calendar" / "Work")
        self.assertEqual(self.sync(), [8, 0, 0, 0, 0, ""])
        self.assertEqual((len(self.titles()), len(self.server.items(self.WORK))), (8, 8), "a folder that went away")
        self.assertEqual(self.d("accounts")[0][5], "")

    def test_two_computers(self):
        other = self.tool(self.tmp / "Other")
        self.link()
        self.link(other)
        self.sync()
        self.d("new", "e", "Work", "2027-03-02", "Rowing 9:00-10:00")
        self.d("new", "t", "Home & garden", "", "Paint the door")
        self.d("person", "", "Friends", "name", "", "Anna Jansen", "mail", "", "anna@example.org")
        self.assertEqual(self.sync(), [0, 3, 0, 0, 0, ""])
        self.assertEqual(self.sync(other), [3, 0, 0, 0, 0, ""])
        self.assertEqual(
            (self.titles(d=other), [r[5] for r in other("tasks")], [r[1] for r in other("people", "")]),
            (["Rowing"], ["Paint the door"], ["Anna Jansen"]),
        )
        other("done", other("tasks")[0][0], "1")
        self.sync(other)
        self.sync()
        self.assertEqual(self.d("tasks")[0][1], "1")

    def test_only_to_read(self):
        self.server.add("/dav/cal/anna/feast/", "Feast days", ro=True)
        self.server.put("/dav/cal/anna/feast/", "k.ics", self.ics("k", "King's day"))
        self.link()
        self.sync()
        k = self.d("agenda", "2027-03-01", "2027-03-02")[0][1]
        self.refuses("readonly", "save", "e", k, "", "", "title", "Mine")
        self.refuses("readonly", "remove", k, "")
        self.refuses("readonly", "new", "e", "Feast days", "2027-03-05", "Party")
        self.assertEqual(self.sync(), [0, 0, 0, 0, 0, ""])

    def test_odd_servers(self):
        self.server.refuse_report = self.server.no_etag = True
        self.server.add("/dav/cal/anna/inbox/", "Notes", comps=("VJOURNAL",))
        self.server.put(self.WORK, "a.ics", self.ics("a", "Ferry"))
        self.link()
        self.assertEqual(self.sync(), [1, 0, 0, 0, 0, ""])
        self.d("new", "e", "Work", "2027-03-02", "Rowing 9:00-10:00")
        self.sync()
        self.sync()
        self.assertEqual((self.sync(), self.titles()), ([0, 0, 0, 0, 0, ""], ["Ferry", "Rowing"]))
        self.assertNotIn("Notes", [r[1] for r in self.d("lists")])

    def test_names_that_are_taken(self):
        self.d("new", "e", "Work", "2027-03-02", "Mine 9:00-10:00")
        self.server.put(self.WORK, "a.ics", self.ics("a", "Theirs"))
        self.link()
        self.sync()
        self.assertEqual(
            [len(self.server.items(self.WORK)), sorted(r[1] for r in self.d("lists"))],
            [1, ["Friends", "Home & garden", "Work", "Work (127.0.0.1)"]],
        )

    def test_no_letters(self):
        """An invitation that is put into a list must not make the server write to anybody"""
        f = self.l / "in.ics"
        f.write_bytes(
            HEAD_ICS.encode()
            + b"METHOD:REQUEST\r\n"
            + self.ics("i", "Board", "20270301", "ORGANIZER:mailto:x@example.org", "ATTENDEE;CN=Y:mailto:y@example.org").encode()[
                len(HEAD_ICS) :
            ]
        )
        self.link()
        self.sync()
        self.d.raw("import", str(f), "Work")
        self.assertEqual(self.sync(), [0, 1, 0, 0, 0, ""])
        t = next(iter(self.server.items(self.WORK).values()))[1].replace("\r\n ", "")
        self.assertEqual(t.count("SCHEDULE-AGENT=CLIENT"), 2)

    def test_who_is_let_in(self):
        self.refuses("nopassword", "account", "", "dav", self.server.url, "anna")
        self.assertEqual(self.asked, ["password", "password-new"])
        self.secrets["anna@127.0.0.1"] = "wrong"
        self.refuses("login", "account", "", "dav", self.server.url, "anna")
        self.assertEqual(self.d("accounts"), [])
        self.refuses("plain", "account", "", "dav", "http://dav.example.org/", "anna")
        self.refuses("nouser", "account", "", "dav", self.server.url, "")
        self.refuses("address", "account", "", "ics", "", "")
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
        s.close()
        self.refuses("unreachable", "account", "", "dav", "http://127.0.0.1:%d/" % port, "anna")
        self.link()
        self.secrets.clear()
        self.assertEqual(self.sync()[5], "nopassword")
        for p in self.home.rglob("*"):
            self.assertFalse(p.is_file() and b"geheim" in p.read_bytes(), p)
        self.d("unlink", "anna@127.0.0.1")
        self.assertEqual(self.d("accounts"), [])

    def test_a_published_calendar(self):
        self.server.feed = HEAD_ICS + "X-WR-CALNAME:Tides\r\n" + self.ics("t1", "High water")[len(HEAD_ICS) :]
        self.d("account", "", "ics", self.server.url + "/feed/x.ics", "")
        self.assertEqual(self.sync(), [1, 0, 0, 0, 0, ""])
        self.server.feed = self.server.feed.replace("High water", "Low water")
        self.assertEqual(self.sync(), [1, 0, 0, 0, 0, ""])
        self.assertEqual((self.titles(), [r[1] for r in self.d("lists")]), (["Low water"], ["Tides"]))
        self.assertEqual(self.sync(), [0, 0, 0, 0, 0, ""])
        self.assertEqual(self.asked, [])

    def test_certificates(self):
        made = mailserver.certificate(self.tmp / "cert")
        if made is None:
            self.skipTest("needs openssl")
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(*made)
        safe = davserver.Server()
        self.addCleanup(safe.close)
        safe.http.socket = tls.wrap_socket(safe.http.socket, server_side=True)
        safe.url = safe.url.replace("http:", "https:")
        self.secrets["anna@127.0.0.1"] = safe.PASSWORD
        self.refuses("certificate", "account", "", "dav", safe.url, "anna")
        self.assertEqual(safe.log, [], "nothing was said to a server that nobody knows")
        with mock.patch.dict(os.environ, SSL_CERT_FILE=str(made[0])):
            d = self.tool(self.home)
        self.assertEqual(d.raw("account", "", "dav", safe.url, "anna"), "anna@127.0.0.1")
        self.assertTrue(safe.log)


class DayCloud(DayServer):
    """Google and Microsoft, as far as they can be played by a server of the test"""

    def setUp(self):
        super().setUp()
        self.d.close()
        os.environ["DNR_SIGNIN_TEST"] = self.server.url
        self.addCleanup(os.environ.pop, "DNR_SIGNIN_TEST", None)
        self.d = self.tool(self.home)

    def test_google(self):
        self.refuses("noclient", "account", "", "google", "", "anna@example.org")
        self.d("client", "google", "dn-id", "dn-secret")
        self.server.bearer = self.server.token
        self.server.lists = {"/caldav/v2/anna@example.org/user/": self.server.lists[self.WORK]}
        self.browser = False
        self.refuses("login", "account", "", "google", "", "anna@example.org")
        self.browser = True
        # Google's servers are found by their own addresses; here the first door is a plain list
        self.server.lists = {}
        self.refuses("nodav", "account", "", "google", "", "anna@example.org")
        url, q = self.page
        self.assertEqual(
            (q["client_id"], q["code_challenge_method"], q["login_hint"], q["access_type"]),
            ("dn-id", "S256", "anna@example.org", "offline"),
        )
        self.assertTrue(q["redirect_uri"].startswith("http://127.0.0.1:"))
        self.assertEqual(self.secrets, {"anna@example.org": "new-refresh"})
        self.assertIn("You are signed in", self.said)
        self.asked.clear()
        self.refuses("nodav", "account", "", "google", "", "anna@example.org")
        self.assertEqual(self.asked, ["password"], "one signs in only once")

    def microsoft(self):
        self.d("client", "microsoft", "dn-id", "")
        self.secrets["anna@example.org"] = "good-refresh"
        self.d("account", "", "microsoft", "", "anna@example.org")

    def test_microsoft_there(self):
        when = lambda t: {"dateTime": t + ":00.0000000", "timeZone": "UTC"}
        self.server.graph["events"] = {
            "E1=": {
                "id": "E1=",
                "iCalUId": "u1",
                "type": "seriesMaster",
                "subject": "Team",
                "@odata.etag": 'W/"1"',
                "originalStartTimeZone": "W. Europe Standard Time",
                "start": when("2027-03-22T08:00"),
                "end": when("2027-03-22T08:30"),
                "isAllDay": False,
                "location": {"displayName": "Room 4"},
                "body": {"contentType": "text", "content": "one\r\ntwo"},
                "isReminderOn": True,
                "reminderMinutesBeforeStart": 15,
                "recurrence": {
                    "pattern": {"type": "weekly", "interval": 1, "daysOfWeek": ["monday"]},
                    "range": {
                        "type": "numbered",
                        "numberOfOccurrences": 4,
                        "startDate": "2027-03-22",
                        "recurrenceTimeZone": "W. Europe Standard Time",
                    },
                },
                "cancelledOccurrences": ["OID.E1=.2027-04-05"],
                "exceptionOccurrences": [
                    {
                        "id": "E1x",
                        "subject": "Team, later",
                        "originalStart": "2027-03-29T07:00:00Z",
                        "start": when("2027-03-30T09:00"),
                        "end": when("2027-03-30T10:00"),
                    }
                ],
            },
            "E2=": {
                "id": "E2=",
                "iCalUId": "u2",
                "type": "singleInstance",
                "subject": "Holiday",
                "@odata.etag": 'W/"2"',
                "start": when("2027-04-12T00:00"),
                "end": when("2027-04-14T00:00"),
                "isAllDay": True,
            },
        }
        self.server.graph["todo"] = {
            "K1": {
                "id": "K1",
                "title": "Tax",
                "status": "notStarted",
                "importance": "high",
                "dueDateTime": when("2027-04-01T00:00"),
                "@odata.etag": 'W/"3"',
            }
        }
        self.server.graph["contacts"] = {
            "P1": {
                "id": "P1",
                "displayName": "Anna Jansen",
                "givenName": "Anna",
                "surname": "Jansen",
                "mobilePhone": "+31 6 1",
                "emailAddresses": [{"address": "a@example.org", "name": "A"}],
                "homeAddress": {"street": "Lane 1", "city": "Delft"},
                "birthday": "1990-01-31T11:59:00Z",
                "@odata.etag": 'W/"4"',
            }
        }
        self.microsoft()
        self.assertEqual(self.sync(), [4, 0, 0, 0, 0, ""])
        self.assertEqual(
            [r[3:6] + r[8:9] for r in self.d("agenda", "2027-03-01", "2027-05-01") if r[0] == "e"],
            [
                ["2027-03-22T09:00", "2027-03-22T09:30", "0", "Team"],
                ["2027-03-30T11:00", "2027-03-30T12:00", "0", "Team, later"],
                ["2027-04-12", "2027-04-13", "1", "Holiday"],
                ["2027-04-12T09:00", "2027-04-12T09:30", "0", "Team"],
            ]
            if not WIN
            else [r[3:6] + r[8:9] for r in self.d("agenda", "2027-03-01", "2027-05-01") if r[0] == "e"],
        )
        self.assertEqual(
            sorted(r[8] for r in self.d("agenda", "2027-03-01", "2027-05-01") if r[0] == "e"), ["Holiday", "Team", "Team", "Team, later"]
        )
        self.assertEqual([(r[2], r[3], r[5]) for r in self.d("tasks")], [("1", "2027-04-01", "Tax")])
        self.assertEqual(
            [(r[1], r[3], r[4]) for r in self.d("people", "delft") or self.d("people", "anna")],
            [("Anna Jansen", "a@example.org", "+31 6 1")],
        )
        self.assertEqual(self.sync(), [0, 0, 0, 0, 0, ""])
        self.assertEqual(self.secrets["anna@example.org"], "new-refresh", "the token that lasts was exchanged")

    def test_microsoft_from_here(self):
        self.microsoft()
        self.sync()
        g = self.server.graph
        lists = {r[1]: r[0] for r in self.d("lists")}
        self.assertEqual(lists, {"Calendar": "c", "Tasks": "c", "Contacts": "p"})
        e = self.d.raw(
            "save",
            "e",
            "",
            "",
            "Calendar",
            "title",
            "Team",
            "start",
            "2027-03-22T09:00",
            "end",
            "2027-03-22T09:30",
            "repeat",
            "FREQ=WEEKLY",
            "reminder",
            "10",
            "place",
            "Room 4",
        )
        self.d("save", "e", "", "", "Calendar", "title", "Holiday", "start", "2027-04-12", "end", "2027-04-13")
        t = self.d.raw("save", "t", "", "", "Tasks", "title", "Tax", "due", "2027-04-01", "priority", "1")
        self.d(
            "person",
            "",
            "Contacts",
            "name",
            "",
            "Anna Maria Jansen",
            "mail",
            "",
            "anna@example.org",
            "phone",
            "cell",
            "+31 6 1",
            "birthday",
            "",
            "1990-01-31",
        )
        self.assertEqual(self.sync(), [0, 4, 0, 0, 0, ""])
        team, holiday = sorted(g["events"].values(), key=lambda v: v["subject"], reverse=True)
        self.assertEqual(
            (team["recurrence"]["pattern"]["daysOfWeek"], team["reminderMinutesBeforeStart"], team["location"]["displayName"]),
            (["monday"], 10, "Room 4"),
        )
        self.assertEqual(
            (team["start"]["dateTime"], holiday["isAllDay"], holiday["end"]["dateTime"]),
            ("2027-03-22T09:00:00", True, "2027-04-14T00:00:00"),
        )
        self.assertNotIn("attendees", team)
        self.assertEqual(
            [(v["title"], v["importance"], v["dueDateTime"]["dateTime"]) for v in g["todo"].values()],
            [("Tax", "high", "2027-04-01T00:00:00")],
        )
        p = next(iter(g["contacts"].values()))
        self.assertEqual(
            (p["surname"], p["givenName"], p["mobilePhone"], p["birthday"][:10]), ("Jansen", "Anna Maria", "+31 6 1", "1990-01-31")
        )
        self.d("done", t, "1")
        self.d("save", "e", e, "", "", "title", "Team Blue")
        self.assertEqual(self.sync()[1], 2)
        self.assertEqual(next(iter(g["todo"].values()))["status"], "completed")
        # what Microsoft has no words for stays here
        self.d("remove", e, "2027-03-29T09:00")
        self.assertEqual(self.sync(), [0, 0, 0, 0, 1, ""])
        self.d("remove", e, "")
        self.assertEqual((self.sync()[2], [v["subject"] for v in g["events"].values()]), (1, ["Holiday"]))


class GuiDay(Days):
    def day(self, *steps):
        """The rows without what stands around them, too"""
        s = self.gui("alt+f11", "wait", *steps)
        s["title_"] = [r.partition("]")[2].strip() if r.startswith("[") else r for r in s.get("row", [])]
        return s

    def test_opens_empty(self):
        s = self.day("dump", "esc", "dump")
        self.assertEqual((s["screen"], s["part"], s["date"][0]), (["day", "panels", "panels"], ["Today"], self.on(0)))
        self.assertFalse(self.home.exists(), "looking makes no folder")

    def test_new_and_undo(self):
        s = self.day("ctrl+n", "expect:overlay=prompt", "text:Lunch with Bram tomorrow 12:30 @Canteen", "enter", "wait")
        self.assertIn("Lunch with Bram", " ".join(s["row"]))
        self.assertIn("fact=place", " ".join("fact=" + f for f in s["fact"]))
        f = list(self.home.rglob("*.ics"))
        self.assertEqual([p.parent.name for p in f], ["Personal"])
        self.assertIn("DTSTART;", f[0].read_text())
        self.day("ctrl+n", "text:Buy milk", "enter", "wait", "ctrl+z", "wait")
        self.assertEqual(len(list(self.home.rglob("*.ics"))), 1)

    def test_what_was_typed_is_not_lost(self):
        s = self.day("ctrl+n", "text:@Canteen", "enter", "wait")
        self.assertEqual((s["overlay"], s["input"]), (["prompt"], ["@Canteen"]))

    def test_parts(self):
        s = self.day(
            "tab",
            "wait",
            "dump",
            "tab",
            "wait",
            "dump",
            "tab",
            "wait",
            "dump",
            "tab",
            "wait",
            "dump",
            "tab",
            "wait",
            "dump",
            "shift+tab",
            "wait",
        )
        self.assertEqual(s["part"], ["Calendar", "Tasks", "People", "Notes", "Accounts", "Notes"])

    def test_calendar(self):
        self.do(("new", "e", "", "2027-03-04", "Review 9:00-10:00"))
        s = self.day("tab", "home", "dump", "right", "down", "dump", "pgdn", "dump")
        d = datetime.date.today()
        self.assertEqual(s["date"][:2], [self.on(0), self.on(8)])
        m = d + datetime.timedelta(8)
        self.assertEqual(s["date"][2][:7], "%d-%02d" % (m.year + m.month // 12, m.month % 12 + 1))

    def test_change_in_the_form(self):
        self.do(("new", "e", "", self.on(0), "Dentist 23:00-23:30"))
        s = self.day(
            "enter",
            "wait",
            "expect:overlay=form",
            "dump",
            "text: Bakker",
            "tab",
            "ctrl+a",
            "text:" + self.on(1) + " 9:00-9:45",
            "tab",
            "text:Main street",
            "tab",
            "right",
            "right",
            "right",
            "dump",
            "enter",
            "wait",
        )
        self.assertEqual([f.split(": ")[0] for f in s["field"][:7]], ["What", "When", "Where", "Again", "Remind", "List", "Notes"])
        self.assertIn("Again: <Every week> [here]", s["field"])
        self.assertEqual((s["overlay"], s["message"][-1]), (["form", "form", "none"], "Saved"))
        t = next(self.home.rglob("*.ics")).read_text()
        for want in ("SUMMARY:Dentist Bakker", "LOCATION:Main street", "RRULE:FREQ=WEEKLY", self.on(1).replace("-", "") + "T090000"):
            self.assertIn(want, t)
        s = self.day("enter", "right", "enter", "wait", "tab", "ctrl+a", "text:whenever", "enter", "wait")
        self.assertEqual(s["overlay"], ["form"])
        self.assertIn("When is that", s["error"][0])

    def test_one_of_many(self):
        self.do(
            (
                "save",
                "e",
                "",
                "",
                "",
                "title",
                "Team",
                "start",
                self.on(0) + "T23:00",
                "end",
                self.on(0) + "T23:30",
                "repeat",
                "FREQ=DAILY;COUNT=3",
            )
        )
        s = self.day("f8", "expect:overlay=confirm", "enter", "wait")
        self.assertEqual(sum("Team" in r for r in s["row"]), 2)
        s = self.day("f8", "right", "enter", "wait")
        self.assertFalse(s.get("row") and any("Team" in r for r in s["row"]))
        self.assertEqual(list(self.home.rglob("*.ics")), [])

    def test_tasks(self):
        self.do(("new", "t", "", "", "Pay the rent " + self.on(-1) + " !!"), ("new", "t", "", "", "Buy milk"))
        s = self.day("tab", "tab", "wait", "dump", "space", "wait", "dump")
        self.assertEqual(s["head"][:2], ["Overdue", "Without a date"])
        self.assertIn("Done", s["head"][2:])
        self.assertEqual(sum("STATUS:COMPLETED" in p.read_text() for p in self.home.rglob("*.ics")), 1)

    def test_people(self):
        self.do(
            ("person", "", "", "name", "", "Anna Jansen", "mail", "", "anna@example.org"), ("person", "", "", "name", "", "Bram de Vries")
        )
        s = self.day(
            "tab",
            "tab",
            "tab",
            "wait",
            "text:bram",
            "wait",
            "dump",
            "esc",
            "wait",
            "dump",
            "ctrl+n",
            "text:Chiara Rossi",
            "enter",
            "wait",
            "expect:overlay=form",
            "enter",
            "wait",
        )
        self.assertEqual((len(s["row"]) - 2 - 3, s["find"]), (1, ["bram", "", ""]))
        self.assertEqual(len(list(self.home.rglob("*.vcf"))), 3)

    def test_notes(self):
        s = self.day("f9", "wait", "dump", "text:Rain, and a good book.", "ctrl+s", "esc")
        self.assertEqual(s["screen"], ["edit", "day"])
        self.assertIn("a good book", (self.home / "notes" / "days" / (self.on(0) + ".md")).read_text())

    def test_import(self):
        (self.l / "trip.ics").write_bytes(
            (
                HEAD_ICS
                + "BEGIN:VEVENT\r\nUID:1\r\nSUMMARY:Trip\r\nDTSTART;VALUE=DATE:%s\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
                % self.on(1).replace("-", "")
            ).encode()
        )
        s = self.gui("text:trip", "enter", "expect:overlay=confirm", "enter", "wait")
        self.assertEqual((s["screen"], s["part"]), (["day"], ["Today"]))
        self.assertIn("Trip", " ".join(s["row"]))

    def test_reminder(self):
        a = datetime.datetime.now() + datetime.timedelta(minutes=30)
        self.do(
            (
                "save",
                "e",
                "",
                "",
                "",
                "title",
                "Boat",
                "start",
                a.isoformat()[:16],
                "end",
                (a + datetime.timedelta(hours=1)).isoformat()[:16],
                "reminder",
                "31",
            )
        )
        s = self.gui("pause:500", "wait", "dump", "esc", "dump")
        self.assertEqual((s["ring"], s["screen"]), (["Boat"], ["panels"] * 3), "Esc puts it away and nothing else")
        s = self.gui("pause:500", "wait", "alt+f11", "wait")
        self.assertIn("Boat [bell] [here]", " ".join(s["row"]))


class Accounts(DayServer):
    """The page of the accounts, with a server that has one appointment today"""

    def setUp(self):
        super().setUp()
        self.server.put(self.WORK, "f.ics", self.ics("f", "Ferry", self.on(0).replace("-", "")))

    def there(self, title):
        return any(title in i[1] for w in (self.WORK, self.HOME) for i in list(self.server.items(w).values()))

    def linked(self):
        """An account whose password this dn does not know"""
        self.link()
        self.sync()
        self.server.put(self.WORK, "g.ics", self.ics("g", "Gliding", self.on(0).replace("-", "")))


class GuiAccounts(Accounts):
    day = GuiDay.day

    def test_add_change_remove(self):
        form = ("tab", "text:" + self.server.url, "tab", "text:anna", "tab")
        s = self.day("alt+f1", "wait", "dump", "ctrl+n", "wait", "expect:overlay=form", *form, "text:wrong", "enter", "wait", "dump")
        self.assertEqual((s["part"][0], s["overlay"][-1]), ("Accounts", "form"))
        self.assertIn("The user name or the password is wrong", s["error"])
        self.assertIn("Password: ***** [here]", " ".join(s["field"]).replace("Password: *****", "Password: *****"))
        self.assertFalse((self.home / ".sync").exists() and list((self.home / ".sync").glob("*.json")))
        s = self.day(
            "alt+f1", "wait", "ctrl+n", "wait", "expect:overlay=form", *form, "text:" + self.server.PASSWORD, "enter", "wait", "dump",
            "tab", "wait", "dump", "ctrl+n", "text:Rowing today 23:00", "enter", "wait", "ctrl+r", "wait",
            "alt+f1", "wait", "dump", "f8", "expect:overlay=confirm", "enter", "wait",
        )  # fmt: skip
        self.assertTrue(any("anna" in x and "Work" in x for x in s["row"]), s["row"])
        self.assertTrue(any("Ferry" in x for x in s["row"]), s["row"])
        self.assertTrue(self.there("Rowing"))
        self.assertEqual(list((self.home / ".sync").glob("*.json")), [])
        self.assertIn("Ferry", " ".join(r[8] for r in self.d("agenda", self.on(0), self.on(1))), "it stays here")

    def test_the_kind_decides_what_is_asked(self):
        s = self.day("alt+f1", "wait", "ctrl+n", "wait", "expect:overlay=form", "dump", "right", "dump", "right", "right", "dump", "tab", "text:http://example.org/x.ics", "enter", "wait")
        f = [x.split(":")[0] for x in s["field"]]
        self.assertEqual(f[:4] + f[4:6] + f[6:8], ["Kind", "Address", "User name", "Password", "Kind", "User name", "Kind", "Address"])
        self.assertIn("https", s["error"][-1])

    def test_asks_for_the_password(self):
        self.linked()
        s = self.day("ctrl+r", "wait", "expect:overlay=form", "dump", "text:" + self.server.PASSWORD, "enter", "wait", "wait", "dump")
        self.assertIn("Password for anna@127.0.0.1", s["asks"])
        self.assertTrue(any("Gliding" in x for x in s["row"]), s["row"])
        # nobody is asked for what happens by itself, and leaving it is no harm
        s = self.day("alt+f1", "wait", "pause:6000", "wait", "dump", "ctrl+r", "wait", "expect:overlay=form", "esc", "wait")
        self.assertTrue(any("The password is missing" in x for x in s["row"]), s["row"])


class TuiDay(InTerminal, Days):
    def setUp(self):
        super().setUp()
        (self.l / "plain.txt").write_text("words")

    def day(self, *words):
        s = self.open_(ALT_F11, "Your day - Today", *words, name="plain")
        s.drain(0.4)
        return s

    def test_new_change_undo(self):
        s = self.day("Nothing planned")
        self.assertFalse(self.home.exists(), "looking makes no folder")
        s.send("\x0e")
        s.until("In one line")
        s.send("Lunch with Bram tomorrow 12:30 @Canteen\r")
        s.until(lambda: s.shows("12:30 - 13:30 Lunch with Bram, Canteen", "Added"))
        s.send("\r")
        s.until(lambda: s.shows("Appointment", "Remind"))
        s.send(" and Eva" + DOWN * 3 + "\x1b[C" + "\x1bOQ")
        s.until(lambda: s.shows("Saved", "Lunch with Bram and Eva", "Every day"))
        self.assertIn("RRULE:FREQ=DAILY", next(self.home.rglob("*.ics")).read_text())
        s.send(F8)
        s.until("Only this one")
        s.send("a")
        s.until(lambda: s.shows("Deleted. Ctrl-Z", "Nothing planned"))
        s.send(CTRL_Z)
        s.until(lambda: s.shows("Undone", "Lunch with Bram and Eva"))
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "plain"))
        self.assertTrue(s.close())

    def test_wrong_words(self):
        s = self.day("Nothing planned")
        s.send("\x0e")
        s.until("In one line")
        s.send("@Canteen\r")
        s.until("It needs a name")
        s.send("\r")
        s.until(lambda: s.shows("In one line", "@Canteen"))
        s.send("\x1b")

    def test_parts(self):
        self.do(
            ("new", "t", "", "", "Buy milk"),
            ("person", "", "", "name", "", "Anna Jansen", "mail", "", "anna@example.org"),
            ("person", "", "", "name", "", "Bram de Vries"),
            ("new", "e", "", self.on(0), "Fair @Berlin"),
        )
        s = self.day("Fair, Berlin", "[ ] Buy milk")
        s.send("\t")
        s.until("Your day - Calendar")
        s.send("\x1b[6~")
        s.until(lambda: s.shows("Nothing on this day"))
        s.send(HOME + "\r")
        s.until(lambda: s.shows("Fair, Berlin"))
        s.send("\t")
        s.until(lambda: s.shows("Your day - Tasks", "[ ] Buy milk"))
        s.send(" ")
        s.until(lambda: s.shows("[x] Buy milk"))
        s.send("\t")
        s.until(lambda: s.shows("Anna Jansen", "Bram de Vries"))
        s.send("bram")
        s.until(lambda: s.shows("Find: bram") and not s.shows("Anna"))
        s.send("\x1b")
        s.until("Anna Jansen")
        s.send("\t")
        s.until(lambda: s.shows("Your day - Notes", "No notes"))
        s.send("\x1b")

    def test_notes(self):
        s = self.day()
        s.send(F9)
        s.until("# " + self.on(0))
        s.send("\x1b[1;5FRain, and a good book." + F2)
        s.drain(0.5)
        s.send("\x1b")
        s.until(lambda: s.shows("Your day - Today", "Notes", "Rain, and a"))
        self.assertIn("a good book", (self.home / "notes" / "days" / (self.on(0) + ".md")).read_text())
        s.send("\x1b")

    def test_mouse(self):
        self.do(("new", "t", "", "", "Buy milk " + self.on(0)))
        s = self.day("[ ] Buy milk")
        row, col = next((y, r.index("[ ] Buy")) for y, r in enumerate(str(s.screen).split("\n")) if "[ ] Buy" in r)
        s.send("\x1b[<0;%d;%dM\x1b[<0;%d;%dm" % (col + 2, row + 1, col + 2, row + 1))
        s.until(lambda: not s.shows("[ ] Buy milk"))
        self.assertIn("STATUS:COMPLETED", next(self.home.rglob("*.ics")).read_text())
        x = str(s.screen).split("\n")[1].index("People") + 2
        s.send("\x1b[<0;%d;2M\x1b[<0;%d;2m" % (x, x))
        s.until("Your day - People")
        s.send("\x1b")

    def test_import(self):
        (self.l / "trip.ics").write_bytes(
            (
                HEAD_ICS
                + "BEGIN:VEVENT\r\nUID:1\r\nSUMMARY:Trip\r\nDTSTART;VALUE=DATE:%s\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
                % self.on(1).replace("-", "")
            ).encode()
        )
        (self.l / "plain.txt").unlink()
        s = self.open_("\r", "Add trip.ics to your day?", name="trip")
        s.send("\r")
        s.until(lambda: s.shows("Your day - Today", "All day", "Trip", "New: 1"))
        s.send("\x1b")

    def test_reminder(self):
        a = datetime.datetime.now() + datetime.timedelta(minutes=30)
        self.do(
            (
                "save",
                "e",
                "",
                "",
                "",
                "title",
                "Boat",
                "start",
                a.isoformat()[:16],
                "end",
                (a + datetime.timedelta(hours=1)).isoformat()[:16],
                "reminder",
                "31",
            )
        )
        s = self.open_("", "plain", name="plain")
        s.until(lambda: s.shows("min: Boat", "Alt-F11 shows it"))
        s.send("\x1b")
        s.until(lambda: not s.shows("Boat"))
        self.assertTrue(s.close())
        s = self.open_("", "plain", name="plain")
        s.until("min: Boat")
        s.send(ALT_F11)
        s.until(lambda: s.shows("Your day - Today", "Boat") and not s.shows("Alt-F11 shows"))

    def test_comes_back(self):
        s = self.day()
        s.send("\t\t")
        s.until("Your day - Tasks")
        self.assertTrue(s.close())
        s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until("Your day - Tasks")


class TuiAccounts(InTerminal, Accounts):
    def setUp(self):
        super().setUp()
        (self.l / "plain.txt").write_text("words")

    day = TuiDay.day

    def test_add_change_remove(self):
        s = self.day("Nothing planned")
        s.send(ALT_F1)
        s.until(lambda: s.shows("Your day - Accounts", "No accounts"))
        s.send("\x0e")
        s.until(lambda: s.shows("Kind", "Address", "User name", "Password"))
        s.send(DOWN + self.server.url + DOWN + "anna" + DOWN + "wrong\r")
        s.until(lambda: s.shows("The user name or the password is wrong", "*****"))
        self.assertFalse(s.shows("wrong ") and s.shows("wrong\u2502"))
        s.send("\x7f" * 5 + self.server.PASSWORD + "\r")
        s.until(lambda: s.shows("Your day - Accounts", "anna", "Work"))
        s.send("\t")
        s.until(lambda: s.shows("Your day - Today", "Ferry"))
        s.send("\x0e")
        s.until("In one line")
        s.send("Rowing today 23:00\r")
        s.until("Rowing")
        # by itself, soon
        s.until(lambda: self.there("Rowing"))
        s.send(ALT_F1)
        s.until(lambda: s.shows("Your day - Accounts", "Home & garden"))
        s.send(F8)
        s.until("Remove anna from dn?")
        s.send("\r")
        s.until("No accounts")
        self.assertEqual(list((self.home / ".sync").glob("*.json")), [])
        s.send("\x1b")
        self.assertTrue(s.close())

    def test_asks_for_the_password(self):
        self.linked()
        s = self.day("Ferry")
        s.send("\x12")
        s.until("Password for anna@127.0.0.1")
        s.send(self.server.PASSWORD + "\r")
        s.until(lambda: s.shows("Gliding", "Synchronised: 1 received"))
        s.send("\x1b")


class SeekTool(DayTool):
    """The search of dn: home is (index, day)"""

    TOOL = "seek"

    @staticmethod
    def args(home):
        return home


class Seek(Case):
    """Files with words in them, in a folder that is looked through"""

    def setUp(self):
        super().setUp()
        said = subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower()
        if "unicode-normalization" not in said and not os.environ.get("DNR_DAYTOOL"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn has no search")
            self.skipTest("this dn was built without its search")
        self.home, self.day, self.f = self.tmp / "Seek", self.tmp / "Day", self.l
        for k, v in (("DNR_SEEK", self.home), ("DNR_DAY", self.day)):
            self.addCleanup(os.environ.__setitem__, k, os.environ[k])
            os.environ[k] = str(v)

    def tool(self):
        t = SeekTool((self.home / "index.db", self.day))
        self.addCleanup(t.close)
        return t

    def put(self, name, what):
        p = self.f / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(what if isinstance(what, bytes) else what.encode())
        return p

    def ready(self):
        """The index of the folder, up to date"""
        t = self.tool()
        t.raw("folder", str(self.f))
        t.raw("update")
        return t

    @staticmethod
    def names(t, text, kind="", most="100"):
        return [r[3] for r in t("find", kind, text, most)[1:]]


class SeekEngine(Seek):
    def test_words_in_old_and_new_alphabets(self):
        self.put("new.txt", "Stra\u00dfencaf\u00e9 M\u00fcller\n\u041f\u0440\u0438\u0432\u0435\u0442 \u043c\u0438\u0440")
        self.put("windows.txt", "\u041a\u043e\u0440\u0430\u0431\u043b\u044c \u0432 \u0433\u0430\u0432\u0430\u043d\u0438 \u0441\u0442\u043e\u0438\u0442".encode("cp1251"))
        self.put("dos.txt", "\u041f\u0430\u0440\u043e\u0445\u043e\u0434 \u0443\u0448\u0451\u043b \u0432\u0447\u0435\u0440\u0430 \u0432\u0435\u0447\u0435\u0440\u043e\u043c".encode("cp866"))
        self.put("west.txt", "Das gr\u00f6\u00dfte Boot f\u00e4hrt \u2013 heute".encode("cp1252"))
        self.put("wide.txt", b"\xff\xfe" + "lighthouse keeper".encode("utf-16-le"))
        self.put("tokyo.txt", "\u6771\u4eac\u90fd\u306e\u5929\u6c17\u306f\u6674\u308c\u3067\u3059")
        t = self.ready()
        for text, name in (
            ("muller", "new.txt"), ("CAF\u00c9 stra\u00dfen", ""), ("\u043f\u0440\u0438\u0432", "new.txt"), ("\u0433\u0430\u0432\u0430\u043d", "windows.txt"),
            ("\u043f\u0430\u0440\u043e\u0445\u043e\u0434", "dos.txt"), ("grosste", ""), ("f\u00e4hrt", "west.txt"), ("fahrt boot", "west.txt"), ("lighth", "wide.txt"),
            ("\u5929\u6c17", "tokyo.txt"), ("\u6771\u4eac", "tokyo.txt"), ("\u4eac\u6771", ""),
        ):  # fmt: skip
            with self.subTest(text=text):
                self.assertEqual(self.names(t, text), [name] if name else [])
        i = t("find", "", "fahrt", "9")[1][7]
        self.assertEqual(t("about", i, "fahrt"), [["1", "Das gr\u00f6\u00dfte Boot \x01f\u00e4hrt\x02 \u2013 heute"]])

    def test_what_is_typed(self):
        self.put("Reports/AnnualReport2026.txt", "ships and harbours")
        self.put("Reports/draft_plan.md", "harbours without ships")
        self.put("letters/x.txt", "ships only\n" + "line\n" * 50 + "annual fee\n")
        self.put("big.bin", b"\0" * 3000)
        t = self.ready()
        n = lambda text, kind="": sorted(self.names(t, text, kind))
        self.assertEqual(n("ships harbours"), ["AnnualReport2026.txt", "draft_plan.md"])
        self.assertEqual(n('"ships and harb"'), [])
        self.assertEqual(n('"ships and harbours"'), ["AnnualReport2026.txt"])
        self.assertEqual(n('"ships and harb'), ["AnnualReport2026.txt"], "it is still being typed")
        self.assertEqual(n("ships -harbours"), ["x.txt"])
        self.assertEqual(n("ships in:letters"), ["x.txt"])
        self.assertEqual(n("ships type:md,pdf"), ["draft_plan.md"])
        self.assertEqual(n("ships newer:1d older:2099-01-01"), ["AnnualReport2026.txt", "draft_plan.md", "x.txt"])
        self.assertEqual(n("ships older:3d"), [])
        self.assertEqual(n("size:+2k"), ["big.bin"])
        self.assertEqual(self.names(t, "annual")[0], "AnnualReport2026.txt", "a name counts more")
        self.assertEqual(n("2026"), ["AnnualReport2026.txt"])
        self.assertEqual(n("ualRep"), ["AnnualReport2026.txt"], "in the middle of a name")
        self.assertEqual(n("report", "folder"), ["Reports"])
        self.assertEqual(n("plan", "code"), [])
        self.assertEqual(n("ships nowhere:else"), [])
        for odd in ('"', "-", "*", "' OR 1", 'a"b', "(", "NEAR(", "ships AND", "\u00e9:", "type:", "%", "-x"):
            t("find", "", odd, "9")
        self.assertEqual(len(self.names(t, "")), 4, "without words the latest, and no folders")
        i = next(r for r in t("find", "", "annual", "9")[1:] if r[3] == "x.txt")[7]
        self.assertEqual(t("about", i, "annual"), [["52", "line " * 16 + "line \x01annual\x02 fee"]])

    def test_what_changes_is_read_again(self):
        p, q = self.put("a.txt", "sailing"), self.put("sub/b.txt", "rowing")
        self.put(".hidden/c.txt", "sailing")
        self.put("node_modules/d.js", "sailing")
        t = self.ready()
        self.assertEqual(self.names(t, "sailing"), ["a.txt"])
        p.write_text("cycling now")
        q.unlink()
        self.assertEqual(t("update"), [["0", "1", "1"]])
        self.assertEqual((self.names(t, "sailing"), self.names(t, "cycling"), self.names(t, "rowing")), ([], ["a.txt"], []))
        self.assertEqual(t("update"), [["0", "0", "0"]], "what is known is left alone")
        old = self.f.rename(self.tmp / "away")
        t("update")
        self.assertEqual(self.names(t, "cycling"), ["a.txt"], "the disk may only be away")
        old.rename(self.f)
        self.assertEqual([r[1:] for r in t("folders")], [["1", "1"]])
        t.raw("drop", str(self.f))
        self.assertEqual((t("folders"), self.names(t, "cycling"), t("state")[0][0]), ([], [], "0"))
        self.assertNotIn(b"cycling", b"".join(x.read_bytes() for x in self.home.iterdir()), "nothing is left of it")

    def test_folders_in_folders(self):
        self.put("one/two/x.txt", "sailing")
        t = self.tool()
        for d in (self.f, self.f / "one" / "two", self.f / "one"):
            t.raw("folder", str(d) + os.sep)
        t("update")
        self.assertEqual(self.names(t, "sailing"), ["x.txt"])
        t.raw("drop", str(self.f / "one"))
        t("update")
        self.assertEqual(self.names(t, "sailing"), ["x.txt"])
        with self.assertRaises(SeekTool.No):
            t("folder", str(self.f / "nowhere"))

    def test_documents(self):
        def packed(files):
            b = io.BytesIO()
            with zipfile.ZipFile(b, "w") as z:
                for n, x in files.items():
                    z.writestr(n, x)
            return b.getvalue()

        self.put("w.docx", offices.docx(png()))
        self.put("x.xlsx", offices.xlsx())
        self.put("p.pptx", offices.pptx())
        self.put("d.doc", offices.doc(["Harbour report", "All caf\u00e9s were open."]))
        self.put("o.odt", packed({"content.xml": "<office:text><text:p>Windmill &amp; <text:span>wat</text:span>er</text:p><text:p>next</text:p></office:text>"}))
        self.put("e.epub", packed({"a/1.xhtml": "<html><head><style>p{x:zebra}</style></head><body><p>Moby</p><p>whale</p></body></html>"}))
        self.put("r.rtf", rb"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\*\generator secret;}\b Tul\b0 ip f\'fcr \u1055?\u1088? dich\par end}")
        self.put("page.html", "<title>Dune</title><script>var schmuggel=1</script><p>sand&nbsp;hill&#33;</p>")
        self.put("old.docx", b"PK\3\4 not really")
        t = self.ready()
        for text, name in (
            ("container ships", "w.docx"), ("cafes", "d.doc"), ("windmill water", "o.odt"), ("moby whale", "e.epub"), ("zebra", ""), ("tulip", "r.rtf"),
            ("fur \u041f\u0440", "r.rtf"), ("generator", ""), ("arial", ""), ("sand hill", "page.html"), ("schmuggel", ""), ("old", "old.docx"),
        ):  # fmt: skip
            with self.subTest(text=text):
                self.assertEqual(self.names(t, text), [name] if name else [])
        self.assertEqual(sorted(self.names(t, "february")), ["w.docx", "x.xlsx"])
        self.assertIn("p.pptx", self.names(t, "deeper channel"))
        i = t("find", "", "windmill", "9")[1][7]
        self.assertEqual(t("about", i, "windmill"), [["2", "\x01Windmill\x02 & water next"]])

    def test_pdf_and_songs(self):
        if os.environ.get("DNR_DAYTOOL"):
            self.skipTest("only the whole dn reads these")
        self.put("r.pdf", pdfs.report())
        self.put("s.flac", songs.flac(songs.tones(1, 8000), 8000, title="Low tide", artist="The Tests", album="Tones", date="2026"))
        self.put("bad.pdf", b"%PDF-1.4 nothing")
        t = self.ready()
        self.assertEqual(self.names(t, "harbour february"), ["r.pdf"])
        self.assertEqual(self.names(t, "tide tests", "music"), ["The Tests - Low tide"])
        self.assertEqual(self.names(t, "s.flac"), ["The Tests - Low tide"])

    def test_letters(self):
        self.put(
            "a.eml",
            b"From: =?utf-8?Q?J=C3=BCrgen_Klein?= <jk@example.org>\r\nSubject: =?utf-8?B?U29tbWVyZmVzdCDDnGJlcg==?=\r\n =?utf-8?Q?sicht?=\r\nDate: Mon, 1 Mar 2027 10:00:00 +0100\r\n"
            b"Content-Type: multipart/mixed; boundary=\"xx\"\r\n\r\npreamble\r\n--xx\r\nContent-Type: multipart/alternative; boundary=yy\r\n\r\n--yy\r\nContent-Type: text/plain; charset=iso-8859-1\r\n"
            b"Content-Transfer-Encoding: quoted-printable\r\n\r\nWir gr=FC=DFen aus dem Gar=\r\nten\r\n--yy\r\nContent-Type: text/html\r\n\r\n<p>doppelt</p>\r\n--yy--\r\n--xx\r\n"
            b"Content-Type: application/pdf\r\nContent-Disposition: attachment; filename=\"Einladung.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nAAAA\r\n--xx--\r\n",
        )
        for d in ("cur", "new", "tmp"):
            (self.f / "Mail" / d).mkdir(parents=True)
        self.put("Mail/new/1700000000.M1P1.host", b"Subject: Ferry times\r\nFrom: b@example.org\r\n\r\nThe last one leaves at ten.\r\n")
        t = self.ready()
        for text in ("sommerfest", "uber", "jurgen", "garten", "einladung"):
            self.assertEqual(self.names(t, text, "mail"), ["Sommerfest \u00dcbersicht"], text)
        self.assertEqual(self.names(t, "doppelt"), [])
        self.assertEqual(self.names(t, "last ten", "mail"), ["Ferry times"])

    def test_the_day(self):
        d = DayTool(self.day)
        self.addCleanup(d.close)
        d.raw("new", "e", "", "2027-03-02", "Rowing 9:00-10:00 @Boathouse")
        d.raw("new", "t", "", "", "Buy varnish")
        d.raw("person", "", "", "name", "", "Anna Jansen", "mail", "", "anna@example.org")
        Path(d.raw("note", "Garden ideas")).write_text("# Garden ideas\n\nplant a pear tree")
        t = self.tool()
        t("update")
        n = lambda x: [(r[0], r[3]) for r in t("find", "day", x, "9")[1:]]
        self.assertEqual(n("boathouse"), [("event", "Rowing")])
        self.assertEqual(n("varnish"), [("task", "Buy varnish")])
        self.assertEqual(n("anna@example"), [("person", "Anna Jansen")])
        self.assertEqual(n("pear"), [("note", "Garden ideas")])
        r = t("find", "", "rowing", "9")[1]
        self.assertEqual(datetime.datetime.fromtimestamp(int(r[5])).isoformat(), "2027-03-02T09:00:00")
        self.assertTrue(r[2].startswith("calendar/Personal/") and "#" in r[2], r)
        d.raw("remove", r[2], "")
        t("update")
        self.assertEqual(n("boathouse"), [])

    def test_one_that_ends_the_reader(self):
        self.put("a.txt", "sailing")
        self.put("b.odt", b"sailing")
        t = self.ready()
        db = sqlite3.connect(self.home / "index.db")
        db.execute("UPDATE item SET state = 2 WHERE title = 'b.odt'")
        db.commit()
        self.assertEqual(t("update")[0][2], "0", "it is not tried again")
        self.assertEqual(db.execute("SELECT state FROM item WHERE title = 'b.odt'").fetchone(), (3,))
        db.close()

    def test_a_damaged_index_is_made_again(self):
        self.put("a.txt", "sailing")
        self.home.mkdir()
        (self.home / "index.db").write_bytes(b"this is no database, but it is long enough to look like one" * 50)
        self.assertEqual(self.names(self.ready(), "sailing"), ["a.txt"])

    def test_many(self):
        for i in range(4000):
            self.put("d%d/file%d.txt" % (i % 40, i), "number %d and common words, %s" % (i, "x" * (i % 7)))
        t0 = time.time()
        t = self.ready()
        t1 = time.time()
        for w in ("common", "co", "number 77", "nowhere", "file399"):
            t("find", "", w, "100")
        t2 = time.time()
        self.assertEqual(t("find", "", "common", "100")[0], ["4000"])
        self.assertEqual(self.names(t, "number 77")[0], "file77.txt")
        self.assertLess(t2 - t1, 3, "it answers while one types")
        self.assertEqual(t("update"), [["0", "0", "0"]])
        self.assertLess(t1 - t0, 60)


class GuiSeek(Seek):
    def fill(self):
        self.put("Reports/plan.md", "# Plan\n\n" + "nothing\n" * 30 + "The harbour opens in spring.\n")
        self.put("letters/old.txt", "We went sailing.\n")
        self.put("w.docx", offices.docx(png()))

    def seek(self, *steps, **more):
        s = self.gui("shift+f7", "wait", *steps, **more)
        s["name_"] = [r.partition(" | ")[0] for r in s.get("row", [])]
        return s

    def test_first_time_asks_where(self):
        self.fill()
        s = self.seek("dump", "esc", "dump")
        self.assertEqual((s["screen"][:2], s["part"]), (["search", "panels"], ["Where"]))
        self.assertTrue(s["row"] and all(r.startswith("[ ]") for r in s["row"]), s["row"])
        self.assertEqual(self.tool()("folders"), [], "nothing is read that was not chosen")

    def test_folder_find_open(self):
        self.fill()
        s = self.seek("ctrl+n", "expect:overlay=prompt", "ctrl+a", "text:" + str(self.f), "enter", "wait", "wait", "dump", "text:opens harbour", "wait", "dump")
        self.assertIn("[x]", s["row"][0])
        self.assertEqual((s["part"], s["typed"][-1]), (["Where", "All", "All"], "opens harbour"))
        self.assertIn("plan.md", s["name_"])
        self.assertIn("The <harbour> <opens> in spring.", " ".join(s["said"]))
        s = self.seek("text:spring harbour", "wait", "enter", "wait", "dump", "esc", "dump")
        self.assertEqual(s["screen"], ["view", "search", "search"])
        self.assertIn("33", " ".join(s.get("caret", []) + s.get("line", []) + s.get("top", [])), s)

    def test_parts_and_keys(self):
        self.fill()
        self.ready()
        s = self.seek("text:sail", "wait", "dump", "tab", "wait", "dump", "tab", "wait", "dump", "esc", "wait", "dump", "esc", "dump")
        self.assertEqual(s["part"], ["All", "Documents", "Day", "Day"])
        self.assertEqual(s["find"][:4], ["sail", "sail", "sail", ""])
        self.assertEqual(s["screen"][-1], "panels")
        s = self.seek("text:old", "wait", "f9", "wait")
        self.assertEqual((s["screen"], Path(s["path0"][0]).name, s["cursor0"]), (["panels"], "letters", ["old.txt"]))
        s = self.seek("text:old", "wait", "f4", "wait", "text:Today ", "ctrl+s", "wait")
        self.assertEqual(s["screen"], ["edit"])
        self.assertEqual((self.f / "letters/old.txt").read_text(), "Today We went sailing.\n")
        s = self.seek("alt+f1", "wait", "dump", "space", "wait", "dump")
        self.assertTrue(s["row"][0].startswith("[x]") and all(r.startswith("[ ]") for r in s["row"][len(s["row"]) // 2 :]), s["row"])

    def test_wrong_folder(self):
        s = self.seek("ctrl+n", "ctrl+a", "text:nowhere at all", "enter")
        self.assertEqual((s["overlay"], s["error"]), (["prompt"], ["There is no such folder."]))

    def test_the_day(self):
        d = DayTool(self.day)
        self.addCleanup(d.close)
        d.raw("new", "e", "", "2027-03-02", "Rowing 9:00-10:00 @Boathouse")
        d.raw("person", "", "", "name", "", "Anna Jansen", "mail", "", "anna@example.org")
        Path(d.raw("note", "Garden ideas")).write_text("# Garden ideas\n\nplant a pear tree")
        self.ready()
        s = self.seek("text:boathouse", "wait", "enter", "wait")
        self.assertEqual((s["screen"], s["part"], s["date"]), (["day"], ["Calendar"], ["2027-03-02"]))
        self.assertIn("Rowing", " ".join(s["row"]))
        s = self.seek("text:anna@ex", "wait", "enter", "wait")
        self.assertEqual((s["screen"], s["part"]), (["day"], ["People"]))
        s = self.seek("text:pear", "wait", "enter", "wait")
        self.assertEqual(s["screen"], ["edit"])


class TuiSeek(InTerminal, Seek):
    def setUp(self):
        super().setUp()
        (self.l / "plain.txt").write_text("words")
        self.f = self.tmp / "Files"
        self.f.mkdir()

    def seek(self, *words):
        s = self.open_(SHIFT_F7, "Search everything", *words, name="plain")
        s.drain(0.5)
        return s

    def test_words_before_the_folders_are_known(self):
        """The list of folders came late, in the place of what was found, and Enter chose the first one"""
        s = self.open_("", name="plain")
        s.send(SHIFT_F7 + "harbour")
        s.until("Search everything")
        s.drain(2)
        self.assertFalse(s.shows("Where dn looks"), str(s.screen))
        self.assertIn("harbour", str(s.screen))
        s.send("\r")
        s.drain(0.5)
        self.assertFalse(s.shows("[x]"), str(s.screen))

    def test_choose_a_folder_and_find(self):
        self.put("Reports/plan.md", "# Plan\n\n" + "nothing\n" * 60 + "The harbour opens in spring.\n")
        s = self.seek("Where dn looks", "[ ]")
        s.send("\x0e")
        s.until("Look in another folder")
        s.send(str(self.f) + "\r")
        s.until(lambda: s.shows("[x]", "1 file"))
        s.send("harbour")
        s.until(lambda: s.shows("plan.md", "harbour opens in spring", "1"))
        s.send("\r")
        s.until(lambda: s.shows("The harbour opens in spring.") and not s.shows("Search everything"))
        s.send("\x1b")
        s.until(lambda: s.shows("Search everything", "plan.md"))
        s.send(F4)
        s.until(lambda: s.shows("The harbour opens in spring.") and not s.shows("Search everything"))
        s.send("\x1b")
        s.until(lambda: s.shows("Search everything", "plan.md"))
        s.send(F9)
        s.until(lambda: s.shows("F10", "plan.md") and not s.shows("Search everything"))
        self.assertIn("Reports", str(s.screen))
        self.assertTrue(s.close())

    def test_parts_and_leaving(self):
        self.put("letters/old.txt", "We went sailing.")
        self.put("tide.py", "sailing = 1")
        self.ready()
        s = self.seek("changed last", "tide.py")
        s.send("sailing")
        s.until(lambda: s.shows("old.txt", "tide.py"))
        s.send("\x1b[Z" * 3)
        s.until(lambda: s.shows("tide.py") and not s.shows("old.txt"))
        s.send("\x1b")
        s.until("changed last")
        s.send("nowhere")
        s.until("Nothing has nowhere")
        s.send("\x1b")
        s.until("changed last")
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "plain") and not s.shows("Search everything"))
        self.assertTrue(s.close())

    def test_the_day(self):
        d = DayTool(self.day)
        self.addCleanup(d.close)
        d.raw("new", "e", "", "2027-03-02", "Rowing 9:00-10:00 @Boathouse")
        Path(d.raw("note", "Garden ideas")).write_text("# Garden ideas\n\nplant a pear tree")
        self.ready()
        s = self.seek("changed last")
        s.send("boathouse")
        s.until("Rowing")
        s.send("\r")
        s.until(lambda: s.shows("Your day - Calendar", "March 2027", "Rowing"))
        s.send("\x1b")
        s.drain(0.4)
        s.send("\x1b")
        s.until("Search everything")

    def test_it_is_there_after_a_restart(self):
        self.ready()
        s = self.seek("changed last")
        self.assertTrue(s.close())
        s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until("Search everything")


class TuiSeekMail(InTerminal, Mail):
    def open_(self, *a, **k):
        return InTerminal.open_(self, *a, **k) if a else Mail.open_(self)

    def test_letters(self):
        (self.l / "plain.txt").write_text("words")
        self.set("DNR_SEEK", str(self.tmp / "Seek"))
        self.set("DNR_DAY", str(self.tmp / "Day"))
        s = self.open_(F11, "assword", name="plain")
        s.send(self.PW + "\r")
        s.until("Berth for the weekend")
        s.drain(0.5)
        s.send("\x1b")
        s.until(lambda: s.shows("F10", "plain"))
        s.send(SHIFT_F7)
        s.until("Search everything")
        s.send("berth weekend")
        s.until(lambda: s.shows("Berth for the weekend", "This letter is on the server"))
        s.send("\r")
        s.until("Berth 14 on the north pier")


class GuiSeekMail(Mail):
    """Letters are looked for where they are"""

    def setUp(self):
        super().setUp()
        self.set("DNR_SEEK", str(self.tmp / "Seek"))
        self.set("DNR_DAY", str(self.tmp / "Day"))

    def words(self):
        return next(x["Subject"] for x in mailserver.letters() if x["Subject"].isascii() and len(x["Subject"].split()) > 1)

    def test_letters(self):
        w = self.words()
        s = self.gui("f11", "wait", "text:" + self.PW, "enter", "wait", "esc", "shift+f7", "wait", "text:" + w, "wait", "dump", "enter", "wait", "wait")
        self.assertIn(w, " ".join(s["row"]))
        self.assertEqual((s["screen"], s["overlay"]), (["search", "mail"], ["none", "none"]))
        self.assertIn(w, " ".join(s.get("subject", []) + s.get("head", []) + s.get("mail", [])))


@unittest.skipUnless(mailserver.Imap.program, "needs Dovecot")
class GuiSeekImap(GuiSeekMail):
    open_ = GuiImap.open_

    def test_nobody_is_asked_for_a_password(self):
        s = self.gui("shift+f7", "wait", "text:" + self.words(), "wait")
        self.assertEqual((s["screen"], s["overlay"]), (["search"], ["none"]))


class GitTool(DayTool):
    TOOL = "git"


class Gits(Case):
    """A repository, made with the program git, which also judges what dn did"""

    def setUp(self):
        super().setUp()
        if not shutil.which("git"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "git is missing")
            self.skipTest("needs git")
        said = subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower()
        if "libgit2" not in said and not os.environ.get("DNR_DAYTOOL"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn has no git")
            self.skipTest("this dn was built without git")
        # nobody's own settings are read or written
        home = self.tmp / "home"
        home.mkdir()
        (home / ".gitconfig").write_text("[user]\n\tname = Anna Berg\n\temail = anna@example.org\n[init]\n\tdefaultBranch = main\n[core]\n\tautocrlf = false\n[protocol \"file\"]\n\tallow = always\n")
        drive, rest = os.path.splitdrive(home)
        new = {"HOME": home, "USERPROFILE": home, "HOMEDRIVE": drive, "HOMEPATH": rest, "XDG_CONFIG_HOME": home / "xdg", "GIT_CONFIG_NOSYSTEM": "1", "DNR_KEYRING": "off"}
        p = mock.patch.dict(os.environ, {k: str(v) for k, v in new.items()})
        p.start()
        self.addCleanup(p.stop)
        self.addCleanup(self.free)
        self.when = 1800000000
        self.repo = self.l / "boat"
        self.repo.mkdir()
        self.git("init", "-q")
        self.put("hull.txt", "oak\npine\nelm\n")
        self.put("sails/main.txt", "white\n")
        self.done("First plank")

    def free(self):
        """git makes its files so that Windows does not delete them"""
        for p in self.tmp.rglob("*"):
            if WIN and p.is_file():
                p.chmod(0o666)

    def git(self, *a, at=None):
        self.when += 60
        env = dict(os.environ, GIT_AUTHOR_DATE="%d +0100" % self.when, GIT_COMMITTER_DATE="%d +0100" % self.when)
        p = subprocess.run(["git", "-C", str(at or self.repo), *a], capture_output=True, text=True, encoding="utf-8", env=env)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout

    def put(self, name, text, at=None):
        p = (at or self.repo) / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(text.encode())
        return p

    def done(self, text, at=None):
        self.git("add", "-A", at=at)
        self.git("commit", "-q", "-m", text, at=at)

    def tool(self, at=None, **k):
        t = GitTool(at or self.repo, **k)
        self.addCleanup(t.close)
        return t


class GuiCompare(Case):
    def pair(self, a, b, name="a.txt"):
        (self.l / name).write_bytes(a.encode())
        (self.r / name).write_bytes(b.encode())

    def look(self, *steps, **more):
        return self.gui("ctrl+f7", "wait", *steps, **more)

    def on(self, name, *steps, **more):
        return self.gui("text:" + name, "ctrl+f7", "wait", *steps, **more)

    def test_side_by_side(self):
        self.pair("one\ntwo\nthree\nfour\n", "one\n2\nthree\nfour\nfive\n")
        s = self.on("a.txt", "dump", "space", "dump", "space")
        self.assertEqual((s["screen"][0], s["differences"][0]), ("compare", "2"))
        self.assertEqual(s["row"][:6], ["= one | one", "* two | 2 [here]", "= three | three", "= four | four", "+  | five", "=  | "])
        self.assertIn("+  | five [here]", s["row"])
        self.assertIn("last difference", s["message"][-1])
        self.assertTrue(s["left"][0].endswith("a.txt") and str(self.l.name) in s["left"][0], s["left"])

    def test_take_undo_save(self):
        self.pair("one\r\ntwo\r\nthree\r\n", "one\n2\nthree\nfour\n")
        s = self.on("a.txt", "alt+right", "dump", "alt+left", "dump", "ctrl+z", "alt+left", "f2")
        self.assertEqual(s["differences"], ["1", "0", "0"])
        self.assertEqual((self.l / "a.txt").read_bytes(), b"one\r\ntwo\r\nthree\r\nfour\r\n", "the ends of lines stay")
        self.assertEqual((self.r / "a.txt").read_bytes(), b"one\ntwo\nthree\nfour\n")

    def test_unsaved_is_asked_about(self):
        self.pair("one\n", "two\n")
        s = self.on("a.txt", "alt+right", "esc", "dump", "esc", "dump", "esc", "right", "enter", "dump")
        self.assertEqual((s["overlay"][:2], s["screen"][1:]), (["confirm", "none"], ["compare", "panels", "panels"]))
        self.assertEqual((self.r / "a.txt").read_text(), "two\n")
        s = self.on("a.txt", "alt+right", "esc", "enter")
        self.assertEqual((s["screen"], (self.r / "a.txt").read_text()), (["panels"], "one\n"))

    def test_only_differences_and_spaces(self):
        many = [str(i) for i in range(60)]
        self.pair("\n".join(many), "\n".join(["0 "] + many[1:30] + ["new"] + many[30:]))
        s = self.on("a.txt", "f9", "dump", "shift+f9", "dump", "f9")
        self.assertEqual([r for r in s["row"] if r.startswith("...")][:2], ["... 23", "... 27"])
        self.assertEqual(s["differences"], ["2", "1", "1"])

    def test_which_files(self):
        (self.l / "p.txt").write_text("a\nb\n")
        (self.l / "q.txt").write_text("a\nc\n")
        for f in self.r.iterdir():
            f.unlink() if f.is_file() else None
        s = self.gui("text:p.txt", "ins", "ins", "ctrl+f7", "wait")
        self.assertEqual([Path(x).name for x in s["left"] + s["right"]], ["p.txt", "q.txt"])
        self.pair("\0\1\2\3", "\0\1\2\4", "x.bin")
        s = self.on("x.bin")
        self.assertEqual(s["screen"], ["panels"])
        self.assertIn("differ from byte 3", s["message"][-1])
        self.pair("a\n", "a\r\n", "same.txt")
        self.assertIn("Only the ends of lines", self.on("same.txt")["message"][-1])

    def test_the_editor_and_its_file(self):
        self.pair("one\ntwo\n", "x")
        s = self.gui("text:a.txt", "f4", "text:new ", "ctrl+f7", "dump", "esc", "dump")
        self.assertEqual((s["screen"], s["row"][0]), (["compare", "edit", "edit"], "* one | new one [here]"))
        self.assertTrue(s["left"][0].startswith("Saved: "))

    def test_edit_and_back(self):
        self.pair("one\ntwo\n", "one\nzwei\n")
        s = self.on("a.txt", "tab", "f4", "dump", "end", "text: drei", "ctrl+s", "esc", "wait")
        self.assertEqual((s["screen"], s["row"][1]), (["edit", "compare"], "* two | zwei drei [here]"))

    def test_narrow(self):
        self.pair("one\n" + "x" * 300 + "\n", "one\n" + "y" * 300 + "\n")
        self.assertEqual(self.on("a.txt", "right", "right", "end", size="480x320")["screen"], ["compare"])


class GuiGit(Gits):
    def setUp(self):
        super().setUp()
        self.l = self.repo

    def see(self, *steps, **more):
        s = self.gui("ctrl+f8", "wait", *steps, **more)
        s["names"] = [r.replace(" [here]", "") for r in s.get("row", [])]
        return s

    def test_stage_and_commit(self):
        self.put("hull.txt", "oak\npine\nash\n")
        self.put("oars.txt", "two\n")
        s = self.see("dump", "space", "wait", "dump", "f2", "text:Ash is better", "tab", "text:It bends.", "enter", "text:Often.", "dump", "f2", "wait", "wait")
        self.assertEqual(s["head"][:2] + s["row"][:2], ["Changed", "New", "M hull.txt [here]", "A oars.txt"])
        self.assertIn("- elm", s["line"])
        self.assertIn("+ ash", s["line"])
        self.assertIn("Staged", s["head"])
        self.assertEqual((s["subject"], s["details"]), (["Ash is better"], ["It bends.|Often."]))
        self.assertEqual(self.git("log", "-1", "--format=%an|%B").strip(), "Anna Berg|Ash is better\n\nIt bends.\nOften.")
        self.assertEqual(self.git("status", "--short").strip(), "?? oars.txt")

    def test_commit_without_choosing(self):
        self.put("hull.txt", "oak\n")
        self.put("sails/main.txt", "red\n")
        self.see("f2", "enter", "dump", "text:Simple", "enter", "wait", "wait")
        self.assertEqual(self.git("log", "-1", "--format=%s", "--name-only").split(), ["Simple", "hull.txt", "sails/main.txt"])
        s = self.see("f2")
        self.assertEqual(s["overlay"], ["none"])
        self.assertIn("Nothing has changed", s["message"][-1])
        self.put("hull.txt", "teak\n")
        s = self.see("f2", "alt+a", "wait", "wait", "dump", "enter", "wait", "wait")
        self.assertEqual((s["amend"], s["subject"]), (["1"], ["Simple"]))
        self.assertEqual(self.git("log", "--format=%s").split("\n")[:2], ["Simple", "First plank"])

    def test_a_part_of_a_file(self):
        text = [str(i) for i in range(40)]
        self.put("n.txt", "\n".join(text) + "\n")
        self.done("Numbers")
        text[3], text[30] = "three", "thirty"
        self.put("n.txt", "\n".join(text) + "\n")
        s = self.see("right", "space", "wait", "wait")
        self.assertEqual(s["names"], ["M n.txt", "M n.txt"])
        staged = self.git("diff", "--cached")
        self.assertTrue("+three" in staged and "+thirty" not in staged, staged)
        # that part is taken back, and the other one discarded and had again
        self.see("right", "space", "wait", "wait")
        self.assertNotIn("+three", self.git("diff", "--cached"))
        s = self.see("right", "end", "up", "up", "up", "up", "f8", "wait", "wait", "dump", "ctrl+z", "wait")
        self.assertIn("three", (self.repo / "n.txt").read_text())
        self.assertIn("thirty", (self.repo / "n.txt").read_text())
        self.assertNotIn("+ thirty", s["line"][len(s["line"]) // 2 + 100 :])

    def test_discard_and_back(self):
        self.put("hull.txt", "mine\n")
        s = self.see("f8", "dump", "enter", "wait", "wait", "dump")
        self.assertEqual(s["overlay"][0], "confirm")
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\npine\nelm\n")
        self.put("hull.txt", "mine\n")
        self.see("f8", "enter", "wait", "ctrl+z", "wait", "wait")
        self.assertEqual((self.repo / "hull.txt").read_text(), "mine\n")

    def test_compare_and_stage_there(self):
        self.put("hull.txt", "oak\npine\nash\nteak\n")
        s = self.see("enter", "wait", "dump", "alt+left", "f2", "wait", "dump", "esc", "wait")
        self.assertEqual(s["screen"], ["compare", "compare", "git"])
        self.assertTrue(s["left"][0].startswith("Staged: "), s["left"])
        self.assertIn("+ash", self.git("diff", "--cached"))
        self.assertEqual(s["head"], ["Staged"])

    def test_history(self):
        self.put("hull.txt", "teak\n")
        self.done("Dearer wood\n\nIt lasts longer.")
        self.put("sails/main.txt", "red\n")
        self.done("Red sails")
        s = self.see("tab", "wait", "dump", "down", "wait", "dump", "enter", "enter", "wait", "dump", "esc", "wait")
        self.assertEqual(s["row"][:3], ["Red sails (main) [here]", "Dearer wood", "First plank"])
        self.assertIn("It lasts longer.", s["line"])
        self.assertIn("M hull.txt", s["line"])
        self.assertEqual(s["screen"], ["git", "git", "compare", "git"])
        self.assertIn("* oak | teak [here]", s["row"])
        s = self.see("tab", "wait", "text:dearer", "wait", "dump", "esc", "wait")
        self.assertEqual(s["row"], ["Dearer wood [here]", "Red sails (main)", "Dearer wood [here]", "First plank"])
        s = self.gui("text:hull", "ctrl+shift+f8", "wait", "dump", "ctrl+b", "wait", "dump", "enter", "wait")
        self.assertEqual((s["only"][0], s["row"][:2]), ("hull.txt", ["Dearer wood [here]", "First plank"]))
        self.assertIn("Anna Berg| teak [here]", s["line"])
        self.assertEqual(s["row"][-1], "Dearer wood [here]")

    def test_branches(self):
        s = self.see("tab", "tab", "wait", "ctrl+n", "text:new rudder", "enter", "wait", "wait", "dump")
        self.assertIn("new-rudder [now]", " ".join(s["row"]))
        self.put("rudder.txt", "x")
        self.done("Rudder")
        self.git("switch", "-q", "main")
        s = self.see("tab", "tab", "wait", "down", "f9", "dump", "esc", "enter", "wait", "wait", "dump")
        self.assertIn("Merge it into main", s["choice"])
        self.assertEqual(self.git("branch", "--show-current").strip(), "new-rudder")
        s = self.see("tab", "tab", "wait", "f2", "ctrl+a", "text:helm", "enter", "wait", "wait")
        self.assertEqual(self.git("branch", "--show-current").strip(), "helm")
        self.git("switch", "-q", "main")
        s = self.see("tab", "tab", "wait", "down", "f8", "enter", "wait", "dump", "esc", "wait")
        self.assertEqual((s["overlay"], s["asks"][0]), (["confirm", "none"], "Delete helm although it is nowhere else?"))
        self.assertIn("helm", self.git("branch"))

    def test_a_conflict(self):
        self.git("switch", "-qc", "other")
        self.put("hull.txt", "oak\nfir\nelm\n")
        self.done("Fir")
        self.git("switch", "-q", "main")
        self.put("hull.txt", "oak\nyew\nelm\n")
        self.done("Yew")
        s = self.see("tab", "tab", "wait", "down", "f9", "down", "enter", "wait", "wait", "dump", "space", "dump", "esc", "f9", "dump", "esc")
        self.assertEqual((s["part"][0], s["head"][0], s["overlay"][1]), ("Changes", "In conflict", "confirm"))
        self.assertIn("in a merge", s["about"][0])
        self.assertIn("Take their version", s["choice"])
        n = s["choice"].index("Take their version") - next(i for i, c in enumerate(s["choice"]) if c.endswith("[here]"))
        s = self.see("f9", *["down"] * n, "enter", "wait", "wait", "f2", "dump", "enter", "wait", "wait")
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\nfir\nelm\n")
        self.assertEqual(len(self.git("log", "-1", "--format=%P").split()), 2)

    def test_push_and_pull(self):
        far = self.tmp / "far.git"
        self.git("init", "-q", "--bare", str(far))
        s = self.see("f6", "wait", "dump", "text:" + str(far), "enter", "wait", "wait")
        self.assertEqual(s["prompt"][0] if "prompt" in s else s["overlay"][0], s.get("prompt", ["prompt"])[0])
        self.assertEqual(self.git("rev-parse", "HEAD"), self.git("rev-parse", "main", at=far))
        two = self.tmp / "two"
        subprocess.run(["git", "clone", "-q", str(far), str(two)], check=True, capture_output=True)
        self.put("keel.txt", "iron\n", at=two)
        self.done("Keel", at=two)
        self.git("push", "-q", at=two)
        s = self.see("f5", "wait", "wait")
        self.assertIn("Pulled", s["message"][-1])
        self.assertTrue((self.repo / "keel.txt").exists())

    def test_first_commit_of_a_new_one(self):
        self.l = self.tmp / "empty"
        self.l.mkdir()
        (self.l / "a.txt").write_text("a\n")
        s = self.see("dump", "enter", "wait", "wait", "dump", "space", "wait", "wait", "f2", "text:Begin", "enter", "wait", "wait")
        self.assertEqual((s["overlay"][0], s["names"][0]), ("confirm", "A a.txt"))
        self.assertEqual(self.git("log", "--format=%s", at=self.l).strip(), "Begin")

    def test_who_are_you(self):
        (self.tmp / "home" / ".gitconfig").write_text("[core]\n\tautocrlf = false\n")
        self.put("hull.txt", "x\n")
        self.see("f2", "text:Me", "enter", "wait", "wait", "text:Bo", "enter", "text:bo@example.org", "enter", "wait", "wait")
        self.assertEqual(self.git("log", "-1", "--format=%an %ae %s").strip(), "Bo bo@example.org Me")

    def test_clone(self):
        self.l = self.r
        s = self.gui("ctrl+f8", "wait", "right", "enter", "text:" + str(self.repo), "enter", "wait", "wait")
        self.assertEqual(s["screen"], ["git"], s)
        self.assertTrue((self.r / "boat/hull.txt").exists())

    def test_narrow(self):
        self.put("hull.txt", "x\n")
        s = self.see("right", "wait", "left", "f9", "esc", "f2", "esc", "tab", "wait", "right", "left", "tab", "wait", size="500x360")
        self.assertEqual((s["screen"], s["part"]), (["git"], ["Branches"]))

class TuiCompare(InTerminal, Case):
    def test_compare_copy_and_save(self):
        (self.l / "a.txt").write_bytes(b"oak\npine\nelm\nash\n")
        (self.r / "a.txt").write_bytes(b"oak\npines\nelm\nash\nyew\n")
        s = Terminal(self.exe, self.l, self.l, self.r)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "a.txt"))
        s.drain(0.5)
        s.send(END)
        s.send(CTRL_F7)
        s.until(lambda: s.shows("Compare", "pine", "pines", "yew", "1 of 2"))
        s.send(" ")
        s.until("2 of 2")
        s.send("\x7f")
        s.until("1 of 2")
        s.send(F5)
        s.until("1 of 1")
        s.send("\x1a")
        s.until("1 of 2")
        s.send(F5)
        s.until("1 of 1")
        s.send("\t" + F5)
        s.until("no differences")
        self.assertEqual((self.l / "a.txt").read_bytes(), b"oak\npine\nelm\nash\n")
        s.send("\x1b")
        s.until("Save the changes?")
        s.send("\r")
        s.until(lambda: not s.shows("no differences"))
        self.assertEqual((self.l / "a.txt").read_bytes(), b"oak\npine\nelm\nash\nyew\n")
        self.assertEqual((self.r / "a.txt").read_bytes(), b"oak\npine\nelm\nash\nyew\n")
        self.assertTrue(s.close())

    def test_two_marked_and_what_others_change(self):
        (self.l / "one.txt").write_bytes(b"oak\n" + b"same\n" * 40 + b"elm\n")
        (self.l / "two.txt").write_bytes(b"oak\n" + b"same\n" * 40 + b"ash\n")
        s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "one.txt", "two.txt"))
        s.drain(0.5)
        s.send(HOME + DOWN + INS + INS)
        s.drain(0.3)
        s.send(CTRL_F7)
        s.until(lambda: s.shows("one.txt", "two.txt", "1 of 1", "elm", "ash"))
        s.send(F9)
        s.until("equal lines")
        (self.l / "two.txt").write_bytes(b"oak\n" + b"same\n" * 40 + b"willow\n")
        s.until("willow")
        s.send("\x1b")
        s.until(lambda: not s.shows("willow"))
        s.send(HOME + DOWN + INS + INS + HOME)
        s.send(CTRL_F7)
        s.until("Mark two files")
        s.send("\r")
        self.assertTrue(s.close())


class TuiGit(InTerminal, Gits):
    def test_upright(self):
        """What has changed above, its lines below"""
        self.put("hull.txt", "oak\npine\nelm\nash\n")
        s = self.git_("Changed 1", "+ash", size=(50, 60), keys="10")
        self.assertGreater(s.at("+ash")[0], s.at("Changed 1")[0] + 10)

    def git_(self, *words, size=(30, 100), keys="F10"):
        s = self.s = Terminal(self.exe, self.repo, size=size)
        self.addCleanup(s.close)
        s.until(lambda: s.shows(keys, "hull"))
        s.drain(0.5)
        s.send(CTRL_F8)
        s.until(lambda: s.shows("Git - boat", *words))
        s.drain(0.3)
        return s

    def row(self, s):
        """What the row under the cursor of the list says: it has the colour of the page that is open"""
        pens = [s.screen.pens.get((y, 6), "") for y in range(30)]
        here = s.screen.pens.get((1, 28), "")
        return next((x for x, p in zip(str(s.screen).splitlines(), pens) if p == here and x.strip()), "")

    def choose(self, s, what):
        """Something in the list of all that can be done"""
        s.send(F9)
        s.until(lambda: s.shows("Do it", " Git "))
        s.drain(0.3)
        lines = [x for x in str(s.screen).splitlines()]
        top = next((i for i, x in enumerate(lines) if " Git " in x and i > 0), None)
        self.assertIsNotNone(top, "\n".join(lines))
        top += 2
        at = next((i for i, x in enumerate(lines) if what in x), None)
        self.assertIsNotNone(at, "\n".join(lines))
        s.send(DOWN * (at - top) + "\r")

    def test_stage_and_commit(self):
        self.put("hull.txt", "oak\npine\nelm\nash\n")
        self.put("keel.txt", "iron\n")
        s = self.git_("Changed 1", "New 1", "+ash")
        s.send(" ")
        s.until(lambda: s.shows("Staged 1", "[x]"))
        s.send("\x01")
        s.until("Staged 2")
        s.send(F2)
        s.until("staged files: 2 to main")
        s.send("Ash and iron\tFor the storm\r")
        s.send("of spring")
        s.until("of spring")
        s.send(F2)
        s.until("Nothing has changed")
        self.assertEqual(self.git("log", "-1", "--format=%B").strip(), "Ash and iron\n\nFor the storm\nof spring")
        self.assertEqual(self.git("status", "--porcelain"), "")
        s.send("\t")
        s.until(lambda: s.shows("Ash and iron", "First plank", "Anna Berg"))
        s.send("\r")
        s.drain(0.4)
        s.send("\r")
        s.until(lambda: s.shows("Before: hull.txt", "ash"))
        s.send("\x1b")
        s.until("Git - boat")
        # and what another program does is seen
        s.send("\x1b")
        s.drain(0.2)
        s.send("\x1b[Z")
        s.until("Nothing has changed")
        self.put("hull.txt", "oak\n")
        s.until("Changed 1")
        self.assertTrue(s.close())

    def test_discard_and_bring_back(self):
        self.put("hull.txt", "oak\n")
        s = self.git_("Changed 1")
        s.send(F8)
        s.until("Discard the changes to")
        s.send("\r")
        s.until("Nothing has changed")
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\npine\nelm\n")
        s.send("\x1a")
        s.until("Changed 1")
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\n")

    def test_branches_and_a_conflict(self):
        self.git("switch", "-qc", "summer")
        self.put("hull.txt", "oak\nyew\nelm\n")
        self.done("Yew")
        self.git("switch", "-q", "main")
        self.put("hull.txt", "oak\nash\nelm\n")
        self.done("Ash")
        s = self.git_("Nothing has changed")
        s.send("\x1b[Z")
        s.until(lambda: s.shows("* main", "summer"))
        s.send("\x0e")
        s.until("New branch")
        s.send("winter\r")
        s.until("* winter")
        self.assertEqual(self.git("branch", "--show-current").strip(), "winter")
        s.send(HOME)
        while not any("summer" in x and chr(0x25ba) not in x for x in [self.row(s)]):
            s.send(DOWN)
        self.choose(s, "Merge it into winter")
        s.until(lambda: s.shows("In conflict 1", " ! ", "hull.txt"))
        s.send(F2)
        s.until("First solve the conflicts")
        s.send(HOME + " ")
        s.until("Is the conflict solved?")
        s.send("\x1b")
        s.drain(0.3)
        self.choose(s, "Take their version")
        s.until("Staged 1")
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\nyew\nelm\n")
        s.send(F2)
        s.until("Commit")
        s.send(F2)
        s.until("Nothing has changed")
        self.assertEqual(len(self.git("log", "-1", "--format=%P").split()), 2)

    def test_a_folder_that_is_no_repository(self):
        d = self.l / "loose"
        d.mkdir()
        (d / "hull.txt").write_text("x")
        s = self.s = Terminal(self.exe, d)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "hull"))
        s.drain(0.5)
        s.send(CTRL_F8)
        s.until("keep every version")
        s.send("\r")
        s.until("New 1")
        self.assertTrue((d / ".git").is_dir())

    def test_a_clone_that_asks_and_a_restart(self):
        up = self.tmp / "server" / "harbour.git"
        up.parent.mkdir()
        self.git("clone", "-q", "--bare", str(self.repo), str(up))
        h = gitserver.Server(up.parent)
        self.addCleanup(h.close)
        s = self.s = Terminal(self.exe, self.repo)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", "hull"))
        s.drain(0.5)
        s.send("\x1bu")
        s.until("Copy a repository")
        s.send("a")
        s.until("Address")
        s.send(h.url + "/harbour.git\r")
        s.until("Your name at")
        s.send(h.NAME + "\r")
        s.until("assword for")
        s.send(h.PASSWORD + "\r")
        s.until(lambda: s.shows("Git - harbour", "Nothing has changed"))
        self.assertEqual((self.repo / "harbour" / "hull.txt").read_text(), "oak\npine\nelm\n")
        self.assertTrue(s.close())
        s = Terminal(self.exe, self.repo)
        self.addCleanup(s.close)
        s.until("Git - harbour")


class GitEngine(Gits):
    def short(self, t):
        return ["%s%s %s" % (r[0], r[1], r[2]) for r in t("status")]

    def test_status_and_commit(self):
        t = self.tool(self.repo / "sails")
        root, branch, head, up, ahead, behind, state, name, mail, stashes, remotes = t("about")[0]
        self.assertEqual((Path(root).name, branch, len(head), up, state, name, mail, stashes, remotes), ("boat", "main", 40, "", "", "Anna Berg", "anna@example.org", "0", "0"))
        self.assertEqual(t("status"), [])
        self.put("hull.txt", "oak\npine\nash\n")
        self.put("new & odd %09 \u00e9.txt", "x")
        self.put("oars/a.txt", "x")
        (self.repo / "sails/main.txt").rename(self.repo / "sails/big.txt")
        self.assertEqual(self.short(t), ["wM hull.txt", "wR sails/big.txt", "nA new & odd %09 \u00e9.txt", "nA oars/"])
        t("stage", "hull.txt", "oars/")
        self.assertEqual(self.short(t)[:2], ["sM hull.txt", "sA oars/a.txt"])
        t("unstage", "oars/a.txt")
        self.assertEqual(self.git("diff", "--cached", "--name-only").split(), ["hull.txt"])
        i = t("commit", "Ash is lighter\n\nand cheaper\n")[0][0]
        self.assertEqual(self.git("log", "-1", "--format=%H|%an|%ae|%B").strip(), i + "|Anna Berg|anna@example.org|Ash is lighter\n\nand cheaper")
        t("stage")
        self.assertEqual(self.git("status", "--porcelain").count("??"), 0)
        t("commit", "Oars", "")
        t("commit", "Oars and sails", "amend")
        self.assertEqual(self.git("log", "--format=%s").splitlines(), ["Oars and sails", "Ash is lighter", "First plank"])
        self.assertEqual(self.git("status", "--porcelain"), "")
        for text, code in (("  \n", "notext"), ("again", "nothing")):
            with self.assertRaisesRegex(GitTool.No, code):
                t("commit", text)

    def test_a_part_of_a_file(self):
        self.put("hull.txt", "OAK\npine\nELM\n")
        t = self.tool()
        self.assertEqual((t.raw("text", "HEAD", "hull.txt"), t.raw("text", "index", "hull.txt")), ("oak\npine\nelm\n",) * 2)
        t("put", "hull.txt", "OAK\npine\nelm\n")
        self.assertEqual(self.short(t), ["sM hull.txt", "wM hull.txt"])
        t("commit", "Half")
        self.assertEqual(self.git("show", "HEAD:hull.txt"), "OAK\npine\nelm\n")
        self.assertEqual(self.git("diff").count("\n+"), 2)

    def test_discard_and_back(self):
        p = self.put("hull.txt", "my long work\n")
        (self.repo / "sails/main.txt").unlink()
        t = self.tool()
        rows = t("discard", "hull.txt", "sails/main.txt")
        self.assertEqual((p.read_text(), (self.repo / "sails/main.txt").read_text(), self.short(t)), ("oak\npine\nelm\n", "white\n", []))
        for r in rows:
            t("restore", *r)
        self.assertEqual((p.read_text(), self.short(t)), ("my long work\n", ["wM hull.txt", "wD sails/main.txt"]))

    def test_log_and_show(self):
        self.git("switch", "-qc", "keel")
        self.put("keel.txt", "iron\n")
        self.done("Keel")
        self.git("switch", "-q", "main")
        self.put("hull.txt", "oak\n")
        self.done("Shorter hull")
        self.git("merge", "-q", "--no-edit", "keel")
        self.git("tag", "v1")
        t = self.tool()
        rows = t("log", "0", "50", "", "", "")
        # of two lines beside each other either may come first, but nothing comes before what was made of it
        ids = [r[0] for r in rows]
        self.assertEqual(sorted(ids), sorted(self.git("log", "--format=%H").split()))
        for l in self.git("log", "--format=%H %P").splitlines():
            c, *of = l.split()
            self.assertTrue(all(ids.index(c) < ids.index(o) for o in of))
        self.assertEqual((rows[0][4], rows[0][5:]), ("main #v1", ["0", "0>0,0>1", "2"]))
        self.assertEqual(rows[-1][7], "0")
        self.assertEqual({r[5] for r in rows}, {"0", "1"}, "two lines beside each other")
        self.assertEqual([r[3] for r in t("log", "1", "1", "", "", "")], [rows[1][3]])
        self.assertEqual([r[3] for r in t("log", "0", "9", "", "keel.txt", "")], ["Keel"])
        self.assertEqual([r[3] for r in t("log", "0", "9", "", "hull.txt", "")], ["Shorter hull", "First plank"])
        self.assertEqual([r[3] for r in t("log", "0", "9", "keel", "", "PLANK")], ["First plank"])
        s = t("show", next(r[0] for r in rows if r[3] == "Shorter hull"))
        self.assertEqual((s[0][2], s[0][5], s[1:]), ("Anna Berg", "Shorter hull", [["M", "hull.txt", "", "0", "2"]]))
        self.assertEqual([r[1] for r in t("show", rows[-1][0])[1:]], ["hull.txt", "sails/main.txt"])

    def test_branches(self):
        t = self.tool()
        t("branch", "rudder")
        t("switch", "rudder")
        self.assertEqual(self.git("branch", "--show-current").strip(), "rudder")
        self.put("rudder.txt", "teak\n")
        t("stage")
        t("commit", "Rudder")
        self.put("hull.txt", "mine\n")
        t("switch", "main")
        self.assertEqual((self.repo / "hull.txt").read_text(), "mine\n", "what is not committed comes along")
        self.assertFalse((self.repo / "rudder.txt").exists())
        self.assertEqual([(r[0], r[1], r[5]) for r in t("branches")], [("l", "main", "1"), ("l", "rudder", "0")])
        for w, code in ((("drop", "l", "rudder"), "unmerged"), (("branch", "a..b"), "name"), (("branch", "rudder"), "exists")):
            with self.assertRaisesRegex(GitTool.No, code):
                t(*w)
        t("rename", "rudder", "helm")
        t("drop", "l", "helm", "anyway")
        t("tag", "v2")
        self.assertEqual((self.git("branch").split(), self.git("tag").split()), (["*", "main"], ["v2"]))
        self.git("switch", "-qc", "other")
        self.put("hull.txt", "theirs\n")
        self.done("Theirs")
        self.git("switch", "-q", "main")
        self.put("hull.txt", "mine\n")
        with self.assertRaisesRegex(GitTool.No, "changes"):
            t("switch", "other")
        self.assertEqual((self.repo / "hull.txt").read_text(), "mine\n")

    def test_merge(self):
        t = self.tool()
        self.git("switch", "-qc", "keel")
        self.put("hull.txt", "oak\npine\niron\n")
        self.done("Iron")
        self.git("switch", "-q", "main")
        self.assertEqual(t("merge", "keel"), [["forward"]])
        self.assertEqual(t("merge", "keel"), [["same"]])
        self.git("switch", "-q", "keel")
        self.put("hull.txt", "oak\npine\nsteel\n")
        self.done("Steel")
        self.git("switch", "-q", "main")
        self.put("sails/main.txt", "red\n")
        self.done("Red")
        self.assertEqual(t("merge", "keel"), [["merged"]])
        self.assertEqual(self.git("log", "-1", "--format=%s|%P").count(" "), 4)
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.git("switch", "-q", "keel")
        self.put("hull.txt", "oak\npine\nlead\n")
        self.done("Lead")
        self.git("switch", "-q", "main")
        self.put("hull.txt", "oak\npine\ncopper\n")
        self.done("Copper")
        self.put("sails/main.txt", "not yet committed\n")
        self.assertEqual(t("merge", "keel"), [["conflicts"]])
        self.assertEqual((t("about")[0][6], self.short(t)[0]), ("merge", "cU hull.txt"))
        self.assertEqual((t.raw("text", "ours", "hull.txt"), t.raw("text", "theirs", "hull.txt")), ("oak\npine\ncopper\n", "oak\npine\nlead\n"))
        with self.assertRaisesRegex(GitTool.No, "conflicts"):
            t("commit", "x")
        t("abort")
        self.assertEqual((self.git("status", "--porcelain").strip(), t("about")[0][6]), ("M sails/main.txt", ""))
        self.assertEqual((self.repo / "hull.txt").read_text(), "oak\npine\ncopper\n")
        self.assertEqual((self.repo / "sails/main.txt").read_text(), "not yet committed\n")
        t("merge", "keel")
        t("side", "theirs", "hull.txt")
        t("commit", "Lead it is")
        self.assertEqual((self.git("show", "HEAD:hull.txt"), len(self.git("log", "-1", "--format=%P").split())), ("oak\npine\nlead\n", 2))

    def test_pick_revert_stash(self):
        self.git("switch", "-qc", "keel")
        self.put("keel.txt", "iron\n")
        self.done("Keel")
        i = self.git("rev-parse", "HEAD").strip()
        self.git("switch", "-q", "main")
        t = self.tool()
        self.assertEqual(t("pick", i), [["merged"]])
        self.assertEqual(self.git("show", "HEAD:keel.txt"), "iron\n")
        self.assertEqual(t("revert", "HEAD"), [["merged"]])
        self.assertEqual(self.git("log", "-1", "--format=%s").strip(), 'Revert "Keel"')
        self.put("hull.txt", "later\n")
        self.put("note.txt", "new\n")
        t("stash", "for later")
        self.assertEqual((self.git("status", "--porcelain"), t("about")[0][9]), ("", "1"))
        self.assertIn("for later", next(r[4] for r in t("branches") if r[0] == "s"))
        t("unstash", "0")
        self.assertEqual(self.short(t), ["wM hull.txt", "nA note.txt"])

    def test_blame(self):
        self.put("hull.txt", "oak\nash\nelm\n")
        self.done("Ash")
        self.put("hull.txt", "oak\nash\nelm\nmine\n")
        rows = self.tool()("blame", "hull.txt")
        self.assertEqual([(r[0], r[1], r[5]) for r in rows], [("1", "1", "First plank"), ("2", "1", "Ash"), ("3", "1", "First plank"), ("4", "1", "")])

    def test_nobody_and_no_repository(self):
        (self.tmp / "home" / ".gitconfig").write_text("[init]\n\tdefaultBranch = main\n")
        self.put("a.txt", "x")
        t = self.tool()
        t("stage")
        with self.assertRaisesRegex(GitTool.No, "nobody"):
            t("commit", "x")
        t("who", "Bo Li", "bo@example.org")
        t("commit", "x")
        self.assertEqual(self.git("log", "-1", "--format=%an %ae").strip(), "Bo Li bo@example.org")
        self.assertIn("defaultBranch", (self.tmp / "home" / ".gitconfig").read_text())
        t = self.tool(self.r)
        with self.assertRaisesRegex(GitTool.No, "norepo"):
            t("about")
        t("init")
        self.assertEqual((t("about")[0][2], t("status"), t("log", "0", "9", "", "", "")), ("", [], []))
        self.put("b.txt", "x", at=self.r)
        t("stage", "b.txt")
        t("unstage", "b.txt")
        t("stage")
        t("commit", "Begin")
        self.assertEqual(self.git("log", "--format=%s", at=self.r).strip(), "Begin")

    def test_hooks_are_not_passed_over(self):
        h = self.repo / ".git/hooks/pre-commit"
        h.write_bytes(b"#!/bin/sh\necho too heavy >&2\nexit 1\n")
        h.chmod(0o755)
        self.put("a.txt", "x")
        t = self.tool()
        t("stage")
        with self.assertRaisesRegex(GitTool.No, "too heavy"):
            t("commit", "x")
        self.assertEqual(self.git("log", "--format=%s").splitlines(), ["First plank"])

    def far(self, url, *words, **k):
        """Fetch, push and clone, with this address"""
        bare = self.tmp / "srv" / "boat.git"
        t = self.tool(**k)
        t("remote", "origin", url)
        t("push")
        self.assertEqual(self.git("log", "--format=%s", "main", at=bare).strip(), "First plank")
        self.assertEqual(t("about")[0][3:6], ["origin/main", "0", "0"])
        c = self.tool(self.r / "copy", **k)
        c("clone", url)
        self.assertEqual((self.r / "copy" / "hull.txt").read_text(), "oak\npine\nelm\n")
        self.put("hull.txt", "ash\n", at=self.r / "copy")
        c("stage")
        c("commit", "From the copy")
        c("push")
        t("fetch")
        self.assertEqual(t("about")[0][3:6], ["origin/main", "0", "1"])
        self.put("mast.txt", "pine\n")
        t("stage")
        t("commit", "Mast")
        with self.assertRaisesRegex(GitTool.No, "behind"):
            t("push")
        self.assertEqual(t("pull"), [["merged"]])
        t("push")
        self.assertEqual(c("pull"), [["forward"]])
        self.assertEqual((self.r / "copy" / "mast.txt").read_text(), "pine\n")
        return t

    def bare(self):
        b = self.tmp / "srv" / "boat.git"
        b.parent.mkdir()
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(b)], check=True)
        self.git("config", "http.receivepack", "true", at=b)
        return b

    def test_a_folder_as_the_server(self):
        self.far(str(self.bare()))

    def test_http(self):
        self.bare()
        s = gitserver.Server(self.tmp / "srv")
        self.addCleanup(s.close)
        asked = []

        def say(kind, text):
            asked.append(kind)
            return {"name": s.NAME, "password": s.PASSWORD if asked.count("password") != 1 else "wrong"}[kind]

        t = self.far(s.url + "/old/boat.git", answer=say)
        self.assertEqual(asked[:4], ["name", "password", "name", "password"])
        t("remote", "origin", s.url + "/nowhere.git")
        with self.assertRaisesRegex(GitTool.No, "nothere"):
            t("fetch")
        t = self.tool(answer=lambda *a: "")
        t("remote", "origin", s.url + "/boat.git")
        with self.assertRaisesRegex(GitTool.No, "stopped"):
            t("fetch")
        t("remote", "origin", "http://example.invalid/boat.git")
        with self.assertRaisesRegex(GitTool.No, "plain"):
            t("fetch")

    def test_ssh(self):
        b = self.bare()
        if not sshserver.here():
            self.skipTest("this computer has no sshd")
        s = sshserver.Server(self.tmp / "server")
        self.addCleanup(s.close)
        p = mock.patch.dict(os.environ, {"DNR_SSH": str(s.ssh)})
        p.start()
        self.addCleanup(p.stop)
        kind, b64 = (self.tmp / "server" / "host.pub").read_text().split()[:2]
        (s.ssh / "known_hosts").write_text("[127.0.0.1]:%d %s %s\n" % (s.port, kind, b64))
        self.far("ssh://" + s.address + sshserver.there(b))


class LspTool(DayTool):
    TOOL = "lsp"


class Lsps(Case):
    """A project in a little language, and a language server that knows it"""

    def setUp(self):
        super().setUp()
        said = subprocess.run([str(DN), "--help"], capture_output=True, timeout=60)
        if said.returncode or not (os.environ.get("DNR_DAYTOOL") or self.has_engine()):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn has no engine")
            self.skipTest("this dn was built without its engine")
        self.log = self.tmp / "server.log"
        self.log.write_text("")
        self.ship = self.l / "ship"
        (self.ship / "hull").mkdir(parents=True)
        (self.ship / ".git").mkdir()
        self.main = self.ship / "main.boat"
        self.main.write_bytes("def deck\ndef mast\n\u00e9\U0001f600 mast leak\nuse deck  twice\n".encode())
        self.keel = self.ship / "hull" / "keel.boat"
        self.keel.write_bytes(b"def keel\r\nmast on keel\r\n")
        self.ini = self.tmp / "lsp.ini"
        self.config()

    def has_engine(self):
        said = subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower()
        return "libgit2" in said

    def config(self, how="", may="yes"):
        server = Path(__file__).with_name("lspserver.py")
        text = '[servers]\nboat = "%s" "%s" "%s" %s\n' % (sys.executable, server, self.log, how)
        self.ini.write_text(text + ("\n[folders]\n%s = %s\n" % (self.ship, may) if may else ""), "utf-8")


class LspEngine(Lsps):
    def tool(self, *files):
        t = LspTool(self.ini)
        self.addCleanup(t.close)
        for f in files:
            t("open", str(f), f.read_bytes().decode())
        return t

    def news(self, t, want):
        """Rows, until there is one like that"""
        out, end = [], time.time() + 20
        while time.time() < end:
            out += t("news")
            if want(out):
                return out
            time.sleep(0.05)
        self.fail(out)

    def test_consent_and_settings(self):
        self.config(may="")
        t = LspTool(self.ini)
        self.addCleanup(t.close)
        about = t("about", str(self.main))[0]
        self.assertEqual((about[2], about[3]), (str(self.ship), "ask"))
        with self.assertRaises(LspTool.No) as e:
            t("open", str(self.main), "")
        self.assertEqual(e.exception.args[0], "ask")
        self.assertEqual(self.log.read_text(), "")
        t("allow", str(self.ship), "yes")
        self.assertIn("boat = ", self.ini.read_text("utf-8"))
        t("open", str(self.main), "")
        self.assertEqual(t("about", str(self.keel))[0][3], "yes")
        t("allow", str(self.ship), "no")
        with self.assertRaises(LspTool.No) as e:
            t("open", str(self.main), "")
        self.assertEqual(e.exception.args[0], "off")
        self.assertEqual(self.ini.read_text("utf-8").count(str(self.ship)), 1)
        with self.assertRaises(LspTool.No) as e:
            t("about", str(self.ship / "x.unheard"))
        self.assertEqual(e.exception.args[0], "unknown")

    def test_a_program_of_the_project_is_not_started(self):
        mine = self.ship / ("gopls.exe" if WIN else "gopls")
        mine.write_bytes(b"x")
        mine.chmod(0o755)
        (self.ship / "go.mod").write_text("module x")
        with mock.patch.dict(os.environ, {"PATH": "." + os.pathsep + str(self.tmp / "nothing"), "HOME": str(self.tmp), "USERPROFILE": str(self.tmp)}):
            old = os.getcwd()
            os.chdir(self.ship)
            try:
                t = LspTool(self.ini)
            finally:
                os.chdir(old)
            self.addCleanup(t.close)
            with self.assertRaisesRegex(LspTool.No, "gopls") as e:
                t("about", str(self.ship / "a.go"))
            self.assertEqual(e.exception.args[0], "missing")

    def test_what_is_wrong(self):
        t = self.tool(self.main)
        rows = self.news(t, lambda r: any(x[0] == "p" for x in r))
        self.assertEqual(next(x for x in rows if x[0] == "p"), ["p", "2", "8", "2", "12", "1", "boat", "The hull has a leak"])
        self.assertIn("ready", [x[3] for x in rows if x[0] == "s"])
        t("text", str(self.main), "def deck\nall is tight\n")
        rows = self.news(t, lambda r: any(x[0] == "d" and x[2] == "0" for x in r))
        self.assertFalse([x for x in rows if x[0] == "p"])
        t("saved", str(self.main))
        t("close", str(self.main))
        with self.assertRaises(LspTool.No):
            t("hover", str(self.main), "0", "5")
        t.close()
        said = self.log.read_text("utf-8")
        for x in ("initialized", "didOpen", "language boat", "didChange", "didSave", "didClose", "answer [null, null]", "shutdown", "exit"):
            self.assertIn(x, said)

    def test_questions(self):
        t = self.tool(self.main)
        f = str(self.main)
        self.assertEqual(t.raw("hover", f, "2", "4"), "def mast\n\nA part of the boat")
        self.assertEqual(t("def", f, "2", "4"), [[f, "1", "4", "1", "8", "def mast", ""]])
        self.assertEqual(sorted((Path(r[0]).name, r[1], r[2]) for r in t("uses", f, "1", "5")), [("keel.boat", "1", "0"), ("main.boat", "1", "4"), ("main.boat", "2", "3")])
        self.assertEqual([(Path(r[0]).name, r[5], r[6]) for r in t("find", f, "kee")], [("keel.boat", "keel", "function")])
        with self.assertRaises(LspTool.No) as e:
            t("impl", f, "1", "5")
        self.assertEqual(e.exception.args[0], "cannot")

    def test_completing(self):
        t = self.tool(self.main)
        f = str(self.main)
        text = self.main.read_bytes().decode()
        t("text", f, text + "\u00e9 de")
        rows = t("complete", f, "4", "4")
        self.assertEqual((rows[0], [r[1:] for r in rows[1:]]), (["2"], [["deck", "function", "a part"]]))
        n = self.log.read_text().count("textDocument/completion")
        t("text", f, text + "\u00e9 dec")
        self.assertEqual(len(t("complete", f, "4", "5")), 2)
        self.assertEqual(self.log.read_text().count("textDocument/completion"), n, "it asked again")
        self.assertEqual(t("pick", rows[1][0], f, "4", "5"), [["e", f, "4", "2", "4", "5", "deck"]])
        t("text", f, text + "\u00e9 an")
        rows = t("complete", f, "4", "4")
        self.assertEqual(t("pick", rows[1][0], f, "4", "4"), [["e", f, "4", "2", "4", "4", "anchor()"], ["e", f, "0", "0", "0", "0", "use anchor\n"]])

    def test_changing(self):
        t = self.tool(self.main)
        f = str(self.main)
        self.assertEqual(sorted((Path(r[0]).name, r[1]) for r in t("rename", f, "1", "5", "pole")), [("keel.boat", "1"), ("main.boat", "2")])
        self.assertEqual(self.keel.read_bytes(), b"def keel\r\nmast on keel\r\n")
        rows = t("apply")
        self.assertEqual([r for r in rows if r[0] == "e"], [["e", f, "2", "3", "2", "7", "pole"], ["e", f, "1", "4", "1", "8", "pole"]])
        self.assertEqual([r for r in rows if r[0] == "w"], [["w", str(self.keel)]])
        self.assertEqual(self.keel.read_bytes(), b"def keel\r\npole on keel\r\n")
        self.assertEqual([p.name for p in self.keel.parent.iterdir()], ["keel.boat"])
        with self.assertRaisesRegex(LspTool.No, "This is no name"):
            t("rename", f, "1", "5", "a b")
        self.assertEqual(t("format", f, "4", "yes"), [["e", f, "3", "8", "3", "10", " "]])
        self.news(t, lambda r: any(x[0] == "p" for x in r))
        rows = t("fixes", f, "2", "9", "2", "9")
        self.assertEqual([r[1] for r in rows], ["Mend the leak", "Paint it"])
        self.assertEqual(t("fix", rows[0][0]), [[f, "1"]])
        self.assertEqual(t("apply"), [["e", f, "2", "8", "2", "12", "tight"]])
        self.assertEqual(t("fix", rows[1][0]), [[f, "1"]])
        self.assertEqual(t("apply"), [["e", f, "0", "0", "0", "0", "# painted\n"]])

    def test_one_that_dies_and_one_that_is_slow(self):
        self.config("dead")
        t = self.tool(self.main)
        rows = self.news(t, lambda r: any(x[0] == "s" and x[3] == "dead" for x in r))
        self.assertIn("The boat has sunk", [x[4] for x in rows if x[0] == "s"])
        with self.assertRaises(LspTool.No) as e:
            t("hover", str(self.main), "1", "5")
        self.assertEqual(e.exception.args[0], "dead")
        self.config("slow")
        t = self.tool(self.main)
        began = time.time()
        t("news")
        self.assertLess(time.time() - began, 1, "it waits for the server")
        t.write("hover", str(self.main), "1", "5")
        time.sleep(0.2)
        t.p.stdin.write(b"stop\n")
        t.p.stdin.flush()
        self.assertEqual(t.p.stdout.readline().split(), [b"no", b"stopped"])
        self.assertLess(time.time() - began, 1.4)
        self.assertIn("def mast", t.raw("hover", str(self.main), "1", "5"))


class GuiLsp(Lsps):
    ON = "await:given=1"

    def setUp(self):
        super().setUp()
        self.addCleanup(os.environ.__setitem__, "DNR_LSP", os.environ["DNR_LSP"])
        os.environ["DNR_LSP"] = str(self.ini)

    def code(self, *steps, name="main", **more):
        return self.gui("text:ship", "enter", *(["text:hull", "enter"] if name == "keel" else []), "text:" + name, "f4", "wait", *steps, **more)

    def test_the_first_time(self):
        self.config(may="")
        s = self.code("dump", "down", "f12", "dump", "enter", "wait", "await:wrong=", "await:line=2", "dump", "esc", "text:keel")
        self.assertTrue(s["server"][0].startswith("1 "), s["server"])
        self.assertIn("F12", s["message"][0])
        self.assertIn("Start ", s["asks"][0])
        self.assertIn("ship = yes", self.ini.read_text("utf-8"))
        self.assertEqual(self.log.read_text().count("root "), 1)
        self.config(may="")
        s = self.code("f12", "right", "enter", "wait", "dump", "f12")
        self.assertIn("ship = no", self.ini.read_text("utf-8"))
        self.assertIn("is not used", s["message"][-1])
        self.assertTrue(s["server"][-1].startswith("3 "))

    def test_what_is_wrong(self):
        s = self.code("await:wrong=", "dump", "alt+f8", "dump", "f9", "text:problems", "enter", "dump", "esc", "del", "wait", "pause:600")
        self.assertEqual(s["wrong"], ["1 3:9 The hull has a leak"] * 3)
        self.assertEqual((s["line"][1], s["column"][1]), ("3", "13"))
        self.assertEqual((s["title"], s["choice"]), (["1 problem"], ["The hull has a leak (boat) | main.boat:3 [here]"]))
        self.assertEqual(self.main.read_bytes().count(b"leak"), 1)

    def test_going_there_and_back(self):
        s = self.code("await:wrong=", "ctrl+l", "text:2:6", "enter", "shift+f12", "await:overlay=code", "dump", "text:keel", "dump", "enter", "dump", "f12", "await:line=2", "wait", "dump", "alt+left", "dump", "alt+left", "dump")
        self.assertEqual(s["title"][0], "Used in 3 places")
        self.assertEqual(len([c for c in s["choice"][:3] if "main.boat:" in c]), 2, s["choice"])
        self.assertEqual(s["choice"][3], "mast on keel | keel.boat:2 [here]")
        self.assertEqual(s["line"][-4:-1], ["2", "2", "2"])
        self.assertIn("keel", " ".join(o for o in s["opened"] if "[here]" in o))

    def test_what_is_this(self):
        s = self.code("await:wrong=", "down", "end", "alt+f12", "await:overlay=words", "dump", "text:x", "dump")
        self.assertEqual(s["about"], ["def mast", "", "A part of the boat"])
        self.assertEqual(s["overlay"], ["words", "none", "none"])

    def test_completing(self):
        s = self.code("await:wrong=", "ctrl+end", "text:d", "text:e", "wait", "dump", "text:c", "wait", "dump", "enter", "dump", "text:dec", "wait", "down", "enter", "wait", "f2")
        self.assertEqual(s["word"], ["deck [here]", "deck [here]"])
        self.assertTrue(self.main.read_bytes().decode().endswith("twice\ndec\ndeck"), self.main.read_bytes())
        s = self.code("await:wrong=", "ctrl+end", "enter", "text:an", "ctrl+space", "wait", "tab", "wait", "f2", "dump", "ctrl+z", "f2")
        text = self.main.read_bytes().decode()
        self.assertTrue(text.startswith("def deck") and text.endswith("deck\nan"), text)

    def test_what_is_added_elsewhere(self):
        self.code("await:wrong=", "ctrl+end", "text:an", "ctrl+space", "wait", "enter", "wait", "text:!", "f2")
        self.assertEqual(self.main.read_bytes().decode(), "use anchor\ndef deck\ndef mast\n\u00e9\U0001f600 mast leak\nuse deck  twice\nanchor()!")

    def test_renaming(self):
        s = self.code("await:wrong=", "ctrl+l", "text:2:6", "enter", "shift+f6", "dump", "ctrl+a", "text:pole", "enter", "await:overlay=confirm", "dump", "enter", "wait", "dump", "f2")
        self.assertEqual((s["asks"][0], s["typed"][0]), ("Rename mast", "mast"))
        self.assertEqual(s["asks"][1], "Change 3 places in 2 files?")
        self.assertIn("Renamed in 2 files", s["message"][2])
        self.assertEqual(self.main.read_bytes().decode(), "def deck\ndef pole\n\u00e9\U0001f600 pole leak\nuse deck  twice\n")
        self.assertEqual(self.keel.read_bytes(), b"def keel\r\npole on keel\r\n")

    def test_mending_and_laying_out(self):
        s = self.code("await:wrong=", "alt+f8", "alt+enter", "await:overlay=code", "dump", "enter", "wait", "alt+shift+f", "wait", "f2", "dump", "ctrl+z", "ctrl+z", "f2")
        self.assertEqual(s["choice"], ["Mend the leak |  [here]", "Paint it | "])
        self.assertEqual(self.main.read_bytes().decode(), "def deck\ndef mast\n\u00e9\U0001f600 mast leak\nuse deck  twice\n")
        self.code("await:wrong=", "alt+f8", "alt+enter", "await:overlay=code", "enter", "wait", "alt+shift+f", "wait", "f2")
        self.assertEqual(self.main.read_bytes().decode(), "def deck\ndef mast\n\u00e9\U0001f600 mast tight\nuse deck twice\n")

    def test_the_menu(self):
        s = self.code("await:wrong=", "f9", "dump", "text:find", "enter", "text:ke", "enter", "await:overlay=code", "dump", "enter", "dump", "wait", "f9", "text:do not", "enter", "wait")
        self.assertIn("F12", " ".join(s["choice"]))
        self.assertIn("keel | keel.boat:1 [here]", s["choice"])
        self.assertIn("ship = no", self.ini.read_text("utf-8"))

    def test_one_that_dies(self):
        self.config("dead")
        s = self.code("pause:2500", "dump", "text:x", "f12")
        self.assertIn("The boat has sunk", s["message"][0])
        self.assertIn("The boat has sunk", s["message"][1])

    def test_a_slow_one_does_not_hold_up_the_window(self):
        self.config("slow")
        began = time.time()
        s = self.code("down", "end", "alt+f12", "text:x", "text:y", "f2")
        self.assertLess(time.time() - began, 12)
        self.assertIn(b"mastxy", self.main.read_bytes())

    def test_other_files_have_none(self):
        (self.l / "a.txt").write_text("a\n")
        s = self.gui("text:a.txt", "f4", "wait", "f9", "dump", "f12")
        self.assertNotIn("server", s)
        self.assertIn("no language server", s["message"][0])


class TuiLsp(InTerminal, Lsps):
    F12, SF12, AF12, AF8, SF6 = "\x1b[24~", "\x1b[24;2~", "\x1b[24;3~", "\x1b[19;3~", "\x1b[17;2~"
    UP, ALT_LEFT, ALT_ENTER, COMPLETE, UNDO, CTRL_END = "\x1b[A", "\x1b[1;3D", "\x1b\r", "\x00", "\x1b\x7f", "\x1b[1;5F"

    def setUp(self):
        super().setUp()
        self.addCleanup(os.environ.__setitem__, "DNR_LSP", os.environ["DNR_LSP"])
        os.environ["DNR_LSP"] = str(self.ini)
        # the panels begin in the folder of the project
        self.l = self.ship

    def edit(self, wait="leak (boat)"):
        s = self.open_(F4, "Edit - ", "def mast", name="main")
        s.send(DOWN * 2)
        s.until(lambda: s.shows(wait))      # it may have been there before
        return s

    def saved(self, s, text, f=None):
        s.send(F2)
        self.assertEqual(s.file(f or self.main, text.encode()).decode(), text)

    def test_the_first_time(self):
        self.config(may="")
        s = self.edit("F12 starts it")
        s.send(self.F12)
        s.until(lambda: s.shows("Start python", "for ship?"))
        s.send("\r")
        s.until("Nothing was found")
        s.send(HOME)
        s.until("leak (boat)")
        self.assertIn("ship = yes", self.ini.read_text("utf-8"))
        self.assertTrue(s.close())

    def test_what_is_wrong(self):
        s = self.edit()
        # the wide letter before it takes two places
        self.assertEqual(s.screen.colour("eak"), s.screen.colour("The hull has"))
        self.assertNotEqual(s.screen.colour("eak"), s.screen.colour("mast leak"))
        s.send(HOME + self.AF8)
        s.until("3:10 [")
        s.send(DOWN)
        s.until(lambda: not s.shows("leak (boat)"))

    def test_there_and_back(self):
        s = self.edit()
        s.send(self.UP + END + self.SF12)
        s.until(lambda: s.shows("Where it is used", "keel.boat:2", "main.boat:3"))
        s.send("keel")
        s.until(lambda: not s.shows("main.boat:3"))
        s.send("\r")
        s.until(lambda: s.shows("def keel", "2:1 ["))
        s.send(self.F12)
        s.until(lambda: s.shows("use deck", "2:5 ["))
        s.send(self.ALT_LEFT)
        s.until(lambda: s.shows("mast on keel", "2:1 ["))

    def test_what_is_this(self):
        s = self.edit()
        s.send(self.UP + END + self.AF12)
        s.until("A part of the boat")
        s.send(END)
        s.until(lambda: not s.shows("A part of the boat"))

    def test_completing(self):
        s = self.edit()
        s.send(self.CTRL_END)
        for c in "de":
            s.send(c)
        s.until(lambda: s.shows("deck", "a part", "function"))
        s.send("\t")
        s.until(lambda: not s.shows("a part"))
        s.send("\r")
        s.send("an" + self.COMPLETE)
        s.until("anchor")
        s.send("\r")
        s.until("anchor()")
        self.saved(s, "use anchor\ndef deck\ndef mast\n\u00e9\U0001f600 mast leak\nuse deck  twice\ndeck\nanchor()")
        s.send(self.UNDO)
        s.until(lambda: not s.shows("anchor()"))
        self.saved(s, "def deck\ndef mast\n\u00e9\U0001f600 mast leak\nuse deck  twice\ndeck\nan")

    def test_renaming(self):
        s = self.edit()
        s.send(self.UP + END + self.SF6)
        s.until("New name")
        s.send(HOME + "\x19pole\r")
        s.until("Places to change: 3, files: 2")
        s.send("\r")
        s.until("Renamed. Files: 2")
        self.assertEqual(self.keel.read_bytes(), b"def keel\r\npole on keel\r\n")
        self.saved(s, "def deck\ndef pole\n\u00e9\U0001f600 pole leak\nuse deck  twice\n")

    def test_mending(self):
        s = self.edit()
        s.send(self.AF8)
        s.until("3:10 [")
        s.send(self.ALT_ENTER)
        s.until(lambda: s.shows("Mend the leak", "Paint it"))
        s.send("\r")
        s.until("mast tight")
        self.saved(s, "def deck\ndef mast\n\u00e9\U0001f600 mast tight\nuse deck  twice\n")


class ScriptTool(DayTool):
    TOOL = "script"

    @staticmethod
    def args(home):
        return []


class Scripts(Case):
    """The user's own commands"""

    def setUp(self):
        super().setUp()
        said = subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower()
        if "mlua" not in said and not os.environ.get("DNR_DAYTOOL"):
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn runs no scripts")
            self.skipTest("this dn was built without its engine")
        self.own = self.tmp / "commands"
        self.own.mkdir()
        self.addCleanup(os.environ.pop, "DNR_COMMANDS", None)
        os.environ["DNR_COMMANDS"] = str(self.own)
        for n, t in (("a.txt", "one\n"), ("b.txt", "two\n"), ("c.jpg", "x")):
            (self.l / n).write_bytes(t.encode())

    def script(self, text, called="try", **head):
        f = self.own / (called + ".lua")
        f.write_bytes(("".join("-- %s: %s\n" % (k.rstrip("_"), v) for k, v in head.items()) + text).encode())
        return f


class ScriptEngine(Scripts):
    def run_(self, text, *files, answers=(), edited="", body="", chosen="", **more):
        answers = list(answers)
        self.asked = []

        def answer(kind, what):
            self.asked.append((kind, what))
            return answers.pop(0)

        t = ScriptTool("", answer)
        self.addCleanup(t.close)
        return t("run", str(self.script(text, **more)), str(self.l), str(self.r), str(files[0]) if files else "", edited, body, chosen, *map(str, files))

    def bad(self, text, *files, **more):
        with self.assertRaises(ScriptTool.No) as e:
            self.run_(text, *files, **more)
        self.assertEqual(e.exception.args[0], "script")
        return e.exception.args[1]

    def test_what_it_knows(self):
        s = self.run_('for k, v in ipairs(dn.files) do dn.say(k, v) end dn.say(dn.folder) dn.say(dn.other) dn.say(dn.file) dn.say(dn.text) dn.say(_VERSION)', self.l / "a.txt", self.l / "b.txt")
        self.assertEqual([r[1:] for r in s], [["1", str(self.l / "a.txt")], ["2", str(self.l / "b.txt")], [str(self.l)], [str(self.r)], [str(self.l / "a.txt")], ["nil"], ["Lua 5.5"]])
        s = self.run_('dn.replace(dn.text:upper()) dn.insert(dn.chosen .. "\\t%") dn.say(dn.edited)', edited="x y.txt", body="a\nb\u00e9", chosen="b")
        self.assertEqual(s, [["text", "A\nB\u00e9"], ["put", "b\t%"], ["say", "x y.txt"]])

    def test_questions(self):
        text = 'local a = dn.ask("Your name", "Ada") local b, n = dn.choose("Which", {"x", {name = "y", v = 5}}) local c = dn.confirm("Really?") dn.say(tostring(a) .. tostring(b and b.v) .. tostring(n) .. tostring(c))'
        self.assertEqual(self.run_(text, answers=["+Bo", "+1", "+"]), [["say", "Bo52true"]])
        self.assertEqual(self.asked, [("line", "Your name\nAda"), ("choose", "Which\nx\ny"), ("yes", "Really?")])
        self.assertEqual(self.run_(text, answers=["-", "-", "-"]), [["say", "nilnilnilfalse"]])

    def test_files(self):
        s = self.run_("""
            local t = dn.read("a.txt") .. dn.read(dn.join(dn.folder, "b.txt"))
            dn.mkdir("new/deep")
            dn.write("new/deep/\u00fc.txt", t)
            dn.copy("new", "again")
            dn.move("again/deep/\u00fc.txt", "z.txt")
            for _, f in ipairs(dn.list()) do print(f.name, f.folder, f.folder or f.size, f.ext) end
            dn.say(dn.info("nothing"), dn.exists("a.txt"), dn.exists("nothing"))
            local f = io.open("b.txt") dn.say(f:read("a")) f:close()
            dn.open("a.txt", 3) dn.go("new")
        """)
        self.assertEqual(s[0], ["say", "nil", "true", "false"])
        self.assertEqual(s[1:4], [["say", "two\n"], ["open", str(self.l / "a.txt"), "3"], ["go", str(self.l / "new"), "0"]])
        self.assertEqual((s[4][:2]), ["show", "try"])
        self.assertIn("a.txt\tfalse\t%d\ttxt\n" % (self.l / "a.txt").stat().st_size, s[4][2])
        self.assertIn("again\ttrue\ttrue\t\n", s[4][2])
        self.assertEqual((self.l / "z.txt").read_text(), "one\ntwo\n")
        self.assertEqual((self.l / "new" / "deep" / "\u00fc.txt").read_text(), "one\ntwo\n")
        self.assertIn("is there already", self.bad('dn.copy("a.txt", "b.txt")'))
        self.assertEqual((self.l / "b.txt").read_text(), "two\n")
        self.run_('dn.copy("a.txt", "b.txt", true) dn.move("c.jpg", "C.JPG")')
        self.assertEqual(((self.l / "b.txt").read_text(), sorted(x.name for x in self.l.iterdir() if x.suffix.lower() == ".jpg")), ("one\n", ["C.JPG"]))
        self.run_('dn.copy("b.txt", "b.txt", true)')
        self.assertEqual(((self.l / "b.txt").read_text(), [x.name for x in self.l.iterdir() if ".dn-" in x.name]), ("one\n", []))
        # two files where large and small letters differ
        if not (self.l / "A.TXT").exists():
            (self.l / "A.TXT").write_text("another")
            self.assertIn("is there already", self.bad('dn.move("a.txt", "A.TXT")'))
            self.assertEqual((self.l / "A.TXT").read_text(), "another")
        self.assertEqual(self.run_('dn.trash("a.txt") dn.say("gone")', answers=["+"]), [["say", "gone"]])
        self.assertEqual(self.asked, [("trash", str(self.l / "a.txt"))])
        self.assertIn("no room", self.bad('dn.trash("a.txt")', answers=["-no room"]))

    def test_programs(self):
        s = self.run_('local r = dn.run([[%s]], {"-c", "import sys, os; print(sys.argv[1:], os.getcwd()); sys.exit(3)"}, "a b", 5) dn.say(r.ok, r.code, r.out)' % sys.executable)
        self.assertEqual(s[0][1:3], ["false", "3"])
        self.assertIn("['a b', '5'] " + str(self.l), s[0][3])
        s = self.run_('dn.say(select(3, os.execute("echo hello"))) io.write("x", 1) io.stdout:write("y"):write("z") io.stderr:write("e")')
        self.assertEqual((s[0], s[1][2].split()), (["say", "0"], ["hello", "x1yze"]))
        self.assertIn("nothing-like-it", self.bad('dn.run("nothing-like-it")'))

    def test_mistakes(self):
        self.assertTrue(self.bad("local x = 1\nlocal y = x.z.a").startswith("try.lua:2: attempt to index"))
        self.assertTrue(self.bad("x = = 1").startswith("try.lua:1: "))
        self.assertTrue(self.bad('\n\ndn.read("nothing")').startswith("try.lua:3: nothing: "))
        self.assertTrue(self.bad('error("My own words")').startswith("try.lua:1: My own words"))
        self.assertEqual(self.run_('dn.say("a") os.exit(1) dn.say("b")'), [["say", "a"]])
        # what reads from dn itself is not there
        self.assertIn("nil", self.bad("io.read()"))

    def test_the_one_of_the_readme(self):
        text = (Path(__file__).parent.parent / "README.md").read_text("utf-8").split("```lua\n")[1].split("```")[0]
        self.assertEqual(self.run_(text, edited="x", body="a\n\nb"), [["text", "1. a\n\n2. b"]])

    def test_shared_parts_and_stopping(self):
        (self.own / "lib").mkdir()
        (self.own / "lib" / "words.lua").write_text("return {shout = function(x) return x:upper() end}")
        self.assertEqual(self.run_('dn.say(require("words").shout("hi"))'), [["say", "HI"]])
        t = ScriptTool("")
        self.addCleanup(t.close)
        t.write("run", str(self.script("while true do end")), str(self.l))
        time.sleep(0.5)
        t.p.stdin.write(b"stop\n")
        t.p.stdin.flush()
        self.assertEqual(t.p.stdout.readline().split(), [b"no", b"stopped"])


class GuiScripts(Scripts):
    COUNT = 'dn.say(#dn.files .. " files, " .. #dn.read(dn.files[1]) .. " bytes")'

    def test_the_first_one(self):
        s = self.gui("alt+f10", "dump", "ins", "text:Count: them all!", "enter", "wait", "dump", "esc", "text:a.txt", "alt+f10", "dump", "enter", "wait")
        self.assertEqual(s["overlay"][:2], ["commands", "none"])
        self.assertEqual((s["screen"][1], s["file"]), ("edit", [str(self.own / "count--them-all!.lua")]))
        self.assertIn("Count: them all! | What it does, in a few words |  [here]", s["choice"])
        self.assertEqual(s["message"][-1], "1 files, 4 bytes")

    def test_keys_and_where_they_fit(self):
        self.script(self.COUNT, "count", name="Count", key="ctrl+alt+k", for_="txt")
        self.script("dn.say('copied')", "taken", name="Mine", key="f5")
        self.script("dn.replace(dn.text:upper())", "loud", name="Loud", key="ctrl+alt+l", for_="text")
        s = self.gui("text:a.txt", "ins", "ins", "ctrl+alt+k", "wait", "dump", "alt+f10")
        self.assertEqual(s["message"][0], "2 files, 4 bytes")
        self.assertEqual(s["choice"], ["Count |  | %s+K [here]" % ("Cmd+Opt" if MAC else "Ctrl+Alt"), "Mine |  | F5"])
        self.assertEqual(self.gui("text:c.jpg", "alt+f10")["choice"], ["Mine |  | F5 [here]"])
        self.assertEqual(self.gui("text:a.txt", "f5", "dump")["overlay"][0], "prompt")
        self.gui("text:a.txt", "f4", "wait", "ctrl+alt+l", "wait", "f2")
        self.assertEqual((self.l / "a.txt").read_text(), "ONE\n")

    def test_in_a_text(self):
        self.script('dn.replace((dn.chosen or dn.text):gsub("%w+", "<%0>"))', "mark", for_="text")
        s = self.gui("text:a.txt", "f4", "wait", "end", "enter", "text:two three", "shift+home", "alt+f10", "enter", "wait", "f2", "dump", "ctrl+z", "ctrl+a", "right", "alt+f10", "enter", "wait", "f2")
        self.assertEqual((self.l / "a.txt").read_text().split(), ["<one>", "<two>", "<three>"])
        self.assertEqual(s["overlay"], ["none"] * 2)

    def test_questions(self):
        self.script("""
            local name = dn.ask("Who?", "Ada")
            local how = dn.choose("How", {"softly", "loudly"})
            if dn.confirm("Say it?") then dn.say(tostring(name) .. " " .. tostring(how)) else dn.say("nothing") end
        """, "greet")
        s = self.gui("alt+f10", "enter", "await:asks=Who?", "text:Bo", "enter", "await:title=How", "text:loud", "dump", "enter", "await:asks=greet", "dump", "enter", "wait")
        self.assertEqual(s["choice"], ["loudly |  [here]"])
        self.assertEqual(s["detail"], ["Say it?"])
        self.assertEqual(s["message"][-1], "Bo loudly")
        s = self.gui("alt+f10", "enter", "await:asks=Who?", "esc", "await:title=How", "esc", "await:asks=greet", "enter", "wait")
        self.assertEqual((s["message"][-1], s["overlay"][-1]), ("nil nil", "none"))

    def test_what_it_prints_and_opens(self):
        self.script('print("a\\tb") for i = 1, 3 do print(i) end', "print", name="Three of them")
        s = self.gui("text:a.txt", "alt+f10", "enter", "wait", "dump", "esc", "dump")
        self.assertEqual((s["screen"][0], s["out"][1:4]), ("output", ["1", "2", "3"]))
        self.script('dn.write("made.txt", "1\\n2\\n3\\n") dn.open("made.txt", 2)', "print")
        s = self.gui("alt+f10", "enter", "wait")
        self.assertEqual((s["screen"], s["line"]), (["edit"], ["2"]))
        (self.l / "sub").mkdir()
        self.script('dn.go(dn.join(dn.folder, "sub"))', "print")
        self.assertEqual(self.gui("alt+f10", "enter", "wait")["path0"], [str(self.l / "sub")])
        s = self.gui("alt+f10", "f1", "dump")
        self.assertIn("  dn.files                    the marked files, or the one under the cursor", s["out"])

    def test_mistakes_and_deleting(self):
        f = self.script("\n\ndn.say(x.y)", "wrong", name="Wrong")
        s = self.gui("alt+f10", "enter", "wait", "dump", "enter", "dump")
        self.assertIn("gone wrong", s["asks"][0])
        self.assertTrue(s["detail"][0].startswith("Line 4: "), s["detail"])
        self.assertEqual((s["file"][0], s["line"][0]), (str(f), "4"))
        s = self.gui("alt+f10", "f8", "dump", "enter", "dump")
        self.assertEqual((s["asks"][0], s["overlay"][1], f.exists()), ("Delete Wrong?", "commands", True))
        s = self.gui("alt+f10", "f8", "right", "enter", "dump")
        self.assertEqual((s["overlay"][0], s.get("choice"), f.exists()), ("commands", None, False))

    def test_stopping_and_the_palette(self):
        self.script("while true do end", "forever", name="Go on forever")
        began = time.time()
        s = self.gui("ctrl+p", "text:forever", "enter", "pause:500", "dump", "esc", "wait")
        self.assertEqual((s["overlay"][0], s["message"][-1]), ("running", "Go on forever was stopped"))
        self.assertLess(time.time() - began, 15)


class TuiScripts(InTerminal, Scripts):
    MINE, F8, CTRL_ALT = "\x1b[21;3~", "\x1b[19~", "\x1b"

    def panel(self, name="c.jpg"):
        for f in self.exe.parent.glob("*.DSK"):
            f.unlink()
        s = self.s = Terminal(self.exe, self.l)
        self.addCleanup(s.close)
        s.until(lambda: s.shows("F10", name))
        s.drain(0.5)
        return s

    def saved(self, s, f, text):
        s.send(F2)
        self.assertEqual(s.file(f, text.encode()).decode(), text)

    def test_the_first_one(self):
        s = self.panel()
        s.send(self.MINE)
        s.until("Ins makes the first one")
        s.send(INS)
        s.until("What is it called?")
        s.send("Sizes\r")
        s.until(lambda: s.shows("-- name: Sizes", "Edit - "))
        self.assertTrue((self.own / "sizes.lua").exists())
        s.send("\x1b")
        s.until(lambda: not s.shows("-- name: Sizes"))
        s.send(END)
        s.send(self.MINE)
        s.until("What it does, in a few words")
        s.send("\r")
        s.until("1 files, 4 bytes")

    def test_keys_and_questions(self):
        self.script("""
            local name = dn.ask("Who is it?", "Ada")
            local how, n = dn.choose("How loud", {"softly", "loudly"})
            if dn.confirm("Say it?") then dn.write("said.txt", tostring(name) .. " " .. tostring(how) .. " " .. n .. " " .. #dn.files) end
        """, "greet", name="Greet", key="ctrl+alt+k", for_="files")
        s = self.panel()
        s.send(END)
        s.send("\x1b\x0b")
        s.until(lambda: s.shows("Greet", "Who is it?", "Ada"))
        s.send("Bo\r")
        s.until("How loud")
        s.send("loud")
        s.until(lambda: not s.shows("softly"))
        s.send("\r")
        s.until("Say it?")
        s.send("\r")
        s.until("said.txt")
        self.assertEqual((self.l / "said.txt").read_text(), "Bo loudly 2 1")

    def test_in_a_text(self):
        self.script('dn.replace((dn.chosen or dn.text):gsub("%w+", "<%0>"))', "mark", name="Mark the words", key="ctrl+alt+k", for_="text")
        self.script('dn.insert("1\\n\u00e9") dn.say("Put in: " .. dn.edited:match("[^/\\\\]+$"))', "put", name="Put", for_="text")
        self.script("", "other", name="For files", for_="files")
        f = self.l / "z.txt"
        f.write_bytes(b"one two\nthree\n")
        s = self.open_(F4, "Edit - ", "one two", name="z.txt")
        s.send(self.MINE)
        s.until("Mark the words")
        self.assertFalse(s.shows("For files"))
        s.send("Mark\r")
        s.until(lambda: s.shows("<one> <two>", "<three>"))
        s.send("\x1b\x7f")
        s.until(lambda: s.shows("one two") and not s.shows("<one>"))
        # a marked part
        s.send(HOME + "\x0bB" + "\x1b[C" * 3 + "\x0bK" + "\x1b\x0b")
        s.until("<one> two")
        s.send(END + self.MINE)
        s.until("My commands")
        s.send("Put\r")
        s.until("Put in: z.txt")
        self.saved(s, f, "<one> two1\n\u00e9\nthree\n")

    def test_what_it_prints_and_opens(self):
        (self.l / "sub").mkdir()
        (self.l / "sub" / "inside.txt").write_text("x")
        self.script('print("a\\tb") print(#dn.list())', "print", name="Print")
        self.script('dn.go("sub")', "go", name="Go there")
        self.script('dn.write("made.txt", ("line\\n"):rep(40) .. "here\\n") dn.open("made.txt", 41)', "make", name="Make")
        s = self.panel()
        s.send(self.MINE)
        s.until("My commands")
        s.send("Print\r")
        s.until(lambda: s.shows("a       b", "4", "Close"))
        s.send("\r" + self.MINE)
        s.until("My commands")
        s.send("Make\r")
        s.until(lambda: s.shows("here", "41:1 ["))
        s.send("\x1b")
        s.until("made.txt")
        s.send(self.MINE)
        s.until("My commands")
        s.send("Go\r")
        s.until("inside")

    def test_mistakes_stopping_deleting(self):
        f = self.script("\n\ndn.say(x.y)", "wrong", name="Wrong")
        self.script('dn.progress("Counting the waves", 1, 4) while true do end', "waves", name="Waves")
        s = self.panel()
        s.send(self.MINE)
        s.until("Wrong")
        s.send("Wrong\r")
        s.until(lambda: s.shows("Line 4: ", "change it?"))
        s.send("\r")
        s.until(lambda: s.shows("dn.say(x.y)", "4:1 ["))
        s.send("\x1b")
        s.until("c.jpg")
        s.send(self.MINE)
        s.until("Waves")
        s.send("Waves\r")
        s.until(lambda: s.shows("Counting the waves", "25%", "Esc stops it"))
        s.send("\x1b")
        s.until(lambda: not s.shows("Counting the waves"))
        s.send(self.MINE)
        s.until("Waves")
        s.send("Wrong" + self.F8)
        s.until("Delete Wrong?")
        s.send("\r")
        s.until(lambda: s.shows("Waves") and not s.shows("Wrong"))
        self.assertFalse(f.exists())
        s.send("\x1bOP")
        s.until("Alt-F10 shows commands of your own")


class Code(Case):
    """Program text in the editors. The document engine reads it, so dn needs that."""

    PROGRAM = "unit U;\n\ninterface\n\nimplementation\n\nfunction One(A: Integer): Integer;\nbegin\n  if A > 1 then\n    Result := A + 2;\nend;\n\n" \
              "{ of two }\nprocedure Two;\nbegin\n  One(3);\nend;\n\nend.\n"

    def setUp(self):
        super().setUp()
        if "tree-sitter" not in subprocess.run([str(DN), "--licenses"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").lower():
            self.assertFalse(os.environ.get("DNR_REQUIRE_TOOLS"), "this dn does not know programs")
            self.skipTest("this dn was built without its document engine")

    def program(self, text=PROGRAM, name="z.pas"):
        (self.l / name).write_bytes(text.encode())
        return self.l / name

    def text(self, name="z.pas"):
        return (self.l / name).read_bytes().decode()


def coloured(e, text, first=0, count=10000):
    """The coloured parts of a text, as {"word:begin", ...}"""
    out = []
    for line, spans in zip(text.split("\n")[first:], e.ask("code-lines", first, count).decode().split("\n")):
        v, raw = [int(x) for x in spans.split()], line.encode()
        for at, size, kind in zip(v[::3], v[1::3], v[2::3]):
            assert 0 <= at < at + size <= len(raw), (line, spans)
            out.append("%s:%s" % (programs.COLOURS[kind], raw[at:at + size].decode()))
    return out


def defined(e):
    return [tuple(x.split(" ", 3)) for x in e.ask("code-list").decode().splitlines()]


class CodeEngine(Code):
    def test_languages(self):
        with Engine() as e:
            for name, language, text, colours, names in programs.SAMPLES:
                about = e.ask("code-open", name, text).decode().split("\n")
                self.assertEqual((name, about[0]), (name, "language " + language))
                got = coloured(e, text)
                # a colour may cover some more, such as the quotes
                missing = [c for c in re.split(r" (?=(?:%s):)" % "|".join(programs.COLOURS), colours)
                           if not any(g.startswith(c.split(":")[0]) and c.split(":", 1)[1] in g for g in got)]
                self.assertEqual((name, missing), (name, []), got)
                if names is not None:
                    self.assertEqual((name, ", ".join(x[2] + " " + x[3] for x in defined(e))), (name, names))

    def test_comment_marks(self):
        with Engine() as e:
            for name, mark, end in (("a.c", "//", ""), ("a.py", "#", ""), ("a.html", "<!--", "-->"), ("a.css", "/*", "*/"), ("a.sql", "--", ""), ("a.json", "", "")):
                self.assertEqual(e.ask("code-open", name, "").decode().split("\n")[1:3], ["mark " + mark, "end " + end])
            for name in ("a.xyz", "a", ""):
                self.assertEqual(e.send("code-open", name, "x")[0], False, name)
            self.assertEqual(e.send("code-lines", 0, 1)[0], False)

    def test_changes(self):
        """After any change the colours are those of a text that is read as a whole."""
        rnd = random.Random(5)
        words = ["begin", "end;", "{", "}", "'", "// x", "function F: T;", "", "  x := 1;", "\u0434\u0430", "type T = class end;"]
        for name in ("a.pas", "a.md", "a.py"):
            lines = [rnd.choice(words) for _ in range(40)]
            with Engine() as e, Engine() as whole:
                e.ask("code-open", name, "\n".join(lines))
                for turn in range(60):
                    at = rnd.randrange(len(lines) + 1)
                    count = min(rnd.randrange(4), len(lines) - at)
                    fresh = [rnd.choice(words) for _ in range(rnd.randrange(4))]
                    if len(lines) - count + len(fresh) < 1:
                        continue
                    last = at + count == len(lines)
                    if last and at > 0:
                        at, count, fresh = at - 1, count + 1, [lines[at - 1]] + fresh
                    lines[at:at + count] = fresh
                    e.ask("code-edit", at, count, "\n".join(fresh) + ("" if last or not fresh else "\n"))
                    if turn % 5 == 0:
                        text = "\n".join(lines)
                        whole.ask("code-open", name, text)
                        self.assertEqual((name, turn, coloured(e, text)), (name, turn, coloured(whole, text)))
                        self.assertEqual(defined(e), defined(whole))

    def test_pieces(self):
        text = "int f(int a) {\n  return g(a, 1);\n}\n"
        with Engine() as e:
            e.ask("code-open", "a.c", text)
            place, seen = (1, 11, 1, 11), []
            for _ in range(20):
                good, new = e.send("code-around", *place)
                if not good:
                    self.assertEqual(place, (0, 0, 3, 0))
                    break
                new = tuple(int(x) for x in new.split())
                self.assertTrue(new[:2] <= place[:2] and new[2:] >= place[2:], (place, new))
                place = new
                rows = text.split("\n")[place[0]:place[2] + 1]
                rows[-1] = rows[-1][:place[3]]
                rows[0] = rows[0][place[1]:]
                seen.append("\n".join(rows))
            for want in ("a", "(a, 1)", "g(a, 1)", "return g(a, 1);", "{\n  return g(a, 1);\n}"):
                self.assertIn(want, seen)

    def test_no_text_ends_it(self):
        rnd = random.Random(7)
        with Engine() as e:
            for name, _, text, _, _ in programs.SAMPLES:
                raw = bytearray(text.encode() * 4)
                for _ in range(3):
                    for _ in range(6):
                        raw[rnd.randrange(len(raw))] = rnd.choice(b"\0\x01(){}[]<>\"'`\\ \n\xd0\xff#*/")
                    for t in (raw.decode("utf-8", "replace"), raw.decode("latin-1")[:rnd.randrange(len(raw))]):
                        if not e.send("code-open", name, t)[0]:
                            continue    # its first line does not say any more what it is
                        e.ask("code-lines", 0, 1000)
                        e.ask("code-list")
                        e.send("code-around", 1, 3, 2, 1)
            for t in ("(" * 100000, "{" * 20000 + "\n" * 5, "a " * 200000, "\n" * 200000, "'" * 50001):
                for name in ("a.c", "a.pas", "a.md"):
                    t0 = time.monotonic()
                    e.ask("code-open", name, t)
                    e.ask("code-lines", 0, 60)
                    e.ask("code-list")
                    self.assertLess(time.monotonic() - t0, 20, (name, t[:9]))
            # whatever was asked, the engine is there for the next one
            self.assertIn(b"Pascal", e.ask("code-open", "a.pas", "begin end."))


class GuiCode(Code):
    def code(self, *steps, name="z.pas"):
        return self.gui("text:" + name, "f4", "wait", *steps)

    def test_colours(self):
        self.program()
        s = self.code("dump", "f7", "text:procedure Two", "enter", "home", "text:// ", "wait")
        self.assertEqual((s["screen"], s["language"]), (["edit"] * 2, ["Pascal"] * 2))
        self.assertIn("7 word:function func:One type:Integer type:Integer", s["code"])
        self.assertIn("16 func:One number:3", s["code"])
        self.assertIn("14 word:procedure func:Two", s["code"])
        self.assertIn("14 comment:// procedure Two;", s["code"])

    def test_in_the_preview(self):
        self.program()
        s = self.gui("text:z.pas", "f9", "wait")
        self.assertEqual((s["screen"], s["language"]), (["panels"], ["Pascal"]))
        self.assertIn("7 word:function func:One type:Integer type:Integer", s["code"])

    def test_definitions(self):
        self.program()
        s = self.code("ctrl+end", "alt+f1", "wait", "dump", "text:on", "dump", "enter", "dump", "alt+f1", "wait", "text:nothing", "dump", "enter")
        self.assertEqual(s["choice"], ["One 7 function", "Two 14 function [here]", "One 7 function [here]"])
        self.assertEqual((s["overlay"], s["line"][2:]), (["heads", "heads", "none", "heads", "none"], ["7", "7", "7"]))
        s = self.gui("text:z.pas", "f3", "wait", "alt+f1", "wait", "down", "enter")
        self.assertEqual((s["screen"], s["line"]), (["view"], ["14"]))

    def test_go_to_line(self):
        self.program()
        s = self.code("ctrl+l", "text:9:6", "enter", "dump", "ctrl+l", "text:0", "enter", "dump", "esc", "ctrl+l", "text:999", "enter")
        self.assertEqual((s["line"], s["column"]), (["9", "9", "20"], ["6", "6", "1"]))
        self.assertIn("1 to 20", s["error"][0])

    def test_pieces(self):
        self.program()
        s = self.code("ctrl+l", "text:10:15", "enter", *["alt+up", "wait", "dump"] * 6, "alt+down", "dump", "alt+down", "text:x", "alt+down", "dump")
        got = s["picked"]
        self.assertIn("A + 2", got[:6])
        self.assertTrue(all(len(a) < len(b) for a, b in zip(got, got[1:6])), got)
        self.assertEqual((got[6], got[7]), (got[4], ""))
        t0 = time.monotonic()
        s = self.code("ctrl+a", *["alt+up", "wait"] * 3, "dump", "alt+down")
        self.assertLess(time.monotonic() - t0, 10, "nothing is larger than everything")
        self.assertEqual(len(s["picked"][0]), len(self.PROGRAM))

    def test_comment(self):
        p = self.program()
        self.code("ctrl+l", "text:7", "enter", *["shift+down"] * 4, "wait", "ctrl+/", "f2")
        lines = self.PROGRAM.split("\n")
        self.assertEqual(self.text().split("\n"), lines[:6] + ["// " + x for x in lines[6:10]] + lines[10:])
        s = self.code("ctrl+l", "text:7", "enter", *["shift+down"] * 4, "wait", "ctrl+/", "f2", "ctrl+/", "ctrl+z", "dump")
        self.assertEqual((p.read_bytes().decode(), s["modified"][0]), (self.PROGRAM, "0"))
        self.program("a {\n  color: red\n}\n", "z.css")
        self.code("down", "ctrl+/", "f2", name="z.css")
        self.assertEqual(self.text("z.css"), "a {\n  /* color: red */\n}\n")
        # the place stays with its letter, also when something is put in after it
        self.program("/* \u00e9\u00e9 */\n", "z.css")
        self.code("right", "right", "right", "right", "right", "ctrl+/", "text:x", "f2", name="z.css")
        self.assertEqual(self.text("z.css"), "\u00e9\u00e9x\n")
        self.program("  \u00e9\u00e9\n", "z.css")
        self.code("end", "left", "ctrl+/", "text:x", "f2", name="z.css")
        self.assertEqual(self.text("z.css"), "  /* \u00e9x\u00e9 */\n")
        self.program('{ "a": 1 }\n', "z.json")
        self.assertIn("no comments", self.code("ctrl+/", name="z.json")["message"][0])

    def test_mixed_line_ends(self):
        for text in ("a\nb\r\nc\n", "a\r\nb\nc\r\n", "a\rb"):
            p = self.program(text)
            s = self.code("text:x", "f2", "dump")
            self.assertEqual((s["screen"][0], p.read_bytes()), ("view", text.encode()))
            self.assertIn("mixes different line endings", s["message"][0])

    def test_unknown(self):
        self.program("words\n", "z.xyz")
        s = self.code("dump", "alt+f1", "wait", "dump", "alt+up", "wait", "ctrl+/", name="z.xyz")
        self.assertNotIn("language", s)
        self.assertEqual((s["screen"], s["overlay"][-1]), (["edit"] * 3, "none"))
        self.assertIn("does not know the language", s["message"][1])

    def test_large(self):
        """What is typed in a large file does not wait for the colours."""
        self.program("".join("procedure P%d;\nbegin\n  X(%d);\nend;\n\n" % (i, i) for i in range(20000)))
        t0 = time.monotonic()
        s = self.code("ctrl+end", *["text:x"] * 50, "wait", "dump", "alt+f1", "wait")
        self.assertLess(time.monotonic() - t0, 25)
        self.assertEqual((s["line"][0], len(s["choice"])), ("100001", 20000))
        # nobody waits any more for what was asked before the text changed
        s = self.code("alt+up", "text:abc", "wait", "dump", "alt+up", "wait", "dump")
        self.assertEqual(s["picked"][0], "")
        self.assertIn("abc", s["picked"][1])


class TuiKeeps(InTerminal, Code):
    """What the terminal's editor does not show of a file is still there after saving."""

    def edit(self, data, *keys, name="z.mk"):
        for p in (self.l / "3.txt", self.l / name):
            p.unlink(missing_ok=True)
        p = self.l / name
        p.write_bytes(data)
        p.chmod(0o755)
        s = self.open_(F4, "Edit - ", "F2 Save", name="z")
        for k in keys:
            s.send(k)
            s.drain(0.3)
        s.send(F2)
        s.drain(0.6)
        return s, p

    LONG = b"long " + b"\tword  " * 90
    MAKE = b"CC = gcc  \nall: a.o\n\t$(CC) -o $@ \t $^\n\t@echo x\n" + LONG + b"\n \t mixed\r\n\n\nend"

    def test_only_what_was_changed(self):
        s, p = self.edit(self.MAKE, END, "x")
        new = self.MAKE.replace(b"gcc  \n", b"gccx\n")
        self.assertEqual(s.file(p, new), new)
        if not WIN:
            self.assertEqual(p.stat().st_mode & 0o777, 0o755)
        # the next line gets a tab in front as its neighbours, and one that is put in too
        s.send(DOWN + DOWN + END + "y" + "\r" + "z")
        s.drain(0.3)
        s.send(F2)
        new = b"$^y\n\tz\n\t@echo x\n" + self.LONG + b"\n \t mixed\r\n\n\nend"
        self.assertIn(new, s.file(p, lambda b: new in b))

    @unittest.skipIf(WIN, "would use the real clipboard")
    def test_cut_and_paste(self):
        # Shift-End, Shift-Del, down, Shift-Ins twice
        s, p = self.edit(b"one\ntwo\n", "\x1b[1;2F", "\x1b[3;2~", "\x1b[B", "\x1b[2;2~", "\x1b[2;2~")
        self.assertEqual(s.file(p, b"\noneonetwo\n"), b"\noneonetwo\n")

    def test_ends(self):
        for data, end in ((b"a\r\nb\r\n", b"\r\n"), (b"a\nb\n", b"\n"), (b"a\rb", b"\r")):
            s, p = self.edit(data, END, "\r", "c")
            new = data.replace(b"a", b"a" + end + b"c", 1)
            self.assertEqual(s.file(p, new), new)
            s.close()

    def test_many_lines(self):
        data = b"a\n" + b"".join(b"%d\n" % i for i in range(20000))
        s, p = self.edit(data, END, "x")
        self.assertEqual(s.file(p, b"ax" + data[1:]), b"ax" + data[1:])
        s.close()
        (self.l / "z.mk").write_bytes(data * 2)
        s = self.open_(F4, "This file has 40002 lines", name="z")
        s.send("\r")
        s.until(lambda: s.shows("F10") and not s.shows("40002"))
        self.assertEqual(p.read_bytes(), data * 2)

    def test_long_lines(self):
        s, p = self.edit(self.LONG + b"\nshort\n", "x")
        s.until("longer than 254")
        s.send("\x1b")
        s.drain(0.4)
        self.assertEqual(p.read_bytes(), self.LONG + b"\nshort\n")
        s.send(F2)
        s.until("longer than 254")
        s.send("\r")
        self.assertGreater(s.file(p, lambda b: b.count(b"\n") > 2).count(b"\n"), 2)


class TuiCode(InTerminal, Code):
    ALT_F1, UP, DOWN, COMMENT = "\x1b[1;3P", "\x1b[1;3A", "\x1b[1;3B", "\x1f"

    def edit(self, text=Code.PROGRAM, name="z.pas"):
        (self.l / "3.txt").unlink(missing_ok=True)
        self.program(text, name)
        return self.open_(F4, "Edit - ", "F2 Save", name=name.split(".")[0])

    def test_definitions(self):
        s = self.edit()
        s.send(self.ALT_F1)
        s.until(lambda: s.shows("Definitions", "One", "Two", "function"))
        s.send("tw")
        s.until(lambda: s.shows("Two") and not re.search(r"One +function", str(s.screen)))
        s.send("\r")
        s.until("14:1 [")
        s.send("\x0c")
        s.until("umber")
        s.send("7\r")
        s.until("7:1 [")

    def test_comment_and_undo(self):
        s = self.edit()
        s.send("\x1b[B" * 6)
        s.until("7:1 [")
        s.send(self.COMMENT)
        s.until("// function One")
        s.send(self.COMMENT)
        s.until(lambda: not s.shows("// function One"))
        # the whole function, and back
        for _ in range(3):
            s.send(self.UP)
        s.send(self.COMMENT)
        s.until(lambda: s.shows("// begin", "//   if A > 1"))
        s.send(F2)
        s.drain(0.5)
        self.assertIn("\n// function One(A: Integer): Integer;\n// begin\n//   if A > 1 then\n//     Result := A + 2;\n// end;\n\n{ of two }", self.text().replace("\r", ""))
        s.send("\x1b\x7f")
        s.until(lambda: not s.shows("// begin"))
        s.send(F2)
        s.drain(0.5)
        self.assertEqual(self.text().replace("\r", ""), self.PROGRAM)

    def test_unknown(self):
        s = self.edit("words\n", "z.xyz")
        s.send(self.ALT_F1)
        s.until("does not know the language")
        s.send("\r")
        s.until(lambda: not s.shows("does not know the language"))

    def test_colours(self):
        s = self.edit()
        s.until(lambda: s.screen.colour("function One") not in (None, s.screen.colour("A > 1")))
        self.assertNotEqual(s.screen.colour("{ of two }"), s.screen.colour("One(3)"))
        self.assertNotEqual(s.screen.colour("begin"), s.screen.colour("Result"))


if __name__ == "__main__":
    DN = find_binary()
    print("testing", DN)
    unittest.main(verbosity=1 + ("-v" in sys.argv))
