"""What one step of an attack path hands to the next, read from what a run recorded.

Everything here looks at files the box already has. It finds code that arrived because a server's reply
named it, addresses that came from an unencrypted reply and were then used, and which files the app ran
code from. Nothing is changed on the way to the phone, and nothing is sent anywhere.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import io
import ipaddress
import re
import zipfile
from typing import Any
from urllib.parse import urlsplit

TEXT_LIMIT = 4_000_000
CODE_LIMIT = 200_000_000
_URL = re.compile(r"https?://[^\s\"'<>\\)\]},;]+")
_HASH = re.compile(r"(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{64}|[0-9A-Fa-f]{40}|[0-9A-Fa-f]{32})(?![0-9A-Fa-f])")
_IP = re.compile(r"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])")
_CODE_NAME = re.compile(r"\.(dex|so|jar)$", re.I)


def body(e: dict[str, Any]) -> bytes:
    c = e.get("response", {}).get("content", {})
    text = c.get("text") or ""
    if c.get("encoding") == "base64":
        try:
            return base64.b64decode(text)
        except (binascii.Error, ValueError):
            return b""
    return text.encode("utf-8", "surrogateescape")


def digests(b: bytes) -> set[str]:
    return {hashlib.new(n, b).hexdigest() for n in ("md5", "sha1", "sha256")}


def code_in(b: bytes) -> tuple[str, list[dict[str, str]]] | None:
    """What kind of code a file holds, and each piece of it with its MD5. None if it holds none."""
    if b[:4] == b"dex\n":
        return "Android code", [{"name": "", "md5": hashlib.md5(b).hexdigest()}]
    if b[:4] == b"\x7fELF":
        return "native library", [{"name": "", "md5": hashlib.md5(b).hexdigest()}]
    if b[:4] != b"PK\x03\x04":
        return None
    try:
        with zipfile.ZipFile(io.BytesIO(b)) as z:
            inside = [i for i in z.infolist() if _CODE_NAME.search(i.filename) and i.file_size < CODE_LIMIT][:40]
            parts = [{"name": i.filename[:120], "md5": hashlib.md5(z.read(i)).hexdigest()} for i in inside]
    except (zipfile.BadZipFile, OSError, RuntimeError, NotImplementedError, ValueError, EOFError):
        return None
    if not parts:
        return None
    dex = any(x["name"].lower().endswith((".dex", ".jar")) for x in parts)
    return ("Android code" if dex else "native libraries"), parts


def script_in(e: dict[str, Any], b: bytes) -> tuple[str, list[dict[str, str]]] | None:
    """A script an app fetched for itself: a .js file that isn't part of a web page."""
    r, u = e.get("request", {}), urlsplit(e.get("request", {}).get("url", ""))
    heads = {str(h.get("name", "")).lower() for h in r.get("headers", [])}
    if not u.path.lower().endswith((".js", ".jsbundle", ".lua")) or heads & {"referer", "sec-fetch-dest"} or b"\0" in b[:2000]:
        return None
    return "script", [{"name": "", "md5": hashlib.md5(b).hexdigest()}]


def place(url: str) -> str:
    """Host and path only: the rest of an address can hold identifiers."""
    u = urlsplit(url)
    return f"{u.hostname or '?'}{u.path}"[:200]


def key(url: str) -> str:
    u = urlsplit(url)
    return f"{(u.hostname or '').lower()}{u.path}"


def public_ip(s: str) -> bool:
    try:
        return ipaddress.ip_address(s).is_global
    except ValueError:
        return False


