//! One 10 ms microphone block at a time. The platform owns model loading
//! and hands us a borrowed 48 kHz DeepFilterNet model for this block only.
use crate::{declick::Declick, dfn_process, dfn_set_quiet, Dfn};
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
            Filter::new(false, 4000.0, rate),
        )
    }
    fn measure(&mut self, x: &[f32]) -> (f32, f64) {
        let (mut voice, mut all) = (0.0, 0.0);
        for &y in x {
            let v = self.1.run(self.0.run(y)) as f64;
            voice += v * v;
            all += y as f64 * y as f64;
        }
        (
            ((voice / x.len() as f64) as f32).sqrt(),
            if all > 0.0 { voice / all } else { 0.0 },
        )
    }
}

#[derive(Default)]
struct Gate {
    low: Filter,
    input: Band,
    output: Band,
    quiet: u32,
    above: u32,
    hold: u32,
    gain: f32,
    touch_gain: f32,
    attack: f32,
    release: f32,
    open_level: f32,
    close_level: f32,
    write: usize,
    voice_left: u32,
}

impl Gate {
    fn new(rate: f32) -> Self {
        Self {
            low: Filter::new(true, 120.0, rate as f64),
            input: Band::new(rate as f64),
            output: Band::new(rate as f64),
            attack: 1.0 - (-1.0 / (0.003 * rate)).exp(),
            release: 1.0 - (-1.0 / (0.06 * rate)).exp(),
            touch_gain: 1.0,
            ..Self::default()
        }
    }

    fn set_levels(&mut self, ios: bool, strong: bool) {
        let (open, close) = match (ios, strong) {
            (true, true) => (-40.0, -50.0),
            (true, false) | (false, true) => (-46.0, -54.0),
            (false, false) => (-54.0, -62.0),
        };
        self.open_level = 32768.0 * 10f32.powf(open / 20.0);
        self.close_level = 32768.0 * 10f32.powf(close / 20.0);
    }

