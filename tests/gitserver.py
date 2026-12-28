"""A server for repositories, over HTTP: the program `git http-backend` behind a name and a password."""

import base64
import http.server
import os
import subprocess
import threading


class Server:
    NAME, PASSWORD = "anna", "s3cret: pass"

    def __init__(self, root):
        me = self
        self.asked = []
        self.moved = False

        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def do_GET(self):
                n = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(n)
                path, _, query = self.path.partition("?")
                me.asked.append((self.command, self.path))
                if path.startswith("/old/"):
                    return self.reply(301, [("Location", me.url + self.path[4:])], b"")
                want = "Basic " + base64.b64encode(("%s:%s" % (me.NAME, me.PASSWORD)).encode()).decode()
                if self.headers.get("Authorization") != want:
                    return self.reply(401, [("WWW-Authenticate", 'Basic realm="x"')], b"")
                env = dict(
                    os.environ, GIT_PROJECT_ROOT=str(root), GIT_HTTP_EXPORT_ALL="1", REQUEST_METHOD=self.command, PATH_INFO=path, QUERY_STRING=query,
                    CONTENT_TYPE=self.headers.get("Content-Type", ""), CONTENT_LENGTH=str(n), REMOTE_USER=me.NAME, REMOTE_ADDR="127.0.0.1",
                )  # fmt: skip
                out = subprocess.run(["git", "http-backend"], input=body, capture_output=True, env=env).stdout
                head, _, body = out.partition(b"\r\n\r\n")
                head = [tuple(x.strip() for x in l.split(":", 1)) for l in head.decode().splitlines()]
                status = next((int(v.split()[0]) for k, v in head if k == "Status"), 200)
                self.reply(status, [h for h in head if h[0] != "Status"], body)

            do_POST = do_GET

            def reply(self, status, head, body):
                self.send_response(status)
                for k, v in head:
                    self.send_header(k, v)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.url = "http://127.0.0.1:%d" % self.s.server_port
        threading.Thread(target=self.s.serve_forever, daemon=True).start()

    def close(self):
        self.s.shutdown()
        self.s.server_close()