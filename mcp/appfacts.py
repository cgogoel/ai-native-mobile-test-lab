"""Reads what an installed app declares, straight from its own files.

Android keeps the manifest and the XML resources in a compiled form, so this has small readers for
those (binary XML and resources.arsc), and one for the parts of an iPhone app's program file that say
how it was built. Nothing here runs the app, changes it or talks to a server.
"""

from __future__ import annotations

import plistlib
import re
import struct
import zipfile
from pathlib import Path
from typing import Any, Callable, Iterator

ANDROID = "http://schemas.android.com/apk/res/android"
# Some build tools blank out the attribute names and leave only their fixed numbers.
ATTR_IDS = {
    0x01010001: "label", 0x01010003: "name", 0x01010006: "permission", 0x01010007: "readPermission", 0x01010008: "writePermission",
    0x01010009: "protectionLevel", 0x0101000F: "debuggable", 0x01010010: "exported", 0x01010012: "taskAffinity",
    0x01010018: "authorities", 0x0101001B: "grantUriPermissions", 0x0101001D: "launchMode", 0x0101001F: "configChanges",
    0x01010024: "value", 0x01010025: "resource", 0x01010026: "mimeType", 0x01010027: "scheme", 0x01010028: "host",
    0x010100D0: "id", 0x01010204: "allowTaskReparenting", 0x0101020C: "minSdkVersion", 0x0101021B: "versionCode",
    0x0101021C: "versionName", 0x0101022B: "windowSoftInputMode", 0x01010270: "targetSdkVersion", 0x01010280: "allowBackup",
    0x010102C4: "filterTouchesWhenObscured", 0x010104EC: "usesCleartextTraffic", 0x010104EE: "autoVerify", 0x01010527: "networkSecurityConfig",
}
MAX_MEMBER = 400_000_000


class El:
    """One element of a compiled XML file."""

    def __init__(self, tag: str, attrs: dict[str, Any], line: int, parent: "El | None") -> None:
        self.tag, self.attrs, self.line, self.parent = tag, attrs, line, parent
        self.children: list[El] = []

    def get(self, name: str, default: Any = None) -> Any:
        """An android: attribute, or a plain one."""
        return self.attrs.get("android:" + name, self.attrs.get(name, default))

    def walk(self) -> Iterator["El"]:
        yield self
        for c in self.children:
            yield from c.walk()

    def all(self, *tags: str) -> list["El"]:
        return [e for e in self.walk() if e.tag in tags]


def _pool(b: bytes, at: int) -> list[str]:
    count, _, flags, start = struct.unpack_from("<4I", b, at + 8)
    head = struct.unpack_from("<H", b, at + 2)[0]
    utf8, base, out = bool(flags & 0x100), at + start, []
    for off in struct.unpack_from(f"<{count}I", b, at + head):
        p = base + off
        try:
            if utf8:
                for _ in range(2):  # length in characters, then in bytes
                    n = b[p]; p += 1
                    if n & 0x80:
                        n = (n & 0x7F) << 8 | b[p]; p += 1
                out.append(b[p:p + n].decode("utf-8", "replace"))
            else:
                n = struct.unpack_from("<H", b, p)[0]; p += 2
                if n & 0x8000:
                    n = (n & 0x7FFF) << 16 | struct.unpack_from("<H", b, p)[0]; p += 2
                out.append(b[p:p + n * 2].decode("utf-16-le", "replace"))
        except (IndexError, struct.error):
            out.append("")
    return out


def _value(kind: int, data: int, raw: int, strings: list[str]) -> Any:
    if kind == 3:
        return strings[data] if data < len(strings) else ""
    if kind == 0x12:
        return data != 0
    if kind in (1, 7):
        return f"@0x{data:08x}"
    if kind in (0x10, 0x11):
        return data - (1 << 32) if kind == 0x10 and data & 0x80000000 else data
    return strings[raw] if raw != 0xFFFFFFFF and raw < len(strings) else data


