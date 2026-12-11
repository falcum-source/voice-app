// The microphone's sound chain (native/mic_chain.h) in Rust, called through native/mic_chain_rs.h. Same steps, same
// numbers and the same sound, sample for sample (native/test/run_rs.sh checks it against the C copy):
//   boost, equaliser, automatic volume (expander + leveller), compressor, limiter.
// One difference in how it works, not in what it gives: the limiter keeps a running maximum of its look-ahead
// (a monotonic queue) instead of scanning all of it again for every sample (72 values at 48 kHz), so the chain does
// about a fifth of the work per sample.
//
// No dependencies on purpose: test/run_rs.sh builds this one file with rustc alone.

#![allow(clippy::missing_safety_doc)]

pub const MAX_LOOKAHEAD: usize = 256;

/// The same layout as MicChainSettings in mic_chain.h.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct MicChainSettings {
    pub boost: f32,
    pub eq: i32,
    pub eq_low_db: f32,
    pub eq_mid_db: f32,
    pub eq_high_db: f32,
    pub level: i32,
    pub level_target_db: f32,
    pub level_max_db: f32,
    pub gate_db: f32,
    pub comp: i32,
    pub comp_threshold_db: f32,
    pub comp_ratio: f32,
}

impl Default for MicChainSettings {
    fn default() -> Self {
        MicChainSettings {
            boost: 1.0,
            eq: 1,
            eq_low_db: -2.0,
            eq_mid_db: 2.0,
            eq_high_db: 1.0,
            level: 0,
            level_target_db: -20.0,
            level_max_db: 12.0,
            gate_db: -55.0,
            comp: 0,
            comp_threshold_db: -24.0,
            comp_ratio: 3.0,
        }
    }
}

fn clamp(v: f32, lo: f32, hi: f32) -> f32 {
    if v < lo {
        lo
    } else if v > hi {
        hi
    } else {
        v
    }
}
fn db_to_lin(db: f32) -> f32 {
    10.0f32.powf(db / 20.0)
}
fn coef(seconds: f32, rate: f32) -> f32 {
    1.0 - (-1.0 / (seconds * rate)).exp()
}

impl MicChainSettings {
    fn clean(&mut self) {
        self.boost = clamp(self.boost, 1.0, 5.0);
        self.eq_low_db = clamp(self.eq_low_db, -12.0, 12.0);
        self.eq_mid_db = clamp(self.eq_mid_db, -12.0, 12.0);
        self.eq_high_db = clamp(self.eq_high_db, -12.0, 12.0);
        self.level_target_db = clamp(self.level_target_db, -30.0, -12.0);
        self.level_max_db = clamp(self.level_max_db, 0.0, 24.0);
        self.gate_db = clamp(self.gate_db, -75.0, -35.0);
        self.comp_threshold_db = clamp(self.comp_threshold_db, -40.0, -6.0);
        self.comp_ratio = clamp(self.comp_ratio, 1.5, 10.0);
    }
}

#[derive(Default, Clone, Copy)]
struct Biquad {
    b0: f32,
    b1: f32,
    b2: f32,
    a1: f32,
    a2: f32,
    x1: f32,
    x2: f32,
    y1: f32,
    y2: f32,
}

impl Biquad {
    /// RBJ audio EQ cookbook filters. kind: 0 low shelf, 1 peak, 2 high shelf.
    fn set(&mut self, kind: i32, mut hz: f32, q: f32, db: f32, rate: f32) {
        let a = 10f64.powf(db as f64 / 40.0);
        if hz > rate * 0.45 {
            hz = rate * 0.45;
        }
        let w = 2.0 * std::f64::consts::PI * hz as f64 / rate as f64;
        let (cw, sw) = (w.cos(), w.sin());
        let (b0, b1, b2, a0, a1, a2);
        if kind == 1 {
            let alpha = sw / (2.0 * q as f64);
            b0 = 1.0 + alpha * a;
            b1 = -2.0 * cw;
            b2 = 1.0 - alpha * a;
            a0 = 1.0 + alpha / a;
            a1 = -2.0 * cw;
            a2 = 1.0 - alpha / a;
        } else {
            let alpha = sw / 2.0 * 2f64.sqrt(); // shelf slope 1
            let sa = 2.0 * a.sqrt() * alpha;
            if kind == 0 {
                b0 = a * ((a + 1.0) - (a - 1.0) * cw + sa);
                b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cw);
                b2 = a * ((a + 1.0) - (a - 1.0) * cw - sa);
                a0 = (a + 1.0) + (a - 1.0) * cw + sa;
                a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cw);
                a2 = (a + 1.0) + (a - 1.0) * cw - sa;
            } else {
                b0 = a * ((a + 1.0) + (a - 1.0) * cw + sa);
                b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cw);
                b2 = a * ((a + 1.0) + (a - 1.0) * cw - sa);
                a0 = (a + 1.0) - (a - 1.0) * cw + sa;
                a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cw);
                a2 = (a + 1.0) - (a - 1.0) * cw - sa;
            }
        }
        self.b0 = (b0 / a0) as f32;
        self.b1 = (b1 / a0) as f32;
        self.b2 = (b2 / a0) as f32;
        self.a1 = (a1 / a0) as f32;
        self.a2 = (a2 / a0) as f32;
    }

    #[inline(always)]
    fn run(&mut self, x: f32) -> f32 {
        let y = self.b0 * x + self.b1 * self.x1 + self.b2 * self.x2 - self.a1 * self.y1 - self.a2 * self.y2;
        self.x2 = self.x1;
        self.x1 = x;
        self.y2 = self.y1;
        self.y1 = y;
        y
    }
}

