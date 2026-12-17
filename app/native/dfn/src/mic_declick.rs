// Strong microphone cleanup. C initializes the coefficients and owns the state.
// Keep this layout in sync with native/mic_declick.h (checked in run_declick_rs.c).
const RING: usize = 2048;
const PAST: usize = 32;
const BEFORE: u32 = 20;
const FLOOR: f64 = 32768.0 * 32768.0 * 1e-7;

pub(crate) const SPEECH: f64 = 32768.0 * 32768.0 * 1e-4; // -40 dBFS

// Both Rust processors share these decisions with the C fallback in
// mic_declick.h. A click is evaluated on its 13th millisecond.
pub(crate) struct Tap {
    pub gain: f32,
    pub span: usize,
    pub tail: bool,
}

pub(crate) fn tap(
    peak: f64,
    high_before: f64,
    full_before: f64,
    full: f64,
    voice: bool,
    touch: bool,
    // (full-band energy, high-frequency energy) this many ms ago.
    recent: impl Fn(usize) -> (f64, f64),
) -> Option<Tap> {
    if !touch && peak < SPEECH {
        return None;
    }
    // Eight milliseconds before, the first three of the burst and
    // the most recent five. No extra lookahead or audio storage.
    let energy = |k| recent(k).0;
    let before = (13..=20).map(energy).fold(0.0, f64::max);
    let burst = (10..=12).map(energy).fold(0.0, f64::max);
    let nearby = (1..=4).map(energy).fold(full, f64::max);
    if !touch && nearby > 4.0 * before && burst < 100.0 * nearby {
        // Protect a consonant followed by a vowel. A button just before
        // speech needs a low knock and a sharp crack that fades by 26 dB
        // within 5 ms. Only trim the impact, with no additional lookahead.
        let early = energy(9).max(energy(10));
        let decay = (5..=8).map(energy).fold(0.0, f64::max);
        let high_tail = (5..=7).map(|k| recent(k).1).fold(0.0, f64::max);
        let impact = peak >= SPEECH * 4.0
            && burst >= 2.0 * peak
            && peak > high_tail * 400.0
            && burst > 1000.0 * before
            && burst >= 4.0 * nearby
            && burst > 6.3 * early
            && burst > 25.0 * decay;
        return impact.then_some(Tap {
            gain: 0.2,
            span: 3,
            tail: false,
        });
    }
    if !voice && nearby <= SPEECH {
        return Some(Tap {
            gain: 0.03,
            span: 13,
            tail: true,
        });
    }
    if peak >= SPEECH && burst > 100.0 * before.max(nearby) {
        // 20 dB over both sides, in a brief gap between words.
        return Some(Tap {
            gain: 0.05,
            span: 12,
            tail: false,
        });
    }
    let gain = if voice {
        ((high_before * 4.0 / peak).sqrt() as f32).max(0.1)
    } else {
        0.03
    };
    let floor = (0.5 * full_before.max(nearby) / peak).sqrt() as f32;
    Some(Tap {
        gain: gain.max(floor).min(1.0),
        span: 4,
        tail: false,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn detected(peak: f64, burst: f64, after: f64, voice: bool, touch: bool) -> Option<Tap> {
        tap(peak, FLOOR, FLOOR, after, voice, touch, |k| match k {
            1..=4 => (after, FLOOR),
            10..=12 => (burst, peak),
            _ => (FLOOR, FLOOR),
        })
    }

    #[test]
    fn a_click_before_a_word_needs_a_knock_and_a_short_high_crack() {
        let onset = |high, tail| {
            tap(high, FLOOR, FLOOR, 1.6e6, false, false, |k| match k {
                1..=4 => (1.6e6, FLOOR),
                5..=7 => (1e5, tail),
                9..=10 => (1e6, FLOOR),
                11..=12 => (16e6, high),
                _ => (FLOOR, FLOOR),
            })
        };
        let button = onset(2e6, FLOOR).unwrap();
        assert_eq!((button.gain, button.span, button.tail), (0.2, 3, false));
        assert!(onset(14e6, FLOOR).is_none());
        assert!(onset(2e6, 5e4).is_none());
    }

    #[test]
    fn protect_soft_consonants_and_vowels_before_voice_detection() {
        assert!(detected(SPEECH * 0.5, 5e6, FLOOR, false, false).is_none());
        assert!(detected(160000.0, 2.56e6, 36500.0, false, false).is_none());
        // A screen touch identifies even a soft click.
        assert!(
            detected(SPEECH * 0.5, 5e6, FLOOR, false, true)
                .unwrap()
                .tail
        );
    }

    #[test]
    fn a_tap_in_a_brief_gap_does_not_duck_the_next_word() {
        let isolated = detected(3e6, 16e6, 5e4, true, false).unwrap();
        assert_eq!(
            (isolated.gain, isolated.span, isolated.tail),
            (0.05, 12, false)
        );
        let voiced = detected(3e6, 16e6, 1e6, true, true).unwrap();
        assert!(voiced.gain > isolated.gain && voiced.span == 4 && !voiced.tail);
    }
}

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
            self.ducking = if full < self.duck_floor || full > SPEECH {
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
                let start = self.watching;
                if let Some(tap) = tap(
                    self.peak,
                    self.before,
                    self.full_before,
                    full,
                    voice,
                    touch,
                    |k| {
                        let i = self.ms.wrapping_sub(k as u32) as usize & (PAST - 1);
                        (self.full[i], self.past[i])
                    },
                ) {
                    self.mark(start + 1, start - tap.span as i32, tap.gain);
                    if tap.tail && full > self.full_before * 2.0 {
                        self.ducking = 40 - start;
                        self.duck_gain = tap.gain;
                        self.duck_floor = self.full_before * 2.0;
                    }
                    self.clicks += 1;
                }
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
