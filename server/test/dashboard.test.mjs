// A server's dashboard: joins (and how), leaves, kicks, bans and mutes in its member log, the member count over time,
// messages and who wrote them, and voice time (from the once-a-minute look at voice). Only for the server owner and admins.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createDashboard } from '../dashboard.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('dashboard: member log, counts, messages and who may see it', async () => {
  const [ana, ben, cy, dee, eve] = [await person('dbana'), await person('dbben'), await person('dbcy'), await person('dbdee'), await person('dbeve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Dash' } })).body.group;
  for (const who of [ben, cy, dee, eve]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channel = group.channels?.[0]?.id ?? (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  for (const [who, text] of [[ben, 'hi'], [ben, 'again'], [cy, 'hey']]) {
    assert.equal((await api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } })).status, 200);
  }

  await api('POST', `/api/groups/${group.id}/leave`, { token: dee.token });
  await api('DELETE', `/api/groups/${group.id}/members/${eve.id}`, { token: ana.token });
  await api('POST', `/api/groups/${group.id}/members/${cy.id}/mute`, { token: ana.token, body: { minutes: 10 } });
  await api('DELETE', `/api/groups/${group.id}/members/${cy.id}/mute`, { token: ana.token });

  const dash = (who, query = '') => api('GET', `/api/groups/${group.id}/dashboard${query}`, { token: who.token });
  async function checkAccess(who, status) {
    for (const suffix of ['', '/log']) assert.equal((await dash(who, suffix)).status, status);
  }
  await checkAccess(ana, 200);
  await checkAccess(eve, 404);
  await checkAccess(ben, 403);
  const role = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token,
    body: { name: 'Manager', color: 1, permissions: ['manage_server', 'view_dashboard'] } })).body.group.roles.at(-1);
  assert.deepEqual(role.permissions, ['manage_server']);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [role.id] } });
  await checkAccess(ben, 403);
  const setRole = db.prepare('UPDATE roles SET permissions = ? WHERE id = ?');
  setRole.run('view_dashboard', role.id); // A role saved by an earlier test build.
  await checkAccess(ben, 403);
  setRole.run('admin', role.id);
  await checkAccess(ben, 200);

  const { dashboard: d } = (await dash(ana, '?range=7d&tz=60')).body;
  assert.equal(d.range, '7d');
  assert.equal(d.points.length, 7);
  assert.equal(d.now.members, 3);
  assert.equal(d.summary.now.joins, 5); // ana made it, four joined
  assert.equal(d.summary.now.leaves, 2); // dee left, eve was kicked
  assert.equal(d.summary.now.net, 3);
  assert.equal(d.summary.now.kicks, 1);
  assert.equal(d.summary.now.mutes, 1);
  assert.equal(d.summary.now.unmutes, 1);
  assert.equal(d.summary.now.messages, 3);
  assert.equal(d.summary.now.chatters, 2);
  assert.equal(d.summary.now.newAccounts, 5); // all made just now
  assert.deepEqual(d.retention, { joined: 5, stayed: 3 });
  assert.equal(d.points.at(-1).members, 3);
  assert.equal(d.points.at(-1).joins, 5);
  assert.equal(d.points.at(-1).messages, 3);
  assert.equal(d.points[0].members, 0);
  assert.deepEqual(d.topChatters.map(p => [p.name, p.messages]), [['dbben', 2], ['dbcy', 1]]);
  assert.equal(d.channels[0].messages, 3);
  assert.equal(d.busiestHours.messages.reduce((a, b) => a + b, 0), 3);
  assert.equal(d.busiestDays.reduce((a, b) => a + b, 0), 3);
  assert.deepEqual(d.joinSources.map(s => s.via).sort(), ['created', `invite:${group.inviteCode}`]);
  assert.equal(d.joinSources.find(s => s.via.startsWith('invite:')).joins, 4);
  assert.equal((await dash(ana, '?range=24h')).body.dashboard.points.length, 24);
  assert.equal((await dash(ana, '?range=365d')).body.dashboard.points.length, 52);
  assert.equal((await dash(ana, '?range=nonsense')).body.dashboard.range, '7d');

  // The member log: newest first, filtered, with who did it, searchable, in pages.
  const log = async (query = '') => (await api('GET', `/api/groups/${group.id}/dashboard/log${query}`, { token: ben.token })).body;
  const all = await log();
  assert.deepEqual(all.events.map(e => e.kind), ['unmute', 'mute', 'kick', 'leave', 'join', 'join', 'join', 'join', 'join']);
  const kick = all.events.find(e => e.kind === 'kick');
  assert.equal(kick.user.name, 'dbeve');
  assert.equal(kick.user.member, false);
  assert.equal(kick.by.name, 'dbana');
  assert.equal(kick.left, true);
  assert.equal(all.events.find(e => e.kind === 'mute').detail, '10 minutes');
  assert.equal(all.events.at(-1).via, 'created');
  assert.deepEqual((await log('?filter=leaves')).events.map(e => e.kind), ['kick', 'leave']);
  assert.deepEqual((await log('?filter=moderation')).events.map(e => e.kind), ['unmute', 'mute', 'kick']);
  assert.deepEqual((await log('?filter=joins&search=dbdee')).events.map(e => e.user.name), ['dbdee']);
  const first = await api('GET', `/api/groups/${group.id}/dashboard/log?filter=joins`, { token: ana.token });
  assert.equal(first.body.events.length, 5);
  assert.equal(first.body.next, undefined);

  // Banning: in the log and counted as leaving; unbanning too.
  await api('DELETE', `/api/groups/${group.id}/members/${cy.id}?ban=1`, { token: ana.token });
  await api('DELETE', `/api/groups/${group.id}/bans/${cy.id}`, { token: ana.token });
  assert.deepEqual((await log('?filter=moderation')).events.slice(0, 2).map(e => e.kind), ['unban', 'ban']);
  const later = (await dash(ana, '?range=30d')).body.dashboard;
  assert.equal(later.summary.now.bans, 1);
  assert.equal(later.summary.now.leaves, 3);
  assert.equal(later.now.members, 2);
  setRole.run('manage_server', role.id);
  await checkAccess(ben, 403); // A cached overview must still check access after demotion.
});

