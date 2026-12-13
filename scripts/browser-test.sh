#!/bin/bash
# Explicit acceptance check using an isolated browser profile, never a call.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f .local/zh.wav ]] || scripts/fixtures.sh
if [[ "${1:-}" == --panel || "${1:-}" == --core-panel ]]; then
    scripts/native.sh
    swift test -c release --filter pairsAndSources
else
    scripts/compile-test.sh CaptureTest macos/Interlingo/PlatformServices/Streaming.swift macos/Interlingo/AudioCapture/*.swift
fi
testdir=$(mktemp -d "$PWD/.local/browser.XXXXXX")
cp .local/zh.wav "$testdir/"
cat > "$testdir/check.html" <<'HTML'
<!doctype html><title>Interlingo test</title>
<p>Interlingo • Mandarin audio check</p>
<audio controls src="zh.wav"></audio>
<script>const a=document.querySelector("audio"); a.onplaying=()=>console.log("playing fixture");a.onended=()=>console.log("ended fixture");setTimeout(()=>a.play().catch(e=>console.error(e)),9000)</script>
HTML
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --user-data-dir="$testdir/profile" \
 --enable-logging=stderr --no-first-run --no-default-browser-check --disable-background-networking \
 --autoplay-policy=no-user-gesture-required "file://$testdir/check.html" > "$testdir/chrome.log" 2>&1 &
chrome=$!
trap 'kill -TERM "$chrome" 2>/dev/null || true' EXIT
sleep 2
if [[ "${1:-}" == --panel || "${1:-}" == --core-panel ]]; then
    if [[ "${1:-}" == --core-panel ]]; then export TEST_BUNDLE=com.google.Chrome INTERLINGO_CORE_AUDIO=1; fi
    INTERLINGO_BROWSER=1 swift test -c release --skip-build --filter browserToPanel
else
    .local/CaptureTest "${TEST_BUNDLE-com.google.Chrome}" "$@"
fi
