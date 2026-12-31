#!/bin/bash
# Standalone macOS test with a temporary copy of the shipping model set.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/prepare-lac.sh
mkdir -p build/lac-tests
stage=$(mktemp -d "$PWD/build/lac-tests/run.XXXXXX")
trap 'rm -rf "$stage"' EXIT
export TMPDIR=$stage
mkdir "$stage"/{models,truncated,bad-dictionary}
cp models/{det.onnx,rec.onnx,yunet.onnx,dict.txt} "$stage/models/"
for dir in models truncated bad-dictionary; do
    cp build/lac/models/{model.fp16,word.dic,tag.dic,q2b.dic} "$stage/$dir/"
done
head -c 8 build/lac/models/model.fp16 > "$stage/truncated/model.fp16"
head -c 32 build/lac/models/tag.dic > "$stage/bad-dictionary/tag.dic"
ln -s "$PWD/vendor/ort/osx-arm64/libonnxruntime.dylib" "$stage/libonnxruntime.1.24.4.dylib"
clang++ -mmacosx-version-min=14.0 -std=c++17 -O3 -Wall -Wextra -fobjc-arc \
    -DSNAPSHADE_PADDLE_LAC -Isrc -isystem vendor/ort/include tests/lac.mm \
    src/{Engine,Card,Sensitive,Qr}.cpp src/lac/{Lac,Entities}.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path -framework Cocoa \
    -o "$stage/lac-test"
"$stage/lac-test" "$stage/models" "$stage/truncated" "$stage/bad-dictionary" build/lac/source
