// Music in voice rooms (music.mjs): a shared queue per room that every app plays in step.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { audioType, songTitle, createMusic } from '../music.mjs';
import { mkdtempSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    musicDir: mkdtempSync(join(tmpdir(), 'music-test-')) }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, bytes } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': bytes ? 'application/octet-stream' : 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }), ...(bytes && { body: bytes }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username };
}
const mp3 = (n = 2000) => Buffer.concat([Buffer.from('ID3\x04\x00\x00\x00\x00\x00\x00', 'latin1'), Buffer.alloc(n, 7)]);

test('audio files are told apart by their first bytes, and titles come from file names', () => {
  assert.equal(audioType(mp3()), 'audio/mpeg');
  assert.equal(audioType(Buffer.from([0xff, 0xfb, 0x90, 0x00])), 'audio/mpeg');
  assert.equal(audioType(Buffer.from([0xff, 0xf1, 0x50, 0x80])), 'audio/aac');
  assert.equal(audioType(Buffer.from('OggS\0\0\0\0', 'latin1')), 'audio/ogg');
  assert.equal(audioType(Buffer.from('fLaC\0\0\0\0', 'latin1')), 'audio/flac');
  assert.equal(audioType(Buffer.from('RIFF\0\0\0\0WAVEfmt ', 'latin1')), 'audio/wav');
  assert.equal(audioType(Buffer.from('\0\0\0\x20ftypM4A ', 'latin1')), 'audio/mp4');
  assert.equal(audioType(Buffer.from([0x1a, 0x45, 0xdf, 0xa3, 0])), 'audio/webm');
  assert.equal(audioType(Buffer.from('<html>', 'latin1')), undefined);
  assert.equal(audioType(Buffer.from([0x89, 0x50, 0x4e, 0x47])), undefined);
  assert.equal(songTitle('C:\\Music\\my_song  name.mp3'), 'my song name');
  assert.equal(songTitle(''), 'Untitled');
});

