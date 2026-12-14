#!/bin/bash
# Linux, without vendoring DeepFilterNet. No model is passed in these tests.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc -O --edition 2021 --crate-type staticlib --crate-name cleanup_test -o "$out/libcleanup.a" - <<'RS'
#[path="dfn/src/mic_resample.rs"] mod mic_resample;
#[path="dfn/src/declick.rs"] mod declick;
#[path="dfn/src/cleanup.rs"] mod cleanup;
pub struct Dfn;
fn dfn_process_mic(_: *mut Dfn, _: *mut f32, _: i32) -> i32 { unreachable!() }
fn dfn_set_quiet(_: *mut Dfn, _: i32) { unreachable!() }
RS
cc -O2 -c rnnoise2_all.c -o "$out/noise.o"
c++ -std=c++17 -O2 -ffp-contract=off -I. test/cleanup_rs.cpp "$out/libcleanup.a" "$out/noise.o" -lpthread -ldl -lm -o "$out/check"
"$out/check"
