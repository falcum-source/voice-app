#!/bin/bash
# Linux, without vendoring DeepFilterNet. No model is passed in these tests.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cat > "$out/cleanup_test.rs" <<'RS'
#[path="dfn/src/declick.rs"] mod declick;
#[path="dfn/src/cleanup.rs"] mod cleanup;
pub struct Dfn;
fn process_mic_scaled(_: *mut Dfn, _: *mut f32, _: i32, _: f32, _: f32) -> i32 { unreachable!() }
fn dfn_set_quiet(_: *mut Dfn, _: i32) { unreachable!() }
RS
# The model scaling and CPU budget are independent of model weights.
rustc -O --edition 2021 --test --crate-name cleanup_test -o "$out/cleanup_test" - < "$out/cleanup_test.rs"
"$out/cleanup_test"
rustc -O --edition 2021 --crate-type staticlib --crate-name cleanup_test -o "$out/libcleanup.a" - < "$out/cleanup_test.rs"
cc -O2 -c rnnoise2_all.c -o "$out/noise.o"
c++ -std=c++17 -O2 -ffp-contract=off -I. test/cleanup_rs.cpp "$out/libcleanup.a" "$out/noise.o" -lpthread -ldl -lm -o "$out/check"
"$out/check"
cc -std=c99 -O2 test/run_mic.c -lm -o "$out/check_gate"
"$out/check_gate"
