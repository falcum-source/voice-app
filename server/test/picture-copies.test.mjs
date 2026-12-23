// Copies of pictures at what the apps show of them (picture-copies.mjs): the same picture, behind the same checks as the
// picture itself, and gone with it.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { createApp } from '../app.mjs';
import { createCopies } from '../picture-copies.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const sharp = await import('sharp').then(m => m.default, () => null);
const skip = !sharp && 'sharp isn’t installed';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const call = (method, path, token, body, headers = {}) => fetch(base + path, { method,
  headers: { ...(token && { authorization: 'Bearer ' + token }), ...(body && { 'content-type': Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json' }), ...headers },
  ...(body && { body: Buffer.isBuffer(body) ? body : JSON.stringify(body) }) });
const bytesOf = async response => Buffer.from(await response.arrayBuffer());
const pixels = (bytes, options) => sharp(bytes, options).ensureAlpha().raw().toBuffer();
async function person(username) {
  const { token, user } = await (await call('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' })).json();
  return { token, username: user.username, id: user.id };
}
/// The bytes at `path` fetched like the app does on a network that cuts connections.
async function inPieces(path, token) {
  const parts = [];
  let total = Infinity, etag;
  for (let at = 0; at < total; at += 8000) {
    const response = await call('GET', path, token, null, { range: `bytes=${at}-${at + 7999}` });
    assert.equal(response.status, 206);
    const size = Number(response.headers.get('content-range').split('/')[1]);
    if (at) assert.deepEqual([size, response.headers.get('etag')], [total, etag]);
    total = size;
    etag = response.headers.get('etag');
    parts.push(await bytesOf(response));
  }
  return Buffer.concat(parts);
}
/// A moving picture of `count` frames of coloured noise (`seed` makes it another one), see-through at its left edge.
async function gif(count, { width = 96, height = 64, seed = 1 } = {}) {
  const data = Buffer.alloc(width * height * count * 4);
  for (let i = 0; i < data.length; i += 4) {
    const x = (i / 4) % width;
    data.set([(i * seed) % 7 * 36, (i * 3 * seed) % 11 * 20, x, x < 8 ? 0 : 255], i);
  }
  return sharp(data, { raw: { width, height: height * count, channels: 4, pageHeight: height } })
    .gif({ delay: Array(count).fill(80), effort: 1 }).toBuffer();
}
/// What `ask` gives of copies of what `fill` put in a database another program is writing to, as in a live update.
async function whileWritten(fill, ask) {
  const folder = mkdtempSync(join(tmpdir(), 'copies-')), db = openDatabase(folder);
  const other = new DatabaseSync(join(folder, 'destinova.db'));
  try {
    db.exec('PRAGMA foreign_keys = OFF');
    fill(db);
    other.exec('BEGIN IMMEDIATE');
    return await ask(createCopies({ db, log: { error() {} } }));
  } finally {
    other.close();
    db.close();
    rmSync(folder, { recursive: true });
  }
}
const pause = () => new Promise(resolve => setTimeout(resolve, 5)); // pictures are told apart by when they were set

test('a moving profile picture comes as its first frame when only that is asked for', { skip }, async () => {
  const [ana, ben] = [await person('stillana'), await person('stillben')];
  const path = '/api/avatars/' + encodeURIComponent(ana.username);
  const moving = await gif(6);
  assert.equal((await call('PUT', '/api/me/avatar', ana.token, moving)).status, 200);
  const whole = await call('GET', path, ben.token), still = await call('GET', path + '?still=1', ben.token);
  // Apps that don't ask get what they always did.
  assert.deepEqual([whole.headers.get('content-type'), whole.headers.get('x-moving')], ['image/gif', null]);
  assert.deepEqual(await bytesOf(whole), moving);
  assert.deepEqual([still.status, still.headers.get('content-type'), still.headers.get('x-moving'), still.headers.get('cache-control')],
    [200, 'image/png', '1', 'private, no-cache']);
  // One version for both, so the apps' check of whose pictures changed covers either.
  assert.equal(still.headers.get('etag'), whole.headers.get('etag'));
  const frame = await bytesOf(still), size = await sharp(frame).metadata();
  assert.deepEqual([size.format, size.width, size.height, size.pages], ['png', 96, 64, undefined]);
  assert.deepEqual(await pixels(frame), await pixels(moving, { page: 0, pages: 1 }));
  assert.ok(frame.length < moving.length / 3);
  assert.deepEqual(await inPieces(path + '?still=1', ben.token), frame);
  assert.equal((await call('GET', path + '?still=1', ben.token, null, { 'if-none-match': still.headers.get('etag') })).status, 304);
  assert.equal((await call('GET', path + '?still=1')).status, 401);

  // Another picture: its own still, and nothing left of the one before. Anything that isn't a GIF is sent as it is.
  await pause();
  const other = await gif(5, { seed: 5 });
  assert.equal((await call('PUT', '/api/me/avatar', ana.token, other)).status, 200);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills').get().n, 0);
  assert.deepEqual(await pixels(await bytesOf(await call('GET', path + '?still=1', ben.token))), await pixels(other, { page: 0, pages: 1 }));
  await pause();
  const movingWebp = await sharp(moving, { animated: true }).webp({ lossless: true }).toBuffer();
  for (const bytes of [frame, movingWebp]) {
    assert.equal((await call('PUT', '/api/me/avatar', ana.token, bytes)).status, 200);
    const answer = await call('GET', path + '?still=1', ben.token);
    assert.equal(answer.headers.get('x-moving'), null);
    assert.deepEqual(await bytesOf(answer), bytes);
    await pause();
  }
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills').get().n, 0);
});

test('a still goes with the picture it is from: taken away, blocked, or its owner gone', { skip }, async () => {
  const [cat, dan] = [await person('stillcat'), await person('stilldan')];
  const path = '/api/avatars/' + encodeURIComponent(cat.username) + '?still=1';
  const kept = () => db.prepare('SELECT COUNT(*) AS n FROM avatar_stills WHERE user_id = ?').get(cat.id).n;
  const put = async bytes => {
    await pause();
    assert.equal((await call('PUT', '/api/me/avatar', cat.token, bytes)).status, 200);
    assert.equal((await call('GET', path, dan.token)).status, 200);
    assert.equal(kept(), 1);
  };
  const moving = await gif(4);
  await put(moving);
  assert.equal((await call('DELETE', '/api/me/avatar', cat.token)).status, 200);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);

  // A saved look put back shows its own still again.
  await put(moving);
  const { save } = await (await call('POST', '/api/me/profile-saves', cat.token)).json();
  await put(await gif(4, { seed: 9 }));
  assert.equal((await call('POST', `/api/me/profile-saves/${save.id}/use`, cat.token)).status, 200);
  assert.deepEqual(await pixels(await bytesOf(await call('GET', path, dan.token))), await pixels(moving, { page: 0, pages: 1 }));

  // As moderation.mjs takes a blocked one off the account.
  db.prepare('DELETE FROM avatars WHERE user_id = ?').run(cat.id);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);

  await put(await gif(4, { seed: 3 }));
  db.prepare('DELETE FROM users WHERE id = ?').run(cat.id);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);
});

