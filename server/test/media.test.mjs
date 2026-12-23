// Videos kept as files: played in parts (ranges), through signed links, and made smaller with ffmpeg.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { Readable } from 'node:stream';
import { chmodSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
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

test('the picture check gets the same four frames of a video whether its length is known or not', { skip: (!hasFfmpeg || process.platform === 'win32') && 'no ffmpeg' }, async t => {
  const folder = mkdtempSync(join(tmpdir(), 'destinova-media-frames-'));
  const db = openDatabase(':memory:');
  t.after(() => { db.close(); rmSync(folder, { recursive: true, force: true }); });
  const real = execFileSync('sh', ['-c', 'command -v ffmpeg']).toString().trim();
  const ffmpeg = join(folder, 'ffmpeg.sh'), log = join(folder, 'log');
  writeFileSync(log, '');
  writeFileSync(ffmpeg, `#!/bin/sh\necho >> '${log}'\nexec '${real}' "$@"\n`);
  chmodSync(ffmpeg, 0o755);
  const media = createMedia({ db, dir: folder, fail: () => {}, ffmpeg });
  const has = execFileSync('ffmpeg', ['-hide_banner', '-encoders'], { stdio: ['ignore', 'pipe', 'ignore'] }).toString();
  const starts = () => readFileSync(log, 'utf8').length;
  const all = async (...args) => {
    const shots = [], before = starts();
    for await (const shot of media.frames(...args)) shots.push(shot);
    return [shots, starts() - before];
  };
  assert.deepEqual((await all('nothing'))[0], []);
  for (const [codec, format] of [['libx264', 'mp4'], ['libx265', 'mov'], ['libvpx-vp9', 'webm']]) {
    if (!has.includes(codec)) continue;
    // One keyframe in the whole video, and another picture every quarter: the frames are the exact ones.
    execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc=size=320x180:rate=10', '-t', '4', '-c:v', codec, '-g', '300',
      ...(codec === 'libx265' ? ['-x265-params', 'log-level=none'] : codec === 'libvpx-vp9' ? ['-deadline', 'realtime', '-cpu-used', '8'] : []),
      '-f', format, join(folder, codec)]);
    const [shots, needed] = await all(codec);
    assert.equal(new Set(shots.map(String)).size, 4, codec);
    for (const [i, shot] of shots.entries()) {
      assert.deepEqual([...shot.subarray(0, 3)], [0xff, 0xd8, 0xff]);
      const exact = execFileSync('ffmpeg', ['-loglevel', 'error', '-i', join(folder, codec), '-vf',
        `select='gte(t,${i + 0.5}-0.001)',scale=480:-2`, '-frames:v', '1', '-f', 'image2pipe', '-c:v', 'mjpeg', '-q:v', '4', 'pipe:1']);
      assert.ok(shot.equals(exact), `${codec} ${i}`);
    }
    const { length } = await media.look(codec);
    const [again, fewer] = await all(codec, { length });
    assert.ok(again.length === 4 && again.every((shot, i) => shot.equals(shots[i])), codec);
    assert.deepEqual([needed, fewer], [5, 4]);
  }
  // The second is taken while the check looks at the first; no more are taken once it has seen enough.
  const before = starts(), some = media.frames('libx264', { length: 4 });
  assert.ok((await some.next()).value);
  for (const end = Date.now() + 60e3; starts() < before + 2; await new Promise(resolve => setTimeout(resolve, 20))) assert.ok(Date.now() < end);
  await some.return();
  assert.deepEqual([await some.next(), starts()], [{ value: undefined, done: true }, before + 2]);
  writeFileSync(join(folder, 'junk'), Buffer.alloc(2000, 5));
  assert.deepEqual((await all('junk'))[0], []);
  assert.deepEqual((await all('junk', { length: 0 }))[0], []);
});