def parse_xml(b: bytes) -> El:
    """The root element of a compiled XML file."""
    if len(b) < 8 or struct.unpack_from("<H", b)[0] != 3:
        raise ValueError("not a compiled XML file")
    strings: list[str] = []
    ids: list[int] = []
    at, root, here = struct.unpack_from("<H", b, 2)[0], None, None
    while at + 8 <= len(b):
        kind, head, size = struct.unpack_from("<HHI", b, at)
        if size < 8 or at + size > len(b):
            break
        if kind == 1:
            strings = _pool(b, at)
        elif kind == 0x180:
            ids = list(struct.unpack_from(f"<{(size - head) // 4}I", b, at + head))
        elif kind == 0x102:
            line = struct.unpack_from("<I", b, at + 8)[0]
            ext = at + head
            name = struct.unpack_from("<I", b, ext + 4)[0]
            first, step, count = struct.unpack_from("<3H", b, ext + 8)
            attrs: dict[str, Any] = {}
            for i in range(count):
                ns, key, raw, _, _, vt, data = struct.unpack_from("<IIIHBBI", b, ext + first + i * step)
                rid = ids[key] if key < len(ids) else 0
                word = ATTR_IDS.get(rid) or (strings[key] if key < len(strings) else "") or f"0x{rid:08x}"
                space = strings[ns] if ns < len(strings) else ""
                attrs[("android:" if rid >> 24 == 1 or space == ANDROID else "") + word] = _value(vt, data, raw, strings)
            e = El(strings[name] if name < len(strings) else "", attrs, line, here)
            if here is None:
                root = root or e
            else:
                here.children.append(e)
            here = e
        elif kind == 0x104 and here is not None:
            i = struct.unpack_from("<I", b, at + head)[0]
            here.attrs["#text"] = (here.attrs.get("#text", "") + (strings[i] if i < len(strings) else "")).strip()
        elif kind == 0x103 and here is not None:
            here = here.parent
        at += size
    if root is None:
        raise ValueError("an XML file with nothing in it")
    return root


class Resources:
    """Which number stands for which resource, and which file or text it holds."""

    def __init__(self, b: bytes = b"") -> None:
        self.names: dict[int, tuple[str, str]] = {}
        self.values: dict[int, list[str]] = {}
        self.ids: dict[tuple[str, str], int] = {}
        if len(b) < 12 or struct.unpack_from("<H", b)[0] != 2:
            return
        shared: list[str] = []
        at = struct.unpack_from("<H", b, 2)[0]
        while at + 8 <= len(b):
            kind, head, size = struct.unpack_from("<HHI", b, at)
            if size < 8 or at + size > len(b):
                break
            if kind == 1:
                shared = _pool(b, at)
            elif kind == 0x200:
                self._package(b, at, head, size, shared)
            at += size

    def _package(self, b: bytes, start: int, head: int, size: int, shared: list[str]) -> None:
        pid = struct.unpack_from("<I", b, start + 8)[0]
        types_at, _, keys_at = struct.unpack_from("<3I", b, start + 268)
        types, keys = _pool(b, start + types_at), _pool(b, start + keys_at)
        at, end = start + head, start + size
        while at + 8 <= end:
            kind, h, n = struct.unpack_from("<HHI", b, at)
            if n < 8 or at + n > end:
                break
            if kind == 0x201:
                tid, flags, _, count, data = struct.unpack_from("<BBHII", b, at + 8)
                where: list[tuple[int, int]] = []
                if flags & 1:  # sparse
                    for i in range(count):
                        idx, off = struct.unpack_from("<HH", b, at + h + i * 4)
                        where.append((idx, off * 4))
                elif flags & 2:  # 16-bit offsets
                    where = [(i, o * 4) for i, o in enumerate(struct.unpack_from(f"<{count}H", b, at + h)) if o != 0xFFFF]
                else:
                    where = [(i, o) for i, o in enumerate(struct.unpack_from(f"<{count}I", b, at + h)) if o != 0xFFFFFFFF]
                tname = types[tid - 1] if 0 < tid <= len(types) else ""
                for idx, off in where:
                    p = at + data + off
                    try:
                        esize, eflags, key = struct.unpack_from("<HHI", b, p)
                        if eflags & 8:  # compact entry
                            key, vt, value = esize, eflags >> 8, key
                        elif eflags & 1:
                            vt, value = 0, 0
                        else:
                            vt, value = struct.unpack_from("<BI", b, p + esize + 3)
                    except struct.error:
                        continue
                    rid = pid << 24 | tid << 16 | idx
                    name = keys[key] if key < len(keys) else ""
                    self.names.setdefault(rid, (tname, name))
                    self.ids.setdefault((tname, name), rid)
                    if vt == 3 and value < len(shared) and shared[value] not in self.values.setdefault(rid, []):
                        self.values[rid].append(shared[value])
            at += n

    @staticmethod
    def number(ref: Any) -> int | None:
        return int(ref[1:], 16) if isinstance(ref, str) and re.fullmatch(r"@0x[0-9a-f]{8}", ref) else None

    def files(self, kind: str, name: str) -> list[str]:
        return [v for v in self.values.get(self.ids.get((kind, name), -1), []) if "/" in v]

    def files_of(self, ref: Any) -> list[str]:
        n = self.number(ref)
        return [v for v in self.values.get(n, []) if "/" in v] if n is not None else []

    def text(self, v: Any) -> Any:
        n = self.number(v)
        return (self.values.get(n) or [v])[0] if n is not None else v


