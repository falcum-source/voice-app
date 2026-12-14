//! Frame processing only. Capture, clocks and locks remain with the host.
use std::slice;

/// Sum one contiguous interleaved stereo span into the Windows accumulator.
/// # Safety
/// Both pointers must cover n samples and must not overlap.
#[no_mangle]
pub unsafe extern "C" fn stereo_add(dst: *mut i32, src: *const i16, n: usize) {
    for (out, sample) in slice::from_raw_parts_mut(dst, n)
        .iter_mut()
        .zip(slice::from_raw_parts(src, n))
    {
        *out = out.wrapping_add(*sample as i32);
    }
}

/// Saturate once, after all processes have contributed.
/// # Safety
/// Both pointers must cover n samples and must not overlap.
#[no_mangle]
pub unsafe extern "C" fn stereo_finish(dst: *mut i16, src: *const i32, n: usize) {
    for (out, sample) in slice::from_raw_parts_mut(dst, n)
        .iter_mut()
        .zip(slice::from_raw_parts(src, n))
    {
        *out = (*sample).clamp(-32768, 32767) as i16;
    }
}

/// Android live broadcast, 48 kHz stereo phone playback and mono mic.
/// # Safety
/// Non-overlapping buffers of 2*n floats, n floats and 4*n bytes respectively.
#[no_mangle]
pub unsafe extern "C" fn stereo_broadcast(
    phone: *const f32,
    voice: *const f32,
    pcm: *mut u8,
    n: usize,
) {
    let phone = slice::from_raw_parts(phone, 2 * n);
    let voice = slice::from_raw_parts(voice, n);
    let out = slice::from_raw_parts_mut(pcm, 4 * n);
    for ((pair, mic), bytes) in phone
        .chunks_exact(2)
        .zip(voice)
        .zip(out.chunks_exact_mut(4))
    {
        // Rust float-to-int conversion saturates and truncates like Kotlin's
        // coerceIn(...).toInt(), including silence for NaN.
        bytes[..2].copy_from_slice(&((pair[0] + mic) as i16).to_le_bytes());
        bytes[2..].copy_from_slice(&((pair[1] + mic) as i16).to_le_bytes());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn loopback_spans_wrap_and_only_clip_after_summing() {
        let ring = [100i16, -100, 0, 0, 32767, -32768];
        let mut mix = [300, -300, -200, 200];
        let mut out = [0; 4];
        unsafe {
            stereo_add(mix.as_mut_ptr(), ring.as_ptr().add(4), 2);
            stereo_add(mix.as_mut_ptr().add(2), ring.as_ptr(), 2);
            stereo_add(mix.as_mut_ptr(), [-200, 500, 0, 0].as_ptr(), 4);
            stereo_finish(out.as_mut_ptr(), mix.as_ptr(), 4);
        }
        assert_eq!(out, [32767, -32568, -100, 100]);
    }
}
