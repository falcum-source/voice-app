// Guess-the-rank clips: the kill feed (top right, the players' names) is taken out of the video while it shows, and
// others only see the clip once that's done.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { getPriority, tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createMedia } from '../media.mjs';

const hasFfmpeg = (() => { try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); return true; } catch { return false; } })();
let server, base, dir, db;
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'destinova-feed-test-'));
  server = createApp({ db: db = openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['fadmin@example.com'], mediaDir: dir, compressVideos: true }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => {
  server.closeAllConnections();
  server.close();
  // On Windows the final clip may still be open in FFmpeg.
  rmSync(dir, { recursive: true, force: true, maxRetries: 12, retryDelay: 100 });
});

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}
// The brightest pixel of a small spot of the video at a time (0-255).
function brightness(file, at, { x, y, w, h }) {
  const raw = execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-ss', String(at), '-i', file, '-frames:v', '1',
    '-vf', `crop=${w}:${h}:${x}:${y}`, '-f', 'rawvideo', '-pix_fmt', 'gray', 'pipe:1']);
  return Math.max(...raw);
}

test('a clip’s kill feed is taken out where it shows; others see the clip once that’s done', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const [admin, ben] = [await person('fadmin'), await person('fben')];
  const group = (await api('POST', '/api/groups', { token: admin.token, body: { name: 'Ranked' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });

  // At the same HUD width, the last lines on a wide phone fall below the old
  // height-based crop. On a tablet the old crop extended into gameplay.
  for (const [height, x, y, w] of [[720, 820, 135, 420], [576, 740, 204, 500], [960, 820, 135, 420]]) {
    await t.test(`1280x${height}`, async () => {
      const source = join(dir, 'source.mp4');
      const line = y => `drawbox=x=${x}:y=${y}:w=${w}:h=10:color=white:t=fill:enable='between(t,1,2)'`;
      execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', `color=c=0x302820:size=1280x${height}:rate=30`,
        '-t', '3', '-vf', `${line(y)},${line(y + 20)},drawbox=x=850:y=270:w=60:h=12:color=red:t=fill`, '-c:v', 'libx264', '-crf', '18', '-pix_fmt', 'yuv420p', source]);
      const original = readFileSync(source);
      const feed = { x, y, w, h: 30 };
      assert.ok(brightness(source, 1.5, feed) > 200);

      const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: admin.token, body: { name: `guess${height}`, kind: 'guess' } })).body.channel.id;
      await api('PUT', `/api/channels/${channel}/guess-settings`, { token: admin.token, body: { checkCops: false } });
      const uploaded = await fetch(`${base}/api/channels/${channel}/videos?width=1280&height=${height}`, {
        method: 'POST', headers: { authorization: 'Bearer ' + ben.token, 'content-type': 'video/mp4' }, body: original,
      });
      const video = (await uploaded.json()).video.id;
      const posted = await api('POST', `/api/channels/${channel}/guess`, { token: ben.token, body: { videoId: video, rank: 2 } });
      assert.equal(posted.status, 200);
      assert.equal(posted.body.clip.feed, 'pending');
      // Not shown to others (nor counted unread) until its names are gone.
      assert.equal((await api('GET', `/api/channels/${channel}/guess`, { token: admin.token })).body.clips.length, 0);

      let clips;
      for (let i = 0; i < 900; i++) { // (a busy computer takes a while to make the video)
        clips = (await api('GET', `/api/channels/${channel}/guess`, { token: admin.token })).body.clips;
        if (clips.length) break;
        await new Promise(resolve => setTimeout(resolve, 100));
      }
      assert.equal(clips.length, 1);
      assert.equal(clips[0].feed, undefined);
      assert.equal((await api('GET', `/api/channels/${channel}/guess`, { token: ben.token })).body.clips[0].feed, undefined);

      const played = await fetch(`${base}/api/pictures/${video}`, { headers: { authorization: 'Bearer ' + admin.token } });
      assert.equal(played.status, 200);
      const done = join(dir, 'done.mp4');
      execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'mp4', '-i', 'pipe:0', '-c', 'copy', done],
        { input: Buffer.from(await played.arrayBuffer()) });
      assert.ok(brightness(done, 1.5, feed) < 140, 'the kill feed is gone');
      // The rest of the clip is as it was.
      assert.ok(brightness(done, 0.3, { x: 100, y: 400, w: 200, h: 100 }) < 80);
      assert.ok(brightness(done, 1.5, { x: 860, y: 272, w: 40, h: 8 }) > 60, 'gameplay below the feed stays visible');
    });
  }
});

