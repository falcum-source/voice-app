#!/bin/bash
# Checks the Rust chain (dfn/src/mic_chain.rs) gives exactly the C chain's sound (mic_chain.h), and times both.
# Needs rustc and a C compiler; builds only that one Rust file (no DeepFilterNet).
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc --edition 2021 --test ../dfn/src/mic_chain.rs -o "$out/test_chain"
"$out/test_chain"
rustc -O --edition 2021 --crate-type staticlib --crate-name mic_chain_rs ../dfn/src/mic_chain.rs -o "$out/libmic_chain_rs.a"
# Match Rust rounding in the sample comparison, even on runners with fused multiply-add.
cc -O2 -ffp-contract=off run_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/run_rs"
"$out/run_rs"
cc -O2 -ffp-contract=off bench_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/bench_rs"
"$out/bench_rs"
cc -O2 -ffp-contract=off run_declick_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/run_declick_rs"
"$out/run_declick_rs"
cc -O2 -ffp-contract=off run_filters_rs.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/run_filters_rs"
"$out/run_filters_rs"
rustc --edition 2021 -O -C panic=abort --crate-type lib --emit=obj \
  ../../../native/flutter_webrtc/loopback_mix.rs -o "$out/loopback_mix.o"
c++ -std=c++17 -O2 run_loopback.cpp -o "$out/loopback_cpp"
c++ -std=c++17 -O2 -DDESTINOVA_RUST_LOOPBACK run_loopback.cpp "$out/loopback_mix.o" -o "$out/loopback_rs"
"$out/loopback_cpp"
"$out/loopback_rs"
cc -O2 -ffp-contract=off run_screen_audio.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/run_screen_audio"
"$out/run_screen_audio"
c++ -std=c++17 -O3 -ffp-contract=off run_level.cpp -o "$out/level_cpp"
c++ -std=c++17 -O3 -ffp-contract=off -DDESTINOVA_DFN run_level.cpp "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/level_rs"
"$out/level_cpp"
"$out/level_rs"
cc -O3 -ffp-contract=off run_resample.c "$out/libmic_chain_rs.a" -lm -lpthread -ldl -o "$out/resample"
"$out/resample"
c++ -std=c++17 -O3 -ffp-contract=off run_settle.cpp -o "$out/settle_cpp"
c++ -std=c++17 -O3 -ffp-contract=off -DDESTINOVA_DFN run_settle.cpp "$out/libmic_chain_rs.a" -o "$out/settle_rs"
"$out/settle_cpp"
"$out/settle_rs"
