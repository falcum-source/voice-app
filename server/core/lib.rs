//! Synchronous Rust functions used by the Node server via WebAssembly.
mod com;
mod counters;
mod growth;
mod media;
mod timeline;

use std::cell::RefCell;

thread_local! {
    static INPUT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

// Node fills this scratch space synchronously before each call. Only the
// first 12 bytes are needed to identify a file, even for large videos.
#[no_mangle]
pub extern "C" fn reserve(len: usize) -> *mut u8 {
    INPUT.with_borrow_mut(|b| {
        b.resize(len, 0);
        b.as_mut_ptr()
    })
}

#[no_mangle]
pub extern "C" fn xp_to_next(level: f64) -> f64 {
    5.0 * level * level + 50.0 * level + 100.0
}

#[no_mangle]
pub extern "C" fn xp_for_level(level: f64) -> f64 {
    if !(level > 0.0) {
        return 0.0;
    }
    let n = level.ceil();
    // Sum of the quadratic for levels 0 through n-1.
    n * (10.0 * n * n + 135.0 * n + 455.0) / 6.0
}

#[no_mangle]
pub extern "C" fn level_of(xp: f64, max: u32) -> u32 {
    let (mut lo, mut hi) = (0, max);
    while lo < hi {
        let mid = lo + (hi - lo).div_ceil(2);
        if xp_for_level(mid as f64) <= xp {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    lo
}
