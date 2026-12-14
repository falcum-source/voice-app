#!/bin/bash
# Benchmark the actual camera copy loop against a Rust candidate on macOS.
# Other hosts exercise the Rust candidate against the reference pixels.
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
flags=()
if [[ $(uname) == Darwin ]]; then
  {
    echo 'import Darwin'
    echo '@_cdecl("swift_camera_copy")'
    sed -n '/^    private static func copyI420(/,/^    }$/p' ../../ios/Broadcast/SampleHandler.swift |
      sed 's/private static func/public func/'
  } > "$out/Camera.swift"
  swiftc -O -emit-library "$out/Camera.swift" -o "$out/libcamera.dylib"
  flags=(--cfg swift_camera -L "$out" -l dylib=camera -C "link-arg=-Wl,-rpath,$out")
fi
rustc --edition 2021 -O camera.rs "${flags[@]}" -o "$out/camera"
"$out/camera"
