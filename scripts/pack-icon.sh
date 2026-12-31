#!/bin/bash
# Recompress ICNS resources and reject any change in the decoded icon set.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
stage=$(mktemp -d "$root/build/icons.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cd "$stage"
iconutil -c iconset "$root/build/SnapShade.icns" -o raw.iconset
mkdir compact.iconset
for file in raw.iconset/*.png; do
    case "${file##*/}" in
        icon_16x*|icon_32x*) method=(-brute) ;;
        *) method=(-m 113) ;;
    esac
    xcrun pngcrush -q "${method[@]}" "$file" "compact.iconset/${file##*/}"
done
ruby "$root/scripts/pack-icon.rb" "$root/build/SnapShade.icns"
iconutil -c iconset SnapShade.icns -o final.iconset
diff -rq raw.iconset final.iconset
mv SnapShade.icns "$root/build/SnapShade-compact.icns"
