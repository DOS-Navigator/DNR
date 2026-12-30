"""Stands in for a shell in the terminal tests, the same on every system:

  terminal.py show     writes what a terminal has to understand, then waits for a line
  terminal.py ask      reads lines and says what they were
  terminal.py keys     says which bytes arrive, one read at a time
  terminal.py child F  starts a program that writes its number to F and stays
  terminal.py fail     ends at once with code 7
"""
import os
import subprocess
import sys
import time

E = "\x1b"


def say(text):
    sys.stdout.buffer.write(text.encode())
    sys.stdout.buffer.flush()


def line():
    return sys.stdin.readline().rstrip("\r\n")


def vt():
    """Windows hands on escape codes only to programs that ask"""
    if os.name == "nt":
        import ctypes
        k = ctypes.windll.kernel32
        k.SetConsoleMode(k.GetStdHandle(-11), 7)


def show():
    say(E + "]2;A title" + E + "\\")
    say("plain\r\n" + E + "[31;1mred" + E + "[0m " + E + "[48;2;1;200;3m      " + E + "[0m|\r\n")
    say("\u6f22\u5b57 \u20ac e\u0301 \u2502\r\n")
    say(E + "[8;5Hat 5,8" + E + "[10;1Habcdef" + E + "[10;3H" + E + "[Kgone")
    say(E + "[12;1H" + "x" * (os.get_terminal_size().columns + 3))
    say(E + "[20;1Hready")
    line()
    say(E + "[?1049h" + E + "[2J" + E + "[1;1Hother screen" + E + "[20;1Hsecond")
    line()
    say(E + "[?1049l")
    line()


def ask():
    say("ask>")
    while True:
        try:
            t = line()
        except KeyboardInterrupt:
            say("\r\nstopped\r\nask>")
            continue
        if t == "end":
            return
        if t == "size":
            w = os.get_terminal_size()
            say("size %d x %d\r\nask>" % (w.columns, w.lines))
        elif t.startswith("count "):
            say("".join("row %d\r\n" % i for i in range(1, int(t[6:]) + 1)) + "ask>")
        elif t.startswith("later "):
            time.sleep(0.5)
            say("done " + t[6:] + "\r\nask>")
        else:
            say("got [" + t + "]\r\nask>")


def keys():
    import termios
    import tty
    tty.setraw(0, termios.TCSANOW)
    say("keys")
    n = 0
    while True:
        b = os.read(0, 100)
        n += 1
        say("\r\n%d %s" % (n, b.hex()))
        if b == b"q":
            return


def child(name):
    own = {} if os.name == "nt" else {"preexec_fn": os.setpgrp}
    p = subprocess.Popen([sys.executable, "-c", "import os,sys,time;open(sys.argv[1],'w').write(str(os.getpid()));time.sleep(60)", name], **own)
    say("ask>")
    if own:          # as a shell does it
        import signal
        signal.signal(signal.SIGTTOU, signal.SIG_IGN)
        os.tcsetpgrp(0, p.pid)
    p.wait()


sys.stdin.reconfigure(encoding="utf-8")
vt()
if sys.argv[1] == "fail":
    say("no luck")
    sys.exit(7)
globals()[sys.argv[1]](*sys.argv[2:])
