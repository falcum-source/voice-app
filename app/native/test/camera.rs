// Standalone comparison only. No Rust runtime is linked into ReplayKit.
use std::{hint::black_box, time::Instant};

#[cfg(swift_camera)]
extern "C" {
    fn swift_camera_copy(
        y: *const u8,
        sy: usize,
        u: *const u8,
        su: usize,
        v: *const u8,
        sv: usize,
        dst: *mut u8,
        dy: usize,
        uv: *mut u8,
        duv: usize,
        w: usize,
        h: usize,
    );
}

fn measure(name: &str, mut copy: impl FnMut(&mut [u8], &mut [u8]), expected: (&[u8], &[u8])) {
    let mut y = vec![0xcd; expected.0.len()];
    let mut uv = vec![0xcd; expected.1.len()];
    copy(&mut y, &mut uv);
    assert_eq!((&y[..], &uv[..]), expected);
    let mut samples = [0; 31];
    for sample in &mut samples {
        let start = Instant::now();
        copy(black_box(&mut y), black_box(&mut uv));
        *sample = start.elapsed().as_nanos();
    }
    samples.sort_unstable();
    println!("{name} median {} us", samples[15] / 1000);
}

fn main() {
    for (w, h, pad) in [
        (1usize, 1usize, 0),
        (641, 359, 7),
        (1280, 720, 0),
        (1920, 1080, 32),
    ] {
        let (cw, ch) = (w.div_ceil(2), h.div_ceil(2));
        let (sy, su, sv, dy, duv) = (w + pad, cw + pad, cw + 2 * pad, w + 3 * pad, 2 * cw + pad);
        let plane =
            |len: usize, seed: usize| (0..len).map(|i| (i * 37 + seed) as u8).collect::<Vec<_>>();
        let (y, u, v) = (plane(sy * h, 1), plane(su * ch, 2), plane(sv * ch, 3));
        let mut luma = vec![0xcd; dy * h];
        let mut chroma = vec![0xcd; duv * ch];
        for i in 0..h * w {
            luma[i / w * dy + i % w] = y[i / w * sy + i % w];
        }
        for i in 0..cw * ch {
            let at = i / cw * duv + 2 * (i % cw);
            chroma[at] = u[i / cw * su + i % cw];
            chroma[at + 1] = v[i / cw * sv + i % cw];
        }
        println!("{w}x{h} padding {pad}");
        let expected = (&luma[..], &chroma[..]);
        measure(
            "Rust",
            |dst, uv| {
                if sy == w && dy == w {
                    dst.copy_from_slice(&y);
                } else {
                    for (line, src) in dst.chunks_exact_mut(dy).zip(y.chunks_exact(sy)) {
                        line[..w].copy_from_slice(&src[..w]);
                    }
                }
                for ((line, cb), cr) in uv
                    .chunks_exact_mut(duv)
                    .zip(u.chunks_exact(su))
                    .zip(v.chunks_exact(sv))
                {
                    for ((pair, a), b) in line[..2 * cw].chunks_exact_mut(2).zip(cb).zip(cr) {
                        pair[0] = *a;
                        pair[1] = *b;
                    }
                }
            },
            expected,
        );
        #[cfg(swift_camera)]
        measure(
            "Swift",
            |dst, uv| unsafe {
                // All planes cover their full strides and the writable planes are disjoint.
                swift_camera_copy(
                    y.as_ptr(),
                    sy,
                    u.as_ptr(),
                    su,
                    v.as_ptr(),
                    sv,
                    dst.as_mut_ptr(),
                    dy,
                    uv.as_mut_ptr(),
                    duv,
                    w,
                    h,
                );
            },
            expected,
        );
    }
}
