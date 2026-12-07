// The site's app downloads: a missing one says so instead of opening the site (the login page).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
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
