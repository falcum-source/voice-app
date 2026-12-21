#!/usr/bin/env bash
# Run from the repository root. Index entries include filenames, modes and
# content, independent of checkout timestamps and generated Cargo outputs.
set -euo pipefail
{
  rustc -Vv
  cargo -V
  git ls-files --stage -- .github/rust-cache-key.sh "$@"
} | sha256sum | cut -d' ' -f1
