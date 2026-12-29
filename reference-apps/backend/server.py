#!/usr/bin/env python3
"""Marlpost's servers: configuration, files, help pages, the API and the update channel, in one program.

  server.py <address> <site folder> <certificate> <key> [domain]

Keeps everything in memory. Listens on ports 80, 443 and 5222 of the one address it's given.
"""
from __future__ import annotations

import base64
import hashlib
import html
import json
import os
import re
import secrets
import socketserver
import ssl
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

ADDRESS, SITE = sys.argv[1], Path(sys.argv[2])
DOMAIN = sys.argv[5] if len(sys.argv) > 5 else "marlpost.example"
PORTS = [int(x) for x in os.environ.get("MARLPOST_PORTS", "80,443,5222").split(",")]
LOCK = threading.Lock()
SESSIONS: dict[str, dict] = {}
PARCELS = [
    {"id": "MP-2048-7731", "title": "Walking boots", "state": "Out for delivery", "address": "Unit 4, 12 Quay Lane"},
    {"id": "MP-2051-0098", "title": "Coffee beans", "state": "Sorting centre", "address": "Unit 4, 12 Quay Lane"},
    {"id": "MP-1983-0042", "title": "Desk lamp", "state": "At the depot", "address": "Unit 4, 12 Quay Lane"},
]
NOTICES = ["MP-2048-7731 is four stops away", "MP-1983-0042 is ready to collect until Friday", "MP-2051-0098 left the sorting centre"]
STYLE = "<meta name=viewport content='width=device-width'><style>body{font:17px/1.5 system-ui;margin:20px;color:#123}h1{color:#0b5563}</style>"


def file(name: str) -> bytes:
    return (SITE / "m" / name).read_bytes()


