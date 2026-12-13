#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f .local/zh.wav ]] || scripts/fixtures.sh
scripts/compile-test.sh CaptureTest macos/Interlingo/PlatformServices/Streaming.swift macos/Interlingo/AudioCapture/*.swift
app=.local/FixturePlayer.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>net.sortexnetwork.interlingo.fixture</string>
<key>CFBundleName</key><string>FixturePlayer</string>
<key>CFBundleExecutable</key><string>FixturePlayer</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -swift-version 6 tests/FixturePlayer.swift -o "$app/Contents/MacOS/FixturePlayer"
codesign -f -s - "$app"
"$app/Contents/MacOS/FixturePlayer" "$PWD/.local/zh.wav" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null || true' EXIT
sleep 1
if [[ "${1:-}" == --core ]]; then
    .local/CaptureTest "${TEST_BUNDLE-net.sortexnetwork.interlingo.fixture}"
else
    .local/CaptureTest net.sortexnetwork.interlingo.fixture --screen
fi
