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

test('an app hears in one answer whose pictures changed', async () => {
  const [ann, bob, cid, flo] = [await person('ann'), await person('bob'), await person('cid'), await person('flo')];
  const put = (who, bytes) => send('PUT', '/api/me/avatar', who.token, bytes);
  const etag = async who => (await send('GET', '/api/avatars/' + encodeURIComponent(who.username), flo.token)).headers.get('etag');
  const ask = async (versions, token = flo.token) => {
    const response = await send('POST', '/api/avatars/versions', token, JSON.stringify({ versions }), 'application/json');
    return [response.status, (await response.json()).versions];
  };
  for (const who of [ann, bob]) assert.equal((await put(who, png)).status, 200);
  const [one, two] = [await etag(ann), await etag(bob)];
  // The same, also for someone without a picture and someone who doesn't exist: nothing to say.
  assert.deepEqual(await ask({ [ann.username]: one, [bob.username]: two, [cid.username]: null, nobody: null }), [200, {}]);
  // Changed, new, taken down and gone, by the name that was asked for, however it's written.
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.equal((await put(ann, jpeg)).status, 200);
  assert.equal((await put(cid, png)).status, 200);
  assert.equal((await send('DELETE', '/api/me/avatar', bob.token)).status, 200);
  const upper = ann.username.toUpperCase();
  assert.deepEqual(await ask({ [upper]: one, [bob.username]: two, [cid.username]: null, nobody: one }),
    [200, { [upper]: await etag(ann), [bob.username]: null, [cid.username]: await etag(cid), nobody: null }]);
  assert.notEqual(await etag(ann), one);
  for (const nothing of [undefined, null, [], 'x', 5]) assert.equal((await ask(nothing))[0], 200, String(nothing));
  assert.equal((await ask(Object.fromEntries(Array.from({ length: 201 }, (_, i) => ['p' + i, null]))))[0], 400);
  assert.equal((await ask({}, 'wrong'))[0], 401);
});

test('asking whose pictures changed over and over leaves room for sending messages', async t => {
  const usual = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}) }).listen(0); // with the real limits
  t.after(() => { usual.closeAllConnections(); usual.close(); });
  await new Promise(resolve => usual.once('listening', resolve));
  const post = async (path, token, body) => {
    const response = await fetch(`http://127.0.0.1:${usual.address().port}/api/${path}`, { method: 'POST',
      headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) }, body: JSON.stringify(body) });
    return [response.status, await response.json()];
  };
  const [, { token }] = await post('signup', null, { username: 'gia', email: 'gia@example.com', password: 'password123' });
  const [, { group }] = await post('groups', token, { name: 'Team' });
  const answers = [];
  for (let i = 0; i < 260; i++) answers.push((await post('avatars/versions', token, { versions: {} }))[0]);
  assert.deepEqual([answers[0], answers.at(-1)], [200, 429]);
  assert.equal((await post(`channels/${group.channels[0].id}/messages`, token, { text: 'hi' }))[0], 200);
});

test('browsers keep pictures for themselves, and ask before showing them again', async () => {
  const [dee, eli] = [await person('dee'), await person('eli')];
  const get = (path, { etag, token = eli.token } = {}) => fetch(base + path, {
    headers: { ...(token && { authorization: 'Bearer ' + token }), ...(etag && { 'if-none-match': etag }) } });
  const kept = response => response.headers.get('cache-control');
  const avatar = '/api/avatars/' + encodeURIComponent(dee.username);
  assert.equal(kept(await get(avatar)), 'no-store'); // no picture: nothing to keep
  assert.equal((await send('PUT', '/api/me/avatar', dee.token, png)).status, 200);
  const first = await get(avatar), etag = first.headers.get('etag');
  assert.equal(kept(first), 'private, no-cache');
  assert.match(first.headers.get('vary'), /authorization/i);
  const again = await get(avatar, { etag });
  assert.deepEqual([again.status, kept(again)], [304, 'private, no-cache']);
  // Without a sign-in there's no answer, not even that it's still the same.
  const stranger = await get(avatar, { etag, token: null });
  assert.deepEqual([stranger.status, kept(stranger)], [401, 'no-store']);
  // Changed: in full. Taken away: gone, with nothing kept.
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.equal((await send('PUT', '/api/me/avatar', dee.token, jpeg, 'image/jpeg')).status, 200);
  const changed = await get(avatar, { etag });
  assert.equal(changed.status, 200);
  assert.deepEqual(Buffer.from(await changed.arrayBuffer()), jpeg);
  assert.equal((await send('DELETE', '/api/me/avatar', dee.token)).status, 200);
  const gone = await get(avatar, { etag: changed.headers.get('etag') });
  assert.deepEqual([gone.status, kept(gone)], [404, 'no-store']);

  // A banner asked for by its version never changes; without one (or with another) it's asked for each time.
  const id = (await (await send('GET', '/api/me', dee.token)).json()).user.id;
  const banner = `/api/banners/${id}`;
  assert.equal(kept(await get(banner)), 'no-store');
  const { profile } = await (await send('PUT', '/api/me/banner', dee.token, png)).json();
  const forever = 'private, max-age=31536000, immutable';
  for (const [query, expected] of [[`?v=${profile.banner}`, forever], ['?v=old', 'private, no-cache'], ['', 'private, no-cache'],
    [`?v=${profile.banner}&v=${profile.banner}`, 'private, no-cache']]) {
    const answer = await get(banner + query);
    assert.deepEqual([answer.status, kept(answer)], [200, expected], query);
    const same = await get(banner + query, { etag: answer.headers.get('etag') });
    assert.deepEqual([same.status, kept(same)], [304, expected], query);
  }
  assert.equal((await send('DELETE', '/api/me/banner', dee.token)).status, 200);
  const none = await get(`${banner}?v=${profile.banner}`);
  assert.deepEqual([none.status, kept(none)], [404, 'no-store']);
  assert.equal(kept(await send('GET', '/api/me', dee.token)), 'no-store'); // every other answer as before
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
