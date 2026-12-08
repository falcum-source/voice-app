// The soundboard (soundboard.mjs): a server's short sounds, played for everyone in a voice room with the room's music.
import { test, before, after, mock } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { audioLength, soundName, soundType } from '../soundboard.mjs';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    musicDir: mkdtempSync(join(tmpdir(), 'soundboard-test-')) }).listen(0);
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

// A WAV file of `ms` milliseconds: 8 kHz, 8-bit mono (8000 bytes a second).
function wav(ms) {
  const data = Buffer.alloc(Math.round(ms * 8), 128);
  const head = Buffer.alloc(44);
  head.write('RIFF', 0, 'latin1');
  head.writeUInt32LE(36 + data.length, 4);
  head.write('WAVEfmt ', 8, 'latin1');
  head.writeUInt32LE(16, 16);
  head.writeUInt16LE(1, 20); // PCM
  head.writeUInt16LE(1, 22); // mono
  head.writeUInt32LE(8000, 24);
  head.writeUInt32LE(8000, 28); // bytes a second
  head.writeUInt16LE(1, 32);
  head.writeUInt16LE(8, 34);
  head.write('data', 36, 'latin1');
  head.writeUInt32LE(data.length, 40);
  return Buffer.concat([head, data]);
}
// An MP3 of constant 128 kbit/s MPEG 1 layer III frames (418 bytes each, 1152 samples at 44.1 kHz).
function mp3(frames) {
  const frame = Buffer.alloc(418);
  frame.set([0xff, 0xfb, 0x90, 0x00]);
  return Buffer.concat(Array(frames).fill(frame));
}

test('sound files are checked for their kind and length, and names are tidied', () => {
  assert.equal(soundType(wav(100)), 'audio/wav');
  assert.equal(soundType(mp3(2)), 'audio/mpeg');
  assert.equal(soundType(Buffer.from('fLaC\0\0\0\0', 'latin1')), undefined); // FLAC is fine for songs, not here
  assert.equal(audioLength(wav(1500)), 1500);
  // 100 frames of 1152 samples at 44.1 kHz: about 2.6 s, from the bit rate.
  assert.ok(Math.abs(audioLength(mp3(100)) - 2612) < 30);
  // An M4A's movie header: a time scale of 1000 and a duration of 4200.
  const mvhd = Buffer.alloc(8 + 100);
  mvhd.writeUInt32BE(mvhd.length, 0);
  mvhd.write('mvhd', 4, 'latin1');
  mvhd.writeUInt32BE(1000, 8 + 12);
  mvhd.writeUInt32BE(4200, 8 + 16);
  const moov = Buffer.concat([Buffer.from([0, 0, 0, 8 + mvhd.length]), Buffer.from('moov', 'latin1'), mvhd]);
  const ftyp = Buffer.concat([Buffer.from([0, 0, 0, 16]), Buffer.from('ftypM4A \0\0\0\0', 'latin1')]);
  assert.equal(audioLength(Buffer.concat([ftyp, moov])), 4200);
  // Vorbis in OGG: 44.1 kHz, the last page at sample 88200 (2 s).
  const page = (packet, granule) => {
    const head = Buffer.alloc(28);
    head.write('OggS', 0, 'latin1');
    head.writeBigInt64LE(BigInt(granule), 6);
    head[26] = 1;
    head[27] = packet.length;
    return Buffer.concat([head, packet]);
  };
  const id = Buffer.alloc(30);
  id[0] = 1;
  id.write('vorbis', 1, 'latin1');
  id.writeUInt32LE(44100, 12);
  assert.equal(audioLength(Buffer.concat([page(id, 0), page(Buffer.alloc(10), 88200)])), 2000);
  assert.equal(audioLength(Buffer.from('RIFF\0\0\0\0WAVE', 'latin1')), undefined);
  assert.equal(soundName('C:\\sounds\\air_horn.mp3'), 'air horn');
  assert.equal(soundName('   '), '');
  assert.equal(soundName('x'.repeat(40)).length, 32);
});