// ffmpeg, but every start is written down first: how nice it is (0 to 19), then what it was asked.
function loggedFfmpeg(t) {
  const real = execFileSync('sh', ['-c', 'command -v ffmpeg']).toString().trim();
  const bin = join(dir, 'bin'), log = join(bin, 'log');
  mkdirSync(bin, { recursive: true });
  writeFileSync(log, '');
  writeFileSync(join(bin, 'ffmpeg'), `#!/bin/sh\necho "$(nice) $*" >> '${log}'\nexec '${real}' "$@"\n`);
  chmodSync(join(bin, 'ffmpeg'), 0o755);
  const path = process.env.PATH;
  process.env.PATH = bin + delimiter + path;
  t.after(() => { process.env.PATH = path; });
  return () => readFileSync(log, 'utf8').split('\n').filter(Boolean);
}

test('a posted clip is encoded once, from the video as it was sent', { skip: (!hasFfmpeg || process.platform === 'win32') && 'no ffmpeg' }, async t => {
  const make = (name, size, filters, extra = []) => new Promise((resolve, reject) => {
    const file = join(dir, name);
    execFile('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', `color=c=0x605040:size=${size}:rate=30`, '-t', '3',
      '-vf', filters.join(','), '-c:v', 'libx264', '-crf', '12', ...extra, file], error => (error ? reject(error) : resolve(readFileSync(file))));
  });
  const names = "drawbox=x=400:y=70:w=200:h=8:color=white:t=fill:enable='between(t,1,2)'";
  const clips = {
    hidden: await make('names.mp4', '640x360', [names, 'format=yuv420p']),
    clean: await make('clean.mp4', '640x360', ['format=yuv420p']),
    // Too small to say where the kill feed would be.
    failed: await make('tiny.mp4', '48x48', ['format=yuv420p']),
    // As some recorders write it: black is 0, not 16.
    fullRange: await make('full.mp4', '640x360', [names, 'scale=out_range=pc', 'format=yuvj420p'], ['-color_range', 'pc']),
  };
  const admin = (await api('POST', '/api/login', { body: { login: 'fadmin@example.com', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: admin.token, body: { name: 'Once' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: admin.token, body: { name: 'once', kind: 'guess' } })).body.channel.id;
  await api('PUT', `/api/channels/${channel}/guess-settings`, { token: admin.token, body: { checkCops: false } });
  const started = loggedFfmpeg(t);
  const row = id => db.prepare('SELECT p.file, p.step, g.feed FROM pictures p JOIN guess_clips g ON g.video = p.id WHERE p.id = ?').get(id);
  const outcome = {};
  for (const [kind, bytes] of Object.entries(clips)) {
    const uploaded = await fetch(`${base}/api/channels/${channel}/videos?width=640&height=360`, {
      method: 'POST', headers: { authorization: 'Bearer ' + admin.token, 'content-type': 'video/mp4' }, body: bytes,
    });
    const id = (await uploaded.json()).video.id;
    assert.equal((await api('POST', `/api/channels/${channel}/guess`, { token: admin.token, body: { videoId: id, rank: 2 } })).status, 200);
    for (let i = 0; i < 6000 && (row(id).feed === 'pending' || row(id).step !== 1); i++) await new Promise(resolve => setTimeout(resolve, 100));
    outcome[kind] = { ...row(id), encodes: started().filter(line => line.includes('libx264') && line.includes(id)).length };
  }
  for (const kind of Object.keys(clips)) {
    const { step, encodes, feed } = outcome[kind];
    assert.deepEqual({ kind, step, encodes, feed }, { kind, step: 1, encodes: 1, feed: kind === 'failed' ? 'failed' : null });
  }
  // Nobody's request waits while the kill feed is looked for, so it gives way to the site; whoever posts waits for the
  // fingerprint. (nice is only used on Linux.)
  if (process.platform === 'linux') {
    const niceOf = what => [...new Set(started().filter(line => line.includes(what)).map(line => Number(line.split(' ')[0])))];
    assert.deepEqual(niceOf('fps=6,crop='), [Math.min(19, getPriority() + 15)]);
    assert.deepEqual(niceOf('scale=9:8'), [getPriority()]);
  }
  // The filled-in corner has the colour of what's around it.
  const mean = spot => {
    const raw = execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-ss', '1.5', '-i', join(dir, outcome.fullRange.file),
      '-frames:v', '1', '-vf', `crop=${spot}`, '-f', 'rawvideo', '-pix_fmt', 'gray', 'pipe:1']);
    return raw.reduce((sum, value) => sum + value, 0) / raw.length;
  };
  const [filled, beside] = [mean('180:40:410:60'), mean('180:40:100:200')];
  assert.ok(Math.abs(filled - beside) < 1.5, `${filled.toFixed(1)} filled in, ${beside.toFixed(1)} beside it`);
});

