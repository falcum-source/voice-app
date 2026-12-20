# 15. Mobile calls

The first target is voice with the screen still. At 48 kHz the microphone processes 100 blocks a second, even when nobody is looking at the app. Device temperature also depends on radio conditions, the screen, other apps, ambient temperature and charging.

## Changes

* Native iOS, iPadOS and Android default to **Speed**. It runs RNNoise with the existing Normal strength, speech detector, automatic level and opening guard. Previously iOS also ran the Standard DeepFilterNet model and ARM64 Android ran Lighter. Speed can sound different in noisy rooms. The other models remain selectable and explicit preferences survive an upgrade. Disabling suppression still disables the app filter.
* The microphone uses the shipped 8-bit weights for the seven large layers. Omitting their duplicate float arrays removes 4,128,768 bytes of model data. The float-only layers remain intact. On compatible ARM64 chips the app selects signed dot products at library load. Earlier chips keep the NEON implementation.
* When screen sound or push-to-talk keeps capture open during mute, drain the voice filter with 36 silent blocks and pause it. This clears the 30-block speech hold and delayed samples before 50 silent blocks would restart the opening guard. The last mute check stays before the screen mix. The iOS echo reference keeps advancing through silence, with inaudibly small filter tails cleared at block boundaries.
* LiveKit already reports speaker changes. The additional check for quiet voices is limited to every 750 ms with a visible, active call view and no reported speaker. Screen sharing and viewing skip alternate samples. Warmth, inactivity or hiding the view stops these checks. Quiet voices can still be heard if their ring misses a change. The outgoing microphone watchdog remains independent.
* Phones keep LiveKit's two-second per-track statistics for visible screen tiles and full-screen streams that check dropped frames. Audio, hidden screens, previews and native picture-in-picture have no use for that timer. Joining rooms also no longer accumulates global debug log listeners.
* On mobile, decorative clocks run at most 15 times a second, 10 when warm, and stop at serious heat. After 30 seconds without touch they stop, along with animated profile pictures and snow. Touch and resume restore activity. Call controls, chat attachments and participant audio remain independent.

## Thermal response

| Phone reading | Microphone with suppression on | Camera and screen sender ceiling | Remote camera ceiling |
| --- | --- | --- | --- |
| Normal | Selected model | Existing sender limits | High |
| iOS fair or Android light/moderate | Speed | 24 fps | Medium |
| iOS serious or Android severe | Speed | 20 fps | Low |
| iOS critical or Android critical and above | Speed | 15 fps | Low |

Lower sender limits stay in force. Camera layers with no explicit frame rate keep the SDK's choice. Remote screen layers also account for visibility, viewer preferences, picture-in-picture and sustained decode drops. ReplayKit applies the frame rate before making a JPEG. Android keeps its 720p capture ceiling while warm. An uninterrupted minute at normal restores the chosen settings. The app never writes temporary limits to preferences.

## Measurements

The [microphone harness](../app/native/test/bench_phone.cpp) measures thread CPU time for cleanup and automatic level on one x86-64 Linux host with GCC 14.2 and Rust 1.100.1. Each cell is the median of five run means, each over 1,280 blocks of 10 ms. Runs alternated on one logical CPU. Each used the same synthesized sentence at −40 and −30 dBFS with background hiss and the same startup guard. Both configurations use the actual noise removal code. The comparison excludes model loading, capture, encoding, playback, networking and rendering.

| Configuration | Previous default, ms/block | Speed with compact weights, ms/block | Reduction in this stage |
| --- | ---: | ---: | ---: |
| iOS call, 48 kHz | 4.927 | 0.164 | 96.7% |
| iOS call, 16 kHz | 4.997 | 0.171 | 96.6% |
| iOS call, 8 kHz | 4.981 | 0.187 | 96.3% |
| iOS game, 48 kHz | 4.751 | 0.174 | 96.3% |
| ARM64 Android settings, 48 kHz | 2.368 | 0.174 | 92.7% |

The previous iOS 48 kHz call path triggered the existing overload fallback after 808 blocks in one run. The table includes that run and its fallback blocks. All the other runs completed with their selected engine.

