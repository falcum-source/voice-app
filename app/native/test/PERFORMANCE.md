# Performance regression checks

See [Mobile calls](../../../optimizations/15-mobile-calls.md) for the microphone and echo timing checks, ARM64 comparison and device test plan.

Run these commands from `app/` on Linux with the Flutter version in the build
workflow, stable Rust, a C/C++ compiler, Node and a JDK with `JAVA_HOME` set.

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
bash native/test/run_rs.sh
bash native/test/run_android_chain.sh
bash native/test/run_gif.sh
bash native/test/core.sh
node native/test/worklet.cjs
flutter build web --release --wasm --no-pub
cmp web/noise/audio.wasm build/web/noise/audio.wasm
cmp web/app-core.wasm build/web/app-core.wasm
```

- The Rust audio comparison checks generated samples against the fallback
  implementations. The JNI test exercises the missing library, C and Rust
  configurations on the host. The worklet test runs in Node with a simulated
  audio context.
- The GIF check builds the native export, loads it into an AOT Dart process
  and checks RGBA resizing and palette indices against the locked version
  of package:image.
  Run it when updating that dependency. An equal-distance color tie must
  resolve to the same entry. Check browser exports with the app core available and blocked.
- Compare timings on the same machine with other builds stopped. Repeat each
  run and compare medians. A timing for one processing stage measures only
  that stage. For whole-app CPU and memory use a release build on the device.
- The attachment tests exercise read order, limits, cancellation, image
  dimensions and opaque BMP conversion. The framing tests count retained
  playback frames and check pause, wraparound and disposal during decoding.
  The two-frame limit for large previews excludes the original still,
  the engine's decoder state and any frames retained by the compositor.

## Device checks before release

1. On Windows, Android ARM64 and ARMv7, and iOS, export an animated avatar
   and banner with transparency. Confirm the native GIF entry points
   `destinova_gif_indices_v1` and `destinova_gif_resize_v1` resolve in a
   release build and check the same export with the fallback.
   Inspect the crop, timing and colors.
2. On phones, open a large animation, zoom, background the app and reopen it.
   Check frame times and resident memory over several open and close cycles.
   Large previews decode on demand, so check smoothness on older devices.
3. In a browser, paste text accompanied by an image, drop mixed files into
   chat, and close a ticket during a multi-file drop. Check that the selected
   composer receives the intended files and skipped items are never read.
4. During a call, change microphone settings, switch devices, mute and
   reconnect. Check the speaker indicator, voice quality and screen audio
   while sharing. Include Android playback capture, iOS ReplayKit and
   Windows application loopback. On web, repeat with the Rust microphone
   module unavailable to exercise the JavaScript fallback.
5. On Windows, verify the release runner exports `destinova_mic_loud_ago`.
   Confirm the local speaking ring responds to sustained speech, ignores a
   single click and returns to WebRTC stats when audio stops for over 300 ms.
   The host tests compare 100,000 blocks with the original RMS decision.
   With app cleanup off, open a microphone, reconnect and switch outputs.
   Check the two seconds of startup suppression and half-second handover
   for hiss, cut-off speech or clicks. The startup tests compare filter
   history, gate gain and 2,661,000 samples across seven block sizes.
6. On Android, profile a call with cleanup on and off, then start a stream,
   mute and unmute the microphone and mix shared-screen sound. Check frame
   times and audio dropouts during memory pressure. Direct writable buffers
   can be processed in place. The compatibility path for heap or unaligned
   buffers uses a bounded scratch copy. Desktop JVM timing under allocation
   pressure varied, so check both paths on Android hardware.
   For a stereo broadcast, check playback alone, microphone alone and both
   together. Verify left/right separation and recovery after a 200 ms stall.
   The JNI tests compare 960,000 stream samples including clipping and silence.
7. For microphone rate changes, test a Bluetooth headset and a switch back
   to the built-in microphone. The native tests compare both directions of
   rate conversion against C for every 10 ms block length from 1 to 960.
8. With Swift and Rust installed, run `bash native/test/run_broadcast.sh`
   from `app/`. It checks the Swift-to-Rust interface, mismatched packet sizes,
   sample-rate changes, unaligned buffers, channel layouts and ring wraparound.
   On an iPhone, verify screen sharing in a call and, in a test build, stream
   with the microphone enabled and disabled. Switch between the cleaned call
   and extension microphone. Check the three-second handover, gain changes,
   timestamps, stereo positioning and memory use with RNNoise enabled.
   Confirm that the Broadcast executable links the four `broadcast_*` audio
   functions on device. Simulator builds use the Swift fallback.
   Check phone-to-PC audio over USB and Wi-Fi, including stereo channel
   order, sound-only mode, disconnect during decoding and reconnect.
   Rotate the device while sharing video and check delivery over a slow
   connection. The host checks reconstruct the HTTP header and JPEG after
   short socket writes, including writes split inside the header.
9. In a long chat with multiple voice messages, start playback, drag through
   the waveform, switch recordings, pause, background and resume. Confirm
   the clock and highlighted bars catch up without interrupting playback.
   Profile frame scheduling at 60 and 120 Hz. Check profile-card borders
   while resizing, changing corner radius and scrolling through samples.
10. On Linux, with the pinned DeepFilterNet checkout in
    `native/dfn/vendor/DeepFilterNet`, run `bash native/test/run_attachment.sh`
    from `app/`. It checks a known AES-256-GCM vector, compares RustCrypto
    packets with Dart, checks authentication failures and exercises Flutter
    workers. The regular Flutter suite covers the Dart fallback.
    In Windows and Android ARM64 release builds, verify that
    `destinova_attachment_aes_v1` resolves. Exchange encrypted attachments
    across Windows, Android, iOS and web, including files near 64 KiB and
    a large video. Check peak memory and responsiveness, including on an
    Android device without hardware AES. iOS keeps CryptoKit, web keeps
    Web Crypto, and Android ARMv7 keeps the Dart worker.
11. On Android, save overlapping replays during full-session recording,
    including one while the oldest piece expires. Stop recording before
    the last save completes. Check both exports for continuous sound,
    keyframes, timestamps and duration. Compare API 27 with API 28 or
    newer. Include a large keyframe and a storage failure. Check direct
    memory, file descriptors and removal of expired pieces after saving.
12. With phone audio active on Windows, switch output devices, reconnect
    with a different sample rate and toggle sound-only mode. Check for
    underruns, drift and allocations after all 24 waveOut slots have been
    used. Compare the allocated payload capacity with the largest packet
    sent through each slot, rounded up to the next power of two.
