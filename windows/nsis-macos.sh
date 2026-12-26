#!/bin/bash
# Optional local NSIS 3.13 compiler from the Homebrew arm64 Sequoia bottle.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
    echo "Use makensis from PATH or run this bootstrap on Apple Silicon." >&2
    exit 1
fi
mkdir -p build/win-tmp vendor/nsis
export TMPDIR="$PWD/build/win-tmp"
archive=build/win-tmp/nsis.tgz
sum=02605964f5fb05003331867c10cf89dbfa0bf4eeeca7ee397787a4d8084837ac
if [[ ! -f "$archive" ]]; then
    # Keep GHCR's anonymous pull token in the pipe, out of argv and build logs.
    curl -fsS --max-time 30 'https://ghcr.io/token?service=ghcr.io&scope=repository:homebrew/core/makensis:pull' |
        ruby -rjson -e 'puts "Authorization: Bearer #{JSON.parse(STDIN.read).fetch("token")}"' |
        curl --proto '=https' --proto-redir '=https' -fsSL --max-time 90 -H @- \
            "https://ghcr.io/v2/homebrew/core/makensis/blobs/sha256:$sum" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "$sum  $archive" | shasum -a 256 -c -
tar -xzf "$archive" --strip-components 2 -C vendor/nsis