LEVELS = {0: "normal", 1: "dangerous", 2: "signature", 3: "signature"}
COMPONENTS = {"activity": "activity", "activity-alias": "activity", "service": "service", "receiver": "receiver", "provider": "provider"}


class AndroidApp:
    """An installed app's APK files: the base first, then any splits."""

    def __init__(self, files: list[Path]) -> None:
        self.zips = [zipfile.ZipFile(f) for f in files]
        self.base = next((z for z in self.zips if self._is_base(z)), self.zips[0])
        self.manifest = parse_xml(self.base.read("AndroidManifest.xml"))
        try:
            self.res = Resources(self.base.read("resources.arsc"))
        except KeyError:
            self.res = Resources()

    @staticmethod
    def _is_base(z: zipfile.ZipFile) -> bool:
        try:
            return "split" not in parse_xml(z.read("AndroidManifest.xml")).attrs
        except (KeyError, ValueError, struct.error):
            return False

    def close(self) -> None:
        for z in self.zips:
            z.close()

    def read(self, name: str) -> bytes | None:
        for z in self.zips:
            try:
                return z.read(name)
            except KeyError:
                continue
        return None

    def xml(self, files: list[str]) -> El | None:
        for f in files:
            b = self.read(f)
            try:
                if b:
                    return parse_xml(b)
            except (ValueError, struct.error, IndexError):
                continue
        return None

    def full(self, name: Any) -> str:
        name, package = str(self.res.text(name) or ""), str(self.manifest.attrs.get("package", ""))
        return package + name if name.startswith(".") else name if "." in name or not name else f"{package}.{name}"

    # ------------------------------------------------------------ what it declares
    def facts(self) -> dict[str, Any]:
        m, t = self.manifest, self.res.text
        sdk = next(iter(m.all("uses-sdk")), El("", {}, 0, None))
        app = next(iter(m.all("application")), El("", {}, 0, None))

        def num(v: Any, default: int) -> int:
            v = t(v)
            return v if isinstance(v, int) else int(v) if str(v).isdigit() else default

        low = num(sdk.get("minSdkVersion"), 1)
        target = num(sdk.get("targetSdkVersion"), low)
        launch = {1: "singleTop", 2: "singleTask", 3: "singleInstance", 4: "singleInstancePerTask"}
        acts = m.all("activity", "activity-alias")
        seen: dict[tuple[str, str], int] = {}
        for e in m.all(*COMPONENTS):
            k = (e.tag, self.full(e.get("name")))
            seen[k] = seen.get(k, 0) + 1
        return {
            "platform": "android",
            "version": str(t(m.get("versionName", "")) or ""), "version_code": num(m.get("versionCode"), 0),
            "min_sdk": low, "target_sdk": target,
            "network": self._network(app, target),
            "single_task": [self.full(e.get("name")) for e in acts if launch.get(num(e.get("launchMode"), 0)) == "singleTask"][:200],
            "task_reparenting": (["the whole app"] if t(app.get("allowTaskReparenting")) is True else [])
                                + [self.full(e.get("name")) for e in acts if t(e.get("allowTaskReparenting")) is True][:200],
            "protected_broadcasts": [str(t(e.get("name"))) for e in m.all("protected-broadcast")][:200],
            "secret_codes": [str(t(d.get("host", ""))) for d in m.all("data") if t(d.get("scheme")) == "android_secret_code"][:100],
            "requested_permissions": sorted({str(t(e.get("name"))) for e in m.all("uses-permission", "uses-permission-sdk-23")}),
            "declared_permissions": {str(t(e.get("name"))): LEVELS.get(num(e.get("protectionLevel"), 0) & 15, "normal") for e in m.all("permission")},
            "links": self._links(),
            "file_providers": self._file_providers(),
            "repeated": [f"{k[1]} ({n} times)" for k, n in seen.items() if n > 1][:50],
        }

    def _network(self, app: El, target: int) -> dict[str, Any]:
        t = self.res.text
        ref = app.get("networkSecurityConfig")
        config = self.xml(self.res.files_of(ref)) if ref is not None else None
        plain = t(app.get("usesCleartextTraffic"))
        out: dict[str, Any] = {"config": config is not None, "cleartext": plain if isinstance(plain, bool) else target < 28,
                               "cleartext_domains": [], "user_certificates": target < 24, "user_certificate_domains": []}
        if ref is not None and config is None:
            out["config_unreadable"] = True
        if config is None:
            return out

        def flag(e: El) -> bool | None:
            v = t(e.attrs.get("cleartextTrafficPermitted"))
            return v if isinstance(v, bool) else {"true": True, "false": False}.get(str(v).lower())

        def anchors(e: El) -> bool | None:
            own = [c for c in e.children if c.tag == "trust-anchors"]
            return any(str(t(c.attrs.get("src"))) == "user" for a in own for c in a.all("certificates")) if own else None

        def text(e: El) -> str:
            return str(e.attrs.get("#text", ""))

        base = next((c for c in config.children if c.tag == "base-config"), None)
        # On Android 7 and later the file replaces the manifest's setting
        out["cleartext"] = target < 28
        if base is not None:
            out["cleartext"] = flag(base) if flag(base) is not None else target < 28
            out["user_certificates"] = anchors(base) if anchors(base) is not None else target < 24
        for d in config.all("domain-config"):
            names = [text(c) for c in d.children if c.tag == "domain"]
            if flag(d):
                out["cleartext_domains"] += names
            if anchors(d):
                out["user_certificate_domains"] += names
        return out

    def _links(self) -> dict[str, list[str]]:
        """Web addresses the app says it opens, and whether it asks Android to verify them."""
        t, web, asks, own = self.res.text, set(), set(), set()
        for f in self.manifest.all("intent-filter"):
            data = [c for c in f.children if c.tag == "data"]
            schemes = {str(t(d.get("scheme"))) for d in data if d.get("scheme") is not None}
            hosts = {str(t(d.get("host"))) for d in data if d.get("host") is not None}
            if not any(str(t(c.get("name"))) == "android.intent.category.BROWSABLE" for c in f.children if c.tag == "category"):
                continue
            if schemes & {"http", "https"}:
                web |= hosts
                if t(f.get("autoVerify")) is True:
                    asks |= hosts
            own |= {s + "://" for s in schemes - {"http", "https", "content", "file"}}
        return {"web": sorted(web), "asks_to_verify": sorted(asks), "own_schemes": sorted(own)}

    def _file_providers(self) -> list[dict[str, Any]]:
        out = []
        for p in self.manifest.all("provider"):
            for d in p.children:
                if d.tag != "meta-data" or not str(self.res.text(d.get("name"))).endswith("FILE_PROVIDER_PATHS"):
                    continue
                n = self.res.number(d.get("resource"))
                out.append({"provider": self.full(p.get("name")), "exported": self.res.text(p.get("exported")) is True,
                            "file": "/".join(self.res.names.get(n or 0, ("", "")))})
        return out

    # ------------------------------------------------------------ one question about one place
    @staticmethod
    def _entry(file: str) -> tuple[str, str]:
        """res/res/layout-v21/foo.xml -> layout, foo"""
        parts = file.split("/")
        return (parts[-2].split("-")[0] if len(parts) > 1 else ""), parts[-1].split(".")[0]

    def _resource(self, file: str) -> El | None:
        kind, name = self._entry(file)
        return self.xml(self.res.files(kind, name) or [file.split("/", 1)[-1], file])

    def layout(self, file: str, view: str = "") -> dict[str, Any]:
        root = self._resource(file)
        if root is None:
            return {"found": False}
        want = self.res.ids.get(("id", view)) if view else None
        els = [e for e in root.walk() if want is not None and self.res.number(e.get("id")) == want]

        def filters(e: El | None) -> bool:
            return e is not None and (self.res.text(e.get("filterTouchesWhenObscured")) is True or filters(e.parent))

        return {"found": True, "view_found": bool(els) if view else None,
                "filters_touches": all(filters(e) for e in els) if els else any(filters(e) for e in root.walk())}

    def file_paths(self, file: str) -> dict[str, Any]:
        root = self._resource(file)
        if root is None or root.tag != "paths":
            return {"found": False}
        kind, name = self._entry(file)
        entries = [{"kind": c.tag, "path": str(self.res.text(c.get("path", "")) or "")} for c in root.children]
        return {"found": True, "entries": entries,
                "whole_folders": sorted({e["kind"] for e in entries if e["path"].strip("/") in ("", ".") or e["kind"] == "root-path"}),
                "used_by": [p for p in self._file_providers() if p["file"] == f"{kind}/{name}"]}

    def declared(self, element: str, name: str = "", attribute: str = "") -> dict[str, Any]:
        """How often the manifest has an element, and whether it carries an attribute."""
        hits = [e for e in self.manifest.walk() if e.tag == element and (not name or self.full(e.get("name")) == name or str(self.res.text(e.get("name"))) == name)]
        out: dict[str, Any] = {"count": len(hits)}
        if attribute:
            key = attribute if ":" in attribute or attribute in ("package",) else "android:" + attribute
            have = [e.attrs[key] for e in hits if key in e.attrs]
            out["with_attribute"] = len(have)
            if have:
                out["value"] = str(self.res.text(have[0]))[:200]
        return out

    # ------------------------------------------------------------ looking through its files
    def members(self) -> Iterator[tuple[str, Callable[[], bytes]]]:
        def size(z: zipfile.ZipInfo) -> tuple[int, int]:  # code first, then small files
            return (0 if z.filename.endswith(".dex") else 1 if z.filename == "resources.arsc" else 2, z.file_size)
        for z in self.zips:
            for i in sorted(z.infolist(), key=size):
                if not i.is_dir() and 0 < i.file_size < MAX_MEMBER and not re.search(r"\.(png|webp|jpe?g|gif|mp[34]|ogg|ttf|otf)$", i.filename, re.I):
                    yield i.filename, (lambda z=z, i=i: z.read(i))


