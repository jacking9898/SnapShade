#!/bin/bash
# Usage: scripts/runtime-compare.sh baseline.dylib candidate.dylib [rounds per fixture] [candidate models]
# SNAPSHADE_COMPARE_PAIRS=2 runs A/B then B/A to balance startup and cache effects.
# SNAPSHADE_INTERLEAVE=1 alternates two warmed processes on each individual image.
set -euo pipefail
export LC_ALL=C
rounds=${3:-3}
pairs=${SNAPSHADE_COMPARE_PAIRS:-1}
if (( $# < 2 || $# > 4 )) || ! [[ "$rounds" =~ ^([1-9][0-9]?|100)$ && "$pairs" =~ ^[1-9][0-9]?$ ]]; then
    echo "Usage: $0 baseline.dylib candidate.dylib [rounds 1-100] [candidate models]" >&2
    echo "SNAPSHADE_COMPARE_PAIRS must be 1-99." >&2
    exit 2
fi
libraries=()
for path in "$1" "$2"; do
    [[ "$path" = /* ]] || path="$PWD/$path"
    [[ -f "$path" ]] || { echo "Missing library: $path" >&2; exit 2; }
    libraries+=("$path")
done
candidate_models=${4:-}
if [[ -n "$candidate_models" && "$candidate_models" != /* ]]; then
    candidate_models="$PWD/$candidate_models"
fi
cd "$(dirname "$0")/.."
candidate_models=${candidate_models:-models}
[[ -d "$candidate_models" ]] || { echo "Missing models: $candidate_models" >&2; exit 2; }
export TMPDIR="$PWD/build/runtime-compare"
mkdir -p "$TMPDIR/fixtures"

# Freeze the same synthetic inputs for both processes, even if the fixture
# generator runs again. Only pass files found on this invocation.
inputs=()
for path in build/sample-*.png build/vertical*.png build/card-*.png; do
    [[ -f "$path" ]] || { echo "Missing $path. Run scripts/test.sh first." >&2; exit 2; }
    file="$TMPDIR/fixtures/${path##*/}"
    cp "$path" "$file"
    inputs+=("$file")
done

# Identical executable, separate @rpath directories. The worker checks dladdr
# against the supplied library before loading any models.
clang++ -std=c++17 -O3 -Wall -Wextra -mmacosx-version-min=14.0 -fobjc-arc \
    -Isrc -isystem vendor/ort/include tests/runtime_compare.mm src/*.cpp \
    -Lvendor/ort/osx-arm64 -lonnxruntime -Wl,-rpath,@executable_path \
    -framework Foundation -framework ImageIO -framework CoreGraphics -o "$TMPDIR/runner"

prepare() {
    local out="$reports/$1" library="$2"
    mkdir -p "$out"
    cp "$TMPDIR/runner" "$out/runner"
    ln -sfn "$library" "$out/libonnxruntime.1.24.4.dylib"
}
run() {
    local out="$reports/$1" library="$2" model_dir="$3"
    echo "[pair $pair/$pairs $1]"
    "$out/runner" "$library" "$rounds" "$out" "$model_dir" "${inputs[@]}" | tee "$out/summary.log"
}
if [[ ${SNAPSHADE_INTERLEAVE:-0} == 1 ]]; then
    reports="$TMPDIR/interleaved"
    prepare baseline "${libraries[0]}"
    prepare candidate "${libraries[1]}"
    ruby tests/interleave.rb "$reports" "$rounds" "$candidate_models" "${libraries[@]}" "${inputs[@]}"
    diff -u "$reports/baseline/boxes.txt" "$reports/candidate/boxes.txt"
    echo "Exact match for every box, including coordinates and order. Reports in $reports"
    exit 0
fi
for ((pair=1; pair<=pairs; ++pair)); do
    reports="$TMPDIR"
    if (( pairs > 1 )); then reports="$TMPDIR/pair-$pair"; fi
    prepare baseline "${libraries[0]}"
    prepare candidate "${libraries[1]}"
    if (( pair % 2 )); then
        run baseline "${libraries[0]}" models
        run candidate "${libraries[1]}" "$candidate_models"
    else
        run candidate "${libraries[1]}" "$candidate_models"
        run baseline "${libraries[0]}" models
    fi
    diff -u "$reports/baseline/boxes.txt" "$reports/candidate/boxes.txt"
    if (( pair > 1 )); then
        diff -u "$TMPDIR/pair-1/baseline/boxes.txt" "$reports/baseline/boxes.txt"
    fi
done
echo "Exact match for every box, including coordinates and order. Reports in $TMPDIR"
