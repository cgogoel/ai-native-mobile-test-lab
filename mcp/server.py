"""lab-mcp: MCP server for the mobile test lab.

Gives any MCP client (Claude Code, LM Studio, other front-ends) a fixed set of
lab tools: power phones on and off, record traffic, drive apps, take
screenshots, and analyse runs. It wraps phonectl, capturectl, adb and
pymobiledevice3. There is deliberately no tool that runs arbitrary commands:
the safety rules live here, in code, so they hold for every model.

Run:
  lab-mcp                         stdio (for clients that launch it, e.g. over SSH)
  lab-mcp --http --host <ip>      Streamable HTTP with a bearer token
                                  (token in ~/.config/lab-mcp/token)
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import secrets
import shlex
import subprocess
import threading
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from collections import Counter
from datetime import datetime
from pathlib import Path
from typing import Any, Literal
from urllib.parse import urlsplit

from mcp.server.fastmcp import FastMCP, Image
from pydantic import BaseModel

HOME = Path.home()
LAB = Path(os.environ.get("LAB_DIR", HOME / "lab"))
CAPTURES = LAB / "captures"
DEVICES_CONF = Path(os.environ.get("PHONECTL_CONF", LAB / "devices.conf"))
CAPTURE_CONF = Path(os.environ.get("CAPTURECTL_CONF", LAB / "capture.conf"))
TOKEN_FILE = HOME / ".config" / "lab-mcp" / "token"

# Tools installed per user (frida, pymobiledevice3, mitmproxy) live here; an
# SSH command or systemd unit may not have it on PATH.
os.environ["PATH"] = f"{HOME / '.local/bin'}:/usr/local/bin:{os.environ.get('PATH', '/usr/bin:/bin')}"
# pymobiledevice3 keeps its files in the sudo caller's home when SUDO_USER is set.
for _v in ("SUDO_USER", "SUDO_UID", "SUDO_GID", "SUDO_COMMAND"):
    os.environ.pop(_v, None)

APP_ID = re.compile(r"^[A-Za-z0-9_]+(\.[A-Za-z0-9_-]+)+$")
LABEL = re.compile(r"^[A-Za-z0-9._-]{1,40}$")
KEYS = {
    "back": "KEYCODE_BACK", "home": "KEYCODE_HOME", "enter": "KEYCODE_ENTER",
    "recents": "KEYCODE_APP_SWITCH", "delete": "KEYCODE_DEL", "tab": "KEYCODE_TAB",
    "wakeup": "KEYCODE_WAKEUP", "escape": "KEYCODE_ESCAPE",
}
# Background hosts every Android phone talks to; reported separately.
BACKGROUND_HOSTS = re.compile(
    r"(^|\.)(googleapis\.com|gvt1\.com|gvt2\.com|gstatic\.com|google\.com|"
    r"android\.com|wireguard\.com|apple\.com|icloud\.com|mzstatic\.com)$"
)

# Apps reset_app must never clear: lab tooling and core system components.
PROTECTED_APPS = {
    "android", "com.topjohnwu.magisk", "com.wireguard.android",
    "com.android.systemui", "com.android.settings", "com.android.phone",
    "com.android.shell", "com.android.vending", "com.android.launcher3",
    "com.android.packageinstaller", "com.android.permissioncontroller",
    "com.android.networkstack", "com.android.bluetooth", "com.android.nfc",
    "com.google.android.gms", "com.google.android.gsf",
    "com.google.android.apps.nexuslauncher", "com.google.android.permissioncontroller",
    "com.google.android.packageinstaller", "com.motorola.launcher3",
}
PROTECTED_PREFIXES = ("com.android.providers.", "com.android.server.", "com.google.android.networkstack")

_locks: dict[str, threading.Lock] = {}
_locks_guard = threading.Lock()


class LabError(Exception):
    """An error to report back to the model as a tool failure."""


# ---------------------------------------------------------------- helpers
def run(cmd: list[str], timeout: float = 120, check: bool = True) -> subprocess.CompletedProcess:
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError:
        raise LabError(f"{cmd[0]} is not installed on the box") from None
    except subprocess.TimeoutExpired:
        raise LabError(f"timed out after {timeout:.0f}s: {' '.join(cmd[:4])} ...") from None
    if check and p.returncode != 0:
        msg = (p.stderr or p.stdout).strip().splitlines()[-5:]
        raise LabError(f"{' '.join(cmd[:3])} failed: " + " | ".join(msg))
    return p


def conf_rows(path: Path) -> list[list[str]]:
    if not path.exists():
        return []
    rows = []
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            rows.append(line.split())
    return rows


def phones() -> dict[str, dict[str, Any]]:
    """Merge capture.conf (all phones) and devices.conf (Android power info)."""
    out: dict[str, dict[str, Any]] = {}
    for r in conf_rows(CAPTURE_CONF):
        if len(r) >= 4:
            ap = r[3].startswith("ap:")
            out[r[0]] = {"name": r[0], "type": r[1], "serial": r[2],
                         "capture_mode": "ap" if ap else "wireguard",
                         "ap_ip": r[3][3:] if ap else None,
                         "wg_port": None if ap else int(r[3]) if r[3].isdigit() else None,
                         "wda_bundle": r[4] if r[1] == "ios" and len(r) >= 5 and r[4] != "-" else None,
                         "power": "manual" if r[1] == "ios" else "none"}
    for r in conf_rows(DEVICES_CONF):
        if len(r) >= 2:
            p = out.setdefault(r[0], {"name": r[0], "type": "android", "serial": r[1],
                                      "capture_mode": None, "ap_ip": None, "wg_port": None})
            hard = len(r) >= 4 and r[2] != "-" and r[3] != "-"
            p["power"] = "hard" if hard else "soft"
    return out


def phone(name: str, kind: str | None = None) -> dict[str, Any]:
    p = phones().get(name)
    if not p:
        raise LabError(f"unknown phone '{name}'. Known: {', '.join(phones()) or 'none'}")
    if kind and p["type"] != kind:
        raise LabError(f"{name} is {p['type']}; this tool is for {kind} phones")
    return p


def lock(name: str) -> threading.Lock:
    with _locks_guard:
        return _locks.setdefault(name, threading.Lock())


def adb(p: dict[str, Any], *args: str, timeout: float = 60, check: bool = True) -> str:
    return run(["adb", "-s", p["serial"], *args], timeout=timeout, check=check).stdout


def check_app_id(app: str) -> str:
    if not APP_ID.match(app):
        raise LabError(f"'{app}' doesn't look like a package or bundle id")
    return app


def check_url(url: str) -> str:
    u = urlsplit(url)
    if u.scheme not in ("http", "https") or not u.netloc:
        raise LabError("only http:// and https:// URLs are allowed")
    return url


def run_dir(run: str) -> Path:
    """Resolve a run folder name or path, and keep it inside the captures folder."""
    d = Path(run) if run.startswith("/") else CAPTURES / run
    d = d.resolve()
    if CAPTURES.resolve() not in d.parents or not d.is_dir():
        raise LabError(f"no run folder '{run}' under {CAPTURES}")
    return d


def active_run(name: str) -> Path | None:
    f = CAPTURES / ".active" / name
    return Path(f.read_text().strip()) if f.exists() else None


def android_state(p: dict[str, Any]) -> str:
    for line in run(["adb", "devices"], check=False).stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[0] == p["serial"]:
            return parts[1]
    return "absent"


def ios_state(p: dict[str, Any]) -> str:
    r = run(["idevice_id", "-l"], check=False, timeout=15)
    return "connected" if p["serial"] in r.stdout.split() else "absent"


# ---------------------------------------------------------------- UI helpers
_BOUNDS = re.compile(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]")


def ui_elements(p: dict[str, Any]) -> list[dict[str, Any]]:
    adb(p, "shell", "uiautomator", "dump", "/sdcard/lab-ui.xml", timeout=30)
    xml = adb(p, "exec-out", "cat", "/sdcard/lab-ui.xml", timeout=30)
    start = xml.find("<?xml")
    root = ET.fromstring(xml[start:] if start >= 0 else xml)
    els = []
    for n in root.iter("node"):
        a = n.attrib
        text = a.get("text", "").strip()
        desc = a.get("content-desc", "").strip()
        rid = a.get("resource-id", "").split("/")[-1]
        clickable = a.get("clickable") == "true"
        if not (text or desc or (clickable and rid)):
            continue
        m = _BOUNDS.match(a.get("bounds", ""))
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        if x2 <= x1 or y2 <= y1:
            continue
        els.append({"i": len(els), "text": text, "desc": desc, "id": rid,
                    "clickable": clickable, "x": (x1 + x2) // 2, "y": (y1 + y2) // 2,
                    "box": [x1, y1, x2, y2]})
    return els


# ---------------------------------------------------------------- analysis
ANALYSIS_NOTES = [
    "referred_by lists the pages (by host) whose content caused requests to a host. "
    "Attribute third-party traffic to the page that referred it, not to whatever was "
    "being tested at the time; a host referred by a page you didn't open usually means a "
    "tab or app that was already open.",
    "tls_failures.client: the phone refused mitmproxy's certificate (certificate pinning, "
    "or the CA isn't trusted by that app). tls_failures.server: mitmproxy couldn't verify "
    "the website's own certificate on the way out - this says nothing about the phone and "
    "is not pinning. QUIC/HTTP3 or TLS-version errors are not pinning either.",
    "Don't call traffic malicious or a compromise without specific evidence. Ad-tech, "
    "analytics and odd-looking sharded domains are common on ad-funded sites.",
]


def _header(entry: dict[str, Any], name: str) -> str:
    for h in entry.get("request", {}).get("headers", []):
        if h.get("name", "").lower() == name:
            return h.get("value", "")
    return ""


def analyse(d: Path, top: int = 40) -> dict[str, Any]:
    res: dict[str, Any] = {"run": d.name, "folder": str(d), "notes": ANALYSIS_NOTES}
    meta = d / "meta.json"
    if meta.exists():
        res["meta"] = json.loads(meta.read_text())
    steps = d / "steps.json"
    if steps.exists():
        try:
            res["steps"] = [{k: v for k, v in s.items() if k in ("time", "action", "result", "error", "skipped")}
                            for s in json.loads(steps.read_text())]
        except (json.JSONDecodeError, AttributeError):
            pass

    har = d / "traffic.har"
    if har.exists():
        entries = json.loads(har.read_text()).get("log", {}).get("entries", [])
        hosts: Counter[str] = Counter()
        refs: dict[str, Counter[str]] = {}
        first_seen: dict[str, str] = {}
        plain: list[str] = []
        for e in entries:
            url = e.get("request", {}).get("url", "")
            u = urlsplit(url)
            host = u.hostname or "?"
            hosts[host] += 1
            first_seen.setdefault(host, str(e.get("startedDateTime", ""))[11:19])
            ref = _header(e, "referer") or _header(e, "origin")
            rh = urlsplit(ref).hostname if ref else None
            if rh and rh != host:
                refs.setdefault(host, Counter())[rh] += 1
            if u.scheme == "http":
                plain.append(f"{host}{u.path}"[:120])

        def row(h: str, c: int) -> dict[str, Any]:
            return {"host": h, "requests": c, "first_seen": first_seen.get(h, ""),
                    "referred_by": [r for r, _ in refs.get(h, Counter()).most_common(3)]}

        app_hosts = [(h, c) for h, c in hosts.most_common() if not BACKGROUND_HOSTS.search(h)]
        bg_hosts = [(h, c) for h, c in hosts.most_common() if BACKGROUND_HOSTS.search(h)]
        res["requests"] = len(entries)
        res["hosts_total"] = len(hosts)
        res["hosts"] = [row(h, c) for h, c in app_hosts[:top]]
        res["background_hosts"] = [row(h, c) for h, c in bg_hosts[:15]]
        # Pages that referred the most other hosts: usually the pages that were open
        top_ref: Counter[str] = Counter()
        for rc in refs.values():
            for r in rc:
                top_ref[r] += 1
        res["top_referring_pages"] = [{"page_host": r, "hosts_referred": n} for r, n in top_ref.most_common(10)]
        res["plain_http"] = {"count": len(plain), "examples": sorted(set(plain))[:10]}

    log = d / "mitmdump.log"
    if log.exists():
        client: Counter[str] = Counter()
        server: Counter[str] = Counter()
        host_pat = re.compile(r"\bfor ([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)|\(([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+):\d+\)")
        for line in log.read_text(errors="replace").splitlines():
            low = line.lower()
            if "handshake failed" not in low:
                continue
            m = host_pat.search(line)
            host = next((g for g in (m.groups() if m else ()) if g), None)
            reason = line.split("handshake failed", 1)[-1].strip(" .:")[:90]
            key = host or reason or "unknown"
            if "server tls handshake failed" in low or "server " in low.split("handshake failed")[0][-30:]:
                server[key] += 1
            else:
                client[key] += 1
        res["tls_failures"] = {"client": client.most_common(20), "server": server.most_common(20)}

    pcap = d / "device.pcap"
    if pcap.exists() and pcap.stat().st_size > 24:
        r = run(["tshark", "-r", str(pcap), "-Y", "dns.flags.response==0",
                 "-T", "fields", "-e", "dns.qry.name"], timeout=180, check=False)
        if r.returncode == 0:
            res["dns_queries"] = Counter(x for x in r.stdout.split() if x).most_common(top)
        else:
            res["dns_error"] = (r.stderr.strip().splitlines() or ["tshark failed"])[-1]
    res["files"] = sorted(f.name for f in d.iterdir() if f.is_file() and not f.name.endswith(".pid"))
    return res


# ---------------------------------------------------------------- server
mcp = FastMCP(
    "lab",
    instructions=(
        "Mobile test lab. Call list_phones first. For a normal test, prefer "
        "run_traffic_test: it starts the phone and the capture, runs your steps, "
        "and always stops both. For exploring, use start_phone, start_capture, "
        "the driving tools, then stop_capture and stop_phone - always stop both "
        "when you finish. Phones in 'wireguard' capture mode: iPhone tunnels must "
        "be switched on and off by the person; tell them when. Phones in 'ap' mode "
        "need nothing switched. On web pages in Chrome (Android), use web_page, web_links "
        "and web_click: they read the page directly. To navigate apps by looking at the "
        "screen, use screenshot_marked then tap_element <number>. Never describe a screen "
        "you haven't actually been shown. When analysing, read the 'notes' in analyse_run's "
        "result: attribute third-party hosts using referred_by (leftover tabs and "
        "background apps are common), treat only client-side TLS failures as possible "
        "pinning, and don't call anything malicious without specific evidence. Say what "
        "you didn't verify. Never put tokens or personal data from "
        "captures in replies: describe them instead."
    ),
)


@mcp.tool()
def list_phones() -> list[dict[str, Any]]:
    """List the lab's phones with their type, state, power control and whether a capture is running."""
    out = []
    for p in phones().values():
        st = android_state(p) if p["type"] == "android" else ios_state(p)
        out.append({**p, "state": st,
                    "capturing": str(active_run(p["name"])) if active_run(p["name"]) else None})
    return out


