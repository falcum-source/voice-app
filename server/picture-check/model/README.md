# The picture check's model

`nsfw_mobilenet_v2.onnx` is nsfwjs's MobileNetV2 model (nsfwjs 4.3.0, MIT licence, https://github.com/infinitered/nsfwjs),
converted from TensorFlow.js to ONNX by `convert.py`, with each batch normalisation folded into the convolution before
it. Its scores match the TensorFlow.js model's within a millionth (`server/test/scanner.test.mjs` compares them when
both are installed).

To make it again: save the model from Node (`(await nsfw.load('MobileNetV2')).model.save('file://tfjs-model')` with
@tensorflow/tfjs-node), then `python3 convert.py tfjs-model nsfw_mobilenet_v2.onnx` (needs numpy and onnx).
