// A video that came in pieces is in a file already: that file becomes the video (pieces.mjs, media.mjs), through the
// same checks as one that came in one go.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs, { mkdtempSync, readdirSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync, existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createMedia } from '../media.mjs';

const sha = bytes => createHash('sha256').update(bytes).digest('hex');
let server, base, dir, db, clip;
let verdict = 'ok', looked = 0;
const hasFfmpeg = (() => { try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); return true; } catch { return false; } })();
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'destinova-pieces-video-test-'));
  // Without ffmpeg only something that looks like one: nothing opens it then.
  clip = Buffer.concat([Buffer.from('0000001c667479706d703432000000006d70343269736f6d', 'hex'), randomBytes(200_000)]);
  if (hasFfmpeg) {
    execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=15',
      '-t', '1', '-c:v', 'libx264', join(dir, 'clip.mp4')]);
    clip = readFileSync(join(dir, 'clip.mp4'));
  }
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, mediaDir: join(dir, 'media'),
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['piecemod@example.com'],
    scanner: { enabled: true, check: async () => (looked++, { verdict, explicit: verdict === 'ok' ? 0 : .99, sexy: 0 }) } }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); db.close(); rmSync(dir, { recursive: true, force: true }); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', 'x-e2ee': '1', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function dmWith(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
  return (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.id] } })).body.dm;
}
const PIECE = 512 * 1024;
const partOf = id => join(dir, 'uploads', `upload-${id}.part`);
// The pieces only; the upload's id.
async function pieces(token, bytes) {
  const { body } = await api('POST', '/api/uploads', { token, body: { size: bytes.length, resume: sha(bytes), piece: PIECE } });
  for (let at = 0; at < bytes.length; at += PIECE) {
    const put = await fetch(`${base}/api/uploads/${body.id}?at=${at}`, { method: 'PUT', headers: { authorization: 'Bearer ' + token },
      body: bytes.subarray(at, at + PIECE) });
    assert.equal(put.status, 200);
  }
  return body.id;
}
const finish = async (token, path, { id, bytes, type = 'video/mp4' }) => {
  const answer = await fetch(base + path, { method: 'POST',
    headers: { authorization: 'Bearer ' + token, 'content-type': type, 'x-e2ee': '1', ...(id && { 'x-upload': id }) }, ...(bytes && { body: bytes }) });
  return { status: answer.status, body: await answer.json() };
};
const left = async () => {
  // The request's own clean-up is done right after its answer.
  for (let n = 0; n < 200 && readdirSync(join(dir, 'uploads')).length; n++) await new Promise(resolve => setTimeout(resolve, 5));
  return { uploads: readdirSync(join(dir, 'uploads')), parts: readdirSync(join(dir, 'media')).filter(name => name.endsWith('.part')) };
};
const nothing = { uploads: [], parts: [] };
const stored = id => db.prepare('SELECT file, size, type, enc FROM pictures WHERE id = ?').get(id);

test('in a server, a DM and a story: the file itself is moved to its place', async () => {
  const [ana, ben] = [await person('pieceviana'), await person('pieceviben')];
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Videos' } })).body;
  const dm = await dmWith(ana, ben);
  const b64 = n => Buffer.alloc(n, 3).toString('base64');
  for (const { token } of [ana, ben]) await api('PUT', '/api/me/keys', { token, body: { publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 } });
  const { members } = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body;
  await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys: members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: b64(92) })) } });
  const scrambled = randomBytes(PIECE + 700);
  for (const [path, bytes, enc] of [[`/api/channels/${group.channels[0].id}/videos?width=320&height=240`, clip, null],
    [`/api/channels/${dm.channelId}/videos?width=320&height=240`, clip, null],
    [`/api/channels/${dm.channelId}/videos?width=320&height=240&enc=1`, scrambled, 1]]) {
    const id = await pieces(ana.token, bytes), { ino } = statSync(partOf(id));
    const { status, body } = await finish(ana.token, path, { id, type: enc ? 'application/octet-stream' : 'video/mp4' });
    assert.equal(status, 200, JSON.stringify(body));
    const row = stored(body.video.id), file = join(dir, 'media', row.file);
    assert.deepEqual([row.size, row.type, row.enc], [bytes.length, enc ? 'application/octet-stream' : 'video/mp4', enc]);
    assert.ok(readFileSync(file).equals(bytes));
    assert.equal(statSync(file).ino, ino);
    assert.deepEqual(await left(), nothing);
    // The same as one that came in one go.
    const direct = await finish(ana.token, path, { bytes, type: enc ? 'application/octet-stream' : 'video/mp4' });
    assert.equal(direct.status, 200);
    assert.ok(readFileSync(join(dir, 'media', stored(direct.body.video.id).file)).equals(bytes));
  }
  const id = await pieces(ana.token, clip), { ino } = statSync(partOf(id));
  const story = await finish(ana.token, '/api/stories/videos', { id });
  assert.equal(story.status, 200, JSON.stringify(story.body));
  const file = join(dir, 'media-stories', story.body.id);
  assert.ok(readFileSync(file).equals(clip));
  assert.equal(statSync(file).ino, ino);
  assert.deepEqual(await left(), nothing);
});

