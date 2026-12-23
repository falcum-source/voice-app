//! Remove the call from ReplayKit's mix. See screen_echo.h for the audio
//! path. Playback publishes samples to two atomic rings. The mixer uses a
//! snapshot of the write position and never blocks the playback callback.
use std::sync::atomic::{
    AtomicU32, AtomicU64,
    Ordering::{Acquire, Relaxed, Release},
};

const RATE: usize = 48000;
const BLOCK: usize = 480;
const STEP: usize = 12;
const WINDOW: usize = 4096;
const LAGS: usize = 6000;
const TAPS: usize = 256;
const CENTER: usize = TAPS / 2;
const GIVE_UP: u32 = 6;

fn dot(a: &[f32], b: &[f32]) -> f32 {
    let mut s = [0.0; 4];
    for (x, y) in a.chunks_exact(4).zip(b.chunks_exact(4)) {
        for j in 0..4 {
            s[j] += x[j] * y[j];
        }
    }
    (s[0] + s[1]) + (s[2] + s[3])
}

fn energy(samples: &[f32]) -> f64 {
    samples.iter().map(|&x| x as f64 * x as f64).sum()
}

struct Stage {
    b0: f32,
    b1: f32,
    a1: f32,
    a2: f32,
    z: [f32; 2],
}
impl Stage {
    fn new(high: bool, hz: f64, q: f64) -> Self {
        let w = std::f64::consts::TAU * hz / RATE as f64;
        let c = w.cos();
        let alpha = w.sin() / (2.0 * q);
        let a = 1.0 + alpha;
        let b = if high { 1.0 + c } else { 1.0 - c };
        Self {
            b0: (b / 2.0 / a) as f32,
            b1: ((if high { -b } else { b }) / a) as f32,
            a1: (-2.0 * c / a) as f32,
            a2: ((1.0 - alpha) / a) as f32,
            z: [0.0; 2],
        }
    }
}

struct Band {
    stages: [Stage; 3],
    count: usize,
}
impl Band {
    fn new() -> Self {
        Self {
            stages: [
                Stage::new(true, 300.0, 0.7071),
                Stage::new(false, 1400.0, 0.5412),
                Stage::new(false, 1400.0, 1.3066),
            ],
            count: 0,
        }
    }
    fn push(&mut self, mut x: f32) -> Option<f32> {
        for f in &mut self.stages {
            let y = f.b0 * x + f.z[0];
            f.z = [f.b1 * x - f.a1 * y + f.z[1], f.b0 * x - f.a2 * y];
            x = y;
        }
        self.count += 1;
        if self.count < STEP {
            None
        } else {
            self.count = 0;
            Some(x)
        }
    }

    // At the end of each 10 ms block, let an inaudible tail settle to
    // zero. Otherwise the three filters can spend the rest of a quiet
    // call operating on subnormals, even before anyone shares a screen.
    fn finish_block(&mut self) {
        for f in &mut self.stages {
            if f.z[0].abs() < 1e-18 && f.z[1].abs() < 1e-18 {
                f.z = [0.0; 2];
            }
        }
    }
}

/// n zeros, straight from the allocator: writing them made all 1.4 MB of the
/// buffers here resident at every start of the app, though most starts never
/// share a screen. None when there's no memory for it.
///
/// SAFETY: T must be valid with all its bytes zero, and n above 0.
unsafe fn zeroed<T>(n: usize) -> Option<Vec<T>> {
    let layout = std::alloc::Layout::array::<T>(n).ok()?;
    let p = std::alloc::alloc_zeroed(layout) as *mut T;
    // Vec frees with this same layout: its length and capacity are both n.
    (!p.is_null()).then(|| Vec::from_raw_parts(p, n, n))
}

// Atomic samples also make a wrap safe if the consumer is suspended mid-read.
struct Ring(Vec<AtomicU32>);
impl Ring {
    fn new(n: usize) -> Option<Self> {
        // SAFETY: an AtomicU32 may be all zero bytes.
        Some(Self(unsafe { zeroed(n) }?))
    }
    fn put(&self, i: usize, x: f32) {
        self.0[i & (self.0.len() - 1)].store(x.to_bits(), Relaxed);
    }
    fn copy(&self, start: usize, out: &mut [f32]) {
        for (i, x) in out.iter_mut().enumerate() {
            *x = f32::from_bits(self.0[(start + i) & (self.0.len() - 1)].load(Relaxed));
        }
    }
}

