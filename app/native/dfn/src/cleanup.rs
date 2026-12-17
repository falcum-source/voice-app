//! One 10 ms microphone block at a time. The platform owns model loading
//! and hands us a borrowed 48 kHz DeepFilterNet model for this block only.
use crate::{declick::Declick, dfn_set_quiet, process_mic_scaled, Dfn};
use std::ffi::c_void;
use std::ptr::null_mut;

const FRAME: usize = 480;
const MAX: usize = 960;
extern "C" {
    fn rnnoise_create(model: *mut c_void) -> *mut c_void;
    fn rnnoise_destroy(state: *mut c_void);
    fn rnnoise_process_frame(state: *mut c_void, out: *mut f32, input: *const f32) -> f32;
}

#[derive(Default)]
struct Filter {
    b0: f32,
    b1: f32,
    a1: f32,
    a2: f32,
    history: [f32; 4],
}

impl Filter {
    fn new(high: bool, hz: f64, rate: f64) -> Self {
        let w = std::f64::consts::TAU * hz / rate;
        let cw = w.cos();
        let alpha = w.sin() / (2.0 * std::f64::consts::FRAC_1_SQRT_2);
        let a = 1.0 + alpha;
        let b = if high { 1.0 + cw } else { 1.0 - cw };
        Self {
            b0: (b / 2.0 / a) as f32,
            b1: ((if high { -b } else { b }) / a) as f32,
            a1: (-2.0 * cw / a) as f32,
            a2: ((1.0 - alpha) / a) as f32,
            history: [0.0; 4],
        }
    }
    fn run(&mut self, x: f32) -> f32 {
        let [x1, x2, y1, y2] = self.history;
        let y = self.b0 * x + self.b1 * x1 + self.b0 * x2 - self.a1 * y1 - self.a2 * y2;
        // Avoid slow subnormal arithmetic after a device goes silent.
        let y = if y.abs() < 1e-18 { 0.0 } else { y };
        self.history = [x, x1, y, y1];
        y
    }
}

#[derive(Default)]
struct Band(Filter, Filter);
impl Band {
    fn new(rate: f64) -> Self {
        Self(
            Filter::new(true, 200.0, rate),
            Filter::new(false, 4000f64.min(rate * 0.45), rate),
        )
    }
    fn energy(&mut self, x: &[f32]) -> (f64, f64) {
        let (mut voice, mut all) = (0.0, 0.0);
        for &y in x {
            let v = self.1.run(self.0.run(y)) as f64;
            voice += v * v;
            all += y as f64 * y as f64;
        }
        (voice, all)
    }
}

// Compare the input and cleaned upper harmonics without buffering audio.
// Keep the thresholds and timing in sync with the C fallback in mic_gate.h.
#[derive(Clone, Copy, Default)]
struct Energy {
    all: f64,
    upper: f64,
}

impl Energy {
    fn measure(x: &[f32], high: &mut Filter) -> Self {
        let mut result = Self::default();
        for &sample in x {
            let upper = high.run(sample) as f64;
            result.upper += upper * upper;
            result.all += sample as f64 * sample as f64;
        }
        result
    }
}

const START_BLOCKS: u32 = 200;
const HOLD_BLOCKS: u32 = 30;
const RELEARN_BLOCKS: u32 = 40;
const COLD_HEADSET_BLOCKS: u32 = 80;

#[derive(Default)]
struct Gate {
    low: Filter,
    input: Band,
    output: Band,
    upper_in: Filter,
    upper_out: Filter,
    energy: [Energy; 5],
    confidence: f32,
    upper_survived: bool,
    varied: bool,
    steady: u8,
    silent: u8,
    fallback: u8,
    speech: bool,
    quiet: u32,
    frames: u32,
    after_chime: u32,
    above: u32,
    hold: u32,
    residual: u32,
    gain: f32,
    touch_gain: f32,
    attack: f32,
    release: f32,
    open_level: f32,
    close_level: f32,
    voice_left: u32,
    starting: bool,
}

impl Gate {
    fn new(rate: f32) -> Self {
        Self {
            low: Filter::new(true, 120.0, rate as f64),
            input: Band::new(rate as f64),
            output: Band::new(rate as f64),
            upper_in: Filter::new(true, 1000.0, rate as f64),
            upper_out: Filter::new(true, 1000.0, rate as f64),
            attack: 1.0 - (-1.0 / (0.003 * rate)).exp(),
            release: 1.0 - (-1.0 / (0.06 * rate)).exp(),
            touch_gain: 1.0,
            starting: true,
            ..Self::default()
        }
    }

    fn set_levels(&mut self, ios: bool, strong: bool) {
        let (open, close) = match (ios, strong) {
            (true, true) => (-40.0, -50.0),
            (false, true) => (-46.0, -54.0),
            (_, false) => (-54.0, -62.0),
        };
        self.open_level = 32768.0 * 10f32.powf(open / 20.0);
        self.close_level = 32768.0 * 10f32.powf(close / 20.0);
    }

    fn in_word(&self) -> bool {
        self.hold > HOLD_BLOCKS - 10
    }

