"""Changes replies on their way to the lab's own phone, to show whether an app would notice.

Loaded by mitmdump with every capture. It does nothing until lab-mcp writes alter.json into the run
folder. What it can do is fixed, and none of it carries a payload:

  download  the same file with a note added to its archive: other bytes, identical code
  value     one value in a JSON reply
  page      a script in an HTML reply that lists which app functions a page can see, and calls none
  message   text in a readable raw or WebSocket message, replaced by a marker of the same length

It also answers for the lab's test page itself, so that never reaches a server. Requests are never
changed. Each change is noted in altered.jsonl by place and kind, without the values around it.
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import re
import time
import zipfile
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

PAGE_HOST = "example.com"  # reserved for documentation. Answered here; the request isn't passed on.
NOTE = b"LABTEST: bytes changed by the test lab, code unchanged"
# Lists objects an app added to the page (their functions are native code), then whether a planted
# file can be read. Only a file that starts with the lab's own marker is ever reported.
SCRIPT = """(function(){var R="https://example.com/testlab/@TOKEN@/report?d=",o=[],k,f,n;
function send(x){x.from="@FROM@";new Image().src=R+encodeURIComponent(JSON.stringify(x))}
for(k of Object.getOwnPropertyNames(window)){if(k==="chrome")continue;try{var v=window[k];if(!v||typeof v!=="object"||String(v)!=="[object Object]")continue;f=[];
for(n in v){if(typeof v[n]==="function"&&/native code|messageHandlers/.test(Function.prototype.toString.call(v[n])))f.push(n)}if(f.length)o.push({name:k,functions:f.slice(0,60)})}catch(e){}}
send({ran:true,origin:String(location.protocol),objects:o.slice(0,40)});
var p="@FILE@";if(p){try{var q=new XMLHttpRequest();q.open("GET","file://"+p);q.onload=function(){var t=String(q.responseText);
send({ran:true,file:t.indexOf("LABTEST-")===0?t.slice(0,48):""})};q.onerror=function(){send({ran:true,file:""})};q.send()}catch(e){send({ran:true,file:""})}}})();"""


def script(token: str, source: str, file: str = "") -> str:
    return SCRIPT.replace("@TOKEN@", token).replace("@FROM@", source).replace("@FILE@", file)


def changed_file(b: bytes, name: str = "") -> tuple[bytes, bool] | None:
    """The same archive with a note at its end, and whether a signature inside it would overlook that.
    A script gets the note as a comment on a line of its own."""
    if b[:4] != b"PK\x03\x04":
        if name.lower().endswith(".js") and b"\0" not in b:
            return b.rstrip(b"\n") + b"\n// " + NOTE + b"\n", False
        return None
    try:
        buf = io.BytesIO(b)
        with zipfile.ZipFile(buf) as z:
            signed = any(re.match(r"META-INF/[^/]+\.(RSA|DSA|EC)$", n, re.I) for n in z.namelist())
            end = z.start_dir
            old = z.comment
        at = b.rfind(b"PK\x05\x06")
        if at < end or len(b) != at + 22 + len(old):
            return None
        return b[:at + 20] + len(NOTE).to_bytes(2, "little") + NOTE, signed
    except (zipfile.BadZipFile, OSError, ValueError):
        return None


def hashes(b: bytes) -> dict[str, str]:
    return {n: hashlib.new(n, b).hexdigest() for n in ("md5", "sha1", "sha256")}


def put(doc, key: str, value) -> bool:
    """Set one value that's already there. Never adds one."""
    parts, at = key.split("."), doc
    for i, k in enumerate(parts):
        if isinstance(at, list) and k.isdigit() and int(k) < len(at):
            k = int(k)
        elif not (isinstance(at, dict) and k in at):
            return False
        if i == len(parts) - 1:
            at[k] = value
            return True
        at = at[k]
    return False