struct Reference {
    full: Ring,
    low: Ring,
    written: AtomicU64,
    loud: AtomicU64,
}
// Linear interpolation at the shared file rate. Carry the fractional
// position and previous sample across consecutive WebRTC blocks.
#[repr(C)]
#[derive(Default)]
pub struct Resampler {
    phase: f64,
    last: f32,
}
impl Resampler {
    fn process(&mut self, x: &[f32], rate: i32, mut emit: impl FnMut(f32)) {
        let step = rate as f64 / RATE as f64;
        while self.phase < x.len() as f64 {
            let i = self.phase as usize;
            let a = if i == 0 { self.last } else { x[i - 1] };
            let v = a + (x[i] - a) * (self.phase - i as f64) as f32;
            emit(v);
            self.phase += step;
        }
        self.phase -= x.len() as f64;
        self.last = x[x.len() - 1];
    }
}

// StreamVoiceWriter owns state, writes to the app group ring, then
// publishes the returned count with a release store.
#[no_mangle]
pub unsafe extern "C" fn stream_voice_write(
    state: *mut Resampler,
    ring: *mut f32,
    mut written: u64,
    x: *const f32,
    frames: i32,
) -> u64 {
    if state.is_null() || ring.is_null() || x.is_null() || !(1..=960).contains(&frames) {
        return written;
    }
    let input = std::slice::from_raw_parts(x, frames as usize);
    (*state).process(input, frames * 100, |v| {
        ring.add((written % RATE as u64) as usize).write(v);
        written = written.wrapping_add(1);
    });
    written
}

struct Writer {
    band: Band,
    resampler: Resampler,
}
impl Writer {
    fn play(&mut self, r: &Reference, x: &[f32], rate: i32) {
        let mut w = r.written.load(Relaxed);
        let mut loud = 0;
        self.resampler.process(x, rate, |v| {
            r.full.put(w as usize, v);
            if let Some(low) = self.band.push(v) {
                r.low.put(w as usize / STEP, low);
                if low.abs() > 100.0 {
                    loud = w;
                }
            }
            w += 1;
        });
        self.band.finish_block();
        if loud != 0 {
            r.loud.store(loud, Relaxed);
        }
        r.written.store(w, Release);
    }
}

