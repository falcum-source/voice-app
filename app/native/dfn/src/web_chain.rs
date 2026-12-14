// Each AudioWorklet owns a separate WebAssembly instance. Its buffer and filter
// state live for the lifetime of that instance, with no allocation during audio.
mod mic_chain;

use mic_chain::{MicChain, MicChainSettings};

static mut BLOCK: [f32; 128] = [0.0; 128];

#[no_mangle]
pub extern "C" fn mic_web_buffer() -> *mut f32 {
    std::ptr::addr_of_mut!(BLOCK).cast()
}

/// # Safety
/// The worklet must pass its live chain handle and serialize calls on the audio thread.
#[no_mangle]
pub unsafe extern "C" fn mic_web_settings(
    chain: *mut MicChain,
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
    if let Some(chain) = chain.as_mut() {
        chain.set(&MicChainSettings {
            boost, eq, eq_low_db, eq_mid_db, eq_high_db, level,
            level_target_db, level_max_db, gate_db, comp, comp_threshold_db, comp_ratio,
        });
    }
}
