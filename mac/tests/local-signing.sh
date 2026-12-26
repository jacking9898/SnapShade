#!/bin/bash
# Use the actual local signing key on a disposable copy. Never launch either app.
set -euo pipefail
cd "$(dirname "$0")/../.."
app=dist/mac/SnapShade.app
identity=$(< .mac-signing-identity)
[[ "$identity" =~ ^[A-F0-9]{40}$ ]]
mkdir -p build
stage=$(mktemp -d "$PWD/build/upgrade.XXXXXX")
trap 'rm -rf "$stage"' EXIT
copy="$stage/SnapShade.app"

requirement() {
    codesign -d -r- "$1" 2>&1 | sed -n 's/^.*designated => //p'
}

codeHash() {
    codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'
}

codesign --verify --deep --strict "$app"
codesign --verify -R="identifier \"dev.snapshade.app\" and certificate leaf = H\"$identity\"" "$app"
ditto "$app" "$copy"
plutil -replace CFBundleVersion -string 999999 "$copy/Contents/Info.plist"
# An unrelated ad hoc signature must fail even with the same bundle ID.
codesign --force --sign - "$copy"
original=$(requirement "$app")
[[ -n "$original" ]]
if codesign --verify --strict -R="$original" "$copy" 2>/dev/null; then
    echo "意外接受临时签名。" >&2
    exit 1
fi
codesign --force --sign "$identity" "$copy"
updated=$(requirement "$copy")
[[ -n "$updated" && -n "$(codeHash "$copy")" && "$(codeHash "$app")" != "$(codeHash "$copy")" ]]
codesign --verify --deep --strict "$copy"
codesign --verify --strict -R="$original" "$copy"
codesign --verify --strict -R="$updated" "$app"
echo "不同构建签名要求双向兼容，已拒绝同名临时签名。"
