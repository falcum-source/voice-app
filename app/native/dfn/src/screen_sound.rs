//! Android playback capture. The Java owner serializes both calls and owns
//! the one-second direct buffer. Neither function retains pointers.
const RATE: usize = 48_000;

/// # Safety
/// ring is a writable RATE-float buffer, separate from n readable samples.
#[no_mangle]
pub unsafe extern "C" fn screen_sound_push(
    ring: *mut f32,
    written: u64,
    input: *const i16,
    n: usize,
) {
    let dst = std::slice::from_raw_parts_mut(ring, RATE);
    let mut at = (written % RATE as u64) as usize;
    for pair in std::slice::from_raw_parts(input, n).chunks_exact(2) {
        dst[at] = (pair[0] as f32 + pair[1] as f32) * 0.5;
        at = (at + 1) % RATE;
    }
}

/// # Safety
/// ring contains RATE readable floats, separate from n writable voice samples.
#[no_mangle]
pub unsafe extern "C" fn screen_sound_mix(
    ring: *const f32,
    written: u64,
    mut position: f64,
    block: *mut f32,
    n: usize,
    rate: u32,
) -> f64 {
    let samples = std::slice::from_raw_parts(ring, RATE);
    let step = RATE as f64 / rate as f64;
    let mut index = (position as u64 % RATE as u64) as usize;
    for voice in std::slice::from_raw_parts_mut(block, n) {
        let at = position as u64;
        if at >= written.saturating_sub(1) {
            break;
        }
        let fraction = (position - at as f64) as f32;
        let a = samples[index];
        let b = samples[(index + 1) % RATE];
        *voice = (*voice + (a + (b - a) * fraction) * 0.6).clamp(-32768.0, 32767.0);
        position += step;
        index = (index + (position as u64 - at) as usize) % RATE;
    }
    position
}
