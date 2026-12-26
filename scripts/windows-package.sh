#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./windows/build.sh
cp -R models licenses dist/Windows/
cp vendor/ort/win-x64/*.dll vendor/crt/{vcruntime140,vcruntime140_1,msvcp140,msvcp140_1}.dll dist/Windows/
cp vendor/crt/License-VC.txt dist/Windows/licenses/
(cd dist && COPYFILE_DISABLE=1 zip -9 -q -r -FS SnapShade-0.1.11-win-x64.zip Windows -x '*/.DS_Store')