    fn record(&mut self, energy: Energy) {
        self.energy.copy_within(0..4, 1);
        self.energy[0] = energy;
    }

    fn block(&mut self) {
        self.above = 0;
        self.hold = 0;
        self.speech = false;
        self.upper_survived = false;
        self.steady = 0;
        self.varied = false;
        self.after_chime = 20;
        self.confidence = 0.0;
        self.gain = 0.0;
    }

    // Some devices send digital zeros while muted or between routes. Let
    // pending audio drain, then skip the neural passes until the first
    // nonzero sample. Re-arm the gate when the device wakes up.
    fn idle(&mut self, energy: f64) -> bool {
        if energy != 0.0 {
            self.silent = 0;
            return false;
        }
        if self.silent < 50 {
            self.silent += 1;
            return false;
        }
        self.block();
        self.frames = 0;
        self.residual = 0;
        self.fallback = 0;
        self.starting = true;
        true
    }

    fn detect(
        &mut self,
        x: &[f32],
        input: Energy,
        delay: usize,
        chance: f32,
        strength: usize,
        blocked: bool,
    ) {
        let source = self.energy[delay - 1];
        self.record(input);
        let previous = self.confidence;
        let (voice, all) = self.output.energy(x);
        let upper: f64 = x
            .iter()
            .map(|&s| (self.upper_out.run(s) as f64).powi(2))
            .sum();
        let starting = self.frames < 20;
        self.frames = self.frames.saturating_add(1);
        let mut quiet = input.all;
        let mut loud = input.all;
        for frame in &self.energy[1..] {
            quiet = quiet.min(frame.all);
            loud = loud.max(frame.all);
        }
        // On overload, RNNoise suddenly hears the unfiltered room.
        // Observe two fresh frames and reject low-frequency jumps or
        // steady tones briefly, only when switching during a pause.
        let mut blocked = blocked;
        if self.fallback != 0 {
            self.fallback -= 1;
            let jump =
                self.fallback >= 5 && input.all > quiet * 16.0 && input.upper < input.all * 0.06;
            let tone = loud < quiet * 3.0 && input.upper < input.all * 0.01;
            blocked |= self.fallback >= 13 || jump || tone;
        }
        if blocked {
            self.block();
            return;
        }
        self.confidence = chance;
        let original = source.all;
        let detail = upper > source.upper * 0.16 && upper > all * 0.0063;
        let change = loud > quiet * 2.5 && voice > all * 0.52 && all > original * 0.4;
        // A quiet voice can lose upper harmonics in the filter at any rate.
        // Check for them at the mic after two very confident detections.
        let headset = x.len() <= 160 && strength >= 2;
        let narrowband = x.len() < 160 && strength == 2;
        let voiced = chance > 0.98 && previous > 0.98 && source.upper > original * 0.06;
        // A quiet word can lose absolute energy while retaining its
        // harmonics. Compare the share above 1 kHz, as in mic_gate.h.
        let soft_word = strength == 2
            && !starting
            && self.after_chime == 0
            && self.fallback == 0
            // Don't count the filter's tail after a steady motor unless
            // the microphone level also changed.
            && (self.steady < 10 || loud > quiet * 1.6)
            && chance >= 0.6
            && previous >= 0.6
            && voice > all * 0.5
            && all > original * 0.02
            && source.upper < original * 0.4
            && upper > all * 0.04
            && upper * original > source.upper * all * 0.25;
        let distinct = soft_word || detail || change || voiced || voice > all * 0.7;
        let clear = soft_word
            || all > original * 0.32
            || (chance >= 0.98 && all > original * if starting { 0.08 } else { 0.04 })
            || (voice > all * 0.85 && all > original * 0.08);
        let present = all > original * 0.2
            || upper > source.upper * 0.03
            || (chance >= 0.98 && all > original * 0.04);
        let threshold = if starting || self.after_chime > 0 {
            0.9
        } else {
            [0.0, 0.0, 0.3, 0.5][strength]
        };
        let share = if starting || strength >= 3 { 0.5 } else { 0.4 };
        let open_energy = (self.open_level as f64).powi(2) * x.len() as f64;
        let speech = voice > open_energy
            && voice > all * share
            && clear
            && distinct
            && chance >= threshold
            && (!starting || original > 0.0);
        self.above = if speech { (self.above + 1).min(4) } else { 0 };
        let onset = self.frames > 10 || voice > all * 0.85 || input.all > original * 4.0;
        // A narrowband headset may only give three 95% detections.
        let sustained =
            narrowband && self.above >= 3 && (onset || voice > all * 0.7 || loud > quiet * 2.5);
        let confirmed = !starting
            || (chance >= 0.99 && onset)
            || (chance >= 0.95 && ((x.len() >= 160 && strength < 3) || sustained));
        // Open on a clear syllable as it arrives, using the detector's
        // existing lookahead. Be selective immediately after a speaker cue.
        let low_tone = upper < all * 0.02;
        let retained = all > original * 0.7;
        let clear_highs = upper > source.upper * 0.4;
        let intact = clear_highs && all > original * 0.8;
        let rising = voiced && voice > all * 0.5 && all > original * 0.32 && input.all > original;
        let clear_start = speech
            && chance >= 0.99
            && previous > 0.95
            && (clear_highs || rising)
            && (!starting || !low_tone || intact || (change && retained));
        let past_cue = self.after_chime == 0
            || self.above >= 4
            || chance >= 0.99
            || previous >= 0.99
            || self.upper_survived
            || upper > source.upper * 0.5;
        // A motor can survive almost intact or gain brief harmonics when
        // switching models. Check for a steady low tone on both sides.
        let remnant = !detail && upper < all * 0.08 && (!onset || all < original * 0.32);
        let floor = (self.close_level as f64).powi(2) * x.len() as f64;
        if (low_tone || source.upper < original * 0.02)
            && loud <= quiet * if headset { 4.0 } else { 3.0 }
            && original > floor
        {
            self.steady = (self.steady + 1).min(10);
        } else {
            self.steady = 0;
        }
        let varied = (!low_tone && !remnant) || loud > quiet * 3.0 || retained;
        let motor = headset
            && source.upper < original * 0.04
            && upper < all * 0.015
            && (loud < quiet * 1.6 || (starting && chance < 0.98))
            && (!intact || voice > all * 0.5);
        // Reject steady hum after the filter has stripped the treble.
        // On narrowband routes allow a sustained vowel between model switches.
        let hum = (low_tone
            && ((starting && !retained && loud < quiet * 4.0)
                || (upper < source.upper * 0.125 && loud < quiet * 2.5)))
            || (!headset
                && upper < all * 0.04
                && voice < all * 0.7
                && !detail
                && loud < quiet * 1.6);
        let vowel = narrowband
            && self.fallback == 0
            && self.above >= 2
            && voice > all * 0.7
            && source.upper > original * 0.01
            && (detail || self.above >= 4);
        let narrow = motor
            || hum
            || self.steady >= 10
            || ((low_tone || remnant) && !intact && !vowel && !(onset && varied && self.varied));
        self.varied = varied;
        // A peak that has already fallen 6 dB at the microphone is often
        // a tap. Preserve sustained vowels, sibilants and confident words.
        let weak =
            strength >= 2 && chance < 0.7 && upper < all * 0.6 && input.all < open_energy * 25.0;
        let burst = loud > input.all * 3.0
            && self.above < 4
            && (weak || (!retained && chance < 0.99 && voice < all * 0.9));
        let transient = loud > input.all * 4.0
            && chance < 0.9
            && voice < all * 0.94
            && ((!clear_highs && !self.upper_survived)
                || (strength >= 2 && (previous > chance || loud > self.energy[4].all * 2.0)));
        let hiss = (self.frames <= 10 && upper >= all * 0.7 && chance < 0.99)
            || (strength >= 2 && chance < 0.65 && upper > all * 0.6 && voice < all * 0.95);
        self.upper_survived = upper > source.upper * 0.3;
        self.after_chime = self.after_chime.saturating_sub(1);
        let open = self.frames >= 5
            && confirmed
            && past_cue
            && !burst
            && !transient
            && !hiss
            && !narrow
            && (self.above >= 2 || clear_start);
        self.speech = open || (self.hold > 0 && present && voice > floor && chance > 0.1);
        if self.speech {
            self.hold = HOLD_BLOCKS;
            // As in mic_gate_update, end the overload guard on confirmed
            // speech. A low vowel in this word mustn't reset an open gate.
            self.fallback = 0;
        } else {
            self.hold = self.hold.saturating_sub(1);
        }
    }