@mcp.tool()
def start_phone(phone_name: str) -> str:
    """Power on or unpark an Android phone and wait until it's ready. For an iPhone, says what the person must do."""
    p = phone(phone_name)
    if p["type"] == "ios":
        return f"{phone_name} can't be powered remotely. State: {ios_state(p)}. Ask the person to unlock it if the test needs the screen."
    with lock(phone_name):
        r = run(["phonectl", "start", phone_name], timeout=240)
    return (r.stderr + r.stdout).strip() or f"{phone_name} ready"


@mcp.tool()
def stop_phone(phone_name: str, soft: bool = False) -> str:
    """Power off an Android phone (or park it: airplane mode on, screen off, when soft=True or no hub is set up)."""
    phone(phone_name, "android")
    if active_run(phone_name):
        raise LabError(f"{phone_name} is still capturing - call stop_capture first")
    with lock(phone_name):
        r = run(["phonectl", "stop", phone_name] + (["--soft"] if soft else []), timeout=120)
    return (r.stderr + r.stdout).strip()


@mcp.tool()
def start_frida(phone_name: str) -> str:
    """(Re)start frida-server on a rooted Android phone and check it answers."""
    phone(phone_name, "android")
    r = run(["phonectl", "frida", phone_name], timeout=60)
    return (r.stderr + r.stdout).strip()


