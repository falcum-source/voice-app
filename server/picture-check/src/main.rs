//! The picture check's model in Rust (see ../scanner.mjs). Started by the server with the model's path and the side
//! of the square pictures it takes (224 when left out):
//!   picture-check model/nsfw_vit_tiny_384.onnx 384
//! It prints "ready" once the model has loaded. Then for each picture it reads side x side x 3 bytes (RGB, row by row,
//! as sharp gives them) from its input and prints one line: the model's scores, separated by spaces (NSFW SFW for
//! nsfw_vit_tiny_384; Drawing Hentai Neutral Porn Sexy for nsfwjs's nsfw_mobilenet_v2). It ends when its input closes.
use std::io::{BufWriter, Read, Write};
use tract_onnx::prelude::*;

fn main() -> TractResult<()> {
    let path = std::env::args().nth(1).expect("usage: picture-check <model.onnx> [side]");
    let side: usize = std::env::args().nth(2).map_or(224, |s| s.parse().expect("the side is a number"));
    let model = tract_onnx::onnx()
        .model_for_path(&path)?
        .with_input_fact(0, f32::fact([1, side, side, 3]).into())?
        .into_optimized()?
        .into_runnable()?;
    let mut out = BufWriter::new(std::io::stdout().lock());
    writeln!(out, "ready")?;
    out.flush()?;
    let mut input = std::io::stdin().lock();
    let mut pixels = vec![0u8; side * side * 3];
    loop {
        match input.read_exact(&mut pixels) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(e) => return Err(e.into()),
        }
        // Each value / 255 (as nsfwjs; the ViT model scales it further itself).
        let tensor: Tensor =
            tract_ndarray::Array4::from_shape_fn((1, side, side, 3), |(_, y, x, c)| pixels[(y * side + x) * 3 + c] as f32 / 255.0)
                .into();
        let result = model.run(tvec!(tensor.into()))?;
        let scores = result[0].to_plain_array_view::<f32>()?;
        let line: Vec<String> = scores.iter().map(|s| s.to_string()).collect();
        writeln!(out, "{}", line.join(" "))?;
        out.flush()?;
    }
}
