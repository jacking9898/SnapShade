#!/bin/sh
# Package identical, validated .strings tables for the app and offscreen tests.
set -eu
for lang in en zh-Hans zh-Hant; do
    dest="${1:?expected resource directory}/$lang.lproj"
    mkdir -p "$dest"
    for table in Editor InfoPlist Localizable; do
        plutil -convert binary1 -o "$dest/$table.strings" "mac/$lang.lproj/$table.strings"
    done
done