    fn fade(&mut self, x: &mut [f32]) {
        let (target, step) = if self.hold > 0 {
            (1.0, self.attack)
        } else {
            (0.0, self.release)
        };
        for s in x {
            self.gain += (target - self.gain) * step;
            *s *= self.gain;
        }
        if self.gain < 1e-5 {
            self.gain = 0.0;
        }
    }

    // Apple's call mode has its own processing. Gate only at startup,
    // with no lookahead, and blend back to normal over at most 40 ms.
    fn call_start(&mut self, x: &mut [f32], residual: bool, fading_noise: bool) {
        self.residual = if residual || self.steady != 0 {
            5
        } else if self.residual == 1
            && self.gain == 0.0
            && fading_noise
            && energy(x) > 36.0 * x.len() as f64
        {
            // A warm model can leave faint hiss after the input drops below
            // the gate threshold. Keep the last closed block only while the
            // output still exceeds 6 PCM units RMS (about -75 dBFS).
            1
        } else {
            self.residual.saturating_sub(1)
        };
        if self.frames <= START_BLOCKS || (self.residual > 0 && self.gain == 0.0) {
            self.fade(x);
            return;
        }
        let step = 0.25 / x.len() as f32;
        for s in x {
            self.gain = (self.gain + step).min(1.0);
            *s *= self.gain;
        }
        self.starting = self.gain < 0.9999;
    }

