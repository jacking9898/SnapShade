#!/bin/bash
# Measure the same synthetic pages twice, changing only the LAC build flag.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - mac/Info.plist)
archive=${1:-"dist/SnapShade-$version-mac-arm64-reduced.zip"}
repeats=${2:-3}
[[ -f "$archive" && "$repeats" =~ ^[1-9][0-9]?$ ]] || { echo "Usage: $0 [Mac ZIP] [1-99]" >&2; exit 2; }
mkdir -p build
out=$(mktemp -d "$PWD/build/lac-scenes.XXXXXX")
echo "LAC comparison: $out"
export TMPDIR="$out"
ditto -x -k "$archive" "$out"
app="$out/SnapShade.app"
codesign --verify --deep --strict "$app"
lib="$app/Contents/Frameworks/libonnxruntime.1.24.4.dylib"
flags=(-std=c++17 -arch arm64 -mmacosx-version-min=14.0 -O3 -fobjc-arc -Wall -Wextra -Werror
       -Isrc -isystem vendor/ort/include tests/lac-scenes.mm src/{Engine,Card,Qr,Sensitive}.cpp
       -framework Cocoa -Wl,-rpath,@executable_path/SnapShade.app/Contents/Frameworks "$lib")
clang++ "${flags[@]}" -o "$out/rules"
clang++ "${flags[@]}" -DSNAPSHADE_PADDLE_LAC src/lac/*.cpp -o "$out/lac"
for mode in rules lac; do
    BENCH_DETAIL=1 "$out/$mode" "$app/Contents/Resources/models" "$repeats" \
        > "$out/$mode.tsv" 2> "$out/$mode.log" || { cat "$out/$mode.log" >&2; exit 1; }
    awk -v mode="$mode" 'NR>1 {s+=$9;c+=$10;p+=$11;f+=$12;e+=$13}
        END {printf "%s: %d scenes, %d/%d covered, %d/%d false masks, %d/%d OCR matches\n",mode,NR-1,c,s,f,p,e,s}' "$out/$mode.tsv"
done
