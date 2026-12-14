//! Browser audio processors. Each node has a private Wasm instance whose
//! memory (including its single state and scratch buffer) dies with the node.
#[path = "dfn/src/mic_chain.rs"]
mod mic_chain;
use mic_chain::{MicChain, MicChainSettings};

const BLOCK: usize = 128;
const DELAY: usize = 4;
const SIZE: usize = BLOCK * (DELAY + 1);

#[derive(Default)]
struct Gate {
    write: usize,
    above: u32,
    hold: u32,
    gain: f64,
    attack: f64,
    release: f64,
    open: f64,
    close: f64,
    need: u32,
    hold_blocks: u32,
    warm_until: f64,
    warm_open: f64,
}

pub struct Processor {
    samples: [f32; SIZE],
    ring: [f32; SIZE],
    gate: Gate,
    chain: MicChain,
}

// Only called once per instance. JS passes the returned pointer back to
// this instance and accesses the sample buffer only between calls.
#[no_mangle]
pub extern "C" fn create(rate: f32) -> *mut Processor {
    Box::into_raw(Box::new(Processor {
        samples: [0.0; SIZE],
        ring: [0.0; SIZE],
        gate: Gate {
            attack: 1.0 - (-1.0 / (0.003 * rate as f64)).exp(),
            release: 1.0 - (-1.0 / (0.08 * rate as f64)).exp(),
            ..Gate::default()
        },
        chain: MicChain::new(rate, 1.0, &MicChainSettings::default()),
    }))
}

#[no_mangle]
pub extern "C" fn buffer(p: &mut Processor) -> *mut f32 {
    p.samples.as_mut_ptr()
}

#[no_mangle]
pub extern "C" fn settings(
    p: &mut Processor,
    boost: f32,
    eq: i32,
    eq_low_db: f32,
    eq_mid_db: f32,
    eq_high_db: f32,
    level: i32,
    level_target_db: f32,
    level_max_db: f32,
    gate_db: f32,
    comp: i32,
    comp_threshold_db: f32,
    comp_ratio: f32,
) {
    p.chain.set(&MicChainSettings {
        boost,
        eq,
        eq_low_db,
        eq_mid_db,
        eq_high_db,
        level,
        level_target_db,
        level_max_db,
        gate_db,
        comp,
        comp_threshold_db,
        comp_ratio,
    });
}

#[no_mangle]
pub extern "C" fn voice(p: &mut Processor, n: usize) {
    p.chain.process(&mut p.samples[..n]);
}

#[no_mangle]
pub extern "C" fn thresholds(
    p: &mut Processor,
    open: f64,
    close: f64,
    need: u32,
    hold_blocks: u32,
    warm_until: f64,
    warm_open: f64,
) {
    let g = &mut p.gate;
    g.open = open;
    g.close = close;
    g.need = need;
    g.hold_blocks = hold_blocks;
    g.warm_until = warm_until;
    g.warm_open = warm_open;
}

#[no_mangle]
pub extern "C" fn gate(p: &mut Processor, n: usize, time: f64) {
    let g = &mut p.gate;
    let x = &mut p.samples[..n];
    let sum = x.iter().map(|&v| (v as f64) * (v as f64)).sum::<f64>();
    let rms = (sum / n as f64).sqrt();
    let warm = if time < g.warm_until {
        g.warm_open
    } else {
        0.0
    };
    g.above = if rms > g.open.max(warm) {
        g.above.saturating_add(1)
    } else {
        0
    };
    if (g.hold == 0 && g.above >= g.need) || (g.hold > 0 && rms > g.close.max(warm / 2.0)) {
        g.hold = g.hold_blocks;
    } else {
        g.hold = g.hold.saturating_sub(1);
    }
    for (i, &sample) in x.iter().enumerate() {
        p.ring[(g.write + i) % SIZE] = sample;
    }
    let read = g.write + SIZE - DELAY * BLOCK;
    g.write = (g.write + n) % SIZE;
    let target = if g.hold > 0 { 1.0 } else { 0.0 };
    for (i, s) in x.iter_mut().enumerate() {
        g.gain += (target - g.gain) * if target > g.gain { g.attack } else { g.release };
        *s = (p.ring[(read + i) % SIZE] as f64 * g.gain) as f32;
    }
}