    fn touch(&mut self, x: &mut [f32], touch: bool) {
        let target = if touch && self.voice_left == 0 {
            0.05
        } else {
            1.0
        };
        for s in x {
            self.touch_gain += (target - self.touch_gain)
                * if target < self.touch_gain {
                    self.attack
                } else {
                    self.release
                };
            *s *= self.touch_gain;
        }
        if (self.touch_gain - 1.0).abs() < 0.001 {
            self.touch_gain = 1.0;
        }
    }
}

// Windowed-sinc conversion for the 10 ms microphone pipeline. Match
// mic_resample.h on 32-bit Android, including history across frames.
// Only a device rate change needs to build the coefficients.
const TAPS: usize = 32;
const PHASES: usize = 32;

struct Converter {
    taps: [[f32; TAPS]; PHASES + 1],
    history: [f32; TAPS],
    cycle: usize,
}

impl Converter {
    fn new() -> Self {
        Self {
            taps: [[0.0; TAPS]; PHASES + 1],
            history: [0.0; TAPS],
            cycle: 0,
        }
    }

    fn set_rate(&mut self, from: usize, to: usize) {
        use std::f64::consts::PI;
        self.history.fill(0.0);
        let cutoff = if to < from {
            0.94 * to as f64 / from as f64
        } else {
            1.0
        };
        let (mut gcd, mut divisor) = (from, to);
        while divisor > 0 {
            (gcd, divisor) = (divisor, gcd % divisor);
        }
        let cycle = to / gcd;
        self.cycle = if cycle <= PHASES { cycle } else { 0 };
        let count = if self.cycle == 0 { PHASES + 1 } else { cycle };
        for (p, taps) in self.taps[..count].iter_mut().enumerate() {
            let offset = if self.cycle == 0 {
                p as f64 / PHASES as f64
            } else {
                (p * from % to) as f64 / to as f64
            };
            let mut sum = 0.0;
            for (k, tap) in taps.iter_mut().enumerate() {
                let x = k as f64 - (TAPS / 2 - 1) as f64 - offset;
                let angle = PI * cutoff * x;
                let sinc = if x == 0.0 { 1.0 } else { angle.sin() / angle };
                let window = 0.5 + 0.5 * (PI * x / (TAPS / 2) as f64).cos();
                *tap = (sinc * window) as f32;
                sum += *tap as f64;
            }
            for tap in taps {
                *tap /= sum as f32;
            }
        }
    }

    fn convert(&mut self, input: &[f32], output: &mut [f32]) {
        let from = input.len();
        let to = output.len();
        let mut edge = [0.0; TAPS * 2];
        let count = TAPS.min(from);
        edge[..TAPS].copy_from_slice(&self.history);
        edge[TAPS..TAPS + count].copy_from_slice(&input[..count]);
        for (i, out) in output.iter_mut().enumerate() {
            let pos = i * from;
            let end = pos / to;
            let samples = if end < TAPS {
                &edge[end + 1..]
            } else {
                &input[end + 1 - TAPS..]
            };
            let samples = &samples[..TAPS];
            let dot = |taps: &[f32; TAPS]| -> f32 {
                taps.iter()
                    .zip(samples)
                    .fold(0.0, |sum, (&t, &s)| sum + t * s)
            };
            *out = if self.cycle != 0 {
                dot(&self.taps[i % self.cycle])
            } else {
                let phase = (pos % to) * PHASES;
                let p = phase / to;
                let t = (phase % to) as f32 / to as f32;
                let a = dot(&self.taps[p]);
                a + t * (dot(&self.taps[p + 1]) - a)
            };
        }
        self.history.copy_from_slice(if from < TAPS {
            &edge[from..from + TAPS]
        } else {
            &input[from - TAPS..]
        });
    }
}

// Timing starts after setup, including any pass that is only warming up.
// Reserve 1.5 ms of a 10 ms block for the rest of capture. Fast blocks
// repay earlier overruns, and one scheduler stall cannot force a switch.
#[derive(Default)]
struct Budget {
    excess_us: u32,
    limited: bool,
}

impl Budget {
    fn record(&mut self, elapsed: std::time::Duration, speaking: bool) -> bool {
        if self.limited {
            return false;
        }
        let us = elapsed.as_micros().min(16_500) as u32;
        self.excess_us = (self.excess_us + us).saturating_sub(8_500);
        // Prefer a gap, but never let a long word build up unlimited lag.
        self.limited = self.excess_us >= if speaking { 120_000 } else { 48_000 };
        self.limited
    }
}

// Use more of the model's dynamic range for quiet headset microphones.
// Restore the gain of the frame *leaving* DeepFilterNet, one or three
// blocks behind its input. Only three gains are stored, no extra audio.
#[derive(Default)]
struct ModelScale([f32; 3]);

