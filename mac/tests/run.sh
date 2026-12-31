#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export TMPDIR="$PWD/build/macui"
mkdir -p "$TMPDIR"
# Test the same language resolution as the packaged app, including region
# variants. Only the individual test processes receive language overrides.
test_bundle() {
    dir="$TMPDIR/$1.app/Contents"
    mkdir -p "$dir/MacOS"
    cp mac/Info.plist "$dir/Info.plist"
    plutil -replace CFBundleIdentifier -string "dev.snapshade.tests.$1" "$dir/Info.plist"
    plutil -replace CFBundleExecutable -string "$1" "$dir/Info.plist"
    sh mac/localizations.sh "$dir/Resources"
    echo "$dir/MacOS/$1"
}
canvas=$(test_bundle canvas-tests)
capture=$(test_bundle capture-tests)
login=$(test_bundle login-item-tests)
language=$(test_bundle language-tests)
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Foundation mac/Release.mm mac/tests/ReleaseTests.mm -o "$TMPDIR/release-tests"
"$TMPDIR/release-tests"
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa -framework CoreGraphics mac/WindowTargets.mm mac/tests/WindowTargetsTests.mm \
    -o "$TMPDIR/window-targets-tests"
"$TMPDIR/window-targets-tests"
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa mac/Localization.mm mac/tests/LanguageTests.mm -o "$language"
"$language" choose -AppleLanguages '(en-US)'
"$language" reopen -AppleLanguages '(en-US)'
"$language" system -AppleLanguages '(zh-Hant-TW)'
clang++ -fobjc-arc -std=c++17 -Isrc -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa -framework UniformTypeIdentifiers -framework ImageIO -framework CoreGraphics \
    mac/Localization.mm mac/Canvas.mm mac/Pin.mm mac/Scroll.mm mac/Recorder.mm mac/RecordingClip.mm \
    -lcompression -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework ScreenCaptureKit \
    src/Gif.cpp src/Sticker.cpp mac/tests/CanvasTests.mm -o "$canvas"
"$canvas" "$@"
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa mac/MenuIcon.mm mac/tests/MenuIconTests.mm -o "$TMPDIR/menu-icon-tests"
"$TMPDIR/menu-icon-tests" "$TMPDIR/MenuIcon.png"
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics \
    mac/Localization.mm mac/Capture.mm mac/tests/CaptureTests.mm -o "$capture"
clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Cocoa -framework ServiceManagement mac/Localization.mm mac/LoginItem.mm mac/tests/LoginItemTests.mm \
    -o "$login"
for lang in en-US zh-Hans-CN zh-Hant-TW fr-FR; do
    "$canvas" --test-language "$lang" "$TMPDIR/$lang" -AppleLanguages "($lang)"
    "$capture" -AppleLanguages "($lang)"
    "$login" -AppleLanguages "($lang)"
done
