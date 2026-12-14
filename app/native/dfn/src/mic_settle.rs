/// Keep the two single-pole filters and double-precision energy sums used
/// during Windows microphone startup. Their history advances even on low VAD.
///
/// # Safety
/// x holds n floats, disjoint from both filter states.
#[no_mangle]
pub unsafe extern "C" fn mic_settle_band_rs(
    x: *const f32,
    n: usize,
    low: &mut f32,
    high: &mut f32,
    kl: f32,
    kh: f32,
    threshold: f64,
) -> bool {
    let mut total = 0.0;
    let mut voice = 0.0;
    for &s in std::slice::from_raw_parts(x, n) {
        *high += kh * (s - *high);
        *low += kl * (*high - *low);
        let v = (*high - *low) as f64;
        total += s as f64 * s as f64;
        voice += v * v;
    }
    total > 0.0 && voice / total > threshold
}

/// Apply the gate, blending back to the engine during the final half second.
///
/// # Safety
/// x holds n writable floats. raw is null until handover, then points to a
/// separate block of n original samples.
#[no_mangle]
pub unsafe extern "C" fn mic_settle_fade_rs(
    x: *mut f32,
    raw: *const f32,
    n: usize,
    mut gate: f32,
    gate_step: f32,
    from: f32,
    step: f32,
) -> f32 {
    let samples = std::slice::from_raw_parts_mut(x, n);
    if raw.is_null() {
        for s in samples {
            gate += gate_step;
            *s *= gate;
        }
    } else {
        let original = std::slice::from_raw_parts(raw, n);
        for (i, s) in samples.iter_mut().enumerate() {
            gate += gate_step;
            let own = (from + step * i as f32).min(1.0);
            *s = *s * gate * (1.0 - own) + original[i] * own;
        }
    }
    gate
}
