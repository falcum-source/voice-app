#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc --edition 2021 --crate-name app_core --crate-type cdylib -O native/core/mod.rs -o "$out/core.so"
dart -DDESTINOVA_CORE="$out/core.so" native/test/core.dart
dart native/test/markdown_parity.dart > "$out/dart.txt"
dart -DDESTINOVA_CORE="$out/core.so" native/test/markdown_parity.dart > "$out/rust.txt"
cmp "$out/dart.txt" "$out/rust.txt"
dart native/test/font_parity.dart > "$out/fonts-dart.txt"
dart -DDESTINOVA_CORE="$out/core.so" native/test/font_parity.dart > "$out/fonts-rust.txt"
cmp "$out/fonts-dart.txt" "$out/fonts-rust.txt"
dart compile js -O2 native/test/core.dart -o "$out/check.js"
node native/test/core.cjs "$out/check.js"
dart compile wasm native/test/core.dart -o "$out/check.wasm"
node native/test/core.cjs "$out/check.mjs"
# Profile the chat in its own test process. Keep the VM service off for the normal suite.
flutter test --no-pub --enable-vmservice -r expanded test/history_bench.dart
# Include startup, scroll work, outbox, attachment, cache and voice budgets.
flutter test --no-pub --dart-define=DESTINOVA_CORE="$out/core.so"
