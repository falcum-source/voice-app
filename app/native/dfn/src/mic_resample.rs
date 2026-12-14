// Ten millisecond blocks, one channel. Keep the original f32 positions so
// the previous block's final sample joins the next one at the same instant.
const FRAME: usize = 480;

struct Position {
    next: u16,
    weight: f32,
}

const fn positions(n: usize) -> [Position; FRAME] {
    let mut points = [const {
        Position {
            next: 0,
            weight: 0.0,
        }
    }; FRAME];
    let mut i = 0;
    while i < FRAME {
        let product = (i + 1) * n;
        let next = product / FRAME;
        let at = product as f32 / FRAME as f32 - 1.0;
        points[i] = Position {
            next: next as u16,
            weight: at - (next as f32 - 1.0),
        };
        i += 1;
    }
    points
}

// Use read-only tables for common WebRTC rates. No allocation, initialization
// or locking in the callback. Unusual block lengths use the same math directly.
fn table(n: usize) -> Option<&'static [Position; FRAME]> {
    match n {
        80 => Some(&const { positions(80) }),
        160 => Some(&const { positions(160) }),
        240 => Some(&const { positions(240) }),
        320 => Some(&const { positions(320) }),
        441 => Some(&const { positions(441) }),
        960 => Some(&const { positions(960) }),
        _ => None,
    }
}

/// # Safety
/// x and frame are disjoint buffers of n and 480 floats. n is in 1..=960.
#[no_mangle]
pub unsafe extern "C" fn mic_to_48_rs(x: *const f32, n: usize, last: f32, frame: *mut f32) {
    let src = std::slice::from_raw_parts(x, n);
    let dst = &mut *frame.cast::<[f32; FRAME]>();
    to_48(src, last, dst);
}

pub(crate) fn to_48(src: &[f32], last: f32, dst: &mut [f32; FRAME]) {
    let n = src.len();
    let interpolate = |next: usize, weight: f32| {
        let a = if next == 0 { last } else { src[next - 1] };
        let b = src[next.min(n - 1)];
        a + (b - a) * weight
    };
    if let Some(points) = table(n) {
        for (out, pos) in dst.iter_mut().zip(points) {
            *out = interpolate(pos.next as usize, pos.weight);
        }
    } else {
        for (i, out) in dst.iter_mut().enumerate() {
            let product = (i + 1) * n;
            let next = product / FRAME;
            let at = product as f32 / FRAME as f32 - 1.0;
            *out = interpolate(next, at - (next as f32 - 1.0));
        }
    }
}

/// # Safety
/// frame and x are disjoint buffers of 480 and n floats. n is in 1..=960.
#[no_mangle]
pub unsafe extern "C" fn mic_from_48_rs(frame: *const f32, x: *mut f32, n: usize) {
    let src = &*frame.cast::<[f32; FRAME]>();
    let dst = std::slice::from_raw_parts_mut(x, n);
    from_48(src, dst);
}

pub(crate) fn from_48(src: &[f32; FRAME], dst: &mut [f32]) {
    let n = dst.len();
    // Accumulate the fractional remainder to reproduce floor(k * 480 / n)
    // at both ends of each interval with only one division per block.
    let width = FRAME / n;
    let extra = FRAME % n;
    let (mut rem, mut start) = (0, 0);
    for out in dst {
        rem += extra;
        let end = start + width + usize::from(rem >= n);
        if rem >= n {
            rem -= n;
        }
        let count = end - start;
        *out = match count {
            0 => src[start],
            1 => 0.0 + src[start],
            2 => (0.0 + src[start] + src[start + 1]) * 0.5,
            _ => src[start..end].iter().fold(0.0, |sum, x| sum + x) / count as f32,
        };
        start = end;
    }
}
