#!/usr/bin/env python3
"""Copies an app's source for a release build and writes marked text in another form.

  pack.py <source> <copy> [domain]

Text inside t("...") is replaced. With a domain, the app talks to that one instead of marlpost.example.
Swift has no tool for shortening names, so names.txt next to an Xcode project lists the ones changed here.
"""
import base64, random, re, shutil, sys
from pathlib import Path

src, dst = Path(sys.argv[1]), Path(sys.argv[2])
domain = sys.argv[3] if len(sys.argv) > 3 else ""
if dst.exists():
    sys.exit(f"{dst} is there already: use a new folder")
shutil.copytree(src, dst, ignore=shutil.ignore_patterns("build", ".gradle", "DerivedData", "*.xcuserstate"))
rnd = random.Random(418)


def packed(m: re.Match) -> str:
    text = m[1].replace('\\"', '"').encode()
    k = rnd.randrange(1, 255)
    return 't("%s", %d)' % (base64.b64encode(bytes(b ^ ((k + i * 7) & 255) for i, b in enumerate(text))).decode(), k)


names = [x for x in (src / "names.txt").read_text().split() if x] if (src / "names.txt").exists() else []
short = {n: "abcdefghijklmnopqrstuvwxyz"[i % 26].upper() * (i // 26 + 1) + str(rnd.randrange(10, 99)) for i, n in enumerate(names)}
lower = {n: x[0].lower() + x[1:] if n[0].islower() else x for n, x in short.items()}


def shortened(s: str) -> str:
    """Every use of a listed name outside of text."""
    listed = "|".join(map(re.escape, names))
    s = re.sub(r"\\\((%s)(?!\w)" % listed, lambda m: "\\(" + lower[m[1]], s)   # used inside "\(...)"
    parts = re.split(r'("(?:[^"\\\n]|\\.)*")', s)
    return "".join(x if i % 2 else re.sub(r"(?<!\w)(%s)(?!\w)" % listed, lambda m: lower[m[1]], x) for i, x in enumerate(parts))


for p in dst.rglob("*"):
    if p.suffix not in (".java", ".xml", ".swift", ".plist", ".pbxproj") or not p.is_file():
        continue
    s = p.read_text()
    if domain:
        s = s.replace("marlpost.example", domain)
    if p.suffix in (".java", ".swift") and p.stem != "Tx":
        s = re.sub(r'(?<![\w.])t\("((?:[^"\\]|\\")*)"\)', packed, s)
        if names and p.suffix == ".swift":
            s = shortened(s)
    p.write_text(s)
