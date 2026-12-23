// Pictures and sounds are only read from the database to send them: not to answer "you have it already" (apps check the
// pictures on screen every few minutes, and moving ones are megabytes), nor to see whether an emoji or sound exists.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, group, ana, ben;
let read = []; // the size of each picture or sound read from the database
before(async () => {
  const db = openDatabase(':memory:');
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const statement = prepare(sql);
    for (const way of ['get', 'all']) {
      const ask = statement[way].bind(statement);
      statement[way] = (...args) => {
        const answer = ask(...args);
        for (const row of [answer ?? []].flat()) {
          read.push(...Object.values(row).filter(value => value instanceof Uint8Array).map(value => value.length));
        }
        return answer;
      };
    }
    return statement;
  };
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
  [ana, ben] = [await person('ana'), await person('ben')];
  ({ group } = await ask('POST', '/api/groups', ana, { name: 'Squad' }));
  await ask('POST', '/api/groups/join', ben, { code: group.inviteCode });
});
after(() => { server.closeAllConnections(); server.close(); });

const send = (method, path, who, body, headers = {}) => fetch(base + path, {
  method, headers: { 'content-type': Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json',
    ...(who && { authorization: 'Bearer ' + who.token }), ...headers },
  ...(body && { body: Buffer.isBuffer(body) ? body : JSON.stringify(body) }),
});
async function ask(...args) {
  const response = await send(...args), answer = await response.json();
  assert.equal(response.status, 200, `${args[1]} ${JSON.stringify(answer)}`);
  return answer;
}
async function person(username) {
  const { token, user } = await ask('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' });
  return { token, id: user.id, username: user.username };
}
// What was read while [work] ran.
async function reading(work) {
  read = [];
  const answer = await work();
  return { answer, read };
}
const picture = size => Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.alloc(size - 6, size % 256)]);
const later = () => new Promise(resolve => setTimeout(resolve, 3)); // so the next version of a picture has another time

// Looks at a picture: sent whole once, "not modified" after (without reading it), sent again once it changed, and gone
// once it's removed, also for whoever still has it.
async function checkPicture(path, { put, replace = put, remove }) {
  await put(picture(1000));
  const first = await reading(() => send('GET', path, ben));
  assert.equal(first.answer.status, 200);
  assert.deepEqual(Buffer.from(await first.answer.arrayBuffer()), picture(1000));
  assert.equal(first.answer.headers.get('content-type'), 'image/gif');
  assert.deepEqual(first.read, [1000]);
  const etag = first.answer.headers.get('etag');
  assert.ok(etag);

  const same = await reading(() => send('GET', path, ben, null, { 'if-none-match': etag }));
  assert.equal(same.answer.status, 304);
  assert.equal(same.answer.headers.get('etag'), etag);
  assert.deepEqual(same.read, []);

  if (replace) {
    await later();
    await replace(picture(2000));
    const changed = await reading(() => send('GET', path, ben, null, { 'if-none-match': etag }));
    assert.equal(changed.answer.status, 200);
    assert.notEqual(changed.answer.headers.get('etag'), etag);
    assert.deepEqual(Buffer.from(await changed.answer.arrayBuffer()), picture(2000));
    assert.deepEqual(changed.read, [2000]);
  }
  await remove();
  assert.equal((await send('GET', path, ben, null, { 'if-none-match': etag })).status, 404);
}

test('profile pictures and banners', async () => {
  await checkPicture(`/api/avatars/${encodeURIComponent(ana.username)}`,
    { put: bytes => ask('PUT', '/api/me/avatar', ana, bytes), remove: () => ask('DELETE', '/api/me/avatar', ana) });
  await checkPicture(`/api/banners/${ana.id}`,
    { put: bytes => ask('PUT', '/api/me/banner', ana, bytes), remove: () => ask('DELETE', '/api/me/banner', ana) });
});

test('a server’s icon, banner and role icons', async () => {
  for (const what of ['icon', 'banner']) {
    const path = `/api/groups/${group.id}/${what}`;
    await checkPicture(path, { put: bytes => ask('PUT', path, ana, bytes), remove: () => ask('DELETE', path, ana) });
  }
  const { roles } = (await ask('POST', `/api/groups/${group.id}/roles`, ana, { name: 'Pilots' })).group;
  const path = `/api/roles/${roles.find(r => r.name === 'Pilots').id}/icon`;
  await checkPicture(path, { put: bytes => ask('PUT', path, ana, bytes), remove: () => ask('DELETE', path, ana) });
});

test('a server folder’s picture', async () => {
  const path = '/api/me/folders/games/picture';
  await checkPicture(path, { put: bytes => ask('PUT', path, ben, bytes), remove: () => ask('DELETE', path, ben) });
});

