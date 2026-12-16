// The site's app downloads: a missing one says so instead of opening the site (the login page).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
import { brotliCompressSync } from 'node:zlib';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  const webDir = mkdtempSync(join(tmpdir(), 'web-'));
  writeFileSync(join(webDir, 'index.html'), '<html>site</html>');
  mkdirSync(join(webDir, 'downloads'));
  writeFileSync(join(webDir, 'downloads', 'Destinova.apk'), 'apk');
  writeFileSync(join(webDir, 'main.dart.js'), 'console.log(1)');
  writeFileSync(join(webDir, 'main.dart.js.br'), brotliCompressSync('console.log(1)'));
  writeFileSync(join(webDir, 'noise.js'), 'console.log(2)');
  writeFileSync(join(webDir, 'home.html'), '<html>front page</html>');
  writeFileSync(join(webDir, 'features.html'), '<html>features</html>');
  writeFileSync(join(webDir, 'download.html'), '<html>downloads</html>');
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), webDir }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('a download that is there is sent, a missing one is a 404, other pages open the site', async () => {
  const apk = await fetch(base + '/downloads/Destinova.apk');
  assert.equal(apk.status, 200);
  assert.equal(await apk.text(), 'apk');
  const missing = await fetch(base + '/downloads/DestinovaSetup.exe');
  assert.equal(missing.status, 404);
  assert.match(await missing.text(), /isn’t available yet/);
  assert.equal(await (await fetch(base + '/some/page')).text(), '<html>site</html>');
});

test('public pages and the web app have separate routes', async () => {
  assert.equal(await (await fetch(base + '/')).text(), '<html>front page</html>');
  assert.equal(await (await fetch(base + '/features')).text(), '<html>features</html>');
  assert.equal(await (await fetch(base + '/download')).text(), '<html>downloads</html>');
  const app = await fetch(base + '/app');
  assert.equal(await app.text(), '<html>site</html>');
  assert.equal(app.headers.get('cache-control'), 'no-cache');
});

test('files squeezed ahead of time are sent squeezed to browsers that can open them', async () => {
  const squeezed = await fetch(base + '/main.dart.js', { headers: { 'accept-encoding': 'gzip, deflate, br' } });
  assert.equal(squeezed.status, 200);
  assert.equal(squeezed.headers.get('content-encoding'), 'br');
  assert.match(squeezed.headers.get('content-type'), /javascript/);
  assert.equal(squeezed.headers.get('cache-control'), 'no-cache');
  assert.equal(await squeezed.text(), 'console.log(1)'); // fetch opens it
  const plain = await fetch(base + '/main.dart.js', { headers: { 'accept-encoding': 'gzip' } });
  assert.equal(plain.headers.get('content-encoding'), null);
  assert.match(plain.headers.get('vary'), /Accept-Encoding/i);
  assert.equal(await plain.text(), 'console.log(1)');
  // A file without a squeezed copy is sent as it is.
  const other = await fetch(base + '/noise.js', { headers: { 'accept-encoding': 'br' } });
  assert.equal(other.headers.get('content-encoding'), null);
  assert.equal(await other.text(), 'console.log(2)');
  // Nothing outside the site.
  assert.equal(await (await fetch(base + '/..%2F..%2Fetc%2Fpasswd.js', { headers: { 'accept-encoding': 'br' } })).text(), '<html>site</html>');
});

test('precompressed files respect the browser’s encoding preferences', async () => {
  for (const [encoding, expected] of [['br;q=0, gzip', null], ['br;q=0, *;q=1', null], ['BR', 'br']]) {
    const response = await fetch(base + '/main.dart.js', { headers: { 'accept-encoding': encoding } });
    assert.equal(response.headers.get('content-encoding'), expected, encoding);
    assert.equal(await response.text(), 'console.log(1)');
  }
});