def find_texts(members: Iterator[tuple[str, Callable[[], bytes]]], texts: dict[str, str | bytes]) -> dict[str, dict[str, Any]]:
    """The first file that holds each text. The texts themselves aren't repeated in the answer."""
    left = {k: (v,) if isinstance(v, bytes) else (v.encode("utf-8"), v.encode("utf-16-le")) for k, v in texts.items() if len(v) >= 6}
    out: dict[str, dict[str, Any]] = {k: {"found": False} | ({} if k in left else {"too_short": True}) for k in texts}
    for name, read in members:
        if not left:
            break
        try:
            b = read()
        except Exception:  # noqa: BLE001 - a damaged or encrypted member can't be searched
            continue
        for k in [k for k, forms in left.items() if any(f in b for f in forms)]:
            out[k] = {"found": True, "file": name}
            del left[k]
    return out


KEY_BLOCK = re.compile(rb"-----BEGIN ([A-Z ]{0,20})PRIVATE KEY-----((?:[A-Za-z0-9+/=\s:,-]|\\n|\\r){0,6000})")


def find_private_keys(members: Iterator[tuple[str, Callable[[], bytes]]]) -> dict[str, Any]:
    """Private keys and key stores packed with the app. A header with no key after it doesn't count."""
    keys: list[dict[str, str]] = []
    headers: list[str] = []
    for name, read in members:
        if re.search(r"\.(jks|bks|p12|pfx|keystore)$", name, re.I):
            keys.append({"file": name, "kind": "key store"})
            continue
        try:
            b = read()
        except Exception:  # noqa: BLE001
            continue
        if b[:4] == b"\xfe\xed\xfe\xed":
            keys.append({"file": name, "kind": "key store"})
        for m in KEY_BLOCK.finditer(b):
            body = re.sub(rb"[^A-Za-z0-9+/=]", b"", re.sub(rb"\\[nr]", b"", m[2]).split(b"-----")[0])
            if len(body) >= 100:
                keys.append({"file": name, "kind": (m[1].decode().strip() + " private key").strip()})
            elif name not in headers:
                headers.append(name)
    return {"keys": keys[:20], "only_header_in": headers[:10]}


