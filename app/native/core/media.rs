//! Parse only the header, never decompress untrusted pixels.
pub fn video(b: &[u8]) -> u32 {
    if b.len() < 12 {
        0
    } else if &b[4..8] == b"ftyp" {
        if &b[8..12] == b"qt  " {
            1
        } else {
            2
        }
    } else if b.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]) {
        3
    } else {
        0
    }
}

pub fn picture(b: &[u8]) -> Vec<u32> {
    let kind = if b.starts_with(b"GIF8") {
        1
    } else if b.starts_with(b"\x89PNG") {
        2
    } else if b.starts_with(&[255, 216, 255]) {
        3
    } else if b.starts_with(b"RIFF") && b.get(8..12) == Some(b"WEBP") {
        4
    } else {
        0
    };
    let (w, h) = dimensions(b, kind).unwrap_or_default();
    vec![kind, w, h]
}

fn dimensions(b: &[u8], kind: u32) -> Option<(u32, u32)> {
    let le = |i: usize| u32::from_le_bytes(b[i..i + 4].try_into().unwrap());
    let be = |i: usize| u32::from_be_bytes(b[i..i + 4].try_into().unwrap());
    match kind {
        1 if b.len() >= 10 => Some((le(6) & 65535, le(6) >> 16)),
        2 if b.len() >= 24 => Some((be(16), be(20))),
        3 => jpeg(b),
        4 if b.len() >= 30 => match &b[12..16] {
            b"VP8X" => Some(((le(24) & 0xffffff) + 1, (le(26) >> 8) + 1)),
            b"VP8L" => Some(((le(21) & 0x3fff) + 1, ((le(21) >> 14) & 0x3fff) + 1)),
            b"VP8 " => Some((le(26) & 0x3fff, (le(26) >> 16) & 0x3fff)),
            _ => None,
        },
        _ => None,
    }
}
fn jpeg(b: &[u8]) -> Option<(u32, u32)> {
    let mut turned = false;
    let mut i = 2;
    while i + 9 < b.len() {
        if b[i] != 255 {
            return None;
        }
        let marker = b[i + 1];
        if marker == 255 {
            i += 1;
            continue;
        }
        let read = |at: usize| u16::from_be_bytes([b[i + at], b[i + at + 1]]) as u32;
        let end = i + 2 + read(2) as usize;
        if marker == 0xe1 && &b[i + 4..i + 8] == b"Exif" {
            turned = matches!(b.get(i + 10..end).and_then(orientation), Some(5..=8));
        }
        if matches!(marker, 0xc0..=0xcf) && !matches!(marker, 0xc4 | 0xc8 | 0xcc) {
            let (w, h) = (read(7), read(5));
            return Some(if turned { (h, w) } else { (w, h) });
        }
        i = end;
    }
    None
}
fn orientation(t: &[u8]) -> Option<u16> {
    let little = t.starts_with(b"II");
    let read = |b: [u8; 2]| {
        if little {
            u16::from_le_bytes(b)
        } else {
            u16::from_be_bytes(b)
        }
    };
    let offset = t.get(4..8)?.try_into().ok()?;
    let ifd = t.get(
        (if little {
            u32::from_le_bytes(offset)
        } else {
            u32::from_be_bytes(offset)
        }) as usize..,
    )?;
    let count = read(ifd.get(..2)?.try_into().ok()?);
    for entry in ifd[2..].chunks_exact(12).take(count as usize) {
        if read([entry[0], entry[1]]) == 0x112 {
            return Some(read([entry[8], entry[9]]));
        }
    }
    None
}

// Nontransparent bounding rectangle of a decoded emoji, exclusive end.
pub fn bounds(bytes: &[u8]) -> Option<Vec<u32>> {
    let w = u32::from_le_bytes(bytes.get(..4)?.try_into().ok()?) as usize;
    let pixels = &bytes[4..];
    if w == 0 || w > 512 || pixels.len() % (w * 4) != 0 {
        return None;
    }
    let h = pixels.len() / (w * 4);
    let (mut l, mut t, mut r, mut b) = (w, h, 0, 0);
    for (i, p) in pixels.chunks_exact(4).enumerate() {
        if p[3] <= 8 {
            continue;
        }
        let (x, y) = (i % w, i / w);
        l = l.min(x);
        t = t.min(y);
        r = r.max(x + 1);
        b = b.max(y + 1);
    }
    if r == 0 {
        return Some(vec![0, 0, w as u32, h as u32]);
    }
    Some(vec![l as u32, t as u32, r as u32, b as u32])
}

/// Windows returns activity icons and video frames in packed BGRA order.
pub fn bgra(input: &[u8]) -> Option<Vec<u32>> {
    let (pixels, tail) = input.as_chunks::<4>();
    if pixels.is_empty() || !tail.is_empty() {
        return None;
    }
    Some(
        pixels
            .iter()
            .map(|&[b, g, r, a]| u32::from_le_bytes([r, g, b, a]))
            .collect(),
    )
}
