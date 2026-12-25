#!/usr/bin/env python3
"""Behaviour tests for the graphical and command-line faces of DNR.

They drive the shipped binary itself. The GUI runs with --headless, which uses
the same application code and renderer as a real window but takes its input from
a script, so this suite works on any OS, over ssh and in CI without a display.

  python tests/test_gui_cli.py [path/to/dn] [-v] [-k NAME]
"""
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WIN = os.name == "nt"
DN = None
# a tag database named here would win over the scratch ones made below
os.environ.pop("TMSU_DB", None)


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
        self.l, self.r = self.tmp / "left", self.tmp / "right"
        self.l.mkdir()
        self.r.mkdir()

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def cli(self, *a, rc=0, cwd=None):
        p = subprocess.run([str(DN), *map(str, a)], capture_output=True, cwd=cwd or self.l, timeout=60)
        self.assertEqual(p.returncode, rc, (a, p.stdout[-600:], p.stderr[-600:]))
        return p.stdout.decode("utf-8")

    def gui(self, *steps, rc=0, size="1280x800", opts=()):
        """Runs a script and returns the final state as a dict of lists."""
        p = subprocess.run([str(DN), "gui", "--headless", size, *opts, str(self.l), str(self.r),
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


def installed(tool):
    """The tools DNR finds, by asking DNR: it must agree with what is tested here."""
    p = subprocess.run([str(DN), "tags" if tool == "tmsu" else "meta", "--json"], capture_output=True,
                       cwd=tempfile.gettempdir(), timeout=60)
    return b"is not installed" not in p.stderr


HARD = "\u00e9 & 100% $(x) 'q'.png"


def png():
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", 2, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\0" * 14)) + chunk(b"IEND", b""))


class Tools(Case):
    TOOL = ""

    def setUp(self):
        if not installed(self.TOOL):
            self.skipTest(self.TOOL + " is not installed")
        super().setUp()
        for n in ("-dash.png", HARD, "plain.png"):
            (self.l / n).write_bytes(png())

    def fail_(self, *a, rc=1):
        p = subprocess.run([str(DN), *map(str, a)], capture_output=True, cwd=self.l, timeout=60)
        self.assertEqual(p.returncode, rc, (a, p.stdout, p.stderr))
        return p.stderr.decode("utf-8")


