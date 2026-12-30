#!/bin/bash
# Builds "Test Lab.app" next to this script. Needs macOS 14 or later and Xcode.
#   ./make-app.sh             build
#   ./make-app.sh --open      build, then open it
#   ./make-app.sh --install   build, put it in Applications, and open it
#   ./make-app.sh --release   build for Apple silicon and Intel, and make Test-Lab.zip
# With SIGN_ID set to a "Developer ID Application" identity it's signed with that. Otherwise only for this Mac.
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname) == Darwin ]] || { echo "This builds a Mac app, so run it on a Mac." >&2; exit 1; }
arch=()
[[ ${1:-} != --release ]] || arch=(--arch arm64 --arch x86_64)
swift build -c release --product TestLab ${arch[@]+"${arch[@]}"}
version=$(tr -d '[:space:]' < VERSION)
build=$(git rev-list --count HEAD 2>/dev/null || echo 1)
key=""
if [[ -s update-key.pub ]]; then key=$(tr -d '[:space:]' < update-key.pub)
else echo "Note: there's no update-key.pub, so this copy won't be able to update itself."; fi
app="Test Lab.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -f "$(swift build -c release --show-bin-path ${arch[@]+"${arch[@]}"})/TestLab" "$app/Contents/MacOS/TestLab"
cp -f icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# Model servers on your own network are usually plain HTTP, so App Transport Security is off.
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Test Lab</string>
<key>CFBundleExecutable</key><string>TestLab</string>
<key>CFBundleIdentifier</key><string>org.ai-native-mobile-test-lab.TestLab</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>TLUpdateKey</key><string>$key</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Test Lab connects to your test box and to model servers on your network.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
if [[ -n ${SIGN_ID:-} ]]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$app"
else codesign --force --sign - "$app"; fi
codesign --verify --strict "$app"
echo "Built: $PWD/$app ($version)"
case ${1:-} in
  --open) open "$app" ;;
  --install)
    to=/Applications
    [[ -w $to ]] || { to="$HOME/Applications"; mkdir -p "$to"; }
    # An open copy would keep running the old one
    osascript -e 'tell application id "org.ai-native-mobile-test-lab.TestLab" to quit' >/dev/null 2>&1 || true
    ditto "$app" "$to/Test Lab.new.app"
    if [[ -e "$to/$app" ]]; then mv "$to/$app" "$(mktemp -d)/"; fi
    mv "$to/Test Lab.new.app" "$to/$app"
    echo "Installed: $to/$app"
    open "$to/$app" ;;
  --release) ditto -c -k --keepParent "$app" Test-Lab.zip; echo "Made: $PWD/Test-Lab.zip" ;;
esac
