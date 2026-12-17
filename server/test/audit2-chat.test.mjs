// Second audit: what blocking and "delete for me" hide stays hidden in reply quotes and "is typing", a DM blocked
// either way can't be edited into either, deleting an account wakes whoever follows its servers, taking a role needs
// the same permissions as giving it, and the long-poll entries can be dropped without an app missing a change.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { HIDDEN_TEXT } from '../chat.mjs';
import { liveEntries } from '../live.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, accountGraceMs: 0 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function server3(owner, ...others) {
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Audit' } })).body.group;
  for (const o of others) await api('POST', '/api/groups/join', { token: o.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.channels[0].id;
  return { group, channel };
}
const page = (channel, who) => api('GET', `/api/channels/${channel}/messages`, { token: who.token }).then(r => r.body);

test('a reply doesn’t quote a message from someone you blocked, or one you deleted for yourself', async () => {
  const [ana, ben, cy] = [await person('qana'), await person('qben'), await person('qcy')];
  const { channel } = await server3(ana, ben, cy);
  const secret = (await api('POST', `/api/channels/${channel}/messages`, { token: cy.token, body: { text: 'the secret' } })).body.message;
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'ha', replyTo: secret.id } });
  const visible = (await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'public' } })).body.message;
  for (const replyTo of [secret.id, visible.id]) {
    await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'again', replyTo } });
  }
  const quoteFor = async who => (await page(channel, who)).messages.find(m => m.text === 'ha').replyTo;

  assert.equal((await quoteFor(ana)).text, 'the secret');
  await api('POST', `/api/blocks/${cy.id}`, { token: ana.token });
  const blocked = await quoteFor(ana);
  assert.equal(blocked.text, HIDDEN_TEXT);
  assert.equal(blocked.id, secret.id);
  assert.equal(shownName(typeof blocked.username), 'string');
  assert.equal(blocked.deleted, undefined);
  const again = (await page(channel, ana)).messages.filter(m => m.text === 'again');
  assert.equal(again.length, 2);
  assert.deepEqual(again.find(m => m.replyTo.id === secret.id).replyTo, blocked);
  assert.equal(again.find(m => m.replyTo.id === visible.id).replyTo.text, 'public');
  assert.equal((await quoteFor(ben)).text, 'the secret'); // others still see it
  await api('DELETE', `/api/blocks/${cy.id}`, { token: ana.token });
  assert.equal((await quoteFor(ana)).text, 'the secret');

  await api('DELETE', `/api/messages/${secret.id}?for=me`, { token: ana.token });
  assert.equal((await quoteFor(ana)).text, HIDDEN_TEXT);
  assert.equal((await quoteFor(ben)).text, 'the secret');
});

test('“is typing” leaves out people you blocked (in a DM, either way)', async () => {
  const [ana, ben, cy] = [await person('tana'), await person('tben'), await person('tcy')];
  const { channel } = await server3(ana, ben, cy);
  await api('POST', `/api/blocks/${ben.id}`, { token: ana.token });
  await api('POST', `/api/channels/${channel}/typing`, { token: ben.token, body: { typing: true } });
  assert.deepEqual((await page(channel, ana)).typing, []);
  assert.deepEqual((await page(channel, cy)).typing.map(shownName), ['tben']);

  // A DM: someone who blocked you doesn't show you typing either.
  await api('DELETE', `/api/blocks/${ben.id}`, { token: ana.token });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  await api('POST', `/api/channels/${dm.channelId}/typing`, { token: ana.token, body: { typing: true } });
  assert.deepEqual((await page(dm.channelId, ben)).typing.map(shownName), ['tana']);
  await api('POST', `/api/blocks/${ben.id}`, { token: ana.token });
  assert.deepEqual((await page(dm.channelId, ben)).typing, []);
});

