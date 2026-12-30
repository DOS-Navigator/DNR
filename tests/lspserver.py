"""A language server for the tests. Its language, boat, has `def NAME` and uses of names; a line with `leak` is wrong.

It is slow on purpose where that matters: `python lspserver.py LOG [slow|dead]`."""

import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

LOG, HOW = Path(sys.argv[1]), (sys.argv[2:] or [""])[0]
texts, versions = {}, {}
root = Path(".")
next_id = 100


def send(m):
    b = json.dumps(dict(m, jsonrpc="2.0"), ensure_ascii=False).encode()
    sys.stdout.buffer.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
    sys.stdout.buffer.flush()


def read():
    size = 0
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            sys.exit(1)
        if not line.strip():
            break
        if line.lower().startswith(b"content-length:"):
            size = int(line.split(b":")[1])
    return json.loads(sys.stdin.buffer.read(size))


def ask(method, params):
    """The answer is only looked for in the log"""
    global next_id
    next_id += 1
    send({"id": next_id, "method": method, "params": params})


def log(*a):
    with LOG.open("a", encoding="utf-8") as f:
        f.write(" ".join(map(str, a)) + "\n")


def path(uri):
    return Path(urllib.request.url2pathname(urllib.parse.urlparse(uri).path)).resolve()


def u16(s):
    return len(s.encode("utf-16-le")) // 2


def span(line, text, a, b):
    return {"start": {"line": line, "character": u16(text[:a])}, "end": {"line": line, "character": u16(text[:b])}}


def every():
    """All files of the project, the open ones as they are in the editor"""
    out = {p.resolve(): p.read_text("utf-8") for p in sorted(root.rglob("*.boat"))}
    return {**out, **{path(u): t for u, t in texts.items()}}


def spots(name, only_def=False):
    for p, t in every().items():
        for i, l in enumerate(t.splitlines()):
            for m in re.finditer(r"\b%s\b" % re.escape(name), l):
                if not only_def or l[: m.start()].endswith("def "):
                    yield p, i, l, m


def word_at(p):
    l = texts[p["textDocument"]["uri"]].splitlines()[p["position"]["line"]]
    n = len(l.encode("utf-16-le")[: 2 * p["position"]["character"]].decode("utf-16-le"))
    return next((m[0] for m in re.finditer(r"\w+", l) if m.start() <= n <= m.end()), "")


def check(uri):
    out = []
    for i, l in enumerate(texts[uri].splitlines()):
        for w, grade in (("leak", 1), ("rust", 2)):
            for m in re.finditer(w, l):
                out.append({"range": span(i, l, m.start(), m.end()), "severity": grade, "source": "boat", "message": "The hull has a %s" % w, "data": w})
    send({"method": "textDocument/publishDiagnostics", "params": {"uri": uri, "diagnostics": out}})


