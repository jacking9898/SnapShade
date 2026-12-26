#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export TMPDIR="$PWD/build"
ln -sf ../vendor/ort/osx-arm64/libonnxruntime.dylib build/libonnxruntime.1.24.4.dylib
clang++ -std=c++17 -O3 -Wall -Wextra -mmacosx-version-min=14.0 -Isrc -isystem vendor/ort/include \
    -fobjc-arc tests/vertical.mm src/Engine.cpp src/Card.cpp src/Qr.cpp src/Sensitive.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path -framework Cocoa -o build/vertical-test
build/vertical-test
