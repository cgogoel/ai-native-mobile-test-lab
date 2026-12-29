#!/usr/bin/env bash
# build.sh <team> [bundle-id] [domain] - builds the release app on a Mac into out/Marlpost.ipa.
#   team       your Apple team ID, the 10 characters Xcode shows under Settings > Accounts
#   bundle-id  one your team can use (default com.marlpost.app)
# It's signed for development, so it installs on the iPhones registered with your team.
set -euo pipefail
[[ $# -ge 1 ]] || { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd) OUT=$HERE/out T=$(mktemp -d)
mkdir -p "$OUT"
python3 "$HERE/../tools/pack.py" "$HERE" "$T/app" "${3:-}"
xcodebuild -project "$T/app/Marlpost.xcodeproj" -scheme Marlpost -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$T/Marlpost.xcarchive" -derivedDataPath "$T/derived" -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$1" PRODUCT_BUNDLE_IDENTIFIER="${2:-com.marlpost.app}" archive -quiet
mkdir "$T/Payload"
cp -R "$T/Marlpost.xcarchive/Products/Applications/Marlpost.app" "$T/Payload/"
(cd "$T" && zip -q -r Marlpost.ipa Payload)
mv "$T/Marlpost.ipa" "$OUT/Marlpost.ipa"
echo "$OUT/Marlpost.ipa"
