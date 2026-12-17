// DMs, group chats and profile cards, and that servers stay separate from them.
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
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}

test('DMs, group chats, profile cards', async () => {
  const [ana, ben, cy, dee, eve] = [await person('ana'), await person('ben'), await person('cy'), await person('dee'), await person('eve')];
  await befriend(ana, ben);
  await befriend(ana, cy);

  // Strangers can't be messaged or looked up.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [dee.id] } })).status, 403);
  assert.equal((await api('GET', `/api/users/${dee.id}`, { token: ana.token })).status, 404);

  // A DM with a friend; asking again opens the same one.
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  assert.equal(dm.kind, 'dm');
  assert.equal(dm.title, 'ben');
  assert.equal((await api('POST', '/api/dms', { token: ben.token, body: { userIds: [ana.id] } })).body.dm.id, dm.id);
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'hey' } });
  let benDms = (await api('GET', '/api/dms', { token: ben.token })).body.dms;
  assert.deepEqual(benDms.map(d => [d.title, d.unread, d.last.text]), [['ana', 1, 'hey']]);
  assert.equal((await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body.channel.name, 'ana');

  // DMs and group chats never show up as servers, and server routes don't work on them.
  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups, []);
  assert.equal((await api('GET', `/api/groups/${dm.id}`, { token: ana.token })).status, 404);
  assert.equal((await api('POST', `/api/groups/${dm.id}/channels`, { token: ana.token, body: { name: 'x' } })).status, 404);

  // Blocking stops the DM.
  await api('POST', `/api/blocks/${ana.id}`, { token: ben.token });
  const blocked = (await api('GET', '/api/dms', { token: ben.token })).body.dms.find(d => d.id === dm.id);
  assert.equal(blocked.last, null);
  assert.equal(blocked.unread, 0);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'hello?' } })).status, 403);
  await api('DELETE', `/api/blocks/${ana.id}`, { token: ben.token });
  await befriend(ana, ben);

  // A group chat: only friends; anyone renames and adds friends; only the owner removes others.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id, dee.id] } })).status, 403);
  const chat = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id, cy.id] } })).body.dm;
  assert.equal(chat.kind, 'group');
  assert.equal(chat.title, 'ben, cy');
  const renamed = await api('PATCH', `/api/dms/${chat.id}`, { token: ben.token, body: { name: 'Duo queue' } });
  assert.equal(renamed.body.dm.title, 'Duo queue');
  await befriend(ben, eve);
  assert.equal((await api('POST', `/api/dms/${chat.id}/members`, { token: ben.token, body: { userId: eve.id } })).status, 200);
  assert.equal((await api('DELETE', `/api/dms/${chat.id}/members/${cy.id}`, { token: ben.token })).status, 403);
  assert.equal((await api('DELETE', `/api/dms/${chat.id}/members/${cy.id}`, { token: ana.token })).status, 200);
  assert.equal((await api('GET', `/api/dms/${chat.id}`, { token: cy.token })).status, 404);
  assert.equal((await api('POST', `/api/dms/${dm.id}/members`, { token: ana.token, body: { userId: cy.id } })).status, 400);

  // In a group chat the owner can't delete other people's messages for everyone (only in a server).
  const benSays = (await api('POST', `/api/channels/${chat.channelId}/messages`, { token: ben.token, body: { text: 'gg' } })).body.message;
  const inbox = (await api('GET', '/api/dms', { token: ana.token })).body.dms;
  const summaries = [dm, chat].map(group => inbox.find(d => d.id === group.id));
  assert.deepEqual(summaries.map(d => [d.channelId, d.unread, d.last.text, d.last.mine]),
    [[dm.channelId, 0, 'hey', true], [chat.channelId, 1, 'gg', false]]);
  for (const summary of summaries) {
    assert.equal(summary.last.deleted, false);
    const single = (await api('GET', `/api/dms/${summary.id}`, { token: ana.token })).body.dm;
    assert.deepEqual(summary.members, single.members);
    assert.deepEqual(summary.last, single.last);
  }
  assert.equal((await api('DELETE', `/api/messages/${benSays.id}`, { token: ana.token })).status, 403);

  // The owner leaves: the chat goes to whoever has been in it longest.
  await api('DELETE', `/api/dms/${chat.id}/members/${ana.id}`, { token: ana.token });
  assert.equal((await api('GET', `/api/dms/${chat.id}`, { token: ben.token })).body.dm.ownerId, ben.id);

  // Profile cards: mutual servers and friends, and how you're connected.
  const squad = (await api('POST', '/api/groups', { token: cy.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ana.token, body: { code: squad.inviteCode } });
  await api('POST', '/api/groups/join', { token: dee.token, body: { code: squad.inviteCode } });
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: squad.inviteCode } });
  const card = (await api('GET', `/api/users/${cy.id}`, { token: ana.token })).body;
  assert.equal(shownName(card.user.username), 'cy');
  assert.ok(card.user.joinedAt > 0);
  assert.deepEqual(card.mutualServers.map(s => s.name), ['Squad']);
  assert.equal(card.friend, 'friends');
  const deeCard = (await api('GET', `/api/users/${dee.id}`, { token: ana.token })).body;
  assert.equal(deeCard.friend, null);
  assert.deepEqual(deeCard.mutualFriends, []);
  assert.deepEqual((await api('GET', `/api/users/${ben.id}`, { token: cy.token })).body.mutualFriends.map(u => shownName(u.username)), ['ana']);
  // Sharing a server is enough to DM someone.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [dee.id] } })).status, 200);
  // Only the server's owner manages it.
  assert.equal((await api('PATCH', `/api/groups/${squad.id}`, { token: ana.token, body: { name: 'Mine' } })).body.error, 'You aren’t allowed to change this server’s settings.');
});

