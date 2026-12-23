#!/bin/bash
# Without arguments: every check. With a part (2/4): that share of the app tests, as build.yml's app-tests runs them
# on several machines at once (.github/app-test-parts.mjs). The first part also has the checks that aren't app tests.
set -euo pipefail
cd "$(dirname "$0")/../.."
tests= # (none named: all of them)
if [[ $# -gt 0 ]]; then tests=$(node ../.github/app-test-parts.mjs "$1" .); fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
# Always at the same address: Flutter compiles the whole app again for a dart-define it hasn't seen. Moved there once
# it's whole, so a test run that has it open isn't disturbed.
core="$PWD/build/native-test/core.so"
mkdir -p "${core%/*}"
rustc --edition 2021 --crate-name app_core --crate-type cdylib -O native/core/mod.rs -o "$out/core.so"
mv -f "$out/core.so" "$core"
if [[ $# -eq 0 || $1 == 1/* ]]; then
  dart -DDESTINOVA_CORE="$core" native/test/core.dart
  dart native/test/markdown_parity.dart > "$out/dart.txt"
  dart -DDESTINOVA_CORE="$core" native/test/markdown_parity.dart > "$out/rust.txt"
  cmp "$out/dart.txt" "$out/rust.txt"
  dart native/test/font_parity.dart > "$out/fonts-dart.txt"
  dart -DDESTINOVA_CORE="$core" native/test/font_parity.dart > "$out/fonts-rust.txt"
  cmp "$out/fonts-dart.txt" "$out/fonts-rust.txt"
  dart compile js -O2 native/test/core.dart -o "$out/check.js"
  node native/test/core.cjs "$out/check.js"
  dart compile wasm native/test/core.dart -o "$out/check.wasm"
  node native/test/core.cjs "$out/check.mjs"
fi
# Include startup, scroll work, outbox, attachment, cache and voice budgets.
# The first flutter test on a machine: it downloads LiveKit's library, which this script retries.
bash ../.github/flutter-test.sh --no-pub --dart-define=DESTINOVA_CORE="$core" $tests
if [[ $# -eq 0 || $1 == 1/* ]]; then
  # Exercise Dart lists, local time and keyed rows on both browser runtimes
  # during review, without adding a browser dependency to release builds.
  if [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
    history=(test/message_history_test.dart test/chat_timeline_test.dart test/mention_suggestions_test.dart)
    flutter test --no-pub -r expanded --platform chrome "${history[@]}"
    flutter test --no-pub -r expanded --platform chrome --wasm "${history[@]}"
  fi
  # Profile the chat in its own test process. Keep the VM service off for the normal suite.
  flutter test --no-pub --enable-vmservice -r expanded test/history_bench.dart
fi
