"""Notes which app each of an Android phone's connections belongs to, for the length of a capture.

    python3 -I owners.py SERIAL RUN_FOLDER

A capture covers the whole phone. Android keeps a list of open connections with the app that owns
each (/proc/net/tcp), so this reads that list a few times a second over adb and writes down every
connection it hasn't seen: the port on the phone, the server, and the app's number. Nothing on the
phone is changed. The port is what ties it to the recorded traffic. A connection shorter than one
reading can be missed, and then stays "unknown".

  owners.json   {"packages": {"10234": ["com.example"]}, "connections": [[port, server, uid, first, last], ...]}
"""

from __future__ import annotations

import json
import signal
import subprocess
import sys
import time
from pathlib import Path

LIST = "cat /proc/net/tcp /proc/net/tcp6 2>/dev/null"
SYSTEM = {0: "Android (root)", 1000: "Android (system)", 1001: "Android (phone)", 1010: "Android (Wi-Fi)", 1013: "Android (media)", 1021: "Android (location)", 1073: "Android (network)", 2000: "adb"}


def address(h: str) -> str:
    ip, _, port = h.partition(":")
    b = b"".join(bytes.fromhex(ip[i:i + 8])[::-1] for i in range(0, len(ip), 8))
    if len(b) == 16 and b[:12] == b"\0" * 10 + b"\xff\xff":
        b = b[12:]
    name = ".".join(map(str, b)) if len(b) == 4 else ":".join(f"{b[i] << 8 | b[i + 1]:x}" for i in range(0, 16, 2))
    return f"{name}:{int(port, 16)}"


def parse(line: str) -> tuple[int, str, int] | None:
    """(port on the phone, server, uid) of one line, if it's a connection to somewhere else."""
    f = line.split()
    # 0A is waiting for connections, 06 is over and no longer has an owner
    if len(f) < 8 or not f[0].endswith(":") or f[3] in ("0A", "06"):
        return None
    try:
        there, port, uid = address(f[2]), int(f[1].partition(":")[2], 16), int(f[7])
    except ValueError:
        return None
    if there.startswith(("127.", "0.0.0.0:", "0:0:0:0:0:0:0:")):
        return None
    return port, there, uid


def packages(text: str) -> dict[str, list[str]]:
    out: dict[str, list[str]] = {}
    for line in text.splitlines():
        name, _, uid = line.strip().removeprefix("package:").partition(" uid:")
        for u in uid.split(","):
            if u.isdigit():
                out.setdefault(str(int(u) % 100000), []).append(name)
    return out


def owner(uid: int, names: dict[str, list[str]]) -> str:
    n = names.get(str(uid % 100000))
    return n[0] if n else SYSTEM.get(uid % 100000, f"user {uid}")


class Match:
    """Finds the owner of a recorded connection by its port and time."""

    def __init__(self, folder: Path, app: str) -> None:
        try:
            d = json.loads((folder / "owners.json").read_text())
        except (OSError, ValueError):
            d = {}
        self.names: dict[str, list[str]] = d.get("packages", {})
        self.package = app  # apps from one maker can share a number, so name the one under test
        self.app = next((u for u, n in self.names.items() if app and app in n), None)
        self.by_port: dict[int, list[list]] = {}
        for c in d.get("connections", []):
            self.by_port.setdefault(c[0], []).append(c)
        self.known = bool(self.by_port)

    def __call__(self, port: int, at: float) -> str:
        """The app's package, or "" if this connection wasn't seen."""
        near = [c for c in self.by_port.get(port, []) if c[3] - 4 <= at <= c[4] + 1]
        if not near:
            return ""
        uid = min(near, key=lambda c: abs(c[3] - at))[2]
        return self.package if self.app and str(uid % 100000) == self.app else owner(uid, self.names)


def main() -> None:
    serial, folder = sys.argv[1], Path(sys.argv[2])
    adb = ["adb", "-s", serial, "shell"]

    def once(cmd: str) -> str:
        try:
            return subprocess.run([*adb, cmd], capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL).stdout
        except (OSError, subprocess.TimeoutExpired):
            return ""

    names = packages(once("pm list packages -U"))
    # The echo ends the loop on the phone once nobody is listening any more
    loop = f"while echo; do {LIST}; sleep 0.25; done"
    # Android may not show the list to adb. A rooted phone shows it to root
    if "local_address" not in once(LIST):
        loop = f"su -c '{loop}'"
    seen: dict[tuple[int, str, int], list[float]] = {}
    state = {"stop": False}
    proc: subprocess.Popen[str] | None = None

    def save() -> None:
        tmp = folder / "owners.tmp"
        tmp.write_text(json.dumps({"packages": names, "connections": [[*k, round(v[0], 2), round(v[1], 2)] for k, v in seen.items()]}))
        tmp.replace(folder / "owners.json")

    def end(*_: object) -> None:
        state["stop"] = True
        if proc:
            proc.terminate()

    signal.signal(signal.SIGINT, end)
    signal.signal(signal.SIGTERM, end)
    saved = 0.0
    while not state["stop"]:
        proc = subprocess.Popen([*adb, loop], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL, text=True, errors="replace")
        assert proc.stdout
        for line in proc.stdout:
            got = parse(line)
            now = time.time()
            if got:
                seen.setdefault(got, [now, now])[1] = now
            if now - saved > 5:
                save()
                saved = now
        proc.wait()
        if not state["stop"]:
            time.sleep(2)  # the phone went away for a moment
    save()


if __name__ == "__main__":
    main()
