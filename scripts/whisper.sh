#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local
version=1.9.6
root=.local/whisper.cpp-$version
archive=.local/whisper.tgz
sha=7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
if [[ ! -f "$archive" ]]; then
    curl -fLsS --retry 2 "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$version" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
if [[ ! -d "$root" ]]; then tar -xzf "$archive" -C .local; fi
source_map="-ffile-prefix-map=\"$PWD/$root\"=whisper.cpp"
cmake -S "$root" -B .local/native -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
 -DCMAKE_C_FLAGS="$source_map" -DCMAKE_CXX_FLAGS="$source_map" -DCMAKE_OBJC_FLAGS="$source_map" \
 -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
 -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DGGML_CCACHE=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF \
 -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_ACCELERATE=ON
cmake --build .local/native --config Release -j 4
