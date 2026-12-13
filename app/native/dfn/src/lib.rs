//! DeepFilterNet 3 behind a small C interface (dfn.h). Nothing here may unwind into C: every call catches a panic and
//! reports a failure instead.
// The microphone's sound chain in Rust (mic_chain_rs.h), linked into the apps with this library.
pub mod mic_chain;
mod declick;
mod cleanup;
mod screen_echo;
#[cfg(target_os = "android")]
mod screen_sound;
#[cfg(any(target_os = "android", target_os = "windows"))]
mod stereo;
#[path = "../../core/mod.rs"]
mod app_core;

use std::os::raw::c_int;
use std::panic::{catch_unwind, AssertUnwindSafe};

use df::tract::{DfParams, DfTract, RuntimeParams};
use ndarray::{ArrayView2, ArrayViewMut2};

// The models, from DeepFilterNet's repository (fetched by build-ios.sh and build-apps.sh at a fixed commit, checksums
// checked there): built in for the iPhone (the "embedded-models" feature, on by default). The Windows and Android apps
// build without it (build-apps.sh) and hand a model's file to dfn_create_from_model instead, so the 44 MB of models
// aren't in each processor's copy of the library.
#[cfg(feature = "embedded-models")]
static STANDARD: &[u8] = include_bytes!("../vendor/DeepFilterNet/models/DeepFilterNet3_onnx.tar.gz");
#[cfg(feature = "embedded-models")]
static LOW_LATENCY: &[u8] = include_bytes!("../vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz");

// Below this local SNR (dB) a frame counts as noise only and gets a zero mask without the decoders running; above it
// both decoders run (up to 35 dB, where the voice is left as it is).
const MIN_DB: f32 = -15.0;

pub struct Dfn {
    m: DfTract,
    scratch_in: Vec<f32>,
    scratch_out: Vec<f32>,
}

fn create(bytes: &[u8], atten_lim_db: f32) -> Option<Box<Dfn>> {
    let params = DfParams::from_bytes(bytes).ok()?;
    let rp = RuntimeParams::default_with_ch(1)
        .with_atten_lim(atten_lim_db)
        .with_thresholds(MIN_DB, 35.0, 35.0)
        .with_post_filter(0.0);
    let m = DfTract::new(params, &rp).ok()?;
    let n = m.hop_size;
    Some(Box::new(Dfn { m, scratch_in: vec![0.0; n], scratch_out: vec![0.0; n] }))
}

/// A new DeepFilterNet: model 0 standard, 1 low latency. atten_lim_db: how far noise may be turned down (100: all the
/// way). Takes a while (the model is set up): not on the audio thread. NULL if it failed.
#[cfg(feature = "embedded-models")]
#[no_mangle]
pub extern "C" fn dfn_create(model: c_int, atten_lim_db: f32) -> *mut Dfn {
    let bytes = if model == 1 { LOW_LATENCY } else { STANDARD };
    match catch_unwind(|| create(bytes, atten_lim_db)) {
        Ok(Some(d)) => Box::into_raw(d),
        _ => std::ptr::null_mut(),
    }
}

/// A new DeepFilterNet from a model's file (DeepFilterNet3_onnx.tar.gz or DeepFilterNet3_ll_onnx.tar.gz, read into
/// memory: [len] bytes at [bytes], which may be freed afterwards). As dfn_create otherwise.
#[no_mangle]
pub extern "C" fn dfn_create_from_model(bytes: *const u8, len: usize, atten_lim_db: f32) -> *mut Dfn {
    if bytes.is_null() || len == 0 {
        return std::ptr::null_mut();
    }
    let bytes = unsafe { std::slice::from_raw_parts(bytes, len) };
    match catch_unwind(|| create(bytes, atten_lim_db)) {
        Ok(Some(d)) => Box::into_raw(d),
        _ => std::ptr::null_mut(),
    }
}

/// Samples it takes and gives at a time (480: 10 ms at 48 kHz).
#[no_mangle]
pub extern "C" fn dfn_frame_length(d: *const Dfn) -> usize {
    match unsafe { d.as_ref() } {
        Some(d) => d.m.hop_size,
        None => 0,
    }
}

/// Its sample rate (48000).
#[no_mangle]
pub extern "C" fn dfn_sample_rate(d: *const Dfn) -> usize {
    match unsafe { d.as_ref() } {
        Some(d) => d.m.sr,
        None => 0,
    }
}

/// Cleans one frame (dfn_frame_length samples, -1 to 1) from input into output (they may be the same). Returns its
/// guess of how far the voice is over the noise, in dB, or NaN if it failed (output is then input).
#[no_mangle]
pub extern "C" fn dfn_process(d: *mut Dfn, input: *const f32, output: *mut f32) -> f32 {
    let Some(d) = (unsafe { d.as_mut() }) else { return f32::NAN };
    if input.is_null() || output.is_null() {
        return f32::NAN;
    }
    let n = d.m.hop_size;
    unsafe {
        std::ptr::copy(input, d.scratch_in.as_mut_ptr(), n);
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        let noisy = ArrayView2::from_shape((1, n), &d.scratch_in[..]).ok()?;
        let enh = ArrayViewMut2::from_shape((1, n), &mut d.scratch_out[..]).ok()?;
        d.m.process(noisy, enh).ok()
    }));
    match result {
        Ok(Some(lsnr)) => {
            unsafe { std::ptr::copy(d.scratch_out.as_ptr(), output, n) };
            lsnr
        }
        _ => {
            unsafe { std::ptr::copy(d.scratch_in.as_ptr(), output, n) };
            f32::NAN
        }
    }
}

/// Changes how far noise may be turned down, in dB.
#[no_mangle]
pub extern "C" fn dfn_set_atten_lim(d: *mut Dfn, atten_lim_db: f32) {
    if let Some(d) = unsafe { d.as_mut() } {
        let _ = catch_unwind(AssertUnwindSafe(|| d.m.set_atten_lim(atten_lim_db)));
    }
}

/// Quiet (nonzero): only the encoder runs (it keeps following the sound, so nothing has to catch up), and each frame
/// gets the noise-only mask without the two decoders, about three quarters of the work. For while nothing it gives
/// could be heard (mic_cleanup.h: the gate is closed and the sound too quiet to open it). 0: back to normal at once.
#[no_mangle]
pub extern "C" fn dfn_set_quiet(d: *mut Dfn, quiet: c_int) {
    if let Some(d) = unsafe { d.as_mut() } {
        d.m.min_db_thresh = if quiet != 0 { f32::INFINITY } else { MIN_DB };
    }
}

/// Frees it (NULL is fine).
#[no_mangle]
pub extern "C" fn dfn_free(d: *mut Dfn) {
    if !d.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(d) })));
    }
}
