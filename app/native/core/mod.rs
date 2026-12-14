//! Shared by the native library and the browser. All operations are synchronous
//! and own their buffers, so multiple Dart isolates may call concurrently.
mod markdown;
mod media;
mod gif;
mod gif_lzw;
mod fonts;
mod state;
mod search;

const MAX: usize = 32 << 20;

// The caller allocates input with op 0. Results are length-prefixed (u32
// byte count), both buffers are returned with op 1 and their exact size.
#[no_mangle]
pub unsafe extern "C" fn destinova_core_v1(op: u32, ptr: *mut u8, len: u32) -> *mut u8 {
    let n = len as usize;
    let null = std::ptr::null_mut();
    if op == 1 {
        if !ptr.is_null() {
            drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, n)));
        }
        return null;
    }
    if n > MAX {
        return null;
    }
    if op == 0 {
        return Box::into_raw(vec![0u8; n].into_boxed_slice()) as *mut u8;
    }
    if ptr.is_null() {
        return null;
    }
    let input = std::slice::from_raw_parts(ptr, n);
    let Some(words) = dispatch(op, input) else {
        return null;
    };
    let size = words.len() * 4;
    if size > MAX {
        return null;
    }
    let mut out = Vec::with_capacity(size + 4);
    out.extend_from_slice(&(size as u32).to_le_bytes());
    for x in words {
        out.extend_from_slice(&x.to_le_bytes());
    }
    Box::into_raw(out.into_boxed_slice()) as *mut u8
}

fn dispatch(op: u32, bytes: &[u8]) -> Option<Vec<u32>> {
    match op {
        2 => Some(media::picture(bytes)),
        3 => Some(vec![media::video(bytes)]),
        4 => markdown::inline(bytes),
        15 => media::bounds(bytes),
        16 => markdown::blocks(bytes),
        18 => gif::indices(bytes),
        19 => gif::resize(bytes),
        20 => media::bgra(bytes),
        21 => fonts::ranks(bytes),
        22 => gif::composite(bytes),
        23 => gif_lzw::encode(bytes),
        24 => search::filters(bytes),
        5..=14 | 17 if bytes.len() % 8 == 0 && bytes.len() <= 8 << 20 => {
            // The input is little-endian. All bit patterns are valid f64,
            // and align_to checks alignment before returning the middle slice.
            #[cfg(target_endian = "little")]
            if let ([], values, []) = unsafe { bytes.align_to::<f64>() } {
                return state::run(op, values);
            }
            let numbers: Vec<_> = bytes
                .chunks_exact(8)
                .map(|b| f64::from_le_bytes(b.try_into().unwrap()))
                .collect();
            state::run(op, &numbers)
        }
        _ => None,
    }
}