struct Search {
    band: Band,
    low: [f32; WINDOW],
    // Every sample since the start. This is also the place in time, so it never goes back.
    count: usize,
    // The samples before this one have the timing from before a lost packet.
    fresh: usize,
    scan: [f32; WINDOW],
    first: i64,
    energy: f64,
    lag: usize,
    budget: f32,
    best: Option<(usize, f32)>,
    last: Option<(usize, f32)>,
    empty: u32,
}
impl Search {
    fn new() -> Self {
        Self {
            band: Band::new(),
            low: [0.0; WINDOW],
            count: 0,
            fresh: 0,
            scan: [0.0; WINDOW],
            first: 0,
            energy: 0.0,
            lag: LAGS,
            budget: 0.0,
            best: None,
            last: None,
            empty: 0,
        }
    }
    fn push(&mut self, x: &[f32]) {
        for &v in x {
            if let Some(low) = self.band.push(v) {
                self.low[self.count % WINDOW] = low;
                self.count += 1;
            }
        }
        self.band.finish_block();
    }
    // Search a second of voice-band audio at 4 kHz. Only copy the
    // overlapping reference windows once per group of candidate delays.
    fn look(&mut self, r: &Reference, played: i64, anchor: i64, n: usize) -> Option<(i64, f32)> {
        if self.lag == LAGS {
            let loud = r.loud.load(Relaxed) as i64;
            if self.count < self.fresh + WINDOW
                || loud == 0
                || played > loud + ((LAGS + WINDOW + WINDOW / 2) * STEP) as i64
            {
                return None;
            }
            self.first = (self.count - WINDOW) as i64 + anchor.div_euclid(STEP as i64);
            if self.first < LAGS as i64 {
                return None;
            }
            for (i, x) in self.scan.iter_mut().enumerate() {
                *x = self.low[(self.count + i) % WINDOW];
            }
            self.energy = energy(&self.scan);
            if self.energy < (WINDOW * 100) as f64 {
                return None;
            }
            self.lag = 0;
            self.best = None;
        }
        const BATCH: usize = 48;
        self.budget += n as f32 * (BATCH as f32 / BLOCK as f32);
        let todo = (self.budget as usize).min(BATCH);
        self.budget -= todo as f32;
        let start = self.lag;
        self.lag = (start + todo).min(LAGS);
        let have = played / STEP as i64;
        let first = start.max((self.first + WINDOW as i64 - have).max(0) as usize);
        let end = self
            .lag
            .min((self.first - have + r.low.0.len() as i64 - 64 + 1).max(0) as usize);
        if first < end {
            let mut buf = [0.0; WINDOW + BATCH];
            r.low.copy(
                self.first as usize + 1 - end,
                &mut buf[..WINDOW + end - first - 1],
            );
            let mut power = 0.0;
            for lag in first..end {
                let p = &buf[end - 1 - lag..];
                if lag == first {
                    power = energy(&p[..WINDOW]);
                } else {
                    power = (power
                        + (p[0] as f64 * p[0] as f64 - p[WINDOW] as f64 * p[WINDOW] as f64))
                        .max(0.0);
                }
                if power < (WINDOW * 900) as f64 {
                    continue;
                }
                let score =
                    dot(&self.scan, &p[..WINDOW]).abs() / (self.energy * power).sqrt() as f32;
                if score > self.best.map_or(0.0, |v| v.1) {
                    self.best = Some((lag, score));
                }
            }
        }
        if self.lag != LAGS {
            return None;
        }
        let (lag, score) = self.best?;
        let repeated = self
            .last
            .is_some_and(|(prev, s)| s >= 0.1 && prev.abs_diff(lag) <= 4);
        self.last = self.best;
        if score < 0.1 {
            self.empty = self.empty.saturating_add(1);
        }
        if score >= 0.2 || (repeated && score >= 0.1) {
            Some((
                (lag * STEP) as i64 + anchor.rem_euclid(STEP as i64),
                (score * score).min(1.0),
            ))
        } else {
            None
        }
    }
}

