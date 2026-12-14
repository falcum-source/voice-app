#!/bin/bash
# Linux, after preparing dfn/vendor and flutter pub get.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cargo test --manifest-path native/dfn/Cargo.toml --release --no-default-features --locked --lib attachment::tests
cargo build --manifest-path native/dfn/Cargo.toml --release --no-default-features --locked
echo '#include "attachment.h"' | cc -fPIC -O2 -Inative -x c -c - -o "$out/export.o"
cc -O2 -fPIC -c native/rnnoise2_all.c -o "$out/noise.o"
cc -shared -Wl,--exclude-libs,ALL -Wl,-z,defs "$out/export.o" "$out/noise.o" native/dfn/target/release/libdestinova_dfn.a \
  -lm -ldl -lpthread -o "$out/attachment.so"
dart compile exe native/test/attachment_aes.dart -o "$out/check"
LD_PRELOAD="$out/attachment.so" "$out/check"
LD_PRELOAD="$out/attachment.so" flutter test --no-pub -r expanded test/attachment_aes_test.dart
