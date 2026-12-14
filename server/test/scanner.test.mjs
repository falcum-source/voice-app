// The real picture check (scanner.mjs and its thread), when its optional packages are installed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findPictureCheck, pictureScanner, verdictOf } from '../scanner.mjs';

const wasm = await import('onnxruntime-web').then(() => true, () => false);
const js = await import('nsfwjs').then(() => true, () => false);
const installed = js || wasm;
const sharpThere = await import('sharp').then(() => true, () => false);

test('the picture check runs in its own thread', { skip: (!installed || !sharpThere) && 'needs sharp and a scanner backend', timeout: 300e3 }, async () => {
  const sharp = (await import('sharp')).default;
  const scanner = pictureScanner({ log: { error: () => {}, log: () => {} }, rust: null });
  try {
    await scanner.warm();
    assert.equal(scanner.status, true);
    const blue = await sharp({ create: { width: 300, height: 200, channels: 3, background: '#3366cc' } }).png().toBuffer();
    assert.equal((await scanner.check(blue)).verdict, 'ok');
    // Something that isn't a picture is just let through, and the check stays on.
    assert.equal(await scanner.check(Buffer.from('not a picture')), null);
    assert.equal(scanner.enabled, true);
    assert.equal((await scanner.check(blue)).verdict, 'ok');
  } finally {
    scanner.close();
  }
});

test('the WebAssembly worker agrees with the original JavaScript model', {
  skip: !(wasm && js && sharpThere) && 'needs both worker backends and sharp', timeout: 60e3,
}, async () => {
  const sharp = (await import('sharp')).default;
  const tf = await import('@tensorflow/tfjs');
  const nsfw = await import('nsfwjs');
  const scanner = pictureScanner({ rust: null });
  try {
    await scanner.warm();
    assert.equal(scanner.backend, 'wasm');
    const data = Buffer.alloc(224 * 224 * 3);
    for (let i = 0; i < data.length; i++) data[i] = (i * 17 + (i >> 10) * 9) % 256;
    const image = await sharp(data, { raw: { width: 224, height: 224, channels: 3 } }).png().toBuffer();
    const model = await nsfw.load('MobileNetV2');
    const input = tf.tensor3d(new Uint8Array(data), [224, 224, 3], 'int32');
    try {
      const scores = await model.classify(input, 5);
      const expected = verdictOf(Object.fromEntries(scores.map(p => [p.className, p.probability])));
      assert.deepEqual(await scanner.check(image), expected);
    } finally {
      input.dispose();
      model.dispose();
    }
  } finally {
    scanner.close();
  }
});

test('the picture check runs in Rust when it’s built', { skip: (!findPictureCheck() || !sharpThere) && 'picture-check isn’t built', timeout: 60e3 }, async () => {
  const sharp = (await import('sharp')).default;
  const scanner = pictureScanner({ log: { error: () => {}, log: () => {} } });
  try {
    await scanner.warm();
    assert.equal(scanner.status, true);
    assert.equal(scanner.backend, 'rust');
    const blue = await sharp({ create: { width: 300, height: 200, channels: 3, background: '#3366cc' } }).png().toBuffer();
    assert.equal((await scanner.check(blue)).verdict, 'ok');
    assert.equal(await scanner.check(Buffer.from('not a picture')), null);
    assert.equal(scanner.enabled, true);
    const gif = await sharp({ create: { width: 64, height: 192, channels: 4, background: '#ffcc00' } })
      .gif().toBuffer().then(b => sharp(b, { pages: -1 }).toBuffer()).catch(() => blue);
    assert.equal((await scanner.check(gif)).verdict, 'ok');
  } finally {
    scanner.close();
  }
});

test('the Rust and worker MobileNetV2 scores agree', { skip: (!findPictureCheck('mobilenet') || !installed) && 'needs both', timeout: 300e3 }, async () => {
  const sharp = (await import('sharp')).default;
  const quiet = { error: () => {}, log: () => {} };
  const rust = pictureScanner({ log: quiet, rust: findPictureCheck('mobilenet') });
  const worker = pictureScanner({ log: quiet, rust: null });
  try {
    for (const [i, background] of ['#3366cc', '#f2c9a0', '#202020', '#ffffff'].entries()) {
      const picture = await sharp({ create: { width: 200 + i * 50, height: 150, channels: 3, noise: i % 2 ? { type: 'gaussian', mean: 128, sigma: 60 } : undefined, background } })
        .png().toBuffer();
      const a = await rust.check(picture), b = await worker.check(picture);
      assert.equal(a.verdict, b.verdict);
      assert.ok(Math.abs(a.explicit - b.explicit) <= 0.01 && Math.abs(a.sexy - b.sexy) <= 0.01, JSON.stringify([a, b]));
    }
    assert.equal(rust.backend, 'rust');
    assert.notEqual(worker.backend, 'rust');
  } finally {
    rust.close();
    worker.close();
  }
});
