#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./windows/build.sh
cp -R models licenses dist/Windows/
cp vendor/ort/win-x64/*.dll vendor/crt/{vcruntime140,vcruntime140_1,msvcp140,msvcp140_1}.dll dist/Windows/
cp vendor/crt/License-VC.txt dist/Windows/licenses/
version=$(sed -n 's/^#define SNAPSHADE_VERSION "\([0-9.]*\)"$/\1/p' windows/Version.hpp)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
(cd dist && COPYFILE_DISABLE=1 zip -9 -q -r -FS "SnapShade-$version-win-x64.zip" Windows -x '*/.DS_Store')
