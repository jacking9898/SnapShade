#!/bin/bash
# Offline integration check using the bundled detector and a synthetic UI.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
./scripts/prepare-lac.sh
out=$(mktemp -d "$PWD/build/recording.XXXXXX")
export TMPDIR="$out"
echo "Recording samples: $out"
ln -s "$PWD/vendor/ort/osx-arm64/libonnxruntime.dylib" "$out/libonnxruntime.1.24.4.dylib"
clang++ -std=c++17 -mmacosx-version-min=14.0 -fobjc-arc -O3 -Wall -Wextra -Werror \
    -DSNAPSHADE_PADDLE_LAC -Isrc -isystem vendor/ort/include mac/tests/RecordingClipTests.mm mac/RecordingClip.mm src/*.cpp src/lac/*.cpp \
    -framework Cocoa -framework ImageIO -framework UniformTypeIdentifiers -lcompression -framework AVFoundation \
    -framework CoreVideo -framework CoreMedia -framework CoreGraphics \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path -o "$out/test"
mkdir "$out/models"
cp models/{det.onnx,rec.onnx,yunet.onnx,dict.txt} build/lac/models/{model.fp16,q2b.dic,tag.dic,word.dic} "$out/models/"
"$out/test" "$out" "$out/models"