@mcp.tool()
def start_capture(phone_name: str, label: str, app_id: str | None = None) -> str:
    """Start recording a phone's traffic (decrypted HTTP(S), HAR, and an on-phone PCAP where supported). Returns the run folder."""
    p = phone(phone_name)
    if not LABEL.match(label):
        raise LabError("label: 1-40 letters, digits, '.', '_' or '-'")
    args = ["capturectl", "start", phone_name, label]
    if app_id:
        args += ["--app", check_app_id(app_id)]
    r = run(args, timeout=60)
    folder = r.stdout.strip().splitlines()[-1]
    note = ""
    if p["type"] == "ios" and p.get("capture_mode") != "ap":
        note = " The person must switch the iPhone's WireGuard tunnel ON now."
    return f"capturing into {folder}.{note}"


@mcp.tool()
def stop_capture(phone_name: str) -> dict[str, Any]:
    """Stop recording a phone's traffic. Returns the run folder and its files."""
    p = phone(phone_name)
    r = run(["capturectl", "stop", phone_name], timeout=90)
    folder = r.stdout.strip().splitlines()[-1] if r.stdout.strip() else None
    res: dict[str, Any] = {"log": r.stderr.strip()}
    if folder and Path(folder).is_dir():
        res["run"] = Path(folder).name
        res["files"] = sorted(f.name for f in Path(folder).iterdir() if not f.name.endswith(".pid"))
    if p["type"] == "ios" and p.get("capture_mode") != "ap":
        res["note"] = "Ask the person to switch the iPhone's WireGuard tunnel OFF."
    return res


@mcp.tool()
def capture_status() -> str:
    """Show which phones are capturing right now."""
    return run(["capturectl", "status"]).stdout.strip()


@mcp.tool()
def launch_app(phone_name: str, app_id: str) -> str:
    """Launch an app by package name (Android) or bundle id (iPhone)."""
    p = phone(phone_name)
    check_app_id(app_id)
    if p["type"] == "android":
        adb(p, "shell", "monkey", "-p", app_id, "-c", "android.intent.category.LAUNCHER", "1")
    else:
        run(["pymobiledevice3", "developer", "dvt", "launch", app_id, "--tunnel", p["serial"]], timeout=60)
    return f"launched {app_id} on {phone_name}"


@mcp.tool()
def stop_app(phone_name: str, app_id: str) -> str:
    """Force-stop an Android app."""
    p = phone(phone_name, "android")
    adb(p, "shell", "am", "force-stop", check_app_id(app_id))
    return f"stopped {app_id}"


@mcp.tool()
def reset_app(phone_name: str, app_id: str) -> str:
    """Clear an Android app's data (fresh install state). Only for the app under test."""
    p = phone(phone_name, "android")
    check_app_id(app_id)
    if app_id in PROTECTED_APPS or app_id.startswith(PROTECTED_PREFIXES):
        raise LabError(f"{app_id} is lab or system tooling and can't be reset")
    adb(p, "shell", "pm", "clear", app_id)
    return f"cleared data for {app_id}"


@mcp.tool()
def list_apps(phone_name: str, filter_text: str = "") -> list[str]:
    """List installed third-party apps (Android packages or iPhone bundle ids), optionally filtered."""
    p = phone(phone_name)
    if p["type"] == "android":
        ids = [ln.removeprefix("package:").strip() for ln in adb(p, "shell", "pm", "list", "packages", "-3").splitlines()]
    else:
        out = run(["pymobiledevice3", "apps", "list", "--udid", p["serial"]], timeout=60).stdout
        try:
            ids = list(json.loads(out).keys())
        except json.JSONDecodeError:
            ids = re.findall(r'"([A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+)"\s*:', out)
    ids = sorted(i for i in ids if i and filter_text.lower() in i.lower())
    return ids


# ---------------------------------------------------------------- iOS (WebDriverAgent)
# WDA runs on the iPhone (built and signed once on a Mac). The box starts it with
# pymobiledevice3 and talks to it over the lab Wi-Fi at http://<ap_ip>:8100.
# iOS coordinates are points, not screenshot pixels: use ui_tree's x/y.
_wda_sessions: dict[str, str] = {}
_wda_procs: dict[str, subprocess.Popen] = {}


def wda_base(p: dict[str, Any]) -> str:
    if not p.get("ap_ip"):
        raise LabError(f"{p['name']}: iPhone UI control needs the phone in access-point capture mode (ap:<ip> in capture.conf)")
    return f"http://{p['ap_ip']}:8100"


