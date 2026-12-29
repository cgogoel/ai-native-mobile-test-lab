#!/usr/bin/env bash
# build.sh [domain] - builds the release app into out/.
# Needs a JDK (17 or 21), Python 3, Gradle 8.13 or later, and ANDROID_HOME with platform 35 and build-tools 35.
# The signing key is made on first use and kept in ~/.marlpost, outside the repo.
set -euo pipefail
: "${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
HERE=$(cd "$(dirname "$0")" && pwd) OUT=$HERE/out KEYS=$HOME/.marlpost T=$(mktemp -d)
mkdir -p "$OUT" "$KEYS"; chmod 700 "$KEYS"
if [[ ! -f $KEYS/release.p12 ]]; then
  (umask 077; openssl rand -hex 16 >"$KEYS/pass"
   keytool -genkeypair -keystore "$KEYS/release.p12" -storetype PKCS12 -storepass "$(cat "$KEYS/pass")" -alias marlpost -keyalg RSA -keysize 3072 -validity 9125 -dname "CN=Marlpost, O=Marlpost" >/dev/null 2>&1)
fi
python3 "$HERE/../tools/pack.py" "$HERE" "$T/app" "${1:-}"
export MARLPOST_KEYSTORE=$KEYS/release.p12 MARLPOST_STOREPASS; MARLPOST_STOREPASS=$(cat "$KEYS/pass")
(cd "$T/app" && gradle --no-daemon -q :app:assembleRelease)
cp "$T/app/app/build/outputs/apk/release/app-release.apk" "$OUT/marlpost.apk"
echo "$OUT/marlpost.apk"
