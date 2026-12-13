#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local
export MACOSX_DEPLOYMENT_TARGET=26.0
scripts/native.sh
name="$1"
shift
xcrun swiftc -parse-as-library -O -swift-version 6 -strict-concurrency=complete -target arm64-apple-macos26 \
    -I macos/CInterlingo/include -L target/release -L .local -lbridge .local/native/src/libwhisper.a .local/native/ggml/src/libggml*.a .local/native/ggml/src/ggml-{metal,blas}/libggml*.a -linterlingo -lc++ -framework Accelerate -framework Metal -framework MetalKit \
    macos/Interlingo/Bridge/*.swift "$@" "tests/$name.swift" -o ".local/$name"
