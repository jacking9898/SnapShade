#!/bin/bash
# Build from the prepared Windows payload, never from a recursive directory glob.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/win-tmp
export TMPDIR="$PWD/build/win-tmp"
if [[ -x vendor/nsis/bin/makensis ]]; then
    export NSISDIR="$PWD/vendor/nsis/share/nsis"
    export PATH="$PWD/vendor/nsis/bin:$PATH"
fi
makensis -V2 -WX -INPUTCHARSET UTF8 windows/installer.nsi
