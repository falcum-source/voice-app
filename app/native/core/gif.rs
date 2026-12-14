//! Map one RGB(A) frame to the shared GIF palette. Entries 0..254 are
//! sorted by green by NeuralQuantizer. Slot 255 is reserved for transparency.
pub fn indices(input: &[u8]) -> Option<Vec<u32>> {
    let palette = input.get(..1020)?.as_chunks::<4>().0;
    let channels = input[1020..].first().copied()? as usize;
    let frame = input.get(1024..)?;
    if !matches!(channels, 3 | 4) || frame.is_empty() || frame.len() % channels != 0 {
        return None;
    }
    // Preserve the quantizer's search order, including ties on either
    // side of the midpoint of a run of equal green values.
    let mut pivot = [254usize; 256];
    let (mut start, mut green) = (0, 0);
    for (i, color) in palette.iter().enumerate() {
        let next = color[1] as usize;
        if next < green {
            return None;
        }
        if next > green {
            pivot[green] = (start + i) / 2;
            pivot[green + 1..next].fill(i);
            green = next;
            start = i;
        }
    }
    pivot[green] = (start + 254) / 2;

    // Pack the 24-bit RGB key and 8-bit result together. Index 255
    // can't match an opaque colour, so it marks empty cache entries.
    let mut cache = vec![u32::MAX; 8192];
    let mut out = vec![0u32; (frame.len() / channels).div_ceil(4)];
    for (i, pixel) in frame.chunks_exact(channels).enumerate() {
        let index = if channels == 4 && pixel[3] < 128 {
            255
        } else {
            let key = u32::from_le_bytes([pixel[0], pixel[1], pixel[2], 0]);
            let entry = &mut cache[((key ^ (key >> 11)) & 8191) as usize];
            if *entry >> 8 != key || *entry as u8 == 255 {
                let found = closest(palette, pixel, pivot[pixel[1] as usize]);
                *entry = (key << 8) | found as u32;
            }
            *entry as u8
        };
        out[i / 4] |= (index as u32) << (8 * (i % 4));
    }
    Some(out)
}

fn closest(palette: &[[u8; 4]], pixel: &[u8], pivot: usize) -> u8 {
    let (mut low, mut high) = (pivot, pivot);
    let mut best = 0;
    let mut distance = u16::MAX;
    while high < palette.len() || low > 0 {
        for forward in [true, false] {
            let i = if forward && high < palette.len() {
                high += 1;
                high - 1
            } else if !forward && low > 0 {
                low -= 1;
                low
            } else {
                continue;
            };
            let c = palette[i];
            let green = c[1].abs_diff(pixel[1]) as u16;
            if green >= distance && (c[1] >= pixel[1]) == forward {
                if forward {
                    high = palette.len();
                } else {
                    low = 0;
                }
                continue;
            }
            let d = green + c[0].abs_diff(pixel[0]) as u16 + c[2].abs_diff(pixel[2]) as u16;
            if d < distance {
                if d == 0 {
                    return i as u8;
                }
                distance = d;
                best = i as u8;
            }
        }
    }
    best
}

/// Average the same source rectangles as image's Interpolation.average.
/// The input holds a little-endian width/height pair for source and output
/// followed by tightly packed RGBA rows of the crop.
pub fn resize(input: &[u8]) -> Option<Vec<u32>> {
    let (header, pixels) = input.split_at_checked(16)?;
    let mut sizes = header
        .chunks_exact(4)
        .map(|v| u32::from_le_bytes(v.try_into().unwrap()) as usize);
    let (w, h, dw, dh) = (sizes.next()?, sizes.next()?, sizes.next()?, sizes.next()?);
    if dw == 0 || dh == 0 || dw > w || dh > h || w.checked_mul(h)?.checked_mul(4)? != pixels.len() {
        return None;
    }
    let dx = w as f64 / dw as f64;
    let dy = h as f64 / dh as f64;
    let mut out = Vec::with_capacity(dw * dh);
    for y in 0..dh {
        let start = (y as f64 * dy) as usize;
        let end = (((y + 1) as f64 * dy) as usize).max(start + 1).min(h);
        let mut left = 0;
        for x in 0..dw {
            let right = (((x + 1) as f64 * dx) as usize).max(left + 1).min(w);
            let mut sum = [0u32; 4];
            for row in start..end {
                for px in pixels[(row * w + left) * 4..(row * w + right) * 4].chunks_exact(4) {
                    for i in 0..4 {
                        sum[i] += px[i] as u32;
                    }
                }
            }
            let inv = 1.0 / ((right - left) * (end - start)) as f64;
            out.push(u32::from_le_bytes(sum.map(|v| (v as f64 * inv) as u8)));
            left = right;
        }
    }
    Some(out)
}

/// 256 RGBA palette entries, followed by packed (index, previous RGBA)
/// planes. A transparent index, including an unused slot, keeps the canvas.
pub fn composite(input: &[u8]) -> Option<Vec<u32>> {
    let (palette, planes) = input.split_at_checked(1024)?;
    if planes.is_empty() || planes.len() % 5 != 0 {
        return None;
    }
    let (indices, previous) = planes.split_at(planes.len() / 5);
    let colors = palette.as_chunks::<4>().0;
    Some(
        indices
            .iter()
            .zip(previous.as_chunks::<4>().0)
            .map(|(&i, &old)| {
                let color = colors[i as usize];
                u32::from_le_bytes(if color[3] == 0 { old } else { color })
            })
            .collect(),
    )
}
