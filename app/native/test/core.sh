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
flutter test --no-pub --dart-define=DESTINOVA_CORE="$out/core.so" test/markdown_test.dart test/server_folders_test.dart test/picture_size_test.dart test/emoji_picture_test.dart test/media_memory_test.dart test/chat_unread_test.dart test/chat_timeline_test.dart test/ux_performance_test.dart test/video_player_test.dart test/video_cache_test.dart test/profile_card_test.dart test/motion_test.dart test/chat_preview_test.dart test/moving_picture_test.dart test/attachment_test.dart test/ios_power_test.dart test/search_test.dart test/font_choices_test.dart
