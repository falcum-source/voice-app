// One WebAssembly instance per export. Its zero-initialized cache belongs
// to one palette, and scratch buffers are reused across every frame.
mod gif_palette;
use std::ptr::addr_of_mut;

static mut PALETTE: [u8; 255 * 3] = [0; 255 * 3];
static mut CACHE: [u32; 65536] = [0; 65536];
static mut INPUT: [u8; 4096 * 4] = [0; 4096 * 4];
static mut OUTPUT: [u8; 4096] = [0; 4096];

#[no_mangle]
pub extern "C" fn palette() -> *mut u8 {
    addr_of_mut!(PALETTE).cast()
}

#[no_mangle]
pub extern "C" fn input() -> *mut u8 {
    addr_of_mut!(INPUT).cast()
}

#[no_mangle]
pub extern "C" fn output() -> *mut u8 {
    addr_of_mut!(OUTPUT).cast()
}

#[no_mangle]
pub extern "C" fn map_pixels(count: usize, channels: usize) {
    // gif_indices_rs bounds both arguments. No calls back into JS or memory
    // growth while the caller owns the byte views.
    unsafe {
        gif_palette::gif_indices_rs(
            palette(),
            input(),
            output(),
            addr_of_mut!(CACHE).cast(),
            count,
            channels,
        );
    }
}