#[derive(Default)]
struct Watch {
    gain: f64,
    power: f64,
    count: usize,
}
struct Filter {
    delay: i64,
    share: f32,
    h: [f32; TAPS],
    learned: f64,
    watch: Watch,
    bad: bool,
}
impl Filter {
    fn new(delay: i64, share: f32) -> Self {
        Self {
            delay,
            share,
            h: [0.0; TAPS],
            learned: 0.0,
            watch: Watch::default(),
            bad: false,
        }
    }
    // Return the estimated echo and residual energies. A negative result
    // means the current delay no longer describes the loudspeaker path.
    fn subtract(&mut self, buf: &[f32], x: &mut [f32], left: &mut f32) -> Option<(f64, f64)> {
        let mut power = dot(&buf[..TAPS], &buf[..TAPS]);
        let quiet = (TAPS * 10000) as f32;
        let top = self.share.clamp(0.02, 0.3);
        let bottom = (0.006 * self.share).clamp(0.0003, 0.001);
        let (mut guess_sum, mut out_sum) = (0.0, 0.0);
        for (i, s) in x.iter_mut().enumerate() {
            let b = &buf[i..i + TAPS];
            let guess = dot(&self.h, b);
            let out = *s - guess;
            if !out.is_finite() {
                return None;
            }
            if power > quiet {
                let mu = ((2.0 * TAPS as f64 / (self.learned + 1.0)) as f32).clamp(bottom, top);
                let g = mu * out / (power + 2.0 * TAPS as f32 * *left + quiet * 0.25);
                for (h, v) in self.h.iter_mut().zip(b) {
                    *h += g * v;
                }
                self.learned += 1.0;
                self.watch.gain += guess as f64 * (guess - 2.0 * *s) as f64;
                self.watch.power += guess as f64 * guess as f64;
                self.watch.count += 1;
            }
            *s = out;
            guess_sum += guess as f64 * guess as f64;
            out_sum += out as f64 * out as f64;
            *left += (out * out - *left) * (1.0 / 2400.0);
            power = (power + (buf[i + TAPS] * buf[i + TAPS] - buf[i] * buf[i])).max(0.0);
        }
        if self.watch.count >= RATE && !self.check() {
            return None;
        }
        Some((guess_sum, out_sum))
    }
    // A lost ReplayKit packet shifts the alignment by much more than the
    // filter's 5 ms span. Don't wait for the next one-second scan to finish.
    // Compare high-passed audio around the strongest tap before subtraction.
    // The short search can move a known path, never establish one on its own.
    fn track(
        &mut self,
        r: &Reference,
        played: i64,
        position: i64,
        x: &[f32],
        packet: usize,
    ) -> bool {
        const RANGE: usize = 2400;
        const STRIDE: usize = 4;
        const N: usize = BLOCK / STRIDE - 1;
        if x.len() < BLOCK || self.learned < 2400.0 {
            return false;
        }
        let (mut peak, mut most) = (CENTER, 0.0);
        for (i, h) in self.h.iter().enumerate() {
            if h.abs() > most {
                most = h.abs();
                peak = i;
            }
        }
        if most < 0.015 {
            return false;
        }
        let expected = position - self.delay + peak as i64 - CENTER as i64;
        if expected < (RANGE as i64).max(played - r.full.0.len() as i64 + 4096) {
            return false;
        }
        let start = expected - RANGE as i64;
        let available = (played - start).clamp(0, (2 * RANGE + BLOCK) as i64) as usize;
        if available < RANGE + BLOCK {
            return false;
        }
        let mut signal = [0.0; N];
        for i in 0..N {
            signal[i] = x[(i + 1) * STRIDE] - x[i * STRIDE];
        }
        let input = energy(&signal) as f32;
        if input < (N * 900) as f32 {
            return false;
        }
        let mut reference = [0.0; 2 * RANGE + BLOCK];
        r.full.copy(start as usize, &mut reference[..available]);
        let score = |offset: usize| {
            let b = &reference[offset..offset + BLOCK];
            let mut cross = 0.0;
            let mut power = 0.0;
            for i in 0..N {
                let v = b[(i + 1) * STRIDE] - b[i * STRIDE];
                cross += signal[i] * v;
                power += v * v;
            }
            if power < (N * 900) as f32 {
                0.0
            } else {
                cross * self.h[peak].signum() / (input * power).sqrt()
            }
        };
        // Nearby peaks are ordinary clock drift within the adaptive filter.
        let here = (RANGE - 16..=RANGE + 16)
            .filter(|&i| i + BLOCK <= available)
            .map(score)
            .fold(0.0f32, f32::max);
        if here > 0.72 {
            return false;
        }
        // A callback can deliver several packets. Test a single missing
        // packet at the smallest observed size, allowing for resampling.
        let mut best = here;
        let mut at = RANGE;
        for shift in packet.saturating_sub(1)..=(packet + 1).min(RANGE) {
            let offset = RANGE + shift;
            if offset + BLOCK <= available {
                let s = score(offset);
                if s > best {
                    best = s;
                    at = offset;
                }
            }
        }
        if best < 0.58 || best < here + 0.32 {
            return false;
        }
        self.delay += RANGE as i64 - at as i64;
        self.watch = Watch::default();
        self.bad = false;
        true
    }
    fn check(&mut self) -> bool {
        let w = std::mem::take(&mut self.watch);
        if w.power <= 0.0 {
            return true;
        }
        if w.gain > 0.5 * w.power || (w.gain > 0.0 && self.bad) {
            return false;
        }
        self.bad = w.gain > 0.0;
        if -w.gain > 1.6 * w.power {
            self.learned = 0.0;
        }
        let (mut peak, mut most) = (CENTER, 0.0);
        for (i, h) in self.h.iter().enumerate() {
            if h.abs() > most {
                most = h.abs();
                peak = i;
            }
        }
        if most > 0.02 && peak.abs_diff(CENTER) > 48 {
            let shift = CENTER as i64 - peak as i64;
            if shift > 0 {
                self.h.rotate_right(shift as usize);
                self.h[..shift as usize].fill(0.0);
            } else {
                self.h.rotate_left((-shift) as usize);
                self.h[TAPS - (-shift) as usize..].fill(0.0);
            }
            self.delay += shift;
        }
        true
    }
}