test('a fingerprint made in the background gives way to the site, and is the same one', { skip: (!hasFfmpeg || process.platform !== 'linux') && 'no ffmpeg' }, async t => {
  const name = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa-00000001';
  const own = openDatabase(':memory:');
  t.after(() => own.close());
  own.exec('PRAGMA foreign_keys = OFF');
  await new Promise((resolve, reject) => execFile('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=320x180:rate=30',
    '-t', '2', '-c:v', 'libx264', '-f', 'mp4', join(dir, name)], error => (error ? reject(error) : resolve())));
  own.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, video, file)
    VALUES ('old', 'c', 'u', X'', 'video/mp4', 320, 180, 1, 1, ?)`).run(name);
  const started = loggedFfmpeg(t);
  const media = createMedia({ db: own, dir, compress: true });
  const waited = await media.fingerprint('old'), before = started().length;
  assert.equal(await media.fingerprint('old', { background: true }), waited);
  assert.match(waited, /^2\.\d\d:([0-9a-f]{16},){4}[0-9a-f]{16}$/);
  assert.deepEqual([...new Set(started().slice(before).map(line => Number(line.split(' ')[0])))], [Math.min(19, getPriority() + 15)]);
});

test('the same clip isn’t taken twice in a channel, also made smaller; another clip is', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  // Not execFileSync: the server is in this process, and a long wait would leave its connections half closed.
  const make = async (name, source, extra = []) => {
    const file = join(dir, name);
    await new Promise((resolve, reject) => execFile('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...source, ...extra,
      '-pix_fmt', 'yuv420p', file], error => (error ? reject(error) : resolve())));
    return readFileSync(file);
  };
  const first = await make('one.mp4', ['-f', 'lavfi', '-i', 'testsrc2=size=1280x720:rate=30', '-t', '4'], ['-c:v', 'libx264', '-crf', '18']);
  // The same clip as someone else would send it: smaller and squeezed harder.
  const smaller = await make('one-small.mp4', ['-i', join(dir, 'one.mp4')], ['-vf', 'scale=640:360', '-c:v', 'libx264', '-crf', '34']);
  const other = await make('two.mp4', ['-f', 'lavfi', '-i', 'mandelbrot=size=1280x720:rate=30', '-t', '4'], ['-c:v', 'libx264', '-crf', '18']);

  const [admin, ben] = [await person('fadmin2'), await person('fben2')];
  const owner = (await api('POST', '/api/login', { body: { login: 'fadmin@example.com', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Twice' } })).body.group;
  for (const who of [admin, ben]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'guess', kind: 'guess' } })).body.channel.id;
  await api('PUT', `/api/channels/${channel}/guess-settings`, { token: owner.token, body: { checkCops: false } });
  const post = async (who, bytes) => {
    const uploaded = await fetch(`${base}/api/channels/${channel}/videos?width=1280&height=720`, {
      method: 'POST', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'video/mp4' }, body: bytes,
    });
    return api('POST', `/api/channels/${channel}/guess`, { token: who.token, body: { videoId: (await uploaded.json()).video.id, rank: 2 } });
  };
  assert.equal((await post(ben, first)).status, 200);
  const again = await post(admin, smaller);
  assert.equal(again.status, 409);
  assert.match(again.body.error, /already here \(clip #1\)/);
  assert.equal((await post(ben, first)).status, 409);
  assert.equal((await post(admin, other)).status, 200);
  // Wait for the background jobs before deleting the test media: both clips shown, and made smaller after that.
  const large = db.prepare('SELECT count(*) AS n FROM pictures p JOIN guess_clips g ON g.video = p.id WHERE g.channel_id = ? AND p.step IS NOT 1');
  for (let i = 0; i < 3000; i++) {
    const { clips } = (await api('GET', `/api/channels/${channel}/guess`, { token: owner.token })).body;
    if (clips.length === 2 && large.get(channel).n === 0) return;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail('Timed out waiting for both clips');
});