pub struct MicChain {
    s: MicChainSettings,
    rate: f32,
    scale: f32,
    low: Biquad,
    mid: Biquad,
    high: Biquad,
    exp_env: f32,
    exp_gain_db: f32,
    exp_hold: f32,
    lev_env: f32,
    lev_gain_db: f32,
    comp_env_db: f32,
    // limiter: the delay line, and a queue of (sample number, size) whose sizes only go down, front = the window's peak
    la: [f32; MAX_LOOKAHEAD],
    la_len: usize,
    la_pos: usize,
    peaks: [(u64, f32); MAX_LOOKAHEAD],
    peaks_head: usize,
    peaks_count: usize,
    n: u64,
    lim_gain: f32,
    k_exp_env: f32,
    k_exp_open: f32,
    k_exp_close: f32,
    k_lev_env: f32,
    k_comp_att: f32,
    k_comp_rel: f32,
    k_lim_att: f32,
    k_lim_rel: f32,
    exp_hold_samples: f32,
    lev_up_db: f32,
    lev_down_db: f32,
}

impl MicChain {
    /// Starts at [rate] Hz with [scale] as full scale (32768 for the voice engine's 16-bit values held as floats).
    pub fn new(rate: f32, scale: f32, s: &MicChainSettings) -> Self {
        let mut la_len = (rate * 0.0015) as i32;
        if la_len < 1 {
            la_len = 1;
        }
        let la_len = (la_len as usize).min(MAX_LOOKAHEAD);
        let mut c = MicChain {
            s: *s,
            rate,
            scale,
            low: Biquad::default(),
            mid: Biquad::default(),
            high: Biquad::default(),
            exp_env: 1e-9,
            exp_gain_db: 0.0,
            exp_hold: 0.0,
            lev_env: -1.0, // not measured yet
            lev_gain_db: 0.0,
            comp_env_db: -120.0,
            la: [0.0; MAX_LOOKAHEAD],
            la_len,
            la_pos: 0,
            peaks: [(0, 0.0); MAX_LOOKAHEAD],
            peaks_head: 0,
            peaks_count: 0,
            n: 0,
            lim_gain: 1.0,
            k_exp_env: coef(0.010, rate),
            k_exp_open: coef(0.002, rate),
            k_exp_close: coef(0.080, rate),
            k_lev_env: coef(0.400, rate),
            k_comp_att: coef(0.005, rate),
            k_comp_rel: coef(0.150, rate),
            k_lim_att: 1.0 - (-5.0 / la_len as f32).exp(), // all the way down within the look-ahead
            k_lim_rel: coef(0.080, rate),
            exp_hold_samples: 0.200 * rate,
            lev_up_db: 4.0 / rate,    // turns you up at most 4 dB a second
            lev_down_db: 12.0 / rate, // and down at most 12 dB a second
        };
        c.set(s);
        c
    }

    pub fn rate(&self) -> f32 {
        self.rate
    }

    /// New settings; the sound carries on without a click.
    pub fn set(&mut self, s: &MicChainSettings) {
        self.s = *s;
        self.s.clean();
        self.low.set(0, 200.0, 0.707, self.s.eq_low_db, self.rate);
        self.mid.set(1, 2500.0, 0.9, self.s.eq_mid_db, self.rate);
        self.high.set(2, 6000.0, 0.707, self.s.eq_high_db, self.rate);
    }

    /// The largest size in the look-ahead after [a] (the newest sample's) goes in. Zeros the window started with
    /// never count above a real sample, and NaN counts as 0, as in the C copy's scan.
    #[inline(always)]
    fn push_peak(&mut self, a: f32) -> f32 {
        let a = if a.is_nan() { 0.0 } else { a };
        let n = self.n;
        self.n += 1;
        // drop what left the window
        while self.peaks_count > 0 && self.peaks[self.peaks_head].0 + self.la_len as u64 <= n {
            self.peaks_head = (self.peaks_head + 1) % MAX_LOOKAHEAD;
            self.peaks_count -= 1;
        }
        // drop smaller ones before it: they can never be the peak again
        while self.peaks_count > 0 {
            let back = (self.peaks_head + self.peaks_count - 1) % MAX_LOOKAHEAD;
            if self.peaks[back].1 <= a {
                self.peaks_count -= 1;
            } else {
                break;
            }
        }
        let at = (self.peaks_head + self.peaks_count) % MAX_LOOKAHEAD;
        self.peaks[at] = (n, a);
        self.peaks_count += 1;
        self.peaks[self.peaks_head].1
    }