#[derive(Default)]
struct Totals {
    protected: i32,
    before: f64,
    after: f64,
    voiced: u64,
    down: u64,
    seen: u64,
}

struct Mixer {
    anchor: Option<i64>,
    skew: f64,
    recent: f64,
    packet: usize,
    seen: i64,
    apart: i32,
    search: Search,
    filter: Option<Filter>,
    left: f32,
    gain: f32,
    locks: i32,
    lost: i32,
    totals: Totals,
}

impl Mixer {
    fn new() -> Self {
        Self {
            anchor: None,
            skew: 0.0,
            recent: 0.0,
            packet: usize::MAX,
            seen: 0,
            apart: 0,
            search: Search::new(),
            filter: None,
            left: 0.0,
            gain: 1.0,
            locks: 0,
            lost: 0,
            totals: Totals::default(),
        }
    }
    fn found(&mut self, delay: i64, share: f32) {
        if let Some(f) = &mut self.filter {
            if f.delay.abs_diff(delay) < (TAPS * 3 / 8) as u64 {
                f.share = 0.5 * f.share + 0.5 * share;
                return;
            }
        }
        self.search.empty = 0;
        self.filter = Some(Filter::new(delay, share));
        self.locks += 1;
    }
    fn take(
        &mut self,
        r: &Reference,
        played: i64,
        position: i64,
        x: &mut [f32],
    ) -> Option<(f64, f64)> {
        let f = self.filter.as_mut()?;
        let first = position - f.delay - CENTER as i64;
        let need = x.len() + TAPS;
        if first < 0
            || first + need as i64 > played
            || first < played - (r.full.0.len() - 4096) as i64
        {
            return None;
        }
        let mut buf = [0.0; BLOCK + TAPS];
        r.full.copy(first as usize, &mut buf[..need]);
        let result = f.subtract(&buf, x, &mut self.left);
        if result.is_none() {
            self.filter = None;
            self.search.empty = 0;
            self.lost += 1;
        }
        result
    }
    fn clean(&mut self, r: &Reference, x: &mut [f32], mut gains: Option<&mut [f32]>) {
        let played = r.written.load(Acquire) as i64;
        let mut anchor = *self
            .anchor
            .get_or_insert(played - self.seen - x.len() as i64);
        self.packet = self.packet.min(x.len());
        let late = (played - self.seen - anchor - x.len() as i64) as f64 - self.skew;
        self.skew += late * 0.025;
        self.recent += (late - self.recent) * 0.3;
        if let Some(f) = &mut self.filter {
            let previous = f.delay;
            if self.recent > self.packet as f64 * 0.48
                && f.track(r, played, self.seen + anchor, x, self.packet)
            {
                anchor += previous - f.delay;
                self.recent = 0.0;
                self.anchor = Some(anchor);
                f.delay = previous;
                // Invalidate comparisons that straddle the timing change.
                self.search.lag = LAGS;
                self.search.fresh = self.search.count;
                self.search.last = None;
                self.locks += 1;
            }
        }
        for (index, chunk) in x.chunks_mut(BLOCK).enumerate() {
            self.search.push(chunk);
            let before = energy(chunk);
            let result = self.take(r, played, self.seen + anchor, chunk);
            let loud = r.loud.load(Relaxed) as i64;
            let voiced = loud != 0 && played <= loud + (LAGS * STEP + RATE / 4) as i64;
            let mut target = 1.0;
            if voiced {
                let ready = self
                    .filter
                    .as_ref()
                    .is_some_and(|f| f.learned >= RATE as f64 / 2.0);
                if let Some((guess, left)) = result.filter(|_| ready) {
                    let total = left + 0.1f32 as f64 * guess;
                    if total > 0.0 {
                        let ratio = left / total;
                        target = (ratio * ratio) as f32;
                    }
                } else if self.filter.is_some() || self.search.empty < GIVE_UP {
                    target = 0.0;
                }
                // Keep the initial voice out while learning. The old -26 dB
                // floor was still audible in quiet screen recordings.
                target = target.max(0.003);
                self.totals.voiced += chunk.len() as u64;
                self.totals.before += before;
            }
            for (i, s) in chunk.iter_mut().enumerate() {
                self.gain += (target - self.gain)
                    * if target < self.gain {
                        1.0 / 48.0
                    } else {
                        // Restore game audio between syllables in 85 ms
                        // at 48 kHz. Keep the 1 ms attack for voice onset.
                        1.0 / 4080.0
                    };
                *s *= self.gain;
                if let Some(g) = &mut gains {
                    g[index * BLOCK + i] = self.gain;
                }
            }
            if voiced {
                self.totals.after += energy(chunk);
                if self.gain < 0.5 {
                    self.totals.down += chunk.len() as u64;
                }
            }
            self.totals.seen += chunk.len() as u64;
            self.seen += chunk.len() as i64;
            if let Some((delay, share)) = self.search.look(r, played, anchor, chunk.len()) {
                self.found(delay, share);
            }
        }
        self.apart = if (played - self.seen - anchor).abs() > 7200 {
            self.apart.saturating_add(1)
        } else {
            0
        };
    }
}

