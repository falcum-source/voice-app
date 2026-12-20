// Custom invite links (destinovacall.com/invite/MYSERVER): site admin review.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com', 'review@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', 'user-agent': 'Dart/3.9 (dart:io)',
      ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username, email = `${username}@example.com`) {
  const { body } = await api('POST', '/api/signup', { body: { email, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}

test('only admins set a custom invite link, and it works like any other', async () => {
  const boss = await person('cibos', 'boss@example.com');
  const ana = await person('ciana');
  const ben = await person('ciben');
  const mine = (await api('POST', '/api/groups', { token: boss.token, body: { name: 'Main' } })).body.group;
  const hers = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Hers' } })).body.group;

  // Not an admin: refused, even as the owner. Without a code, a new random link still works for everyone.
  assert.equal((await api('POST', `/api/groups/${hers.id}/invite`, { token: ana.token, body: { code: 'hers' } })).status, 403);
  assert.equal((await api('POST', `/api/groups/${hers.id}/invite`, { token: ana.token })).status, 200);

  // A site admin can help another owner after joining, without gaining other management rights.
  const path = `/api/groups/${hers.id}/invite`;
  const custom = { token: boss.token, body: { code: 'her-server' } };
  assert.equal((await api('POST', path, custom)).status, 404);
  const original = (await api('POST', path, { token: ana.token })).body.inviteCode;
  assert.equal((await api('POST', '/api/groups/join', { token: boss.token, body: { code: original } })).status, 200);
  assert.equal((await api('POST', path, { token: boss.token })).status, 403);
  assert.equal((await api('POST', path, custom)).body.inviteCode, 'HERSERVER');
  assert.equal((await api('GET', '/api/invites/herserver', { token: ben.token })).body.invite.groupId, hers.id);
  // The link already shared still works next to the custom one.
  assert.equal((await api('GET', `/api/invites/${original}`, { token: ben.token })).body.invite.groupId, hers.id);
  // A new random link from the owner replaces only the random one: the custom link stays.
  const fresh = (await api('POST', path, { token: ana.token })).body.inviteCode;
  assert.notEqual(fresh, original);
  assert.equal((await api('GET', '/api/invites/herserver', { token: ben.token })).body.invite.groupId, hers.id);
  assert.equal((await api('GET', `/api/groups/${hers.id}`, { token: ana.token })).body.group.inviteCode, 'HERSERVER');
  // A custom link can't take over another server's existing link.
  const mineCode = (await api('GET', `/api/groups/${mine.id}`, { token: boss.token })).body.group.inviteCode;
  assert.equal((await api('POST', path, { token: boss.token, body: { code: mineCode } })).status, 409);

  // Too short, then a good one (any case, dashes dropped).
  assert.equal((await api('POST', `/api/groups/${mine.id}/invite`, { token: boss.token, body: { code: 'ab' } })).status, 400);
  const set = await api('POST', `/api/groups/${mine.id}/invite`, { token: boss.token, body: { code: 'my-server' } });
  assert.equal(set.status, 200);
  assert.equal(set.body.inviteCode, 'MYSERVER');

  // Taken by another server.
  const other = (await api('POST', '/api/groups', { token: boss.token, body: { name: 'Other' } })).body.group;
  assert.equal((await api('POST', `/api/groups/${other.id}/invite`, { token: boss.token, body: { code: 'MyServer' } })).status, 409);

  // Joining with the link, typed in lower case.
  const looked = await api('GET', '/api/invites/myserver', { token: ben.token });
  assert.equal(looked.body.invite.groupId, mine.id);
  const joined = await api('POST', '/api/groups/join', { token: ben.token, body: { code: 'https://destinovacall.com/invite/myserver' } });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.group.id, mine.id);
});

test('100 members unlock a managed request, only site moderation can activate it', async () => {
  const owner = await person('linkowner');
  const admin = await person('review', 'review@example.com');
  const member = await person('linkmember');
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Community' } })).body.group;
  const path = '/api/groups/' + group.id;
  const queue = '/api/admin/invite-requests';
  const request = (user, code = 'our-place') => api('POST', path + '/invite-request', { token: user.token, body: { code } });
  const review = (user, id, approve) => api('POST', queue + '/' + id, { token: user.token, body: { approve } });
  const pending = async () => (await api('GET', queue, admin)).body.requests;
  const add = id => db.prepare('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,0)').run(group.id, id);
  for (let i = 0; i < 98; i++) {
    const id = 'seed' + i;
    db.prepare('INSERT INTO users(id,email,username,password,created_at) VALUES (?,?,?,?,0)').run(id, id+'@example.com', id, '-');
    add(id);
  }
  assert.equal((await request(owner)).status, 403);
  add(member.id);
  assert.equal((await request(member)).status, 403);
  assert.equal((await request(owner, 'ab')).status, 400);
  assert.equal((await request(owner)).body.pendingInvite, 'OURPLACE');
  assert.equal((await request(owner)).status, 409);
  assert.equal((await api('GET', path, owner)).body.group.pendingInvite, 'OURPLACE');
  assert.equal((await api('GET', path, owner)).body.group.inviteCode, group.inviteCode);
  assert.equal((await api('GET', queue, owner)).status, 403);
  const [first] = await pending();
  assert.equal(first.members, 100);
  assert.equal((await review(owner, first.id, true)).status, 403);
  db.prepare('DELETE FROM members WHERE group_id = ? AND user_id = ?').run(group.id, member.id);
  assert.equal((await review(admin, first.id, true)).status, 403);
  assert.equal((await review(admin, first.id, false)).status, 200);
  add(member.id);
  assert.equal((await request(owner)).status, 200);
  assert.equal((await review(admin, first.id, true)).status, 404);
  const [second] = await pending();
  assert.equal((await review(admin, second.id, true)).body.inviteCode, 'OURPLACE');
  assert.deepEqual(await pending(), []);
  for (const code of ['OURPLACE', group.inviteCode]) {
    assert.equal((await api('GET', '/api/invites/' + code, member)).body.invite.groupId, group.id);
  }

  // A pending request doesn't reserve a code. Approval must check availability again.
  assert.equal((await request(owner, 'later')).status, 200);
  const [third] = await pending();
  const other = (await api('POST', '/api/groups', { token: admin.token, body: { name: 'Another' } })).body.group;
  assert.equal((await api('POST', '/api/groups/' + other.id + '/invite', { token: admin.token, body: { code: 'later' } })).status, 200);
  assert.equal((await review(admin, third.id, true)).status, 409);
  assert.equal((await api('GET', path, owner)).body.group.inviteCode, 'OURPLACE');
  assert.equal((await review(admin, third.id, false)).status, 200);
});
