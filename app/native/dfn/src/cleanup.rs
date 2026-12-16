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
        self.confidence = if blocked { 0.0 } else { chance };
        let (voice, all) = self.output.energy(x);
        let upper: f64 = x
            .iter()
            .map(|&s| (self.upper_out.run(s) as f64).powi(2))
            .sum();
        let starting = self.frames < 20;
        self.frames = self.frames.saturating_add(1);
        if blocked {
            self.above = 0;
            self.hold = 0;
            self.speech = false;
            self.upper_survived = false;
            self.after_chime = 20;
            self.gain = 0.0;
            return;
        }

        // Even a steady fan can get a high speech score. Require some
        // surviving detail, a change in level or a strong voice band.
        let original = source.all;
        let mut quiet = input.all;
        let mut loud = input.all;
        for frame in &self.energy[1..] {
            quiet = quiet.min(frame.all);
            loud = loud.max(frame.all);
        }
        let detail = upper > source.upper * 0.16 && upper > all * 0.0063;
        let change = loud > quiet * 2.5 && voice > all * 0.52 && all > original * 0.4;
        let distinct = detail || change || voice > all * 0.7;
        let clear = all > original * 0.32
            || (chance >= 0.98 && all > original * 0.04)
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
        let speech = voice > (self.open_level as f64).powi(2) * x.len() as f64
            && voice > all * share
            && clear
            && distinct
            && chance >= threshold
            && (!starting || original > 0.0);
        self.above = if speech { (self.above + 1).min(4) } else { 0 };
        let onset = self.frames > 10 || voice > all * 0.8 || input.all > original * 4.0;
        let confirmed = !starting
            || if x.len() >= 160 && strength < 3 {
                chance >= 0.95
            } else {
                chance >= 0.99 && onset
            };
        // Open on a clear syllable as it arrives, using the detector's
        // existing lookahead. Be selective immediately after a speaker cue.
        let clear_start = speech && chance >= 0.99 && previous > 0.95 && upper > source.upper * 0.4;
        let past_cue = self.after_chime == 0
            || self.above >= 4
            || chance >= 0.99
            || previous >= 0.99
            || self.upper_survived
            || upper > source.upper * 0.5;
        self.upper_survived = upper > source.upper * 0.3;
        self.after_chime = self.after_chime.saturating_sub(1);
        let open = self.frames >= 5 && confirmed && past_cue && (self.above >= 2 || clear_start);
        self.speech = open
            || (self.hold > 0
                && present
                && voice > (self.close_level as f64).powi(2) * x.len() as f64
                && chance > 0.1);
        if self.speech {
            self.hold = HOLD_BLOCKS;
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
    fn call_start(&mut self, x: &mut [f32], residual: bool) {
        self.residual = if residual {
            5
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
    current_model: usize,
    relearning: bool,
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
            self.relearning = self.current_model != 0;
        }
        if restart || changed || self.strength != strength {
            // Clear the declicker and filter histories even for a same-rate
            // device switch. Do not replay samples from another microphone.
            if strength == 3 && (self.strength != 3 || restart) {
                self.declick = Declick::new(rate);
            }
            if n != FRAME {
                self.up.set_rate(n, FRAME);
                self.down.set_rate(FRAME, n);
            }
            self.gate.set_levels(self.ios, strength == 3);
            unsafe {
                if !self.noise.is_null() {
                    rnnoise_destroy(self.noise);
                }
                self.noise = rnnoise_create(null_mut());
            }
            self.strength = strength;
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
            // A close microphone can saturate DeepFilterNet, especially at
            // Bluetooth rates. Undo this scale before feeding RNNoise.
            let scale = match (self.block <= 240, low_latency) {
                (true, false) => 98304.0,
                (true, true) => 131072.0,
                (false, false) => 65536.0,
                (false, true) => 32768.0,
            };
            dfn_set_quiet(model, quiet as i32);
            filtered = process_mic_scaled(
                model,
                frame.as_mut_ptr(),
                (quiet || self.relearning) as i32,
                scale,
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
        // Keep a reused model learning the new room in the background,
        // waiting for a pause in speech before switching back to it.
        if call || model as usize != self.current_model || (g.frames >= 40 && !g.in_word()) {
            self.relearning = false;
        }
        self.current_model = model as usize;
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
                g.call_start(x, residual);
            } else {
                // Temporarily align RNNoise with the reused model's extra
                // frame, so switching at a pause can't repeat a syllable.
                if self.relearning {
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
        if !mostly_noise && (!gating || g.speech) {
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
        current_model: 0,
        relearning: false,
    }))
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
