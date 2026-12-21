#!/usr/bin/env bash
# Run from the repository root. Index entries include filenames, modes and
# content, independent of checkout timestamps and generated Cargo outputs.
set -euo pipefail
hash=(sha256sum)
if ! command -v sha256sum >/dev/null; then hash=(shasum -a 256); fi
{
  rustc -Vv
  cargo -V
  git ls-files --stage -- .github/rust-cache-key.sh "$@"
} | "${hash[@]}" | cut -d' ' -f1