def trace(entries: list[dict[str, Any]], dns: dict[str, set[str]] | None = None) -> dict[str, Any]:
    """`entries` are the HAR's, `dns` the addresses the phone's own lookups returned for each name."""
    entries = sorted(entries, key=lambda e: str(e.get("startedDateTime", "")))
    named: dict[str, int] = {}
    hashes: dict[int, set[str]] = {}
    answers: dict[int, set[str]] = {}
    code: list[dict[str, Any]] = []
    for i, e in enumerate(entries):
        url = e.get("request", {}).get("url", "")
        r = e.get("response", {})
        c = r.get("content", {})
        if (c.get("size") or 0) > CODE_LIMIT or r.get("status") not in (200, 206):
            continue
        b = body(e)
        got = (code_in(b) or script_in(e, b)) if b else None
        if got:
            kind, parts = got
            u = urlsplit(url)
            by = named.get(key(url))
            one: dict[str, Any] = {"host": u.hostname, "file": u.path.rsplit("/", 1)[-1][:100], "from": place(url), "kind": kind, "bytes": len(b),
                                   "plain_http": u.scheme == "http", "md5": hashlib.md5(b).hexdigest(), "parts": parts, "named_by": None}
            if by is not None:
                src = entries[by].get("request", {}).get("url", "")
                one["named_by"] = {"from": place(src), "host": urlsplit(src).hostname, "plain_http": src.startswith("http:"),
                                   "gives_its_hash": bool(digests(b) & hashes.get(by, set()))}
            if not any(x["md5"] == one["md5"] and x["from"] == one["from"] for x in code):
                code.append(one)
            continue
        if not b or len(b) > TEXT_LIMIT or b"\0" in b[:2000]:
            continue
        text = b.decode("utf-8", "replace").replace("\\/", "/").replace("\\u002F", "/").replace("\\u0026", "&")
        for m in _URL.finditer(text):
            named.setdefault(key(m[0]), i)
        hashes[i] = {h.lower() for h in _HASH.findall(text)}
        if url.startswith("http:"):
            ips = {x for x in _IP.findall(text) if public_ip(x)}
            if ips:
                answers[i] = ips

    used: list[dict[str, Any]] = []
    for i, ips in answers.items():
        hosts: dict[str, set[str]] = {}
        for e in entries[i + 1:]:
            ip = e.get("serverIPAddress") or ""
            h = urlsplit(e.get("request", {}).get("url", "")).hostname or ""
            if ip in ips and h:
                hosts.setdefault(h, set()).add(ip)
        src = entries[i].get("request", {}).get("url", "")
        if not any(x["from"] == place(src) for x in used):
            used.append({"from": place(src), "host": urlsplit(src).hostname, "addresses": len(ips),
                         # Ordinary DNS may have given the phone the same address, so the reply alone doesn't explain it
                         "used_for": [{"host": h, "also_in_dns": bool(v & (dns or {}).get(h, set()))} for h, v in sorted(hosts.items())][:20]})
    used.sort(key=lambda x: -len(x["used_for"]))
    return {"downloaded_code": code[:60], "http_addresses": used[:30]}


_MAP = re.compile(r"^[0-9a-f]+-[0-9a-f]+ (\S{4}) \S+ \S+ \d+\s+(\S.*)$", re.M)
_SYSTEM = ("/system/", "/system_ext/", "/apex/", "/vendor/", "/product/", "/odm/", "/data/app/", "/data/dalvik-cache/", "/data/resource-cache/", "/dev/", "/data/misc/",
           "/data/user_de/0/com.google.android.gms/", "/data/user/0/com.google.android.gms/", "/data/data/com.google.android.gms/")
_FROM = re.compile(r"extracted in memory from (/.+?)(?:!.*)?\]?$")
_LOADABLE = re.compile(r"\.(so|dex|jar|apk|zip|odex|oat|vdex)$|\.so\.[\d.]+$", re.I)


def loaded(maps: str) -> list[dict[str, str]]:
    """Code running in the app that didn't come with it or with Android, from the kernel's list of what each
    process has in memory."""
    out: dict[str, dict[str, str]] = {}
    for m in _MAP.finditer(maps):
        mode, name = m[1], m[2].strip()
        got = _FROM.search(name)
        path = got[1] if got else name
        if not path.startswith("/") or path.startswith((*_SYSTEM, "/memfd:frida-agent")) or path.endswith(" (deleted)") and not _LOADABLE.search(path[:-10]):
            continue
        # A file that's only open for reading isn't code that runs, unless it's Android code, which is read and not executed directly
        native = bool(re.search(r"\.so(\.[\d.]+)?$", path.removesuffix(" (deleted)"), re.I))
        if (native and "x" not in mode) or not (native or got or _LOADABLE.search(path)):
            continue
        # The compiled copy names the file it was made from: .../oat/arm64/plugin.odex is for .../plugin.*
        out.setdefault(path, {"path": path, "kind": "native library" if native else "Android code"})
    return list(out.values())[:200]


def match(files: list[dict[str, Any]], downloads: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Which of the files the app runs code from are byte for byte what was downloaded in this run."""
    by: dict[str, dict[str, Any]] = {}
    for d in sorted(downloads, key=lambda x: not x["named_by"]):  # the same file may have come from two places
        by.setdefault(d["md5"], d)
        for x in d.get("parts", []):
            by.setdefault(x["md5"], d)
    return [{**f, "downloaded_from": by[f["md5"]]["from"] if f.get("md5") in by else None} for f in files]
