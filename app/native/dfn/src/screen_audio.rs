const FRAMES: usize = 16384;

/// # Safety
/// Caller holds the capture session lock and provides a separate writable
/// microphone block of n samples. The ring contains native-endian stereo PCM.
#[no_mangle]
pub unsafe extern "C" fn screen_audio_mix_rs(
    stereo: &[[i16; 2]; FRAMES],
    written: u64,
    read_at: f64,
    samples: *mut f32,
    n: i32,
    rate: i32,
) -> f64 {
    let block = std::slice::from_raw_parts_mut(samples, n as usize);
    let mono = |index: u64| {
        let [l, r] = stereo[index as usize & (FRAMES - 1)];
        (l as f32 + r as f32) * 0.5
    };
    mix(block, written, read_at, rate, mono, |v| {
        v.clamp(-32768.0, 32767.0)
    })
}

/// # Safety
/// Caller keeps the 48000-float ring mapped and its published range readable
/// for this call. The microphone block is exclusive and holds n floats.
#[no_mangle]
pub unsafe extern "C" fn screen_audio_mono_rs(
    ring: *const f32,
    written: u64,
    read_at: f64,
    samples: *mut f32,
    n: i32,
    rate: i32,
) -> f64 {
    let block = std::slice::from_raw_parts_mut(samples, n as usize);
    // The fallback ring is shared with the iOS extension. Only read the
    // published samples, without borrowing the region the producer writes.
    let mono = |at: u64| ring.add((at % 48000) as usize).read();
    mix(block, written, read_at, rate, mono, |v| {
        v.min(32767.0).max(-32768.0)
    })
}

#[inline]
fn mix(
    block: &mut [f32],
    written: u64,
    mut read_at: f64,
    rate: i32,
    mono: impl Fn(u64) -> f32,
    clip: impl Fn(f32) -> f32,
) -> f64 {
    // Preserve the one-sample lookahead even when no interpolation is needed.
    if rate == 48000 && read_at.fract() == 0.0 {
        let first = read_at as u64;
        let available = written.saturating_sub(first + 1);
        let count = available.min(block.len() as u64) as usize;
        for (i, sample) in block[..count].iter_mut().enumerate() {
            let at = first + i as u64;
            *sample = clip(*sample + mono(at) * 0.6);
        }
        return read_at + count as f64;
    }
    let step = 48000.0 / rate as f64;
    for sample in block {
        let at = read_at as u64;
        if at + 1 >= written {
            break;
        }
        let f = (read_at - at as f64) as f32;
        let a = mono(at);
        let b = mono(at + 1);
        *sample = clip(*sample + (a + (b - a) * f) * 0.6);
        read_at += step;
    }
    read_at
}

/// 10 ms of stereo playback with the same voice level on both channels.
/// Rust float-to-integer casts saturate, truncate and map NaN to zero.
#[no_mangle]
pub extern "C" fn stream_audio_mix_rs(
    phone: &[[i16; 2]; 480],
    voice: &[f32; 480],
    pcm: &mut [[i16; 2]; 480],
) {
    for i in 0..480 {
        pcm[i] = phone[i].map(|v| ((v as f32 + voice[i]) as i16).to_le());
    }
}