// A folder and database as a server leaves them when it stops: videos sent (or not), made smaller (or not yet).
function stoppedServer(t) {
  const db = openDatabase(':memory:');
  db.exec('PRAGMA foreign_keys = OFF');
  const folder = mkdtempSync(join(tmpdir(), 'destinova-media-stopped-'));
  const running = [];
  t.after(async () => {
    for (const media of running) await settled(media);
    rmSync(folder, { recursive: true, force: true });
    db.close();
  });
  const file = join(folder, 'source.mp4');
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30',
    '-t', '1', '-c:v', 'libx264', '-crf', '4', file]);
  const add = (id, { bytes = readFileSync(file), age = 60e3, attached = 1, enc = null, step = null } = {}) => {
    const name = `${id.padEnd(36, '0')}-00000000`;
    writeFileSync(join(folder, name), bytes);
    db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, attached, video, file, size, enc, step)
      VALUES (?, 'c', 'u', X'', 'video/mp4', 640, 360, ?, ?, 1, ?, ?, ?, ?)`).run(id, Date.now() - age, attached, name, bytes.length, enc, step);
    return name;
  };
  const row = id => db.prepare('SELECT file, step, size FROM pictures WHERE id = ?').get(id);
  // The server started again.
  const started = (options = {}) => {
    const media = createMedia({ db, dir: folder, fail: () => {}, compress: true, log: { error() {} }, ...options });
    running.push(media);
    return media;
  };
  return { db, folder, file, add, row, started };
}
const settled = async media => { while (!media.idle()) await new Promise(resolve => setTimeout(resolve, 50)); };

test('a video that was waiting to be made smaller when the server stopped still is, after it starts again', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const { db, folder, add, row, started } = stoppedServer(t);
  const lost = add('lost');
  for (const [id, options] of Object.entries({ unsent: { attached: 0 }, secret: { enc: 'v1' }, old: { age: 8 * 24 * 3600e3 }, done: { step: 1 } })) add(id, options);
  const junk = Buffer.concat([Buffer.from('0000001c667479706d703432000000006d70343269736f6d', 'hex'), Buffer.alloc(900, 5)]);
  const kept = add('junk', { bytes: junk });
  add('gone');
  const media = started();
  media.pickUp();
  db.prepare("DELETE FROM pictures WHERE id = 'gone'").run(); // its message is deleted while it waits
  await settled(media);
  assert.equal(row('lost').step, 1);
  assert.ok(row('lost').size < statSync(join(folder, lost)).size, 'the smaller one plays, the one sent is still there for whoever is watching it');
  assert.deepEqual(['unsent', 'secret', 'old', 'done'].map(id => row(id).step), [null, null, null, 1]);
  assert.equal(row('gone'), undefined);
  assert.deepEqual(readdirSync(folder).filter(name => name.startsWith('gone')).length, 1); // (left for the sweep)
  // One that can't be read stays as it was sent, and isn't tried at every start.
  assert.deepEqual([row('junk').file, row('junk').step], [kept, 1]);
  const again = started();
  again.pickUp();
  assert.equal(again.idle(), true);
});

test('making a video smaller stops once it’s clear that it won’t be, and it stays as it was sent', { skip: (!hasFfmpeg || process.platform === 'win32') && 'no ffmpeg' }, async t => {
  const { folder, file, add, row, started } = stoppedServer(t);
  const real = execFileSync('sh', ['-c', 'command -v ffmpeg']).toString().trim();
  const ffmpeg = join(folder, 'ffmpeg.sh'), log = join(folder, 'log');
  writeFileSync(log, '');
  // How big each encoded file got.
  writeFileSync(ffmpeg, `#!/bin/sh\n'${real}' "$@"; code=$?\nfor last; do :; done\ncase "$*" in *libx264*) wc -c < "$last" >> '${log}';; esac\nexit $code\n`);
  chmodSync(ffmpeg, 0o755);
  const made = () => readFileSync(log, 'utf8').split('\n').filter(Boolean).map(Number);
  const seconds = name => Number(execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', join(folder, name)]).toString());
  // Every picture in it, as numbers.
  const pictures = name => execFileSync('ffmpeg', ['-v', 'error', '-i', join(folder, name), '-an', '-f', 'framemd5', '-']).toString();
  // One another app already squeezed hard, and one that's wasteful.
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30',
    '-vf', 'noise=alls=30:allf=t', '-t', '4', '-c:v', 'libx264', '-crf', '40', file]);
  const squeezed = add('squeezed');
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30',
    '-t', '4', '-c:v', 'libx264', '-crf', '4', file]);
  const wasteful = add('wasteful');
  const media = started({ ffmpeg });
  media.compressLater('squeezed');
  await settled(media);
  const before = statSync(join(folder, squeezed)).size;
  assert.equal(row('squeezed').step, 1);
  assert.equal(pictures(row('squeezed').file), pictures(squeezed));
  assert.equal(made().length, 1);
  assert.ok(made()[0] > before * 0.9 && made()[0] < before * 1.6, `stopped at ${made()[0]} bytes, for ${before}`);
  media.compressLater('wasteful');
  await settled(media);
  assert.equal(row('wasteful').step, 1);
  assert.ok(row('wasteful').size < statSync(join(folder, wasteful)).size * 0.9);
  assert.equal(seconds(row('wasteful').file), 4);
  // Later steps too: at 720p it's already smaller than that step would make it.
  media.compressLater('squeezed', 2);
  await settled(media);
  assert.equal(row('squeezed').step, 2);
  assert.equal(pictures(row('squeezed').file), pictures(squeezed));
  assert.ok(made()[2] > before * 0.9 && made()[2] < before * 1.6, `stopped at ${made()[2]} bytes, for ${before}`);
});

