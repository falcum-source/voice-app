#!/bin/bash
# The pinned DeepFilterNet predates tract's symbol rename and ndarray 0.16.
# Adapt the vendored copy only. Both app builds use the same patched lockfile.
set -euo pipefail
cd "$(dirname "$0")/vendor/DeepFilterNet/libDF"
sed -e '/^tract-/s/\^0\.21\.4/^0.22.3/g' -e '/^ndarray = /s/\^0\.15/^0.16/' Cargo.toml > Cargo.toml.tmp
mv Cargo.toml.tmp Cargo.toml
sed 's/\.symbol_table\.sym(/.symbols.sym(/g' src/tract.rs > src/tract.rs.tmp
mv src/tract.rs.tmp src/tract.rs
