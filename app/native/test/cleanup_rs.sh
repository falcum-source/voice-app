#!/bin/bash
# Linux, without vendoring DeepFilterNet. Use a slow stand-in for the route test.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cat > "$out/cleanup_test.rs" <<'RS'
#[path="dfn/src/mic_declick.rs"] mod mic_declick;
mod mic_chain { pub(crate) use super::mic_declick; }
#[path="dfn/src/declick.rs"] mod declick;
#[path="dfn/src/cleanup.rs"] mod cleanup;
pub struct Dfn { listen_only: bool }
fn process_mic_scaled(model: *mut Dfn, _: *mut f32, listen: i32, _: f32, _: f32) -> i32 {
    unsafe { (*model).listen_only = listen != 0; }
    std::thread::sleep(std::time::Duration::from_millis(17));
    0
}
fn dfn_set_quiet(_: *mut Dfn, _: i32) {}

#[test]
fn suspended_model_still_has_the_previous_microphone_in_its_buffers() {
    use cleanup::*;
    let c = mic_cleanup_new(0);
    let mut model = Dfn { listen_only: false };
    let mut audio = [0.0; 480];
    unsafe {
        for i in 0..20 {
            audio.fill(300.0);
            mic_cleanup_process(c, audio.as_mut_ptr(), 480, 2, (i == 0) as i32, 0,
                                &mut model, 1, 0, 0, 0);
        }
        assert_eq!(mic_cleanup_limited(c), 1);
        // Changing to Bluetooth resets the time budget. The model must learn
        // the new route before any of its output is safe to pass through.
        model.listen_only = false;
        audio.fill(300.0);
        mic_cleanup_process(c, audio.as_mut_ptr(), 160, 2, 1, 0, &mut model, 1, 0, 0, 0);
        assert_eq!(mic_cleanup_limited(c), 0);
        assert!(model.listen_only);
        mic_cleanup_free(c);
    }
}
RS
cc -O2 -c rnnoise2_all.c -o "$out/noise.o"
rustc -O --edition 2021 --test --crate-name cleanup_test -C "link-arg=$out/noise.o" -o "$out/cleanup_test" - < "$out/cleanup_test.rs"
"$out/cleanup_test"
rustc -O --edition 2021 --crate-type staticlib --crate-name cleanup_test -o "$out/libcleanup.a" - < "$out/cleanup_test.rs"
c++ -std=c++17 -O2 -ffp-contract=off -I. test/cleanup_rs.cpp "$out/libcleanup.a" "$out/noise.o" -lpthread -ldl -lm -o "$out/check"
"$out/check"
cc -std=c99 -O2 test/run_mic.c -lm -o "$out/check_gate"
"$out/check_gate"
