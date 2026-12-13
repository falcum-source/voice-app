#!/bin/bash
# Checks the Rust chain (dfn/src/mic_chain.rs) gives exactly the C chain's sound (mic_chain.h), and times both.
# Needs rustc and a C compiler; builds only that one Rust file (no DeepFilterNet).
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
rustc -O --edition 2021 --crate-type staticlib --crate-name mic_chain_rs ../dfn/src/mic_chain.rs -o "$out/libmic_chain_rs.a"
# Rust rounds both operations separately. Match that in the reference even
# on runners where the C compiler enables fused multiply-add by default.
cc -O2 -ffp-contract=off run_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/run_rs"
"$out/run_rs"
cc -O2 bench_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/bench_rs"
"$out/bench_rs"
rm -rf "$out"