// The app group file persists across broadcasts. Only mix samples published
// after start(), even when the previous session ended mid-packet.
struct Stream {
    storage: Vec<f32>,
    start: u64,
    written: u64,
    read: Option<f64>,
    last_loud: u64,
    quiet_blocks: u32,
    last_played: u64,
    stalled: u32,
    hold: u32,
}
impl Stream {
    fn new() -> Option<Self> {
        Some(Self {
            // SAFETY: an f32 may be all zero bytes.
            storage: unsafe { zeroed(RATE + RATE / 2) }?,
            start: 0,
            written: 0,
            read: None,
            last_loud: 0,
            quiet_blocks: u32::MAX,
            last_played: 0,
            stalled: 0,
            hold: 0,
        })
    }

    fn start(&mut self, written: u64) {
        self.start = written;
        self.written = written;
        self.read = None;
    }

    // If LiveKit reports a remote speaker but there is no corresponding
    // playback signal, we cannot subtract their voice. Discard screen audio
    // only, including delayed ReplayKit packets after the speaker stops.
    fn protect(&mut self, reference: &Reference, speaking: bool) -> bool {
        let played = reference.written.load(Acquire);
        let loud = reference.loud.load(Relaxed);
        if played == self.last_played {
            self.stalled = self.stalled.saturating_add(1);
        } else {
            self.last_played = played;
            self.stalled = 0;
        }
        if self.last_loud != loud {
            self.last_loud = loud;
            self.quiet_blocks = 0;
            self.hold = 0;
        } else {
            self.quiet_blocks = self.quiet_blocks.saturating_add(1);
        }
        // Ordinary pauses between words must not reset a learned filter.
        // Allow 1.5 s of silence when render callbacks are still arriving.
        if speaking && (self.quiet_blocks >= 150 || self.stalled >= 25) {
            self.hold = 150;
        }
        if self.hold == 0 {
            return false;
        }
        self.hold -= 1;
        true
    }

    // Copy only slots published by the extension. Take one contiguous
    // snapshot so wrapping the ring never looks like a short packet.
    unsafe fn push(&mut self, source: *const f32, written: u64, m: &mut Mixer, r: &Reference) {
        let n = (written - self.written) as usize;
        let (clean, scratch) = self.storage.split_at_mut(RATE);
        let x = &mut scratch[..n];
        let at = (self.written % RATE as u64) as usize;
        let first = n.min(RATE - at);
        std::ptr::copy_nonoverlapping(source.add(at), x.as_mut_ptr(), first);
        std::ptr::copy_nonoverlapping(source, x.as_mut_ptr().add(first), n - first);
        m.clean(r, x, None);
        clean[at..at + first].copy_from_slice(&x[..first]);
        clean[..n - first].copy_from_slice(&x[first..]);
        self.written = written;
    }

