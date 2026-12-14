#!/bin/bash
# Linux, after flutter pub get. Test the exported C symbol and Dart worker in AOT.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc -O --edition 2021 --crate-type staticlib native/dfn/src/gif_palette.rs -o "$out/gif.a"
echo '#include "gif_palette.h"' | cc -fPIC -O2 -Inative -x c -c - -o "$out/export.o"
cc -shared -Wl,--exclude-libs,ALL "$out/export.o" "$out/gif.a" -lm -ldl -lpthread -o "$out/gif.so"
dart compile exe native/test/gif_palette.dart -o "$out/check"
LD_PRELOAD="$out/gif.so" "$out/check"
