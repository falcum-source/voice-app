// Guess-the-rank clips: the kill feed (top right, the players' names) is taken out of the video while it shows, and
// others only see the clip once that's done.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const hasFfmpeg = (() => { try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); return true; } catch { return false; } })();
let server, base, dir;
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'destinova-feed-test-'));
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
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
  // Wait for both background jobs before deleting the test media.
  for (let i = 0; i < 300; i++) {
    const { clips } = (await api('GET', `/api/channels/${channel}/guess`, { token: owner.token })).body;
    if (clips.length === 2) return;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail('Timed out waiting for both clips');
});
