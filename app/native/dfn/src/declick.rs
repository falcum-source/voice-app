//! Click suppression before noise removal. Keep the coefficients and timing in
//! sync with mic_declick.h for builds without the native Rust library.
// At 96 kHz the oldest sample needed is 15 * 96 = 1440 samples back.
// The detector looks at only the preceding 20 milliseconds of energy.
const RING: usize = 2048;
const HISTORY: usize = 32;
const BEFORE: usize = 20;
const FLOOR: f64 = 32768.0 * 32768.0 * 1e-7;

#[derive(Default, Clone, Copy)]
struct Energy {
    high: f64,
    full: f64,
}

pub(super) struct Declick {
    step: usize,
    coeff: [f64; 4],
    hp: [[f64; 4]; 2],
    sum: Energy,
    count: usize,
    past: [Energy; HISTORY],
    ms: usize,
    watching: usize,
    peak: f64,
    after: f64,
    before: Energy,
    ducking: usize,
    duck_floor: f64,
    gain: f32,
    down: f32,
    up: f32,
    written: usize,
    samples: [f32; RING],
    target: [f32; RING],
}

impl Declick {
    pub(super) fn new(rate: usize) -> Self {
        let rate = rate.clamp(8000, 96000);
        // Match the two original 3 kHz high-pass stages, including rounding.
        let w = 2.0 * 3.14159265358979 * 3000.0 / rate as f64;
        let cw = w.cos();
        let alpha = w.sin() / (2.0 * 0.70710678);
        let a = 1.0 + alpha;
        Self {
            step: rate / 1000,
            coeff: [
                (1.0 + cw) / 2.0 / a,
                -(1.0 + cw) / a,
                -2.0 * cw / a,
                (1.0 - alpha) / a,
            ],
            hp: [[0.0; 4]; 2],
            sum: Energy::default(),
            count: 0,
            past: [Energy::default(); HISTORY],
            ms: 0,
            watching: 0,
            peak: 0.0,
            after: 0.0,
            before: Energy::default(),
            ducking: 0,
            duck_floor: 0.0,
            gain: 1.0,
            down: 1.0 - (-1.0 / (0.0003 * rate as f32)).exp(),
            up: 1.0 - (-1.0 / (0.003 * rate as f32)).exp(),
            written: 0,
            samples: [0.0; RING],
            target: [1.0; RING],
        }
    }

    fn level(&mut self, e: Energy, voice: bool, touch: bool) {
        self.ducking = if e.full < self.duck_floor {
            0
        } else {
            self.ducking.saturating_sub(1)
        };
        if self.watching == 0 {
            let mut before = Energy {
                high: FLOOR,
                full: FLOOR,
            };
            for k in 1..=self.ms.min(BEFORE) {
                let p = self.past[(self.ms - k) % HISTORY];
                before.high = before.high.max(p.high);
                before.full = before.full.max(p.full);
            }
            if self.ms > BEFORE && e.high > before.high * if touch { 6.3 } else { 16.0 } {
                self.watching = 1;
                self.peak = e.high;
                self.after = 0.0;
                self.before = before;
            }
        } else {
            self.watching += 1;
            if self.watching <= 3 {
                self.peak = self.peak.max(e.high);
            } else {
                self.after = self.after.max(e.high);
            }
            if self.after > self.peak / 6.0 {
                // A repeating burst or the start of a word.
                self.watching = 0;
            } else if self.watching > 12 {
                // During speech keep the voice audible. Between words also
                // suppress the low-frequency tail for up to 40 ms.
                let mut gain = if voice {
                    ((self.before.high * 4.0 / self.peak).sqrt() as f32).clamp(0.1, 1.0)
                } else {
                    0.03
                };
                // Speech detection can lag the beginning of a word. Protect
                // a vowel that becomes audible in the 5 ms after the tap.
                let nearby = (1..=4).fold(e.full, |peak, k| {
                    peak.max(self.past[self.ms.wrapping_sub(k) % HISTORY].full)
                });
                let voice = voice || nearby > 32768.0 * 32768.0 * 1e-4;
                if voice {
                    let floor = (0.5 * self.before.full.max(nearby) / self.peak).sqrt() as f32;
                    gain = gain.max(floor).min(1.0);
                }
                let end = if voice { self.watching - 4 } else { 0 };
                for k in end * self.step + 1..=(self.watching + 1) * self.step {
                    let t = &mut self.target[self.written.wrapping_sub(k) % RING];
                    *t = t.min(gain);
                }
                if !voice && e.full > self.before.full * 2.0 {
                    self.ducking = 40 - self.watching;
                    self.duck_floor = self.before.full * 2.0;
                }
                self.watching = 0;
            }
        }
        self.past[self.ms % HISTORY] = e;
        self.ms = self.ms.wrapping_add(1);
    }

    pub(super) fn process(&mut self, samples: &mut [f32], voice: bool, touch: bool) {
        let [b0, b1, a1, a2] = self.coeff;
        for sample in samples {
            let input = *sample as f64;
            let mut h = input;
            for s in &mut self.hp {
                let y = b0 * h + b1 * s[0] + b0 * s[1] - a1 * s[2] - a2 * s[3];
                *s = [h, s[0], y, s[2]];
                h = y;
            }
            let w = self.written % RING;
            self.samples[w] = *sample;
            self.target[w] = if self.ducking > 0 { 0.03 } else { 1.0 };
            self.written = self.written.wrapping_add(1);
            self.sum.high += h * h;
            self.sum.full += input * input;
            self.count += 1;
            if self.count == self.step {
                let n = self.step as f64;
                self.level(
                    Energy {
                        high: self.sum.high / n,
                        full: self.sum.full / n,
                    },
                    voice,
                    touch,
                );
                // Let the high-pass stages settle to zero before the silent
                // tail reaches subnormal values and slows the audio thread.
                if input == 0.0 && self.hp.iter().flatten().all(|v| v.abs() < 1e-100) {
                    self.hp = [[0.0; 4]; 2];
                }
                self.sum = Energy::default();
                self.count = 0;
            }
            // Hold back 15 ms so the detector can mark the entire burst.
            let r = (w + RING - 15 * self.step) % RING;
            let t = self.target[r];
            self.gain += (t - self.gain) * if t < self.gain { self.down } else { self.up };
            *sample = self.samples[r] * self.gain;
        }
    }
}
