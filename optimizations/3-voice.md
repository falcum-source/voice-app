# 3. Voice calls and streaming

[Voice controller](../app/lib/voice.dart) and [sender tests](../app/test/screen_pressure_test.dart)

- Skip speaker-level reads for disabled or muted microphones. Merge delayed volume retries during subscription bursts. Keep the five-second microphone watchdog active during ordinary calls.
- Preserve watched streams across LiveKit resume and full reconnect. Cancel expiry and codec timers, discard stale packet counts and restore subscriptions, volume, viewer announcements and quality checks after reconnection.
- When WebRTC reports sustained pressure on the full video layer, temporarily cap automatic bitrate and resolution one step lower. Require three spaced poor readings, then five readings free of pressure before restoring the original limit. A static desktop alone never causes a downgrade. Respect manual bitrate selections, room limits and iPhone's fixed encoder dimensions.
- Follow the same transceiver across web stats reads. The browser library returns a new sender wrapper each time, which previously reset the original limits and cleared the previous byte count.

Dart analysis passed. Tests cover bursty callbacks, idle intervals, static screens, room caps, recovery and reset. Actual battery life, stream quality and reconnect continuity still need device tests. A useful check is to watch a stream, switch from Wi-Fi to cellular for over six seconds, and verify that playback resumes with the previous mute and volume settings.

## Screen audio

The [Rust mixer](../app/native/dfn/src/screen_echo.rs) restores game audio with an 85 ms time constant instead of 150 ms. Its fast attack and initial voice suppression are unchanged. In the equal-level simulated game and call, game attenuation dropped from 6.9 to 5.6 dB. Absolute voice attenuation also dropped from 34.6 to 33.6 dB, so some residual voice may be louder. The screen mix check, viewer echo check and all 13 synthetic cases passed with the faster release. A second experiment that slowed filter learning had worse echo results and was discarded. Run `bash native/test/run_echo.sh` in `app/` to reproduce the synthetic checks with FFmpeg's flite source. Verify this tradeoff on an iPhone with a remote viewer before releasing.

## Audio build verification

The previous [GitHub build](https://github.com/falcum-source/voice-app/actions/runs/49174953227) failed the exact microphone comparison. Building the C reference with fused multiply-add enabled reproduced the same mismatch counts and peak errors on Linux. The reference now uses `-ffp-contract=off` to match Rust's separate rounding. All 16 rate and settings combinations matched sample for sample locally, including an FMA-enabled CPU target. The test retains exact equality. This change only affects the reference test.
