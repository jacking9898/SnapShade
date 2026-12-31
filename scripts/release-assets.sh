#!/bin/bash
# Stage only the public packages. Local builds can coexist in dist/.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - mac/Info.plist)
windows=$(sed -n 's/^#define SNAPSHADE_VERSION "\([0-9.]*\)"$/\1/p' windows/Version.hpp)
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || "$version" != "$windows" ]] ||
    ! grep -Fxq "VIProductVersion $version.0" windows/installer.nsi; then
    echo "Mac, Windows and installer versions must match." >&2
    exit 1
fi

packages=("SnapShade-$version-mac-arm64-reduced.zip"
          "SnapShade-$version-win-x64-setup.exe"
          "SnapShade-$version-win-x64.zip")
for name in "${packages[@]}"; do
    if [[ ! -f "dist/$name" || ! -s "dist/$name" || -L "dist/$name" ]]; then
        echo "Missing or invalid package: dist/$name" >&2
        exit 1
    fi
done

# A full-runtime archive renamed to -reduced.zip lacks the optimized ORT graphs.
mac="dist/${packages[0]}"
embedded=$(unzip -p "$mac" SnapShade.app/Contents/Info.plist | plutil -extract CFBundleShortVersionString raw -o - -)
if [[ "$embedded" != "$version" ]] || ! unzip -tqq "$mac" SnapShade.app/Contents/Resources/models/{det,rec,yunet}.ort; then
    echo "Expected the compact Mac build for $version." >&2
    exit 1
fi

mkdir -p build
out=$(mktemp -d "$PWD/build/release-$version.XXXXXX")
cp "${packages[@]/#/dist/}" "$out/"
(cd "$out" && shasum -a 256 "${packages[@]}" > SHA256SUMS)
echo "$out"
