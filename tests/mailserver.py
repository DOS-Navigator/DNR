"""Mail servers on this computer for the tests: Dovecot for IMAP, where it is installed, and a small SMTP receiver.

  python3 tests/mailserver.py FOLDER     # runs both until Enter is pressed and prints where they are
"""
import base64
import getpass
import os
import shutil
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time
from email.message import EmailMessage
from email.utils import format_datetime
from datetime import datetime, timedelta, timezone
from pathlib import Path

USER, PASSWORD = "anna@example.org", 'p\u00e4ss "word" 100% $x\\'


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def message(n, subject, sender, text=None, html=None, files=(), to="Anna Berg <anna@example.org>", **headers):
    m = EmailMessage()
    m["From"], m["To"], m["Subject"] = sender, to, subject
    m["Date"] = format_datetime(datetime(2026, 11, 20, 9, 30, tzinfo=timezone(timedelta(hours=1))) - timedelta(hours=7 * n))
    m["Message-ID"] = "<m%d@example.org>" % n
    for k, v in headers.items():
        m[k.replace("_", "-")] = v
    if text is not None:
        m.set_content(text)
        if html is not None:
            m.add_alternative(html, subtype="html")
    else:
        m.set_content(html, subtype="html")
    for name, data in files:
        m.add_attachment(data, maintype="application", subtype="octet-stream", filename=name)
    return m


def letters():
    """What people get: plain, with a web page, only a web page, files, other alphabets, long, hostile."""
    long = "\n\n".join("Paragraph %d. " % i + "The tide turns twice a day and the harbour keeps its own time. " * 4 for i in range(1, 31))
    return [
        message(0, "Berth for the weekend", "Harbour Office <office@harbour.example>",
                "Hello Anna,\n\nBerth 14 on the north pier is free from Friday. The depth is 4.5 m.\n"
                "The map is at https://harbour.example/berths?pier=north&n=14 if you need it.\n\n"
                "> Is there room for a 12 m boat?\n> We arrive late.\n\nKind regards,\nHarbour Office\n"),
        message(1, "Tide tables for December", "Marit Dahl <marit@tides.example>", "The tables are attached.\n",
                "<h1>Tide tables</h1><p>High water is at <b>06:12</b> and 18:40. <a href='https://tides.example/december'>All of December</a></p>",
                [("tides december.csv", b"day;high\n1;06:12\n"), ("m\u00f6we & co.bin", bytes(range(256)))]),
        message(2, "\u0420\u0430\u0441\u043f\u0438\u0441\u0430\u043d\u0438\u0435 \u043f\u0430\u0440\u043e\u043c\u043e\u0432", "\u0418\u0432\u0430\u043d \u041f\u0435\u0442\u0440\u043e\u0432 <ivan@ferry.example>",
                "\u0417\u0434\u0440\u0430\u0432\u0441\u0442\u0432\u0443\u0439\u0442\u0435!\n\n\u041f\u0430\u0440\u043e\u043c \u043e\u0442\u0445\u043e\u0434\u0438\u0442 \u0432 7:40.\n"),
        message(3, "Newsletter: winter storage", "Boatyard <news@boatyard.example>", None,
                "<style>p{color:red}</style><h2>Winter storage</h2><table><tr><td>Up to 8 m</td><td>\u20ac 240</td></tr><tr><td>Up to 12 m</td><td>\u20ac 390</td></tr></table>"
                "<p><a href='https://boatyard.example/book'>Book a place</a> <img src='https://track.example/pixel.gif?anna' alt='A boat'>"),
        message(4, "A long story", "Old Sailor <sailor@example.net>", long + "\n"),
        message(5, "\u202egnp.exe and other tricks", '"Mallory, the \\"Second\\"" <mallory@example.net>',
                "This has \x1b]0;a new title\x07 and \x1b[2J control characters.\n"),
        message(6, "No words at all", "camera@example.net", "", files=[("photo.jpg", b"\xff\xd8\xff\xe0" + bytes(5000)),
                ("../../up.txt", b"up"), ("con.txt", b"con"), ("a:b.txt", b"stream"), ("photo.jpg", b"another")]),
    ] + [message(10 + i, "Logbook entry %d" % i, "Logbook <log@example.org>", "Entry number %d.\n" % i) for i in range(60)]