    fn mix(&mut self, mic: &mut [f32]) {
        const BUFFER: u64 = RATE as u64 / 20;
        if self.written - self.start < BUFFER {
            return;
        }
        let end = self.written as f64;
        let read = self.read.get_or_insert(end - BUFFER as f64);
        if end - *read > (RATE / 5) as f64 {
            *read = end - BUFFER as f64;
        }
        // Each WebRTC callback spans 10 ms regardless of hardware rate.
        let step = BLOCK as f64 / mic.len() as f64;
        for s in mic {
            let at = *read as u64;
            if at + 1 >= self.written {
                break;
            }
            let i = (at % RATE as u64) as usize;
            let a = self.storage[i];
            let b = self.storage[(i + 1) % RATE];
            let v = a + (b - a) * (*read - at as f64) as f32;
            *s = (*s + v * 0.6).clamp(-32768.0, 32767.0);
            *read += step;
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn screen_echo_start(e: *mut ScreenEcho, written: u64) {
    if !e.is_null() {
        screen_echo_restart(e);
        let stream = &mut (*e).stream;
        stream.start(written);
        stream.hold = 0;
        stream.last_loud = (*e).reference.loud.load(Relaxed);
        stream.quiet_blocks = u32::MAX;
        stream.last_played = (*e).reference.written.load(Acquire);
        stream.stalled = 0;
    }
}

#[no_mangle]
pub unsafe extern "C" fn screen_echo_mix(
    e: *mut ScreenEcho,
    source: *const f32,
    written: u64,
    mic: *mut f32,
    n: i32,
    remote_speaking: i32,
) {
    if e.is_null() || source.is_null() || mic.is_null() || !(1..=960).contains(&n) {
        return;
    }
    if (*e).stream.protect(&(*e).reference, remote_speaking != 0) {
        (*e).mixer.totals.protected = (*e).mixer.totals.protected.saturating_add(1);
        if (*e).mixer.seen > 0 {
            screen_echo_restart(e);
        }
        (*e).stream.start(written);
        return;
    }
    let previous = (*e).stream.written;
    if written < previous || written - previous > (RATE / 2) as u64 || (*e).mixer.apart >= 50 {
        screen_echo_start(e, written);
        return;
    }
    let stream = &mut (*e).stream;
    if written != previous {
        stream.push(source, written, &mut (*e).mixer, &(*e).reference);
    }
    stream.mix(std::slice::from_raw_parts_mut(mic, n as usize));
}

pub struct ScreenEcho {
    stream: Stream,
    reference: Reference,
    writer: Writer,
    mixer: Mixer,
}
#[repr(C)]
#[derive(Default)]
pub struct Stats {
    locked: i32,
    delay_ms: f64,
    down_db: f64,
    turned_down: f64,
    voiced: f64,
    locks: i32,
    let_go: i32,
    gave_up: i32,
    protected: i32,
}

#[no_mangle]
pub extern "C" fn screen_echo_new() -> *mut ScreenEcho {
    let (Some(full), Some(low), Some(stream)) =
        (Ring::new(1 << 18), Ring::new(1 << 15), Stream::new())
    else {
        return std::ptr::null_mut();
    };
    Box::into_raw(Box::new(ScreenEcho {
        stream,
        reference: Reference {
            full,
            low,
            written: AtomicU64::new(0),
            loud: AtomicU64::new(0),
        },
        writer: Writer {
            band: Band::new(),
            resampler: Resampler::default(),
        },
        mixer: Mixer::new(),
    }))
}

#[test]
fn quiet_blocks_clear_both_filters_and_keep_echo_timing() {
    let handle = screen_echo_new();
    assert!(!handle.is_null());
    // This test owns both sides of the reference ring on a single thread.
    let mut echo = unsafe { Box::from_raw(handle) };
    let tone = std::array::from_fn::<_, BLOCK, _>(|i| 2500.0 * (i as f32 * 0.093).sin());
    echo.writer.play(&echo.reference, &tone, RATE as i32);
    echo.mixer.search.push(&tone);
    let first = echo.reference.loud.load(Relaxed);
    assert!(first > 0);
    for _ in 0..15 {
        echo.writer.play(&echo.reference, &[0.0; BLOCK], RATE as i32);
        echo.mixer.search.push(&[0.0; BLOCK]);
    }
    for band in [&echo.writer.band, &echo.mixer.search.band] {
        assert!(band.stages.iter().all(|f| f.z == [0.0; 2]));
    }
    assert_eq!(echo.reference.written.load(Relaxed), 16 * BLOCK as u64);
    assert_eq!(echo.mixer.search.count, 16 * BLOCK / STEP);
    echo.writer.play(&echo.reference, &tone, RATE as i32);
    assert!(echo.reference.loud.load(Relaxed) > 16 * BLOCK as u64);
}

// FFI safety: the only shared field is reference, whose mutable values
// are atomic. Never borrow the whole handle while audio threads are live.
// Mixer calls are serialized by ScreenSoundMixer's lock. The render adapter
// serializes writer calls. Sample buffers are valid for n floats.
#[no_mangle]
pub unsafe extern "C" fn screen_echo_free(e: *mut ScreenEcho) {
    if !e.is_null() {
        drop(Box::from_raw(e));
    }
}
#[no_mangle]
pub unsafe extern "C" fn screen_echo_played(e: *mut ScreenEcho, x: *const f32, n: i32, rate: i32) {
    if !e.is_null() && !x.is_null() && n > 0 && rate > 0 {
        (*e).writer.play(
            &(*e).reference,
            std::slice::from_raw_parts(x, n as usize),
            rate,
        );
    }
}
#[no_mangle]
pub unsafe extern "C" fn screen_echo_clean(e: *mut ScreenEcho, x: *mut f32, n: i32) {
    if !e.is_null() && !x.is_null() && n > 0 {
        (*e).mixer.clean(
            &(*e).reference,
            std::slice::from_raw_parts_mut(x, n as usize),
            None,
        );
    }
}
#[cfg(test)]
#[no_mangle]
pub unsafe extern "C" fn screen_echo_test_clean(
    e: *mut ScreenEcho,
    x: *mut f32,
    n: i32,
    gains: *mut f32,
) {
    let n = n as usize;
    (*e).mixer.clean(
        &(*e).reference,
        std::slice::from_raw_parts_mut(x, n),
        Some(std::slice::from_raw_parts_mut(gains, n)),
    );
}
#[no_mangle]
pub unsafe extern "C" fn screen_echo_restart(e: *mut ScreenEcho) {
    if e.is_null() {
        return;
    }
    let m = &mut (*e).mixer;
    *m = Mixer {
        locks: m.locks,
        lost: m.lost,
        totals: std::mem::take(&mut m.totals),
        ..Mixer::new()
    };
}
#[no_mangle]
pub unsafe extern "C" fn screen_echo_apart(e: *const ScreenEcho, calls: i32) -> i32 {
    (!e.is_null() && (*e).mixer.apart >= calls) as i32
}
#[no_mangle]
pub unsafe extern "C" fn screen_echo_take_stats(e: *mut ScreenEcho) -> Stats {
    if e.is_null() {
        return Stats::default();
    }
    let m = &mut (*e).mixer;
    let t = std::mem::take(&mut m.totals);
    Stats {
        locked: m.filter.is_some() as i32,
        delay_ms: m.filter.as_ref().map_or(0.0, |f| f.delay as f64 / 48.0),
        down_db: if t.before > 0.0 && t.after > 0.0 {
            10.0 * (t.before / t.after).log10()
        } else {
            0.0
        },
        turned_down: t.down as f64 / t.voiced.max(1) as f64,
        voiced: t.voiced as f64 / t.seen.max(1) as f64,
        locks: m.locks,
        let_go: m.lost,
        protected: t.protected,
        gave_up: (m.filter.is_none() && m.search.empty >= GIVE_UP) as i32,
    }
}
