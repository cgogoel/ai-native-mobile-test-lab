"""Where the phone's own identifiers and the lab's markers end up: in the app's traffic, log and files.

The values are read from the test phone, held in memory while looking, and never written or returned.
What's reported is the kind of data and the place.
"""

from __future__ import annotations

import base64
import hashlib
import io
import re
import tarfile
from typing import Any
from urllib.parse import quote, urlsplit

import handoffs

MEMBER = 20_000_000


def forms(kind: str, v: str) -> dict[bytes, str]:
    """The ways a value is usually written: as it is, or hashed."""
    if kind == "location":
        # Coordinates get rounded, so three decimals (about 100 metres) is what's looked for
        return {v[: v.index(".") + 4].encode(): "plain"}
    plain = {v, v.lower(), v.upper(), quote(v, safe="")}
    if kind == "wifi_mac":
        plain |= {v.replace(":", "").lower(), v.replace(":", "").upper()}
    out: dict[bytes, str] = {x.encode(): "plain" for x in plain}
    if kind in ("contact", "message"):
        plain |= {v.replace(" ", "+"), v.replace(" ", "")}
        out |= {x.encode(): "plain" for x in plain}
    if kind != "marker":
        for x in {v, v.lower(), v.upper()}:
            for n in ("md5", "sha1", "sha256"):
                d = hashlib.new(n, x.encode())
                out |= {d.hexdigest().encode(): "hashed", d.hexdigest().upper().encode(): "hashed"}
            out[base64.b64encode(x.encode()).rstrip(b"=")] = "encoded"
    return out


class Finder:
    def __init__(self, values: dict[str, list[str]]) -> None:
        self.want = {f: (k, how) for k, vs in values.items() for v in vs if len(v) >= 6 for f, how in forms(k, v).items()}
        self.re = re.compile(b"|".join(re.escape(x) for x in sorted(self.want, key=len, reverse=True))) if self.want else None

    def find(self, b: bytes) -> set[tuple[str, str]]:
        return {self.want[m[0]] for m in self.re.finditer(b)} if self.re else set()


def traffic(entries: list[dict[str, Any]], f: Finder, background: re.Pattern[str]) -> list[dict[str, Any]]:
    out: dict[tuple, dict[str, Any]] = {}
    for e in entries:
        r = e.get("request", {})
        u = urlsplit(r.get("url", ""))
        if background.search(u.hostname or ""):
            continue
        parts = {"address": r.get("url", ""), "headers": "\n".join(str(h.get("value", "")) for h in r.get("headers", [])),
                 "body": (r.get("postData") or {}).get("text") or ""}
        for where, text in parts.items():
            for kind, how in f.find(text.encode("utf-8", "replace")):
                out.setdefault((kind, how, u.hostname, where), {"kind": kind, "form": how, "in": "traffic", "host": u.hostname, "part": where,
                                                              "plain_http": u.scheme == "http"})
    return list(out.values())[:200]


def files(tar: bytes, f: Finder, external: bool) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    found: list[dict[str, Any]] = []
    kept: dict[str, Any] = {"files": 0, "plain_databases": [], "encrypted_databases": [], "plain_preferences": [], "open_to_all": []}
    try:
        with tarfile.open(fileobj=io.BytesIO(tar), mode="r|", errorlevel=0) as t:
            for m in t:
                if not m.isfile():
                    continue
                kept["files"] += 1
                name = m.name[:200]
                if m.mode & 0o006 and not external:
                    kept["open_to_all"].append(name)
                if m.size > MEMBER or not (h := t.extractfile(m)):
                    continue
                b = h.read()
                if b[:16] == b"SQLite format 3\0":
                    kept["plain_databases"].append(name)
                elif re.search(r"databases/[^/]+$", name) and not name.endswith(("-journal", "-wal", "-shm", ".lck")) and len(b) > 1024:
                    kept["encrypted_databases"].append(name)
                elif "/shared_prefs/" in name and b[:5] == b"<?xml":
                    kept["plain_preferences"].append(name)
                for kind, how in f.find(b):
                    found.append({"kind": kind, "form": how, "in": "file", "file": name, "external": external})
    except (tarfile.TarError, OSError, EOFError):
        kept["cut_short"] = True
    for k in ("plain_databases", "encrypted_databases", "plain_preferences", "open_to_all"):
        kept[k] = kept[k][:60]
    return found[:300], kept


def web(entries: list[dict[str, Any]], background: re.Pattern[str]) -> dict[str, Any]:
    """Cookies without their protections, and unencrypted parts of encrypted pages."""
    cookies: dict[tuple, dict[str, Any]] = {}
    mixed: dict[str, dict[str, Any]] = {}
    for e in entries:
        u = urlsplit(e.get("request", {}).get("url", ""))
        if background.search(u.hostname or ""):
            continue
        for h in e.get("response", {}).get("headers", []):
            if h.get("name", "").lower() == "set-cookie":
                for one in str(h.get("value", "")).split("\n"):
                    flags = {x.strip().split("=")[0].lower() for x in one.split(";")[1:]}
                    name = one.split("=")[0].strip()[:60]
                    cookies[(u.hostname, name)] = {"host": u.hostname, "name": name, "secure": "secure" in flags, "httponly": "httponly" in flags}
        ref = next((h.get("value", "") for h in e.get("request", {}).get("headers", []) if h.get("name", "").lower() == "referer"), "")
        if u.scheme == "http" and ref.startswith("https://"):
            mixed.setdefault(handoffs.place(e["request"]["url"]), {"from": handoffs.place(e["request"]["url"]), "page": urlsplit(ref).hostname})
    return {"cookies": list(cookies.values())[:200], "mixed_content": list(mixed.values())[:60]}
