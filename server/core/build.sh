#!/bin/bash
# rustup target add wasm32-unknown-unknown
set -euo pipefail
cd "$(dirname "$0")"
rustc --edition 2021 --target wasm32-unknown-unknown --crate-type cdylib \
  -C opt-level=s -C panic=abort -C lto -C strip=symbols lib.rs -o ../core.wasm
chmod 644 ../core.wasm
