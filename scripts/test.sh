#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
cargo build --workspace --release --locked
scripts/fixtures.sh
scripts/compile-test.sh Bridge
.local/Bridge
INTERLINGO_INFERENCE=1 swift test -c release
if [[ "${1:-}" == --matrix ]]; then
    scripts/compile-test.sh Inference macos/Interlingo/PlatformServices/Streaming.swift
    for pair in "zh 1" "zh 2" "en 0" "en 2" "de 0" "de 1" "mixed 1 --noise" "zh 1 --context"; do
        read -ra args <<< "$pair"
        echo "Checking $pair"
        sandbox-exec -p '(version 1)(allow default)(deny network-outbound)' .local/Inference "${args[@]}"
    done
fi