test('Only friends can message you, when you choose that', async () => {
  const [fay, gus, hal] = [await person('fay'), await person('gus'), await person('hal')];
  await befriend(fay, hal);
  // Gus shares a server with Fay, so he can DM her until she turns it on.
  const server = (await api('POST', '/api/groups', { token: fay.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: gus.token, body: { code: server.inviteCode } });
  const dm = (await api('POST', '/api/dms', { token: gus.token, body: { userIds: [fay.id] } })).body.dm;
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: gus.token, body: { text: 'hi' } })).status, 200);

  assert.equal((await api('GET', '/api/me/privacy', { token: fay.token })).body.dmsFriendsOnly, false);
  assert.equal((await api('PUT', '/api/me/privacy', { token: fay.token, body: { dmsFriendsOnly: true } })).body.dmsFriendsOnly, true);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: gus.token, body: { text: 'hi?' } })).status, 403);
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/token`, { token: gus.token, body: {} })).status, 403);
  assert.equal((await api('GET', `/api/users/${fay.id}`, { token: gus.token })).body.friendsOnly, true);
  // Fay can still write to him, and her friends can still message her.
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: fay.token, body: { text: 'sup' } })).status, 200);
  const halDm = (await api('POST', '/api/dms', { token: hal.token, body: { userIds: [fay.id] } })).body.dm;
  assert.equal((await api('POST', `/api/channels/${halDm.channelId}/messages`, { token: hal.token, body: { text: 'yo' } })).status, 200);
  // Becoming friends lets Gus in again.
  await befriend(gus, fay);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: gus.token, body: { text: 'friends now' } })).status, 200);
});

test('Message requests: DMs from people who aren’t friends wait until accepted', async () => {
  const [ida, jo, kit, lu] = [await person('ida'), await person('jo'), await person('kit'), await person('lu')];
  await befriend(ida, lu);
  const server = (await api('POST', '/api/groups', { token: ida.token, body: { name: 'Squad' } })).body.group;
  for (const p of [jo, kit]) await api('POST', '/api/groups/join', { token: p.token, body: { code: server.inviteCode } });
  // A DM Ida already has stays as it is when she turns requests on.
  const old = (await api('POST', '/api/dms', { token: kit.token, body: { userIds: [ida.id] } })).body.dm;
  await api('POST', `/api/channels/${old.channelId}/messages`, { token: kit.token, body: { text: 'hey' } });

  const set = await api('PUT', '/api/me/privacy', { token: ida.token, body: { dms: 'requests' } });
  assert.deepEqual(set.body, { dms: 'requests', dmsFriendsOnly: false });
  assert.equal((await api('GET', `/api/users/${ida.id}`, { token: jo.token })).body.messageRequests, true);

  // Jo can still write; for Ida it's a request, not a DM.
  const dm = (await api('POST', '/api/dms', { token: jo.token, body: { userIds: [ida.id] } })).body.dm;
  let list = (await api('GET', '/api/dms', { token: ida.token })).body;
  assert.deepEqual(list.requests, []); // nothing in it yet
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: jo.token, body: { text: 'hi' } })).status, 200);
  list = (await api('GET', '/api/dms', { token: ida.token })).body;
  assert.deepEqual(list.requests.map(d => d.id), [dm.id]);
  assert.ok(!list.dms.some(d => d.id === dm.id));
  assert.ok(list.dms.some(d => d.id === old.id));
  assert.ok((await api('GET', '/api/dms', { token: jo.token })).body.dms.some(d => d.id === dm.id));
  // No calls until it's accepted.
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/token`, { token: jo.token, body: {} })).status, 403);
  // Friends aren't requests.
  const luDm = (await api('POST', '/api/dms', { token: lu.token, body: { userIds: [ida.id] } })).body.dm;
  await api('POST', `/api/channels/${luDm.channelId}/messages`, { token: lu.token, body: { text: 'yo' } });
  assert.ok((await api('GET', '/api/dms', { token: ida.token })).body.dms.some(d => d.id === luDm.id));

  // Accepting moves it to her DMs.
  assert.equal((await api('POST', `/api/dms/${dm.id}/request`, { token: ida.token, body: { accept: true } })).status, 200);
  list = (await api('GET', '/api/dms', { token: ida.token })).body;
  assert.ok(list.dms.some(d => d.id === dm.id));
  assert.deepEqual(list.requests, []);
  assert.equal((await api('POST', `/api/dms/${dm.id}/request`, { token: ida.token, body: { accept: true } })).status, 400);

  // Declining hides it, and Kit can't write there anymore.
  const kitNew = await person('kit2');
  await api('POST', '/api/groups/join', { token: kitNew.token, body: { code: server.inviteCode } });
  const spam = (await api('POST', '/api/dms', { token: kitNew.token, body: { userIds: [ida.id] } })).body.dm;
  await api('POST', `/api/channels/${spam.channelId}/messages`, { token: kitNew.token, body: { text: 'buy' } });
  assert.equal((await api('POST', `/api/dms/${spam.id}/request`, { token: ida.token, body: { accept: false } })).status, 200);
  list = (await api('GET', '/api/dms', { token: ida.token })).body;
  assert.ok(!list.dms.some(d => d.id === spam.id) && !list.requests.some(d => d.id === spam.id));
  assert.equal((await api('POST', `/api/channels/${spam.channelId}/messages`, { token: kitNew.token, body: { text: 'buy?' } })).status, 403);

  // Old apps still read and set the friends-only switch.
  assert.deepEqual((await api('PUT', '/api/me/privacy', { token: ida.token, body: { dmsFriendsOnly: true } })).body, { dms: 'friends', dmsFriendsOnly: true });
  assert.deepEqual((await api('PUT', '/api/me/privacy', { token: ida.token, body: { dms: 'open' } })).body, { dms: 'open', dmsFriendsOnly: false });
});

