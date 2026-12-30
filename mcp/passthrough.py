"""Lets connections that refuse the lab's certificate through unread, so the app still works.

Loaded by mitmdump with every capture. An app that pins its certificates, or doesn't trust an added
one, stops working when the lab sits in between. The first refusals are recorded, because they're
the evidence. After that, connections from this phone to that one host are passed on as they are:
encrypted, not read and not changed. Everything else is still decrypted.

  pass.json        what lab-mcp asks for: {"auto": true, "hosts": [...], "decrypt": [...]}
  pass_state.json  what is happening now, host by host

A host that has been decrypted in this capture is never passed by itself, since something on the
phone does accept the certificate there. Asking for it in "hosts" still works.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path

NEEDED = {"certificate": 1, "closed": 2, "after": 2, "other": 2}  # refusals of each kind before it's let through
KEEP = "example.com"  # the lab's own test page, which must never reach a server
_CERT = re.compile(r"unknown ca|bad certificate|certificate unknown|certificate revoked|certificate expired|unsupported certificate", re.I)


def covers(patterns, host: str) -> str | None:
    """The first pattern that names this host: "*", "*.example.com" (also example.com itself) or a full name."""
    for p in patterns or []:
        if p == "*" or p == host or (p.startswith("*.") and (host == p[2:] or host.endswith(p[1:]))):
            return p
    return None


class PassThrough:
    def __init__(self) -> None:
        self.dir = Path(os.environ.get("LAB_RUN_DIR", "/nonexistent"))
        # Off for a capture with an untrusted certificate: there, what gets refused is the whole question
        self.auto = os.environ.get("LAB_PASS", "auto") != "off"
        self.stamp = 0
        self.want: dict = {}
        self.hosts: dict[str, dict] = {}
        self.open: dict[str, tuple[str, float]] = {}

    def now(self) -> dict:
        try:
            s = (self.dir / "pass.json").stat().st_mtime_ns
            if s != self.stamp:
                self.want, self.stamp = json.loads((self.dir / "pass.json").read_text()), s
                for h, x in self.hosts.items():  # asked to read it again: start counting afresh
                    if covers(self.want.get("decrypt"), h):
                        x["passing"], x["since"] = False, None
                self.save()
        except (OSError, ValueError):
            pass
        return self.want

    def at(self, host: str) -> dict:
        return self.hosts.setdefault(host, {"refused": {}, "decrypted": 0, "passing": False, "since": None, "passed": 0, "asked": False, "ports": []})

    def save(self) -> None:
        shown = {h: x for h, x in self.hosts.items() if x["refused"] or x["passed"] or x["passing"]}
        try:
            tmp = self.dir / "pass_state.tmp"
            tmp.write_text(json.dumps({"auto": self.want.get("auto", self.auto), "hosts": shown}))
            tmp.replace(self.dir / "pass_state.json")
        except OSError:
            pass

    def port(self, host: str, client) -> None:
        """Where on the phone it came from, which is what tells whose connection it was."""
        p = self.at(host)["ports"]
        p.append([client.peername[1], round(client.timestamp_start or time.time(), 1)])
        del p[:-40]

    def refused(self, host: str, how: str, client) -> None:
        x = self.at(host)
        self.port(host, client)
        x["refused"][how] = x["refused"].get(how, 0) + 1
        w = self.now()
        if (w.get("auto", self.auto) and not x["decrypted"] and not x["passing"] and host != KEEP
                and not covers(w.get("decrypt"), host) and x["refused"][how] >= NEEDED[how]):
            x["passing"], x["since"] = True, round(time.time(), 1)
        self.save()

    @staticmethod
    def name(context) -> str:
        c = context.client
        a = context.server.address
        return (c.sni or (a[0] if a else "") or "?").lower().rstrip(".")

    def tls_clienthello(self, data) -> None:
        host, w = (data.client_hello.sni or "").lower().rstrip("."), self.now()
        if not host:
            host = self.name(data.context)
        asked = covers(w.get("hosts"), host)
        if (covers(w.get("decrypt"), host) and asked != host) or (host == KEEP and asked != host):
            return
        if asked or (host in self.hosts and self.hosts[host]["passing"]):
            data.ignore_connection = True
            x = self.at(host)
            x["passed"] += 1
            self.port(host, data.context.client)
            x["asked"] = bool(asked)
            x["since"] = x["since"] or round(time.time(), 1)
            self.save()

    def tls_failed_client(self, data) -> None:
        why = data.conn.error or ""
        if "Cannot parse ClientHello" in why or why == "connection closed early":
            return
        self.refused(self.name(data.context), "certificate" if _CERT.search(why) else "closed" if why == "connection closed" else "other", data.context.client)

    # Some apps finish the handshake, look at the certificate, and only then hang up without a word
    def tls_established_client(self, data) -> None:
        self.open[data.context.client.id] = (self.name(data.context), time.time())

    def used(self, client) -> None:
        got = self.open.pop(client.id, None)
        if got:
            self.at(got[0])["decrypted"] += 1

    def requestheaders(self, f) -> None:
        self.used(f.client_conn)

    def tcp_message(self, f) -> None:
        if f.messages[-1].from_client:
            self.used(f.client_conn)

    def client_disconnected(self, client) -> None:
        got = self.open.pop(client.id, None)
        # One held open for a while and never used is a spare connection, not a refusal
        if got and time.time() - got[1] < 3:
            self.refused(got[0], "after", client)

    def done(self) -> None:
        self.save()


addons = [PassThrough()]
