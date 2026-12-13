#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
rustc --edition 2021 --target wasm32-unknown-unknown --crate-name app_core --crate-type cdylib \
  -C opt-level=s -C panic=abort -C lto -C strip=symbols core/mod.rs -o ../web/app-core.wasm
chmod 644 ../web/app-core.wasm
