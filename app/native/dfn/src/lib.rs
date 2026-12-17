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

#[cfg(any(target_os = "android", target_os = "windows", target_os = "linux"))]
mod attachment;

use std::os::raw::c_int;
use std::panic::{catch_unwind, AssertUnwindSafe};

use df::tract::{DfParams, DfTract, RuntimeParams};
use ndarray::{ArrayView2, ArrayViewMut2};

// The models, from DeepFilterNet's repository (fetched by build-ios.sh and build-apps.sh at a fixed commit, checksums
// checked there): built in for the iPhone (the "embedded-models" feature, on by default). The Windows and Android apps
// build without it (build-apps.sh) and stream a model via dfn_create_from_path instead, so the 44 MB of models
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
    create_with_params(DfParams::from_bytes(bytes).ok()?, atten_lim_db)
}

fn create_with_params(params: DfParams, atten_lim_db: f32) -> Option<Box<Dfn>> {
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

/// Stream the compressed model from disk on the setup thread. This avoids
/// retaining a second copy of the archive while the inference graph is built.
///
/// # Safety
/// path must point to a live, NUL-terminated UTF-8 string for this call.
#[no_mangle]
pub unsafe extern "C" fn dfn_create_from_path(
    path: *const std::os::raw::c_char,
    atten_lim_db: f32,
) -> *mut Dfn {
    if path.is_null() {
        return std::ptr::null_mut();
    }
    let path = std::ffi::CStr::from_ptr(path);
    match catch_unwind(|| {
        let params = DfParams::new(path.to_str().ok()?.into()).ok()?;
        create_with_params(params, atten_lim_db)
    }) {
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

// Keep inference and panic handling shared by normalized and microphone frames.
// The output stays private until inference succeeds, including for in-place callers.
fn process_frame(m: &mut DfTract, input: &[f32], output: &mut [f32]) -> Option<f32> {
    catch_unwind(AssertUnwindSafe(|| {
        let noisy = ArrayView2::from_shape((1, m.hop_size), input).ok()?;
        let enh = ArrayViewMut2::from_shape((1, m.hop_size), output).ok()?;
        m.process(noisy, enh).ok()
    }))
    .ok()
    .flatten()
}

/// One 480-sample microphone block in 16-bit units. In listen-only mode
/// keep tracking the room, leaving the original samples for RNNoise.
#[no_mangle]
pub extern "C" fn dfn_process_mic(d: *mut Dfn, frame: *mut f32, listen_only: c_int) -> c_int {
    process_mic_scaled(d, frame, listen_only, 32768.0, 32768.0)
}

fn process_mic_scaled(
    d: *mut Dfn,
    frame: *mut f32,
    listen_only: c_int,
    input_scale: f32,
    output_scale: f32,
) -> c_int {
    let Some(d) = (unsafe { d.as_mut() }) else { return 0 };
    if frame.is_null() || d.m.hop_size != 480 {
        return 0;
    }
    let frame = unsafe { std::slice::from_raw_parts_mut(frame, 480) };
    for (dst, src) in d.scratch_in.iter_mut().zip(frame.iter()) {
        *dst = *src * (1.0 / input_scale);
    }
    let snr = process_frame(&mut d.m, &d.scratch_in, &mut d.scratch_out);
    if listen_only != 0 || !snr.is_some_and(|v| !v.is_nan()) {
        return 0;
    }
    for (dst, src) in frame.iter_mut().zip(&d.scratch_out) {
        *dst = *src * output_scale;
    }
    1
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
    // End the input borrow before writing through a possibly overlapping output.
    let samples = unsafe { std::slice::from_raw_parts(input, n) };
    if let Some(lsnr) = process_frame(&mut d.m, samples, &mut d.scratch_out) {
        unsafe { std::ptr::copy(d.scratch_out.as_ptr(), output, n) };
        lsnr
    } else {
        unsafe { std::ptr::copy(input, output, n) };
        f32::NAN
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
