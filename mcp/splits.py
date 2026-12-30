"""Installs an Android app that comes as several APKs (a split app) from one file.

    splits.py SERIAL FILE     FILE is an .apks, .xapk, .apkm, .zip or .tar with APKs in it

A split app is a base APK plus parts for one processor, screen density, language or feature. The phone needs one part
for its processor and one for its density. All languages and features are installed. What a part is for is read from
its manifest, not from its name. Android itself checks that all parts belong together and are signed by the same maker.
"""

from __future__ import annotations

import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterator

sys.path.insert(0, str(Path(__file__).resolve().parent))
import appfacts  # noqa: E402

ABIS = {"armeabi": "armeabi", "armeabi_v7a": "armeabi-v7a", "arm64_v8a": "arm64-v8a", "x86": "x86", "x86_64": "x86_64"}
DENSITIES = {"ldpi": 120, "mdpi": 160, "tvdpi": 213, "hdpi": 240, "xhdpi": 320, "xxhdpi": 480, "xxxhdpi": 640}
OBB = re.compile(r"(?:main|patch)\.\d{1,10}\.([A-Za-z][\w]*(?:\.\w+)+)\.obb")
# bundletool's other kinds of build, for instant and archived apps and for content an app asks for later
SKIP = ("instant/", "archive/", "asset-slices/", "__MACOSX/")
SPARE = 500_000_000


class Problem(Exception):
    """Something to tell the person."""


@dataclass
class Part:
    name: str  # in the file
    path: Path
    package: str = ""
    version: str = ""
    split: str = ""  # nothing for the base

    @property
    def module(self) -> str:
        """The feature it belongs to. Nothing for the base."""
        return "" if self.split.startswith("config.") else self.split.split(".config.")[0]

    @property
    def config(self) -> str:
        m = re.search(r"(?:^|\.)config\.(.+)$", self.split)
        return m[1] if m else ""


@dataclass
class Device:
    abis: list[str]
    density: int
    sdk: int


# ---------------------------------------------------------------- bundletool's table of contents (toc.pb)
def fields(b: bytes) -> Iterator[tuple[int, Any]]:
    """The fields of one protobuf message: numbers as int, everything else as bytes."""
    def number(at: int) -> tuple[int, int]:
        v = shift = 0
        while True:
            c = b[at]
            at, v, shift = at + 1, v | (c & 127) << shift, shift + 7
            if c < 128:
                return v, at
    at = 0
    while at < len(b):
        key, at = number(at)
        kind = key & 7
        if kind == 0:
            v, at = number(at)
        elif kind == 2:
            n, at = number(at)
            v, at = b[at:at + n], at + n
        elif kind in (1, 5):
            n = 8 if kind == 1 else 4
            v, at = b[at:at + n], at + n
        else:
            raise ValueError("not a table of contents")
        yield key >> 3, v


def sub(b: bytes, *path: int) -> list[Any]:
    found: list[Any] = [b]
    for want in path:
        found = [v for x in found for k, v in fields(x) if k == want]
    return found


def variant(toc: bytes, sdk: int) -> set[str]:
    """bundletool can put several builds of the same parts in one file, for different Android versions. The names of
    the parts in the newest one this phone can use."""
    best: tuple[int, set[str]] = (-1, set())
    for v in sub(toc, 1):
        names = {n.decode() for n in sub(v, 2, 2, 2) if n.startswith(b"splits/")}
        least = max([x for x in sub(v, 1, 1, 1, 1, 1) if isinstance(x, int)] or [0])
        if names and best[0] < least <= sdk:
            best = (least, names)
    return best[1]


# ---------------------------------------------------------------- which parts this phone needs
def choose(parts: list[Part], d: Device) -> list[Part]:
    bases = [p for p in parts if not p.split]
    if not bases:
        raise Problem("the base APK is missing: there are only add-on parts here. Get the complete set")
    if len(bases) > 1:
        raise Problem(f"there are {len(bases)} complete apps in that file. Choose one that holds a single app")
    base = bases[0]
    for p in parts:
        if p.package != base.package:
            raise Problem(f"the parts are from different apps: {base.package} and {p.package}")
        if p.version != base.version:
            raise Problem(f"the parts are from different versions of the app: {base.version} and {p.version}")
    names = [p.split for p in parts]
    twice = next((n for n in names if names.count(n) > 1), None)
    if twice is not None:
        raise Problem(f"there are two different parts called {twice}, and nothing says which one is for this phone")
    made_for = {ABIS[p.config] for p in parts if p.config in ABIS}
    abi = next((a for a in d.abis if a in made_for), "")
    if made_for and not abi:
        raise Problem(f"the app's code is for {', '.join(sorted(made_for))}, and this phone runs {', '.join(d.abis)}")

    def density(module: str) -> str:
        have = sorted((DENSITIES[p.config], p.config) for p in parts if p.module == module and p.config in DENSITIES)
        return next((c for n, c in have if n >= d.density), have[-1][1] if have else "")

    return [base] + [p for p in parts if p.split and (ABIS[p.config] == abi if p.config in ABIS
                                                      else p.config == density(p.module) if p.config in DENSITIES else True)]