    fn apply(&mut self, x: &mut [f32], ring: &mut [f32], vad: f32, strength: usize) {
        let (level, share) = self.output.measure(x);
        let voice = level > self.open_level
            && share > 0.4f32 as f64
            && vad >= [0.0, 0.0, 0.3, 0.5][strength];
        self.above = if voice {
            self.above.saturating_add(1)
        } else {
            0
        };
        // Three consecutive voice blocks open the gate. Hold for 300 ms.
        if (self.hold == 0 && self.above >= 3) || (self.hold > 0 && level > self.close_level) {
            self.hold = 30;
        } else {
            self.hold = self.hold.saturating_sub(1);
        }
        let target = if self.hold > 0 { 1.0 } else { 0.0 };
        // Read two blocks behind, so the start of the word gets through.
        let n = x.len();
        let read = (self.write + 1) % 3;
        for (i, s) in x.iter_mut().enumerate() {
            ring[self.write * n + i] = *s;
            self.gain += (target - self.gain)
                * if target > self.gain {
                    self.attack
                } else {
                    self.release
                };
            *s = ring[read * n + i] * self.gain;
        }
        self.write = read;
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

pub struct Cleanup {
    ios: bool,
    block: usize,
    strength: usize,
    gate: Gate,
    ring: [f32; 3 * MAX],
    declick: Declick,
    noise: *mut c_void,
    last: f32,
}

impl Drop for Cleanup {
    fn drop(&mut self) {
        if !self.noise.is_null() {
            unsafe { rnnoise_destroy(self.noise) }
        }
    }
}

impl Cleanup {
    fn configure(&mut self, n: usize, strength: usize, reset: bool, changed: bool) {
        let rate = n * 100;
        let restart = reset || self.block != n;
        if restart {
            self.gate = Gate::new(rate as f32);
            self.ring.fill(0.0);
        }
        if restart || changed || self.strength != strength {
            // iOS retains the declick delay across same-rate route resets.
            if strength == 3 && (self.strength != 3 || self.block != n || (reset && !self.ios)) {
                self.declick = Declick::new(rate);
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
        if self.block != n {
            self.last = 0.0;
            self.block = n;
        }
    }

    fn denoise(&mut self, x: &mut [f32], model: *mut Dfn, then_clean: bool, quiet: bool) -> f32 {
        let mut frame = [0.0; FRAME];
        let n = x.len();
        if n == FRAME {
            frame.copy_from_slice(x);
        } else {
            // Interpolate across the block boundary at the original rate.
            for (i, s) in frame.iter_mut().enumerate() {
                let at = (i + 1) as f32 * n as f32 / FRAME as f32 - 1.0;
                let k = at.floor() as isize;
                let a = if k < 0 { self.last } else { x[k as usize] };
                let b = x[((k + 1) as usize).min(n - 1)];
                *s = a + (b - a) * (at - k as f32);
            }
            self.last = x[n - 1];
        }
        let mut filtered = false;
        if !model.is_null() {
            // During quiet blocks keep the encoder current, but let RNNoise
            // hear the original input so the gate reacts to the next word.
            if !self.ios {
                dfn_set_quiet(model, quiet as i32);
            }
            let mut scaled = frame;
            for v in &mut scaled {
                *v *= 1.0 / 32768.0;
            }
            let ptr = scaled.as_mut_ptr();
            let snr = dfn_process(model, ptr, ptr);
            if !quiet && !snr.is_nan() {
                for (s, y) in frame.iter_mut().zip(scaled) {
                    *s = y * 32768.0;
                }
                filtered = true;
            }
        }
        let mut vad = 0.0;
        if !self.noise.is_null() {
            let mut listen;
            let ptr = if filtered && !then_clean {
                listen = frame;
                listen.as_mut_ptr()
            } else {
                frame.as_mut_ptr()
            };
            vad = unsafe { rnnoise_process_frame(self.noise, ptr, ptr) };
        }
        if n == FRAME {
            x.copy_from_slice(&frame);
        } else {
            for (k, s) in x.iter_mut().enumerate() {
                let a = k * FRAME / n;
                let b = (k + 1) * FRAME / n;
                *s = if b > a {
                    frame[a..b].iter().sum::<f32>() / (b - a) as f32
                } else {
                    frame[a]
                };
            }
        }
        vad
    }

    fn process(
        &mut self,
        x: &mut [f32],
        model: *mut Dfn,
        then_clean: bool,
        call: bool,
        touch: bool,
    ) {
        if !call {
            for s in &mut *x {
                *s = self.gate.low.run(*s);
            }
        }
        if self.strength == 3 {
            self.declick.process(x, self.gate.voice_left > 0, touch);
        }
        let g = &mut self.gate;
        let quiet = !self.ios
            && !model.is_null()
            && g.hold == 0
            && g.input.measure(x).0 < g.open_level * 0.5;
        g.quiet = if quiet { g.quiet.saturating_add(1) } else { 0 };
        let listen_only = g.quiet > 10;
        let vad = self.denoise(x, model, then_clean && !call, listen_only);
        let g = &mut self.gate;
        g.voice_left = if vad > 0.5 {
            20
        } else {
            g.voice_left.saturating_sub(1)
        };
        if !call {
            g.apply(x, &mut self.ring, vad, self.strength);
        } else if self.strength == 3 {
            g.touch(x, touch);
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
        ring: [0.0; 3 * MAX],
        declick: Declick::new(48000),
        noise: null_mut(),
        last: 0.0,
    }))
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
    then_clean: i32,
    call: i32,
    touch: i32,
) {
    if samples.is_null() || !(1..=MAX as i32).contains(&n) || !(1..=3).contains(&strength) {
        return;
    }
    if let Some(c) = c.as_mut() {
        c.configure(n as usize, strength as usize, reset != 0, changed != 0);
        c.process(
            std::slice::from_raw_parts_mut(samples, n as usize),
            model,
            then_clean != 0,
            call != 0,
            touch != 0,
        );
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
    ring: [[f32; MAX * 6]; 2],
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
            ring: [[0.0; MAX * 6]; 2],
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
                self.ring[c][self.write * self.block + i] = *s;
                gain += (target - gain) * self.step;
                *s = self.ring[c][(self.write + 1) % 6 * self.block + i] * gain;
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
        f.write = (f.write + 1) % 6;
    } else {
        f.gain = 1.0;
    }
}
