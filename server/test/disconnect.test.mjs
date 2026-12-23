import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const service = liveKit({});
let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: service, attemptsPerMinute: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['modone@example.com'] }).listen(0);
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

test('someone suspended is out of their voice rooms and calls at once, and their open app hears', async () => {
  const [mod, member] = [await person('modone'), await person('loudone')];
  const { group } = (await api('POST', '/api/groups', { token: mod.token, body: { name: 'Calm' } })).body;
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
  await api('POST', '/api/friends', { token: mod.token, body: { username: member.username } });
  await api('POST', `/api/friends/${mod.id}/accept`, { token: member.token });
  const { dm } = (await api('POST', '/api/dms', { token: mod.token, body: { userIds: [member.id] } })).body;
  const room = (await api('GET', `/api/groups/${group.id}`, { token: member.token })).body.group.rooms[0].id;
  const { mark } = (await api('GET', '/api/calls', { token: member.token })).body;
  const waiting = api('GET', `/api/calls?mark=${mark}`, { token: member.token });
  await new Promise(done => setTimeout(done, 200));
  const removed = [];
  service.removeParticipant = async (name, id) => { removed.push([name, id]); return true; };
  const { report } = (await api('POST', '/api/reports', { token: mod.token, body: { userId: member.id, reason: 'Threats' } })).body;
  const at = Date.now();
  assert.equal((await api('POST', `/api/admin/reports/${report.id}/resolve`, { token: mod.token, body: { suspendDays: 1 } })).status, 200);
  await waiting;
  assert.ok(Date.now() - at < 5000, 'the open app was answered at once');
  assert.deepEqual(removed.sort(), [[`call_${dm.id}`, member.id], [`room_${room}`, member.id]]);
  assert.equal((await api('GET', '/api/calls', { token: member.token })).status, 401);
});
