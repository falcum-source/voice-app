#!/bin/bash
# Linux, without vendoring DeepFilterNet. Slow down the stand-in for the overload test.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cat > "$out/cleanup_test.rs" <<'RS'
#[path="dfn/src/mic_declick.rs"] mod mic_declick;
mod mic_chain { pub(crate) use super::mic_declick; }
#[path="dfn/src/declick.rs"] mod declick;
#[path="dfn/src/cleanup.rs"] mod cleanup;
#[derive(Default)]
pub struct Dfn { listen_only: bool, slow: bool, calls: usize }
fn process_mic_scaled(model: *mut Dfn, _: *mut f32, listen: i32, _: f32, _: f32) -> i32 {
    unsafe {
        (*model).calls += 1;
        (*model).listen_only = listen != 0;
    }
    if unsafe { (*model).slow } {
        std::thread::sleep(std::time::Duration::from_millis(17));
    }
    0
}
fn dfn_set_quiet(_: *mut Dfn, _: i32) {}

#[test]
fn digital_silence_sleeps_and_wakes_on_the_first_sample() {
    use cleanup::*;
    for (ios, call) in [(0, 0), (1, 0), (1, 1)] {
        for n in [80, 160, 480] {
            let c = mic_cleanup_new(ios);
            let mut model = Dfn::default();
            let mut audio = [0.0; 480];
            unsafe {
                for block in 0..180 {
                    audio.fill(if block < 10 { 300.0 } else { 0.0 });
                    let before = model.calls;
                    mic_cleanup_process(c, audio.as_mut_ptr(), n, 2, (block == 0) as i32, 0,
                                        &mut model, 1, call, 0, 0);
                    if block >= 120 {
                        assert_eq!(model.calls, before);
                        assert!(audio.iter().all(|&x| x == 0.0));
                    }
                }
                let before = model.calls;
                assert!(before > 10);
                audio[0] = 100.0;
                mic_cleanup_process(c, audio.as_mut_ptr(), n, 2, 0, 0, &mut model, 1, call, 0, 0);
                assert_eq!(model.calls, before + 1);
                mic_cleanup_free(c);
            }
        }
    }
}

#[test]
fn suspended_model_still_has_the_previous_microphone_in_its_buffers() {
    use cleanup::*;
    let c = mic_cleanup_new(0);
    let mut model = Dfn { slow: true, ..Dfn::default() };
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

#[test]
fn cold_headset_uses_live_rnnoise_while_the_first_call_model_learns() {
    use cleanup::*;
    for (n, strength, low_latency, call, initial) in [
        (80, 2, 1, 1, 80), (160, 2, 1, 1, 80), (480, 2, 1, 1, 0),
        (160, 1, 1, 1, 0), (160, 3, 1, 1, 0), (160, 2, 0, 1, 0), (160, 2, 1, 0, 0),
    ] {
        let c = mic_cleanup_new(1);
        let mut model = Dfn::default();
        let mut audio = [0.0; 480];
        unsafe {
            for expected in [initial, 40] {
                for i in 0..=expected {
                    // A tiny nonzero signal avoids the hardware-idle shortcut.
                    audio.fill(1.0);
                    model.listen_only = i == expected;
                    mic_cleanup_process(c, audio.as_mut_ptr(), n, strength, (i == 0) as i32, 0,
                                        &mut model, low_latency, call, 0, 0);
                    assert_eq!(model.listen_only, i < expected,
                        "block {i} of {expected}, samples {n}, strength {strength}, call {call}");
                }
                if call == 0 { break; }
            }
            mic_cleanup_free(c);
        }
    }
}

#[test]
fn a_model_arriving_during_a_call_does_not_restart_the_headset_warmup() {
    use cleanup::*;
    let c = mic_cleanup_new(1);
    let mut model = Dfn { listen_only: true, ..Dfn::default() };
    let mut audio = [1.0; 160];
    unsafe {
        mic_cleanup_process(c, audio.as_mut_ptr(), 160, 2, 1, 0,
                            std::ptr::null_mut(), 1, 1, 0, 0);
        audio.fill(1.0);
        mic_cleanup_process(c, audio.as_mut_ptr(), 160, 2, 0, 1,
                            &mut model, 1, 1, 0, 0);
        assert!(!model.listen_only);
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
# Run the same route, startup, gain and gate checks with the phone's
# quantized RNNoise. The Windows build above still uses float matrices.
cc -O2 -c ../ios/Runner/RNNoise.c -o "$out/phone.o"
c++ -std=c++17 -O2 -ffp-contract=off -I. test/cleanup_rs.cpp "$out/libcleanup.a" "$out/phone.o" -lpthread -ldl -lm -o "$out/check_phone"
"$out/check_phone"
c++ -std=c++17 -O2 -pthread -I. test/cleanup_lifetime.cpp -o "$out/lifetime"
"$out/lifetime"
cc -std=c99 -O2 test/run_mic.c -lm -o "$out/check_gate"
"$out/check_gate"
