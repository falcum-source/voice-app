// The picture check's model (see scanner.mjs), in a thread of its own so checking a picture never holds up the rest of
// the server. Uses TensorFlow's native library (@tensorflow/tfjs-node: about 0.05 s a picture) when it's installed,
// else its plain JavaScript version (about 1 s).
import { parentPort } from 'node:worker_threads';
import util from 'node:util';
import { verdictOf } from './scanner.mjs';

// @tensorflow/tfjs-node still calls util.isNullOrUndefined and util.isArray, which Node 23+ removed: put them back.
util.isNullOrUndefined ??= value => value === null || value === undefined;
util.isArray ??= Array.isArray;

let loaded = null;
const load = async () => {
  let tf, backend = 'tensorflow';
  try {
    tf = await import('@tensorflow/tfjs-node');
  } catch {
    tf = await import('@tensorflow/tfjs');
    backend = 'cpu';
  }
  const nsfw = await import('nsfwjs');
  const sharp = (await import('sharp')).default;
  sharp.concurrency(1);
  await tf.setBackend(backend);
  const model = await nsfw.load('MobileNetV2');
  return { tf, sharp, model, backend: tf.getBackend() };
};

// The worst of a picture's frames (an animated GIF: its first, middle and last).
async function classify(bytes) {
  const { tf, sharp, model } = await (loaded ??= load());
  const pages = Math.max(1, (await sharp(bytes, { animated: true }).metadata()).pages ?? 1);
  const frames = [...new Set([0, Math.floor(pages / 2), pages - 1])];
  let worst = null;
  for (const page of frames) {
    const { data, info } = await sharp(bytes, { page }).resize(224, 224, { fit: 'fill' }).removeAlpha().raw()
      .toBuffer({ resolveWithObject: true });
    const tensor = tf.tensor3d(new Uint8Array(data), [info.height, info.width, 3], 'int32');
    try {
      const scores = Object.fromEntries((await model.classify(tensor, 5)).map(p => [p.className, p.probability]));
      const result = verdictOf(scores);
      if (!worst || result.explicit + result.sexy / 2 > worst.explicit + worst.sexy / 2) worst = result;
    } finally {
      tensor.dispose();
    }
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
