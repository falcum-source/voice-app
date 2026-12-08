// Pictures and uploads in small pieces (pieces.mjs), for networks that cut connections after a few KB.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, dir;
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'destinova-pieces-test-'));
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mediaDir: join(dir, 'media') }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); rmSync(dir, { recursive: true, force: true }); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const PIECE = 8000;
// As the app does on such a network: the bytes in pieces, then the usual request with x-upload.
async function upload(method, path, token, bytes, type, { leaveOut = false } = {}) {
  const start = await api('POST', '/api/uploads', { token, body: { size: bytes.length } });
  if (start.status !== 200) return start;
  for (let at = 0; at < bytes.length; at += PIECE) {
    if (leaveOut && at === PIECE) continue;
    const piece = await fetch(`${base}/api/uploads/${start.body.id}?at=${at}`, {
      method: 'PUT', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/octet-stream' },
      body: bytes.subarray(at, at + PIECE),
    });
    assert.equal(piece.status, 200);
  }
  const done = await fetch(base + path, { method, headers: { authorization: 'Bearer ' + token, 'content-type': type, 'x-upload': start.body.id } });
  return { status: done.status, body: await done.json() };
}
async function download(path, token) {
  const parts = [];
  let total = Infinity;
  for (let at = 0; at < total; at += PIECE) {
    const part = await fetch(base + path, { headers: { authorization: 'Bearer ' + token, range: `bytes=${at}-${at + PIECE - 1}` } });
    assert.equal(part.status, 206);
    total = Number(/\/(\d+)$/.exec(part.headers.get('content-range'))[1]);
    const bytes = Buffer.from(await part.arrayBuffer());
    assert.ok(bytes.length <= PIECE);
    parts.push(bytes);
  }
  return Buffer.concat(parts);
}

const gif = (size) => Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.from(Array.from({ length: size }, (_, i) => i % 251))]);

test('a profile picture goes up and comes down in pieces', async () => {
  const [ana, ben] = [await person('pieceana'), await person('pieceben')];
  const picture = gif(100_000);
  const up = await upload('PUT', '/api/me/avatar', ana.token, picture, 'image/gif');
  assert.equal(up.status, 200, JSON.stringify(up.body));
  const path = '/api/avatars/' + encodeURIComponent(ana.username);
  assert.deepEqual(await download(path, ben.token), picture);
  // Without a range: whole, as before.
  const whole = await fetch(base + path, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal(whole.status, 200);
  assert.deepEqual(Buffer.from(await whole.arrayBuffer()), picture);
  // A range past the end.
  const past = await fetch(base + path, { headers: { authorization: 'Bearer ' + ben.token, range: 'bytes=999999-' } });
  assert.equal(past.status, 416);
});

test('a chat picture and a video go up in pieces, through the usual checks and limits', async () => {
  const ana = await person('piecepics');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pieces' } })).body.group;
  const general = group.channels[0].id;
  const picture = gif(50_000);
  const up = await upload('POST', `/api/channels/${general}/pictures?width=10&height=10`, ana.token, picture, 'image/gif');
  assert.equal(up.status, 200, JSON.stringify(up.body));
  assert.deepEqual(await download(`/api/pictures/${up.body.picture.id}`, ana.token), picture);

  // Not a picture: refused as usual.
  const text = await upload('POST', `/api/channels/${general}/pictures`, ana.token, Buffer.alloc(20_000, 'a'), 'image/png');
  assert.equal(text.status, 400);
  // Over the profile picture limit (5 MB): refused as usual.
  const big = await upload('PUT', '/api/me/avatar', ana.token, gif(6 * 1024 * 1024), 'image/gif');
  assert.equal(big.status, 413);

  try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); } catch { return; }
  const source = join(dir, 'clip.mp4');
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=15',
    '-t', '1', '-c:v', 'libx264', source]);
  const clip = readFileSync(source);
  const video = await upload('POST', `/api/channels/${general}/videos?width=320&height=240`, ana.token, clip, 'video/mp4');
  assert.equal(video.status, 200, JSON.stringify(video.body));
  assert.deepEqual(await download(`/api/pictures/${video.body.video.id}`, ana.token), clip);
});

test('an upload is only finished whole, and only by whoever started it', async () => {
  const [ana, ben] = [await person('pieceown'), await person('pieceother')];
  const missing = await upload('PUT', '/api/me/avatar', ana.token, gif(30_000), 'image/gif', { leaveOut: true });
  assert.equal(missing.status, 400);

  const start = await api('POST', '/api/uploads', { token: ana.token, body: { size: 10 } });
  const theirs = await fetch(`${base}/api/uploads/${start.body.id}?at=0`, {
    method: 'PUT', headers: { authorization: 'Bearer ' + ben.token }, body: Buffer.alloc(10),
  });
  assert.equal(theirs.status, 404);
  assert.equal((await api('POST', '/api/uploads', { token: ana.token, body: { size: 400 * 1024 * 1024 } })).status, 413);
  assert.equal((await fetch(base + '/api/uploads', { method: 'POST' })).status, 401);
  const probe = await fetch(base + '/api/probe');
  assert.equal((await probe.arrayBuffer()).byteLength, 48 * 1024);
});
