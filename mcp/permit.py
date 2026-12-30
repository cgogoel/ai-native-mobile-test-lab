"""Builds a second probe app that asks for one permission, to try a component that permission guards.

Android fixes an app's permissions when it's installed, so there's one build for each permission. The ordinary
probe keeps none, so what it reaches still means "any app can". This one has a name of its own, the ordinary
probe's code, and nothing but the screen and the instrumentation needed to try something.

If nothing on the phone defines the permission, the build defines it itself, as any app could. It must be taken
off the phone afterwards: Android refuses to install an app that defines a permission another app already has.
"""

from __future__ import annotations

import re
import subprocess
import tempfile
import zipfile
from pathlib import Path

ID = "org.testlab.permit"
JAR = Path("/usr/lib/android-sdk/platforms/android-23/android.jar")
NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_-]*)+$")
# Android's and Google's own say nothing about the app's, and some of them give real access to the phone
OWN = re.compile(r"^(android|androidx|com\.android|com\.google\.android)\.")

MANIFEST = """<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{id}" android:versionCode="1" android:versionName="1">
  <uses-sdk android:minSdkVersion="23" android:targetSdkVersion="33"/>
  {define}
  <uses-permission android:name="{permission}"/>
  <uses-permission android:name="android.permission.QUERY_ALL_PACKAGES"/>
  <application android:label="Test Lab Permission Probe" android:allowBackup="false">
    <activity android:name="org.testlab.probe.Caller" android:exported="false" android:excludeFromRecents="true"/>
  </application>
  <instrumentation android:name="org.testlab.probe.Probe" android:targetPackage="{id}"/>
</manifest>
"""


def refuse(permission: str) -> str:
    """Why this permission isn't tried, or ""."""
    if len(permission) > 200 or not NAME.match(permission):
        return "that isn't a permission's name"
    if OWN.match(permission):
        return f"{permission} is one of Android's own, and the lab only tries permissions that apps define"
    return ""


def build(probe: Path, permission: str, define: bool, key: Path, out: Path) -> None:
    """`key` is made on first use. It belongs to the lab user, and signs nothing else."""
    why = refuse(permission)
    if why:
        raise ValueError(why)
    if not JAR.exists():
        raise ValueError("the box can't build Android apps. Run bootstrap.sh again")

    def do(*cmd: str, cwd: str | None = None) -> None:
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=120, cwd=cwd, stdin=subprocess.DEVNULL)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise ValueError(f"the permission probe couldn't be built: {e}") from None
        if r.returncode:
            raise ValueError(f"the permission probe couldn't be built: {(r.stderr + r.stdout).strip()[-300:]}")

    if not key.exists():
        key.parent.mkdir(parents=True, exist_ok=True)
        do("keytool", "-genkeypair", "-keystore", str(key), "-storetype", "PKCS12", "-storepass", "testlab", "-alias", "probe",
           "-keyalg", "RSA", "-keysize", "2048", "-validity", "10950", "-dname", "CN=Test Lab Permission Probe")
        key.chmod(0o600)
    with tempfile.TemporaryDirectory() as t:
        d = Path(t)
        (d / "AndroidManifest.xml").write_text(MANIFEST.format(
            id=ID, permission=permission, define=f'<permission android:name="{permission}" android:protectionLevel="normal"/>' if define else ""))
        with zipfile.ZipFile(probe) as z:
            (d / "classes.dex").write_bytes(z.read("classes.dex"))
        do("aapt", "package", "-f", "-M", str(d / "AndroidManifest.xml"), "-I", str(JAR), "-F", str(d / "a.apk"))
        do("aapt", "add", "a.apk", "classes.dex", cwd=t)
        do("zipalign", "-f", "4", str(d / "a.apk"), str(d / "b.apk"))
        do("apksigner", "sign", "--ks", str(key), "--ks-pass", "pass:testlab", "--min-sdk-version", "23", "--out", str(out), str(d / "b.apk"))
