/// Windows measures the outgoing 10 ms block at the same RMS threshold as
/// Voice._loudEnough. Independent sums let the compiler vectorize the loop.
///
/// # Safety
/// input must point to n readable floats (one block, 1..=960 samples).
#[no_mangle]
pub unsafe extern "C" fn mic_loud_rs(input: *const f32, n: usize) -> i32 {
    let x = std::slice::from_raw_parts(input, n);
    let mut lanes = [0f64; 4];
    let mut chunks = x.chunks_exact(4);
    for chunk in &mut chunks {
        for k in 0..4 {
            let f = chunk[k] as f64;
            lanes[k] += f * f;
        }
    }
    let mut sum: f64 = lanes.iter().sum();
    for &f in chunks.remainder() {
        sum += (f as f64) * (f as f64);
    }
    let threshold = 0.012_f32 as f64 * 32768.;
    let limit = threshold * threshold * n as f64;
    // 960 double additions produce less than 1e-12 relative rounding
    // error for nonnegative squares. Near the cutoff replay the original
    // order and square root so rounding cannot change a speaking decision.
    if (sum - limit).abs() <= 1e-10 * limit {
        sum = x.iter().map(|&f| (f as f64) * (f as f64)).sum();
        return ((sum / n as f64).sqrt() >= threshold) as i32;
    }
    (sum >= limit) as i32
}
