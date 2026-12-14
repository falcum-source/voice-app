#!/bin/bash
# Host Swift compiler and Rust, no device or ReplayKit required.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc --edition 2021 -O -C panic=abort --crate-type lib --emit=obj broadcast/audio.rs -o "$out/audio.o"
ar rcs "$out/libdestinova_broadcast.a" "$out/audio.o"
swiftc -O -swift-version 5 -I broadcast -L "$out" test/run_broadcast.swift -o "$out/check"
"$out/check"
swiftc -O -swift-version 5 ../ios/Broadcast/ScreenPacket.swift test/run_screen_packet.swift -o "$out/check_packet"
"$out/check_packet"
