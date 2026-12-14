# The picture check's models

`nsfw_vit_tiny_384.onnx` is the one the server uses: Marqo's nsfw-image-detection-384 (a ViT-Tiny, Apache 2.0 licence,
https://huggingface.co/Marqo/nsfw-image-detection-384), converted to ONNX by `export_vit.py`. It takes 1 x 384 x 384 x 3
values 0..1 (RGB, each byte / 255) and gives two scores, NSFW and SFW. The Rust program runs it alongside
MobileNetV2 and uses the milder verdict when the two disagree.
To make it again: `pip install torch timm onnx`, then `python3 export_vit.py nsfw_vit_tiny_384.onnx`.

`nsfw_mobilenet_v2.onnx` is nsfwjs's MobileNetV2 model (nsfwjs 4.3.0, MIT licence, https://github.com/infinitered/nsfwjs),
converted from TensorFlow.js to ONNX by `convert.py`, with each batch normalisation folded into the convolution before
it. The Rust program and WebAssembly worker both
use this file. Without the Rust program, the worker runs MobileNetV2 alone. If WebAssembly or the model file
is unavailable, the worker loads the original nsfwjs model using TensorFlow.js.

To make it again: save the model from Node (`(await nsfw.load('MobileNetV2')).model.save('file://tfjs-model')` with
@tensorflow/tfjs-node), then `python3 convert.py tfjs-model nsfw_mobilenet_v2.onnx` (needs numpy and onnx).
