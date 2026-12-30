"""Reads the code of an app file (.apk or .ipa) that isn't installed, so a model can look for weaknesses in it.

For Android it lists which classes make calls that matter for security, and shows a class's code as
Android's own instructions. An iPhone program is machine code, which isn't taken apart here: there it
gives the settings, the system functions used, class names and text. Nothing is run or changed.
"""

from __future__ import annotations

import json
import plistlib
import re
import struct
import zipfile
from pathlib import Path
from typing import Any, Iterator

import appfacts

# Instruction lengths in 16-bit units, by opcode
_LEN = bytearray([1] * 256)
for _r, _n in (((0x02,), 2), ((0x03,), 3), ((0x05,), 2), ((0x06,), 3), ((0x08,), 2), ((0x09,), 3), ((0x13,), 2), ((0x14,), 3), ((0x15, 0x16), 2), ((0x17,), 3), ((0x18,), 5),
               ((0x19, 0x1A), 2), ((0x1B,), 3), ((0x1C,), 2), ((0x1F, 0x20), 2), ((0x22, 0x23), 2), ((0x24, 0x25, 0x26), 3), ((0x29,), 2), ((0x2A, 0x2B, 0x2C), 3), (range(0x2D, 0x3E), 2),
               (range(0x44, 0x6E), 2), (range(0x6E, 0x73), 3), (range(0x74, 0x79), 3), (range(0x90, 0xB0), 2), (range(0xD0, 0xE3), 2), ((0xFA, 0xFB), 4), ((0xFC, 0xFD), 3), ((0xFE, 0xFF), 2)):
    for _o in _r:
        _LEN[_o] = _n
_IF = ("if-eq", "if-ne", "if-lt", "if-ge", "if-gt", "if-le")
_CALL = ("virtual", "super", "direct", "static", "interface")

# What to look for, by the public names of Android's own functions: (class ends with, method) pairs
SENSITIVE: dict[str, list[tuple[str, str]]] = {
    "loads code": [("DexClassLoader", "<init>"), ("PathClassLoader", "<init>"), ("InMemoryDexClassLoader", "<init>"), ("java/lang/System", "load"), ("java/lang/Runtime", "load"), ("DexFile", "loadDex")],
    "runs commands": [("java/lang/Runtime", "exec"), ("ProcessBuilder", "start")],
    "web views": [("webkit/WebView", "loadUrl"), ("webkit/WebView", "loadData"), ("webkit/WebView", "loadDataWithBaseURL"), ("webkit/WebView", "addJavascriptInterface"), ("webkit/WebView", "evaluateJavascript"),
                  ("WebSettings", "setAllowFileAccess"), ("WebSettings", "setAllowFileAccessFromFileURLs"), ("WebSettings", "setAllowUniversalAccessFromFileURLs"), ("WebSettings", "setMixedContentMode"),
                  ("SslErrorHandler", "proceed"), ("webkit/WebView", "setWebContentsDebuggingEnabled")],
    "certificate checks": [("SSLContext", "init"), ("HttpsURLConnection", "setHostnameVerifier"), ("HttpsURLConnection", "setDefaultHostnameVerifier"), ("CertificatePinner$Builder", "add"), ("Certificate", "getPublicKey")],
    "network": [("java/net/URL", "<init>"), ("java/net/Socket", "<init>"), ("SSLSocketFactory", "createSocket"), ("okhttp3/Request$Builder", "url"), ("DatagramSocket", "send")],
    "reads outside input": [("content/Intent", "getData"), ("content/Intent", "getStringExtra"), ("content/Intent", "getParcelableExtra"), ("content/Intent", "getExtras"), ("content/Intent", "getDataString"),
                            ("net/Uri", "getQueryParameter"), ("ClipboardManager", "getPrimaryClip"), ("Activity", "getCallingPackage")],
    "starts other parts": [("Intent", "parseUri"), ("PendingIntent", "getActivity"), ("PendingIntent", "getBroadcast"), ("PendingIntent", "getService"), ("Intent", "setResult"), ("Context", "registerReceiver")],
    "encryption": [("crypto/Cipher", "getInstance"), ("SecretKeySpec", "<init>"), ("IvParameterSpec", "<init>"), ("MessageDigest", "getInstance"), ("crypto/Mac", "getInstance"), ("java/util/Random", "<init>"), ("security/Signature", "getInstance"), ("Signature", "verify")],
    "stored data": [("Context", "getSharedPreferences"), ("Context", "openOrCreateDatabase"), ("SQLiteDatabase", "rawQuery"), ("SQLiteDatabase", "execSQL"), ("Environment", "getExternalStorageDirectory"), ("Context", "getExternalFilesDir"), ("KeyStore", "getInstance")],
    "unpacks or parses": [("ZipEntry", "getName"), ("ObjectInputStream", "readObject"), ("XmlPullParserFactory", "newInstance"), ("DocumentBuilderFactory", "newInstance")],
    "signs in or confirms": [("BiometricPrompt", "authenticate"), ("KeyguardManager", "createConfirmDeviceCredentialIntent"), ("PackageManager", "checkSignatures"), ("Context", "checkCallingPermission"), ("Binder", "getCallingUid")],
}
# Where well-known libraries live. Their code is listed after the app's own.
LIBRARY = re.compile(r"^(androidx?|kotlinx?|java|javax|com\.google\.(android|firebase|gson|common|protobuf|crypto)|okhttp3|okio|retrofit2|org\.(apache|jetbrains|json|intellij)|com\.facebook|com\.squareup|io\.reactivex|dagger)\.")
URL = re.compile(r"\b(?:https?|wss?|ftp)://[A-Za-z0-9.-]+(?::\d+)?(?:/[^\s\"'<>\\]{0,120})?")
IOS_CALLS = ["SecTrustEvaluate", "SecTrustEvaluateWithError", "SecTrustSetExceptions", "SecItemAdd", "SecItemCopyMatching", "CCCrypt", "CC_MD5", "CC_SHA1", "SecKeyVerifySignature", "SecRandomCopyBytes", "arc4random", "rand",
             "dlopen", "system", "popen", "sqlite3_exec", "sqlite3_prepare_v2", "NSLog", "strcpy", "sprintf", "kSecAttrAccessibleAlways", "LAContext", "WKWebView", "UIWebView", "UIPasteboard", "JSContext", "NSKeyedUnarchiver", "SCNetworkReachability"]