# ---------------------------------------------------------------- the file
def unpack(file: Path, into: Path, sdk: int) -> tuple[list[Part], list[tuple[str, Path]]]:
    """Copies the APKs and expansion files out, under names of our own. Names in the file never become paths."""
    parts, extra = [], []
    try:
        z: Any = tarfile.open(file) if file.suffix == ".tar" else zipfile.ZipFile(file)
    except (zipfile.BadZipFile, tarfile.TarError):
        raise Problem("that file is damaged, or it's an old encrypted .apkm. Get it again as .apkm, .xapk or .apks") from None
    with z:
        if isinstance(z, tarfile.TarFile):
            inside = [(i.name, i.size, i) for i in z.getmembers() if i.isfile()]
        else:
            inside = [(i.filename, i.file_size, i) for i in z.infolist() if not i.is_dir()]
        inside = [x for x in inside if not x[0].startswith(SKIP) and not x[0].rsplit("/", 1)[-1].startswith("._")]
        toc = next((z.read(i) for n, s, i in inside if n == "toc.pb" and s < 20_000_000), None)
        if toc is not None:
            try:
                mine = variant(toc, sdk)
            except (ValueError, IndexError, UnicodeDecodeError):
                mine = set()
            if mine:
                inside = [x for x in inside if x[0] in mine]
        inside = [x for x in inside if x[0].lower().endswith((".apk", ".obb"))]
        if not any(n.lower().endswith(".apk") for n, _, _ in inside):
            raise Problem("there's no APK in that file")
        if len(inside) > 400:
            raise Problem("that file holds too many parts to be one app")
        if sum(s for _, s, _ in inside) + SPARE > shutil.disk_usage(into).free:
            raise Problem("the box doesn't have enough free space to unpack that app")
        for n, (name, _, i) in enumerate(inside):
            apk = name.lower().endswith(".apk")
            to = into / f"{n:03}.{'apk' if apk else 'obb'}"
            with (z.extractfile(i) if isinstance(z, tarfile.TarFile) else z.open(i)) as src, to.open("wb") as out:
                shutil.copyfileobj(src, out, 1 << 20)
            if apk:
                parts.append(read(name, to))
            else:
                extra.append((name.rsplit("/", 1)[-1], to))
    return parts, extra


def read(name: str, path: Path) -> Part:
    try:
        with zipfile.ZipFile(path) as z:
            a = appfacts.parse_xml(z.read("AndroidManifest.xml"))
    except (zipfile.BadZipFile, KeyError, ValueError, IndexError, struct.error):
        raise Problem(f"{name.rsplit('/', 1)[-1]} isn't a readable APK") from None
    return Part(name, path, str(a.attrs.get("package", "")), str(a.get("versionCode", "")), str(a.attrs.get("split", "") or ""))


# ---------------------------------------------------------------- the phone
def adb(serial: str, *args: str, timeout: int = 60) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["adb", "-s", serial, *args], capture_output=True, text=True, timeout=timeout, check=False)


def device(serial: str) -> Device:
    r = adb(serial, "shell", "getprop ro.product.cpu.abilist; getprop ro.build.version.sdk; wm density")
    lines = r.stdout.splitlines()
    numbers = re.findall(r"density: (\d+)", r.stdout)  # the last one is the one in use
    if r.returncode or len(lines) < 3 or not lines[0].strip() or not lines[1].strip().isdigit():
        raise Problem("the phone didn't answer. " + r.stderr.strip()[-150:])
    return Device([a.strip() for a in lines[0].split(",") if a.strip()], int(numbers[-1]) if numbers else 480, int(lines[1]))


def expansion(serial: str, package: str, files: list[tuple[str, Path]]) -> list[str]:
    """Big game files that come beside the APKs. The app is installed either way, so a problem here is only a note."""
    notes = []
    for name, path in files:
        m = OBB.fullmatch(name)
        if not m or m[1] != package:
            notes.append(f"{name[:80]} was left out: it isn't named as one of this app's expansion files")
            continue
        to = f"/sdcard/Android/obb/{package}/{name}"
        adb(serial, "shell", f"mkdir -p /sdcard/Android/obb/{package}")
        r = adb(serial, "push", str(path), to, timeout=1800)
        there = adb(serial, "shell", f"stat -c %s {to}").stdout.strip()
        if r.returncode or there != str(path.stat().st_size):
            notes.append(f"{name} couldn't be copied, so the app may download it again or not start")
    return notes


def main(serial: str, file: Path) -> int:
    with tempfile.TemporaryDirectory(dir=file.parent) as t:
        try:
            d = device(serial)
            parts, extra = unpack(file, Path(t), d.sdk)
            use = choose(parts, d)
            r = adb(serial, "install-multiple" if len(use) > 1 else "install", "-r", *(str(p.path) for p in use), timeout=1800)
            said = (r.stdout + "\n" + r.stderr).strip()
            if r.returncode or "Success" not in r.stdout:
                raise Problem("Android refused it: " + (said[-300:] or "no reason given"))
            notes = expansion(serial, use[0].package, extra)
        except Problem as e:
            print(str(e), file=sys.stderr)
            return 1
        except subprocess.TimeoutExpired:
            print("the phone took too long to answer", file=sys.stderr)
            return 1
        except (OSError, EOFError, RuntimeError, NotImplementedError, zipfile.BadZipFile, tarfile.TarError, zipfile.zlib.error) as e:
            print(f"the file couldn't be unpacked: {str(e)[:200] or type(e).__name__}", file=sys.stderr)
            return 1
    left = len(parts) - len(use)
    print(f"Success: {use[0].package}, {len(use)} of {len(parts)} parts" + (f". {left} {'is' if left == 1 else 'are'} for other phones" if left else ""))
    for n in notes:
        print("NOTE: " + n)
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: splits.py SERIAL FILE")
    sys.exit(main(sys.argv[1], Path(sys.argv[2])))
