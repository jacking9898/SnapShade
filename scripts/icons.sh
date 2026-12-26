#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TMPDIR="$PWD/build"
mkdir -p build/SnapShade.iconset
clang++ -std=c++17 -fobjc-arc -framework Cocoa scripts/icons.mm mac/MenuIcon.mm -o build/icons
build/icons
iconutil -c icns build/SnapShade.iconset -o build/SnapShade.icns
