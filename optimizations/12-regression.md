# 12. Performance and regression checks

The build workflow runs the full Flutter suite with the native Rust library. The [warm navigation check](../app/test/performance_budget_test.dart) opens 100 cached channels across 20 saved histories before the network answers. It checks a five-second upper bound for the batch, immediate pending state, one send attempt and a stable failed row. This catches major regressions. It cannot measure GPU frame pacing.

The [server workload](../server/test/server-load.mjs) checks concurrent charts, timer progress, result equivalence and cache invalidation. The microphone benchmark requires Rust to process one minute of audio in under 30 seconds. On this Linux host it took 530 ms and matched the reference samples exactly.

## Local verification

- Dart analysis of lib and test found no issues. All 169 Flutter tests passed.
- The full server run passed 294 tests and skipped six requiring LiveKit, NSFWJS, the native picture checker or Sharp. A subsequent focused run passed 21 tests including the new restart test. These runs overlap.
- Before release, check a real iPhone broadcast with a second listener, interrupted uploads across network changes, resume after a memory warning, and hardware encoding and playback on target devices. Compare startup latency, frame times and battery use on the same hardware.

## Implementation notes

[Server](6-server.md) · [Message delivery](7-messaging.md) · [Uploads](7-uploads.md) · [Voice and streaming](8-voice.md) · [Memory and navigation](9-10-app.md) · [Rust and media](11-rust.md) · [Audio tradeoffs](3-voice.md)
