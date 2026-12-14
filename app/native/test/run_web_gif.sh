#!/bin/bash
# Run after native/dfn/build-web.sh and flutter pub get.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
dart compile js -O3 native/test/gif_palette.dart -o "$out/check.js"
node native/test/web_gif.cjs "$out/check.js"
dart compile js -O3 -DGIF_FALLBACK=true native/test/gif_palette.dart -o "$out/offline.js"
node native/test/web_gif.cjs "$out/offline.js" fallback
dart compile wasm native/test/gif_palette.dart -o "$out/check.wasm"
node native/test/web_gif.cjs "$out/check"