class Alter:
    def __init__(self) -> None:
        self.dir = Path(os.environ.get("LAB_RUN_DIR", "/nonexistent"))
        self.stamp = 0
        self.rules: dict = {}

    def now(self) -> dict:
        try:
            s = (self.dir / "alter.json").stat().st_mtime_ns
            if s != self.stamp:
                self.rules, self.stamp = json.loads((self.dir / "alter.json").read_text()), s
        except (OSError, ValueError):
            self.rules = {}
            self.stamp = 0
        return self.rules

    def note(self, **x) -> None:
        with (self.dir / "altered.jsonl").open("a") as f:
            f.write(json.dumps({"time": time.strftime("%H:%M:%S"), **x}) + "\n")

    def request(self, f) -> None:
        r = self.now()
        t = r.get("token")
        if not t or f.request.pretty_host != PAGE_HOST or not f.request.path.startswith("/testlab/"):
            return
        from mitmproxy import http
        u = urlsplit(f.request.path)
        if u.path == f"/testlab/{t}/report":
            try:
                got = json.loads(parse_qs(u.query).get("d", ["{}"])[0][:20000])
            except ValueError:
                got = {}
            if isinstance(got, dict):
                self.note(kind="report", **{k: got[k] for k in ("from", "ran", "origin", "objects", "file") if k in got})
            f.response = http.Response.make(204, b"", {"Access-Control-Allow-Origin": "*"})
        elif u.path == f"/testlab/{t}":
            self.note(kind="page_opened", in_app="; wv)" in f.request.headers.get("user-agent", ""))  # how Android marks a page inside an app
            f.response = http.Response.make(200, "<!doctype html><title>Test Lab</title><h1>LABTEST page</h1><p>A harmless page from the test lab.</p><script>"
                                            + script(t, "lab page", r.get("file", "")) + "</script>", {"Content-Type": "text/html"})
        else:
            f.response = http.Response.make(404, b"")

    def response(self, f) -> None:
        r = self.now()
        if not r or f.response.status_code != 200:
            return
        host, path = f.request.pretty_host.lower(), f.request.path.split("?")[0]
        place = f"{host}{path}"[:200]
        for c in r.get("changes", []):
            kind = c["kind"]
            if kind == "download":
                self.download(f, c, place)
            elif host != c["host"] or not path.startswith(c.get("path") or "/"):
                continue
            elif kind == "value":
                try:
                    doc = json.loads(f.response.get_text())
                except (ValueError, TypeError):
                    continue
                if put(doc, c["key"], c["value"]):
                    f.response.text = json.dumps(doc, ensure_ascii=False)
                    self.note(kind="value", place=place, key=c["key"])
            elif kind == "page" and "html" in f.response.headers.get("content-type", ""):
                f.response.text = (f.response.get_text(strict=False) or "") + "<script>" + script(r["token"], "changed page") + "</script>"
                self.note(kind="page", place=place, plain_http=f.request.scheme == "http")

    def download(self, f, c: dict, place: str) -> None:
        b = f.response.content or b""
        if place == c["from"]:
            if hashlib.md5(b).hexdigest() != c["old"]["md5"]:
                self.note(kind="download_skipped", place=place, why="not the file that was recorded before")
                return
            new = changed_file(b, place)
            if new:
                f.response.content = new[0]
                f.response.headers.pop("content-md5", None)
                self.note(kind="download", place=place, md5=c["new"]["md5"], sha256=c["new"]["sha256"], hash_updated=c["match_hash"], signed=new[1])
        elif c["match_hash"] and place == c["named_by"] and len(b) < 4_000_000:
            text, n = f.response.get_text(strict=False) or "", 0
            for k, old in c["old"].items():
                text, m = re.subn(old, lambda x, k=k: c["new"][k].upper() if x[0].isupper() else c["new"][k], text, flags=re.I)
                n += m
            if n:
                f.response.text = text
                self.note(kind="hash", place=place)

    def text(self, host: str, m) -> None:
        if m.from_client:
            return
        for c in self.now().get("changes", []):
            if c["kind"] == "message" and c["host"] == host:
                old = c["find"].encode()
                if old in m.content:
                    m.content = m.content.replace(old, b"LABTEST".ljust(len(old))[:len(old)])
                    self.note(kind="message", place=host)

    def tcp_message(self, f) -> None:
        a = f.server_conn.address
        if a:
            for h in (c["host"] for c in self.now().get("changes", []) if c["kind"] == "message"):
                if h in (a[0], f"{a[0]}:{a[1]}") or f"{a[0]}:{a[1]}" in self.now().get("addresses", {}).get(h, []):
                    self.text(h, f.messages[-1])
                    break

    def websocket_message(self, f) -> None:
        self.text(f.request.pretty_host.lower(), f.websocket.messages[-1])


addons = [Alter()]
