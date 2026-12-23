// Pictures and uploads in small pieces (pieces.mjs), for networks that cut connections after a few KB.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs, { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { request } from 'node:http';
import { syncBuiltinESMExports } from 'node:module';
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

test('resuming a large upload validates the contiguous prefix and revokes stale workers', async () => {
  const ana = await person('pieceagain');
  const ben = await person('piecealone');
  const piece = 512 * 1024;
  const bytes = gif(piece * 2 + 23);
  const body = { size: bytes.length, resume: 'a'.repeat(64), piece };
  const begin = async token => (await api('POST', '/api/uploads', { token, body })).body;
  const put = async (id, at, data) => {
    const response = await fetch(`${base}/api/uploads/${id}?at=${at}`, {
      method: 'PUT', headers: { authorization: 'Bearer ' + ana.token }, body: data,
    });
    return { status: response.status, ...(await response.json()) };
  };
  const start = await begin(ana.token);
  assert.equal(start.offset, 0);
  assert.equal((await put(start.id, piece * 2, bytes.subarray(piece * 2))).offset, 0);
  assert.equal((await put(start.id, 0, bytes.subarray(0, piece))).offset, piece);
  assert.equal((await put(start.id, 0, bytes.subarray(0, piece))).offset, piece);
  assert.equal((await put(start.id, 0, Buffer.alloc(piece))).status, 409);
  assert.equal((await put(start.id, 1, bytes.subarray(0, piece))).status, 400);
  const other = await begin(ben.token);
  assert.equal(other.offset, 0);
  const resumed = await begin(ana.token);
  assert.notEqual(start.id, resumed.id);
  assert.equal(resumed.offset, piece);
  const { createHash } = await import('node:crypto');
  const sha = b => createHash('sha256').update(b).digest();
  assert.equal(resumed.proof, sha(sha(bytes.subarray(0, piece))).toString('hex'));
  assert.equal((await put(start.id, piece, bytes.subarray(piece, piece * 2))).status, 404);
  assert.equal((await put(resumed.id, piece, bytes.subarray(piece, piece * 2))).offset, piece * 2);
  assert.equal((await put(resumed.id, piece * 2, bytes.subarray(piece * 2))).offset, bytes.length);
  const finish = () => fetch(base + '/api/me/avatar', {
    method: 'PUT', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'image/gif', 'x-upload': resumed.id },
  });
  assert.equal((await finish()).status, 200);
  assert.equal((await finish()).status, 400);
  const received = await fetch(base + '/api/avatars/' + encodeURIComponent(ana.username), { headers: { authorization: 'Bearer ' + ana.token } });
  assert.deepEqual(Buffer.from(await received.arrayBuffer()), bytes);
  assert.equal((await begin(ana.token)).offset, 0);
});

test('legacy piece overlap cannot fill a gap or overwrite an acknowledged block', async () => {
  const { token } = await person('piecegap');
  const start = await api('POST', '/api/uploads', { token, body: { size: 12 } });
  const put = async at => (await fetch(`${base}/api/uploads/${start.body.id}?at=${at}`, {
    method: 'PUT', headers: { authorization: 'Bearer ' + token }, body: Buffer.alloc(6),
  })).status;
  assert.equal(await put(4), 200);
  assert.equal(await put(0), 409);
  assert.equal(await put(5), 409);
  assert.equal((await fetch(base + '/api/me/avatar', {
    method: 'PUT', headers: { authorization: 'Bearer ' + token, 'x-upload': start.body.id },
  })).status, 400);
});

test('closing the app while its pieces are put together leaves nothing behind', async t => {
  // A video is only copied when its folder is on another disk than the uploads.
  const { renameSync } = fs;
  t.after(() => { fs.renameSync = renameSync; syncBuiltinESMExports(); });
  fs.renameSync = (from, to) => {
    if (from.startsWith(join(dir, 'uploads'))) throw Object.assign(new Error('EXDEV'), { code: 'EXDEV' });
    return renameSync(from, to);
  };
  syncBuiltinESMExports();
  const { token } = await person('piecestop');
  const group = (await api('POST', '/api/groups', { token, body: { name: 'Stopped' } })).body.group;
  // Big enough that copying it takes a moment.
  const size = 96 * 1024 * 1024, piece = 512 * 1024;
  const resume = createHash('sha256').update('stopped').digest('hex');
  const { id } = (await api('POST', '/api/uploads', { token, body: { size, resume, piece } })).body;
  const bytes = Buffer.alloc(piece, 7);
  for (let at = 0; at < size; at += piece) {
    const put = await fetch(`${base}/api/uploads/${id}?at=${at}`, { method: 'PUT', headers: { authorization: 'Bearer ' + token }, body: bytes });
    assert.equal(put.status, 200);
    await put.arrayBuffer();
  }
  const media = join(dir, 'media');
  const copying = () => readdirSync(media).some(name => name.endsWith('.part'));
  const until = async done => { for (let n = 0; n < 1000 && !done(); n++) await new Promise(resolve => setTimeout(resolve, 2)); };
  const req = request(`${base}/api/channels/${group.channels[0].id}/videos?width=10&height=10`, {
    method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'video/mp4', 'x-upload': id } });
  req.on('error', () => {});
  req.end();
  await until(copying);
  assert.ok(copying());
  req.destroy();
  await until(() => !copying());
  assert.deepEqual(readdirSync(media).filter(name => name.endsWith('.part')), []);
});

test('logout discards the partial file for that sign-in immediately', async () => {
  const { token } = await person('piecebye');
  const start = await api('POST', '/api/uploads', { token, body: { size: 33 } });
  const path = join(dir, 'uploads', `upload-${start.body.id}.part`);
  assert.equal(readFileSync(path).length, 33);
  await api('POST', '/api/logout', { token });
  assert.throws(() => readFileSync(path), { code: 'ENOENT' });
});
