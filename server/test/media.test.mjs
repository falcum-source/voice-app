// Videos kept as files: played in parts (ranges), through signed links, and made smaller with ffmpeg.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { Readable } from 'node:stream';
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createMedia } from '../media.mjs';

let server, base, dir;
before(async () => {
  dir = mkdtempSync(join(tmpdir(), '.destinova-media-test-'));
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mediaDir: dir, compressVideos: true }).listen(0);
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
  return { token: body.token, id: body.user.id };
}
const hasFfmpeg = (() => { try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); return true; } catch { return false; } })();

test('upload signatures are bounded and exact across chunk boundaries', async t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  const media = createMedia({ db, dir });
  for (const chunks of [[Buffer.from('abc')], [Buffer.alloc(131072, 7)], [Buffer.alloc(5, 1), Buffer.alloc(128000, 2)]]) {
    const body = Buffer.concat(chunks);
    const req = Readable.from(chunks);
    req.get = () => undefined;
    const file = await media.receive(req, 'signature', body.length, () => new Error('size'));
    assert.deepEqual(file.head, body.subarray(0, 64));
    assert.equal(file.head.buffer.byteLength, 64);
    assert.equal(file.hash, createHash('sha256').update(body).digest('hex'));
    assert.deepEqual(readFileSync(join(dir, file.name)), body);
    media.remove(file.name);
  }
});

