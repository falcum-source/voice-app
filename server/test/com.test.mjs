import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function fixture(t, testSite = true) {
  const db = openDatabase(':memory:');
  const removed = [];
  const voice = { ...liveKit({ url: 'ws://localhost:7880', apiKey: 'devkey', apiSecret: 'secret' }),
    occupants: async names => new Map(names.map(n => [n, []])),
    removeAll: async id => { removed.push(id); }, removeParticipant: async () => {}, status: async () => 'ok' };
  const options = { db, liveKit: voice, attemptsPerMinute: 1000, accountsFrom: testSite ? 'https://example.test' : null,
    comOwnerTagHash: createHash('sha256').update('host#5678').digest('hex') };
  let server;
  async function start() {
    server?.close();
    server = createApp(options).listen(0);
    await new Promise(resolve => server.once('listening', resolve));
  }
  await start();
  t.after(() => { server.close(); db.close(); });
  async function api(user, path, body, status = 200, method = body ? 'POST' : 'GET') {
    const res = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', ...(user && { authorization: 'Bearer ' + user.token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    const data = await res.json();
    assert.equal(res.status, status, path + ' ' + (data.error ?? ''));
    return data;
  }
  const signup = name => api(null, 'signup', { username: name, email: name + '@example.test', password: 'pass-the-test' });
  const owner = await signup('Host');
  db.prepare('UPDATE users SET username=? WHERE id=?').run('Host#5678', owner.user.id);
  const groups = (await api(owner, 'groups')).groups;
  if (!testSite) return { db, groups, api, owner };
  assert.equal(groups.length, 1);
  assert.equal(groups[0].name, 'COM');
  assert.equal(groups[0].isOwner, true);
  const path = 'groups/' + groups[0].id;
  const { group } = await api(owner, path);
  const invite = user => api(user, 'groups/join', { code: group.inviteCode });
  const players = [owner];
  async function fill(n) {
    for (let i = players.length; i < n; i++) {
      const u = await signup('player' + i);
      await invite(u);
      players.push(u);
    }
    return players;
  }
  const com = (u, body, status) => api(u, path + '/com', body, status);
  return { db, path, owner, group, api, signup, invite, com, start, fill, removed };
}

test('COM is test-only, provisioned once for the exact tag and available only by membership', async t => {
  const live = await fixture(t, false);
  assert.deepEqual(live.groups, []);
  assert.equal(live.db.prepare("SELECT name FROM sqlite_master WHERE name='com_setup'").get(), undefined);
  const { db, path, owner, group, api, signup, invite, com, start } = await fixture(t);
  assert.equal((await api(null, 'health')).comReady, true);
  assert.deepEqual(group.channels.map(c => c.kind), ['com', 'text']);
  assert.equal(group.members.length, 1);
  const guest = await signup('visitor');
  await com(guest, undefined, 404);
  await com(guest, { action: 'join', size: 2 }, 404);
  const other = (await api(guest, 'groups', { name: 'COM' })).group;
  await api(guest, 'groups/' + other.id + '/com', null, 404);
  await api(guest, 'groups/' + other.id + '/channels', { name: 'copy', kind: 'com' }, 400);
  await api(owner, 'channels/' + group.channels[0].id, null, 403, 'DELETE');
  await invite(guest);
  await com(guest, { action: 'join', size: 3 }, 400);
  assert.equal((await com(guest, { action: 'join', size: 5 })).queued, 5);
  await com(guest, { action: 'join', size: 2 }, 409);
  assert.equal((await com(guest, { action: 'leave' })).queued, null);
  await com(guest, { action: 'join', size: 1 });
  db.exec('UPDATE com_players SET seen=0');
  assert.equal((await com(guest, { action: 'pulse' })).queued, null);
  await start();
  assert.equal((await api(owner, 'groups')).groups.length, 1);
  await api(owner, path, null, 200, 'DELETE');
  assert.equal((await api(owner, 'groups')).groups.length, 0);
});

