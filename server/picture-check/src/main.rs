//! The picture check's model in Rust (see ../scanner.mjs). Started by the server with the model's path:
//!   picture-check model/nsfw_mobilenet_v2.onnx
//! It prints "ready" once the model has loaded. Then for each picture it reads 224 x 224 x 3 bytes (RGB, row by row,
//! as sharp gives them) from its input and prints one line: the five scores, in nsfwjs's order (Drawing Hentai Neutral
//! Porn Sexy), separated by spaces. It ends when its input closes.
use std::io::{BufWriter, Read, Write};
use tract_onnx::prelude::*;

const SIDE: usize = 224;
const BYTES: usize = SIDE * SIDE * 3;

fn main() -> TractResult<()> {
    let path = std::env::args().nth(1).expect("usage: picture-check <model.onnx>");
    let model = tract_onnx::onnx()
        .model_for_path(&path)?
        .with_input_fact(0, f32::fact([1, SIDE, SIDE, 3]).into())?
        .into_optimized()?
        .into_runnable()?;
    let mut out = BufWriter::new(std::io::stdout().lock());
    writeln!(out, "ready")?;
    out.flush()?;
    let mut input = std::io::stdin().lock();
    let mut pixels = vec![0u8; BYTES];
    loop {
        match input.read_exact(&mut pixels) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(e) => return Err(e.into()),
        }
        // As nsfwjs: each value / 255.
        let tensor: Tensor =
            tract_ndarray::Array4::from_shape_fn((1, SIDE, SIDE, 3), |(_, y, x, c)| pixels[(y * SIDE + x) * 3 + c] as f32 / 255.0)
                .into();
        let result = model.run(tvec!(tensor.into()))?;
        let scores = result[0].to_array_view::<f32>()?;
        let line: Vec<String> = scores.iter().map(|s| s.to_string()).collect();
        writeln!(out, "{}", line.join(" "))?;
        out.flush()?;
    }
}
