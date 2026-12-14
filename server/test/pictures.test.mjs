// Pictures in chats: uploading, sending, who can see them, and deleting.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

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
const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 7)]);
const upload = (channelId, token, bytes = png) => fetch(`${base}/api/channels/${channelId}/pictures?width=640&height=480`, {
  method: 'POST', headers: { 'content-type': 'image/png', authorization: 'Bearer ' + token }, body: bytes,
});

test('send a picture, see it, and delete it', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;

  // Only real pictures, and only by members.
  assert.equal((await upload(channelId, ana.token, Buffer.from('not a picture'))).status, 400);
  assert.equal((await upload(channelId, cy.token)).status, 404);
  const uploaded = await upload(channelId, ana.token);
  assert.equal(uploaded.status, 200);
  const { picture } = await uploaded.json();
  assert.deepEqual([picture.width, picture.height], [640, 480]);

  // Draft uploads stay with the uploader until sent.
  const draft = who => fetch(`${base}/api/pictures/${picture.id}`, { headers: { authorization: 'Bearer ' + who.token } });
  assert.equal((await draft(ben)).status, 404);
  assert.equal((await draft(ana)).status, 200);

  // Someone else can't send your upload; you can, with or without words.
  assert.equal((await api('POST', `/api/channels/${channelId}/messages`, { token: ben.token, body: { pictureId: picture.id } })).status, 404);
  const sent = await api('POST', `/api/channels/${channelId}/messages`, { token: ana.token, body: { pictureId: picture.id } });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.message.picture.id, picture.id);
  assert.equal(sent.body.message.text, '');
  // The same upload can't be sent twice.
  assert.equal((await api('POST', `/api/channels/${channelId}/messages`, { token: ana.token, body: { pictureId: picture.id } })).status, 404);

  const page = (await api('GET', `/api/channels/${channelId}/messages`, { token: ben.token })).body;
  assert.equal(page.messages[0].picture.id, picture.id);
  const reply = await api('POST', `/api/channels/${channelId}/messages`, { token: ben.token, body: { text: 'nice', replyTo: sent.body.message.id } });
  assert.equal(reply.body.message.replyTo.text, '📷 Photo');

  // Members can download it; others can't.
  const seen = await fetch(`${base}/api/pictures/${picture.id}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal(seen.status, 200);
  assert.match(seen.headers.get('vary'), /Authorization/i);
  assert.match(seen.headers.get('cache-control'), /private, max-age=/);
  assert.equal(seen.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await seen.arrayBuffer()), png);
  assert.equal((await fetch(`${base}/api/pictures/${picture.id}`, { headers: { authorization: 'Bearer ' + cy.token } })).status, 404);

  // Deleting the message for everyone deletes the picture too.
  await api('DELETE', `/api/messages/${sent.body.message.id}`, { token: ana.token });
  assert.equal((await fetch(`${base}/api/pictures/${picture.id}`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);
});

test('the audit log keeps a deleted picture for moderators, and lists who joins and leaves', async () => {
  const [ana, ben, cy] = [await person('audana'), await person('audben'), await person('audcy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Logged' } })).body.group;
  const log = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });
  await api('POST', `/api/groups/${group.id}/leave`, { token: cy.token });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const up = await upload(channelId, ben.token);
  const got = await up.json();
  assert.equal(up.status, 200, JSON.stringify(got));
  const { picture } = got;
  const sent = (await api('POST', `/api/channels/${channelId}/messages`, { token: ben.token, body: { text: 'look', pictureId: picture.id } })).body.message;
  await api('DELETE', `/api/messages/${sent.id}`, { token: ben.token });

  const lines = (await api('GET', `/api/channels/${log}/messages`, { token: ana.token })).body.messages;
  assert.deepEqual(lines.map(m => `${shownName(m.username)} ${m.text}`), [
    'audana made the audit log #log',
    `audben joined with the invite code ${group.inviteCode}`, `audcy joined with the invite code ${group.inviteCode}`,
    'audcy left the server', 'audben deleted their own message in #general: “look” (with a picture)',
  ]);
  const kept = lines.at(-1).picture;
  assert.ok(kept && kept.id !== picture.id);
  const get = (id, who) => fetch(`${base}/api/pictures/${id}`, { headers: { authorization: 'Bearer ' + who.token } });
  assert.equal((await get(picture.id, ana)).status, 404); // the original is gone
  assert.equal((await get(kept.id, ana)).status, 200); // the log's copy, for whoever can read the log
  assert.equal((await get(kept.id, ben)).status, 404); // ben can't see the audit log
});

test('several pictures go in one message, as an album', async () => {
  const [ana, ben] = [await person('albana'), await person('albben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Album' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const ids = [];
  for (let i = 0; i < 3; i++) ids.push((await (await upload(channelId, ana.token)).json()).picture.id);

  // Someone else's upload can't go in your album, nor the same one twice.
  const bens = (await (await upload(channelId, ben.token)).json()).picture.id;
  const send = morePictureIds => api('POST', `/api/channels/${channelId}/messages`,
    { token: ana.token, body: { text: 'look', pictureId: ids[0], morePictureIds } });
  assert.equal((await send([bens])).status, 404);
  assert.equal((await send([ids[1], ids[1]])).status, 404);

  const sent = await send([ids[1], ids[2]]);
  assert.equal(sent.status, 200);
  assert.equal(sent.body.message.text, 'look');
  assert.equal(sent.body.message.picture.id, ids[0]);
  assert.deepEqual(sent.body.message.more.map(m => m.picture.id), [ids[1], ids[2]]);
  const page = (await api('GET', `/api/channels/${channelId}/messages`, { token: ben.token })).body;
  assert.deepEqual(page.messages.at(-1).more.map(m => m.picture.id), [ids[1], ids[2]]);

  // Deleting it deletes them all.
  await api('DELETE', `/api/messages/${sent.body.message.id}`, { token: ana.token });
  for (const id of ids) {
    assert.equal((await fetch(`${base}/api/pictures/${id}`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);
  }
});
