#!/usr/bin/env bash
# build.sh <team|unsigned> [bundle-id] [domain] - builds the release app on a Mac into out/.
#   team       your Apple team ID, 10 characters. Makes Marlpost.ipa, signed for development, so it
#              installs on the iPhones registered with your team.
#   unsigned   makes Marlpost-unsigned.ipa, for a scanner that signs apps for its own phones. It doesn't
#              install on an iPhone until someone signs it.
#   bundle-id  one your team can use (default com.marlpost.app)
set -euo pipefail
[[ $# -ge 1 ]] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd) OUT=$HERE/out T=$(mktemp -d) NAME=Marlpost
mkdir -p "$OUT"
if [[ $1 == unsigned ]]; then
  NAME=Marlpost-unsigned
  SIGN=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)
elif [[ $1 =~ ^[A-Z0-9]{10}$ ]]; then
  SIGN=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$1")
else
  echo "'$1' isn't a team ID. It's 10 capital letters and digits. Or use: unsigned" >&2; exit 2
fi
python3 "$HERE/../tools/pack.py" "$HERE" "$T/app" "${3:-}"
xcodebuild -project "$T/app/Marlpost.xcodeproj" -scheme Marlpost -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$T/Marlpost.xcarchive" -derivedDataPath "$T/derived" "${SIGN[@]}" \
  PRODUCT_BUNDLE_IDENTIFIER="${2:-com.marlpost.app}" archive -quiet
mkdir "$T/Payload"
cp -R "$T/Marlpost.xcarchive/Products/Applications/Marlpost.app" "$T/Payload/"
(cd "$T" && zip -q -r "$NAME.ipa" Payload)
mv "$T/$NAME.ipa" "$OUT/$NAME.ipa"
echo "$OUT/$NAME.ipa"