impl ModelScale {
    fn gains(&mut self, frame: &[f32; FRAME], narrow: bool, low_latency: bool) -> (f32, f32) {
        let base = match (narrow, low_latency) {
            (true, false) => 98304.0,
            (true, true) => 131072.0,
            (false, false) => 65536.0,
            (false, true) => {
                self.0 = [0.0; 3];
                return (32768.0, 32768.0);
            }
        };
        let peak = frame.iter().fold(0.0f32, |p, y| p.max(y.abs()));
        let last = self.0[2];
        // Allow a loud syllable through immediately, then recover slowly.
        let mut needed = base * (peak / 16384.0).clamp(0.125, 1.0);
        if low_latency {
            // Leave additional room for sustained noise on Bluetooth.
            let mut room = base * (peak / 4096.0).powi(2).min(1.0);
            if last > 0.0 {
                room = room.min(last * 1.1);
            }
            needed = needed.max(room);
        }
        let input = needed.max(last * 0.97);
        let previous = if low_latency { last } else { self.0[0] };
        self.0 = [self.0[1], last, input];
        (input, if previous > 0.0 { previous } else { input })
    }
}

pub struct Cleanup {
    ios: bool,
    block: usize,
    strength: usize,
    gate: Gate,
    pending: [f32; MAX],
    declick: Declick,
    noise: *mut c_void,
    up: Converter,
    down: Converter,
    budget: Budget,
    scale: ModelScale,
    current_model: usize,
    learn_until: u32,
}

impl Drop for Cleanup {
    fn drop(&mut self) {
        if !self.noise.is_null() {
            unsafe { rnnoise_destroy(self.noise) }
        }
    }
}

fn energy(samples: &[f32]) -> f64 {
    samples.iter().map(|&s| s as f64 * s as f64).sum()
}

struct Detection {
    vad: f32,
    filtered: bool,
    clean_energy: f64,
}

impl Cleanup {
    fn configure(&mut self, n: usize, strength: usize, reset: bool, changed: bool) {
        let rate = n * 100;
        let restart = reset || self.block != n;
        if restart {
            self.gate = Gate::new(rate as f32);
            self.pending.fill(0.0);
            self.learn_until = if self.current_model != 0 {
                RELEARN_BLOCKS
            } else {
                0
            };
        }
        if strength == 3 && (self.strength != 3 || restart) {
            self.declick = Declick::new(rate);
        }
        if restart || self.strength != strength {
            self.gate.set_levels(self.ios, strength == 3);
            self.strength = strength;
        }
        if restart || changed {
            self.budget = Budget::default();
            self.scale = ModelScale::default();
            if n != FRAME {
                self.up.set_rate(n, FRAME);
                self.down.set_rate(FRAME, n);
            }
            unsafe {
                if !self.noise.is_null() {
                    rnnoise_destroy(self.noise);
                }
                self.noise = rnnoise_create(null_mut());
            }
        }
        self.block = n;
    }

    fn denoise(
        &mut self,
        x: &mut [f32],
        model: *mut Dfn,
        low_latency: bool,
        call: bool,
        quiet: bool,
    ) -> Detection {
        // At the normal 48 kHz rate the model operates in place.
        if let Ok(frame) = <&mut [f32; FRAME]>::try_from(&mut *x) {
            return self.denoise_frame(frame, model, low_latency, call, quiet);
        }
        let mut frame = [0.0; FRAME];
        self.up.convert(x, &mut frame);
        let detection = self.denoise_frame(&mut frame, model, low_latency, call, quiet);
        self.down.convert(&frame, x);
        detection
    }

    fn denoise_frame(
        &mut self,
        frame: &mut [f32; FRAME],
        model: *mut Dfn,
        low_latency: bool,
        call: bool,
        quiet: bool,
    ) -> Detection {
        let mut filtered = false;
        if !model.is_null() {
            let (input_gain, output_gain) = self.scale.gains(frame, self.block <= 240, low_latency);
            dfn_set_quiet(model, quiet as i32);
            filtered = process_mic_scaled(
                model,
                frame.as_mut_ptr(),
                (quiet || self.learn_until != 0) as i32,
                input_gain,
                output_gain,
            ) != 0;
        }
        let mut vad = 0.0;
        let mut clean_energy = 0.0;
        if !self.noise.is_null() {
            // On Apple call routes, never stack a third noise removal
            // pass. Only the detector hears RNNoise's output.
            let mut listen;
            let source = if filtered && (!low_latency || call) {
                listen = *frame;
                &mut listen
            } else {
                frame
            };
            let ptr = source.as_mut_ptr();
            vad = unsafe { rnnoise_process_frame(self.noise, ptr, ptr) };
            if call && filtered {
                clean_energy = energy(source) * self.block as f64 / FRAME as f64;
            }
        }
        Detection {
            vad,
            filtered,
            clean_energy,
        }
    }

