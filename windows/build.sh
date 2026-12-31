#!/bin/bash
# Cross-compile on macOS after scripts/dependencies.sh and windows/toolchain-macos.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/win-tmp build/win dist/Windows
export TMPDIR="$PWD/build/win-tmp"
export PATH="${LLVM_MINGW:-"$PWD/vendor/llvm-mingw"}/bin:$PATH"
target=x86_64-w64-mingw32
"$target-windres" windows/App.rc -O coff -o build/win/App.o
"$target-clang++" -std=c++17 -DUNICODE -D_UNICODE -DNDEBUG -D_WIN32_WINNT=0x0A00 \
    -static -municode -mwindows -Os -ffunction-sections -fdata-sections -Wall -Wextra \
    -DSNAPSHADE_PADDLE_LAC -Isrc -isystem vendor/ort/include \
    windows/*.cpp src/*.cpp src/lac/{Lac,Entities}.cpp build/win/App.o \
    -s -Wl,--gc-sections -lole32 -luuid -lshell32 -lcomctl32 -lcomdlg32 -lgdi32 \
    -lmsimg32 -lwindowscodecs -ladvapi32 -ldwmapi -lwinhttp -lbcrypt -lruntimeobject -lmfuuid -o dist/Windows/SnapShade.exe