test('emojis: using, renaming and deleting one doesn’t read its picture', async () => {
  const channel = group.channels[0].id;
  const messageOf = async text => (await ask('POST', `/api/channels/${channel}/messages`, ben, { text })).message.id;
  const reaction = async token => send('POST', `/api/messages/${await messageOf('hello')}/react`, ben, { emoji: token });
  const use = async (name, id) => {
    const token = `<:${name}:${id}>`;
    const used = await reading(async () => {
      assert.equal((await reaction(token)).status, 200);
      await ask('PUT', '/api/me/custom-status', ben, { text: 'here', emoji: token });
    });
    assert.deepEqual(used.read, []);
  };
  // A server's. Its address is its version: a picture is never replaced.
  const added = (await ask('POST', `/api/groups/${group.id}/emojis?name=wave`, ana, picture(1000))).group.emojis[0];
  await use('wave', added.id);
  await checkPicture(`/api/emojis/${added.id}`, { put: () => {}, replace: null, remove: async () => {
    // Someone who saves it has a whole copy of it.
    const { saved } = await ask('POST', '/api/me/custom-emojis/save', ben, { id: added.id });
    assert.deepEqual(Buffer.from(await (await send('GET', `/api/emojis/${saved.id}`, ana)).arrayBuffer()), picture(1000));
    const managed = await reading(async () => {
      await ask('PATCH', `/api/emojis/${added.id}`, ana, { name: 'waving' });
      await ask('DELETE', `/api/emojis/${added.id}`, ana);
    });
    assert.deepEqual(managed.read, []);
  } });
  // Your own.
  const mine = (await ask('POST', '/api/me/custom-emojis?name=mine', ben, picture(1000))).mine.find(e => e.name === 'mine');
  await use('mine', mine.id);
  await checkPicture(`/api/emojis/${mine.id}`,
    { put: () => {}, replace: null, remove: () => ask('DELETE', `/api/me/custom-emojis/${mine.id}`, ben) });
  // Someone else's own still isn't theirs to use.
  const anas = (await ask('POST', '/api/me/custom-emojis?name=anas', ana, picture(1000))).mine.find(e => e.name === 'anas');
  assert.equal((await reaction(`<:anas:${anas.id}>`)).status, 400);
});

test('saved looks: one of its pictures is read at a time, and none to save another', async () => {
  await ask('PUT', '/api/me/avatar', ana, picture(1000));
  await ask('PUT', '/api/me/banner', ana, picture(2000));
  const saving = await reading(() => ask('POST', '/api/me/profile-saves', ana));
  assert.deepEqual(saving.read, []);
  const { id } = saving.answer.save;
  for (const [part, size] of [['avatar', 1000], ['banner', 2000]]) {
    const { answer, read } = await reading(() => send('GET', `/api/me/profile-saves/${id}/${part}`, ana));
    assert.deepEqual(Buffer.from(await answer.arrayBuffer()), picture(size));
    assert.equal(answer.headers.get('content-type'), 'image/gif');
    assert.deepEqual(read, [size]);
    assert.equal((await send('GET', `/api/me/profile-saves/${id}/${part}`, ben)).status, 404);
  }
  for (const other of ['card_style', 'constructor']) {
    assert.equal((await send('GET', `/api/me/profile-saves/${id}/${other}`, ana)).status, 404);
  }
  await ask('DELETE', '/api/me/banner', ana);
  const without = (await ask('POST', '/api/me/profile-saves', ana)).save;
  assert.equal((await send('GET', `/api/me/profile-saves/${without.id}/banner`, ana)).status, 404);
});

test('sounds: playing, renaming and deleting one doesn’t read its audio', async () => {
  const wav = Buffer.alloc(44 + 800, 128);
  wav.write('RIFF', 0, 'latin1');
  wav.writeUInt32LE(36 + 800, 4);
  wav.write('WAVEfmt ', 8, 'latin1');
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(8000, 24);
  wav.writeUInt32LE(8000, 28);
  wav.writeUInt16LE(1, 32);
  wav.writeUInt16LE(8, 34);
  wav.write('data', 36, 'latin1');
  wav.writeUInt32LE(800, 40);
  const added = (await ask('POST', `/api/groups/${group.id}/sounds?name=Horn&emoji=${encodeURIComponent('📯')}`, ana, wav)).group;
  const [sound] = added.sounds;
  const { answer, read } = await reading(() => ask('POST', `/api/rooms/${added.rooms[0].id}/soundboard`, ben, { soundId: sound.id }));
  assert.deepEqual(read, []);
  assert.ok(JSON.stringify(answer).includes(sound.url));
  const file = await fetch(base + sound.url);
  assert.equal(file.headers.get('content-type'), 'audio/wav');
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), wav);
  assert.equal((await fetch(`${base}/api/sounds/${sound.id}/wrong`)).status, 404);
  const managed = await reading(async () => {
    await ask('PATCH', `/api/sounds/${sound.id}`, ana, { name: 'Trumpet' });
    return ask('DELETE', `/api/sounds/${sound.id}`, ana);
  });
  assert.deepEqual(managed.read, []);
  assert.equal(managed.answer.group.sounds, undefined);
  assert.equal((await fetch(base + sound.url)).status, 404);
});
