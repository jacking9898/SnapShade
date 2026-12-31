#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export TMPDIR="$PWD/build"
flags=(-mmacosx-version-min=14.0 -Isrc -std=c++17 -O3 -Wall -Wextra -isystem vendor/ort/include)
clang++ "${flags[@]}" src/Sensitive.cpp tests/rules.cpp -o build/rules-test
build/rules-test
clang++ "${flags[@]}" src/Qr.cpp tests/qr.cpp -o build/qr-test
build/qr-test
clang++ "${flags[@]}" windows/tests/Pixels.cpp src/Sticker.cpp -o build/win-pixels-test
build/win-pixels-test
clang++ "${flags[@]}" tests/capture-tools.cpp -o build/capture-tools-test
build/capture-tools-test
clang++ "${flags[@]}" tests/recording.cpp src/Sticker.cpp -o build/recording-test
build/recording-test
clang++ "${flags[@]}" src/Gif.cpp tests/gif.cpp -framework CoreGraphics -framework ImageIO -framework CoreFoundation -o build/gif-test
build/gif-test
clang++ "${flags[@]}" windows/tests/EditorLayout.cpp -o build/win-layout-test
build/win-layout-test
clang++ "${flags[@]}" windows/tests/UiText.cpp -o build/win-ui-text-test
build/win-ui-text-test
clang++ "${flags[@]}" windows/tests/UpdatePolicy.cpp -o build/win-update-test
build/win-update-test
ln -sf ../vendor/ort/osx-arm64/libonnxruntime.dylib build/libonnxruntime.1.24.4.dylib
clang++ "${flags[@]}" -fobjc-arc tests/recognition.mm src/*.cpp -Lvendor/ort/osx-arm64 -lonnxruntime \
    -Wl,-rpath,@executable_path -framework Cocoa -o build/recognition
build/recognition "${1:-3}"
./scripts/vertical-test.sh
clang++ "${flags[@]}" -fobjc-arc tests/card.mm src/Engine.cpp src/Card.cpp src/Qr.cpp src/Sensitive.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path -framework Cocoa -o build/card-tests
build/card-tests --write-fixtures
./scripts/test-lac.sh