# ---------------------------------------------------------------- iPhone
def ios_facts(info: dict[str, Any], whole: bool) -> dict[str, Any]:
    """From the app's Info.plist and entitlements. `whole`: every key is there, so a missing one means something."""
    ats, ent = info.get("NSAppTransportSecurity"), info.get("Entitlements") or {}
    ats = ats if isinstance(ats, dict) else {}
    domains = ats.get("NSExceptionDomains") if isinstance(ats.get("NSExceptionDomains"), dict) else {}
    out: dict[str, Any] = {
        "platform": "ios", "version": str(info.get("CFBundleShortVersionString") or info.get("CFBundleVersion") or ""),
        "min_os": str(info.get("MinimumOSVersion") or ""),
        "usage_texts": sorted(k for k in info if re.fullmatch(r"NS\w+UsageDescription", k)),
        "own_schemes": sorted({str(s) + "://" for t in info.get("CFBundleURLTypes") or [] if isinstance(t, dict) for s in t.get("CFBundleURLSchemes") or []}),
    }
    if ent:
        out["debuggable"] = ent.get("get-task-allow") is True
        out["default_file_protection"] = str(ent.get("com.apple.developer.default-data-protection") or "")
        out["link_domains"] = [str(d) for d in ent.get("com.apple.developer.associated-domains") or []][:100]
    if whole:
        out["file_sharing"] = info.get("UIFileSharingEnabled") is True
        out["cleartext"] = ats.get("NSAllowsArbitraryLoads") is True
        out["cleartext_domains"] = sorted(d for d, v in domains.items() if isinstance(v, dict) and (
            v.get("NSExceptionAllowsInsecureHTTPLoads") or v.get("NSTemporaryExceptionAllowsInsecureHTTPLoads")))
    return out


