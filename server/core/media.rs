//! Media signatures and duration parsing. All offsets are checked, including
//! sizes and offsets supplied by the file. A missing duration maps to NaN.
use crate::INPUT;

const MPEG: u32 = 1;
const OGG: u32 = 2;
const WAV: u32 = 3;
const MP4: u32 = 4;
const WEBM: u32 = 5;
const AAC: u32 = 6;
const FLAC: u32 = 7;

fn tag(b: &[u8], at: usize, t: &[u8]) -> bool {
    b.get(at..).is_some_and(|s| s.starts_with(t))
}

fn audio(b: &[u8], recording: bool) -> u32 {
    let sync = b.len() > 2 && b[0] == 255 && b[1] & 0xe0 == 0xe0;
    let mpeg = b.starts_with(b"ID3") || (sync && (recording || b[1] & 6 != 0));
    let webm = b.len() > 4 && b.starts_with(b"\x1aE\xdf\xa3");
    // Recordings historically use a stricter minimum size and different
    // precedence than soundboard uploads, including ADTS handling.
    if recording {
        if b.len() < 12 {
            return 0;
        }
        if tag(b, 4, b"ftyp") {
            return MP4;
        }
    } else {
        if mpeg {
            return MPEG;
        }
        if sync && b[1] & 0xf6 == 0xf0 {
            return AAC;
        }
        if b.starts_with(b"fLaC") {
            return FLAC;
        }
    }
    if b.starts_with(b"OggS") {
        OGG
    } else if b.starts_with(b"RIFF") && tag(b, 8, b"WAVE") {
        WAV
    } else if tag(b, 4, b"ftyp") {
        MP4
    } else if webm {
        WEBM
    } else if mpeg {
        MPEG
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn identify(kind: u32) -> u32 {
    INPUT.with_borrow(|b| match kind {
        0 | 1 => audio(b, kind == 1),
        2 if b.starts_with(b"GIF87a") || b.starts_with(b"GIF89a") => 8,
        2 if b.starts_with(b"\x89PNG\r\n\x1a\n") => 9,
        2 if b.starts_with(&[255, 216, 255]) => 10,
        2 if b.starts_with(b"RIFF") && tag(b, 8, b"WEBP") => 11,
        3 if tag(b, 4, b"ftyp") => {
            if tag(b, 8, b"qt  ") {
                12
            } else {
                13
            }
        }
        3 if b.starts_with(b"\x1aE\xdf\xa3") => 14,
        _ => 0,
    })
}

fn read<const N: usize>(b: &[u8], at: usize) -> Option<[u8; N]> {
    b.get(at..)?.get(..N)?.try_into().ok()
}
fn be(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes(read(b, at)?))
}
fn le(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_le_bytes(read(b, at)?))
}

fn wav(b: &[u8]) -> Option<f64> {
    let mut at = 12;
    let mut rate = 0;
    while b.len().saturating_sub(at) >= 8 {
        let size = le(b, at + 4)? as usize;
        if tag(b, at, b"fmt ") {
            rate = le(b, at + 16)?;
        }
        if tag(b, at, b"data") && rate > 0 {
            return Some(size.min(b.len() - at - 8) as f64 / rate as f64 * 1000.0);
        }
        at = at.checked_add(8 + (size & 1))?.checked_add(size)?;
    }
    None
}

fn mp3(b: &[u8]) -> Option<f64> {
    let mut at = 0;
    if b.starts_with(b"ID3") {
        let size = b
            .get(6..10)?
            .iter()
            .fold(0usize, |s, v| (s << 7) | (v & 127) as usize);
        at = 10 + size + if b[5] & 16 != 0 { 10 } else { 0 };
    }
    let frame = b
        .get(at..)?
        .windows(4)
        .position(|w| w[0] == 255 && w[1] & 0xe6 == 0xe2)?;
    let b = &b[at + frame..];
    let version = (b[1] >> 3) & 3;
    let divisor = match version {
        3 => 1,
        2 => 2,
        0 => 4,
        _ => return None,
    };
    let rates = if version == 3 {
        [
            0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320,
        ]
    } else {
        [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
    };
    let kbps = *rates.get((b[2] >> 4) as usize)?;
    if kbps == 0 {
        return None;
    }
    let rate = [44100, 48000, 32000].get(((b[2] >> 2) & 3) as usize)? / divisor;
    let samples = if version == 3 { 1152.0 } else { 576.0 };
    let xing = 4 + match (version == 3, b[3] >> 6 == 3) {
        (true, false) => 32,
        (false, true) => 9,
        _ => 17,
    };
    let frames = if (tag(b, xing, b"Xing") || tag(b, xing, b"Info")) && be(b, xing + 4)? & 1 != 0 {
        be(b, xing + 8)?
    } else if tag(b, 36, b"VBRI") {
        be(b, 50)?
    } else {
        return Some(b.len() as f64 * 8.0 / kbps as f64);
    };
    Some(frames as f64 * samples / rate as f64 * 1000.0)
}

fn ogg(b: &[u8]) -> Option<f64> {
    let first = 27 + *b.get(26)? as usize;
    let (rate, skip) = if tag(b, first, b"\x01vorbis") {
        (le(b, first + 12)?, 0)
    } else if tag(b, first, b"OpusHead") {
        (48000, u16::from_le_bytes(read(b, first + 10)?))
    } else {
        return None;
    };
    let last = b.windows(4).rposition(|w| w == b"OggS")?;
    let pos = i64::from_le_bytes(read(b, last + 6)?);
    (rate > 0 && pos > 0).then(|| (pos as f64 - skip as f64) / rate as f64 * 1000.0)
}

fn mp4(b: &[u8]) -> Option<f64> {
    fn find(b: &[u8], mut at: usize, end: usize, name: &[u8]) -> Option<(usize, usize)> {
        while end.saturating_sub(at) >= 8 {
            let size = be(b, at)? as usize;
            if tag(b, at + 4, name) {
                return Some((at + 8, end.min(at.saturating_add(size))));
            }
            if size < 8 {
                return None;
            }
            at = at.checked_add(size)?;
        }
        None
    }
    let (start, end) = find(b, 0, b.len(), b"moov")?;
    let (at, _) = find(b, start, end, b"mvhd")?;
    let (scale, duration) = if *b.get(at)? == 1 {
        (
            be(b, at + 20)?,
            u64::from_be_bytes(read(b, at + 24)?) as f64,
        )
    } else {
        (be(b, at + 12)?, be(b, at + 16)? as f64)
    };
    (scale > 0).then(|| duration / scale as f64 * 1000.0)
}

#[no_mangle]
pub extern "C" fn duration(format: u32) -> f64 {
    INPUT.with_borrow(|b| {
        match format {
            WAV => wav(b),
            MPEG => mp3(b),
            OGG => ogg(b),
            MP4 => mp4(b),
            _ => None,
        }
        .unwrap_or(f64::NAN)
    })
}
