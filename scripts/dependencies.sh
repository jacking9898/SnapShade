#!/bin/bash
# Fetch pinned, redistributable files only at build time. The app has no downloader.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/download models vendor/ort/{include,osx-arm64,win-x64} vendor/crt
fetch() {
    local path=build/download/$1
    if ! test -f "$path"; then
        curl --proto '=https' --proto-redir '=https' -fLsS --retry 3 --max-time 180 "$2" -o "$path.partial"
        echo "$3  $path.partial" | shasum -a 256 -c -
        mv "$path.partial" "$path"
    fi
    echo "$3  $path" | shasum -a 256 -c -
}
nuget=https://api.nuget.org/v3-flatcontainer
det=https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_det_onnx/resolve/2ba1506c0380b8f0b03dd142459aac66d4421f6c
rec=https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_rec_onnx/resolve/2612ab37152ae0a677521bae4e1e3d4fb4cf7c30
fetch det.onnx "$det/inference.onnx" 193bab7a04fca699a6c82e6abb5b81bdb28177f0abd4062552b04908dafb19f8
fetch rec.onnx "$rec/inference.onnx" 9ef676d6ed3c88256a2d92c640c44f25b0c40947e111b14b8be8f594091563e6
fetch rec.yml "$rec/inference.yml" 66170210bad538e83fff3c4a3867e547d6bf20b50d64b20347c4b913f3034ea1
fetch yunet.onnx https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx 8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4
fetch ort.zip "$nuget/microsoft.ml.onnxruntime/1.24.4/microsoft.ml.onnxruntime.1.24.4.nupkg" 4b978d5065b85e7004b6c6f60ca494bd978fbe6836cbf0a0b52d82b61ab99638
fetch crt.zip "$nuget/thinkgeo.dependency.microsoftvisualcruntime140/14.5.4/thinkgeo.dependency.microsoftvisualcruntime140.14.5.4.nupkg" 45569ca4bef1617cf34d03dcc7b4514808ffb4593e5690912ba2b099d124a12b
unzip -oqj build/download/ort.zip 'build/native/include/*.h' -d vendor/ort/include
unzip -oqj build/download/ort.zip 'runtimes/osx-arm64/native/*.dylib' -d vendor/ort/osx-arm64
unzip -oqj build/download/ort.zip 'runtimes/win-x64/native/*.dll' -d vendor/ort/win-x64
unzip -oqj build/download/crt.zip 'runtimes/win-x64/native/msvcp140*.dll' 'runtimes/win-x64/native/vcruntime140*.dll' -d vendor/crt
unzip -p build/download/crt.zip LICENSE.txt > vendor/crt/License-VC.txt
cp build/download/{det,rec,yunet}.onnx models/
ruby -ryaml -e '
dict = YAML.safe_load(File.read("build/download/rec.yml"), aliases: true).fetch("PostProcess").fetch("character_dict")
abort "Unexpected CTC dictionary" unless dict.size == 6904 && dict.all? { |s| s.is_a?(String) && s.size == 1 }
File.write("models/dict.txt", dict.join("\n") + "\n")
'