# Names a program refers to are kept in a part of the file that isn't encrypted, also in store copies
PROTECTION = {"keychain_always": [b"_kSecAttrAccessibleAlways\0", b"_kSecAttrAccessibleAlwaysThisDeviceOnly\0"],
              "keychain_first_unlock": [b"_kSecAttrAccessibleAfterFirstUnlock\0", b"_kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly\0"],
              "keychain_unlocked": [b"_kSecAttrAccessibleWhenUnlocked\0", b"_kSecAttrAccessibleWhenUnlockedThisDeviceOnly\0", b"_kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly\0"],
              "uses_keychain": [b"_SecItemAdd\0"], "private_frameworks": [b"/System/Library/PrivateFrameworks/"], "files_unprotected": [b"_NSFileProtectionNone\0"], "files_protected": [b"_NSFileProtectionComplete"]}


def protection(members: Iterator[tuple[str, Callable[[], bytes]]]) -> dict[str, list[str]]:
    """Which programs in the app refer to each kind of keychain or file protection."""
    out: dict[str, list[str]] = {k: [] for k in PROTECTION}
    for name, read in members:
        try:
            b = read()
        except Exception:  # noqa: BLE001
            continue
        if b[:4] in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe"):
            for k, words in PROTECTION.items():
                if any(w in b for w in words):
                    out[k].append(name.rsplit("/", 1)[-1][:80])
    return out


