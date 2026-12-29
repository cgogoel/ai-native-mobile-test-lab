#!/bin/bash
# Builds "Test Lab.app" next to this script. Needs macOS 14 or later and Xcode.
#   ./make-app.sh          build
#   ./make-app.sh --open   build, then open it
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname) == Darwin ]] || { echo "This builds a Mac app, so run it on a Mac." >&2; exit 1; }
swift build -c release --product TestLab
app="Test Lab.app"
mkdir -p "$app/Contents/MacOS"
cp -f "$(swift build -c release --show-bin-path)/TestLab" "$app/Contents/MacOS/TestLab"
# Model servers on your own network are usually plain HTTP, so App Transport Security is off.
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Test Lab</string>
<key>CFBundleExecutable</key><string>TestLab</string>
<key>CFBundleIdentifier</key><string>org.ai-native-mobile-test-lab.TestLab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Test Lab connects to your test box and to model servers on your network.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built: $PWD/$app"
if [[ ${1:-} == --open ]]; then open "$app"; fi
