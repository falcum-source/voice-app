//! Combine the changing frames of the invite banner and icon. The input
//! comes from sharp (integer millisecond delays) and stays in this instance.
use std::cell::RefCell;

const MIN: u64 = 20;
const LIMIT: usize = 200;

#[derive(Default)]
struct Timeline {
    delays: Vec<u32>,
    // Triples of banner frame, icon frame and time (converted to duration at the end).
    frames: Vec<[u32; 3]>,
}

thread_local! {
    static CARD: RefCell<Timeline> = RefCell::default();
}

#[no_mangle]
pub extern "C" fn card_delays(count: usize) -> *mut u32 {
    CARD.with_borrow_mut(|card| {
        card.delays.resize(count, 100);
        card.delays.as_mut_ptr()
    })
}

fn gcd(mut a: u64, mut b: u64) -> u64 {
    while b != 0 {
        (a, b) = (b, a % b);
    }
    a
}

fn schedule(delays: &[u32], split: usize, frames: &mut Vec<[u32; 3]>) {
    let tracks = [&delays[..split], &delays[split..]];
    let [a, b] = tracks.map(|track| track.iter().map(|&d| u64::from(d).max(MIN)).sum::<u64>());
    let total = match (a, b) {
        (0, 0) => 1,
        (0, _) | (_, 0) => a.max(b),
        _ => {
            let common = (a / gcd(a, b)).saturating_mul(b);
            if common <= 12000 {
                common
            } else {
                a.max(b)
            }
        }
    };
    frames.clear();
    let mut index = [0usize; 2];
    let mut next = [0; 2];
    let mut previous = None;
    let (mut stride, mut seen) = (1, 0);
    loop {
        let at = next[0].min(next[1]);
        if at >= total {
            break;
        }
        for i in 0..2 {
            if next[i] != at {
                continue;
            }
            if tracks[i].is_empty() {
                next[i] = total;
                continue;
            }
            if at != 0 {
                index[i] = (index[i] + 1) % tracks[i].len();
            }
            next[i] += u64::from(tracks[i][index[i]]).max(MIN);
        }
        // Compare with the previous change even if it was itself skipped.
        let visible = previous.is_none_or(|last| at - last >= MIN);
        previous = Some(at);
        if !visible {
            continue;
        }
        // Drop every other frame whenever the limit is exceeded, without
        // allocating an unbounded list for a long banner and a short icon.
        if seen % stride == 0 {
            frames.push([index[0] as u32, index[1] as u32, at as u32]);
            if frames.len() > LIMIT {
                stride *= 2;
                let mut keep = false;
                frames.retain(|_| {
                    keep = !keep;
                    keep
                });
            }
        }
        seen += 1;
    }
    for i in 0..frames.len() {
        let end = frames.get(i + 1).map_or(total, |f| u64::from(f[2]));
        frames[i][2] = (((end - u64::from(frames[i][2]) + 5) / 10 * 10).max(MIN)) as u32;
    }
}

#[no_mangle]
pub extern "C" fn card_schedule(split: usize) -> usize {
    CARD.with_borrow_mut(|c| {
        schedule(&c.delays, split, &mut c.frames);
        c.frames.len()
    })
}

#[no_mangle]
pub extern "C" fn card_frames() -> *const [u32; 3] {
    CARD.with_borrow(|c| c.frames.as_ptr())
}