def _uleb(b: bytes, at: int) -> tuple[int, int]:
    out = shift = 0
    while True:
        x = b[at]
        at += 1
        out |= (x & 0x7F) << shift
        if x < 0x80:
            return out, at
        shift += 7


class Dex:
    """One .dex file: its texts, names, and the code of its methods."""

    def __init__(self, b: bytes) -> None:
        if b[:4] != b"dex\n":
            raise ValueError("not a dex file")
        self.b = b
        (self.n_str, self.o_str, self.n_type, self.o_type, self.n_proto, self.o_proto, self.n_field, self.o_field,
         self.n_method, self.o_method, self.n_class, self.o_class) = struct.unpack_from("<12I", b, 56)
        self.types = struct.unpack_from(f"<{self.n_type}I", b, self.o_type)
        self.classes = {self.type(struct.unpack_from("<I", b, self.o_class + i * 32)[0]): self.o_class + i * 32 for i in range(self.n_class)}

    def string(self, i: int) -> str:
        if i >= self.n_str:
            return "?"
        _, at = _uleb(self.b, struct.unpack_from("<I", self.b, self.o_str + i * 4)[0])
        return self.b[at:self.b.index(b"\0", at)].decode("utf-8", "replace")

    def type(self, i: int) -> str:
        return self.string(self.types[i]) if i < self.n_type else "?"

    def method(self, i: int) -> tuple[str, str, int]:
        c, p, n = struct.unpack_from("<HHI", self.b, self.o_method + i * 8)
        return self.type(c), self.string(n), p

    def field(self, i: int) -> str:
        c, t, n = struct.unpack_from("<HHI", self.b, self.o_field + i * 8)
        return f"{name(self.type(c))}.{self.string(n)}:{name(self.type(t))}"

    def proto(self, i: int) -> str:
        _, r, ps = struct.unpack_from("<3I", self.b, self.o_proto + i * 12)
        args = struct.unpack_from(f"<{struct.unpack_from('<I', self.b, ps)[0]}H", self.b, ps + 4) if ps else ()
        return f"({', '.join(name(self.type(a)) for a in args)}) {name(self.type(r))}"

    def bodies(self, at: int) -> Iterator[tuple[int, int]]:
        """(method, where its code is) for a class. 0 when it has none."""
        data = struct.unpack_from("<I", self.b, at + 24)[0]
        if not data:
            return
        n, p = [], data
        for _ in range(4):
            v, p = _uleb(self.b, p)
            n.append(v)
        for _ in range(n[0] + n[1]):
            _, p = _uleb(self.b, p)
            _, p = _uleb(self.b, p)
        for count in n[2:]:
            m = 0
            for _ in range(count):
                d, p = _uleb(self.b, p)
                m += d
                _, p = _uleb(self.b, p)
                code, p = _uleb(self.b, p)
                yield m, code

    def units(self, code: int) -> tuple[int, ...]:
        n = struct.unpack_from("<I", self.b, code + 12)[0]
        return struct.unpack_from(f"<{n}H", self.b, code + 16)

    def steps(self, u: tuple[int, ...]) -> Iterator[tuple[int, int]]:
        """(position, opcode) of every instruction, stepping over tables."""
        i, n = 0, len(u)
        while i < n:
            w = u[i]
            op = w & 0xFF
            if op == 0 and w:
                if w == 0x0100:
                    i += u[i + 1] * 2 + 4
                    continue
                if w == 0x0200:
                    i += u[i + 1] * 4 + 2
                    continue
                if w == 0x0300:
                    i += ((u[i + 2] | u[i + 3] << 16) * u[i + 1] + 1) // 2 + 4
                    continue
            yield i, op
            i += _LEN[op]

    def show(self, code: int, limit: int = 400) -> list[str]:
        """A method's instructions, one a line. Moves, plain numbers and the like are left out."""
        u, out = self.units(code), []
        for i, op in self.steps(u):
            a = u[i] >> 8
            line = ""
            if op in (0x1A, 0x1B):
                line = f"v{a} = {json.dumps(self.string(u[i + 1] | (u[i + 2] << 16 if op == 0x1B else 0))[:300], ensure_ascii=False)}"
            elif op in range(0x6E, 0x73) or op in range(0x74, 0x79):
                c, m, p = self.method(u[i + 1])
                if op >= 0x74:
                    regs = [f"v{u[i + 2] + k}" for k in range(a)]
                else:
                    r = u[i + 2]
                    regs = [f"v{x}" for x in (r & 15, r >> 4 & 15, r >> 8 & 15, r >> 12, a & 15)][:a >> 4]
                line = f"call {name(c)}.{m}{self.proto(p)} with {', '.join(regs) or 'nothing'}"
            elif op in (0x0A, 0x0B, 0x0C):
                line = f"v{a} = result"
            elif op == 0x1C:
                line = f"v{a} = class {name(self.type(u[i + 1]))}"
            elif op == 0x1F:
                line = f"v{a} as {name(self.type(u[i + 1]))}"
            elif op == 0x22:
                line = f"v{a} = new {name(self.type(u[i + 1]))}"
            elif 0x32 <= op <= 0x37:
                line = f"{_IF[op - 0x32]} v{a & 15}, v{a >> 4} -> {i + _s16(u[i + 1])}"
            elif 0x38 <= op <= 0x3D:
                line = f"{_IF[op - 0x38]}z v{a} -> {i + _s16(u[i + 1])}"
            elif op in (0x28, 0x29, 0x2A):
                to = (a - 256 if a > 127 else a) if op == 0x28 else _s16(u[i + 1])
                line = f"goto {i + to}"
            elif 0x52 <= op <= 0x5F:
                f = self.field(u[i + 1])
                line = f"v{a & 15} = v{a >> 4}.{f}" if op < 0x59 else f"v{a >> 4}.{f} = v{a & 15}"
            elif 0x60 <= op <= 0x6D:
                f = self.field(u[i + 1])
                line = f"v{a} = {f}" if op < 0x67 else f"{f} = v{a}"
            elif op == 0x0E:
                line = "return"
            elif op in (0x0F, 0x10, 0x11):
                line = f"return v{a}"
            elif op == 0x27:
                line = f"throw v{a}"
            elif op == 0x12:
                n = a >> 4
                line = f"v{a & 15} = {n - 16 if n > 7 else n}"
            elif op in (0x13, 0x15):
                line = f"v{a} = {_s16(u[i + 1]) if op == 0x13 else hex(u[i + 1] << 16)}"
            if line:
                out.append(f"{i}: {line}")
                if len(out) >= limit:
                    out.append("(the rest is left out)")
                    break
        return out