class Tags(Tools):
    TOOL = "tmsu"

    def setUp(self):
        super().setUp()
        self.cli("tag", "--init")

    def tags(self, name):
        return json.loads(self.cli("tags", "--json", self.l / name))[0]["tags"]

    def test_hard_names_and_values(self):
        self.cli("tag", "boat,year=2026,two words", "./-dash.png", HARD)
        for n in ("-dash.png", HARD):
            self.assertEqual(self.tags(n), ["boat", "two words", "year=2026"])
        self.assertEqual(self.tags("plain.png"), [])
        self.cli("tag", "it's \"q\",a=b=c", HARD)
        self.assertIn("it's \"q\"", self.tags(HARD))
        self.assertEqual(self.cli("tags").splitlines(), sorted(["a", "boat", "it's \"q\"", "two words", "year"]))

    def test_untag(self):
        self.cli("tag", "a,b=1,b=2", "plain.png")
        self.cli("untag", "b=1", "plain.png")
        self.assertEqual(self.tags("plain.png"), ["a", "b=2"])
        self.cli("untag", "--all", "plain.png")
        self.assertEqual(self.tags("plain.png"), [])

    def test_query(self):
        self.cli("tag", "boat,year=2026,two words", HARD)
        self.cli("tag", "boat,year=1999", "plain.png")
        for q in ("boat and year > 2000", "two\\ words", "year = 2026"):
            self.assertEqual(json.loads(self.cli("tagged", "--json", q)), [str(self.l / HARD)], q)
        self.assertIn("nosuch", self.fail_("tagged", "nosuch"))
        self.cli("tagged", "boat and not boat", rc=1)

    def test_query_from_a_subfolder(self):
        (self.l / "sub").mkdir()
        self.cli("tag", "boat", "plain.png")
        self.assertEqual(self.cli("tagged", "boat", cwd=self.l / "sub").strip(), str(self.l / "plain.png"))

    def test_refusals(self):
        self.assertIn("meaning", self.fail_("tag", "and", "plain.png", rc=2))
        self.assertIn("contain", self.fail_("tag", "a/b", "plain.png", rc=2))
        self.fail_("tag", "x", "missing.png")
        self.fail_("tag", "x", rc=2)
        self.assertIn("already", self.fail_("tag", "--init"))
        (self.r / "f").write_text("x")
        self.assertIn("no tag database", self.fail_("tag", "x", self.r / "f"))
        self.assertFalse((self.r / ".tmsu").exists())

    def test_tags_follow_moves(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "in.txt").write_text("x")
        self.cli("tag", "one", "plain.png")
        self.cli("tag", "two", "d/in.txt")
        self.cli("mv", "plain.png", "renamed.png")
        self.assertEqual(self.tags("renamed.png"), ["one"])
        self.cli("mv", "d", "e")
        self.assertEqual(self.tags("e/in.txt"), ["two"])
        self.cli("mv", "renamed.png", "e")
        self.assertEqual(self.tags("e/renamed.png"), ["one"])

    def test_never_runs_a_tool_from_the_folder(self):
        fake = self.l / ("tmsu.exe" if WIN else "tmsu")
        fake.write_bytes(b"MZ" if WIN else b"#!/bin/sh\ntouch hacked\n")
        fake.chmod(0o755)
        env = dict(os.environ, PATH="." + os.pathsep + os.environ["PATH"])
        p = subprocess.run([str(DN), "tags"], capture_output=True, cwd=self.l, env=env, timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertFalse((self.l / "hacked").exists())


class Meta(Tools):
    TOOL = "exiftool"

    def meta(self, name):
        return json.loads(self.cli("meta", "--json", self.l / name))[0]["fields"]

    def test_set_read_undo(self):
        self.cli("meta", "--set", 'XMP-dc:Title=T\u00e9st "x"', "--set", "MWG:Keywords=a, b", "./-dash.png", HARD)
        for n in ("-dash.png", HARD):
            m = self.meta(n)
            self.assertEqual((m["XMP-dc:Title"], m["MWG:Keywords"]), ('T\u00e9st "x"', "a, b"))
            self.assertEqual((self.l / (n + "_original")).read_bytes(), png())
        self.cli("meta", "--set", "MWG:Keywords=c", HARD)
        self.assertEqual(self.meta(HARD)["MWG:Keywords"], "c", "a list is replaced, not extended")
        self.cli("meta", "--undo", HARD)
        self.assertEqual((self.l / HARD).read_bytes(), png())
        self.assertIn("no earlier version", self.fail_("meta", "--undo", HARD))

    def test_strip(self):
        self.cli("meta", "--no-backup", "--set", "XMP-dc:Creator=Someone", "plain.png")
        self.assertIn(b"Someone", (self.l / "plain.png").read_bytes())
        self.cli("meta", "--no-backup", "--strip", "plain.png")
        self.assertNotIn(b"Someone", (self.l / "plain.png").read_bytes())
        self.assertFalse((self.l / "plain.png_original").exists())

    def test_text_output(self):
        out = self.cli("meta", "plain.png")
        self.assertRegex(out, r"(?m)^  Image Width +2\r?$")

    def test_refusals(self):
        before = self.names(self.l)
        for bad in ("FileName=x.png", "System:Directory=..", "Title<=x", "-Title=x", "all=", "Title"):
            self.fail_("meta", "--set", bad, "plain.png", rc=2)
        self.fail_("meta", "--set", rc=2)
        self.fail_("meta", "--strip", "--undo", "plain.png", rc=2)
        self.fail_("meta", "--set", "NoSuchField=1", "plain.png")
        self.fail_("meta", self.r)
        (self.l / "n.txt").write_text("x")
        self.assertIn("not yet supported", self.fail_("meta", "--set", "Title=x", "n.txt"))
        self.assertEqual(self.names(self.l), sorted(before + ["n.txt"]))


class NoTools(Case):
    def test_says_what_is_missing(self):
        env = dict(os.environ, DNR_TMSU="none", DNR_EXIFTOOL="none")
        for cmd, word in (("tags", b"tmsu.org"), ("meta", b"exiftool.org")):
            p = subprocess.run([str(DN), cmd, "x"], capture_output=True, cwd=self.l, env=env, timeout=60)
            self.assertEqual(p.returncode, 1)
            self.assertIn(word, p.stderr)


class Cli(Case):
    def test_help_lists_commands(self):
        out = self.cli("--help")
        for c in ("dn gui", "dn cp", "dn find"):
            self.assertIn(c, out)

    def test_licences_travel_with_the_binary(self):
        out = self.cli("licenses")
        for s in ("Inter Project", "Adobe", "Noto Project", "SIL OPEN FONT LICENSE Version 1.1", "DISCLAIMER"):
            self.assertIn(s, out)

    def test_selftest_keys_and_contrast(self):
        self.cli("selftest")

    def test_ls_json_unicode_and_quotes(self):
        (self.l / "Привет 日本.txt").write_bytes(b"12345")
        if not WIN:
            (self.l / 'q"uote.txt').write_bytes(b"")
        rows = {x["name"]: x for x in json.loads(self.cli("ls", "--json"))}
        self.assertEqual(rows["Привет 日本.txt"]["size"], 5)
        self.assertEqual(len(rows), 1 if WIN else 2)

    def test_ls_missing_folder_fails(self):
        self.cli("ls", "nowhere", rc=1)

    def test_cp_never_overwrites_silently(self):
        (self.l / "a").write_text("new")
        (self.r / "a").write_text("old")
        self.cli("cp", "a", self.r, rc=1)
        self.assertEqual((self.r / "a").read_text(), "old")
        self.cli("cp", "-n", "a", self.r)
        self.assertEqual((self.r / "a").read_text(), "old")
        self.cli("cp", "-k", "a", self.r)
        self.assertEqual((self.r / "a (2)").read_text(), "new")
        self.cli("cp", "-f", "a", self.r)
        self.assertEqual((self.r / "a").read_text(), "new")
        self.assertEqual(self.names(self.r), ["a", "a (2)"])

    def test_cp_tree_keeps_content_and_time(self):
        d = self.l / "d" / "e"
        d.mkdir(parents=True)
        data = os.urandom(3 * 1024 * 1024 + 17)
        (d / "big.bin").write_bytes(data)
        (d / "empty").write_bytes(b"")
        os.utime(d / "big.bin", (1_600_000_000, 1_600_000_000))
        self.cli("cp", "d", self.r)
        c = self.r / "d" / "e" / "big.bin"
        self.assertEqual(c.read_bytes(), data)
        self.assertEqual(int(c.stat().st_mtime), 1_600_000_000)
        self.assertEqual(self.names(self.r / "d" / "e"), ["big.bin", "empty"])

    def test_cp_folder_into_itself_refused(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "f").write_text("x")
        self.cli("cp", "d", self.l / "d", rc=1)
        self.cli("mv", "d", self.l / "d", rc=1)
        self.assertEqual(self.names(self.l / "d"), ["f"])

    def test_mv_onto_itself_keeps_the_file(self):
        (self.l / "a").write_text("x")
        self.cli("mv", "-f", "a", self.l, rc=1)
        self.assertEqual((self.l / "a").read_text(), "x")

    def test_mv_skip_keeps_source_and_its_folder(self):
        for base, t in ((self.l, "src"), (self.r, "dst")):
            (base / "d").mkdir()
            (base / "d" / "same").write_text(t)
        (self.l / "d" / "only").write_text("o")
        self.cli("mv", "-n", "d", self.r)
        self.assertEqual((self.l / "d" / "same").read_text(), "src")
        self.assertEqual((self.r / "d" / "same").read_text(), "dst")
        self.assertEqual((self.r / "d" / "only").read_text(), "o")
        self.assertFalse((self.l / "d" / "only").exists())

    def test_rm_folder_needs_r(self):
        (self.l / "d").mkdir()
        (self.l / "d" / "f").write_text("x")
        self.cli("rm", "d", rc=1)
        self.assertTrue((self.l / "d" / "f").exists())
        self.cli("rm", "-r", "d")
        self.assertFalse((self.l / "d").exists())

    def test_rm_checks_everything_first(self):
        (self.l / "a").write_text("x")
        self.cli("rm", "a", "missing", rc=1)
        self.assertTrue((self.l / "a").exists())

    def test_rm_link_leaves_its_target(self):
        t = self.r / "target"
        t.mkdir()
        (t / "precious").write_text("x")
        (self.l / "d").mkdir()
        link = self.l / "d" / "link"
        if WIN:
            subprocess.run(["cmd", "/c", "mklink", "/J", str(link), str(t)], check=True, capture_output=True)
        else:
            link.symlink_to(t)
        self.cli("rm", "-r", "d")
        self.assertFalse((self.l / "d").exists())
        self.assertEqual((t / "precious").read_text(), "x")

    def test_wrong_usage(self):
        for a in (("cp", "x"), ("ls", "--bogus"), ("rm",), ("mkdir",), ("hex",)):
            self.cli(*a, rc=2)

    def test_find_cat_hex(self):
        (self.l / "s").mkdir()
        (self.l / "s" / "Unit.PAS").write_bytes(b"\x00AB\xff")
        self.assertIn("Unit.PAS", self.cli("find", "*.pas"))
        self.cli("find", "*.nothing", rc=1)
        p = subprocess.run([str(DN), "cat", "s/Unit.PAS"], capture_output=True, cwd=self.l)
        self.assertEqual(p.stdout, b"\x00AB\xff")
        self.assertIn("00 41 42 FF", self.cli("hex", "s/Unit.PAS"))

    @unittest.skipUnless(WIN, "Windows path limit")
    def test_long_paths(self):
        deep = "\\".join(["x" * 60] * 6)
        self.cli("mkdir", deep)
        (self.l / "a").write_text("x")
        self.cli("cp", "a", self.l / deep)
        self.assertIn("a", self.cli("ls", self.l / deep))
        self.cli("rm", "-r", "x" * 60)
        self.assertFalse((self.l / ("x" * 60)).exists())

    @unittest.skipUnless(WIN, "Windows zone mark")
    def test_download_mark_survives_copy(self):
        (self.l / "a.exe").write_text("x")
        Path(str(self.l / "a.exe") + ":Zone.Identifier").write_text("[ZoneTransfer]\nZoneId=3\n")
        self.cli("cp", "a.exe", self.r)
        self.assertIn("ZoneId=3", Path(str(self.r / "a.exe") + ":Zone.Identifier").read_text())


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
        p = subprocess.Popen([str(DN), "gui", "--headless", "900x600", str(self.l), str(self.r), "--script",
                              "down", "f4", "text:X", "pause:1200", "f2", "expect:overlay=confirm", "enter",
                              "expect:modified=1", "f2", "r", "expect:modified=0"], stdout=subprocess.PIPE)
        time.sleep(0.6)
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
        self.cli("tag", "deep", "sub/deep.txt")
        d = self.gui("alt+f6", "wait", "text:deep", "enter", "wait", "expect:found=" + str(self.l / "sub" / "deep.txt"),
                     "enter", "wait")
        self.assertEqual((d["path0"], d["cursor0"], d["overlay"]), ([str(self.l / "sub")], ["deep.txt"], ["none"]))

    def test_toggle_partial_tag_and_follow_rename(self):
        self.cli("tag", "--init")
        self.cli("tag", "boat", "plain.png")
        d = self.gui("ctrl+a", "wait", "alt+f5", "wait")
        self.assertIn("boat:1", [x.replace(":here", "") for x in d["tag"]])
        self.gui("ctrl+a", "wait", "alt+f5", "wait", "enter", "wait", "esc", "wait")
        for x in json.loads(self.cli("tags", "--json", "./-dash.png", HARD, "plain.png")):
            self.assertEqual(x["tags"], ["boat"], x)
        self.cli("mv", "plain.png", "renamed.png")
        self.assertEqual(self.cli("tags", "renamed.png").strip(), "boat")

    def test_database_folder_is_hidden(self):
        self.cli("tag", "--init")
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
        self.cli("meta", "--undo", self.l / name)
        self.assertNotIn("N\u00f6rth", self.cli("meta", self.l / name))

    def test_edit_several(self):
        self.cli("meta", "--no-backup", "--set", "Title=One", "plain.png")
        d = self.gui("ctrl+a", "alt+f3", "wait", "enter", "expect:input=", "text:Same", "enter", "wait")
        self.assertEqual(self.field(d, "Title"), "Same")
        for n in ("-dash.png", HARD, "plain.png"):
            self.assertIn("Same", self.cli("meta", self.l / n))

    def test_preview_shows_metadata(self):
        self.cli("meta", "--no-backup", "--set", "Title=Seen", "plain.png")
        (self.l / "-dash.png").unlink()
        (self.l / HARD).unlink()
        d = self.gui("end", "ctrl+q", "pause:300", "wait", "pause:200", "wait")
        self.assertIn("Title=Seen", d.get("peek", []))


class Terminal:
    """The terminal interface in a pseudo-terminal, 100 by 30."""

    def __init__(self, exe, cwd):
        self.text = ""
        self.closed = False
        if WIN:
            import threading
            import winpty
            self.p = winpty.PtyProcess.spawn([str(exe), "tui"], cwd=str(cwd), dimensions=(30, 100))
            threading.Thread(target=self._pump, daemon=True).start()
        else:
            import fcntl
            import pty
            import termios
            self.pid, self.fd = pty.fork()
            if self.pid == 0:
                os.chdir(cwd)
                os.environ["TERM"] = "xterm-256color"
                os.execv(str(exe), [str(exe), "tui"])
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("4H", 30, 100, 0, 0))

    def _pump(self):
        try:
            while True:
                self.text += self.p.read(4096)
        except EOFError:
            pass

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
                        self.text += os.read(self.fd, 65536).decode("utf-8", "replace")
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
        end = time.time() + limit
        while time.time() < end:
            self.drain(0.05, 1)
            if what() if callable(what) else what in self.text:
                self.text = ""
                return
        plain = re.sub(r"\x1b(\[[0-9;?]*[A-Za-z]|[78])", "", self.text)
        raise AssertionError("waited in vain for %r; output since: %r" % (what, plain[-6000:]))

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