def answer(method, p):
    global root
    uri = p.get("textDocument", {}).get("uri") if isinstance(p, dict) else None
    if method == "initialize":
        if HOW == "slow":
            time.sleep(1.5)
        root = path(p["rootUri"])
        log("root", root)
        return {"capabilities": {
            "textDocumentSync": 1, "hoverProvider": True, "definitionProvider": True, "referencesProvider": True, "workspaceSymbolProvider": True,
            "documentFormattingProvider": True, "renameProvider": True, "codeActionProvider": {"resolveProvider": True},
            "executeCommandProvider": {"commands": ["paint"]}, "completionProvider": {"resolveProvider": True, "triggerCharacters": ["."]},
        }}  # fmt: skip
    if method == "textDocument/hover":
        w = word_at(p)
        return {"contents": {"kind": "markdown", "value": "```boat\ndef %s\n```\n---\nA **part** of the [boat](http://example.org)" % w}} if w else None
    if method == "textDocument/definition":
        return [{"targetUri": f.as_uri(), "targetRange": span(i, l, 0, len(l)), "targetSelectionRange": span(i, l, m.start(), m.end())} for f, i, l, m in spots(word_at(p), True)]
    if method == "textDocument/references":
        return [{"uri": f.as_uri(), "range": span(i, l, m.start(), m.end())} for f, i, l, m in spots(word_at(p))]
    if method == "workspace/symbol":
        return [
            {"name": m[1], "kind": 12, "location": {"uri": f.as_uri(), "range": span(i, l, m.start(1), m.end(1))}}
            for f, t in every().items() for i, l in enumerate(t.splitlines()) for m in re.finditer(r"def (\w+)", l) if p["query"].lower() in m[1].lower()
        ]  # fmt: skip
    if method == "textDocument/completion":
        if HOW == "slow":
            time.sleep(1)
        names = sorted({m[1] for t in every().values() for m in re.finditer(r"def (\w+)", t)})
        return {"isIncomplete": False, "items": [{"label": n, "kind": 3, "detail": "a part"} for n in names] + [{"label": "anchor", "kind": 9, "insertText": "anchor()", "data": 1}]}
    if method == "completionItem/resolve":
        if p.get("data") == 1:
            p["additionalTextEdits"] = [{"range": span(0, "", 0, 0), "newText": "use anchor\n"}]
        return p
    if method == "textDocument/formatting":
        out = []
        for i, l in enumerate(texts[uri].splitlines()):
            out += [{"range": span(i, l, m.start(), m.end()), "newText": " "} for m in re.finditer("  +", l)]
        return out
    if method == "textDocument/rename":
        if not re.fullmatch(r"\w+", p["newName"]):
            raise ValueError("This is no name")
        by = {}
        for f, i, l, m in spots(word_at(p)):
            by.setdefault(f, []).append({"range": span(i, l, m.start(), m.end()), "newText": p["newName"]})
        return {"documentChanges": [{"textDocument": {"uri": f.as_uri(), "version": None}, "edits": e} for f, e in by.items()]}
    if method == "textDocument/codeAction":
        out = [{"title": "Paint it", "kind": "refactor", "command": {"title": "", "command": "paint", "arguments": [uri]}}]
        for d in p["context"]["diagnostics"]:
            out.append({"title": "Mend the " + d["data"], "kind": "quickfix", "data": [uri, d["range"]]})
        return out
    if method == "codeAction/resolve":
        u, r = p["data"]
        p["edit"] = {"changes": {u: [{"range": r, "newText": "tight"}]}}
        return p
    if method == "workspace/executeCommand":
        ask("workspace/applyEdit", {"edit": {"changes": {p["arguments"][0]: [{"range": span(0, "", 0, 0), "newText": "# painted\n"}]}}})
        return None
    if method == "shutdown":
        return None
    raise ValueError("What is " + method)


while True:
    m = read()
    method, p = m.get("method"), m.get("params") or {}
    if method is None:
        log("answer", json.dumps(m.get("result")))
        continue
    log(method)
    if "id" in m:
        try:
            send({"id": m["id"], "result": answer(method, p)})
        except ValueError as e:
            send({"id": m["id"], "error": {"code": -32602, "message": str(e)}})
    elif method == "initialized":
        ask("workspace/configuration", {"items": [{"section": "boat"}, {}]})
        ask("window/workDoneProgress/create", {"token": 7})
        send({"method": "$/progress", "params": {"token": 7, "value": {"kind": "begin", "title": "Reading", "percentage": 40}}})
        if HOW == "dead":
            print("The boat has sunk", file=sys.stderr, flush=True)
            os._exit(3)
        send({"method": "$/progress", "params": {"token": 7, "value": {"kind": "end"}}})
    elif method == "textDocument/didOpen":
        d = p["textDocument"]
        log("language", d["languageId"])
        texts[d["uri"]], versions[d["uri"]] = d["text"], d["version"]
        check(d["uri"])
    elif method == "textDocument/didChange":
        u = p["textDocument"]["uri"]
        assert p["textDocument"]["version"] > versions[u]
        texts[u], versions[u] = p["contentChanges"][-1]["text"], p["textDocument"]["version"]
        check(u)
    elif method == "textDocument/didClose":
        del texts[p["textDocument"]["uri"]]
        send({"method": "textDocument/publishDiagnostics", "params": {"uri": p["textDocument"]["uri"], "diagnostics": []}})
    elif method == "exit":
        sys.exit(0)