test('videos are kept as files, play in parts, through links, and get smaller', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  // Generate the fixture before opening HTTP connections. On slow builders
  // synchronous encoding can outlast the keep-alive timeout.
  // A big, wasteful video: 1440p, nearly lossless, its index at the end.
  const source = join(dir, 'source.mp4');
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=2560x1440:rate=30',
    '-f', 'lavfi', '-i', 'sine', '-t', '2', '-c:v', 'libx264', '-crf', '8', '-c:a', 'aac', source]);
  const original = readFileSync(source);
  rmSync(source);
  const [ana, ben] = [await person('medana'), await person('medben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Clips' } })).body.group;
  const general = group.channels[0].id;
  const uploaded = await fetch(`${base}/api/channels/${general}/videos?width=2560&height=1440`, {
    method: 'POST', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'video/mp4' }, body: original,
  });
  assert.equal(uploaded.status, 200);
  const { video } = await uploaded.json();
  const sent = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '', pictureId: video.id } })).body;
  assert.ok(readdirSync(dir).some(name => name.startsWith(video.id)));

  // Its first frame, shown before it plays: a JPEG at most 640 wide, only for someone who can see it.
  assert.equal(video.poster, true);
  assert.equal(sent.message.video.poster, true);
  const poster = await fetch(`${base}/api/pictures/${video.id}/poster`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(poster.status, 200);
  assert.equal(poster.headers.get('content-type'), 'image/jpeg');
  const jpeg = Buffer.from(await poster.arrayBuffer());
  assert.deepEqual([...jpeg.subarray(0, 3)], [0xff, 0xd8, 0xff]);
  assert.ok(jpeg.length < 200_000);
  assert.equal((await fetch(`${base}/api/pictures/${video.id}/poster`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);

  // Its size from a one-byte request (the app asks before downloading an encrypted video ahead).
  const one = await fetch(`${base}/api/pictures/${video.id}`, { headers: { authorization: 'Bearer ' + ana.token, range: 'bytes=0-0' } });
  assert.equal(one.status, 206);
  assert.equal((await one.arrayBuffer()).byteLength, 1);
  assert.match(one.headers.get('content-range'), /^bytes 0-0\/\d+$/);

  // A link only for someone who can see it.
  assert.equal((await api('GET', `/api/pictures/${video.id}/stream`, { token: ben.token })).status, 404);
  const { url } = (await api('GET', `/api/pictures/${video.id}/stream`, { token: ana.token })).body;
  const part = await fetch(base + url, { headers: { range: 'bytes=0-99' } });
  assert.equal(part.status, 206);
  assert.equal((await part.arrayBuffer()).byteLength, 100);
  assert.match(part.headers.get('content-range'), /^bytes 0-99\/\d+$/);
  assert.equal((await fetch(base + url.replace(/k=[^&]+/, 'k=wrong'))).status, 403);
  assert.equal((await fetch(base + url.replace(/e=\d+/, 'e=1'))).status, 403);

  // Made smaller in a moment: the same address then gives the smaller copy, with its index first.
  // Check only the length while ffmpeg works. Re-downloading the entire source every
  // 200 ms starved the compressor on busy runners and teardown removed its output.
  const path = `${base}/api/pictures/${video.id}`;
  const headers = { authorization: 'Bearer ' + ana.token };
  await waitForCompression(path, headers, original.length);
  const got = Buffer.from(await (await fetch(path, { headers })).arrayBuffer());
  assert.ok(got.length < original.length / 2, `${got.length} < ${original.length}`);
  assert.ok(got.indexOf('moov') < got.indexOf('mdat'));
  // The old link still plays the copy it was made for.
  assert.equal((await fetch(base + url, { headers: { range: 'bytes=0-9' } })).status, 206);
});

test('videos get smaller as they get older: 720p after a week, 480p after a month', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  const db = openDatabase(':memory:');
  db.exec('PRAGMA foreign_keys = OFF');
  const folder = mkdtempSync(join(tmpdir(), 'destinova-media-age-'));
  let clock = Date.now();
  const media = createMedia({ db, dir: folder, fail: () => {}, now: () => clock, compress: true, log: { error() {} } });
  const source = join(folder, 'clip-0000-0000-0000-000000000000-00000000');
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=1920x1080:rate=30',
    '-t', '2', '-c:v', 'libx264', '-crf', '8', '-f', 'mp4', source]);
  const name = basename(source);
  db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, video, file, size)
    VALUES ('clip', 'c', 'u', X'', 'video/mp4', 1920, 1080, ?, 1, ?, 1)`).run(clock, name);
  const row = () => db.prepare('SELECT file, step FROM pictures WHERE id = ?').get('clip');
  const height = () => Number(execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=height',
    '-of', 'csv=p=0', join(folder, row().file)]).toString());
  const settle = async () => {
    while (!media.idle()) await new Promise(resolve => setTimeout(resolve, 50));
  };
  media.compressLater('clip');
  await settle();
  assert.equal(row().step, 1);
  assert.equal(height(), 1080);
  media.age(); // too new yet
  await settle();
  assert.equal(row().step, 1);
  clock += 8 * 24 * 3600e3;
  media.age();
  await settle();
  assert.equal(row().step, 2);
  assert.equal(height(), 720);
  clock += 23 * 24 * 3600e3;
  media.age();
  await settle();
  assert.equal(row().step, 3);
  assert.equal(height(), 480);
  rmSync(folder, { recursive: true, force: true });
});

async function waitForCompression(url, headers, size) {
  const end = Date.now() + 180_000;
  do {
    const response = await fetch(url, { method: 'HEAD', headers });
    assert.equal(response.status, 200);
    const length = Number(response.headers.get('content-length'));
    if (length > 0 && length < size) return;
    await new Promise(resolve => setTimeout(resolve, 500));
  } while (Date.now() < end);
  assert.fail('Video was not compressed within three minutes');
}

test('simultaneous uploads remain independently playable before and after queued compression', { skip: !hasFfmpeg }, async () => {
  const file = join(dir, 'batch.mp4');
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=1280x720:rate=30',
    '-t', '1', '-c:v', 'libx264', '-crf', '8', file]);
  const clip = readFileSync(file);
  const { token } = await person('batchtester');
  const headers = { authorization: 'Bearer ' + token };
  const { group } = (await api('POST', '/api/groups', { token, body: { name: 'Batch' } })).body;
  const path = '/api/channels/' + group.channels[0].id;
  const ids = await Promise.all(Array.from({ length: 4 }, async () => {
    const upload = await fetch(base + path + '/videos?width=1280&height=720', {
      method: 'POST', headers: { ...headers, 'content-type': 'video/mp4' }, body: clip,
    });
    assert.equal(upload.status, 200);
    const { video } = await upload.json();
    assert.equal((await api('POST', path + '/messages', { token, body: { text: '', pictureId: video.id } })).status, 200);
    const url = base + '/api/pictures/' + video.id;
    const read = async () => {
      const part = await fetch(url, { headers: { ...headers, range: 'bytes=0-31' } });
      assert.equal(part.status, 206);
      assert.equal(Buffer.from(await part.arrayBuffer()).toString('ascii', 4, 8), 'ftyp');
    };
    await read();
    await waitForCompression(url, headers, clip.length);
    await read();
    return video.id;
  }));
  assert.equal(new Set(ids).size, 4);
});