class Smtp:
    """Takes any message from USER with PASSWORD and keeps it. refuse(address) says no to a recipient."""

    def __init__(self, cert=None, key=None):
        self.got, self.port, self.refuse, me = [], free_port(), lambda a: False, self

        class H(socketserver.StreamRequestHandler):
            def handle(self):
                def say(s):
                    self.wfile.write(s.encode() + b"\r\n")
                say("220 test ESMTP")
                sender, to, ok = None, [], False
                while True:
                    line = self.rfile.readline().decode("utf-8", "replace").rstrip("\r\n")
                    word = line.upper()
                    if not line or word == "QUIT":
                        return say("221 bye") if line else None
                    if word.startswith(("EHLO", "HELO")):
                        say("250-test\r\n250-AUTH PLAIN\r\n250-8BITMIME\r\n250 SMTPUTF8")
                    elif word.startswith("AUTH PLAIN"):
                        data = line[11:].strip()
                        if not data:
                            say("334 ")
                            data = self.rfile.readline().decode().strip()
                        ok = base64.b64decode(data).decode("utf-8").split("\0")[1:] == [USER, PASSWORD]
                        say("235 welcome" if ok else "535 5.7.8 wrong name or password")
                    elif not ok:
                        say("530 5.7.0 sign in first")
                    elif word.startswith("MAIL FROM"):
                        sender, to = line[10:].split(">")[0].strip(" <"), []
                        say("250 ok")
                    elif word.startswith("RCPT TO"):
                        a = line[8:].split(">")[0].strip(" <")
                        if me.refuse(a):
                            say("550 5.1.1 no such mailbox here")
                        else:
                            to.append(a)
                            say("250 ok")
                    elif word == "DATA":
                        say("354 go on")
                        data = b""
                        while not data.endswith(b"\r\n.\r\n"):
                            data += self.rfile.readline()
                        me.got.append((sender, to, data[:-3].replace(b"\r\n..", b"\r\n.")))
                        say("250 kept")
                    elif word in ("RSET", "NOOP"):
                        say("250 ok")
                    else:
                        say("500 what?")

        class S(socketserver.ThreadingTCPServer):
            daemon_threads = allow_reuse_address = True

            def get_request(self):
                s, a = super().get_request()
                return (me.tls.wrap_socket(s, server_side=True) if me.tls else s), a

            def handle_error(self, *a):
                pass

        self.tls = None
        if cert:
            self.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            self.tls.load_cert_chain(cert, key)
        self.server = S(("127.0.0.1", self.port), H)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def maildir(root, mail):
    """The same letters as files, for systems without Dovecot."""
    for box in ("INBOX", "Sent", "Drafts", "Trash", "Archive"):
        for d in ("cur", "new", "tmp"):
            (root / box / d).mkdir(parents=True, exist_ok=True)
    sep = ";" if os.name == "nt" else ":"
    for i, m in enumerate(mail):
        t = m["Date"].datetime.timestamp()
        f = root / "INBOX" / "cur" / ("%d.%d.host%s2,%s" % (t, i, sep, "" if i < 3 else "S"))
        f.write_bytes(bytes(m))
        os.utime(f, (t, t))


def certificate(where, name="DNS:localhost,IP:127.0.0.1", over=False):
    """A certificate for this computer and its key, made for this run; None where there is no openssl. over: it has expired"""
    git = [r"C:\Program Files\Git\mingw64\bin", r"C:\Program Files\Git\usr\bin", r"C:\Program Files\OpenSSL\bin"]
    openssl = shutil.which("openssl") or shutil.which("openssl", path=os.pathsep.join(git))
    if not openssl:
        return None
    where = Path(where)
    where.mkdir(parents=True, exist_ok=True)
    conf, cert, key = where / "openssl.cnf", where / "cert.pem", where / "key.pem"
    conf.write_text("[req]\ndistinguished_name=n\nx509_extensions=x\nprompt=no\n[n]\nCN=localhost\n[x]\n"
                    "subjectAltName=" + name + "\nbasicConstraints=critical,CA:FALSE\n"
                    "[ca]\ndefault_ca=c\n[c]\nnew_certs_dir=.\ndatabase=index.txt\nserial=serial\ndefault_md=sha256\n"
                    "policy=p\nx509_extensions=x\n[p]\nCN=supplied\n")
    subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-config", str(conf),
                    "-keyout", str(key), "-out", str(cert)], check=True, capture_output=True)
    if over:  # only "openssl ca" can write any date
        (where / "index.txt").write_text("")
        (where / "serial").write_text("01\n")
        subprocess.run([openssl, "req", "-new", "-key", str(key), "-config", str(conf), "-out", "request.pem"], check=True, capture_output=True, cwd=where)
        subprocess.run([openssl, "ca", "-batch", "-selfsign", "-config", str(conf), "-keyfile", str(key), "-in", "request.pem", "-notext",
                        "-startdate", "20200101000000Z", "-enddate", "20210101000000Z", "-out", str(cert)], check=True, capture_output=True, cwd=where)
    return cert, key


