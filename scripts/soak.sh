#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/fixtures.sh
scripts/compile-test.sh Inference macos/Interlingo/PlatformServices/Streaming.swift
run="$(mktemp -d "$PWD/.local/replay.XXXXXX")"
echo "Writing fixture measurements to $run"
count=$(ruby -e 'seconds=ARGV[0].to_f;puts (1800.0/((seconds+1.50)*100).floor*100.0).ceil+2' "$(afinfo .local/zh.wav | awk '/estimated duration/{print $3}')")
/usr/bin/time -l .local/Inference zh 1 --repeat="$count" > "$run/soak.log" 2> "$run/soak.time" &
timer=$!
sleep 1
while kill -0 "$timer" 2>/dev/null; do
    child=$(pgrep -P "$timer" | head -1 || true)
    if [[ -n "$child" ]]; then ps -o etime,pcpu,rss,command -p "$child" >> "$run/soak.stats" || true; fi
    sleep 20
done
wait "$timer"
ruby benchmarks/summarize.rb "$run"
