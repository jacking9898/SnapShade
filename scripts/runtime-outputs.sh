#!/bin/bash
# Usage: scripts/runtime-outputs.sh baseline.dylib candidate.dylib [candidate models]
set -euo pipefail
if (( $# < 2 || $# > 3 )); then
    echo "Usage: $0 baseline.dylib candidate.dylib [candidate models]" >&2
    exit 2
fi
paths=()
for path in "$@"; do
    [[ "$path" = /* ]] || path="$PWD/$path"
    [[ -e "$path" ]] || { echo "Missing path: $path" >&2; exit 2; }
    paths+=("$path")
done
cd "$(dirname "$0")/.."
export TMPDIR="$PWD/build/opscan"
mkdir -p "$TMPDIR"
work=$(mktemp -d "$TMPDIR/outputs.XXXXXXXX")
trap 'rm -f "$work/runner" "$work/expected.bin"; rmdir "$work"' EXIT
clang++ -std=c++17 -O3 -Wall -Wextra -mmacosx-version-min=14.0 -Imac -isystem vendor/ort/include \
    tests/runtime_outputs.cpp -o "$work/runner"
"$work/runner" baseline "${paths[0]}" models "$work/expected.bin"
"$work/runner" candidate "${paths[1]}" "${paths[2]:-build/ort-trim/models}" "$work/expected.bin"