    fn process(
        &mut self,
        x: &mut [f32],
        model: *mut Dfn,
        low_latency: bool,
        call: bool,
        touch: bool,
        blocked: bool,
    ) -> f32 {
        if !call {
            for s in &mut *x {
                *s = self.gate.low.run(*s);
            }
        }
        if self.strength == 3 {
            self.declick.process(x, self.gate.voice_left > 0, touch);
        }
        let g = &mut self.gate;
        let input = if call && !g.starting {
            Energy {
                all: energy(x),
                upper: 0.0,
            }
        } else {
            Energy::measure(x, &mut g.upper_in)
        };
        if g.idle(input.all) {
            return 0.0;
        }
        // Feed a reused model real samples without sending the old room's
        // tail. Track the loaded model even while it is suspended for CPU
        // load. It still holds audio when a headset change resets the budget.
        if model as usize != self.current_model {
            self.current_model = model as usize;
            // A cold low-latency model can reject an entire soft first
            // word on a call-profile headset. Let RNNoise carry live audio
            // while the model learns the room, then change over in a gap.
            // A model downloaded mid-call mustn't restart this interval.
            self.learn_until = if self.ios
                && call
                && low_latency
                && self.strength == 2
                && x.len() <= 160
                && !model.is_null()
                && g.frames == 0
            {
                COLD_HEADSET_BLOCKS
            } else {
                0
            };
            self.scale = ModelScale::default();
        } else if self.learn_until != 0 && g.frames >= self.learn_until {
            // Give a quiet HFP onset enough time to separate from hiss.
            // A low tone alone mustn't delay switching the model back.
            let headset_onset = call
                && x.len() <= 160
                && g.frames < 2 * RELEARN_BLOCKS
                && g.confidence > 0.8
                && g.energy[0].upper > g.energy[0].all * 0.2;
            // In an established Apple call the startup gate has retired.
            // Its hold counter is frozen, so follow the live detector.
            let in_word = if call && !g.starting {
                g.voice_left > 10
            } else {
                g.in_word() || headset_onset
            };
            if !in_word {
                self.learn_until = 0;
            }
        }
        let model = if self.budget.limited {
            null_mut()
        } else {
            model
        };
        let quiet = !call
            && !model.is_null()
            && g.hold == 0
            && g.gain == 0.0
            && if self.ios {
                input.all < 0.49 * (g.open_level as f64).powi(2) * x.len() as f64
            } else {
                g.input.energy(x).0 < 0.25 * (g.open_level as f64).powi(2) * x.len() as f64
            };
        g.quiet = if quiet { g.quiet.saturating_add(1) } else { 0 };
        let listen_only = g.quiet > 10;
        let start = (!model.is_null()).then(std::time::Instant::now);
        let Detection {
            vad,
            filtered,
            clean_energy,
        } = self.denoise(x, model, low_latency, call, listen_only);
        let g = &mut self.gate;
        g.voice_left = if vad > 0.5 {
            20
        } else {
            g.voice_left.saturating_sub(1)
        };
        let switching = start.is_some_and(|t| self.budget.record(t.elapsed(), g.voice_left > 0));
        let gating = !call || g.starting;
        // Match the clean frame with its own input. During an Apple call
        // the copy heard by the detector trails the output by 20 ms.
        let delay = if !filtered {
            2
        } else if call && low_latency {
            1
        } else {
            3
        };
        let original = g.energy[delay - 1 + if call && filtered { 2 } else { 0 }].all;
        let mostly_noise = call && filtered && (original <= 0.0 || clean_energy < original * 0.10);
        let blocked = blocked || self.noise.is_null();
        if gating {
            let mut chance = vad;
            let mut residual = false;
            if call && g.hold == 0 {
                residual = original > (g.open_level as f64).powi(2) * x.len() as f64
                    && if filtered {
                        mostly_noise
                    } else {
                        energy(x) < original * 0.04
                    };
                if low_latency && filtered && (original <= 0.0 || clean_energy < original * 0.25) {
                    chance = 0.0;
                }
            }
            g.detect(x, input, delay, chance, self.strength, blocked);
            if call {
                // RNNoise hears a copy two frames behind the output. Only
                // trust a strong rejection when the live mic hasn't risen.
                let fading_noise = filtered
                    && vad < 0.1
                    && clean_energy < original * 0.01
                    && input.all <= original * 2.5;
                g.call_start(x, residual, fading_noise);
            } else {
                // Temporarily align RNNoise with the reused model's extra
                // frame, so switching at a pause can't repeat a syllable.
                if self.learn_until != 0 {
                    self.pending[..x.len()].swap_with_slice(x);
                }
                g.fade(x);
            }
        } else {
            g.record(input);
        }
        if call && self.strength == 3 {
            g.touch(x, touch);
        }
        if blocked {
            x.fill(0.0);
            return 0.0;
        }
        let speaking = !mostly_noise && (!gating || g.speech);
        // When shedding load, RNNoise hears the unfiltered room for the
        // first time. Guard this transition only during a genuine pause.
        if switching && filtered {
            if call
                && (g.voice_left == 0 || !speaking)
                && (!gating || (g.hold == 0 && g.gain == 0.0))
            {
                *g = Gate::new((self.block * 100) as f32);
                g.set_levels(self.ios, self.strength == 3);
            }
            if (!call || g.starting) && g.hold == 0 && g.gain == 0.0 {
                g.fallback = 15;
            }
        }
        if speaking {
            vad
        } else {
            0.0
        }
    }
}

#[no_mangle]
pub extern "C" fn mic_cleanup_new(ios: i32) -> *mut Cleanup {
    Box::into_raw(Box::new(Cleanup {
        ios: ios != 0,
        block: 0,
        strength: 0,
        gate: Gate::default(),
        pending: [0.0; MAX],
        declick: Declick::new(48000),
        noise: null_mut(),
        up: Converter::new(),
        down: Converter::new(),
        budget: Budget::default(),
        scale: ModelScale::default(),
        current_model: 0,
        learn_until: 0,
    }))
}