def config(app: str) -> dict:
    def item(name: str) -> dict:
        b = file(name)
        return {"version": name.split("-")[1].rsplit(".", 1)[0], "url": f"https://static.{DOMAIN}/m/{name}", "sha256": hashlib.sha256(b).hexdigest()}
    out: dict = {"rev": 12, "notice": "", "region": "NE"}
    if app == "ios":
        out["rules"] = item("rules-5.1.js")
        out["prices"] = item("prices-7.0.json") | {"sig": file("prices-7.0.sig").decode()}
        out["help"] = f"http://help.{DOMAIN}/app"
    else:
        out["offers"] = item("offers-3.2.zip")
        out["labels"] = item("labels-2.0.zip") | {"sig": file("labels-2.0.sig").decode()}
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version, sys_version = "marlpost", ""
    timeout = 30

    def log_message(self, fmt, *args):
        print(f"{time.strftime('%H:%M:%S')} {self.command} {self.headers.get('Host', '?') if hasattr(self, 'headers') else '?'}{urlsplit(self.path).path if hasattr(self, 'path') else ''} {args[1] if len(args) > 1 else ''}", flush=True)

    def answer(self, code: int, body: bytes | dict = b"", kind: str = "application/json", **more: str):
        b = json.dumps(body).encode() if isinstance(body, dict) else body
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(b)))
        for k, v in more.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(b)

    def page(self, title: str, text: str):
        self.answer(200, f"<!doctype html><html><head><title>{title}</title>{STYLE}</head><body><h1>{title}</h1>{text}</body></html>".encode(), "text/html; charset=utf-8")

    def do_GET(self):
        self.route(None)

    def do_POST(self):
        n = min(int(self.headers.get("Content-Length") or 0), 2_000_000)
        self.route(self.rfile.read(n))

    def route(self, body: bytes | None):
        u, secure = urlsplit(self.path), isinstance(self.connection, ssl.SSLSocket)
        name = (self.headers.get("Host") or "").split(":")[0].lower().removesuffix("." + DOMAIN)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if name == "cfg" and u.path == "/v2/config":
                return self.answer(200, config(q.get("app", "android")), Cache_Control="no-store")
            if name == "help":
                return self.page("Help", "<p>Most parcels arrive between 9 am and 6 pm.</p><p>To send something back, print a return label in the app.</p><p>Questions? Write to us from the app.</p>")
            if not secure:
                return self.answer(301, b"", Location=f"https://{name}.{DOMAIN}{u.path}") if name in ("www", "offers") else self.answer(404)
            if name == "static" and re.fullmatch(r"/m/[a-z]+-[\d.]+\.(zip|js|json)", u.path) and (SITE / u.path[1:]).is_file():
                kind = {"zip": "application/zip", "js": "text/javascript", "json": "application/json"}[u.path.rsplit(".", 1)[1]]
                return self.answer(200, file(u.path[3:]), kind)
            if name == "offers":
                return self.page("Offers", "<p>Send three parcels back, pay for two.</p><p>Lockers at 40 more stations.</p>")
            if name == "www":
                return self.www(u.path, q)
            if name == "metrics" and u.path == "/v1/events":
                return self.answer(204)
            if name == "api":
                return self.api(u.path, body)
        except (BrokenPipeError, ConnectionResetError):
            return None
        except Exception as e:  # noqa: BLE001
            print("problem:", type(e).__name__, flush=True)
            return self.answer(500, {"error": "try again"})
        self.answer(404)

    def www(self, path: str, q: dict):
        """Our site. /app opens the app at a screen, as links in our mails do."""
        if path == "/app":
            to = q.get("link", "")
            if not to.startswith("marlpost://"):
                return self.answer(400)
            return self.page("Open Marlpost", f"<p><a href=\"{html.escape(to)}\">Open in the app</a></p>")
        return self.page("Marlpost", "<p>Parcels, without the wait.</p>")

    def api(self, path: str, body: bytes | None):
        data = json.loads(body) if body else {}
        if path == "/v1/session" and body:
            token, push = secrets.token_urlsafe(32), base64.b64encode(secrets.token_bytes(32)).decode()
            key = serialization.load_der_public_key(base64.b64decode(data["key"]))
            if not isinstance(key, ec.EllipticCurvePublicKey):
                return self.answer(400, {"error": "key"})
            with LOCK:
                SESSIONS[token] = {"key": key, "balance": 240, "history": [], "seen": set()}
                while len(SESSIONS) > 500:
                    SESSIONS.pop(next(iter(SESSIONS)))
            return self.answer(200, {"token": token, "push_key": push, "name": "guest-" + secrets.token_hex(3)})
        s = SESSIONS.get((self.headers.get("Authorization") or "").removeprefix("Bearer "))
        if not s:
            return self.answer(401, {"error": "sign in again"})
        if path == "/v1/parcels":
            return self.answer(200, {"parcels": PARCELS})
        if path == "/v1/credits":
            return self.answer(200, {"balance": s["balance"], "history": s["history"][:20]})
        if path == "/v1/friends" and body:
            return self.answer(200, {"found": min(2, len(data.get("people", [])))})
        if path == "/v1/credits/gift" and body:
            # A token alone isn't enough to move credits: the phone's own key signs each request
            try:
                s["key"].verify(base64.b64decode(self.headers.get("X-Proof") or ""), body, ec.ECDSA(hashes.SHA256()))
            except (InvalidSignature, ValueError):
                return self.answer(403, {"error": "proof"})
            n, ref = int(data["amount"]), f"{data['ref']}/{data['ts']}"
            with LOCK:
                if abs(time.time() - data["ts"]) > 300 or ref in s["seen"] or not 0 < n <= s["balance"]:
                    return self.answer(409, {"error": "refused"})
                s["seen"].add(ref)
                s["balance"] -= n
                s["history"].insert(0, {"to": str(data["to"])[:60], "amount": n})
            return self.answer(200, {"ok": True, "id": secrets.token_hex(6)})
        self.answer(404)


class Updates(socketserver.StreamRequestHandler):
    timeout = 60

    def handle(self):
        try:
            self.rfile.readline(500)
            for i in range(100_000):
                line = {"type": "notice", "id": secrets.token_hex(4), "text": NOTICES[i % len(NOTICES)]}
                self.wfile.write((json.dumps(line) + "\n").encode())
                self.wfile.flush()
                time.sleep(float(os.environ.get("MARLPOST_EVERY", "25")))
        except OSError:
            pass


class Tcp(socketserver.ThreadingTCPServer):
    allow_reuse_address = daemon_threads = True


class Secure(ThreadingHTTPServer):
    """The handshake happens in the connection's own thread, so one slow phone doesn't hold up the rest."""
    def __init__(self, at, handler, context):
        super().__init__(at, handler)
        self.context = context

    def finish_request(self, request, client_address):
        request.settimeout(15)
        try:
            with self.context.wrap_socket(request, server_side=True) as s:
                self.RequestHandlerClass(s, client_address, self)
        except (ssl.SSLError, OSError):
            pass


def main():
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.minimum_version = ssl.TLSVersion.TLSv1_2
    c.load_cert_chain(sys.argv[3], sys.argv[4])
    servers = [ThreadingHTTPServer((ADDRESS, PORTS[0]), Handler), Secure((ADDRESS, PORTS[1]), Handler, c), Tcp((ADDRESS, PORTS[2]), Updates)]
    for s in servers[1:]:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    print(f"Marlpost for {DOMAIN} on {ADDRESS}, ports {PORTS}", flush=True)
    servers[0].serve_forever()


if __name__ == "__main__":
    main()
