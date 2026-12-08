// The real picture check (scanner.mjs and its thread), when its optional packages are installed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pictureScanner } from '../scanner.mjs';

const installed = await import('nsfwjs').then(() => true, () => false);

test('the picture check runs in its own thread', { skip: !installed && 'nsfwjs isn’t installed', timeout: 300e3 }, async () => {
  const sharp = (await import('sharp')).default;
  const scanner = pictureScanner({ log: { error: () => {}, log: () => {} } });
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
