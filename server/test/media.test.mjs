// Videos kept as files: played in parts (ranges), through signed links, and made smaller with ffmpeg.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { Readable } from 'node:stream';
import { mkdtempSync, readdirSync, readFileSync, renameSync, rmSync } from 'node:fs';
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

test('a link stays the same for an hour, for that person and file only, and runs out within six', t => {
  const HOUR = 3600e3, start = Date.UTC(2026, 11, 1, 12, 10);
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  let time = start;
  const media = createMedia({ db, dir, now: () => time });
  const file = '00000000-0000-4000-8000-000000000000-0123abcd';
  const at = (when, id = 'video', user = 'ana', name = file) => { time = when; return media.signed(id, user, name); };
  const opens = (link, when, id = 'video') => { time = when; return media.opened(id, Object.fromEntries(new URLSearchParams(link))); };
  const link = at(start);
  for (const minutes of [1, 30, 49]) assert.equal(at(start + minutes * 60e3), link);
  assert.notEqual(at(start + 50 * 60e3), link); // the next hour
  assert.notEqual(at(start, 'video', 'ben'), link);
  assert.notEqual(at(start, 'other'), link);
  assert.notEqual(at(start, 'video', 'ana', file.slice(0, -1) + 'e'), link);
  // Good for at least five hours, and never longer than the six a replaced file is kept.
  for (const minutes of [0, 1, 25, 49, 50, 59]) {
    const made = start + minutes * 60e3, one = at(made);
    assert.equal(opens(one, made + 5 * HOUR), file);
    assert.equal(opens(one, made + 6 * HOUR + 1), undefined);
  }
  assert.equal(opens(link, start, 'other'), undefined);
  assert.equal(opens(link.replace('u=ana', 'u=ben'), start), undefined);
  assert.equal(opens(link.replace(/e=\d+/, `e=${start + 9 * HOUR}`), start), undefined);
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

test('a video that can’t be read for a moment plays from the same link afterwards', async () => {
  const ana = await person('mediagap');
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Gap' } })).body;
  const bytes = Buffer.concat([Buffer.from('0000001c667479706d703432000000006d70343269736f6d', 'hex'), Buffer.alloc(900, 5)]);
  const { video } = await (await fetch(`${base}/api/channels/${group.channels[0].id}/videos`,
    { method: 'POST', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'video/mp4' }, body: bytes })).json();
  const { url } = (await api('GET', `/api/pictures/${video.id}/stream`, { token: ana.token })).body;
  const file = join(dir, new URL(url, base).searchParams.get('f'));
  const good = await fetch(base + url);
  assert.deepEqual([good.status, good.headers.get('cache-control')], [200, 'private, max-age=21600']);
  assert.deepEqual(Buffer.from(await good.arrayBuffer()), bytes);
  renameSync(file, file + '.away');
  const gone = await fetch(base + url);
  // Kept by the browser, this answer would come back for that link for hours.
  assert.deepEqual([gone.status, gone.headers.get('cache-control')], [404, 'no-store']);
  await gone.arrayBuffer();
  renameSync(file + '.away', file);
  assert.equal((await fetch(base + url)).status, 200);
});