test('a DM blocked either way can’t be edited in either', async () => {
  const [ana, ben] = [await person('eana'), await person('eben')];
  await server3(ana, ben);
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const sent = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'hi' } })).body.message;
  const edit = text => api('PATCH', `/api/messages/${sent.id}`, { token: ana.token, body: { text } });
  assert.equal((await edit('hi!')).status, 200);
  await api('POST', `/api/blocks/${ana.id}`, { token: ben.token });
  const refused = await edit('something nasty');
  assert.equal(refused.status, 403);
  assert.equal(refused.body.error, 'You can’t message this person.');
  await api('DELETE', `/api/blocks/${ana.id}`, { token: ben.token });
  await api('POST', `/api/blocks/${ben.id}`, { token: ana.token });
  assert.equal((await edit('again')).status, 403);
  await api('DELETE', `/api/blocks/${ben.id}`, { token: ana.token });
  assert.equal((await edit('fine now')).status, 200);
});

test('deleting an account wakes whoever waits on its servers at once', async () => {
  const [ana, ben] = [await person('dana'), await person('dben')];
  const { group } = await server3(ana, ben);
  const { mark } = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;
  const started = Date.now();
  const waiting = api('GET', `/api/groups/${group.id}?mark=${encodeURIComponent(mark)}`, { token: ben.token });
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.equal((await api('DELETE', '/api/me', { token: ana.token, body: { password: 'password123' } })).status, 200);
  assert.equal((await waiting).status, 404);
  assert.ok(Date.now() - started < 5000);
});

test('taking a role needs the same permissions as giving it', async () => {
  const [owner, mod, joe] = [await person('rowner'), await person('rmod'), await person('rjoe')];
  const { group } = await server3(owner, mod, joe);
  const role = body => api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body }).then(r => r.body.group.roles.at(-1));
  const modRole = await role({ name: 'Mod', color: 0x00ff00, permissions: ['manage_roles'] });
  const banRole = await role({ name: 'Banner', color: 0xff0000, permissions: ['ban'] });
  const plainRole = await role({ name: 'Plain', color: 0x0000ff });
  const set = (who, ids, token) => api('PUT', `/api/groups/${group.id}/members/${who.id}/roles`, { token, body: { roleIds: ids } });
  await set(mod, [modRole.id], owner.token);
  await set(joe, [banRole.id], owner.token);
  // The mod can't give Banner, and can't take it either; Plain they can give and take.
  assert.equal((await set(joe, [], mod.token)).status, 403);
  assert.equal((await set(joe, [banRole.id, plainRole.id], mod.token)).status, 200);
  assert.equal((await set(joe, [banRole.id], mod.token)).status, 200);
  const joeRoles = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.members.find(m => m.id === joe.id).roleIds;
  assert.deepEqual(joeRoles, [banRole.id]);
});

test('dropped long-poll entries never bring back a mark an app already saw', () => {
  let t = 0;
  const lives = liveEntries(() => t, { idleMs: 10 });
  const seen = [];
  const mark = id => lives.value(id);
  seen.push(mark('a')); // nothing yet
  lives.entry('a').version = lives.next(); // a change
  assert.notEqual(mark('a'), seen[0]);
  seen.push(mark('a'));
  t = 100;
  lives.prune(); // dropped: reads the same as before (no change since)
  assert.equal(lives.map.size, 0);
  assert.equal(mark('a'), seen[1]);
  lives.entry('a').version = lives.next();
  assert.ok(!seen.includes(mark('a')));
  // Someone waiting keeps the entry.
  lives.entry('b').waiters.add(() => {});
  t = 1000;
  lives.prune();
  assert.ok(lives.map.has('b'));
  assert.ok(!lives.map.has('a'));
});

test('a message you deleted for yourself doesn’t keep its channel and server unread after you read it', async () => {
  const [ana, ben] = [await person('urana'), await person('urben')];
  const { group, channel } = await server3(ana, ben);
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'first' } });
  const last = (await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'last' } })).body.message;
  await api('DELETE', `/api/messages/${last.id}?for=me`, { token: ana.token });
  // The app marks read up to the newest message it was shown: "first".
  const shown = (await page(channel, ana)).messages;
  await api('POST', `/api/channels/${channel}/read`, { token: ana.token, body: { seq: shown.at(-1).seq } });
  const detail = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group;
  assert.equal(detail.channels.find(c => c.id === channel).unread, 0);
  const summary = (await api('GET', '/api/groups', { token: ana.token })).body.groups.find(g => g.id === group.id);
  assert.equal(summary.unread, false);
});
