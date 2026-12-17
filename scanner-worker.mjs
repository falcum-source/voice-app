// Local MobileNetV2 fallback when the Rust program isn't installed. Both backends
// run in this worker, with the same input pixels, class order and thresholds.
import { parentPort } from 'node:worker_threads';
import { readFile } from 'node:fs/promises';
import { mobileNet, verdictOf } from './scanner.mjs';

async function loadWasm() {
  const ort = await import('onnxruntime-web');
  ort.env.wasm.numThreads = 1;
  const bytes = await readFile(new URL(`./picture-check/model/${mobileNet.file}`, import.meta.url));
  const model = await ort.InferenceSession.create(bytes, { executionProviders: ['wasm'] });
  const side = mobileNet.side;
  return async data => {
    const pixels = new Float32Array(data.length);
    for (let i = 0; i < pixels.length; i++) pixels[i] = data[i] / 255;
    const input = new ort.Tensor('float32', pixels, [1, side, side, 3]);
    const output = await model.run({ [model.inputNames[0]]: input });
    return mobileNet.verdict(output[model.outputNames[0]].data);
  };
}

// Keep the original JavaScript fallback for installations without WASM or the ONNX file.
async function loadJavaScript() {
  const tf = await import('@tensorflow/tfjs');
  const nsfw = await import('nsfwjs');
  await tf.setBackend('cpu');
  const model = await nsfw.load('MobileNetV2');
  return async data => {
    const tensor = tf.tensor3d(new Uint8Array(data), [mobileNet.side, mobileNet.side, 3], 'int32');
    try {
      const predictions = await model.classify(tensor, 5);
      return verdictOf(Object.fromEntries(predictions.map(p => [p.className, p.probability])));
    } finally {
      tensor.dispose();
    }
  };
}

let loaded = null;
async function load() {
  const sharp = (await import('sharp')).default;
  sharp.concurrency(1);
  try {
    return { sharp, score: await loadWasm(), backend: 'wasm' };
  } catch {
    return { sharp, score: await loadJavaScript(), backend: 'cpu' };
  }
}

// The worst of a picture's frames (an animated GIF: its first, middle and last).
async function classify(bytes) {
  const { sharp, score } = await (loaded ??= load());
  const { side, fit, kernel } = mobileNet;
  const pages = Math.max(1, (await sharp(bytes, { animated: true }).metadata()).pages ?? 1);
  const frames = [...new Set([0, Math.floor(pages / 2), pages - 1])];
  let worst = null;
  for (const page of frames) {
    const data = await sharp(bytes, { page }).resize(side, side, { fit, kernel }).removeAlpha().raw().toBuffer();
    const result = await score(data);
    if (!worst || result.explicit + result.sexy / 2 > worst.explicit + worst.sexy / 2) worst = result;
  }
  return worst;
}
parentPort.on('message', async ({ id, kind, bytes }) => {
  try {
    if (kind === 'load') {
      const { backend } = await (loaded ??= load());
      parentPort.postMessage({ id, result: { backend } });
    } else {
      parentPort.postMessage({ id, result: await classify(Buffer.from(bytes)) });
    }
  } catch (error) {
    // A picture sharp can't read is just that picture; a model that can't load is reported as such.
    const broken = await loaded?.then(() => false, () => true) ?? true;
    parentPort.postMessage({ id, error: error.message, broken });
  }
});
