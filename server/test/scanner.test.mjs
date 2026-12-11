// The real picture check (scanner.mjs and its thread), when its optional packages are installed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findPictureCheck, pictureScanner } from '../scanner.mjs';

const installed = await import('nsfwjs').then(() => true, () => false);
const sharpThere = await import('sharp').then(() => true, () => false);

test('the picture check runs in its own thread', { skip: !installed && 'nsfwjs isn’t installed', timeout: 300e3 }, async () => {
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

// The Rust copy (picture-check/), when it's built: the same verdicts as the TensorFlow one, and not a picture is let
// through without stopping the check.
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

test('the Rust picture check gives the TensorFlow one’s scores', { skip: (!findPictureCheck('mobilenet') || !installed) && 'needs both', timeout: 300e3 }, async () => {
  const sharp = (await import('sharp')).default;
  const quiet = { error: () => {}, log: () => {} };
  const rust = pictureScanner({ log: quiet, rust: findPictureCheck('mobilenet') });
  const tf = pictureScanner({ log: quiet, rust: null });
  try {
    for (const [i, background] of ['#3366cc', '#f2c9a0', '#202020', '#ffffff'].entries()) {
      const picture = await sharp({ create: { width: 200 + i * 50, height: 150, channels: 3, noise: i % 2 ? { type: 'gaussian', mean: 128, sigma: 60 } : undefined, background } })
        .png().toBuffer();
      const a = await rust.check(picture), b = await tf.check(picture);
      assert.equal(a.verdict, b.verdict);
      assert.ok(Math.abs(a.explicit - b.explicit) <= 0.01 && Math.abs(a.sexy - b.sexy) <= 0.01, JSON.stringify([a, b]));
    }
    assert.equal(rust.backend, 'rust');
    assert.notEqual(tf.backend, 'rust');
  } finally {
    rust.close();
    tf.close();
  }
});