    /// Processes the samples in place (one channel).
    pub fn process(&mut self, samples: &mut [f32]) {
        let s = self.s;
        let inv = 1.0 / self.scale;
        let gate_pow = db_to_lin(s.gate_db) * db_to_lin(s.gate_db);
        let voice_pow = gate_pow * 4.0; // 6 dB above the gate counts as talking, for the leveller
        let ceiling = 0.891f32; // -1 dB
        for sample in samples.iter_mut() {
            let mut x = *sample * inv * s.boost;

            if s.eq != 0 {
                x = self.low.run(x);
                x = self.mid.run(x);
                x = self.high.run(x);
            }

            if s.level != 0 {
                // Expander: 1:4 below the gate, at most 30 dB down; opens fast, holds, then closes slowly.
                // The gate compares the sound as it came in (before the boost), so boosting doesn't open it for hiss.
                let p = x * x;
                self.exp_env += self.k_exp_env * (p / (s.boost * s.boost) - self.exp_env);
                let mut want = 0.0f32;
                if self.exp_env > gate_pow {
                    self.exp_hold = self.exp_hold_samples;
                } else if self.exp_hold > 0.0 {
                    self.exp_hold -= 1.0;
                } else {
                    let below = 10.0 * (self.exp_env + 1e-12).log10() - s.gate_db; // negative
                    want = if below * 3.0 < -30.0 { -30.0 } else { below * 3.0 };
                }
                let k = if want > self.exp_gain_db { self.k_exp_open } else { self.k_exp_close };
                self.exp_gain_db += k * (want - self.exp_gain_db);

                // Leveller: follows the loudness only while you talk, and moves the gain slowly towards the target.
                if self.exp_env > voice_pow {
                    self.lev_env = if self.lev_env < 0.0 { p } else { self.lev_env + self.k_lev_env * (p - self.lev_env) };
                    let level_db = 10.0 * (self.lev_env + 1e-12).log10();
                    let target = clamp(s.level_target_db - level_db, -12.0, s.level_max_db);
                    let step = target - self.lev_gain_db;
                    self.lev_gain_db += clamp(step, -self.lev_down_db, self.lev_up_db);
                }
                x *= db_to_lin(self.exp_gain_db + self.lev_gain_db);
            }

            if s.comp != 0 {
                // Compressor with a 6 dB soft knee, and half the gain it takes off loud sound given back.
                let a = x.abs();
                let in_db = 20.0 * (a + 1e-9).log10();
                let k = if in_db > self.comp_env_db { self.k_comp_att } else { self.k_comp_rel };
                self.comp_env_db += k * (in_db - self.comp_env_db);
                let over = self.comp_env_db - s.comp_threshold_db;
                let slope = 1.0 - 1.0 / s.comp_ratio;
                let cut = if over <= -3.0 {
                    0.0
                } else if over < 3.0 {
                    slope * (over + 3.0) * (over + 3.0) / 12.0
                } else {
                    slope * over
                };
                let makeup = -s.comp_threshold_db * slope * 0.5;
                x *= db_to_lin((if makeup > 12.0 { 12.0 } else { makeup }) - cut);
            }

            // Limiter: looks 1.5 ms ahead, so it turns down before a peak instead of clipping it.
            let out = self.la[self.la_pos];
            self.la[self.la_pos] = x;
            self.la_pos = (self.la_pos + 1) % self.la_len;
            let peak = self.push_peak(x.abs());
            let want = if peak > ceiling { ceiling / peak } else { 1.0 };
            let k = if want < self.lim_gain { self.k_lim_att } else { self.k_lim_rel };
            self.lim_gain += k * (want - self.lim_gain);
            let y = clamp(out * self.lim_gain, -ceiling, ceiling);
            *sample = y * self.scale;
        }
    }
}

// ---- C interface (native/mic_chain_rs.h) ----

#[no_mangle]
pub extern "C" fn mic_chain_rs_new(rate: f32, scale: f32, s: *const MicChainSettings) -> *mut MicChain {
    let s = if s.is_null() { MicChainSettings::default() } else { unsafe { *s } };
    Box::into_raw(Box::new(MicChain::new(rate, scale, &s)))
}

#[no_mangle]
pub unsafe extern "C" fn mic_chain_rs_set(c: *mut MicChain, s: *const MicChainSettings) {
    if let (Some(c), false) = (c.as_mut(), s.is_null()) {
        c.set(&*s);
    }
}

#[no_mangle]
pub unsafe extern "C" fn mic_chain_rs_rate(c: *const MicChain) -> f32 {
    c.as_ref().map_or(0.0, |c| c.rate())
}

#[no_mangle]
pub unsafe extern "C" fn mic_chain_rs_process(c: *mut MicChain, samples: *mut f32, n: i32) {
    if let Some(c) = c.as_mut() {
        if !samples.is_null() && n > 0 {
            c.process(std::slice::from_raw_parts_mut(samples, n as usize));
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn mic_chain_rs_free(c: *mut MicChain) {
    if !c.is_null() {
        drop(Box::from_raw(c));
    }
}