def wda_http(p: dict[str, Any], method: str, path: str, body: dict | None = None, timeout: float = 30) -> Any:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(wda_base(p) + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            out = json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            out = json.loads(e.read() or b"{}")
        except json.JSONDecodeError:
            raise LabError(f"WebDriverAgent HTTP {e.code} on {path}") from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise LabError(f"WebDriverAgent not reachable on {p['name']}: {e}") from None
    val = out.get("value") if isinstance(out, dict) else None
    if isinstance(val, dict) and val.get("error"):
        raise LabError(f"WebDriverAgent: {val.get('error')}: {str(val.get('message', ''))[:200]}")
    return val


def wda_ready(p: dict[str, Any]) -> bool:
    try:
        v = wda_http(p, "GET", "/status", timeout=3)
        return bool(isinstance(v, dict) and v.get("ready", True))
    except LabError:
        return False


def wda_ensure(p: dict[str, Any]) -> None:
    """Start WebDriverAgent on the iPhone if it isn't answering."""
    if wda_ready(p):
        return
    bundle = p.get("wda_bundle")
    if not bundle:
        raise LabError(f"{p['name']}: set the WebDriverAgent bundle id (…xctrunner) in capture.conf column 5")
    old = _wda_procs.get(p["name"])
    if old and old.poll() is None:
        old.terminate()
    logf = open(CAPTURES / f".wda-{p['name']}.log", "w")  # noqa: SIM115 - kept open for the child
    _wda_procs[p["name"]] = subprocess.Popen(
        ["pymobiledevice3", "developer", "dvt", "xcuitest", bundle, "--tunnel", p["serial"]],
        stdout=logf, stderr=subprocess.STDOUT, start_new_session=True)
    for _ in range(40):
        time.sleep(1)
        if wda_ready(p):
            _wda_sessions.pop(p["name"], None)
            return
    raise LabError(f"WebDriverAgent didn't start on {p['name']} - is the iPhone unlocked and on the lab Wi-Fi? "
                   f"(log: captures/.wda-{p['name']}.log)")


def wda_session(p: dict[str, Any]) -> str:
    wda_ensure(p)
    sid = _wda_sessions.get(p["name"])
    if sid:
        try:
            wda_http(p, "GET", f"/session/{sid}")
            return sid
        except LabError:
            pass
    req = urllib.request.Request(wda_base(p) + "/session", method="POST",
                                 data=json.dumps({"capabilities": {}}).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            out = json.loads(r.read())
    except (urllib.error.URLError, OSError) as e:
        raise LabError(f"couldn't open a WebDriverAgent session: {e}") from None
    sid = out.get("sessionId") or (out.get("value") or {}).get("sessionId")
    if not sid:
        raise LabError("WebDriverAgent didn't return a session id")
    _wda_sessions[p["name"]] = sid
    return sid


_IOS_TEXT_TYPES = ("Button", "StaticText", "Link", "Cell", "TextField", "SecureTextField",
                   "SearchField", "Switch", "Image", "Icon", "Tab", "MenuItem", "Alert", "TextView")


def ios_elements(p: dict[str, Any]) -> list[dict[str, Any]]:
    wda_ensure(p)
    tree = wda_http(p, "GET", "/source?format=json", timeout=60)
    els: list[dict[str, Any]] = []

    def walk(n: dict[str, Any]) -> None:
        t = str(n.get("type", "")).replace("XCUIElementType", "")
        label = (n.get("label") or "").strip()
        name = (n.get("name") or "").strip()
        value = n.get("value")
        value = value.strip() if isinstance(value, str) else ""
        r = n.get("rect") or {}
        visible = n.get("isVisible", "1") in ("1", True, 1) or n.get("isVisible") is None
        if (label or name or value) and t in _IOS_TEXT_TYPES and visible and r.get("width", 0) > 0 and r.get("height", 0) > 0:
            els.append({"i": len(els), "type": t, "text": label or value, "desc": name if name != label else "",
                        "clickable": t in ("Button", "Link", "Cell", "Switch", "Tab", "TextField", "SearchField", "Icon"),
                        "x": int(r["x"] + r["width"] / 2), "y": int(r["y"] + r["height"] / 2),
                        "box": [int(r["x"]), int(r["y"]), int(r["x"] + r["width"]), int(r["y"] + r["height"])]})
        for c in n.get("children") or []:
            walk(c)

    if isinstance(tree, dict):
        walk(tree)
    return els


def ios_tap(p: dict[str, Any], x: int, y: int) -> None:
    sid = wda_session(p)
    wda_http(p, "POST", f"/session/{sid}/wda/tap", {"x": int(x), "y": int(y)})


def elements(p: dict[str, Any]) -> list[dict[str, Any]]:
    return ui_elements(p) if p["type"] == "android" else ios_elements(p)


def tap_at(p: dict[str, Any], x: int, y: int) -> None:
    if p["type"] == "android":
        adb(p, "shell", "input", "tap", str(int(x)), str(int(y)))
    else:
        ios_tap(p, x, y)


def wda_find(p: dict[str, Any], sid: str, predicate: str) -> list[str]:
    """Element ids matching an NSPredicate, found by WebDriverAgent itself (fast:
    no full screen dump)."""
    v = wda_http(p, "POST", f"/session/{sid}/elements", {"using": "predicate string", "value": predicate}) or []
    ids = []
    for e in v if isinstance(v, list) else []:
        eid = e.get("ELEMENT") or e.get("element-6066-11e4-a52e-4f735466cecf")
        if eid:
            ids.append(eid)
    return ids


def wda_swipe_up(p: dict[str, Any], sid: str) -> None:
    r = wda_http(p, "GET", f"/session/{sid}/window/size") or {}
    w, h = int(r.get("width", 375)), int(r.get("height", 667))
    wda_http(p, "POST", f"/session/{sid}/wda/dragfromtoforduration",
             {"fromX": w // 2, "fromY": int(h * 0.8), "toX": w // 2, "toY": int(h * 0.2), "duration": 0.2})
    time.sleep(0.5)


def label_pred(labels: list[str], types: str) -> str:
    quoted = ", ".join("'" + x.replace("'", "\\'") + "'" for x in labels)
    return f"(label IN {{{quoted}}} OR name IN {{{quoted}}}) AND type IN {{{types}}}"


def wda_tap_label(p: dict[str, Any], sid: str, labels: list[str],
                  types: str = "'XCUIElementTypeCell', 'XCUIElementTypeButton', "
                               "'XCUIElementTypeStaticText', 'XCUIElementTypeOther'",
                  expect: str | None = None, verify: bool = True) -> str | None:
    """One attempt: tap an element whose label or name is one of labels. Visible matches are
    tried first; then off-screen ones (iOS scrolls a list row into view when it's tapped).
    Returns the label tapped, or None."""
    pred = label_pred(labels, types)
    visible = wda_find(p, sid, pred + " AND visible == 1")
    others = [i for i in wda_find(p, sid, pred) if i not in visible][:2]
    for eid in visible + others:
        try:
            label = wda_http(p, "GET", f"/session/{sid}/element/{eid}/attribute/label", timeout=10)
        except LabError:
            label = None
        try:
            wda_http(p, "POST", f"/session/{sid}/element/{eid}/click", timeout=15)
        except LabError:
            continue
        time.sleep(1.2)
        if verify:
            # The tap worked if the next screen's item is there, or the tapped item is gone.
            # (iOS keeps the previous page in the element list, so "still present" alone
            # doesn't mean the tap failed when the next screen has appeared.)
            moved = bool(expect and wda_find(p, sid, expect)) or eid not in wda_find(p, sid, pred)
            if not moved:
                continue
        return str(label or labels[0])
    return None


# reset_safari works in stages and remembers where it got to, so a call that runs out of
# time can be continued by calling it again.
_CELLISH = "'XCUIElementTypeCell', 'XCUIElementTypeButton', 'XCUIElementTypeStaticText'"
_CONFIRM_PRED = label_pred(["Clear History", "Clear History and Data"], "'XCUIElementTypeButton'")
_SAFARI_STAGES = [  # (name, labels, types, what the next screen shows)
    ("Apps", ["Apps"], _CELLISH, label_pred(["Safari"], "'XCUIElementTypeCell', 'XCUIElementTypeButton'")),
    ("Safari", ["Safari"], "'XCUIElementTypeCell', 'XCUIElementTypeButton'",
     label_pred(["Clear History and Website Data"], _CELLISH)),
    ("Clear History and Website Data", ["Clear History and Website Data"], _CELLISH, _CONFIRM_PRED),
]


def safari_confirm(p: dict[str, Any], sid: str) -> str:
    """The final page: choose All History, make sure Close All Tabs is on, press Clear History.
    (Before iOS 17 this is a simple alert with a "Clear History and Data" button.)"""
    picked = []
    if wda_tap_label(p, sid, ["All History", "All history"], _CELLISH + ", 'XCUIElementTypeOther'", verify=False):
        picked.append("All History")
    for sw in wda_find(p, sid, "label == 'Close All Tabs' AND type == 'XCUIElementTypeSwitch'")[:1]:
        try:
            val = str(wda_http(p, "GET", f"/session/{sid}/element/{sw}/attribute/value", timeout=10))
            if val in ("0", "false", "False"):
                wda_http(p, "POST", f"/session/{sid}/element/{sw}/click", timeout=15)
                time.sleep(0.8)
            picked.append("Close All Tabs on")
        except LabError:
            pass
    hit = wda_tap_label(p, sid, ["Clear History", "Clear History and Data"], "'XCUIElementTypeButton'", verify=False)
    if not hit:
        raise LabError("found the Clear History page but not its Clear History button - check a screenshot")
    picked.append(hit)
    return " > ".join(picked)


_reset_progress: dict[str, dict[str, Any]] = {}


def _reset_safari_fully(phone_name: str) -> str:
    for _ in range(5):
        r = reset_safari(phone_name)
        if not r.startswith("Not finished"):
            return r
    raise LabError("Safari reset didn't finish")


@mcp.tool()
def reset_safari(phone_name: str) -> str:
    """iPhone: clear Safari's history, website data and open tabs (Settings > Apps > Safari >
    Clear History and Website Data), so a test starts from a clean browser. Each call works for
    up to about 40 seconds; if it says it isn't finished, call it again and it continues."""
    p = phone(phone_name, "ios")
    sid = wda_session(p)
    t0 = time.time()
    budget = float(os.environ.get("LAB_RESET_BUDGET", "40"))
    prog = _reset_progress.get(phone_name)
    if not prog or time.time() - prog["updated"] > 300:
        for bundle in ("com.apple.mobilesafari", "com.apple.Preferences"):
            try:
                wda_http(p, "POST", f"/session/{sid}/wda/apps/terminate", {"bundleId": bundle}, timeout=15)
            except LabError:
                pass
        wda_http(p, "POST", f"/session/{sid}/wda/apps/launch", {"bundleId": "com.apple.Preferences"}, timeout=30)
        time.sleep(2.5)
        prog = {"stage": 0, "done": [], "swipes": 0, "updated": time.time()}
        _reset_progress[phone_name] = prog

    while prog["stage"] < len(_SAFARI_STAGES):
        name, labels, types, expect = _SAFARI_STAGES[prog["stage"]]
        if prog["stage"] < 2 and wda_find(p, sid, _CONFIRM_PRED + " AND visible == 1"):
            prog["stage"] = len(_SAFARI_STAGES)  # already on the final page
            break
        hit = wda_tap_label(p, sid, labels, types, expect=expect)
        if hit:
            prog["done"].append(hit)
            prog["stage"] += 1
            prog["swipes"] = 0
            prog["updated"] = time.time()
            continue
        if prog["stage"] == 0 and prog["swipes"] >= 3:
            # Before iOS 18 there's no Apps entry: Safari is on the main Settings list.
            prog["stage"], prog["swipes"] = 1, 0
            wda_http(p, "POST", f"/session/{sid}/wda/apps/launch", {"bundleId": "com.apple.Preferences"}, timeout=30)
            time.sleep(1.5)
            continue
        if prog["swipes"] >= 15:
            _reset_progress.pop(phone_name, None)
            seen = [e["text"] for e in ios_elements(p)][:25]
            raise LabError(f"couldn't find '{name}' (got as far as: {' > '.join(prog['done']) or 'Settings'}). "
                           f"On screen: {seen}")
        if time.time() - t0 > budget:
            prog["updated"] = time.time()
            return (f"Not finished yet - got as far as: {' > '.join(prog['done']) or 'Settings'}, now looking "
                    f"for '{name}'. Call reset_safari again to continue.")
        wda_swipe_up(p, sid)
        prog["swipes"] += 1
        prog["updated"] = time.time()

    prog["done"].append(safari_confirm(p, sid))
    _reset_progress.pop(phone_name, None)
    time.sleep(1.5)
    wda_http(p, "POST", "/wda/homescreen")
    return f"Safari reset ({time.time() - t0:.0f}s for this call): " + " > ".join(prog["done"])


_last_elements: dict[str, tuple[float, list[dict[str, Any]]]] = {}


def elements_cached(p: dict[str, Any]) -> list[dict[str, Any]]:
    els = elements(p)
    _last_elements[p["name"]] = (time.time(), els)
    return els


def ios_scale(p: dict[str, Any]) -> float:
    """Screenshot pixels per point on an iPhone (2 or 3)."""
    try:
        v = wda_http(p, "GET", "/wda/screen", timeout=10) or {}
        sc = float(v.get("scale") or 0)
        if sc > 0:
            return sc
    except LabError:
        pass
    return 3.0


_display_ids: dict[str, str | None] = {}


def main_display(p: dict[str, Any]) -> str | None:
    """The phone's built-in display (HWC display 0), for phones with more than one display
    (flip phones with a cover screen). None if there's only one or it can't be told."""
    if p["serial"] not in _display_ids:
        out = adb(p, "shell", "dumpsys", "SurfaceFlinger", "--display-id", check=False, timeout=15)
        ids = re.findall(r"^Display (\d+) \(HWC display (\d+)\)", out, re.M)
        primary = next((d for d, hwc in ids if hwc == "0"), ids[0][0] if ids else None)
        _display_ids[p["serial"]] = primary if len(ids) > 1 else None
    return _display_ids[p["serial"]]


def capture_png(p: dict[str, Any]) -> bytes:
    if p["type"] == "android":
        disp = main_display(p)
        cmd = ["adb", "-s", p["serial"], "exec-out", "screencap"] + (["-d", disp] if disp else []) + ["-p"]
        r = subprocess.run(cmd, capture_output=True, timeout=30)
        data = r.stdout
        # Phones with more than one display (e.g. flip phones with a cover screen) print a
        # warning into the same stream before the image: skip to the PNG signature.
        start = data.find(b"\x89PNG\r\n\x1a\n")
        if start < 0:
            msg = (data[:200] + r.stderr[:200]).decode(errors="replace").strip()
            raise LabError(f"screenshot failed: {msg or 'no image returned'}")
        return data[start:]
    if p.get("ap_ip") and wda_ready(p):
        return base64.b64decode(wda_http(p, "GET", "/screenshot", timeout=60))
    tmp = CAPTURES / f".shot-{p['name']}.png"
    run(["pymobiledevice3", "developer", "dvt", "screenshot", str(tmp), "--tunnel", p["serial"]], timeout=60)
    return tmp.read_bytes()


def screen_path(phone_name: str, suffix: str = "") -> Path:
    folder = active_run(phone_name)
    out_dir = (folder / "screens") if folder else (CAPTURES / "screens")
    out_dir.mkdir(parents=True, exist_ok=True)
    return out_dir / f"{phone_name}-{datetime.now():%Y%m%d-%H%M%S}{suffix}.png"


def draw_marks(png: bytes, els: list[dict[str, Any]], scale: float) -> bytes:
    import io

    from PIL import Image as PILImage
    from PIL import ImageDraw, ImageFont

    img = PILImage.open(io.BytesIO(png)).convert("RGB")
    d = ImageDraw.Draw(img)
    size = max(14, img.width // 36)
    font = ImageFont.load_default(size=size)
    colours = [(230, 40, 40), (20, 110, 220), (0, 150, 70), (200, 100, 0), (150, 40, 180)]
    for e in els:
        x1, y1, x2, y2 = (int(v * scale) for v in e["box"])
        c = colours[e["i"] % len(colours)]
        lw = max(2, size // 7)
        d.rectangle([x1, y1, x2, y2], outline=c, width=lw)
        d.rectangle([x1 + lw, y1 + lw, x2 - lw, y2 - lw], outline=(255, 255, 255), width=max(1, lw // 2))
        tag = str(e["i"])
        tw = d.textlength(tag, font=font)
        tx, ty = max(0, x1), max(0, y1 - size - 4) if y1 > size + 4 else y1
        d.rectangle([tx, ty, tx + tw + 8, ty + size + 4], fill=c)
        d.text((tx + 4, ty + 1), tag, fill=(255, 255, 255), font=font)
    out = io.BytesIO()
    img.save(out, format="PNG")
    return out.getvalue()


@mcp.tool(structured_output=False)
def screenshot_marked(phone_name: str):
    """Screenshot with a numbered box around every element found on screen, plus the list of
    those elements. Then call tap_element with a number - no coordinates needed. The best way
    to navigate by looking at the screen."""
    p = phone(phone_name)
    png = capture_png(p)
    els = elements_cached(p)
    scale = ios_scale(p) if p["type"] == "ios" else 1.0
    out = screen_path(phone_name, "-marked")
    out.write_bytes(draw_marks(png, els, scale))
    listing = "\n".join(
        f"{e['i']}: {e.get('type', 'clickable' if e['clickable'] else 'text')} \"{e['text'] or e['desc']}\""
        for e in els)
    return [f"saved {out}\nElements (tap_element <number>):\n{listing or '(none found - use the image and tap)'}",
            Image(path=out)]


@mcp.tool()
def tap_element(phone_name: str, number: int) -> str:
    """Tap an element by its number from the latest screenshot_marked or ui_tree."""
    p = phone(phone_name)
    cached = _last_elements.get(phone_name)
    if not cached:
        raise LabError("call screenshot_marked (or ui_tree) first")
    ts, els = cached
    if time.time() - ts > 300:
        raise LabError("the element list is over 5 minutes old - call screenshot_marked again")
    match = next((e for e in els if e["i"] == number), None)
    if not match:
        raise LabError(f"no element {number} (0-{len(els) - 1})")
    tap_at(p, match["x"], match["y"])
    return f"tapped {number}: '{match['text'] or match['desc']}'"


@mcp.tool()
def start_wda(phone_name: str) -> str:
    """Start WebDriverAgent on an iPhone (needed for taps, typing and ui_tree; started automatically when used)."""
    p = phone(phone_name, "ios")
    wda_ensure(p)
    return f"WebDriverAgent ready on {phone_name}"


@mcp.tool()
def open_url(phone_name: str, url: str) -> str:
    """Open a web URL (Android: default browser; iPhone: Safari)."""
    p = phone(phone_name)
    check_url(url)
    if p["type"] == "android":
        adb(p, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", shlex.quote(url))
    else:
        sid = wda_session(p)
        try:
            wda_http(p, "POST", f"/session/{sid}/url", {"url": url})
        except LabError:
            # Fallback: open Safari and type the address
            wda_http(p, "POST", f"/session/{sid}/wda/apps/launch", {"bundleId": "com.apple.mobilesafari"})
            time.sleep(2)
            for e in ios_elements(p):
                if e["type"] in ("TextField", "Button") and "address" in (e["text"] + e["desc"]).lower():
                    ios_tap(p, e["x"], e["y"])
                    break
            time.sleep(1)
            wda_http(p, "POST", f"/session/{sid}/wda/keys", {"value": list(url + "\n")})
    return f"opened {url}"


@mcp.tool(structured_output=False)
def screenshot(phone_name: str):
    """Take a screenshot. Saved into the active run folder (or captures/screens) and returned as an
    image. To act on what you see, screenshot_marked + tap_element is easier than coordinates."""
    p = phone(phone_name)
    out = screen_path(phone_name)
    out.write_bytes(capture_png(p))
    note = ""
    if p["type"] == "ios":
        note = (f" (iPhone: this image is {ios_scale(p):g}x points; to tap a spot in it, "
                f"use tap with units='pixels')")
    return [f"saved {out}{note}", Image(path=out)]


@mcp.tool()
def ui_tree(phone_name: str) -> list[dict[str, Any]]:
    """List the visible text, labels and buttons on screen with their tap coordinates (Android pixels,
    iPhone points). Each has a number 'i' usable with tap_element. Web pages in a browser often
    show up as a single 'Web View' with no links inside: for those, look at a screenshot
    (screenshot_marked, or tap with units='pixels') or open the URL with open_url."""
    return elements_cached(phone(phone_name))


@mcp.tool()
def tap(phone_name: str, x: int, y: int, units: Literal["points", "pixels"] = "points") -> str:
    """Tap at coordinates. Use units='pixels' for a spot picked from a screenshot image, 'points'
    (default) for coordinates from ui_tree. On Android the two are the same."""
    p = phone(phone_name)
    if p["type"] == "ios" and units == "pixels":
        sc = ios_scale(p)
        x, y = int(round(x / sc)), int(round(y / sc))
    tap_at(p, x, y)
    return f"tapped {x},{y}" + (" (points)" if p["type"] == "ios" else "")


@mcp.tool()
def tap_text(phone_name: str, text: str, exact: bool = False) -> str:
    """Tap the first on-screen element whose text or label contains the given text."""
    p = phone(phone_name)
    want = text.strip().lower()
    for e in elements_cached(p):
        for cand in (e["text"], e["desc"]):
            c = cand.lower()
            if c and ((c == want) if exact else (want in c)):
                tap_at(p, e["x"], e["y"])
                return f"tapped '{cand}' at {e['x']},{e['y']}"
    raise LabError(f"no element with text '{text}' on screen - check ui_tree")


# Buttons that move past welcome, consent, permission and sign-in screens without
# signing in or granting anything beyond what's needed to use the app. Refusing
# options come before accepting ones, so permission prompts get declined.
DISMISS_TEXTS = [
    "use without an account", "continue without an account", "no thanks", "no, thanks",
    "not now", "don't allow", "ask app not to track", "maybe later", "skip",
    "accept & continue", "accept and continue", "got it", "dismiss", "close", "continue", "ok",
]


def dismiss(p: dict[str, Any], rounds: int = 5) -> list[str]:
    tapped: list[str] = []
    last: tuple[str, int, int] | None = None
    for _ in range(max(1, min(rounds, 10))):
        hit = None
        els = elements(p)
        for want in DISMISS_TEXTS:
            for e in els:
                label = (e["text"] or e["desc"]).strip()
                if label.lower().replace("\u2019", "'") == want:
                    hit = (label, e)
                    break
            if hit:
                break
        if not hit:
            break
        key = (hit[0], hit[1]["x"], hit[1]["y"])
        if tapped and key == last:
            break  # the same button is still there after tapping it: stop, don't loop
        last = key
        tap_at(p, hit[1]["x"], hit[1]["y"])
        tapped.append(hit[0])
        time.sleep(2)
    return tapped


@mcp.tool()
def dismiss_dialogs(phone_name: str, rounds: int = 5) -> str:
    """Tap through welcome, consent, permission and sign-in prompts (e.g. 'Use without an account',
    'No thanks', 'Don't Allow', 'Ask App Not to Track') until none are left. Never signs in, and
    declines permission prompts."""
    tapped = dismiss(phone(phone_name), rounds)
    return f"tapped: {', '.join(tapped)}" if tapped else "no dialogs found"


@mcp.tool()
def type_text(phone_name: str, text: str) -> str:
    """Type text into the focused field."""
    p = phone(phone_name)
    if len(text) > 500:
        raise LabError("text too long (max 500 characters)")
    if p["type"] == "android":
        adb(p, "shell", "input", "text", shlex.quote(text.replace(" ", "%s")))
    else:
        sid = wda_session(p)
        wda_http(p, "POST", f"/session/{sid}/wda/keys", {"value": list(text)})
    return f"typed {len(text)} characters"


@mcp.tool()
def press_key(phone_name: str, key: Literal["back", "home", "enter", "recents", "delete", "tab", "wakeup", "escape"]) -> str:
    """Press a key (iPhone supports home, enter, delete and tab)."""
    p = phone(phone_name)
    if p["type"] == "android":
        adb(p, "shell", "input", "keyevent", KEYS[key])
    elif key == "home":
        wda_ensure(p)
        wda_http(p, "POST", "/wda/homescreen")
    elif key in ("enter", "delete", "tab"):
        sid = wda_session(p)
        wda_http(p, "POST", f"/session/{sid}/wda/keys", {"value": [{"enter": "\n", "delete": "\b", "tab": "\t"}[key]]})
    else:
        raise LabError(f"'{key}' isn't available on iPhone (try home, or tap a Back button with tap_text)")
    return f"pressed {key}"


@mcp.tool()
def swipe(phone_name: str, direction: Literal["up", "down", "left", "right"]) -> str:
    """Swipe the screen (up scrolls content down the page)."""
    p = phone(phone_name)
    if p["type"] == "android":
        size = adb(p, "shell", "wm", "size")
        m = re.search(r"(\d+)x(\d+)", size.split("Override size:")[-1])
        w, h = (int(m.group(1)), int(m.group(2))) if m else (1080, 2340)
    else:
        sid = wda_session(p)
        r = wda_http(p, "GET", f"/session/{sid}/window/size") or {}
        w, h = int(r.get("width", 375)), int(r.get("height", 667))
    cx, cy = w // 2, h // 2
    dx, dy = {"up": (0, -h // 3), "down": (0, h // 3), "left": (-w // 3, 0), "right": (w // 3, 0)}[direction]
    x1, y1, x2, y2 = cx - dx // 2, cy - dy // 2, cx + dx // 2, cy + dy // 2
    if p["type"] == "android":
        adb(p, "shell", "input", "swipe", str(x1), str(y1), str(x2), str(y2), "300")
    else:
        wda_http(p, "POST", f"/session/{sid}/wda/dragfromtoforduration",
                 {"fromX": x1, "fromY": y1, "toX": x2, "toY": y2, "duration": 0.3})
    return f"swiped {direction}"


# ---------------------------------------------------------------- web pages (Chrome on Android)
# Chrome exposes its DevTools connection over adb when USB debugging is on (the same one
# desktop chrome://inspect uses). Reading the page from there works whatever it looks like on
# screen, and doesn't need a model that can see images. No root needed.
_cdp_ports: dict[str, int] = {}
_JS_LINKS = r"""
(() => {
  const seen = new Set(); const out = [];
  const els = Array.from(document.querySelectorAll('a[href]'));
  for (const a of els) {
    const href = a.href; if (!href || href.startsWith('javascript:')) continue;
    const text = (a.innerText || a.getAttribute('aria-label') || a.title || '').replace(/\s+/g, ' ').trim();
    const key = text + '|' + href; if (seen.has(key)) continue; seen.add(key);
    const r = a.getBoundingClientRect();
    const shown = r.width > 0 && r.height > 0 && getComputedStyle(a).visibility !== 'hidden';
    a.setAttribute('data-lab-link', String(out.length));
    out.push({i: out.length, text: text.slice(0, 120), href: href.slice(0, 300), shown});
    if (out.length >= 200) break;
  }
  return JSON.stringify(out);
})()
"""
_JS_PAGE = r"""
JSON.stringify({title: document.title, url: location.href, ready: document.readyState,
  text: (document.body ? document.body.innerText : '').replace(/\n{3,}/g, '\n\n').slice(0, %d)})
"""


def cdp_port(p: dict[str, Any]) -> int:
    if p["name"] not in _cdp_ports:
        _cdp_ports[p["name"]] = 9300 + len(_cdp_ports)
    port = _cdp_ports[p["name"]]
    adb(p, "forward", f"tcp:{port}", "localabstract:chrome_devtools_remote", timeout=15)
    return port


def cdp_tab(p: dict[str, Any]) -> dict[str, Any]:
    port = cdp_port(p)
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=10) as r:
            tabs = json.loads(r.read())
    except (urllib.error.URLError, OSError, json.JSONDecodeError):
        raise LabError("Chrome isn't reachable for page reading - open Chrome on the phone first "
                       "(USB debugging must be on)") from None
    pages = [t for t in tabs if t.get("type") == "page" and t.get("webSocketDebuggerUrl")]
    if not pages:
        raise LabError("no open Chrome tab found")
    visible = [t for t in pages if not t.get("description") or '"visible":true' in t.get("description", "")]
    return (visible or pages)[0]


def cdp_eval(p: dict[str, Any], expression: str, timeout: float = 20) -> Any:
    from websockets.sync.client import connect

    tab = cdp_tab(p)
    try:
        with connect(tab["webSocketDebuggerUrl"], open_timeout=10, max_size=20_000_000) as ws:
            ws.send(json.dumps({"id": 1, "method": "Runtime.evaluate",
                                "params": {"expression": expression, "returnByValue": True,
                                           "awaitPromise": True}}))
            deadline = time.time() + timeout
            while time.time() < deadline:
                msg = json.loads(ws.recv(timeout=max(0.1, deadline - time.time())))
                if msg.get("id") == 1:
                    res = msg.get("result", {})
                    if res.get("exceptionDetails"):
                        raise LabError(f"page script error: {str(res['exceptionDetails'].get('text'))[:200]}")
                    return res.get("result", {}).get("value")
    except LabError:
        raise
    except Exception as e:  # websocket/connection errors
        raise LabError(f"couldn't talk to Chrome: {e}") from None
    raise LabError("Chrome didn't answer in time")


def android_only_web(p: dict[str, Any]) -> None:
    if p["type"] != "android":
        raise LabError("web_ tools need Chrome on Android. On iPhone use ui_tree/tap_text "
                       "(Safari exposes its page content there) or screenshot_marked.")


@mcp.tool()
def web_page(phone_name: str, max_chars: int = 4000) -> dict[str, Any]:
    """Read the page open in Chrome on an Android phone: title, URL, load state and visible text.
    Works without seeing the screen, whatever the page looks like."""
    p = phone(phone_name)
    android_only_web(p)
    v = cdp_eval(p, _JS_PAGE % max(500, min(int(max_chars), 20000)))
    return json.loads(v) if isinstance(v, str) else {"result": v}


@mcp.tool()
def web_links(phone_name: str, filter_text: str = "") -> list[dict[str, Any]]:
    """List the links on the page open in Chrome (Android), numbered, with their text and URL
    ('shown' = laid out on the page). Then open one with web_click. Optionally filter by text/URL."""
    p = phone(phone_name)
    android_only_web(p)
    links = json.loads(cdp_eval(p, _JS_LINKS) or "[]")
    if filter_text:
        f = filter_text.lower()
        links = [x for x in links if f in x["text"].lower() or f in x["href"].lower()]
    return links


@mcp.tool()
def web_click(phone_name: str, number: int | None = None, text: str = "") -> str:
    """Click a link on the page open in Chrome (Android): by its number from web_links, or the
    first link whose text contains `text`. Waits for the next page to load."""
    p = phone(phone_name)
    android_only_web(p)
    if number is None and not text:
        raise LabError("give a link number (from web_links) or some of its text")
    if number is None:
        links = json.loads(cdp_eval(p, _JS_LINKS) or "[]")
        want = text.lower()
        match = next((x for x in links if want in x["text"].lower() and x["shown"]), None) \
            or next((x for x in links if want in x["text"].lower()), None)
        if not match:
            raise LabError(f"no link with text '{text}' - check web_links")
        number = match["i"]
    before = (json.loads(cdp_eval(p, _JS_PAGE % 500)) or {}).get("url")
    js = (f"(() => {{ const a = document.querySelector('[data-lab-link=\"{int(number)}\"]');"
          f" if (!a) return 'missing'; a.scrollIntoView({{block: 'center'}}); a.click();"
          f" return a.href; }})()")
    href = cdp_eval(p, js)
    if href == "missing":
        raise LabError(f"link {number} isn't on the page any more - call web_links again")
    for _ in range(30):
        time.sleep(1)
        try:
            pg = json.loads(cdp_eval(p, _JS_PAGE % 500)) or {}
        except LabError:
            continue  # page is changing
        if pg.get("url") != before and pg.get("ready") in ("interactive", "complete"):
            return f"opened {pg.get('url')} - '{pg.get('title', '')}'"
    return f"clicked link {number} ({href}); the page didn't change within 30 s (it may have opened in place or be slow)"


@mcp.tool()
def wait(seconds: float) -> str:
    """Wait (up to 120 seconds), e.g. to let a page load or traffic settle."""
    s = max(0.0, min(float(seconds), 120.0))
    time.sleep(s)
    return f"waited {s:.0f}s"


@mcp.tool()
def list_runs(limit: int = 15) -> list[dict[str, Any]]:
    """List recent capture runs, newest first."""
    runs = sorted((d for d in CAPTURES.iterdir() if d.is_dir() and d.name[:8].isdigit()), reverse=True)
    out = []
    for d in runs[:max(1, min(limit, 100))]:
        meta = {}
        if (d / "meta.json").exists():
            meta = json.loads((d / "meta.json").read_text())
        out.append({"run": d.name, "phone": meta.get("phone"), "app": meta.get("app"),
                    "started": meta.get("started"), "stopped": meta.get("stopped"),
                    "has_summary": (d / "summary.md").exists()})
    return out


@mcp.tool()
def analyse_run(run: str) -> dict[str, Any]:
    """Analyse a run: hosts contacted with the pages that referred them, background hosts, plain-HTTP
    requests, TLS failures split into client-side (possible pinning) and server-side (not about the
    phone), DNS lookups, and the steps that ran. Read the 'notes' field before drawing conclusions."""
    return analyse(run_dir(run))


@mcp.tool()
def read_run_file(run: str, file_name: Literal["summary.md", "meta.json", "mitmdump.log", "pcap.log", "steps.json"],
                  max_chars: int = 20000) -> str:
    """Read a small text file from a run folder."""
    f = run_dir(run) / file_name
    if not f.exists():
        raise LabError(f"{file_name} not in this run")
    return f.read_text(errors="replace")[: max(1000, min(max_chars, 200000))]


@mcp.tool()
def write_summary(run: str, markdown: str) -> str:
    """Save summary.md in a run folder (overwrites)."""
    d = run_dir(run)
    (d / "summary.md").write_text(markdown)
    return f"wrote {d / 'summary.md'}"


class Step(BaseModel):
    action: Literal["open_url", "launch_app", "wait", "tap", "tap_text", "type_text",
                    "press_key", "swipe", "screenshot", "dismiss_dialogs", "web_click"]
    optional: bool = False
    url: str | None = None
    app_id: str | None = None
    seconds: float | None = None
    x: int | None = None
    y: int | None = None
    text: str | None = None
    key: str | None = None
    direction: str | None = None


@mcp.tool()
def run_traffic_test(
    phone_name: str,
    label: str,
    steps: list[Step],
    app_id: str | None = None,
    reset_app_first: bool = False,
    capture_first_run: bool = True,
    settle_seconds: float = 5,
    keep_phone_on: bool = False,
) -> dict[str, Any]:
    """Run a whole traffic test in one call: start the phone, optionally reset the app, start
    the capture, run the steps in order, let traffic settle, stop the capture and the phone,
    and return the analysis. Capture and phone are always stopped, even if a step fails.

    iPhone: reset_app_first works for Safari (com.apple.mobilesafari) only, by clearing its
    history, website data and tabs in Settings; other iOS apps can't be reset.

    With reset_app_first, the app is cleared, launched and its first-run screens
    (welcome, consent, sign-in prompts) tapped through without signing in, so the steps
    begin from a usable app. By default (capture_first_run=true) this happens inside the
    capture, so traffic sent before consent is recorded; set capture_first_run=false to
    keep it out of the capture for a cleaner baseline.

    Step actions: open_url(url), launch_app(app_id), wait(seconds), tap(x,y), tap_text(text),
    type_text(text), press_key(key), swipe(direction), screenshot, dismiss_dialogs,
    web_click(text) (Android Chrome: click the first link whose text contains text).
    Set optional=true on a step that may not apply (e.g. a button that might not appear);
    if it fails it's logged as skipped, not as an error.
    Works on Android and iPhone. On an iPhone, steps that tap or type use WebDriverAgent
    (needs the phone in access-point mode); x/y for tap are points from ui_tree.
    """
    p = phone(phone_name)
    log: list[dict[str, Any]] = []
    started_capture = False
    folder: str | None = None
    errors: list[str] = []

    def first_run(when: str) -> None:
        launch_app(phone_name, app_id or "")
        time.sleep(4)
        tapped = dismiss(p)
        log.append({"step": "setup", "time": datetime.now().isoformat(timespec="seconds"),
                    "action": f"first-run screens ({when})",
                    "result": f"tapped: {', '.join(tapped)}" if tapped else "none found"})

    try:
        if p["type"] == "android":
            start_phone(phone_name)
            if reset_app_first and app_id:
                reset_app(phone_name, app_id)
                if not capture_first_run:
                    first_run("before capture")
        elif reset_app_first and app_id == "com.apple.mobilesafari" and not capture_first_run:
            log.append({"step": "setup", "time": datetime.now().isoformat(timespec="seconds"),
                        "action": "reset Safari (before capture)", "result": _reset_safari_fully(phone_name)})
            reset_app_first = False  # done; don't repeat inside the capture
        start_capture(phone_name, label, app_id)
        started_capture = True
        folder = str(active_run(phone_name)) if active_run(phone_name) else None
        time.sleep(2)
        if p["type"] == "android" and reset_app_first and app_id and capture_first_run:
            first_run("recorded")
        elif p["type"] == "ios" and reset_app_first:
            if app_id == "com.apple.mobilesafari":
                log.append({"step": "setup", "time": datetime.now().isoformat(timespec="seconds"),
                            "action": "reset Safari (recorded)", "result": _reset_safari_fully(phone_name)})
            else:
                log.append({"step": "setup", "action": "reset app",
                            "result": "skipped: iOS can't clear an app's data without reinstalling it"})
        for i, s in enumerate(steps):
            t = datetime.now().isoformat(timespec="seconds")
            try:
                if s.action == "open_url":
                    r = open_url(phone_name, s.url or "")
                elif s.action == "launch_app":
                    r = launch_app(phone_name, s.app_id or app_id or "")
                elif s.action == "wait":
                    r = wait(s.seconds or 3)
                elif s.action == "tap":
                    r = tap(phone_name, s.x or 0, s.y or 0)
                elif s.action == "tap_text":
                    r = tap_text(phone_name, s.text or "")
                elif s.action == "type_text":
                    r = type_text(phone_name, s.text or "")
                elif s.action == "press_key":
                    r = press_key(phone_name, s.key or "back")  # type: ignore[arg-type]
                elif s.action == "swipe":
                    r = swipe(phone_name, s.direction or "up")  # type: ignore[arg-type]
                elif s.action == "dismiss_dialogs":
                    r = dismiss_dialogs(phone_name)
                elif s.action == "web_click":
                    r = web_click(phone_name, text=s.text or "")
                else:
                    r = screenshot(phone_name)[0]
                log.append({"step": i, "time": t, "action": s.action, "result": r})
            except LabError as e:
                if s.optional:
                    log.append({"step": i, "time": t, "action": s.action, "skipped": str(e)})
                else:
                    log.append({"step": i, "time": t, "action": s.action, "error": str(e)})
                    errors.append(f"step {i} ({s.action}): {e}")
        time.sleep(max(0.0, min(settle_seconds, 60.0)))
    except LabError as e:
        errors.append(str(e))
    finally:
        if started_capture:
            try:
                res = stop_capture(phone_name)
                folder = str(CAPTURES / res["run"]) if res.get("run") else folder
            except LabError as e:
                errors.append(f"stop_capture: {e}")
        if p["type"] == "android" and not keep_phone_on:
            try:
                stop_phone(phone_name)
            except LabError as e:
                errors.append(f"stop_phone: {e}")
    result: dict[str, Any] = {"steps": log, "errors": errors}
    if folder and Path(folder).is_dir():
        (Path(folder) / "steps.json").write_text(json.dumps(log, indent=2))
        result["analysis"] = analyse(Path(folder))
    if p["type"] == "ios" and p.get("capture_mode") != "ap":
        result["note"] = "Remind the person to switch the iPhone's WireGuard tunnel OFF."
    return result


# ---------------------------------------------------------------- entry point
def load_token(create: bool) -> str:
    if TOKEN_FILE.exists():
        return TOKEN_FILE.read_text().strip()
    if not create:
        raise SystemExit(f"no token at {TOKEN_FILE}; run: lab-mcp --new-token")
    TOKEN_FILE.parent.mkdir(parents=True, exist_ok=True)
    tok = secrets.token_urlsafe(32)
    TOKEN_FILE.write_text(tok + "\n")
    TOKEN_FILE.chmod(0o600)
    return tok


def serve_http(host: str, port: int) -> None:
    import uvicorn
    from starlette.middleware.base import BaseHTTPMiddleware
    from starlette.responses import JSONResponse

    token = load_token(create=False)
    app = mcp.streamable_http_app()

    class Bearer(BaseHTTPMiddleware):
        async def dispatch(self, request, call_next):
            got = request.headers.get("authorization", "")
            if not secrets.compare_digest(got, f"Bearer {token}"):
                return JSONResponse({"error": "unauthorized"}, status_code=401)
            return await call_next(request)

    app.add_middleware(Bearer)
    uvicorn.run(app, host=host, port=port, log_level="warning")


def main() -> None:
    ap = argparse.ArgumentParser(prog="lab-mcp", description="MCP server for the mobile test lab")
    ap.add_argument("--http", action="store_true", help="serve Streamable HTTP instead of stdio")
    ap.add_argument("--host", default="127.0.0.1", help="HTTP bind address (use the Tailscale IP)")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--new-token", action="store_true", help="create (or show) the HTTP bearer token and exit")
    a = ap.parse_args()
    if a.new_token:
        print(load_token(create=True))
        return
    if a.http:
        serve_http(a.host, a.port)
    else:
        mcp.run("stdio")


if __name__ == "__main__":
    main()