class Imap:
    """Dovecot as an ordinary user, in a folder of its own"""

    program = shutil.which("dovecot", path="/usr/sbin:/usr/local/sbin")

    def __init__(self, where, mail):
        me = getpass.getuser()
        where = Path(where).resolve()
        run = where / "run"
        run.mkdir(parents=True)
        self.port = free_port()
        self.cert, self.key = certificate(where)
        users = where / "users"
        users.write_text(USER + ":{PLAIN-MD5}" + __import__("hashlib").md5(PASSWORD.encode("utf-8")).hexdigest() + "\n")
        conf = where / "dovecot.conf"
        import grp
        group = grp.getgrgid(os.getgid()).gr_name
        conf.write_text(f"""
protocols = imap
listen = 127.0.0.1
base_dir = {run}
state_dir = {run}
log_path = {where}/log
default_internal_user = {me}
default_internal_group = {group}
default_login_user = {me}
first_valid_uid = 1
ssl = required
ssl_cert = <{self.cert}
ssl_key = <{self.key}
ssl_dh =
mail_location = maildir:{where}/mail
auth_mechanisms = plain
passdb {{
  driver = passwd-file
  args = {users}
}}
userdb {{
  driver = static
  args = uid={os.getuid()} gid={os.getgid()} home={where}/home
}}
namespace inbox {{
  inbox = yes
  separator = /
  mailbox Sent {{
    special_use = \\Sent
    auto = subscribe
  }}
  mailbox Drafts {{
    special_use = \\Drafts
    auto = subscribe
  }}
  mailbox Trash {{
    special_use = \\Trash
    auto = subscribe
  }}
  mailbox Archive {{
    special_use = \\Archive
    auto = subscribe
  }}
}}
service anvil {{
  chroot =
}}
service imap-login {{
  chroot =
  inet_listener imap {{
    port = 0
  }}
  inet_listener imaps {{
    port = {self.port}
    ssl = yes
  }}
}}
service imap {{
  vsz_limit = 0
}}
service stats {{
  chroot =
}}
""")
        self.p = subprocess.Popen([self.program, "-F", "-c", str(conf)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.where = where
        for _ in range(100):
            try:
                import imaplib
                c = imaplib.IMAP4_SSL("127.0.0.1", self.port, ssl_context=ssl._create_unverified_context(), timeout=5)
                break
            except OSError:
                if self.p.poll() is not None:
                    raise RuntimeError(self.p.stderr.read().decode())
                time.sleep(0.1)
        else:
            raise RuntimeError("Dovecot does not answer: " + self.log())
        c.authenticate("PLAIN", lambda _: ("\0%s\0%s" % (USER, PASSWORD)).encode("utf-8"))
        for i, m in reversed(list(enumerate(mail))):
            c.append("INBOX", None if i < 3 else "(\\Seen)", imaplib.Time2Internaldate(m["Date"].datetime), bytes(m))
        c.logout()

    def log(self):
        f = self.where / "log"
        return f.read_text("utf-8", "replace") if f.exists() else ""

    def close(self):
        self.p.terminate()
        self.p.wait(10)


if __name__ == "__main__":
    at = Path(sys.argv[1])
    shutil.rmtree(at, ignore_errors=True)
    at.mkdir(parents=True)
    imap = Imap(at / "imap", letters()) if Imap.program else None
    smtp = Smtp(imap and imap.cert, imap and imap.key)
    print("imap", imap and imap.port, "smtp", smtp.port, flush=True)
    sys.stdin.readline()
    for sent in smtp.got:
        print(sent)
    smtp.close()
    if imap:
        imap.close()