test('Closing a DM hides it until something new; deleting it clears it for you only', async () => {
  const [fay, gus] = [await person('mo'), await person('ned')];
  await befriend(fay, gus);
  const dm = (await api('POST', '/api/dms', { token: fay.token, body: { userIds: [gus.id] } })).body.dm;
  const send = (who, text) => api('POST', `/api/channels/${dm.channelId}/messages`, { token: who.token, body: { text } });
  const list = async who => (await api('GET', '/api/dms', { token: who.token })).body.dms.map(d => d.id);
  const texts = async who => (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: who.token })).body.messages.map(m => m.text);
  await send(fay, 'one');

  // Closed: gone from your list only; their next message brings it back.
  assert.equal((await api('POST', `/api/dms/${dm.id}/close`, { token: fay.token })).status, 200);
  assert.deepEqual(await list(fay), []);
  assert.deepEqual(await list(gus), [dm.id]);
  await new Promise(resolve => setTimeout(resolve, 5));
  await send(gus, 'two');
  assert.deepEqual(await list(fay), [dm.id]);

  // Opening it again (messaging them from their card) brings it back too.
  await api('POST', `/api/dms/${dm.id}/close`, { token: fay.token });
  assert.deepEqual(await list(fay), []);
  await api('POST', '/api/dms', { token: fay.token, body: { userIds: [gus.id] } });
  assert.deepEqual(await list(fay), [dm.id]);

  // Deleted: your history is gone and it's closed; theirs stays.
  assert.equal((await api('POST', `/api/dms/${dm.id}/delete`, { token: fay.token })).status, 200);
  assert.deepEqual(await list(fay), []);
  assert.deepEqual(await texts(fay), []);
  assert.deepEqual(await texts(gus), ['one', 'two']);
  await new Promise(resolve => setTimeout(resolve, 5));
  await send(gus, 'three');
  const back = (await api('GET', '/api/dms', { token: fay.token })).body.dms;
  assert.deepEqual(back.map(d => [d.id, d.unread, d.last.text]), [[dm.id, 1, 'three']]);
  assert.deepEqual(await texts(fay), ['three']);

  // Only for conversations you're in.
  const hal = await person('ola');
  assert.equal((await api('POST', `/api/dms/${dm.id}/delete`, { token: hal.token })).status, 404);
});

