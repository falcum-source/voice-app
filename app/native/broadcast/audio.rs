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

/// The curve through four neighbouring samples, between the two in the middle (f from 0 to 1). A straight line
/// between samples dulled the voice and left a metallic edge on it; taking the nearest one was worse still.
#[inline(always)]
fn hermite(y0: f32, y1: f32, y2: f32, y3: f32, f: f32) -> f32 {
    let c1 = 0.5 * (y2 - y0);
    let c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
    let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2);
    ((c3 * f + c2) * f + c1) * f + y1
}

/// Resample the extension microphone into the next writable portion of the
/// ring. One stream across packets: position starts at the fraction carried
/// from the packet before, and history holds that packet's last three samples
/// (oldest first), so nothing jumps at a packet edge. Output is two input
/// samples late.
///
/// # Safety
/// Both input channels contain frames samples. Output holds capacity disjoint
/// floats, history three, position is nonnegative, and step is the input rate
/// divided by 48000.
#[no_mangle]
pub unsafe extern "C" fn broadcast_mic(
    pcm: &BroadcastPCM,
    output: *mut f32,
    capacity: usize,
    position: &mut f64,
    step: f64,
    history: *const f32,
) -> usize {
    let mut count = 0;
    let mut t = *position;
    // Sample k of the stream, where 0 is this packet's first.
    let at = |k: isize| {
        if k < 0 {
            history.offset(3 + k).read()
        } else {
            pcm.mono(k as usize)
        }
    };
    // appendMic can split a packet at the ring boundary or an RNNoise block:
    // resume at the caller's exact position.
    while count < capacity && t < pcm.frames as f64 {
        let i = t as usize;
        let f = (t - i as f64) as f32;
        let k = i as isize;
        output
            .add(count)
            .write(hermite(at(k - 3), at(k - 2), at(k - 1), at(k), f));
        t += step;
        count += 1;
    }
    *position = t;
    count
}

/// After a whole packet went through broadcast_mic: its last samples become
/// the history for the next one.
///
/// # Safety
/// Both input channels contain frames samples, and history holds three floats.
#[no_mangle]
pub unsafe extern "C" fn broadcast_mic_done(pcm: &BroadcastPCM, history: *mut f32) {
    let first = pcm.frames.saturating_sub(3);
    for i in first..pcm.frames {
        history.write(history.add(1).read());
        history.add(1).write(history.add(2).read());
        history.add(2).write(pcm.mono(i));
    }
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

/// How far past its cushion the reader may fall behind before it skips ahead (200 ms).
const SLACK: f64 = 9600.0;

/// The phone's sound with your voice from the ring added.
///
/// The voice is read `cushion` samples behind what's written, so a packet that
/// comes a little late doesn't leave a hole. A negative read_at means "waiting
/// for the cushion to fill" (at position -read_at - 1): the start, and after
/// the ring ran dry. Riding the ring's edge instead left a short hole in the
/// voice on every packet, which made it sound robotic.
///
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
    read_at: f64,
    step: f64,
    sound_gain: f32,
    voice_gain: f32,
    cushion: f64,
) -> f64 {
    let end = written as f64;
    let mut waiting = read_at < 0.0;
    let mut at = if waiting { -read_at - 1.0 } else { read_at };
    if !ring.is_null() {
        if at > end || end - at > cushion + SLACK {
            at = (end - cushion).max(0.0);
            waiting = true;
        }
        if waiting && end - at >= cushion {
            waiting = false;
        }
    }
    for i in 0..pcm.frames {
        let voice = if ring.is_null() || waiting {
            0.0
        } else if at + 2.0 < end {
            let k = at as u64;
            let f = (at - k as f64) as f32;
            let s = |d: u64| ring.add(((k + RING - 1 + d) % RING) as usize).read();
            at += step;
            hermite(s(0), s(1), s(2), s(3), f) * voice_gain
        } else {
            waiting = true;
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
    if ring.is_null() {
        read_at
    } else if waiting {
        -at - 1.0
    } else {
        at
    }
}