def _s16(v: int) -> int:
    return v - 65536 if v > 32767 else v


def name(d: str) -> str:
    """Lcom/x/Shop; -> com.x.Shop"""
    deep = len(d) - len(d.lstrip("["))
    d = d[deep:]
    d = d[1:-1].replace("/", ".") if d[:1] == "L" else {"V": "void", "Z": "boolean", "B": "byte", "S": "short", "C": "char", "I": "int", "J": "long", "F": "float", "D": "double"}.get(d, d)
    return d + "[]" * deep


def parts(path: Path) -> list[Path]:
    """The APKs in a file. A split package is a zip of several, which are unpacked beside it once."""
    if path.suffix not in (".xapk", ".apks", ".apkm"):
        return [path]
    d = path.with_suffix(".parts")
    if not d.is_dir():
        d.mkdir()
        with zipfile.ZipFile(path) as z:
            inner = [i for i in z.infolist() if i.filename.endswith(".apk") and i.file_size < appfacts.MAX_MEMBER][:60]
            for n, i in enumerate(inner):
                (d / f"{n:02}.apk").write_bytes(z.read(i))
    found = sorted(d.glob("*.apk"))
    if not found:
        raise ValueError("there's no APK in that file")
    return found


# What a receiver's code may do that a test shouldn't set off, by the class and name of the call. Calls that cost
# money or change the phone aren't here: while an app is watched with its dangerous calls stopped, those are.
CHANGES = [(re.compile(c), re.compile(m, re.I), what) for c, m, what in [
    (r"^android\.content\.SharedPreferences\$Editor$", r"^(put|remove|clear)", "changes the app's settings"),
    (r"^android(x)?\..*(SQLite|sqlite)", r"^(execSQL|insert|update|delete|replace|executeUpdateDelete|executeInsert)", "changes its database"),
    (r"^android\.content\.Content(Resolver|ProviderClient)$", r"^(insert|update|delete|bulkInsert|applyBatch)", "changes stored data"),
    (r"^android\.content\.(Context|ContextWrapper)$", r"^(deleteFile|deleteDatabase|deleteSharedPreferences|openFileOutput)$", "changes its files"),
    (r"^java\.io\.File$", r"^(delete|deleteOnExit|renameTo|createNewFile)$", "changes its files"),
    (r"^java\.(io\.(FileOutputStream|FileWriter|RandomAccessFile)|nio\.file\.Files)$", r"^(<init>|write|delete|move|copy)", "changes its files"),
    (r"^(java\.net\.(URL|HttpURLConnection|Socket)|javax\.net\.|okhttp3\.|retrofit2\.|com\.android\.volley\.|io\.ktor\.|org\.apache\.http\.)", r"^(openConnection|openStream|connect|newCall|execute|enqueue|add|<init>)$", "contacts a server"),
    (r"^android\.webkit\.(CookieManager|WebStorage)$", r"^(remove|delete|setCookie)", "changes its web sign-in"),
    (r"^android\.accounts\.AccountManager$", r"^(remove|add|set|invalidate|clear)", "changes accounts"),
    (r"^android\.content\.(Context|ContextWrapper)$", r"^(startService|startForegroundService|bindService|sendBroadcast|sendOrderedBroadcast)$", "hands it on to other code"),
    (r"^(android\.app\.job\.|androidx\.work\.|androidx\.core\.app\.JobIntentService)", r"^(schedule|enqueue)", "hands it on to other code"),
    (r"^(java\.lang\.reflect\.Method|java\.lang\.Runtime|java\.lang\.ProcessBuilder)$", r"^(invoke|exec|start)$", "runs something that can't be read here"),
    (r"^(java\.lang\.System|android\.os\.Process)$", r"^(exit|killProcess)$", "closes the app")]]