F12, SHIFT_F12, ALT_F12, ALT_F6 = "\x1b[24~", "\x1b[24;2~", "\x1b[24;3~", "\x1b[17;3~"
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

    def start(self):
        s = Terminal(self.exe, self.t)
        self.addCleanup(s.close)
        s.until(lambda: "F10" in s.text and "plain" in s.text)
        s.drain(0.5)
        s.send(END)
        return s

    def tags(self, name):
        return json.loads(self.cli("tags", "--json", self.t / name))[0]["tags"]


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
        self.cli("tag", "--init", self.t)
        self.cli("tag", "boat", self.t / "plain.png")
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


class TuiMeta(Tui):
    TOOL = "exiftool"

    def title(self):
        m = json.loads(self.cli("meta", "--json", self.t / "plain.png"))[0]["fields"]
        return "".join(v for k, v in m.items() if k.endswith(":Title"))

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


class TrashCan(Case):
    @unittest.skipIf(WIN or sys.platform == "darwin", "freedesktop.org layout")
    def test_trash_layout(self):
        (self.l / "a b").write_text("x")
        os.environ["XDG_DATA_HOME"] = str(self.tmp / "data")
        try:
            self.cli("rm", "--trash", "a b")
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
        p = subprocess.run([str(exe), "gui", "--headless", "800x600", str(self.l), "--script", "f1", "dump"],
                           cwd=iso, capture_output=True, env=env, timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual([x.name for x in iso.iterdir()], [DN.name], "a run must leave no files behind")

    def test_bad_options(self):
        for a in (("--headless", "abc"), ("--theme", "pink"), ("--what",), (str(self.l / "missing"),)):
            p = subprocess.run([str(DN), "gui", *a], capture_output=True, timeout=30)
            self.assertEqual(p.returncode, 2, a)


if __name__ == "__main__":
    DN = find_binary()
    print("testing", DN)
    unittest.main(verbosity=1 + ("-v" in sys.argv))
