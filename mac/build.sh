#!/bin/bash
set -euo pipefail
usage() {
    echo "Usage: $0 [--archive-only [--runtime <dylib> --models <directory>]]" >&2
    exit 2
}
archive_only=0
runtime=
ort_models=
while (( $# )); do
    case "$1" in
        --archive-only)
            (( ! archive_only )) || usage
            archive_only=1
            ;;
        --runtime)
            [[ -z "$runtime" && -n "${2:-}" && "$2" != --* ]] || usage
            runtime=$2
            [[ "$runtime" == /* ]] || runtime="$PWD/$runtime"
            shift
            ;;
        --models)
            [[ -z "$ort_models" && -n "${2:-}" && "$2" != --* ]] || usage
            ort_models=$2
            [[ "$ort_models" == /* ]] || ort_models="$PWD/$ort_models"
            shift
            ;;
        *) usage ;;
    esac
    shift
done
cd "$(dirname "$0")/.."
suffix=
if [[ -n "$runtime" ]]; then
    (( archive_only )) || usage
    # A minimal runtime cannot load the original .onnx files.
    [[ -n "$ort_models" ]] || usage
    if [[ ! -f "$runtime" || ! -r "$runtime" ]]; then
        echo "找不到可读的 ONNX Runtime 动态库。" >&2
        exit 1
    fi
    suffix=-reduced
else
    [[ -z "$ort_models" ]] || usage
    runtime=vendor/ort/osx-arm64/libonnxruntime.dylib
fi
if [[ -n "$ort_models" ]]; then
    ort_files=("$ort_models"/{det.ort,rec.ort,yunet.ort,dict.txt})
    for file in "${ort_files[@]}"; do
        if [[ ! -f "$file" || ! -s "$file" || ! -r "$file" ]]; then
            echo "缺少可读的非空模型文件 ${file##*/}。" >&2
            exit 1
        fi
    done
    if ! cmp -s "$ort_models/dict.txt" models/dict.txt; then
        echo "指定目录中的 dict.txt 与项目字典不一致。" >&2
        exit 1
    fi
fi
export TMPDIR="$PWD/build"
mkdir -p build dist/mac
for source in scripts/icons.sh scripts/icons.mm mac/MenuIcon.h mac/MenuIcon.mm; do
    if [[ ! -s build/SnapShade.icns || ! -s windows/SnapShade.ico || "$source" -nt build/SnapShade.icns ]]; then
        ./scripts/icons.sh
        break
    fi
done
./scripts/prepare-lac.sh
./scripts/pack-icon.sh
version=$(plutil -extract CFBundleShortVersionString raw -o - mac/Info.plist)
archive="SnapShade-$version-mac-arm64$suffix.zip"
identity=${SNAPSHADE_SIGN_IDENTITY:--}
pin=.mac-signing-identity
pinned=
if [[ -L "$pin" ]]; then
    echo "本机签名配置不可使用符号链接。" >&2
    exit 1
fi
if [[ -f "$pin" ]]; then
    pinned=$(< "$pin")
    if [[ ! "$pinned" =~ ^[A-F0-9]{40}$ || "${SNAPSHADE_SIGN_IDENTITY:-$pinned}" != "$pinned" ]]; then
        echo "签名配置无效或与固定证书冲突，已停止构建。" >&2
        exit 1
    fi
    identity=$pinned
fi
if [[ "$identity" == - ]]; then
    echo "使用临时签名。需要在本机保留直接截图授权时，先运行 ./mac/setup-local-signing.sh。" >&2
fi

# Keep the installed bundle intact until the replacement has passed verification.
target=dist/mac/SnapShade.app
stage=$(mktemp -d "$TMPDIR/mac.XXXXXX")
trap 'if [[ ! -e "$stage/previous" ]]; then rm -rf "$stage"; fi' EXIT
bundle="$stage/SnapShade.app"
contents=$bundle/Contents
mkdir -p "$contents"/{MacOS,Resources,Frameworks}
libname=libonnxruntime.1.24.4.dylib
lib="$contents/Frameworks/$libname"
cp "$runtime" "$lib"
if ! install_name=$(otool -arch arm64 -D "$lib" | sed -n '2p') || [[ "$install_name" != "@rpath/$libname" ]]; then
    echo "ONNX Runtime 须包含 arm64 架构且安装名为 @rpath/${libname}。" >&2
    exit 1
fi
cp mac/Info.plist "$contents/"
cp build/SnapShade-compact.icns "$contents/Resources/SnapShade.icns"
sh mac/localizations.sh "$contents/Resources"
mkdir "$contents/Resources/models"
if [[ -n "$ort_models" ]]; then
    cp "${ort_files[@]}" "$contents/Resources/models/"
else
    cp models/{det.onnx,rec.onnx,yunet.onnx,dict.txt} "$contents/Resources/models/"
fi
cp build/lac/models/{model.fp16,word.dic,q2b.dic,tag.dic} "$contents/Resources/models/"
mkdir "$contents/Resources/licenses"
cp licenses/{Models,YuNet,ONNXRuntime,PaddleOCR,ThirdPartyNotices,LAC,LAC-model}.txt \
    licenses/LAC.sha256 "$contents/Resources/licenses/"
plutil -lint "$contents/Info.plist"
clang++ -std=c++17 -mmacosx-version-min=14.0 -arch arm64 -O3 -fobjc-arc -fvisibility=hidden \
    -Wall -Wextra -DSNAPSHADE_PADDLE_LAC -Isrc -isystem vendor/ort/include mac/*.mm src/*.cpp src/lac/*.cpp \
    -framework Cocoa -framework Carbon -framework CoreGraphics -framework ImageIO -framework Security \
    -framework ScreenCaptureKit -framework UniformTypeIdentifiers -framework ServiceManagement \
    -lcompression -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    "$lib" -Wl,-dead_strip,-rpath,@executable_path/../Frameworks \
    -o "$contents/MacOS/SnapShade"
strip -x "$contents/MacOS/SnapShade"
codesign -f -s "$identity" "$lib"
codesign -f -s "$identity" "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ -n "${pinned:-}" ]]; then
    # Check both the actual signer and the update identity macOS will remember.
    expected="identifier \"dev.snapshade.app\" and certificate leaf = H\"$pinned\""
    codesign --verify --strict -R="$expected" "$bundle"
    requirement=$(codesign -d -r- "$bundle" 2>&1 | sed -n 's/^.*designated => //p')
    # OpenSSL and codesign display certificate hex digits in opposite cases.
    if ! grep -Fxiq "$expected" <<< "$requirement"; then
        echo "新包的签名要求未绑定到固定证书，已停止更新。" >&2
        exit 1
    fi
fi
if [[ -n "$suffix" ]]; then
    ditto -c -k --zlibCompressionLevel 9 --norsrc --keepParent "$bundle" "$stage/$archive"
else
    ditto -c -k --norsrc --keepParent "$bundle" "$stage/$archive"
fi

if [[ -L dist/mac || -L "$target" ]]; then
    echo "拒绝通过符号链接覆盖应用。" >&2
    exit 1
fi
if [[ -e "$target" ]]; then
    codesign --verify --deep --strict "$target"
    [[ $(plutil -extract CFBundleIdentifier raw -o - "$target/Contents/Info.plist") == dev.snapshade.app ]]
    signature=$(codesign -dvvv "$target" 2>&1)
    if ! grep -Fxq 'Signature=adhoc' <<< "$signature"; then
        # A previously signed build must keep its code identity across updates.
        requirement=$(codesign -d -r- "$target" 2>&1 | sed -n 's/^.*designated => //p')
        if [[ "$identity" == - || -z "$requirement" ]] || ! codesign --verify -R="$requirement" "$bundle"; then
            echo "签名身份与现有版本不符，请使用原 SNAPSHADE_SIGN_IDENTITY。" >&2
            exit 1
        fi
    fi
fi
if (( archive_only )); then
    mv "$stage/$archive" "dist/$archive"
    exit 0
fi
if [[ -e "$target" ]]; then
    running=$(ps -A -ww -o comm= | awk -v exe="$(pwd -P)/$target/Contents/MacOS/SnapShade" '$0 == exe {print 1}')
    if [[ -n "$running" ]]; then
        echo "请先保存截图并退出 ${target}，再更新应用。" >&2
        exit 1
    fi
    mv "$target" "$stage/previous"
fi
if ! mv "$bundle" "$target"; then
    if [[ -e "$stage/previous" ]]; then mv "$stage/previous" "$target"; fi
    exit 1
fi
mv "$stage/$archive" "dist/$archive"
if [[ -e "$stage/previous" ]]; then rm -rf "$stage/previous"; fi
