#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/compile-test.sh CaptureTest macos/Interlingo/PlatformServices/Streaming.swift macos/Interlingo/AudioCapture/*.swift
app=.local/test/Interlingo.app
mkdir -p "$app/Contents/MacOS"
cp macos/Info.plist "$app/Contents/"
cp .local/CaptureTest "$app/Contents/MacOS/Interlingo"
codesign --force --options runtime --timestamp=none --entitlements macos/Interlingo.entitlements -s "${SIGN_IDENTITY:--}" "$app"
"$app/Contents/MacOS/Interlingo" "$@"
