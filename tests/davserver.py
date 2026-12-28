"""A server for calendars and address books on 127.0.0.1, as much of CalDAV and CardDAV as dn uses, and strict about it.

It also stands in for the sign-in pages of Google and Microsoft and for Microsoft Graph. Nothing here leaves this computer.
"""

import base64
import hashlib
import http.server
import json
import re
import threading
import urllib.parse
import xml.etree.ElementTree as ET

D, C, P, S = "{DAV:}", "{urn:ietf:params:xml:ns:caldav}", "{urn:ietf:params:xml:ns:carddav}", "{http://calendarserver.org/ns/}"
SPACES = 'xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:P="urn:ietf:params:xml:ns:carddav" xmlns:S="http://calendarserver.org/ns/"'


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def md5(s):
    return hashlib.md5(s.encode()).hexdigest()


class Server:
    USER, PASSWORD = "anna", "geheim ü"

    def __init__(self, digest=False):
        self.digest, self.log, self.bearer = digest, [], None
        self.number = 0
        self.lists = {}  # path -> dict(name, kind, items {name: (etag, text)}, ro, comps)
        self.refuse_report = self.no_etag = False
        self.add("/dav/cal/anna/work/", "Work")
        self.add("/dav/cal/anna/home/", "Home & garden")
        self.add("/dav/card/anna/friends/", "Friends", "addressbook")
        # Microsoft
        self.graph = {"calendars": [{"id": "CAL1=", "name": "Calendar", "canEdit": True}], "events": {}, "todo": {}, "contacts": {}}
        self.codes, self.refresh, self.token = {}, {"good-refresh"}, "token-1"
        self.forms = []
        handler = type("H", (Handler,), {"s": self})
        self.http = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.url = "http://127.0.0.1:%d" % self.http.server_port
        threading.Thread(target=self.http.serve_forever, daemon=True).start()

    def close(self):
        self.http.shutdown()
        self.http.server_close()

    def add(self, path, name, kind="calendar", ro=False, comps=("VEVENT", "VTODO")):
        self.lists[path] = {"name": name, "kind": kind, "items": {}, "ro": ro, "comps": comps}
        return self.lists[path]

    def items(self, path):
        return self.lists[path]["items"]

    def put(self, path, name, text):
        self.number += 1
        self.items(path)[name] = ('"%d"' % self.number, text)

    def mark(self, path):
        return md5(repr(sorted((k, v[0]) for k, v in self.items(path).items())))


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    s = None

    def log_message(self, *a):
        pass

    def handle_one_request(self):
        try:
            super().handle_one_request()
        except ConnectionError:
            self.close_connection = True

    def say(self, status, body="", kind="text/plain", **head):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(status)
        for k, v in head.items():
            self.send_header(k.replace("_", "-"), v)
        if status != 204:
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if status != 204:
            self.wfile.write(body)

    def let_in(self):
        a = self.headers.get("Authorization", "")
        if self.s.bearer:
            if a == "Bearer " + self.s.bearer:
                return True
            self.say(401, WWW_Authenticate="Bearer")
            return False
        if self.s.digest:
            f = dict(re.findall(r'(\w+)="?([^",]+)"?', a[7:])) if a.startswith("Digest ") else {}
            want = md5(
                "%s:%s:%s:%s:%s:%s"
                % (
                    md5("%s:here:%s" % (self.s.USER, self.s.PASSWORD)),
                    "n0nce",
                    f.get("nc"),
                    f.get("cnonce"),
                    "auth",
                    md5("%s:%s" % (self.command, self.path)),
                )
            )
            if f.get("response") == want and f.get("uri") == self.path and f.get("opaque") == "op":
                return True
            self.say(401, WWW_Authenticate='Digest realm="here", nonce="n0nce", qop="auth,auth-int", opaque="op", algorithm=MD5')
            return False
        if a == "Basic " + base64.b64encode(("%s:%s" % (self.s.USER, self.s.PASSWORD)).encode()).decode():
            return True
        self.say(401, WWW_Authenticate='Basic realm="here"')
        return False

    def any(self):
        n = int(self.headers.get("Content-Length") or 0)
        self.body = self.rfile.read(n).decode()
        self.s.log.append((self.command, self.path, dict(self.headers), self.body))
        path = urllib.parse.unquote(self.path.split("?")[0])
        if path.startswith("/.well-known/"):
            return self.say(301, Location="/dav/")
        if path in ("/token", "/common/oauth2/v2.0/token"):
            return self.give_token()
        if path.startswith("/v1.0/"):
            return self.graph(path[5:])
        if path.startswith("/feed/"):
            return self.say(200, self.s.feed, "text/calendar") if hasattr(self.s, "feed") else self.say(404)
        if not self.let_in():
            return None
        do = getattr(self, "on_" + self.command.lower(), None)
        return do(path) if do else self.say(405)

    do_GET = do_PUT = do_DELETE = do_PROPFIND = do_REPORT = do_POST = do_PATCH = any

    # ---- CalDAV and CardDAV

    def props(self, path):
        l = self.s.lists.get(path)
        if l is None:
            p = {D + "resourcetype": "<D:collection/>", D + "current-user-principal": "<D:href>/dav/who/anna/</D:href>"}
            if path == "/dav/who/anna/":
                p[C + "calendar-home-set"] = "<D:href>/dav/cal/anna/</D:href>"
                p[P + "addressbook-home-set"] = "<D:href>/dav/card/anna/</D:href>"
            return p
        may = "<D:privilege><D:read/></D:privilege>" + ("" if l["ro"] else "<D:privilege><D:write/></D:privilege>")
        p = {D + "displayname": esc(l["name"]), D + "current-user-privilege-set": may, S + "getctag": self.s.mark(path)}
        p[D + "resourcetype"] = "<D:collection/>" + ("<C:calendar/>" if l["kind"] == "calendar" else "<P:addressbook/>")
        if l["kind"] == "calendar":
            p[C + "supported-calendar-component-set"] = "".join('<C:comp name="%s"/>' % c for c in l["comps"])
        return p

    def one(self, href, props, wanted):
        good, bad = "", ""
        for w in wanted:
            tag = w.replace(D, "D:").replace(C, "C:").replace(P, "P:").replace(S, "S:")
            if w in props:
                good += "<%s>%s</%s>" % (tag, props[w], tag)
            else:
                bad += "<%s/>" % tag
        out = "<D:response><D:href>%s</D:href>" % esc(urllib.parse.quote(href))
        if good:
            out += "<D:propstat><D:prop>%s</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>" % good
        if bad:
            out += "<D:propstat><D:prop>%s</D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>" % bad
        return out + "</D:response>"

    def many(self, all_):
        self.say(
            207,
            '<?xml version="1.0" encoding="utf-8"?>\n<D:multistatus %s>%s</D:multistatus>' % (SPACES, "".join(all_)),
            "application/xml; charset=utf-8",
        )

    def on_propfind(self, path):
        wanted = [e.tag for e in ET.fromstring(self.body).find(D + "prop")]
        known = path in self.s.lists or path in ("/dav/", "/dav/who/anna/", "/dav/cal/anna/", "/dav/card/anna/")
        if not known:
            return self.say(404)
        out = [self.one(path, self.props(path), wanted)]
        if self.headers.get("Depth") == "1":
            if path in self.s.lists:
                out += [
                    self.one(path + n, {D + "getetag": esc(e), D + "resourcetype": ""}, wanted) for n, (e, _) in self.s.items(path).items()
                ]
            else:
                out += [self.one(p, self.props(p), wanted) for p in self.s.lists if p.startswith(path)]
        return self.many(out)

    def on_report(self, path):
        if self.s.refuse_report:
            return self.say(501)
        root = ET.fromstring(self.body)
        l = self.s.lists[path]
        assert root.tag == (C + "calendar-multiget" if l["kind"] == "calendar" else P + "addressbook-multiget"), root.tag
        wanted = [e.tag for e in root.find(D + "prop")]
        out = []
        for h in root.findall(D + "href"):
            p = urllib.parse.unquote(h.text)
            e, t = l["items"].get(p[len(path) :], (None, None))
            if e is None:
                out.append("<D:response><D:href>%s</D:href><D:status>HTTP/1.1 404 Not Found</D:status></D:response>" % esc(h.text))
            else:
                out.append(
                    self.one(
                        p, {D + "getetag": esc(e), (C + "calendar-data" if l["kind"] == "calendar" else P + "address-data"): esc(t)}, wanted
                    )
                )
        return self.many(out)

    def where(self, path):
        folder, _, name = path.rpartition("/")
        return self.s.lists.get(folder + "/"), folder + "/", name

    def on_get(self, path):
        l, _, name = self.where(path)
        if l is None or name not in l["items"]:
            return self.say(404)
        return self.say(200, l["items"][name][1], ETag=l["items"][name][0])

    def on_put(self, path):
        l, folder, name = self.where(path)
        if l is None or l["ro"]:
            return self.say(403)
        now = l["items"].get(name)
        if self.headers.get("If-None-Match") == "*" and now or self.headers.get("If-Match", now and now[0]) != (now and now[0]):
            return self.say(412)
        uids = {u.strip() for u in re.findall(r"^UID:(.*)$", self.body, re.M)}
        if len(uids) != 1 or "METHOD:" in self.body:
            return self.say(403)
        self.s.put(folder, name, self.body)
        head = {} if self.s.no_etag else {"ETag": l["items"][name][0]}
        return self.say(204 if now else 201, **head)

    def on_delete(self, path):
        l, _, name = self.where(path)
        if l is None or name not in l["items"]:
            return self.say(404)
        if self.headers.get("If-Match", l["items"][name][0]) != l["items"][name][0]:
            return self.say(412)
        del l["items"][name]
        return self.say(204)

    # ---- signing in, as the browser sees it: `press` in the test

    def give_token(self):
        f = dict(urllib.parse.parse_qsl(self.body))
        self.s.forms.append(f)
        if f["grant_type"] == "refresh_token":
            ok = f["refresh_token"] in self.s.refresh
        else:
            want = self.s.codes.pop(f["code"], None)
            proof = base64.urlsafe_b64encode(hashlib.sha256(f["code_verifier"].encode()).digest()).rstrip(b"=").decode()
            ok = (
                want is not None
                and want["code_challenge"] == proof
                and want["redirect_uri"] == f["redirect_uri"]
                and want["client_id"] == f["client_id"]
            )
        if not ok:
            return self.say(400, json.dumps({"error": "invalid_grant", "error_description": "That is over"}), "application/json")
        self.s.refresh.add("new-refresh")
        return self.say(
            200, json.dumps({"access_token": self.s.token, "refresh_token": "new-refresh", "expires_in": 3600}), "application/json"
        )

    # ---- Microsoft

    def graph(self, path):
        g = self.s.graph
        js = lambda s, v="": self.say(s, json.dumps(v) if v != "" else "", "application/json")
        if self.headers.get("Authorization") != "Bearer " + self.s.token:
            return js(401, {"error": {"code": "InvalidAuthenticationToken"}})
        if 'outlook.timezone="UTC"' not in self.headers.get("Prefer", ""):
            return js(400)
        for front, where, many in (
            ("/me/calendars/CAL1=/events", "events", True),
            ("/me/events/", "events", False),
            ("/me/todo/lists/T1/tasks", "todo", None),
            ("/me/contacts", "contacts", None),
        ):
            if not path.startswith(front):
                continue
            id_ = path[len(front) :].strip("/")
            if self.command == "GET" and not id_:
                l = list(g[where].values())
                if where == "events" and "page=2" not in self.path and len(l) > 1:
                    return js(200, {"value": l[:1], "@odata.nextLink": self.s.url + "/v1.0" + path + "?page=2"})
                return js(200, {"value": l[1:] if "page=2" in self.path else l})
            if self.command == "GET":
                return js(200, g[where][id_])
            if self.command == "POST":
                self.s.number += 1
                id_ = "ID%d=" % self.s.number
                v = {"id": id_, "iCalUId": "uid-" + id_, "type": "singleInstance"}
            elif id_ not in g[where]:
                return js(404)
            elif self.headers.get("If-Match") not in (None, g[where][id_]["@odata.etag"]):
                return js(412)
            else:
                v = g[where][id_]
            if self.command == "DELETE":
                del g[where][id_]
                return self.say(204)
            self.s.number += 1
            v = dict(v, **json.loads(self.body))
            v["@odata.etag"] = 'W/"%d"' % self.s.number
            g[where][id_] = v
            return js(201 if self.command == "POST" else 200, v)
        if path == "/me/calendars":
            return js(200, {"value": g["calendars"]})
        if path == "/me/todo/lists":
            return js(200, {"value": [{"id": "T1", "displayName": "Tasks"}]})
        if path == "/me/contactFolders":
            return js(200, {"value": []})
        return js(404)
