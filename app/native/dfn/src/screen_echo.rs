// Eight adjacent delays share one pass over the captured sound. Maintain the
// C reference's four accumulators and reduction order for each individual lag.
const WINDOW: usize = 4096;
const LANES: usize = 8;

// Keep the four independent sums in a vector. On arm64 the compiler
// otherwise extracts lanes and serializes the additions. Separate multiply
// and add preserve the rounding of the portable reference.
#[inline(always)]
fn accumulate(sum: &mut [f32; 4], a: &[f32; 4], b: &[f32; 4]) {
    #[cfg(target_arch = "aarch64")]
    unsafe {
        // NEON is standard on arm64 iOS. All three arrays have four floats
        // and the load/store intrinsics allow unaligned addresses.
        use std::arch::aarch64::{vaddq_f32, vld1q_f32, vmulq_f32, vst1q_f32};
        let product = vmulq_f32(vld1q_f32(a.as_ptr()), vld1q_f32(b.as_ptr()));
        let next = vaddq_f32(vld1q_f32(sum.as_ptr()), product);
        vst1q_f32(sum.as_mut_ptr(), next);
    }
    #[cfg(not(target_arch = "aarch64"))]
    for j in 0..4 {
        sum[j] += a[j] * b[j];
    }
}

/// # Safety
/// Caller provides a scan window, WINDOW + 7 consecutive published playback
/// samples (earliest first), and eight disjoint writable output floats.
#[no_mangle]
pub unsafe extern "C" fn screen_echo_dots_rs(
    scan: &[f32; WINDOW],
    played: &[f32; WINDOW + LANES - 1],
    out: &mut [f32; LANES],
) {
    let mut sums = [[0.0f32; 4]; LANES];
    for i in (0..WINDOW).step_by(4) {
        for lane in 0..LANES {
            accumulate(
                &mut sums[lane],
                scan[i..].first_chunk().unwrap(),
                played[i + lane..].first_chunk().unwrap(),
            );
        }
    }
    for (lane, [s0, s1, s2, s3]) in sums.into_iter().enumerate() {
        out[LANES - 1 - lane] = (s0 + s1) + (s2 + s3);
    }
}

const TAPS: usize = 256;

// Same layout as ScreenEchoLearning in screen_echo.h.
#[repr(C)]
pub struct Learning {
    learned: f64,
    watch_gain: f64,
    watch_power: f64,
    block_guess: f64,
    block_out: f64,
    left_power: f32,
    watch_count: i32,
}

#[inline(always)]
fn dot(a: &[f32; TAPS], b: &[f32; TAPS]) -> f32 {
    let mut sums = [0.0; 4];
    for i in (0..TAPS).step_by(4) {
        accumulate(
            &mut sums,
            a[i..].first_chunk().unwrap(),
            b[i..].first_chunk().unwrap(),
        );
    }
    (sums[0] + sums[1]) + (sums[2] + sums[3])
}

/// # Safety
/// Caller owns separate learning state, tap weights, n captured samples,
/// and a private copy of n + TAPS playback samples.
#[no_mangle]
pub unsafe extern "C" fn screen_echo_adapt_rs(
    state: &mut Learning,
    h: &mut [f32; TAPS],
    playback: *const f32,
    samples: *mut f32,
    n: usize,
    top: f32,
    bottom: f32,
    quiet: f32,
) -> i32 {
    let buf = std::slice::from_raw_parts(playback, n + TAPS);
    let x = std::slice::from_raw_parts_mut(samples, n);
    let first = &*playback.cast::<[f32; TAPS]>();
    let mut power = dot(first, first);
    let (mut guess_sum, mut out_sum) = (0.0, 0.0);
    for (sample, window) in x.iter_mut().zip(buf.array_windows::<{ TAPS + 1 }>()) {
        let b = window.first_chunk::<TAPS>().unwrap();
        let guess = dot(h, b);
        let input = *sample;
        let out = input - guess;
        if !out.is_finite() {
            return 0;
        }
        let guessed = guess as f64 * guess as f64;
        if power > quiet {
            let settle = (2 * TAPS) as f64 / (state.learned + 1.0);
            let mu = settle.clamp(bottom as f64, top as f64) as f32;
            let g = mu * out / (power + (2 * TAPS) as f32 * state.left_power + quiet * 0.25);
            for t in 0..TAPS {
                h[t] += g * b[t];
            }
            state.learned += 1.0;
            state.watch_gain += guess as f64 * (guess - 2.0 * input) as f64;
            state.watch_power += guessed;
            state.watch_count += 1;
        }
        *sample = out;
        guess_sum += guessed;
        out_sum += out as f64 * out as f64;
        state.left_power += (out * out - state.left_power) * (1.0 / 2400.0);
        power += window[TAPS] * window[TAPS] - b[0] * b[0];
        if power < 0.0 {
            power = 0.0;
        }
    }
    state.block_guess = guess_sum;
    state.block_out = out_sum;
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn correlations_follow_the_original_four_sums_at_every_offset() {
        let mut seed = 13u32;
        let mut next = || {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            seed as i32 as f32 / 65536.0
        };
        let scan = std::array::from_fn(|_| next());
        let played = std::array::from_fn(|_| next());
        let mut dots = [0.0; LANES];
        unsafe { screen_echo_dots_rs(&scan, &played, &mut dots) };
        for lag in 0..LANES {
            let start = LANES - 1 - lag;
            let mut s = [0.0; 4];
            for i in 0..WINDOW {
                s[i % 4] += scan[i] * played[start + i];
            }
            assert_eq!(dots[lag], (s[0] + s[1]) + (s[2] + s[3]));
        }
    }
}