test('an appeal goes by the same fingerprint, whichever way the video came', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  const [mod, ana] = [await person('piecemod'), await person('pieceappeal')];
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Checked' } })).body;
  const path = `/api/channels/${group.channels[0].id}/videos?width=320&height=240`;
  const before = readdirSync(join(dir, 'media')).sort();
  try {
    verdict = 'block';
    const removed = await finish(ana.token, path, { id: await pieces(ana.token, clip) });
    assert.equal(removed.status, 400);
    assert.match(removed.body.error, /That video was removed/);
    assert.equal(db.prepare('SELECT picture_hash FROM reports WHERE id = ?').get(removed.body.appeal).picture_hash, sha(clip));
    // Nothing of it stays.
    assert.deepEqual(await left(), nothing);
    assert.deepEqual(readdirSync(join(dir, 'media')).sort(), before);

    await api('POST', `/api/appeals/${removed.body.appeal}`, { token: ana.token, body: {} });
    assert.equal((await api('POST', `/api/admin/reports/${removed.body.appeal}/resolve`, { token: mod.token, body: { allow: true } })).status, 200);
    looked = 0;
    assert.equal((await finish(ana.token, path, { id: await pieces(ana.token, clip) })).status, 200);
    assert.equal((await finish(ana.token, path, { bytes: clip })).status, 200);
    assert.equal(looked, 0); // let through, by either way's fingerprint
    // Another one is still checked.
    const other = Buffer.concat([clip, Buffer.from('0000000866726565', 'hex')]);
    assert.equal((await finish(ana.token, path, { id: await pieces(ana.token, other) })).status, 400);
    assert.ok(looked > 0);

    // In a DM it's refused, without an appeal.
    const dm = await dmWith(ana, await person('piecedm'));
    const refused = await finish(ana.token, `/api/channels/${dm.channelId}/videos`, { id: await pieces(ana.token, clip) });
    assert.equal(refused.status, 400);
    assert.match(refused.body.error, /That video can’t be sent/);
    assert.deepEqual(await left(), nothing);
  } finally { verdict = 'ok'; }
});

test('one that’s refused, or can’t be read, leaves nothing behind', async t => {
  const [ana, ben] = [await person('piecerefused'), await person('pieceoutside')];
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Refused' } })).body;
  const path = `/api/channels/${group.channels[0].id}/videos?width=320&height=240`;
  const media = () => readdirSync(join(dir, 'media')).sort(), before = media();
  const wrong = await finish(ana.token, path, { id: await pieces(ana.token, Buffer.alloc(PIECE + 1, 'a')) });
  assert.deepEqual([wrong.status, wrong.body.error], [400, 'Choose an MP4, MOV or WebM video.']);
  assert.deepEqual([await left(), media()], [nothing, before]);
  const story = await finish(ana.token, '/api/stories/videos', { id: await pieces(ana.token, Buffer.alloc(900, 'a')) });
  assert.equal(story.status, 400);
  assert.deepEqual([await left(), media()], [nothing, before]);
  // Not in that server: answered before anything reads the bytes.
  assert.ok((await finish(ben.token, path, { id: await pieces(ben.token, clip) })).status >= 400);
  assert.deepEqual([await left(), media()], [nothing, before]);

  // The disk fails on it before it's checked: it isn't sent unchecked.
  const { createReadStream } = fs;
  t.after(() => { fs.createReadStream = createReadStream; syncBuiltinESMExports(); });
  const id = await pieces(ana.token, clip);
  fs.createReadStream = path => { throw Object.assign(new Error('EIO: ' + path), { code: 'EIO' }); };
  syncBuiltinESMExports();
  looked = 0;
  assert.equal((await finish(ana.token, path, { id })).status, 500);
  assert.equal(looked, 0);
  assert.deepEqual([await left(), media()], [nothing, before]);
});

test('receive: the limit, the first bytes, and a file the clean-up leaves alone', async t => {
  const own = openDatabase(':memory:'), media = createMedia({ db: own, dir: join(dir, 'own') });
  t.after(() => own.close());
  const path = join(dir, 'whole.part'), body = randomBytes(5000);
  const request = (size = body.length) => ({ uploaded: { path, size }, get: () => String(size),
    resume() { assert.fail('read all the same'); }, on() { assert.fail('read all the same'); } });
  writeFileSync(path, body);
  await assert.rejects(media.receive(request(), 'a', body.length - 1, () => new Error('too big')), /too big/);
  assert.ok(existsSync(path)); // the request takes it away (see replay)
  // Its pieces came two hours ago.
  const old = new Date(Date.now() - 2 * 3600e3);
  utimesSync(path, old, old);
  const file = await media.receive(request(), '00000000-0000-4000-8000-000000000000', body.length, () => new Error('too big'));
  assert.ok(!existsSync(path));
  assert.deepEqual([file.size, file.head], [body.length, body.subarray(0, 64)]);
  assert.equal(file.head.buffer.byteLength, 64);
  assert.equal(await media.hashOf(file.name), sha(body));
  media.sweep();
  assert.ok(readFileSync(media.pathOf(file.name)).equals(body));
  media.remove(file.name);
  // Gone in the meantime (the app went away).
  await assert.rejects(media.receive(request(), 'a', body.length, () => new Error('too big')), { code: 'ENOENT' });
  assert.deepEqual(readdirSync(join(dir, 'own')), []);
});

test('with the videos on another disk it’s copied, as before', async t => {
  const ana = await person('piececopied');
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Two disks' } })).body;
  const { renameSync } = fs;
  t.after(() => { fs.renameSync = renameSync; syncBuiltinESMExports(); });
  let refused = 0;
  fs.renameSync = (from, to) => {
    if (!from.startsWith(join(dir, 'uploads'))) return renameSync(from, to);
    refused++;
    throw Object.assign(new Error('EXDEV: cross-device link not permitted'), { code: 'EXDEV' });
  };
  syncBuiltinESMExports();
  const id = await pieces(ana.token, clip);
  const { status, body } = await finish(ana.token, `/api/channels/${group.channels[0].id}/videos`, { id });
  assert.deepEqual([status, refused], [200, 1]);
  assert.ok(readFileSync(join(dir, 'media', stored(body.video.id).file)).equals(clip));
  assert.deepEqual(await left(), nothing);
});