test('a song added to a room plays for everyone in it, and its file is there for the players', async () => {
  const [ana, bo, eve] = [await person('ana'), await person('bo'), await person('eve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: bo.token, body: { code: group.inviteCode } });
  const room = group.rooms?.[0] ?? (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.rooms[0];

  const empty = await api('GET', `/api/rooms/${room.id}/music`, { token: bo.token });
  assert.equal(empty.status, 200);
  assert.deepEqual(empty.body.queue, []);

  // Not in the server, not audio, not signed in.
  assert.ok([403, 404].includes((await api('POST', `/api/rooms/${room.id}/music?title=x`, { token: eve.token, bytes: mp3() })).status));
  assert.equal((await api('POST', `/api/rooms/${room.id}/music?title=x`, { token: ana.token, bytes: Buffer.from('<html>hi</html>') })).status, 400);
  assert.equal((await api('POST', `/api/rooms/${room.id}/music`, { bytes: mp3() })).status, 401);

  // Bo waits on the music; Ana's song wakes the wait at once.
  const waiting = api('GET', `/api/rooms/${room.id}/music?mark=${encodeURIComponent(empty.body.mark)}`, { token: bo.token });
  const added = await api('POST', `/api/rooms/${room.id}/music?title=First%20song.mp3`, { token: ana.token, bytes: mp3() });
  assert.equal(added.status, 200);
  const woke = await waiting;
  assert.equal(woke.body.queue.length, 1);
  const [song] = woke.body.queue;
  assert.equal(song.title, 'First song');
  assert.equal(shownName(song.by.username), 'ana');
  assert.equal(woke.body.paused, false);
  assert.ok(woke.body.position >= 0);

  const file = await fetch(base + song.url);
  assert.equal(file.status, 200);
  assert.equal(file.headers.get('content-type'), 'audio/mpeg');
  assert.equal(Buffer.from(await file.arrayBuffer()).length, mp3().length);
  const part = await fetch(base + song.url, { headers: { range: 'bytes=0-9' } });
  assert.equal(part.status, 206);
  assert.equal((await fetch(base + song.url.replace(/[^/]+$/, 'wrongkey'))).status, 404);

  // A second song waits its turn; pause and resume keep the place; skip moves on and the old file goes.
  await api('POST', `/api/rooms/${room.id}/music?title=second.ogg`, { token: bo.token, bytes: mp3() });
  let state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: bo.token, body: { action: 'pause' } })).body;
  assert.equal(state.paused, true);
  assert.equal(state.queue.length, 2);
  state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: bo.token, body: { action: 'seek', position: 30000 } })).body;
  assert.equal(state.position, 30000);
  state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: ana.token, body: { action: 'resume' } })).body;
  assert.equal(state.paused, false);
  assert.ok(state.position >= 30000 && state.position < 32000);
  state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: ana.token, body: { action: 'skip', songId: song.id } })).body;
  assert.deepEqual(state.queue.map(s => s.title), ['second']);
  assert.ok(state.position < 2000);
  assert.equal((await fetch(base + song.url)).status, 404);
  // A second skip of the same song (someone else pressed it too) does nothing.
  state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: bo.token, body: { action: 'skip', songId: song.id } })).body;
  assert.equal(state.queue.length, 1);

  // An app saying it ended too early is ignored; removing the last song empties the queue.
  await api('POST', `/api/rooms/${room.id}/music/loaded`, { token: bo.token, body: { songId: state.queue[0].id, duration: 180000 } });
  await api('POST', `/api/rooms/${room.id}/music/ended`, { token: bo.token, body: { songId: state.queue[0].id } });
  state = (await api('GET', `/api/rooms/${room.id}/music`, { token: ana.token })).body;
  assert.equal(state.queue.length, 1);
  assert.equal(state.queue[0].duration, 180000);
  state = (await api('POST', `/api/rooms/${room.id}/music/control`, { token: ana.token, body: { action: 'remove', songId: state.queue[0].id } })).body;
  assert.deepEqual(state.queue, []);
  assert.equal((await api('POST', `/api/rooms/${room.id}/music/control`, { token: ana.token, body: { action: 'dance' } })).status, 400);
});

test('the next song starts when one ends, and rooms nobody is in lose their music', async () => {
  let t = 1_000_000;
  let inRoom = true;
  const dir = mkdtempSync(join(tmpdir(), 'music-unit-'));
  const music = createMusic({ now: () => t, dir, occupied: async () => inRoom });
  const by = { id: 'u', username: 'ana' };
  const a = music.add('r', { bytes: mp3(), type: 'audio/mpeg', title: 'a', by });
  const b = music.add('r', { bytes: mp3(), type: 'audio/mpeg', title: 'b', by });
  music.duration('r', a.id, 60000);
  t += 10000;
  music.ended('r', a.id); // 10 s into a minute-long song: too early
  assert.equal(music.state('r').queue[0].id, a.id);
  t += 50000;
  music.ended('r', a.id);
  assert.equal(music.state('r').queue[0].id, b.id);
  assert.equal(music.state('r').position, 0);
  assert.equal(existsSync(join(dir, a.id)), false);

  await music.sweep();
  assert.equal(music.state('r').queue.length, 1);
  inRoom = false;
  await music.sweep();
  assert.equal(music.state('r').queue.length, 1); // once could be someone rejoining
  await music.sweep();
  assert.equal(music.state('r').queue.length, 0);
  assert.equal(existsSync(join(dir, b.id)), false);
  music.stop();
});

test('a full queue says so', () => {
  const music = createMusic({ dir: mkdtempSync(join(tmpdir(), 'music-full-')) });
  const by = { id: 'u', username: 'ana' };
  for (let i = 0; i < 30; i++) assert.ok(music.add('r', { bytes: mp3(10), type: 'audio/mpeg', title: `s${i}`, by }));
  assert.equal(music.add('r', { bytes: mp3(10), type: 'audio/mpeg', title: 'one too many', by }), null);
  music.stop();
});
