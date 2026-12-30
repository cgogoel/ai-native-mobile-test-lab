"""Stops requests that would change something on a server: deleting, buying, paying, signing up and the like.

Loaded by mitmdump with every capture. It does nothing until lab-mcp writes shield.json into the run folder. A stopped
request never leaves the box. The app gets "403" from the lab, as if the server had refused, and blocked.jsonl notes the
kind of request and where it was going, without what was in it.

It goes by the kind of request, the words in its address, and the name of a GraphQL operation. So it can miss one with an
unusual name, or stop a harmless one: the notes show which. Apps need ordinary POSTs to load and sign in, so those go on.
Connections let through unread (passthrough.py) can't be looked at, so nothing is stopped there.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from urllib.parse import unquote, urlsplit

THING = r"(orders?|bookings?|payments?|purchases?|transactions?|transfers?|accounts?|users?|profiles?|members?|posts?|comments?|messages?|reviews?|address(es)?|cards?|devices?|items?|subscriptions?)"
# Whole words of an address, so "display" isn't "pay" and "/orders/history" isn't placing one
WORDS = [
    ("deletes something", r"(delete|remove|destroy|erase|purge|wipe|terminate|deactivate|close[-_]?account)"),
    ("buys or pays", r"(checkout|purchase|buy|pay|payments?|charge|place[-_]?order|submit[-_]?order|create[-_]?order|donate|tip|top[-_]?up|recharge|refund)"),
    ("moves money", r"(transfer|transfers|withdraw|withdrawal|payout|payouts|send[-_]?money|remit)"),
    ("cancels something", r"(cancel|cancellation|unsubscribe|revoke)"),
    ("signs up or changes an account", r"(sign[-_]?up|signup|create[-_]?account|register[-_]?user|(change|reset|update|forgot)[-_]?(password|email|phone|pin))"),
    ("sends or publishes something", r"(publish|send[-_]?(message|sms|email|invite)|invite|invitations?)"),
]
PLACES = [(why, re.compile(rf"(^|[/._-]){w}($|[/._-])", re.I)) for why, w in WORDS]
# "deleteOrder", "PlaceOrderMutation"
NAMED = [(w, re.compile(r)) for w, r in [
    ("deletes something", r"^(delete|remove|destroy|erase|deactivate|close)(?=[A-Z_]|$)"), ("buys or pays", r"^(checkout|purchase|buy|pay|charge|placeOrder|submitOrder|createOrder|createPayment|confirmPayment|donate|refund)(?=[A-Z_]|$)"),
    ("moves money", r"^(transfer|withdraw|sendMoney|createTransfer|createPayout)(?=[A-Z_]|$)"), ("cancels something", r"^(cancel|unsubscribe|revoke)(?=[A-Z_]|$)"),
    ("signs up or changes an account", r"^(signUp|signup|createAccount|registerUser|createUser|(change|reset|update)(Password|Email|Phone))(?=[A-Z_]|$)"), ("sends or publishes something", r"^(publish|sendMessage|sendSms|sendEmail|sendInvite|invite|createPost|createComment|createReview)(?=[A-Z_]|$)")]]
# Asking about such a thing isn't doing it. Nor is reporting that a button was seen
HARMLESS = re.compile(r"(^|[/._-])(history|list|status|options|methods?|quote|estimate|preview|config|settings|search|check|validate|analytics|events?|log|logs|metrics|track|tracking|telemetry|collect|batch|crash(es)?)($|[/._-])", re.I)
CREATES = re.compile(rf"(^|/){THING}/?$", re.I)
MONEY = re.compile(r"(^|/)(orders?|bookings?|payments?|purchases?|transactions?|transfers?|subscriptions?)/?$", re.I)


def operation(body: bytes) -> list[str]:
    """Names of the changes a GraphQL request asks for."""
    try:
        doc = json.loads(body[:400_000])
    except ValueError:
        return []
    out: list[str] = []
    for d in doc if isinstance(doc, list) else [doc]:
        if not isinstance(d, dict):
            continue
        q = d.get("query")
        if isinstance(q, str) and re.match(r"\s*mutation\b", q):
            out += re.findall(r"^\s*mutation\s+(\w+)", q)
            inner = q.partition("{")[2]
            out += re.findall(r"^\s*(?:\w+\s*:\s*)?(\w+)", inner)[:1]
        elif not isinstance(q, str) and isinstance(d.get("operationName"), str) and "variables" in d:
            out.append(re.sub(r"Mutation$", "", d["operationName"]))
    return [o[0].lower() + o[1:] for o in out if o]


def change(method: str, path: str, body: bytes = b"") -> str:
    """What the request would do, or "" if it looks harmless."""
    method, path = method.upper(), unquote(urlsplit(path).path)
    if method == "DELETE":
        return "deletes something"
    if method in ("HEAD", "OPTIONS", "CONNECT", "TRACE"):
        return ""
    hit = next((why for why, w in PLACES if w.search(path)), "")
    if method == "GET":   # only an address that ends in the deed itself
        last = path.rstrip("/").rsplit("/", 1)[-1]
        return hit if hit and re.fullmatch(WORDS[0][1] + "|" + WORDS[3][1], last, re.I) else ""
    for o in operation(body) if b"{" in body[:50] else []:
        why = next((w for w, r in NAMED if r.search(o)), "")
        if why:
            return why
    if hit and not HARMLESS.search(path):
        return hit
    if method == "POST" and MONEY.search(path) and not HARMLESS.search(path):
        return "buys or pays"
    if method in ("PUT", "PATCH") and re.search(rf"(^|/){THING}(/[^/]+)?/?$", path, re.I) and not re.search(r"(^|/)devices?(/|$)", path, re.I) and not HARMLESS.search(path):
        return "changes something that's there"
    return ""


class Shield:
    def __init__(self) -> None:
        self.dir = Path(os.environ.get("LAB_RUN_DIR", "/nonexistent"))
        self.stamp, self.rules = 0, {}

    def now(self) -> dict:
        try:
            s = (self.dir / "shield.json").stat().st_mtime_ns
            if s != self.stamp:
                self.rules, self.stamp = json.loads((self.dir / "shield.json").read_text()), s
        except (OSError, ValueError):
            pass
        return self.rules

    def request(self, f) -> None:
        r = self.now()
        if not r.get("on") or f.response:
            return
        host = f.request.pretty_host.lower()
        if any(host == h or host.endswith("." + h) for h in r.get("skip", [])):   # the phone's own services
            return
        why = change(f.request.method, f.request.path, f.request.raw_content or b"")
        if not why:
            return
        from mitmproxy import http
        f.response = http.Response.make(403, b'{"error":"Stopped by the test lab"}', {"Content-Type": "application/json", "X-Test-Lab": "stopped"})
        path = re.sub(r"(?<=/)([0-9a-fA-F-]{8,}|\d+|[^/]*@[^/]*)(?=/|$)", "*", urlsplit(f.request.path).path)[:160]
        with (self.dir / "blocked.jsonl").open("a") as h:
            h.write(json.dumps({"time": time.strftime("%H:%M:%S"), "method": f.request.method, "place": host + path, "why": why}) + "\n")


addons = [Shield()]
