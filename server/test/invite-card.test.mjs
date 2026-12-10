// An invite link's card in chats: how many are online and in the server, and the button its owner styled.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
await new Promise(resolve => server.once('listening', resolve));
const base = `http://127.0.0.1:${server.address().port}`;
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const signup = name => api('POST', '/api/signup', { body: { email: name + '@example.com', username: name, password: 'password123' } })
  .then(r => r.body);

test('invite info has who is online and the invite button', async () => {
  const owner = await signup('cardowner');
  const member = await signup('cardmember');
  const outsider = await signup('cardoutsider');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Cards' } })).body;
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
  await api('PUT', '/api/me/status', { token: member.token, body: { status: 'offline' } });

  let { invite } = (await api('GET', `/api/invites/${group.inviteCode}`, { token: outsider.token })).body;
  assert.equal(invite.members, 2);
  assert.equal(invite.online, 1);
  assert.deepEqual(invite.button, { color: null, effect: '' });

  // Only whoever can change the server's settings styles it, with a colour and one of the effects.
  const style = token => api('PATCH', `/api/groups/${group.id}/settings`, { token, body: { inviteButton: { color: 0xC6F36B, effect: 'shine' } } });
  assert.equal((await style(member.token)).status, 403);
  const saved = await style(owner.token);
  assert.equal(saved.status, 200);
  assert.deepEqual(saved.body.group.settings.inviteButton, { color: 0xC6F36B, effect: 'shine' });
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token,
    body: { inviteButton: { color: null, effect: 'sparkles' } } })).status, 400);
  ({ invite } = (await api('GET', `/api/invites/${group.inviteCode}`, { token: outsider.token })).body);
  assert.deepEqual(invite.button, { color: 0xC6F36B, effect: 'shine' });
});