test('people who manage the server put up sounds; everyone in a room hears one played, a few seconds apart', async () => {
  const [ana, bo, eve] = [await person('ana'), await person('bo'), await person('eve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: bo.token, body: { code: group.inviteCode } });
  const room = group.rooms[0];
  assert.equal(group.sounds, undefined); // none yet: not in the answer at all

  // Only people who may change the server's settings; only short sound files.
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=Horn`, { token: bo.token, bytes: wav(500) })).status, 403);
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=Horn`, { token: ana.token, bytes: Buffer.from('<html>') })).status, 400);
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=Long`, { token: ana.token, bytes: wav(8000) })).status, 400);
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=Big`, { token: ana.token, bytes: Buffer.alloc(1100000) })).status, 413);
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=%20`, { token: ana.token, bytes: wav(500) })).status, 400);
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=Horn&emoji=nope`, { token: ana.token, bytes: wav(500) })).status, 400);

  const added = await api('POST', `/api/groups/${group.id}/sounds?name=Air%20horn&emoji=${encodeURIComponent('🎺')}`,
    { token: ana.token, bytes: wav(1200) });
  assert.equal(added.status, 200);
  const [sound] = added.body.group.sounds;
  assert.deepEqual({ name: sound.name, emoji: sound.emoji, duration: sound.duration }, { name: 'Air horn', emoji: '🎺', duration: 1200 });
  const plain = (await api('POST', `/api/groups/${group.id}/sounds?name=Boop`, { token: ana.token, bytes: mp3(20) })).body.group.sounds[1];
  assert.equal(plain.emoji, '🔊');

  // Everyone in the server sees them, and the file needs only its address.
  const seen = (await api('GET', `/api/groups/${group.id}`, { token: bo.token })).body.group;
  assert.equal(seen.sounds.length, 2);
  const file = await fetch(base + sound.url);
  assert.equal(file.status, 200);
  assert.equal(file.headers.get('content-type'), 'audio/wav');
  assert.equal(Buffer.from(await file.arrayBuffer()).length, wav(1200).length);
  assert.equal((await fetch(base + sound.url.replace(/[^/]+$/, 'wrongkey'))).status, 404);

  // Rename it and change its emoji; Bo can't.
  assert.equal((await api('PATCH', `/api/sounds/${sound.id}`, { token: bo.token, body: { name: 'Mine' } })).status, 403);
  const renamed = await api('PATCH', `/api/sounds/${sound.id}`, { token: ana.token, body: { name: 'Big horn', emoji: '📯' } });
  assert.deepEqual([renamed.body.group.sounds[0].name, renamed.body.group.sounds[0].emoji], ['Big horn', '📯']);

  // Bo waits on the room's music; Ana playing a sound wakes it with who played what.
  const before = (await api('GET', `/api/rooms/${room.id}/music`, { token: bo.token })).body;
  assert.equal(before.soundboard, undefined);
  const waiting = api('GET', `/api/rooms/${room.id}/music?mark=${encodeURIComponent(before.mark)}`, { token: bo.token });
  const played = await api('POST', `/api/rooms/${room.id}/soundboard`, { token: ana.token, body: { soundId: sound.id } });
  assert.equal(played.status, 200);
  assert.equal(played.body.soundboard.length, 1); // Ana's own app hears it from the answer
  const woke = (await waiting).body;
  assert.deepEqual(woke.queue, []); // the music is as it was
  const [play] = woke.soundboard;
  assert.equal(play.soundId, sound.id);
  assert.equal(play.name, 'Big horn');
  assert.equal(play.emoji, '📯');
  assert.equal(play.url, sound.url);
  assert.equal(shownName(play.by.username), 'ana');
  // Played just now (the answer can come a millisecond or so after the play).
  assert.ok(woke.now - play.at >= 0 && woke.now - play.at < 1000, `${play.at} vs ${woke.now}`);

  // Again straight away: too soon. Three seconds on, fine. (The clock is moved on by hand from here.)
  mock.timers.enable({ apis: ['Date'], now: Date.now() });
  assert.equal((await api('POST', `/api/rooms/${room.id}/soundboard`, { token: ana.token, body: { soundId: sound.id } })).status, 429);
  // Bo has his own wait.
  assert.equal((await api('POST', `/api/rooms/${room.id}/soundboard`, { token: bo.token, body: { soundId: plain.id } })).status, 200);
  mock.timers.tick(3000);
  const again = await api('POST', `/api/rooms/${room.id}/soundboard`, { token: ana.token, body: { soundId: sound.id } });
  assert.equal(again.status, 200);
  assert.equal(again.body.soundboard.length, 3);
  // A while later the plays are gone from the room's music.
  mock.timers.tick(11000);
  assert.equal((await api('GET', `/api/rooms/${room.id}/music`, { token: bo.token })).body.soundboard, undefined);

  // Not in the server, or a sound from another server: no.
  assert.ok([403, 404].includes((await api('POST', `/api/rooms/${room.id}/soundboard`, { token: eve.token, body: { soundId: sound.id } })).status));
  const other = (await api('POST', '/api/groups', { token: eve.token, body: { name: 'Other' } })).body.group;
  const theirs = (await api('POST', `/api/groups/${other.id}/sounds?name=Theirs`, { token: eve.token, bytes: wav(300) })).body.group.sounds[0];
  mock.timers.tick(3000);
  assert.equal((await api('POST', `/api/rooms/${room.id}/soundboard`, { token: ana.token, body: { soundId: theirs.id } })).status, 404);

  // Deleting a sound takes its file too; with none left, the server's answer has no sounds again.
  await api('DELETE', `/api/sounds/${sound.id}`, { token: ana.token });
  assert.equal((await fetch(base + sound.url)).status, 404);
  const last = await api('DELETE', `/api/sounds/${plain.id}`, { token: ana.token });
  assert.equal(last.body.group.sounds, undefined);
  mock.timers.reset();
});

test('a server can have up to 24 sounds', async () => {
  const ana = await person('cap');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Full' } })).body.group;
  for (let i = 0; i < 24; i++) {
    assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=s${i}`, { token: ana.token, bytes: wav(50) })).status, 200);
  }
  assert.equal((await api('POST', `/api/groups/${group.id}/sounds?name=more`, { token: ana.token, bytes: wav(50) })).status, 400);
});
