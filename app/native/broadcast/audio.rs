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
        self.scaled(channel, i, 32768.0)
    }

    #[inline(always)]
    unsafe fn scaled(&self, channel: *const u8, i: usize, scale: f32) -> f32 {
        let p = channel.add(i * self.stride);
        if self.floating != 0 {
            let bits = p.cast::<u32>().read_unaligned();
            f32::from_bits(if self.big_endian != 0 {
                bits.swap_bytes()
            } else {
                bits
            }) * scale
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

/// Pack the phone link wire message directly into the network buffer.
/// The link uses 32767 and truncation, unlike the mixer.
///
/// # Safety
/// Both input channels (if present) contain frames samples at the stated
/// byte stride. Output is distinct writable storage of capacity bytes.
#[no_mangle]
pub unsafe extern "C" fn broadcast_link(
    pcm: &BroadcastPCM,
    rate: u32,
    output: *mut u8,
    capacity: usize,
) -> usize {
    let channels = if pcm.right.is_null() { 1 } else { 2 };
    let stride = channels * 2;
    if pcm.frames == 0 || pcm.frames > (capacity.min(u32::MAX as usize).saturating_sub(10)) / stride
    {
        return 0;
    }
    let bytes = pcm.frames * stride;
    output.write(2);
    output
        .add(1)
        .cast::<u32>()
        .write_unaligned(((bytes + 5) as u32).to_be());
    output.add(5).cast::<u32>().write_unaligned(rate.to_be());
    output.add(9).write(channels as u8);
    let dst = output.add(10);
    if pcm.floating == 0
        && pcm.big_endian == 0
        && pcm.stride == stride
        && (channels == 1 || pcm.right == pcm.left.add(2))
    {
        core::ptr::copy_nonoverlapping(pcm.left, dst, bytes);
    } else {
        for i in 0..pcm.frames {
            let convert = |channel| {
                let v = pcm.scaled(channel, i, 32767.0);
                (v.min(32767.0).max(-32768.0) as i16).to_le()
            };
            let frame = dst.add(i * stride).cast::<i16>();
            frame.write_unaligned(convert(pcm.left));
            if channels == 2 {
                frame.add(1).write_unaligned(convert(pcm.right));
            }
        }
    }
    bytes + 10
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
    // At 48 kHz with no fractional carry, each integer sample maps directly
    // to the next output. Leave float input on the original IEEE arithmetic path.
    if step == 1.0 && t == 0.0 && pcm.floating == 0 && previous.is_finite() {
        for i in 0..pcm.frames {
            ring.add((written % RING) as usize).write(previous);
            written = written.wrapping_add(1);
            previous = pcm.mono(i);
        }
        *last = previous;
        return written;
    }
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
    // appendMic can split a packet at the ring boundary. Resume at the
    // caller's exact frame, and keep interpolating for fractional positions.
    let start = t as usize;
    if step == 1.0 && pcm.floating == 0 && t == start as f64 && start < pcm.frames {
        count = capacity.min(pcm.frames - start);
        for i in 0..count {
            output.add(i).write(pcm.mono(start + i));
        }
        *position = (start + count) as f64;
        return count;
    }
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
