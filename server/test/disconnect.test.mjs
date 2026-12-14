import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const service = liveKit({});
let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: service, attemptsPerMinute: 1000 }).listen(0);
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
  return { token: body.token, id: body.user.id };
}

test('moderator gets a retryable error when LiveKit cannot confirm a disconnect', async () => {
  const [owner, member] = await Promise.all([person('leader'), person('guest')]);
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Team' } })).body;
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
  const disconnect = () => api('POST', `/api/groups/${group.id}/members/${member.id}/disconnect`, { token: owner.token, });
  service.removeParticipant = async () => false;
  assert.equal((await disconnect()).status, 503);
  service.removeParticipant = async () => { throw new Error('offline'); };
  assert.equal((await disconnect()).status, 503);
  service.removeParticipant = async () => true;
  assert.equal((await disconnect()).status, 200);
});
