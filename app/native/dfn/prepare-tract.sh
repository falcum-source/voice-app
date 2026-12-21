#!/bin/bash
# The pinned DeepFilterNet predates tract's symbol rename and ndarray 0.16.
# Adapt the vendored copy only. Both app builds use the same patched lockfile.
set -euo pipefail
cd "$(dirname "$0")/vendor/DeepFilterNet/libDF"
# Cargo uses timestamps for path dependencies. Keep a restored, already
# patched checkout untouched so a cache hit doesn't trigger another build.
replace_if_changed() {
  if cmp -s "$1.tmp" "$1"; then
    rm -f "$1.tmp"
  else
    mv "$1.tmp" "$1"
  fi
}
sed -e '/^tract-/s/\^0\.21\.4/^0.22.3/g' -e '/^ndarray = /s/\^0\.15/^0.16/' Cargo.toml > Cargo.toml.tmp
replace_if_changed Cargo.toml
sed 's/\.symbol_table\.sym(/.symbols.sym(/g' src/tract.rs > src/tract.rs.tmp
replace_if_changed src/tract.rs