The [echo harness](../app/native/test/run_echo.c) feeds a minute each of silence, tone and silence again. On the same host, the median CPU cost of the last minute at 48 kHz fell from 1,885.56 ms to 31.80 ms across five runs. The tone cost was 33.78 ms before and 34.53 ms after. For the baseline, link the same harness against `screen_echo.rs` from `08b63899`. The cost of subnormal arithmetic varies by CPU and floating-point mode.

An ARM64 emulation check compared a baseline ARMv8 emulator and a dot-product capable emulator on 6,880 blocks. The two paths returned identical speech probabilities and PCM samples across five synthesized voices at four levels with two noise mixes, plus three controls. Comparing the old float RNNoise weights with the compact ones changed 23 of 6,880 decisions at a 0.5 speech probability threshold. First detection in 40 speech clips was unchanged in 39 and 10 ms earlier in one. This comparison isolates RNNoise. It does not measure the effect of replacing DeepFilterNet.

## Reproduce

From `app/`, check the Flutter and native state transitions.

```sh
flutter test --no-pub test/phone_call_power_test.dart test/screen_playback_test.dart test/screen_pressure_test.dart test/voice_efficiency_test.dart test/mic_defaults_test.dart test/mobile_performance_test.dart test/ios_power_test.dart
bash native/test/cleanup_rs.sh
bash native/test/run_android_chain.sh
bash native/test/run_broadcast.sh
bash native/test/run_echo.sh --mix
bash native/test/run_echo.sh --timing
```

For the microphone comparison on x86-64 Linux, use Bash, GCC, FFmpeg with Flite and Rust. In `app/native/dfn`, prepare the pinned DeepFilterNet checkout and verify both model hashes as in the first part of [build-ios.sh](../app/native/dfn/build-ios.sh) through `bash prepare-tract.sh`. Run `cargo test --release --locked` with the default embedded models in a clean target directory. Then run the following from `app/native/` with other tests stopped.

```bash
set -euo pipefail
out=$(mktemp -d)
lib=$(find dfn/target/release -name 'libdestinova_dfn*.a' -print -quit)
test -s "$lib"
ffmpeg -v error -f lavfi -i "flite=voice=slt:text='Can you hear me clearly over the background noise. We can meet on the other side of the river before the rain starts.'" -t 5 -ar 48000 -ac 1 -f s16le "$out/words.raw"
for config in previous current; do
  flags=()
  if [ "$config" = current ]; then flags=(-DDISABLE_DEBUG_FLOAT); fi
  cc -O3 -march=native "${flags[@]}" -c rnnoise2_all.c -o "$out/noise.o"
  c++ -std=c++17 -O3 -march=native "${flags[@]}" test/bench_phone.cpp "$lib" "$out/noise.o" -lpthread -ldl -lm -o "$out/$config"
done
for config in current previous previous current current previous previous current current previous; do
  taskset -c 1 "$out/$config" "$out/words.raw"
done
```

For ARM64 Linux with Clang and QEMU user mode, run the same binary on both CPU profiles. On an x86-64 host add the cross toolchain's include and library paths to Clang as needed.

```sh
out=$(mktemp -d)
clang --target=aarch64-linux-gnu -march=armv8-a -O2 -static test/phone_dot.c -lm -o "$out/phone-dot"
qemu-aarch64 -cpu cortex-a53 "$out/phone-dot" neon
qemu-aarch64 -cpu max "$out/phone-dot" dotprod
```

## Device verification

Use the same iPhone 17, iPad Pro 2020 and Android phone for paired runs with the previous and current code. Start unplugged at similar charge, room temperature and brightness on the same network. Let each device cool between runs. Compare 30 minutes each of ordinary conversation with animated avatars, locked-screen listening, camera, watching a stream and sharing one. Record time in each OS thermal state, battery drain, CPU and dropped frames. Repeat with Bluetooth, speaker and a quiet microphone. Verify mute while sharing, first words after unmute, reconnect, picture-in-picture and restoration after cooling. Stop if the OS warns about temperature. The host checks cannot establish device temperature or battery use.