for (const size of [1, 2, 5]) test(`${size}v${size} has two private voice rooms, one host and two independent result votes`, async t => {
  const { group, owner, api, com, path, fill, removed, start } = await fixture(t);
  const people = await fill(size * 2 + 1);
  const outsider = people.at(-1);
  for (const u of people.slice(0, -1)) await com(u, { action: 'join', size });
  if (size === 2) await start();
  const games = await Promise.all(people.slice(0, -1).map(async u => ({ u, ...((await com(u)).match) })));
  const a = games.find(g => g.team === 'A' && g.captain), b = games.find(g => g.team === 'B' && g.captain);
  assert.equal(games.filter(g => g.captain).length, 2);
  assert.equal(games.filter(g => g.room.id === a.room.id).length, size);
  assert.equal(games.filter(g => g.room.id === b.room.id).length, size);
  assert.equal(a.players.length, 2 * size);
  assert.equal((await api(outsider, path)).group.rooms.length, 1);
  for (const { u, room } of games) {
    assert.equal((await api(u, path)).group.rooms.length, 2);
    const pass = await api(u, 'rooms/' + room.id + '/token', {});
    assert.equal(JSON.parse(Buffer.from(pass.token.split('.')[1], 'base64url')).video.room, 'room_' + room.id);
    await api(u, 'rooms/' + (room.id === a.room.id ? b : a).room.id + '/token', {}, 404);
  }
  await api(outsider, 'rooms/' + a.room.id + '/token', {}, 404);
  await api(owner, path + '/members/' + outsider.user.id + '/move', { roomId: games[0].room.id }, 404);
  await api(owner, 'rooms/' + games[0].room.id, null, 403, 'DELETE');
  await com(owner, { action: 'join', size }, 409);
  const lobby = { action: 'lobby', matchId: a.id, lobby: 'Round One', password: '12345' };
  await com(b.u, lobby, 403);
  await com(a.u, lobby);
  assert.equal((await com(b.u)).match.password, '12345');
  assert.equal((await com(outsider)).match, undefined);
  const result = { action: 'vote', matchId: a.id, vote: 'A' };
  await com(outsider, result, 409);
  if (size > 1) await com(games.find(p => !p.captain).u, result, 403);
  await com(a.u, result);
  await com(a.u, result);
  assert.ok((await com(b.u, { ...result, vote: 'B' })).match);
  const before = await api(b.u, 'users/' + a.u.user.id);
  assert.ok(before.comRanks.every(r => r.title === 'Unranked'));
  assert.equal((await com(b.u, result)).match, undefined);
  await com(b.u, result, 409);
  assert.equal(removed.length, 2);
  assert.equal((await api(owner, path)).group.rooms.length, 1);
  await api(a.u, 'rooms/' + a.room.id + '/token', {}, 404);
  for (const { u, team } of games) {
    const { comRanks } = await api(outsider, 'users/' + u.user.id);
    assert.deepEqual(comRanks.map(q => q.size), [5, 2, 1]);
    const r = comRanks.find(q => q.size === size);
    assert.equal(r.wins + r.losses, 1);
    assert.equal(r.rating, team === 'A' ? 1016 : 984);
    assert.ok(comRanks.filter(q => q.size !== size).every(r => r.title === 'Unranked'));
  }
  await api(outsider, path + '/leave', {});
  assert.equal((await api(outsider, 'users/' + outsider.user.id)).comRanks, undefined);
  assert.equal(group.rooms.length, 1);
});

test('cancellation, stale actions, leavers and timeouts cannot score or leave rooms behind', async t => {
  const { db, api, path, com, fill, removed } = await fixture(t);
  const [a, b] = await fill(2);
  const join = async () => {
    await com(a, { action: 'join', size: 1 });
    return (await com(b, { action: 'join', size: 1 })).match.id;
  };
  const cancel = { action: 'cancel', matchId: await join() };
  await com(a, cancel);
  await join();
  await com(a, cancel, 409);
  db.exec('UPDATE com_matches SET created=0');
  assert.equal((await com(a)).match, undefined);
  await join();
  await api(b, path + '/leave', {});
  assert.equal((await com(a)).match, undefined);
  assert.equal(removed.length, 6);
  assert.equal(db.prepare('SELECT count(*) n FROM com_ratings').get().n, 0);
});