test('dashboard: someone whose account is deleted has left', async () => {
  const own = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, accountGraceMs: 0 }).listen(0);
  await new Promise(resolve => own.once('listening', resolve));
  const shared = base;
  base = `http://127.0.0.1:${own.address().port}`;
  try {
    const [ana, ben] = [await person('delana'), await person('delben')];
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Fewer' } })).body.group;
    await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
    const theirs = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'Goes with them' } })).body.group;
    assert.equal((await api('DELETE', '/api/me', { token: ben.token, body: { password: 'password123' } })).status, 200);
    assert.equal((await api('GET', `/api/groups/${theirs.id}`, { token: ana.token })).status, 404);
    const { dashboard: d } = (await api('GET', `/api/groups/${group.id}/dashboard?range=7d`, { token: ana.token })).body;
    assert.deepEqual([d.now.members, d.summary.now.joins, d.summary.now.leaves, d.summary.now.net], [1, 2, 1, 1]);
    const { events } = (await api('GET', `/api/groups/${group.id}/dashboard/log`, { token: ana.token })).body;
    assert.deepEqual(events.map(e => [e.kind, e.user.name]), [['leave', 'Deleted account'], ['join', 'Deleted account'], ['join', 'delana']]);
  } finally {
    base = shared;
    own.closeAllConnections();
    own.close();
  }
});

test('dashboard: voice time and the most at once, per room and person', () => {
  const vdb = openDatabase(':memory:');
  let t = Date.UTC(2026, 11, 10, 12, 30);
  vdb.prepare("INSERT INTO users (id, email, username, password, created_at) VALUES ('u1', 'a@x', 'one', '', 0), ('u2', 'b@x', 'two', '', 0)").run();
  vdb.prepare("INSERT INTO groups (id, name, owner_id, invite_code, created_at, kind) VALUES ('g', 'G', 'u1', 'abc', 0, 'server')").run();
  vdb.prepare("INSERT INTO members (group_id, user_id, joined_at) VALUES ('g', 'u1', 1000), ('g', 'u2', 2000)").run();
  vdb.prepare("INSERT INTO rooms (id, group_id, name, created_at) VALUES ('r', 'g', 'Lobby', 0)").run();
  const dashboard = createDashboard({ db: vdb, now: () => t });
  // Members from before it started are joins at their joined_at.
  const seeded = dashboard.log('g');
  assert.deepEqual(seeded.events.map(e => [e.user.id, e.via]), [['u2', 'before'], ['u1', 'before']]);
  for (let i = 0; i < 30; i++) {
    dashboard.voiceStep('g', 'r', ['u1', 'u2'], 60e3);
    dashboard.voicePeak('g', 2);
    t += 60e3;
  }
  const d = dashboard.overview('g', '24h');
  assert.equal(d.summary.now.voiceHours, 1);
  assert.equal(d.summary.now.voiceUsers, 2);
  assert.equal(d.summary.now.voicePeak, 2);
  assert.deepEqual(d.rooms, [{ id: 'r', name: 'Lobby', voiceHours: 1 }]);
  assert.deepEqual(d.topVoice.map(p => [p.name, p.voiceHours]), [['one', 0.5], ['two', 0.5]]);
  assert.equal(d.points.reduce((a, p) => a + p.voiceHours, 0), 1);
  assert.equal(d.points.filter(p => p.voicePeak === 2).length, 1); // all in the 12:00 hour
  assert.equal(d.points.at(-2).voiceUsers, 2);
  assert.equal(d.summary.now.joins, 0); // seeded joins are from long before
  assert.equal(d.now.members, 2);
  // The stretch before only has its own time.
  const stretch = s => [s.voiceHours, s.voiceUsers, s.voicePeak, s.messages, s.chatters];
  assert.deepEqual(stretch(d.summary.before), [0, 0, 0, 0, 0]);
  vdb.prepare("INSERT INTO channels (id, group_id, name, created_at) VALUES ('c', 'g', 'general', 0)").run();
  vdb.prepare("INSERT INTO messages (id, channel_id, user_id, text, created_at) VALUES ('m', 'c', 'u1', 'hi', ?)").run(t);
  t += 24 * 3600e3;
  const next = dashboard.overview('g', '24h').summary;
  assert.deepEqual(stretch(next.now), [0, 0, 0, 0, 0]);
  assert.deepEqual(stretch(next.before), [1, 2, 2, 1, 1]);
});