test('Mark unread puts a read DM back in the list as unread', async () => {
  const [ivy, jon, kit] = [await person('ivyunread'), await person('jonunread'), await person('kitunread')];
  await befriend(ivy, jon);
  const dm = (await api('POST', '/api/dms', { token: ivy.token, body: { userIds: [jon.id] } })).body.dm;
  for (const text of ['a', 'b', 'c']) await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ivy.token, body: { text } });
  const messages = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: jon.token })).body.messages;
  await api('POST', `/api/channels/${dm.channelId}/read`, { token: jon.token, body: {} });
  const unread = async () => (await api('GET', '/api/dms', { token: jon.token })).body.dms.find(d => d.id === dm.id).unread;
  assert.equal(await unread(), 0);

  // From the second message on: two unread again.
  const b = messages.find(m => m.text === 'b');
  assert.deepEqual((await api('POST', `/api/channels/${dm.channelId}/unread`, { token: jon.token, body: { seq: b.seq } })).body,
    { readSeq: b.seq - 1 });
  assert.equal(await unread(), 2);
  // Reading it again clears it; a message that isn't there, or a chat you're not in, is refused.
  await api('POST', `/api/channels/${dm.channelId}/read`, { token: jon.token, body: {} });
  assert.equal(await unread(), 0);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/unread`, { token: jon.token, body: { seq: 99 } })).status, 400);
  assert.notEqual((await api('POST', `/api/channels/${dm.channelId}/unread`, { token: kit.token, body: { seq: b.seq } })).status, 200);
});

test('overlapping settings snapshots preserve independent sections and legacy replacement', async () => {
  const { token } = await person('settingsmerge');
  const save = (settings, changed) => api('PUT', '/api/me/settings', { token, body: { settings, changed } });
  await save({ hiddenStreaks: ['dm'], pinnedDms: [] }, ['hiddenStreaks']);
  const result = await save({ hiddenStreaks: [], pinnedDms: ['other'] }, ['pinnedDms']);
  assert.deepEqual(result.body.settings, { hiddenStreaks: ['dm'], pinnedDms: ['other'] });
  assert.equal((await save({}, ['missing'])).status, 400);
  assert.deepEqual((await save({ pinnedDms: [] })).body.settings, { pinnedDms: [] });
});