# The app's own functions, by what their names say
SAYS = re.compile(r"(delete|erase|wipe|logout|log_out|signout|sign_out|uninstall|purge|factoryreset|clear(?!focus|animation)|unregister|deactivat|cancelorder|pay(?!load)|purchase|transfer|checkout)", re.I)
SYSTEM_CLASS = re.compile(r"^(java|javax|android|androidx|dalvik|kotlin|kotlinx|sun|org\.(json|xml|w3c))\.")


class Android:
    def __init__(self, path: Path, files: list[Path] | None = None) -> None:
        self.app = appfacts.AndroidApp(files or parts(path))
        self.package = str(self.app.manifest.attrs.get("package", ""))

    def dexes(self) -> Iterator[Dex]:
        for z in self.app.zips:
            for i in z.infolist():
                if re.fullmatch(r"classes\d*\.dex", i.filename) and i.file_size < appfacts.MAX_MEMBER:
                    yield Dex(z.read(i))

    def _own(self, cls: str) -> bool:
        head = ".".join(self.package.split(".")[:2])
        return bool(head) and cls.startswith(head + ".")

    def exposed(self) -> list[dict[str, Any]]:
        """Components other apps can reach, with what they answer to."""
        t, out = self.app.res.text, []
        for e in self.app.manifest.all("activity", "activity-alias", "service", "receiver", "provider"):
            filters = [c for c in e.children if c.tag == "intent-filter"]
            said = t(e.get("exported"))
            if not (said if isinstance(said, bool) else bool(filters)):
                continue
            links = []
            for f in filters:
                data = [c for c in f.children if c.tag == "data"]
                for s in {str(t(d.get("scheme"))) for d in data if d.get("scheme") is not None}:
                    links += [f"{s}://{h}" for h in {str(t(d.get("host"))) for d in data if d.get("host") is not None} or {""}]
            row = {"kind": e.tag, "name": self.app.full(e.get("name")), "permission": t(e.get("permission")),
                   "actions": [str(t(a.get("name"))) for f in filters for a in f.children if a.tag == "action"][:6], "links": sorted(set(links))[:12]}
            if e.tag == "provider":
                row["authorities"] = str(t(e.get("authorities")) or "")
            out.append({k: v for k, v in row.items() if v})
        return out[:80]

    def overview(self) -> dict[str, Any]:
        calls: dict[str, dict[str, set[str]]] = {k: {} for k in SENSITIVE}
        urls: dict[str, None] = {}
        classes = own = 0
        packages: dict[str, int] = {}
        for d in self.dexes():
            want: dict[int, tuple[str, str]] = {}
            for i in range(d.n_method):
                c, m, _ = d.method(i)
                for kind, pairs in SENSITIVE.items():
                    if any(m == b and c[1:-1].endswith(a) for a, b in pairs):
                        want[i] = (kind, f"{name(c).rsplit('.', 1)[-1]}.{m}")
            for i in range(d.n_str):
                s = d.string(i)
                if "://" in s and len(urls) < 2000:
                    urls.update((u, None) for u in URL.findall(s))
            for cls, at in d.classes.items():
                c = name(cls)
                classes += 1
                own += self._own(c)
                p = ".".join(c.split(".")[:3])
                packages[p] = packages.get(p, 0) + 1
                if not want:
                    continue
                for m, code in d.bodies(at):
                    if not code:
                        continue
                    u = d.units(code)
                    for i, op in d.steps(u):
                        if (0x6E <= op <= 0x72 or 0x74 <= op <= 0x78) and u[i + 1] in want:
                            kind, what = want[u[i + 1]]
                            calls[kind].setdefault(f"{c}.{d.method(m)[1]}", set()).add(what)
        code: dict[str, Any] = {}
        for kind, found in calls.items():
            if found:
                order = sorted(found, key=lambda x: (not self._own(x), bool(LIBRARY.match(x)), x))
                code[kind] = {"places": len(found), "first": {k: sorted(found[k]) for k in order[:22]}}
        facts = self.app.facts()
        files = [n for z in self.app.zips for n in z.namelist()]
        for k in ("task_reparenting", "repeated", "protected_broadcasts"):
            facts.pop(k, None)
        return {"package": self.package, "facts": facts, "exposed": self.exposed(), "code": code, "addresses": _short(urls), "classes": classes,
                "classes_in_own_package": own, "biggest_packages": dict(sorted(packages.items(), key=lambda x: -x[1])[:25]),
                "native_libraries": sorted({n.rsplit("/", 1)[-1] for n in files if n.endswith(".so")})[:60],
                "other_files": [n for n in files if re.search(r"\.(html?|js|json|xml|properties|pem|cer|crt|bks|jks|db|zip|jar|dex|txt|cfg|conf)$", n, re.I) and not n.startswith(("res/", "META-INF/")) and n != "AndroidManifest.xml"][:80]}

    def code(self, cls: str, method: str = "") -> dict[str, Any]:
        want = "L" + cls.strip().replace(".", "/") + ";"
        for d in self.dexes():
            at = d.classes.get(want)
            if at is None:
                continue
            _, _, sup, faces = struct.unpack_from("<4I", d.b, at)
            shown, size, left = {}, 0, []
            for m, code in d.bodies(at):
                _, n, p = d.method(m)
                if method and n != method:
                    continue
                key = n + d.proto(p)
                if size > 18_000:
                    left.append(key)
                    continue
                shown[key] = d.show(code) if code else ["(no code: native or abstract)"]
                size += sum(len(x) + 4 for x in shown[key])
            nested = [name(c) for c in d.classes if c.startswith(want[:-1] + "$")][:40]
            res = {"class": cls, "extends": name(d.type(sup)) if sup != 0xFFFFFFFF else "", "methods": shown, "left_out": left[:80], "nested": nested}
            if faces:
                k = struct.unpack_from("<I", d.b, faces)[0]
                res["implements"] = [name(d.type(t)) for t in struct.unpack_from(f"<{k}H", d.b, faces + 4)]
            return res
        raise ValueError(f"there's no class {cls} in this app")

    def receives(self, cls: str, method: str = "onReceive", most: int = 150) -> dict[str, Any]:
        """What a receiver does with what it's sent, following its calls through the app. `safe` only when all of it could be
        read and none of it changes data, contacts a server or hands the work to something else."""
        dexes = list(self.dexes())
        where = {c: (d, at) for d in dexes for c, at in d.classes.items()}
        kids: dict[str, list[str]] = {}
        for d in dexes:
            for c, at in d.classes.items():
                _, _, sup, faces = struct.unpack_from("<4I", d.b, at)
                up = [d.type(sup)] if sup != 0xFFFFFFFF else []
                if faces:
                    k = struct.unpack_from("<I", d.b, faces)[0]
                    up += [d.type(t) for t in struct.unpack_from(f"<{k}H", d.b, faces + 4)]
                for u in up:
                    kids.setdefault(u, []).append(c)
        start = "L" + cls.replace(".", "/") + ";"
        if start not in where:
            raise ValueError(f"there's no class {cls} in this app")
        why: dict[str, None] = {}
        keys: dict[str, None] = {}
        todo, done = [(start, method, "")], set()

        def parent(c: str) -> str:
            d, at = where[c]
            sup = struct.unpack_from("<I", d.b, at + 8)[0]
            return d.type(sup) if sup != 0xFFFFFFFF else ""

        while todo:
            if len(done) >= most:
                why["does more than could be followed"] = None
                break
            c, m, p = todo.pop()
            if (c, m, p) in done:
                continue
            done.add((c, m, p))
            at, code = c, None
            while at in where and code is None:   # the class itself, or the first one above it that has it
                d, off = where[at]
                code = next(((d, x) for i, x in d.bodies(off) if d.method(i)[1] == m and (not p or d.proto(d.method(i)[2]) == p)), None)
                at = parent(at) if code is None else at
            if code is None or not code[1]:
                below = [k for k in kids.get(c, []) if k != c]
                if code is None and at and SYSTEM_CLASS.match(name(at)) and not below:
                    continue                    # Android's own version of it
                if not below or len(below) > 8:
                    why[f"calls {name(c).rsplit('.', 1)[-1]}.{m}, which can't be read"] = None
                else:
                    todo += [(k, m, p) for k in below]
                continue
            d, x = code
            u, texts, reads = d.units(x), [], False
            for i, op in d.steps(u):
                if op in (0x1A, 0x1B):
                    texts.append(d.string(u[i + 1] | (u[i + 2] << 16 if op == 0x1B else 0)))
                elif 0x6E <= op <= 0x72 or 0x74 <= op <= 0x78:
                    to, n, proto = d.method(u[i + 1])
                    full = name(to)
                    if full in ("android.content.Intent", "android.os.Bundle") and n.startswith("get") and ("Extra" in n or full.endswith("Bundle")):
                        reads = True
                    hit = next((w for a, b, w in CHANGES if a.search(full) and b.search(n)), None)
                    if hit:
                        why[hit] = None
                    elif not SYSTEM_CLASS.match(full):
                        if SAYS.search(n):
                            why[f"calls {full.rsplit('.', 1)[-1]}.{n}"] = None
                        if to in where:
                            todo.append((to, n, d.proto(proto)))
                    elif n == "start" and full == "java.lang.Thread" or n in ("execute", "submit", "post", "postDelayed", "launch"):
                        why["goes on in the background, where it can't be followed"] = None
            if reads:
                keys.update((t, None) for t in texts if re.fullmatch(r"[A-Za-z][\w.-]{0,60}", t))
        return {"class": cls, "safe": not why, "why": list(why)[:8], "methods_read": len(done), "keys": [k for k in keys if "." not in k or k.count(".") < 3][:10]}

    def search(self, text: str) -> dict[str, Any]:
        """Classes by name, and code that holds a text or calls a function whose name has it."""
        low, names, texts, calls = text.lower(), [], {}, {}
        for d in self.dexes():
            strs = {i for i in range(d.n_str) if low in d.string(i).lower()}
            meths = {i for i in range(d.n_method) if low in (name(d.method(i)[0]) + "." + d.method(i)[1]).lower()}
            for cls, at in d.classes.items():
                c = name(cls)
                if low in c.lower() and len(names) < 60:
                    names.append(c)
                if not strs and not meths:
                    continue
                for m, code in d.bodies(at):
                    if not code or len(texts) + len(calls) > 120:
                        continue
                    u = d.units(code)
                    for i, op in d.steps(u):
                        if op == 0x1A and u[i + 1] in strs:
                            texts.setdefault(f"{c}.{d.method(m)[1]}", set()).add(d.string(u[i + 1])[:160])
                        elif (0x6E <= op <= 0x72 or 0x74 <= op <= 0x78) and u[i + 1] in meths and name(d.method(u[i + 1])[0]) != c:
                            x = d.method(u[i + 1])
                            calls.setdefault(f"{c}.{d.method(m)[1]}", set()).add(f"{name(x[0])}.{x[1]}")
        cut = lambda x: {k: sorted(v)[:5] for k, v in sorted(x.items(), key=lambda kv: (not self._own(kv[0]), kv[0]))[:60]}  # noqa: E731
        return {"classes": names, "holds_text": cut(texts), "calls": cut(calls)}

    def read(self, member: str) -> bytes | str | None:
        b = self.app.read(member)
        if b and b[:4] == b"\x03\x00\x08\x00":
            return "\n".join(_xml(appfacts.parse_xml(b), self.app.res.text))
        return b


