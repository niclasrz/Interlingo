#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
# Keep developer paths out of panic messages and diagnostic strings.
separator=$'\x1f'
if [[ ${CARGO_ENCODED_RUSTFLAGS+x} ]]; then
    flags=$CARGO_ENCODED_RUSTFLAGS
elif [[ -n ${RUSTFLAGS:-} ]]; then
    read -r -a rustflags <<< "${RUSTFLAGS:-}"
    flags=$(IFS="$separator"; printf '%s' "${rustflags[*]}")
else
    flags=
fi
cargo_registry="${CARGO_HOME:-$HOME/.cargo}/registry/src"
CARGO_ENCODED_RUSTFLAGS="${flags:+$flags$separator}--remap-path-prefix=$PWD=.$separator--remap-path-prefix=$cargo_registry=/cargo/registry" \
    cargo build --locked --workspace --release
if [[ ! -f .local/native/src/libwhisper.a ]]; then scripts/whisper.sh; fi
root=.local/whisper.cpp-1.9.6
xcrun clang++ -std=c++17 -O3 -arch arm64 -Wall -Wextra -Werror -ffile-prefix-map="$PWD"=. -Imacos/CInterlingo/include \
 -I"$root/include" -I"$root/ggml/include" -c native/Whisper.cpp -o .local/Whisper.o
# Keep the upstream archives separate so ld can select ARM64 members.
xcrun libtool -static -o .local/libbridge.a .local/Whisper.o
