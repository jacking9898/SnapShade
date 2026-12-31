#!/bin/sh
# Usage: mac/tests/latency.sh [samples per fixture] [drag milliseconds]
#        mac/tests/latency.sh [total captures] --memory
set -eu
cd "$(dirname "$0")/../.."
export TMPDIR="$PWD/build/macui"
mkdir -p "$TMPDIR"
sh mac/localizations.sh "$TMPDIR"
for path in build/sample-2x.png build/sample-2x-dense.png build/libonnxruntime.1.24.4.dylib; do
    if [ ! -f "$path" ]; then
        echo "Missing $path. Run scripts/test.sh first." >&2
        exit 1
    fi
done
if [ ! -e "$TMPDIR/models" ]; then ln -s ../../models "$TMPDIR/models"; fi
clang++ -fobjc-arc -std=c++17 -O3 -Isrc -mmacosx-version-min=14.0 -Wall -Wextra \
    -isystem vendor/ort/include mac/Localization.mm mac/Canvas.mm mac/Pin.mm mac/Scroll.mm mac/Recorder.mm mac/RecordingClip.mm \
    -lcompression -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework ScreenCaptureKit mac/tests/Latency.mm src/*.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path/.. \
    -framework Cocoa -framework UniformTypeIdentifiers -framework ImageIO -framework CoreGraphics -framework QuartzCore \
    -o "$TMPDIR/latency"
"$TMPDIR/latency" "${1:-10}" "${2:-150}"
