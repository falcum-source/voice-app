// The microphone's sound chain (native/mic_chain.h) in Rust, called through native/mic_chain_rs.h. Same steps, same
// numbers and the same sound, sample for sample (native/test/run_rs.sh checks it against the C copy):
//   boost, equaliser, automatic volume (expander + leveller), compressor, limiter.
// The limiter keeps a monotonic queue of peaks above the ceiling. At 48 kHz this saves scanning
// 72 samples on every input sample.
//
// No dependencies on purpose: test/run_rs.sh builds this one file with rustc alone.

#![allow(clippy::missing_safety_doc)]

#[cfg(any(target_os = "windows", target_os = "linux"))]
#[path = "mic_level.rs"]
mod mic_level;

#[cfg(any(target_os = "windows", target_os = "linux"))]
#[path = "mic_settle.rs"]
mod mic_settle;

// The same native archive also supplies the GIF export worker on app builds.
#[cfg(not(target_arch = "wasm32"))]
#[path = "gif_palette.rs"]
mod gif_palette;

#[cfg(not(target_arch = "wasm32"))]
#[path = "mic_resample.rs"]
mod mic_resample;

#[cfg(not(target_arch = "wasm32"))]
#[path = "mic_declick.rs"]
mod mic_declick;

#[cfg(any(target_os = "ios", target_os = "linux", target_os = "macos"))]
#[path = "screen_echo.rs"]
mod screen_echo;

#[cfg(any(target_os = "android", target_os = "ios", target_os = "linux", target_os = "macos"))]
#[path = "screen_audio.rs"]
mod screen_audio;

pub const MAX_LOOKAHEAD: usize = 256;
const CEILING: f32 = 0.891; // -1 dB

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
#[repr(C)]
pub struct Biquad {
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

// Native cleanup uses the same biquad recurrence as the equalizer. Only skip
// digital silence if the filter has no history, so a fading tail always runs.
#[cfg(not(target_arch = "wasm32"))]
impl Biquad {
    fn empty(&self) -> bool {
        self.x1 == 0.0 && self.x2 == 0.0 && self.y1 == 0.0 && self.y2 == 0.0
    }
}

/// # Safety
/// Caller provides an initialized exclusive filter and a separate writable block.
#[cfg(not(target_arch = "wasm32"))]
#[no_mangle]
pub unsafe extern "C" fn mic_cut_rs(cut: &mut Biquad, x: *mut f32, n: usize) {
    if n == 0 { return; }
    let samples = std::slice::from_raw_parts_mut(x, n);
    if cut.empty() && samples.iter().all(|&v| v == 0.0) { return; }
    for sample in samples {
        *sample = cut.run(*sample);
    }
}

/// # Safety
/// Both filters, the readable block and the optional total must be disjoint.
#[cfg(not(target_arch = "wasm32"))]
#[no_mangle]
pub unsafe extern "C" fn mic_band_rs(
    low: &mut Biquad, high: &mut Biquad, x: *const f32, n: usize, all: *mut f64,
) -> f64 {
    let samples = if n == 0 { &[] } else { std::slice::from_raw_parts(x, n) };
    let mut total = 0.0;
    let mut voice = 0.0;
    if !(low.empty() && high.empty() && samples.iter().all(|&v| v == 0.0)) {
        for &sample in samples {
            let v = high.run(low.run(sample)) as f64;
            total += sample as f64 * sample as f64;
            voice += v * v;
        }
    }
    if let Some(all) = all.as_mut() { *all = total; }
    voice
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
    comp_slope: f32,
    comp_makeup: f32,
    comp_idle_gain: f32,
    gate_pow: f32,
    // limiter: the delay line, and a queue of (sample number, size) whose sizes only go down, front = the window's peak
    la: [f32; MAX_LOOKAHEAD],
    la_len: usize,
    la_pos: usize,
    peaks: [(u32, f32); MAX_LOOKAHEAD],
    peaks_head: usize,
    peaks_count: usize,
    n: u32,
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
            comp_slope: 0.0,
            comp_makeup: 0.0,
            comp_idle_gain: 1.0,
            gate_pow: 0.0,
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
        // These depend only on the controls. Below the compressor knee the gain is constant.
        let gate = db_to_lin(self.s.gate_db);
        self.gate_pow = gate * gate;
        self.comp_slope = 1.0 - 1.0 / self.s.comp_ratio;
        let makeup = -self.s.comp_threshold_db * self.comp_slope * 0.5;
        self.comp_makeup = if makeup > 12.0 { 12.0 } else { makeup };
        self.comp_idle_gain = db_to_lin(self.comp_makeup);
        self.low.set(0, 200.0, 0.707, self.s.eq_low_db, self.rate);
        self.mid.set(1, 2500.0, 0.9, self.s.eq_mid_db, self.rate);
        self.high.set(2, 6000.0, 0.707, self.s.eq_high_db, self.rate);
    }

