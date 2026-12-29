"""An SSH server for the tests: the sshd of this system, on 127.0.0.1 only, with keys that are made for one test and thrown away."""
import os
import shutil
import socket
import subprocess
import threading
import time
from pathlib import Path

WIN = os.name == "nt"
MSYS = Path(r"C:\msys64\usr")
if WIN:
    SSHD, KEYGEN, SFTP = MSYS / "bin" / "sshd.exe", MSYS / "bin" / "ssh-keygen.exe", MSYS / "lib" / "ssh" / "sftp-server.exe"
else:
    SSHD = Path(shutil.which("sshd") or "/usr/sbin/sshd")
    KEYGEN = Path(shutil.which("ssh-keygen") or "/usr/bin/ssh-keygen")
    SFTP = next((p for p in map(Path, ("/usr/lib/openssh/sftp-server", "/usr/libexec/openssh/sftp-server", "/usr/libexec/sftp-server", "/usr/lib/ssh/sftp-server")) if p.exists()), Path("/none"))
ENV = {**os.environ, "PATH": str(MSYS / "bin") + ";" + os.environ["PATH"]} if WIN else None


def here():
    """Whether this computer has what is needed; sshd as root wants a folder that only root can make"""
    return SSHD.exists() and KEYGEN.exists() and SFTP.exists() and (WIN or os.getuid() != 0 or Path("/run/sshd").exists())


def there(p):
    """A path as the server sees it"""
    if not WIN:
        return str(p)
    return subprocess.check_output([str(MSYS / "bin" / "cygpath.exe"), "-u", str(p)], text=True, encoding="utf-8", env=ENV).strip()


def me():
    return subprocess.check_output([str(MSYS / "bin" / "id.exe") if WIN else "id", "-un"], text=True, env=ENV).strip()


def key(p, kind="ed25519", phrase=""):
    for q in (p, Path(str(p) + ".pub")):
        q.unlink(missing_ok=True)
    subprocess.run([str(KEYGEN), "-q", "-t", kind, "-N", phrase, "-C", "test", "-f", str(p)], check=True, env=ENV)


class Server:
    """Files in `base`; base/ssh is what ~/.ssh is for others"""

    def __init__(self, base):
        self.base, self.ssh = Path(base), Path(base) / "ssh"
        self.ssh.mkdir(parents=True)
        self.ssh.chmod(0o700)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.host = self.base / "host"
        key(self.host)
        key(self.ssh / "id_ed25519")
        shutil.copy(self.ssh / "id_ed25519.pub", self.base / "allowed")
        self.address = "%s@127.0.0.1:%d" % (me(), self.port)
        (self.base / "conf").write_text("Port %d\nListenAddress 127.0.0.1\nHostKey %s\nAuthorizedKeysFile %s\nStrictModes no\nPidFile none\n"
                                        "PasswordAuthentication no\nKbdInteractiveAuthentication no\nSubsystem sftp %s\n"
                                        % (self.port, there(self.host), there(self.base / "allowed"), there(SFTP)), newline="\n")
        self.p = None
        self.start()

    def start(self):
        self.log = open(self.base / "log", "ab")
        self.p = subprocess.Popen([str(SSHD), "-D", "-e", "-f", there(self.base / "conf")], stdin=subprocess.DEVNULL, stdout=self.log, stderr=self.log, env=ENV)
        for _ in range(200):
            try:
                socket.create_connection(("127.0.0.1", self.port), 1).close()
                return
            except OSError:
                time.sleep(0.05)
        raise AssertionError("sshd did not start: " + (self.base / "log").read_text(errors="replace"))

    def close(self):
        """Its sessions end when the programs that called hang up"""
        if self.p:
            self.p.terminate()
            self.p.wait()
            self.log.close()
            self.p = None


class Wire:
    """A line to a port of this computer that can be cut in the middle of the work"""

    def __init__(self, port):
        self.to, self.ends = port, []
        self.door = socket.create_server(("127.0.0.1", 0))
        self.port = self.door.getsockname()[1]
        threading.Thread(target=self.wait, daemon=True).start()

    def wait(self):
        try:
            while True:
                a = self.door.accept()[0]
                b = socket.create_connection(("127.0.0.1", self.to))
                self.ends += [a, b]
                for x, y in ((a, b), (b, a)):
                    threading.Thread(target=self.carry, args=(x, y), daemon=True).start()
        except OSError:
            pass

    def carry(self, a, b):
        try:
            while data := a.recv(65536):
                b.sendall(data)
        except OSError:
            pass
        for x in (a, b):
            try:
                x.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def cut(self):
        try:                                      # on Linux, close alone leaves the waiting accept one more caller
            self.door.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.door.close()
        for x in self.ends:
            try:
                x.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            x.close()
        self.ends = []
