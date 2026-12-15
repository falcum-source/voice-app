#!/bin/bash
# Builds DeepFilterNet 3 (this folder's Rust library) for the Windows and Android apps' microphone clean-up
# (native/mic_cleanup.h), as build-ios.sh does for the iPhone, but without the models built in (44 MB: the apps would
# go over GitHub's 100 MB file limit on the deploy branch). The apps fetch the model they need from the site the first
# time (lib/noise_models_io.dart; the build workflow puts them there with fetch-models.sh).
#   build-apps.sh windows   out/windows/destinova_dfn.lib (run on Windows, with Rust and Visual Studio's C++ tools),
#                           linked by windows/runner/CMakeLists.txt
#   build-apps.sh android   out/android/arm64-v8a/libdestinova_dfn.a (needs Rust and the Android NDK: ANDROID_NDK_HOME
#                           or ANDROID_NDK_LATEST_HOME), linked by android/app/src/main/cpp/CMakeLists.txt. Only for
#                           64-bit phones: older 32-bit ones (armeabi-v7a) are too slow for it and use RNNoise.
# Run before `flutter build` (the build workflow does). Without it the apps build, with RNNoise doing the noise removal.
# Fetches DeepFilterNet at a fixed commit into vendor/ first, and checks its models.
set -euo pipefail
cd "$(dirname "$0")"
commit=7b14b895fe7fc42cab72b4a4c1e49c982bd6404b # as build-ios.sh
if [ ! -e vendor/DeepFilterNet/libDF/Cargo.toml ]; then
  rm -rf vendor/DeepFilterNet
  mkdir -p vendor/DeepFilterNet
  git -C vendor/DeepFilterNet init -q
  git -C vendor/DeepFilterNet fetch -q --depth 1 https://github.com/Rikorose/DeepFilterNet.git "$commit"
  git -C vendor/DeepFilterNet checkout -q FETCH_HEAD
fi
sha256sum -c - <<SUMS
c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616  vendor/DeepFilterNet/models/DeepFilterNet3_onnx.tar.gz
5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a  vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz
SUMS
bash prepare-tract.sh

case "${1:-}" in
  windows)
    target=x86_64-pc-windows-msvc
    rustup target add "$target"
    cargo build --release --locked --no-default-features --target "$target"
    mkdir -p out/windows
    rustc --edition 2021 -O -C panic=abort --target "$target" --crate-type lib --emit=obj \
      ../../../native/flutter_webrtc/loopback_mix.rs -o out/windows/loopback_mix.obj
    cp "target/$target/release/destinova_dfn.lib" out/windows/
    ls -l out/windows/destinova_dfn.lib
    ;;
  android)
    ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
    if [ -z "$ndk" ] || [ ! -d "$ndk" ]; then
      echo "No Android NDK: set ANDROID_NDK_HOME" >&2
      exit 1
    fi
    host=$(ls "$ndk/toolchains/llvm/prebuilt" | head -n 1)
    bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
    api=21 # the oldest Android the NDK builds for: the library then runs on every Android the app does
    # The Rust target, the Android name of the processor (ABI) and the NDK's compiler (for tract-linalg's assembly).
    for t in aarch64-linux-android:arm64-v8a:aarch64-linux-android; do
      IFS=: read -r target abi cc <<<"$t"
      rustup target add "$target"
      var=$(echo "$target" | tr - _)
      export "CC_$var=$bin/$cc$api-clang"
      export "AR_$var=$bin/llvm-ar"
      # DeepFilterNet's own library is also built as a shared library, which needs the NDK's linker.
      export "CARGO_TARGET_$(echo "$var" | tr a-z A-Z)_LINKER=$bin/$cc$api-clang"
      # Runtime detection selects ARM AES/PMULL on supported phones. Keep
      # the portable implementation for CPUs without the crypto extensions.
      RUSTFLAGS="${RUSTFLAGS:-} --cfg aes_armv8 --cfg polyval_armv8" \
        cargo build --release --locked --no-default-features --target "$target"
      mkdir -p "out/android/$abi"
      cp "target/$target/release/libdestinova_dfn.a" "out/android/$abi/"
      ls -l "out/android/$abi/libdestinova_dfn.a"
    done
    # The 32-bit app uses RNNoise, but the sound chain needs no models or third-party crates.
    rustup target add armv7-linux-androideabi
    mkdir -p out/android/armeabi-v7a
    rustc --edition 2021 -O --crate-type staticlib --target armv7-linux-androideabi \
      src/mic_chain.rs -o out/android/armeabi-v7a/libmic_chain.a
    ;;
  *)
    echo "Usage: build-apps.sh windows|android" >&2
    exit 2
    ;;
esac
