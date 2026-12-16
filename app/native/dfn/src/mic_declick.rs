// Strong microphone cleanup. C initializes the coefficients and owns the state.
// Keep this layout in sync with native/mic_declick.h (checked in run_declick_rs.c).
const RING: usize = 2048;
const PAST: usize = 32;
const BEFORE: u32 = 20;
const FLOOR: f64 = 32768.0 * 32768.0 * 1e-7;

#[repr(C)]
pub struct MicDeclick {
    rate: i32,
    step: i32,
    ahead: i32,
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
    hp: [[f64; 4]; 2],
    sum: f64,
    count: i32,
    past: [f64; PAST],
    full: [f64; PAST],
    full_sum: f64,
    ms: u32,
    watching: i32,
    peak: f64,
    after: f64,
    before: f64,
    full_before: f64,
    ducking: i32,
    duck_gain: f32,
    duck_floor: f64,
    gain: f32,
    down: f32,
    up: f32,
    w: u32,
    x: [f32; RING],
    target: [f32; RING],
    clicks: i32,
}

impl MicDeclick {
    fn mark(&mut self, from: i32, to: i32, gain: f32) {
        for k in (to * self.step + 1)..=(from * self.step) {
            let t = &mut self.target[self.w.wrapping_sub(k as u32) as usize & (RING - 1)];
            if gain < *t {
                *t = gain;
            }
        }
    }

    fn level(&mut self, e: f64, full: f64, voice: bool, touch: bool) {
        if self.ducking > 0 {
            self.ducking = if full < self.duck_floor {
                0
            } else {
                self.ducking - 1
            };
        }
        if self.watching > 0 {
            self.watching += 1;
            if self.watching <= 3 {
                self.peak = self.peak.max(e);
            } else {
                self.after = self.after.max(e);
            }
            if self.after > self.peak / 6.0 {
                self.watching = 0;
            } else if self.watching > 12 {
                // Isolated burst. Preserve the voice level during speech.
                let start = self.watching;
                // Account for speech that began under the click, before
                // the detector could signal it (as in mic_declick.h).
                let nearby = (1..=4).fold(full, |peak, k| {
                    peak.max(self.full[self.ms.wrapping_sub(k) as usize & (PAST - 1)])
                });
                if voice || nearby > 32768.0 * 32768.0 * 1e-4 {
                    let g = if voice {
                        ((self.before * 4.0 / self.peak).sqrt() as f32).max(0.1)
                    } else {
                        0.03
                    };
                    let floor = (0.5 * self.full_before.max(nearby) / self.peak).sqrt() as f32;
                    self.mark(start + 1, start - 4, g.max(floor).min(1.0));
                } else {
                    self.mark(start + 1, 0, 0.03);
                    if full > self.full_before * 2.0 {
                        self.ducking = 40 - start;
                        self.duck_gain = 0.03;
                        self.duck_floor = self.full_before * 2.0;
                    }
                }
                self.clicks += 1;
                self.watching = 0;
            }
        } else if self.ms > BEFORE {
            // Most milliseconds cannot beat even the minimum threshold. Stop
            // scanning as soon as any earlier peak rules out a new burst.
            let ratio = if touch { 6.3 } else { 16.0 };
            let mut before = FLOOR;
            let mut full_before = FLOOR;
            for k in 1..=BEFORE {
                if e <= before * ratio {
                    break;
                }
                let i = (self.ms - k) as usize & (PAST - 1);
                before = before.max(self.past[i]);
                full_before = full_before.max(self.full[i]);
            }
            if e > before * ratio {
                self.watching = 1;
                self.peak = e;
                self.after = 0.0;
                self.before = before;
                self.full_before = full_before;
            }
        }
        let i = self.ms as usize & (PAST - 1);
        self.past[i] = e;
        self.full[i] = full;
        self.ms = self.ms.wrapping_add(1);
    }

    fn process(&mut self, samples: &mut [f32], voice: bool, touch: bool) {
        for sample in samples {
            let target = if self.ducking > 0 {
                self.duck_gain
            } else {
                1.0
            };
            let input = *sample as f64;
            // The second stage's input history is the first stage's output history.
            let [x1, x2, y1, y2] = self.hp[0];
            let [_, _, z1, z2] = self.hp[1];
            let b1y = self.b1 * y1;
            let b2y = self.b2 * y2;
            let y = self.b0 * input + self.b1 * x1 + self.b2 * x2 - self.a1 * y1 - self.a2 * y2;
            let h = self.b0 * y + b1y + b2y - self.a1 * z1 - self.a2 * z2;
            self.hp = [[input, x1, y, y1], [y, y1, h, z1]];
            self.sum += h * h;
            self.full_sum += input * input;
            let w = self.w as usize & (RING - 1);
            self.x[w] = *sample;
            self.target[w] = target;
            let r = self.w.wrapping_sub(self.ahead as u32) as usize & (RING - 1);
            self.w = self.w.wrapping_add(1);
            let t = self.target[r];
            if t < self.gain {
                self.gain += (t - self.gain) * self.down;
            } else {
                self.gain += (t - self.gain) * self.up;
            }
            *sample = self.x[r] * self.gain;
            self.count += 1;
            if self.count == self.step {
                let count = self.count as f64;
                self.level(self.sum / count, self.full_sum / count, voice, touch);
                // On digital silence a biquad can linger in subnormal arithmetic
                // indefinitely. Clear only tails far below the smallest f32 input.
                if self.hp[0][0] == 0.0 && self.hp.iter().flatten().all(|v| v.abs() < 1e-100) {
                    self.hp = [[0.0; 4]; 2];
                }
                self.count = 0;
                self.sum = 0.0;
                self.full_sum = 0.0;
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn mic_declick_rs_size() -> usize {
    std::mem::size_of::<MicDeclick>()
}

/// # Safety
/// Caller owns an initialized, exclusive state and a disjoint buffer of n floats.
#[no_mangle]
pub unsafe extern "C" fn mic_declick_rs_process(
    d: *mut MicDeclick,
    x: *mut f32,
    n: i32,
    voice: i32,
    touch: i32,
) {
    if n > 0 && !d.is_null() && !x.is_null() && (*d).step > 0 {
        (*d).process(
            std::slice::from_raw_parts_mut(x, n as usize),
            voice != 0,
            touch != 0,
        );
    }
}