// Called on the processing thread immediately after a block.
#[no_mangle]
pub unsafe extern "C" fn mic_cleanup_limited(c: *const Cleanup) -> i32 {
    c.as_ref().is_some_and(|c| c.budget.limited) as i32
}

// Only the audio thread queries this before adopting a newly loaded model.
#[no_mangle]
pub unsafe extern "C" fn mic_cleanup_in_word(c: *const Cleanup) -> i32 {
    c.as_ref().is_some_and(|c| {
        if c.ios {
            c.gate.voice_left > 10
        } else {
            c.gate.in_word()
        }
    }) as i32
}

// Safety: a live, exclusively borrowed cleanup and n writable samples.
// The optional model must be exclusively borrowed and use 480-sample frames.
#[no_mangle]
pub unsafe extern "C" fn mic_cleanup_process(
    c: *mut Cleanup,
    samples: *mut f32,
    n: i32,
    strength: i32,
    reset: i32,
    changed: i32,
    model: *mut Dfn,
    low_latency: i32,
    call: i32,
    touch: i32,
    wait_for_chime: i32,
) -> f32 {
    if samples.is_null() || !(1..=MAX as i32).contains(&n) || !(1..=3).contains(&strength) {
        return 0.0;
    }
    if let Some(c) = c.as_mut() {
        c.configure(n as usize, strength as usize, reset != 0, changed != 0);
        c.process(
            std::slice::from_raw_parts_mut(samples, n as usize),
            model,
            low_latency != 0,
            call != 0,
            touch != 0,
            wait_for_chime != 0,
        )
    } else {
        0.0
    }
}

#[no_mangle]
pub unsafe extern "C" fn mic_cleanup_free(c: *mut Cleanup) {
    if !c.is_null() {
        drop(Box::from_raw(c));
    }
}

// iPhone-only fixes. Two low-pass stages reduce hiss. Holding back five
// blocks lets the UI report a button press before the chime is transmitted.
pub struct PhoneFixes {
    block: usize,
    filters: [[Filter; 2]; 2],
    ring: [[f32; MAX * 5]; 2],
    write: usize,
    gain: f32,
    step: f32,
    delaying: bool,
}

impl PhoneFixes {
    fn new() -> Self {
        Self {
            block: 0,
            filters: Default::default(),
            ring: [[0.0; MAX * 5]; 2],
            write: 0,
            gain: 1.0,
            step: 0.0,
            delaying: false,
        }
    }
    fn configure(&mut self, n: usize, reset: bool, delay: bool) {
        let changed = reset || n != self.block;
        if changed {
            self.block = n;
            let rate = (n * 100) as f64;
            for f in self.filters.iter_mut().flatten() {
                *f = Filter::new(false, 6500f64.min(rate * 0.45), rate);
            }
            self.gain = 1.0;
            self.step = 1.0 - (-1.0 / (0.005 * rate as f32)).exp();
        }
        if changed || (delay && !self.delaying) {
            for r in &mut self.ring {
                r.fill(0.0);
            }
            self.write = 0;
        }
        self.delaying = delay;
    }

    fn channel(&mut self, c: usize, x: &mut [f32], hiss: bool, mute: bool) -> f32 {
        let mut gain = self.gain;
        let target = if mute { 0.0 } else { 1.0 };
        let [first, second] = &mut self.filters[c];
        for (i, s) in x.iter_mut().enumerate() {
            if hiss {
                *s = second.run(first.run(*s));
            }
            if self.delaying {
                let delayed = std::mem::replace(&mut self.ring[c][self.write * self.block + i], *s);
                gain += (target - gain) * self.step;
                *s = delayed * gain;
            }
        }
        gain
    }
}

#[no_mangle]
pub extern "C" fn phone_fixes_new() -> *mut PhoneFixes {
    Box::into_raw(Box::new(PhoneFixes::new()))
}

#[no_mangle]
pub unsafe extern "C" fn phone_fixes_free(f: *mut PhoneFixes) {
    if !f.is_null() {
        drop(Box::from_raw(f));
    }
}

