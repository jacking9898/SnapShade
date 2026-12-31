#!/bin/bash
# Prepare the same little-endian FP16 weights for macOS arm64 and Windows x64.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
ref=3e10dbed9bfd87bea927c84a6627a167c17b5617
url="https://raw.githubusercontent.com/baidu/lac/$ref/Android/testlac/app/src/main/assets/lac_model"
mkdir -p build/lac/{source,models}
stage=$(mktemp -d "$root/build/lac/prepare.XXXXXX")
trap 'rm -rf "$stage"' EXIT
export TMPDIR="$stage"
while read -r hash name; do
    asset="build/lac/source/$name"
    if [[ ! -f "$asset" ]]; then
        curl --proto '=https' --proto-redir '=https' --max-time 120 --retry 3 -fsSL "$url/$name" -o "$stage/$name"
        echo "$hash  $stage/$name" | shasum -a 256 -c -
        mv "$stage/$name" "$asset"
    fi
done < licenses/LAC.sha256
(cd build/lac/source && shasum -a 256 -c "$root/licenses/LAC.sha256")
clang++ -std=c++17 -O2 -Wall -Wextra -DSNAPSHADE_PACK_LAC scripts/pack-lac.cpp src/lac/Lac.cpp -o "$stage/pack-lac"
"$stage/pack-lac" build/lac/source/model.nb "$stage/model.fp16"
echo "bbb765117b4b57bf53de6786d67247b7fadeb6cf3ebde26100047c1ce0868406  $stage/model.fp16" | shasum -a 256 -c -
cp build/lac/source/{word,q2b,tag}.dic "$stage/"
mv "$stage"/{model.fp16,word.dic,q2b.dic,tag.dic} build/lac/models/
