#!/bin/bash
# Builds DeepFilterNet 3 (this folder's Rust library, with both models in it) for iPhones (arm64) into
# out/ios/libdestinova_dfn.a, which the iPhone app links through DestinovaDFN.podspec (ios/Podfile). Needs Rust
# (rustup) and Xcode; run before `flutter build ios` (the build workflow does). Fetches DeepFilterNet at a fixed
# commit into vendor/ first, and checks its models.
set -euo pipefail
cd "$(dirname "$0")"
commit=7b14b895fe7fc42cab72b4a4c1e49c982bd6404b
if [ ! -e vendor/DeepFilterNet/libDF/Cargo.toml ]; then
  rm -rf vendor/DeepFilterNet
  mkdir -p vendor/DeepFilterNet
  git -C vendor/DeepFilterNet init -q
  git -C vendor/DeepFilterNet fetch -q --depth 1 https://github.com/Rikorose/DeepFilterNet.git "$commit"
  git -C vendor/DeepFilterNet checkout -q FETCH_HEAD
fi
shasum -a 256 -c - <<SUMS
c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616  vendor/DeepFilterNet/models/DeepFilterNet3_onnx.tar.gz
5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a  vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz
SUMS
bash prepare-tract.sh
rustup target add aarch64-apple-ios
export IPHONEOS_DEPLOYMENT_TARGET=15.0
cargo build --release --locked --target aarch64-apple-ios
mkdir -p out/ios
cp target/aarch64-apple-ios/release/libdestinova_dfn.a out/ios/
ls -l out/ios/libdestinova_dfn.a

# ReplayKit has its own process and a small memory allowance. Give it just
# the audio object, with no neural models or Rust runtime.
mkdir -p out/ios/broadcast
rustc --edition 2021 --target aarch64-apple-ios -O -C panic=abort --crate-type lib --emit=obj \
  ../broadcast/audio.rs -o out/ios/broadcast/audio.o
xcrun libtool -static -o out/ios/broadcast/libdestinova_broadcast.a out/ios/broadcast/audio.o
cp ../broadcast/{module.modulemap,broadcast_audio.h} out/ios/broadcast/