// Each non-null channel points to n writable samples, with exclusive access.
#[no_mangle]
pub unsafe extern "C" fn phone_fixes_process(
    f: *mut PhoneFixes,
    left: *mut f32,
    right: *mut f32,
    n: i32,
    reset: i32,
    hiss: i32,
    delay: i32,
    mute: i32,
) {
    let Some(f) = f.as_mut() else { return };
    if hiss == 0 && delay == 0 {
        f.delaying = false;
        return;
    }
    if left.is_null() || !(1..=MAX as i32).contains(&n) {
        return;
    }
    f.configure(n as usize, reset != 0, delay != 0);
    let mut gain = 1.0;
    for (c, p) in [left, right].into_iter().enumerate() {
        if !p.is_null() {
            gain = f.channel(
                c,
                std::slice::from_raw_parts_mut(p, n as usize),
                hiss != 0,
                mute != 0,
            );
        }
    }
    if f.delaying {
        f.gain = gain;
        f.write = (f.write + 1) % 5;
    } else {
        f.gain = 1.0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn fading_call_noise_cannot_start_a_new_wait_or_delay_speech() {
        for n in [80, 160, 480] {
            let mut gate = Gate::new((n * 100) as f32);
            gate.frames = START_BLOCKS + 1;
            gate.residual = 1;
            let mut frame = vec![12.0; n];
            gate.call_start(&mut frame, false, true);
            assert!(frame.iter().all(|&x| x == 0.0));
            assert_eq!(gate.residual, 1);

            // Confirmed speech opens with the normal attack even if the
            // delayed detector still sees the previous hiss.
            gate.hold = HOLD_BLOCKS;
            frame.fill(180.0);
            gate.call_start(&mut frame, false, true);
            assert!(gate.gain > 0.95 && frame[0] > 0.0);

            // No extension once the remaining noise is already quiet.
            gate.hold = 0;
            gate.gain = 0.0;
            gate.residual = 1;
            frame.fill(5.0);
            gate.call_start(&mut frame, false, true);
            assert_eq!(gate.residual, 0);
            frame.fill(20.0);
            for _ in 0..3 {
                gate.call_start(&mut frame, false, true);
            }
            assert!(!gate.starting);
        }
    }

    #[test]
    fn a_vowel_can_follow_speech_during_cpu_fallback() {
        let mut gate = Gate::new(16000.0);
        gate.set_levels(false, false);
        gate.frames = 40;
        gate.fallback = 15;
        // A bright onset turns into a low vowel at the same volume. The
        // mic is two frames ahead of the newly unfiltered RNNoise output.
        let tone = |hz: f32| -> [f32; 160] {
            std::array::from_fn(|i| {
                (std::f32::consts::TAU * hz * i as f32 / 16000.0).sin() * 1400.0
            })
        };
        let onset = tone(1400.0);
        let vowel = tone(200.0);
        for i in 0..15 {
            let raw = if i < 6 { &onset } else { &vowel };
            let input = Energy::measure(raw, &mut gate.upper_in);
            let mut output = if i < 8 { onset } else { vowel };
            gate.detect(&output, input, 2, 0.999, 2, false);
            gate.fade(&mut output);
            if i < 2 {
                assert_eq!(gate.gain, 0.0);
            } else if i >= 3 {
                assert!(gate.in_word() && gate.gain > 0.9, "cut off at frame {i}");
            }
        }
    }

    #[test]
    fn one_stall_recovers_and_persistent_overload_prefers_a_pause() {
        let mut budget = Budget::default();
        let slow = Duration::from_millis(100);
        assert!(!budget.record(slow, false));
        assert!(!budget.record(Duration::from_micros(500), false));
        assert_eq!(budget.excess_us, 0);
        for _ in 0..6 {
            assert!(!budget.record(slow, true));
        }
        assert!(budget.record(slow, false));
        assert!(!budget.record(slow, false));
        assert!(budget.limited);
        let mut budget = Budget::default();
        for _ in 0..14 {
            assert!(!budget.record(slow, true));
        }
        assert!(budget.record(slow, true));
    }

    #[test]
    fn model_gain_matches_the_delayed_syllable() {
        let mut scale = ModelScale::default();
        let mut frame = [0.0; FRAME];
        frame[0] = 100.0;
        let quiet = scale.gains(&frame, false, false).0;
        assert_eq!(quiet, 65536.0 / 8.0);
        frame[0] = 30000.0;
        assert_eq!(scale.gains(&frame, false, false).0, 65536.0);
        frame[0] = 100.0;
        assert!(scale.gains(&frame, false, false).0 > 0.9 * 65536.0);
        assert_eq!(scale.gains(&frame, false, false).1, quiet);
        assert_eq!(scale.gains(&frame, false, false).1, 65536.0);
        for _ in 0..100 {
            scale.gains(&frame, false, false);
        }
        assert_eq!(scale.gains(&frame, false, false).0, quiet);
    }

    #[test]
    fn quiet_headset_keeps_sensitivity_and_recovers_on_a_route_change() {
        let mut scale = ModelScale::default();
        let mut frame = [0.0; FRAME];
        let base = 131072.0;
        let soft = base / 8.0;
        assert_eq!(scale.gains(&frame, true, true).0, soft);
        frame[479] = -1200.0;
        assert_eq!(scale.gains(&frame, true, true).0, soft);
        frame[479] = -4096.0;
        assert_eq!(scale.gains(&frame, true, true), (base / 4.0, soft));
        for _ in 0..22 {
            scale.gains(&frame, true, true);
        }
        assert_eq!(scale.gains(&frame, true, true).0, base);
        frame[479] = 0.0;
        assert_eq!(scale.gains(&frame, true, true).1, base);
        assert_eq!(scale.gains(&frame, false, true), (32768.0, 32768.0));
        assert_eq!(scale.gains(&frame, true, true).0, soft);
        frame[479] = -30000.0;
        assert_eq!(scale.gains(&frame, true, true).0, base);
    }
}