test('a picture changed or taken away while its still is made is not sent any more', { skip }, async () => {
  const eve = await person('stilleve');
  const path = '/api/avatars/' + encodeURIComponent(eve.username) + '?still=1';
  const [first, second] = [await gif(3), await gif(3, { seed: 11 })];
  assert.equal((await call('PUT', '/api/me/avatar', eve.token, first)).status, 200);
  await pause();
  // A copier of its own, held up at the moment it starts.
  let go;
  const held = new Promise(resolve => { go = resolve; });
  const copies = createCopies({ db, load: () => held.then(() => sharp) });
  const at = () => db.prepare('SELECT updated_at FROM avatars WHERE user_id = ?').get(eve.id)?.updated_at;
  const before = at(), made = copies.avatarStill(eve.id, before);
  assert.equal((await call('PUT', '/api/me/avatar', eve.token, second)).status, 200);
  go();
  assert.equal(await made, null);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills WHERE user_id = ?').get(eve.id).n, 0);
  const now = await copies.avatarStill(eve.id, at());
  assert.deepEqual(await pixels(now), await pixels(second, { page: 0, pages: 1 }));
  assert.deepEqual(await bytesOf(await call('GET', path, eve.token)), now);
});

test('a moving picture whose first frame leaves some of it empty is sent itself', { skip }, async () => {
  const gus = await person('stillgus');
  const wider = await gif(4);
  wider.writeUInt16LE(120, 6); // the apps leave the rest see-through, a still would have it black
  assert.equal((await call('PUT', '/api/me/avatar', gus.token, wider)).status, 200);
  const answer = await call('GET', '/api/avatars/' + encodeURIComponent(gus.username) + '?still=1', gus.token);
  assert.deepEqual([answer.headers.get('content-type'), answer.headers.get('x-moving')], ['image/gif', null]);
  assert.deepEqual(await bytesOf(answer), wider);
});

test('a still that can’t be written down is sent all the same', { skip }, async () => {
  const moving = await gif(4);
  const still = await whileWritten(db => db.prepare("INSERT INTO avatars VALUES ('ana', ?, 'image/gif', 1)").run(moving), copies => copies.avatarStill('ana', 1));
  assert.deepEqual(await pixels(still), await pixels(moving, { page: 0, pages: 1 }));
});

test('without sharp, or with a picture it can’t read, the picture itself is sent', async () => {
  const fay = await person('stillfay');
  const path = '/api/avatars/' + encodeURIComponent(fay.username) + '?still=1';
  const odd = Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.alloc(9000, 7)]);
  assert.equal((await call('PUT', '/api/me/avatar', fay.token, odd)).status, 200);
  const at = db.prepare('SELECT updated_at FROM avatars WHERE user_id = ?').get(fay.id).updated_at;
  let loaded = 0;
  const without = createCopies({ db, load: async () => { loaded++; return null; } });
  assert.equal(await without.avatarStill(fay.id, at), null);
  assert.equal(loaded, 1);
  for (let i = 0; i < 2; i++) {
    const answer = await call('GET', path, fay.token);
    assert.deepEqual([answer.status, answer.headers.get('content-type'), answer.headers.get('x-moving')], [200, 'image/gif', null]);
    assert.deepEqual(await bytesOf(answer), odd);
  }
  assert.deepEqual(await inPieces(path, fay.token), odd);
  // Tried once, not at every request.
  if (sharp) assert.equal(db.prepare('SELECT image FROM avatar_stills WHERE user_id = ?').get(fay.id).image, null);
});
