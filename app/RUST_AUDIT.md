# Rust migration review

The app has two paths into Rust. [The shared core](native/core/mod.rs) accepts
batches of bytes from Dart through native FFI or browser WebAssembly. Live
audio uses the [native audio library](native/dfn/src/lib.rs) or [browser
worklet](native/worklet.rs) directly, without passing audio blocks through
Flutter. Builds without the native library keep their existing fallbacks.

## Follow-up checks

| Area | Remaining work | What to check before switching |
| --- | --- | --- |
| iOS broadcast video | [SampleHandler.swift](ios/Broadcast/SampleHandler.swift) uses native pixel buffers directly. Only software-decoded camera overlays need the I420 copy. The Swift and Rust copy loops had similar timings on Linux. Use [camera.sh](native/test/camera.sh) on macOS before considering a switch. | The broadcast extension has its own target and memory budget. Check padded rows, odd dimensions, orientation, sustained frame time and memory on iPhone. |
| Live broadcasts | [Android StreamSound](android/app/src/main/kotlin/com/destinovacall/app/StreamSound.kt) now combines stereo playback and mono mic audio in [Rust](native/dfn/src/screen_audio.rs) and packs PCM for the encoder. Android skips resampling 48 kHz mono. [iOS StreamVoice](ios/Broadcast/SampleHandler.swift) uses an independent [Rust PCM library](native/broadcast/audio.rs) on device with a Swift fallback. | Check interruptions, mute and drift on device. Broadcast audio can include call participants. Call screen sharing excludes them. |
| Windows voice | [Multi-process playback](../native/flutter_webrtc/application_loopback_capturer.cc) now passes contiguous ring spans to Rust for mixing and clips once at output. [Microphone startup and level detection](windows/runner/mic_chain_windows.cpp) use Rust for filtering, gain and signal energy with C++ fallbacks. | Verify the runner level export and profile capture on hardware. The plugin links its own mixer object and can also build without it. |
| Animated images | [Moving picture processing](lib/moving_picture.dart) uses a cropped canvas for small selections and direct native resizing. The shared core handles compositing on the full canvas. Rust also compresses shared-palette frames with LZW. Dart retains palette training, container writing and the fallback encoder. | Compare colour quality and peak memory during long banner uploads before changing codecs. |
| Performance reports | [Report generation](lib/performance.dart) snapshots samples, aggregates watched streams in one pass and yields during long exports. Formatting stays in Dart to preserve exact text and avoid copying the object graph. | Check clipboard activation in browsers and input latency during long sessions. |
| Phone link | [Rust](native/broadcast/audio.rs) writes mono and stereo PCM into the outgoing packet. Swift retains uncommon layouts and the simulator fallback. [Dart](lib/phone_link_packets.dart) owns socket chunks and passes complete messages to Flutter without a native round trip. | Check USB and Wi-Fi with real ReplayKit input and Windows audio drivers. |
| Android replays | [ReplayRecorder](android/app/src/main/kotlin/com/destinovacall/app/ReplayRecorder.kt) streams encoded samples from MediaExtractor into MediaMuxer through a reusable direct buffer. The media APIs already do the codec work. | Trace direct memory and save times on Android 9 and newer. Earlier versions retain the 8 MiB buffer. |

## Server load

[Server lists](../server/chat.mjs) request a single qualifying unread item per
channel. An all-read server needs no channel permission lookups. Each listing
shares permission results only for its own viewer and group. The open channel
list still counts up to 100. Mention counts and the inbox use a partial SQLite
index on messages containing @, replies and edits. Role pings survive edits.
If a future feature adds pings without @, update the index and both queries
before enabling it. The first server start builds this index over existing history.

[Statistics](../server/growth.mjs) loads current samples once. The
[Rust accumulator](../server/core/growth.rs) computes chart points and
the overall summary together from raw minutes. SQLite returns compact arrays
when supported and objects on older Node versions. Rebuild the server module
with `bash core/build.sh` and run `npm test` from `server/`.

## Other areas reviewed

| Area | Current boundary |
| --- | --- |
| Voice and calls | Rust handles the mic chain, cleanup, declicking, iOS echo processing, packet loss and stream-health calculations. [Android call screen audio](native/dfn/src/screen_audio.rs) now downmixes, resamples and mixes in Rust with a Java fallback. AudioRecord, ReplayKit, WebRTC, LiveKit, device routing and permissions remain platform responsibilities. |
| Desktop and settings | Rust converts packed BGRA for Windows activity icons and video posters. It ranks batches of installed font names, including typo matching. Dart retains Unicode casing and sorting. The small [cursor conversion](lib/ui/cursors.dart) was faster in Dart in the small-buffer benchmark. Device font loading, window handling, shortcuts, tray and presence detection use OS APIs. |
| Chat, navigation and server lists | Rust covers Markdown, message ordering, poll counts, folder layout and refresh selection. Local search, unread flags and selection operate on live Dart objects. Keep decrypted text local and avoid serializing histories for every rebuild. |
| Storage, media and attachments | Rust handles eviction choices, JPEG dimensions, emoji bounds, GIF resizing and palette mapping, and voice waveforms. File access, downloads, uploads and hardware codecs use the existing asynchronous platform paths. |
| Notifications, accounts and updates | Retain push extensions, call notifications, secure storage, platform sign-in, purchase handling, updater integration and established cryptography providers. Large Windows and Android ARM64 attachments use RustCrypto AES-GCM on a worker. See [device checks](native/test/PERFORMANCE.md). |
| Flutter screens and effects | Keep widget state, accessibility, profile cards, drawing, animations, themes, overlays, particles and input in Flutter. Profile expensive simulations separately from rendering before moving any arithmetic across FFI. |
| Browser and backend | The browser loads the app core and audio worklets independently. [Server WebAssembly](../server/core.mjs) already covers media headers, durations, counters, growth, XP and invite timing. HTTP, database operations and third-party integrations stay with the runtime. |

## Verification

Run from the app directory on Linux with Flutter dependencies installed, Rust
1.90.0, Node, a JDK and a C++ compiler. Rebuild the browser binary after a
shared-core change.

```sh
bash native/build-core.sh
bash native/test/core.sh
bash native/test/screen_mixer.sh
bash native/test/run_android_chain.sh
bash native/test/cleanup_rs.sh
bash native/test/run_rs.sh
flutter analyze --no-pub
flutter test --no-pub
```

The mixer test loads the actual JNI library with and without Rust and compares
sample arrays against Java. It does not open a device, microphone or projection.
The core tests compare font rankings, exercise native and browser bridges and
check image channel order. Host checks cannot establish device battery use,
capture latency or frame rate.
