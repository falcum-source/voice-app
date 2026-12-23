// The real picture check (scanner.mjs and its thread), when its optional packages are installed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { findPictureCheck, pictureScanner, verdictOf, verdictOfNsfw } from '../scanner.mjs';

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

// Stand-ins for the Rust program with both models: a picture's colour says what they make of it (red: the first
// model's score; green and blue: "porn" and "sexy" of the second, which stops at full blue).
test('the second model is only asked about a picture the first one has doubts about', { skip: !sharpThere && 'needs sharp', timeout: 120e3 }, async t => {
  const sharp = (await import('sharp')).default;
  const folder = mkdtempSync(join(tmpdir(), 'destinova-scanner-test-'));
  t.after(() => rmSync(folder, { recursive: true, force: true, maxRetries: 12, retryDelay: 100 }));
  const log = join(folder, 'log');
  const model = (kind, answer) => {
    const file = join(folder, `${kind}.mjs`);
    writeFileSync(file, `import { appendFileSync } from 'node:fs';
      const size = process.argv[2] ** 2 * 3;
      let got = [], length = 0;
      console.log('ready');
      process.stdin.on('data', chunk => {
        got.push(chunk); length += chunk.length;
        if (length < size) return;
        const [r, g, b] = [...Buffer.concat(got).subarray(0, 3)].map(x => x / 255);
        got = []; length = 0;
        appendFileSync(${JSON.stringify(log)}, '${kind} ');
        ${answer}
      });`);
    return { bin: process.execPath, model: file, kind };
  };
  const scanner = pictureScanner({ log: { error() {}, log() {} }, rust: model('vit', 'console.log(r, 1 - r);'),
    second: model('mobilenet', 'if (b === 1) process.exit(); console.log(0, 0, 0, g, b);') });
  t.after(() => scanner.close());
  const solid = ([r, g, b]) => sharp({ create: { width: 40, height: 40, channels: 3, background: { r, g, b } } });
  const asked = async bytes => {
    writeFileSync(log, '');
    return [await scanner.check(bytes), readFileSync(log, 'utf8').trim()];
  };
  await scanner.warm();
  assert.equal(scanner.status, true);
  const severity = ['ok', 'review', 'block'];
  const seen = new Set();
  for (const r of [0, 100, 178, 179, 200, 216, 217, 255]) for (const [g, b] of [[0, 0], [102, 0], [0, 217], [204, 0], [254, 254]]) {
    const first = verdictOfNsfw(r / 255), second = verdictOf({ Porn: g / 255, Sexy: b / 255 });
    const verdict = severity[Math.min(severity.indexOf(first.verdict), severity.indexOf(second.verdict))];
    const [result, models] = await asked(await solid([r, g, b]).png().toBuffer());
    assert.deepEqual(result, { ...first, verdict }, `${r} ${g} ${b}`); // the first one's scores, the milder verdict
    assert.equal(models, first.verdict === 'ok' ? 'vit' : 'vit mobilenet', `${r} ${g} ${b}`);
    seen.add(`${first.verdict} ${second.verdict}`);
  }
  assert.equal(seen.size, 9); // every pair of verdicts
  // An animated one: its first, middle and last frame, and the worst counts.
  const moving = async colours => sharp(await Promise.all(colours.map(c => solid(c).png().toBuffer())), { join: { animated: true } }).gif().toBuffer();
  const [fine, too, bad] = [[0, 0, 0], [90, 0, 0], [255, 255, 0]];
  assert.deepEqual((await asked(await moving([fine, too, bad]))).map(x => x.verdict ?? x), ['block', 'vit vit vit mobilenet']);
  assert.deepEqual((await asked(await moving([bad, fine, too]))).map(x => x.verdict ?? x), ['block', 'vit mobilenet vit vit']);
  // Without the second one's answer a doubtful picture isn't judged, as ever.
  assert.equal((await asked(await solid([255, 0, 255]).png().toBuffer()))[0], null);
  assert.equal((await asked(await solid([255, 255, 0]).png().toBuffer()))[0].verdict, 'block');
});
