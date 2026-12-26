#!/bin/bash
# Optional local LLVM-MinGW toolchain for cross-compiling on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin ]]; then
    echo "This archive targets macOS hosts only." >&2
    exit 1
fi
mkdir -p build/win-tmp vendor/llvm-mingw
archive=build/win-tmp/llvm-mingw.tar.xz
if [[ ! -f "$archive" ]]; then
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 240 \
        https://github.com/mstorsjo/llvm-mingw/releases/download/20261215/llvm-mingw-20261215-ucrt-macos-universal.tar.xz \
        -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "b4351e7d29b9b0a706802a29e9006b0c617e06608d8d781d521d463c783bf46c  $archive" | shasum -a 256 -c -
tar -xJf "$archive" --strip-components 1 -C vendor/llvm-mingw
