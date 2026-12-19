#!/usr/bin/env bash
# Start livekit-server --dev --bind 127.0.0.1 first. Uses only local dev credentials.
set -eu
cd "$(dirname "$0")/.."
token=$(node --input-type=module -e "
import { liveKit } from './server/livekit.mjs';
console.log(liveKit({ url: 'ws://127.0.0.1:7880', apiKey: 'devkey', apiSecret: 'secret' })
  .joinToken('qa', 'browser-' + Date.now(), 'tester', 'qa'))")
cd app
flutter test --platform chrome --dart-define="LIVEKIT_TEST_TOKEN=$token" \
  test/voice_reconnect_browser_test.dart test/noise_filter_browser_test.dart test/track_volume_browser_test.dart
