#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export TMPDIR="$PWD/build/macui"
mkdir -p "$TMPDIR"
if [ ! -e "$TMPDIR/libonnxruntime.1.24.4.dylib" ]; then
    ln -s ../../vendor/ort/osx-arm64/libonnxruntime.dylib "$TMPDIR/libonnxruntime.1.24.4.dylib"
fi
clang++ -std=c++17 -O3 -Isrc -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -isystem vendor/ort/include mac/tests/TensorAllocatorTests.cpp src/*.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path -o "$TMPDIR/tensor-tests"
"$TMPDIR/tensor-tests"
echo "Tensor alignment, reuse, concurrent access and engine lifetime passed"
