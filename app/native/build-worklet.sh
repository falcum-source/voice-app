#!/bin/bash
# rustup target add wasm32-unknown-unknown
set -euo pipefail
cd "$(dirname "$0")"
rustc --edition 2021 --target wasm32-unknown-unknown --crate-type cdylib \
  -C opt-level=3 -C panic=abort -C lto -C strip=symbols worklet.rs -o ../web/noise/audio.wasm
chmod 644 ../web/noise/audio.wasm
