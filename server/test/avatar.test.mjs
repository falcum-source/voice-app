// Profile pictures: setting, viewing by username, replacing, removing, and refusing what isn't a picture.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

async function person(username) {
  const response = await fetch(base + '/api/signup', {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: `${username}@example.com`, username, password: 'password123' }),
  });
  const body = await response.json();
  return { token: body.token, username: body.user.username };
}
const send = (method, path, token, body, type = 'image/png') =>
  fetch(base + path, { method, headers: { authorization: 'Bearer ' + token, 'content-type': type }, body });

const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from('rest of a png')]);
const gif = Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.from('rest of a gif')]);
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from('rest of a jpeg')]);

test('set, view, replace and remove a profile picture', async () => {
  const [ana, ben] = [await person('ana'), await person('ben')];

  const anaPath = '/api/avatars/' + encodeURIComponent(ana.username);
  assert.equal((await send('GET', anaPath, ben.token)).status, 404);
  assert.equal((await fetch(base + anaPath)).status, 401);

  assert.equal((await send('PUT', '/api/me/avatar', ana.token, png)).status, 200);
  const seen = await send('GET', '/api/avatars/' + encodeURIComponent(ana.username.toUpperCase()), ben.token);
  assert.equal(seen.status, 200);
  assert.equal(seen.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await seen.arrayBuffer()), png);

  assert.equal((await send('PUT', '/api/me/avatar', ana.token, jpeg, 'image/jpeg')).status, 200);
  const replaced = await send('GET', anaPath, ana.token);
  assert.equal(replaced.headers.get('content-type'), 'image/jpeg');
  assert.deepEqual(Buffer.from(await replaced.arrayBuffer()), jpeg);

  // GIFs are kept as they are, so they stay animated, and may be bigger than still pictures.
  const bigGif = Buffer.concat([gif, Buffer.alloc(1024 * 1024)]);
  assert.equal((await send('PUT', '/api/me/avatar', ana.token, bigGif, 'image/gif')).status, 200);
  const animated = await send('GET', anaPath, ben.token);
  assert.equal(animated.headers.get('content-type'), 'image/gif');
  assert.deepEqual(Buffer.from(await animated.arrayBuffer()), bigGif);

  // Checking again with the ETag gets "not modified".
  const etag = animated.headers.get('etag');
  assert.ok(etag);
  const again = await fetch(base + anaPath, { headers: { authorization: 'Bearer ' + ben.token, 'if-none-match': etag } });
  assert.equal(again.status, 304);

  assert.equal((await send('DELETE', '/api/me/avatar', ana.token)).status, 200);
  assert.equal((await send('GET', anaPath, ben.token)).status, 404);
});

test('only pictures, and not huge ones', async () => {
  const cy = await person('cy');
  const notImage = await send('PUT', '/api/me/avatar', cy.token, Buffer.from('<script>alert(1)</script>'), 'text/html');
  assert.equal(notImage.status, 400);
  assert.match((await notImage.json()).error, /PNG, JPEG, WebP or GIF/);
  assert.equal((await send('PUT', '/api/me/avatar', cy.token, Buffer.alloc(0))).status, 400);
  // Up to 5 MB.
  const fourMb = Buffer.concat([gif, Buffer.alloc(4 * 1024 * 1024)]);
  assert.equal((await send('PUT', '/api/me/avatar', cy.token, fourMb, 'image/gif')).status, 200);
  assert.equal((await send('DELETE', '/api/me/avatar', cy.token)).status, 200);
  const huge = Buffer.concat([png, Buffer.alloc(5 * 1024 * 1024)]);
  const tooBig = await send('PUT', '/api/me/avatar', cy.token, huge);
  assert.equal(tooBig.status, 413);
  assert.match((await tooBig.json()).error, /up to 5 MB/);
  assert.equal((await send('GET', '/api/avatars/' + encodeURIComponent(cy.username), cy.token)).status, 404);
});