def macho_flags(b: bytes) -> dict[str, Any]:
    """How the program was built. Works on store copies too: the parts read here aren't encrypted."""
    if b[:4] == b"\xca\xfe\xba\xbe":  # several processors in one file: take the 64-bit ARM part
        for i in range(struct.unpack_from(">I", b, 4)[0]):
            cpu, _, off, size, _ = struct.unpack_from(">5I", b, 8 + i * 20)
            if cpu == 0x0100000C:
                b = b[off:off + size]
                break
    if struct.unpack_from("<I", b)[0] != 0xFEEDFACF:
        raise ValueError("not a 64-bit program file")
    count, _, flags = struct.unpack_from("<3I", b, 16)
    at, names = 32, set()
    for _ in range(count):
        cmd, size = struct.unpack_from("<2I", b, at)
        if cmd == 2:
            sym, n, text, length = struct.unpack_from("<4I", b, at + 8)
            table = b[text:text + length]
            for i in range(n):
                where, kind = struct.unpack_from("<IB", b, sym + i * 16)
                if kind & 0x0E == 0 and kind & 0xE0 == 0:  # used here, defined elsewhere
                    names.add(table[where:table.find(b"\0", where)])
        at += size
    return {"random_addresses": bool(flags & 0x200000), "stack_protection": b"___stack_chk_fail" in names,
            "reference_counting": bool({b"_objc_release", b"_objc_storeStrong", b"_swift_release"} & names)
                                  or any(x.startswith(b"_objc_release_x") for x in names)}


class IPA:
    def __init__(self, path: Path) -> None:
        self.zip = zipfile.ZipFile(path)
        plist = next(n for n in self.zip.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
        self.root, self.info = plist.rsplit("/", 1)[0] + "/", plistlib.loads(self.zip.read(plist))

    def flags(self) -> dict[str, Any]:
        return macho_flags(self.zip.read(self.root + str(self.info.get("CFBundleExecutable", ""))))

    def members(self) -> Iterator[tuple[str, Callable[[], bytes]]]:
        for i in sorted(self.zip.infolist(), key=lambda i: i.file_size):
            if i.filename.startswith(self.root) and 0 < i.file_size < MAX_MEMBER and not re.search(r"\.(png|jpe?g|car|mp[34]|ttf|otf)$", i.filename, re.I):
                yield i.filename.removeprefix(self.root), (lambda i=i: self.zip.read(i))