    /// Only peaks above the ceiling can change the gain. Most microphone samples need
    /// no queue entry at all. The oldest entry is at most 256 samples old, even across wrap.
    #[inline(always)]
    fn push_peak(&mut self, a: f32) -> f32 {
        let n = self.n;
        self.n = n.wrapping_add(1);
        while self.peaks_count > 0 && n.wrapping_sub(self.peaks[self.peaks_head].0) >= self.la_len as u32 {
            self.peaks_head = (self.peaks_head + 1) % MAX_LOOKAHEAD;
            self.peaks_count -= 1;
        }
        if a <= CEILING || a.is_nan() {
            return if self.peaks_count == 0 { 0.0 } else { self.peaks[self.peaks_head].1 };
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
        let gate_pow = self.gate_pow;
        let voice_pow = gate_pow * 4.0; // 6 dB above the gate counts as talking, for the leveller
        let ceiling = CEILING;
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
                if over <= -3.0 {
                    x *= self.comp_idle_gain;
                } else {
                    let cut = if over < 3.0 {
                        self.comp_slope * (over + 3.0) * (over + 3.0) / 12.0
                    } else {
                        self.comp_slope * over
                    };
                    x *= db_to_lin(self.comp_makeup - cut);
                }
            }

            // Limiter: looks 1.5 ms ahead, so it turns down before a peak instead of clipping it.
            let out = self.la[self.la_pos];
            self.la[self.la_pos] = x;
            self.la_pos += 1;
            if self.la_pos == self.la_len {
                self.la_pos = 0;
            }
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

/// Reset the filters and delay line without allocating on the audio thread.
#[no_mangle]
pub unsafe extern "C" fn mic_chain_rs_reset(c: *mut MicChain, rate: f32, settings: *const MicChainSettings) {
    if let Some(chain) = c.as_mut() {
        let s = settings.as_ref().copied().unwrap_or(chain.s);
        *chain = MicChain::new(rate, chain.scale, &s);
    }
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

/// Replace the oldest 10 ms block with the input while applying the gate to the delayed output.
/// The caller alternates two slots for a 20 ms delay. No allocation or per-sample ring division.
///
/// # Safety
/// Both buffers must be distinct and writable for n floats.
#[no_mangle]
pub unsafe extern "C" fn mic_gate_rs_process(
    samples: *mut f32,
    delayed: *mut f32,
    n: i32,
    mut gain: f32,
    target: f32,
    attack: f32,
    release: f32,
) -> f32 {
    if n <= 0 || samples.is_null() || delayed.is_null() {
        return gain;
    }
    let input = std::slice::from_raw_parts_mut(samples, n as usize);
    let slot = std::slice::from_raw_parts_mut(delayed, n as usize);
    for (sample, old) in input.iter_mut().zip(slot) {
        gain += (target - gain) * if target > gain { attack } else { release };
        let out = *old * gain;
        *old = *sample;
        *sample = out;
    }
    gain
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn peaks_match_a_full_scan_even_across_counter_wrap() {
        for len in [1, 12, 24, 66, 72, 144, MAX_LOOKAHEAD] {
            let mut c = MicChain::new(48000.0, 32768.0, &MicChainSettings::default());
            c.la_len = len;
            c.n = u32::MAX - 300;
            let mut window = [0.0f32; MAX_LOOKAHEAD];
            for i in 0..4096 {
                let x = match i % 1024 {
                    0..=300 => 5.0 - (i % 1024) as f32 * 0.01,
                    301..=600 => CEILING,
                    601 => f32::NAN,
                    602..=900 => (i % 19) as f32 * 0.1,
                    _ => 0.0,
                };
                window[i % len] = x;
                let peak = window[..len].iter().copied().fold(0.0f32, f32::max);
                assert_eq!(c.push_peak(x), if peak > CEILING { peak } else { 0.0 });
            }
        }
    }
}