test('Elo selects nearby opponents first, widens on pulse and always stops by five minutes', async t => {
  const { db, com, fill } = await fixture(t);
  const [a, b, c] = await fill(3);
  const join = { action: 'join', size: 1 };
  db.prepare('INSERT INTO com_ratings VALUES (?,1,1350,20,1)').run(a.user.id);
  assert.equal((await com(a, join)).range, 100);
  const two = await com(b, join);
  assert.equal(two.queued, 1);
  assert.equal(two.queues[2].waiting, 2);
  assert.ok(two.secondsLeft <= 300 && two.secondsLeft > 290);
  const game = (await com(c, join)).match;
  assert.ok(game.players.some(p => p.id === b.user.id));
  assert.equal((await com(a)).queues[2].waiting, 1);
  await com(c, { action: 'cancel', matchId: game.id });
  await com(b, join);
  db.exec('UPDATE com_players SET started=started-95000');
  const wider = (await com(a, { action: 'pulse' })).match;
  assert.ok(wider);
  const host = wider.team === 'A' ? a : b;
  await com(host, { action: 'lobby', matchId: wider.id, lobby: 'Duel' });
  const result = { action: 'vote', matchId: wider.id, vote: wider.team === 'A' ? 'B' : 'A' };
  await com(a, result);
  const upset = await com(b, result);
  assert.ok(upset.queues[2].rating > 1016, 'an upset earns more Elo than an even win');
  await com(a, join);
  db.exec('UPDATE com_players SET started=started-301000');
  assert.equal((await com(a, { action: 'pulse' })).queued, null);
});

test('accepting party invites, party size, shared search, team placement, decline and disband', async t => {
  const { com, fill, db, signup } = await fixture(t);
  const [a, b, c, d] = await fill(4);
  const invite = { action: 'invite', other: b.user.id };
  const accept = { action: 'accept', other: a.user.id };
  await com(a, { ...invite, other: (await signup('outside')).user.id }, 409);
  await com(b, accept, 409);
  assert.equal((await com(a, invite)).pending[0].id, b.user.id);
  assert.equal((await com(b)).invites[0].id, a.user.id);
  await com(b, { ...accept, action: 'decline' });
  await com(b, accept, 409);
  await com(a, invite);
  assert.deepEqual((await com(b, accept)).party.map(u => u.id), [a.user.id, b.user.id]);
  const join = { action: 'join', size: 2 };
  await com(b, join, 403);
  await com(a, { ...join, size: 1 }, 400);
  const search = await com(a, join);
  assert.equal(search.queues[1].waiting, 2);
  assert.equal((await com(b)).queued, 2);
  await com(b, { action: 'depart' }, 409);
  await com(b, { action: 'leave' });
  assert.equal((await com(a)).queued, null);
  await com(a, join);
  await com(c, join);
  const game = (await com(d, join)).match;
  assert.equal((await com(a)).match.room.id, (await com(b)).match.room.id);
  assert.notEqual(game.room.id, (await com(a)).match.room.id);
  await com(b, { action: 'cancel', matchId: game.id });
  assert.equal((await com(a)).party.length, 2);
  await com(b, { action: 'depart' });
  assert.deepEqual((await com(a)).party, []);
  await com(a, invite);
  db.exec('UPDATE com_invites SET sent=0');
  await com(b, accept, 409);
});

test('5v5 fills around intact parties and balances total Elo, including after widening', async () => {
  const { matchTeams, spread } = await import('../com-queue.mjs');
  const party = (leader, values) => values.map(rating => ({ leader, rating, started: 0 }));
  const rows = [
    ...party('a', [1250, 1300, 1350]), ...party('b', [1000, 900, 1100]),
    ...party('c', [1000, 1050]), ...party('d', [1400, 1400]),
  ];
  assert.equal(matchTeams(rows, 5, 0), null);
  const teams = matchTeams(rows, 5, 180_000);
  assert.equal(spread(180_000), Infinity);
  assert.ok(teams.every(side => side.length === 5));
  const sums = teams.map(side => side.reduce((n, p) => n + p.rating, 0));
  assert.equal(Math.abs(sums[0] - sums[1]), 150);
  for (const id of ['a','b','c','d']) assert.equal(teams.filter(side => side.some(p => p.leader === id)).length, 1);
  assert.equal(matchTeams([...rows.slice(0, 6), ...party('e', [1000, 1000, 1000, 1000])], 5, 240_000), null);
});
