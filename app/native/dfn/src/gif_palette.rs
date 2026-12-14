// Match the green-sorted NeuralQuantizer palette used by package:image 4.13.1.
// Search both directions in the same order so equal distances resolve to the
// same index. The final palette entry is reserved for transparent pixels.
const COLORS: usize = 255;

fn index(palette: &[[u8; 3]; COLORS]) -> [u8; 256] {
    let mut table = [0; 256];
    let (mut prev, mut first) = (0, 0);
    for (i, &[_, green, _]) in palette.iter().enumerate() {
        let g = green as usize;
        if g > prev {
            table[prev] = ((first + i) / 2) as u8;
            table[prev + 1..g].fill(i as u8);
            (prev, first) = (g, i);
        }
    }
    table[prev] = ((first + COLORS - 1) / 2) as u8;
    table[prev + 1..].fill((COLORS - 1) as u8);
    table
}

fn nearest(palette: &[[u8; 3]; COLORS], mid: u8, rgb: &[u8]) -> u8 {
    let mut lo = mid as usize;
    let mut hi = lo;
    let mut best = 1000;
    let mut found = 0;
    while hi < COLORS || lo > 0 {
        if hi < COLORS {
            let [r, g, b] = palette[hi];
            let dg = g as i32 - rgb[1] as i32;
            if dg >= best {
                hi = COLORS;
            } else {
                let d = dg.abs() + r.abs_diff(rgb[0]) as i32 + b.abs_diff(rgb[2]) as i32;
                if d < best {
                    best = d;
                    found = hi;
                }
                hi += 1;
            }
        }
        if lo > 0 {
            lo -= 1;
            let [r, g, b] = palette[lo];
            let dg = rgb[1] as i32 - g as i32;
            if dg >= best {
                lo = 0;
            } else {
                let d = dg.abs() + r.abs_diff(rgb[0]) as i32 + b.abs_diff(rgb[2]) as i32;
                if d < best {
                    best = d;
                    found = lo;
                }
            }
        }
    }
    found as u8
}

/// # Safety
/// Caller provides 255 RGB triples, n packed pixels, n writable byte indices
/// and 65536 aligned u32 cache entries, all disjoint. Clear cache on palette change.
#[no_mangle]
pub unsafe extern "C" fn gif_indices_rs(
    pal: *const u8,
    input: *const u8,
    output: *mut u8,
    cache: *mut u32,
    n: usize,
    stride: usize,
) {
    if n > 4096 || !(3..=4).contains(&stride) {
        return;
    }
    let pal = &*pal.cast::<[[u8; 3]; COLORS]>();
    let table = index(pal);
    let cache = &mut *cache.cast::<[u32; 65536]>();
    let src = std::slice::from_raw_parts(input, n * stride);
    let dst = std::slice::from_raw_parts_mut(output, n);
    for (c, o) in src.chunks_exact(stride).zip(dst) {
        if stride == 4 && c[3] < 128 {
            *o = 255;
            continue;
        }
        let key = ((c[0] as u32) << 16) | ((c[1] as u32) << 8) | c[2] as u32;
        // A zero entry is empty. The low byte stores index + 1 (1..=255).
        let slot = &mut cache[((key ^ (key >> 11)) & 65535) as usize];
        if *slot >> 8 != key || *slot == 0 {
            let idx = nearest(pal, table[c[1] as usize], c);
            *slot = (key << 8) | (idx as u32 + 1);
        }
        *o = (*slot as u8).wrapping_sub(1);
    }
}

#[cfg(not(target_arch = "wasm32"))]
/// Average RGBA in the same rectangles, with the same reciprocal and
/// truncation as package:image's Interpolation.average.
///
/// # Safety
/// Caller provides disjoint packed RGBA buffers with the specified dimensions.
#[no_mangle]
pub unsafe extern "C" fn gif_resize_rs(
    input: *const u8,
    output: *mut u8,
    width: usize,
    height: usize,
    w: usize,
    h: usize,
) {
    if w == 0
        || h == 0
        || w > width
        || h > height
        || width > 65535
        || height > 65535
        || width * height > isize::MAX as usize / 4
    {
        return;
    }
    let src = std::slice::from_raw_parts(input.cast::<[u8; 4]>(), width * height);
    let dx = width as f64 / w as f64;
    let dy = height as f64 / h as f64;
    for y in 0..h {
        let top = (y as f64 * dy) as usize;
        let bottom = ((y + 1) as f64 * dy) as usize;
        for x in 0..w {
            let left = (x as f64 * dx) as usize;
            let right = ((x + 1) as f64 * dx) as usize;
            let mut sum = [0u64; 4];
            for row in top..bottom {
                let start = row * width;
                for pixel in &src[start + left..start + right] {
                    for i in 0..4 {
                        sum[i] += pixel[i] as u64;
                    }
                }
            }
            let inv = 1.0 / ((right - left) * (bottom - top)) as f64;
            output
                .cast::<[u8; 4]>()
                .add(y * w + x)
                .write(sum.map(|v| (v as f64 * inv) as u8));
        }
    }
}
