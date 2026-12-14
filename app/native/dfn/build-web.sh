#!/bin/bash
# Compile the microphone processor and optional GIF worker. No models or Cargo dependencies needed.
set -euo pipefail
cd "$(dirname "$0")"
rustup target add wasm32-unknown-unknown
rustc --edition 2021 --target wasm32-unknown-unknown --crate-type cdylib \
  -O -C panic=abort -C strip=symbols -C link-arg=-zstack-size=65536 \
  src/web_chain.rs -o ../../web/noise/mic-chain.wasm
rustc --edition 2021 --target wasm32-unknown-unknown --crate-type cdylib \
  -O -C panic=abort -C strip=symbols -C link-arg=-zstack-size=65536 \
  src/web_gif.rs -o ../../web/gif-palette-v1.wasm