test('a video another copy of the server is still making smaller isn’t made twice', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const { folder, add, row, started } = stoppedServer(t);
  const sent = add('both');
  // During an update the old and the new server run side by side: this is what the other one is writing.
  const theirs = join(folder, `both-12345678.part`);
  writeFileSync(theirs, 'x');
  const media = started();
  media.pickUp();
  await settled(media);
  assert.deepEqual([row('both').file, row('both').step], [sent, null]);
  // Not written to for a while: that server stopped part way.
  const before = new Date(Date.now() - 10 * 60e3);
  utimesSync(theirs, before, before);
  media.pickUp();
  await settled(media);
  assert.equal(row('both').step, 1);
});

test('a video whose encoder was stopped is tried again after a restart, but not for ever', { skip: (!hasFfmpeg || process.platform === 'win32') && 'no ffmpeg' }, async t => {
  const { folder, add, row, started } = stoppedServer(t);
  const real = execFileSync('sh', ['-c', 'command -v ffmpeg']).toString().trim();
  const ffmpeg = join(folder, 'ffmpeg.sh'), log = join(folder, 'log');
  writeFileSync(log, '');
  // Stopped each time, as when the machine has no memory left.
  writeFileSync(ffmpeg, `#!/bin/sh\ncase "$*" in *libx264*) echo >> '${log}'; kill -9 $$;; esac\nexec '${real}' "$@"\n`);
  chmodSync(ffmpeg, 0o755);
  const tries = () => readFileSync(log, 'utf8').length;
  const sent = add('heavy');
  for (let start = 1; start <= 5; start++) {
    const media = started({ ffmpeg });
    media.pickUp();
    await settled(media);
    assert.equal(tries(), Math.min(start, 3));
  }
  // It streams meanwhile: its index was moved to the front.
  assert.notEqual(row('heavy').file, sent);
  const now = readFileSync(join(folder, row('heavy').file));
  assert.ok(now.indexOf('moov') < now.indexOf('mdat'));
  // Cut off once, then all is well: it's made smaller after all.
  add('later');
  const cut = started({ ffmpeg });
  cut.pickUp();
  await settled(cut);
  assert.ok(row('later').step < 1);
  const well = started();
  well.pickUp();
  await settled(well);
  assert.equal(row('later').step, 1);
});

test('a video that takes the server down each time it’s made smaller is started three times at most', { skip: (!hasFfmpeg || process.platform === 'win32') && 'no ffmpeg' }, async t => {
  const { folder, add, row, started } = stoppedServer(t);
  const real = execFileSync('sh', ['-c', 'command -v ffmpeg']).toString().trim();
  const ffmpeg = join(folder, 'ffmpeg.sh'), log = join(folder, 'log'), end = join(folder, 'end');
  writeFileSync(log, '');
  // Still at it when the server is gone, so nothing can be written down afterwards.
  writeFileSync(ffmpeg, `#!/bin/sh\ncase "$*" in *libx264*) echo >> '${log}'; while [ ! -e '${end}' ]; do sleep .1; done; exit 1;; esac\nexec '${real}' "$@"\n`);
  chmodSync(ffmpeg, 0o755);
  const tries = () => readFileSync(log, 'utf8').length;
  add('deadly');
  try {
    for (let start = 1; start <= 3; start++) {
      started({ ffmpeg }).pickUp();
      for (const late = Date.now() + 60e3; tries() < start; await new Promise(resolve => setTimeout(resolve, 20))) assert.ok(Date.now() < late);
      assert.equal(row('deadly').step, -start);
    }
    const fourth = started({ ffmpeg });
    fourth.pickUp();
    assert.equal(fourth.idle(), true);
  } finally {
    writeFileSync(end, '');
  }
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
