// ReplayKit runs in a separate, memory-limited process. Link this object
// alone, without the app's noise models, heap allocation or Rust runtime.
#![no_std]

const RING: u64 = 48000;

#[repr(C)]
pub struct BroadcastPCM {
    left: *const u8,
    right: *const u8,
    stride: usize,
    frames: usize,
    floating: i32,
    big_endian: i32,
}

impl BroadcastPCM {
    #[inline(always)]
    unsafe fn sample(&self, channel: *const u8, i: usize) -> f32 {
        let p = channel.add(i * self.stride);
        if self.floating != 0 {
            let bits = p.cast::<u32>().read_unaligned();
            f32::from_bits(if self.big_endian != 0 {
                bits.swap_bytes()
            } else {
                bits
            }) * 32768.0
        } else {
            let raw = p.cast::<i16>().read_unaligned();
            (if self.big_endian != 0 {
                raw.swap_bytes()
            } else {
                raw
            }) as f32
        }
    }

    #[inline(always)]
    unsafe fn mono(&self, i: usize) -> f32 {
        let left = self.sample(self.left, i);
        if self.right.is_null() {
            left
        } else {
            (left + self.sample(self.right, i)) * 0.5
        }
    }
}

/// # Safety
/// All input channels contain frames samples at the stated stride. The 48000
/// float ring, phase and last are separate writable storage. Step is a positive
/// sample-rate ratio, and phase is the nonnegative carry from the previous call.
#[no_mangle]
pub unsafe extern "C" fn broadcast_write(
    pcm: &BroadcastPCM,
    ring: *mut f32,
    mut written: u64,
    step: f64,
    phase: &mut f64,
    last: &mut f32,
) -> u64 {
    let mut t = *phase;
    // Keep the original one-sample delay, including across chunk boundaries.
    let mut previous = *last;
    for i in 0..pcm.frames {
        let current = pcm.mono(i);
        while t < (i + 1) as f64 {
            let fraction = (t - i as f64) as f32;
            ring.add((written % RING) as usize)
                .write(previous + (current - previous) * fraction);
            written = written.wrapping_add(1);
            t += step;
        }
        previous = current;
    }
    *phase = t - pcm.frames as f64;
    *last = previous;
    written
}

/// Resample the extension microphone into the next writable portion of the
/// ring. Unlike app sound, ReplayKit microphone packets start at position 0
/// and interpolate forward, repeating the last sample at the packet edge.
///
/// # Safety
/// Both input channels contain frames samples. Output holds capacity disjoint
/// floats, position is nonnegative, and step is the input rate divided by 48000.
#[no_mangle]
pub unsafe extern "C" fn broadcast_mic(
    pcm: &BroadcastPCM,
    output: *mut f32,
    capacity: usize,
    position: &mut f64,
    step: f64,
) -> usize {
    let mut count = 0;
    let mut t = *position;
    while count < capacity && t < pcm.frames as f64 {
        let i = t as usize;
        let f = (t - i as f64) as f32;
        let a = pcm.mono(i);
        let b = pcm.mono((i + 1).min(pcm.frames - 1));
        output.add(count).write(a + (b - a) * f);
        t += step;
        count += 1;
    }
    *position = t;
    count
}

#[inline(always)]
fn clip(x: f32) -> i16 {
    // Rust float-to-int casts truncate and saturate. Swift maps infinities
    // and NaNs to silence before clipping.
    if x.is_finite() {
        x as i16
    } else {
        0
    }
}

/// # Safety
/// Output is writable for frames stereo pairs and separate from both inputs.
/// A nonnull ring contains 48000 floats. The producer publishes written
/// after filling the samples and the reader uses only the published range.
#[no_mangle]
pub unsafe extern "C" fn broadcast_mix(
    pcm: &BroadcastPCM,
    output: *mut i16,
    ring: *const f32,
    written: u64,
    mut read_at: f64,
    step: f64,
    sound_gain: f32,
    voice_gain: f32,
) -> f64 {
    let end = written as f64;
    if !ring.is_null() && (read_at < 0.0 || read_at > end || end - read_at > 9600.0) {
        read_at = (end - 2880.0).max(0.0);
    }
    for i in 0..pcm.frames {
        let voice = if !ring.is_null() && read_at + 1.0 < end {
            let v = ring.add((read_at as u64 % RING) as usize).read();
            read_at += step;
            v * voice_gain
        } else {
            0.0
        };
        let left = pcm.sample(pcm.left, i);
        let right = if pcm.right.is_null() {
            left
        } else {
            pcm.sample(pcm.right, i)
        };
        output.add(2 * i).write(clip(left * sound_gain + voice));
        output
            .add(2 * i + 1)
            .write(clip(right * sound_gain + voice));
    }
    read_at
}
