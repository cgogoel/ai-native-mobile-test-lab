#!/usr/bin/env bash
# make-content.sh - rebuilds what the servers hand out (backend/site) and puts the matching public keys in both apps.
# The two signing keys are thrown away afterwards, so build both apps again after running this.
# Needs a JDK, openssl, zip, and ANDROID_HOME with a platform and build-tools.
set -euo pipefail
: "${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
HERE=$(cd "$(dirname "$0")/.." && pwd) OUT=$HERE/backend/site/m T=$(mktemp -d)
JAR=$(ls -d "$ANDROID_HOME"/platforms/android-*/android.jar | sort -V | tail -1) D8=$(ls "$ANDROID_HOME"/build-tools/*/d8 | sort -V | tail -1)
mkdir -p "$OUT"
for n in offers:3.2 labels:2.0; do
  name=${n%:*}
  mkdir "$T/$name"
  javac -nowarn --release 11 -d "$T/$name" "$HERE/backend/content/$name/Entry.java"
  "$D8" --release --min-api 30 --lib "$JAR" --output "$T/$name" "$(find "$T/$name" -name '*.class')"
  (cd "$T/$name" && zip -q -X "$T/$name.zip" classes.dex)
  cp "$T/$name.zip" "$OUT/$name-${n#*:}.zip"
done
cp "$HERE/backend/content/rules.js" "$OUT/rules-5.1.js"
cp "$HERE/backend/content/prices.json" "$OUT/prices-7.0.json"
sign() { # <file> <signature> <source file> <line start>
  openssl ecparam -name prime256v1 -genkey -noout -out "$T/key.pem"
  openssl dgst -sha256 -sign "$T/key.pem" "$1" | base64 | tr -d '\n' >"$2"
  openssl ec -in "$T/key.pem" -pubout -outform DER 2>/dev/null | base64 | tr -d '\n' >"$T/pub"
  python3 -c 'import re,sys; p,start,key=sys.argv[1:]; s=open(p).read(); s,n=re.subn(re.escape(start)+r"\"[^\"]*\"", lambda m: start+"\""+open(key).read()+"\"", s); assert n==1; open(p,"w").write(s)' "$3" "$4" "$T/pub"
}
sign "$OUT/labels-2.0.zip" "$OUT/labels-2.0.sig" "$HERE/android/app/src/main/java/com/marlpost/app/modules/Labels.java" "KEY = "
sign "$OUT/prices-7.0.json" "$OUT/prices-7.0.sig" "$HERE/ios/Marlpost/Rules.swift" "key = "
echo "$OUT"
