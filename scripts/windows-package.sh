#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/prepare-lac.sh
./windows/build.sh
version=$(sed -n 's/^#define SNAPSHADE_VERSION "\([0-9.]*\)"$/\1/p' windows/Version.hpp)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]

# Build the ZIP from a clean payload. Keep unrelated files in dist/Windows out of releases.
stage=$(mktemp -d "$PWD/build/win-package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
payload="$stage/Windows"
mkdir -p "$payload"/{models,licenses}
cp dist/Windows/SnapShade.exe vendor/ort/win-x64/{onnxruntime,onnxruntime_providers_shared}.dll \
    vendor/crt/{vcruntime140,vcruntime140_1,msvcp140,msvcp140_1}.dll "$payload/"
cp models/{det.onnx,rec.onnx,yunet.onnx,dict.txt} \
    build/lac/models/{model.fp16,q2b.dic,tag.dic,word.dic} "$payload/models/"
cp licenses/{Models,YuNet,ONNXRuntime,PaddleOCR,ThirdPartyNotices,LAC,LAC-model}.txt \
    licenses/LAC.sha256 vendor/crt/License-VC.txt "$payload/licenses/"
archive="SnapShade-$version-win-x64.zip"
(cd "$stage" && COPYFILE_DISABLE=1 zip -9 -q -r "$archive" Windows)
cp -R "$payload" dist/
mv "$stage/$archive" dist/