def _xml(e: appfacts.El, text: Any, deep: int = 0) -> Iterator[str]:
    yield "  " * deep + "<" + e.tag + "".join(f' {k}="{text(v)}"' for k, v in e.attrs.items() if k != "#text") + ">" + str(e.attrs.get("#text", ""))
    for c in e.children:
        yield from _xml(c, text, deep + 1)


def _short(urls: Any) -> list[str]:
    """Addresses without what follows a question mark, the ones in code before the ones standards use as names."""
    seen: dict[str, None] = {}
    for u in urls:
        u = re.split(r"[?#]", u)[0].rstrip(".,;)")
        if not re.search(r"//(schemas\.|www\.w3\.org|ns\.adobe|xml\.|java\.sun|xmlpull)", u):
            seen[u] = None
    return list(seen)[:150]


class IPhone:
    def __init__(self, path: Path) -> None:
        self.app = appfacts.IPA(path)
        self.main = self.app.zip.read(self.app.root + str(self.app.info.get("CFBundleExecutable", "")))
        if self.main[:4] == b"\xca\xfe\xba\xbe":
            for i in range(struct.unpack_from(">I", self.main, 4)[0]):
                cpu, _, off, size, _ = struct.unpack_from(">5I", self.main, 8 + i * 20)
                if cpu == 0x0100000C:
                    self.main = self.main[off:off + size]
                    break

    def _sections(self) -> dict[str, bytes]:
        b, out, at = self.main, {}, 32
        if struct.unpack_from("<I", b)[0] != 0xFEEDFACF:
            raise ValueError("not a 64-bit program file")
        for _ in range(struct.unpack_from("<I", b, 16)[0]):
            cmd, size = struct.unpack_from("<2I", b, at)
            if cmd == 0x19:
                for k in range(struct.unpack_from("<I", b, at + 64)[0]):
                    s = at + 72 + k * 80
                    n = b[s:s + 16].rstrip(b"\0").decode("ascii", "replace")
                    length, off = struct.unpack_from("<QI", b, s + 40)
                    out[n] = out.get(n, b"") + b[off:off + length]
            elif cmd == 0x2C:
                out["encrypted"] = b"1" if struct.unpack_from("<I", b, at + 16)[0] else b""
            at += size
        return out

    def entitlements(self) -> dict[str, Any]:
        m = re.search(rb"\xfa\xde\x71\x71....(<\?xml.*?</plist>)", self.main, re.S)
        try:
            return plistlib.loads(m[1]) if m else {}
        except Exception:  # noqa: BLE001 - a damaged signature says nothing
            return {}

    def texts(self) -> list[str]:
        s = self._sections()
        raw = b"\0".join(s.get(k, b"") for k in ("__cstring", "__ustring", "__const", "__swift5_reflstr"))
        return [x.decode("utf-8", "replace") for x in re.findall(rb"[\x20-\x7e]{5,400}", raw)]

    def overview(self) -> dict[str, Any]:
        s, info = self._sections(), dict(self.app.info)
        info["Entitlements"] = self.entitlements()
        names = lambda k: [x.decode("utf-8", "replace") for x in s.get(k, b"").split(b"\0") if x]  # noqa: E731
        files = [n.removeprefix(self.app.root) for n in self.app.zip.namelist() if n.startswith(self.app.root)]
        urls: dict[str, None] = {}
        for x in self.texts():
            urls.update((u, None) for u in URL.findall(x))
        out: dict[str, Any] = {
            "package": str(info.get("CFBundleIdentifier", "")), "facts": appfacts.ios_facts(info, True), "entitlements": sorted(info["Entitlements"]),
            "built": self.app.flags(), "protection": appfacts.protection(self.app.members()),
            "uses": [c for c in IOS_CALLS if re.search(rb"(?<![A-Za-z0-9])_?(?:OBJC_CLASS_\$_)?" + c.encode() + rb"(?![A-Za-z0-9])", self.main)],
            "addresses": _short(urls), "class_names": names("__objc_classname")[:300], "method_names": [n for n in names("__objc_methname") if ":" in n][:300],
            "frameworks": sorted({f.split("/")[1] for f in files if f.startswith("Frameworks/") and f.count("/")})[:80],
            "other_files": [f for f in files if re.search(r"\.(html?|js|json|plist|pem|cer|der|p12|db|sqlite|zip|txt|xcprivacy)$", f, re.I)][:80],
            "limits": "The program's own instructions aren't shown for an iPhone app, only its settings, names and text."}
        if s.get("encrypted"):
            out["limits"] += " This is an encrypted store copy, so its names and text are mostly missing."
        return out

    def search(self, text: str) -> dict[str, Any]:
        """Each match comes with the texts kept next to it, which often belong to the same code."""
        t, low = self.texts(), text.lower()
        hits = [i for i, x in enumerate(t) if low in x.lower()]
        return {"matches": len(hits), "texts": [{"text": t[i][:300], "near": [x[:120] for x in t[max(0, i - 4):i] + t[i + 1:i + 5]]} for i in hits[:25]]}

    def read(self, member: str) -> bytes | None:
        try:
            b = self.app.zip.read(self.app.root + member)
        except KeyError:
            return None
        if b[:8] == b"bplist00":
            return json.dumps(plistlib.loads(b), indent=1, default=str).encode()
        return b


def fit(x: dict[str, Any], limit: int = 21_000) -> dict[str, Any]:
    """Models get about this much of one answer, so the longest lists are cut until it fits."""
    x = json.loads(json.dumps(x, ensure_ascii=False, default=str))
    while len(json.dumps(x, ensure_ascii=False)) > limit:
        spots: list[tuple[int, Any]] = []

        def look(v: Any) -> None:
            if isinstance(v, (list, dict)):
                if len(v) > 5:
                    spots.append((len(json.dumps(v, ensure_ascii=False)), v))
                for c in v.values() if isinstance(v, dict) else v:
                    look(c)
        for v in x.values():
            look(v)
        lists = [s for s in spots if isinstance(s[1], list) or not any(s[1] is not o[1] and any(o[1] is c for c in s[1].values()) for o in spots)]
        if not lists:
            break
        big = max(lists, key=lambda s: s[0])[1]
        for k in (range(len(big) * 3 // 4, len(big)) if isinstance(big, list) else list(big)[len(big) * 3 // 4:])[::-1]:
            del big[k]
        x["cut"] = "Long lists were shortened. Use app_file_search and app_file_code for more."
    return x
