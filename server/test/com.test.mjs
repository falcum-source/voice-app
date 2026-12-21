import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createCops } from '../cops.mjs';
import { readResult } from '../com-host.mjs';

// Scope each app’s background sweeps to its test and advance host polling without real delays.
beforeEach(t => t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: Date.now() }));

async function fixture(t, testSite = true, cops) {
  const db = openDatabase(':memory:');
  const removed = [];
  const voice = { ...liveKit({ url: 'ws://localhost:7880', apiKey: 'devkey', apiSecret: 'secret' }),
    occupants: async names => new Map(names.map(n => [n, []])),
    removeAll: async id => { removed.push(id); }, removeParticipant: async () => {}, status: async () => 'ok' };
  const options = { db, cops, liveKit: voice, attemptsPerMinute: 1000, accountsFrom: testSite ? 'https://example.test' : null,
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
  assert.deepEqual(group.channels.map(c => [c.kind, c.name]), [
    ['com', 'play'], ['com-ranks', 'rank-leaderboards'], ['com-history', 'history'],
    ...['global','eu','na','sa','tr','asia'].map(region => ['com-chat-' + region, region]),
  ]);
  assert.equal(group.members.length, 1);
  assert.ok(group.icon);
  const guest = await signup('visitor');
  await com(guest, undefined, 404);
  await com(guest, { action: 'join', size: 2 }, 404);
  const other = (await api(guest, 'groups', { name: 'COM' })).group;
  await api(guest, 'groups/' + other.id + '/com', null, 404);
  await api(guest, 'groups/' + other.id + '/channels', { name: 'copy', kind: 'com' }, 400);
  for (const ch of group.channels.slice(0, 3)) {
    await api(owner, 'channels/' + ch.id, null, 403, 'DELETE');
    await api(owner, 'channels/' + ch.id + '/messages', { text: 'test' }, 400);
    await api(guest, 'groups/' + other.id + '/channels', { name: 'copy', kind: ch.kind }, 400);
  }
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

for (const size of [1, 2, 5]) test(`${size}v${size} has match chat, team-only voice for squads and independent result votes`, async t => {
  const { group, owner, api, com, path, fill, removed, start } = await fixture(t);
  const people = await fill(size * 2 + 1);
  const outsider = people.at(-1);
  for (const u of people.slice(0, -1)) await com(u, { action: 'join', size });
  if (size === 2) await start();
  const games = await Promise.all(people.slice(0, -1).map(async u => ({ u, ...((await com(u)).match) })));
  const a = games.find(g => g.team === 'A' && g.captain), b = games.find(g => g.team === 'B' && g.captain);
  assert.equal(games.filter(g => g.captain).length, 2);
  const messages = 'channels/' + a.chatId + '/messages';
  assert.equal(a.chatId,b.chatId);
  await api(a.u, messages, { text: 'Ready?' });
  assert.equal((await api(b.u, messages)).messages[0].text,'Ready?');
  await api(outsider, messages, null, 404);
  await api(outsider, messages, {text:'No'}, 404);
  assert.ok(!(await api(outsider, path)).group.channels.some(c=>c.id===a.chatId));
  if (size === 1) {
    assert.ok(games.every(g=>g.room===null));
    assert.deepEqual((await api(owner, path)).group.rooms, []);
  } else {
    assert.equal(games.filter(g => g.room.id === a.room.id).length, size);
    assert.equal(games.filter(g => g.room.id === b.room.id).length, size);
    assert.equal(a.players.length, 2 * size);
    assert.equal((await api(outsider, path)).group.rooms.length, 0);
    for (const { u, room } of games) {
      assert.equal((await api(u, path)).group.rooms.length, 1);
      const pass = await api(u, 'rooms/' + room.id + '/token', {});
      assert.equal(JSON.parse(Buffer.from(pass.token.split('.')[1], 'base64url')).video.room, 'room_' + room.id);
      await api(u, 'rooms/' + (room.id === a.room.id ? b : a).room.id + '/token', {}, 404);
    }
    await api(outsider, 'rooms/' + a.room.id + '/token', {}, 404);
    await api(owner, path + '/members/' + outsider.user.id + '/move', { roomId: games[0].room.id }, 404);
    await api(owner, 'rooms/' + games[0].room.id, null, 403, 'DELETE');
  }
  await com(owner, { action: 'join', size }, 409);
  const lobby = { action: 'lobby', matchId: a.id, lobby: 'Round One', password: '12345' };
  await com(b.u, lobby, 403);
  await com(a.u, lobby);
  assert.equal((await com(b.u)).match.password, '12345');
  assert.equal((await com(outsider)).match, undefined);
  assert.equal((await com(outsider)).liveMatches, 1);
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
  assert.equal(removed.length, size===1 ? 0 : 2);
  await api(a.u,messages,null,404);
  assert.equal((await api(owner, path)).group.rooms.length, 0);
  if (size > 1) await api(a.u, 'rooms/' + a.room.id + '/token', {}, 404);
  for (const { u, team } of games) {
    const { comRanks } = await api(outsider, 'users/' + u.user.id);
    assert.deepEqual(comRanks.map(q => q.size), [5, 2, 1]);
    const r = comRanks.find(q => q.size === size);
    assert.equal(r.wins + r.losses, 1);
    assert.equal(r.rating, team === 'A' ? 1016 : 984);
    assert.ok(comRanks.filter(q => q.size !== size).every(r => r.title === 'Unranked'));
  }
  const ranks = path + '/com/ranks/' + size;
  const { leaders } = await api(outsider, ranks);
  assert.equal((await com(outsider)).liveMatches, 0);
  assert.deepEqual(leaders.map(p => p.rating), Array(size).fill(1016).concat(Array(size).fill(984)));
  assert.deepEqual(leaders.map(p => p.place), Array.from({ length: 2 * size }, (_, i) => i + 1));
  assert.deepEqual((await api(outsider, path + '/com/ranks/' + (size === 1 ? 2 : 1))).leaders, []);
  await api(outsider, path + '/com/ranks/3', null, 400);
  await api(outsider, path + '/leave', {});
  await api(outsider, ranks, null, 404);
  await api(outsider, path+'/com/history', null, 404);
  const recent = (await api(a.u, path+'/com/history')).history;
  assert.equal(recent.length, 1);
  assert.equal(recent[0].outcome, 'win');
  assert.equal(recent[0].delta, 16);
  assert.equal((await api(b.u, path+'/com/history')).history[0].delta, -16);
  assert.equal((await api(outsider, 'users/' + outsider.user.id)).comRanks, undefined);
  assert.equal(group.rooms.length, 0);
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
  assert.equal(removed.length, 0);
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

test('COM upgrades the existing pilot once without replacing its channel, membership or ratings', async t => {
  const { db, api, owner, group, start, path } = await fixture(t);
  const play = group.channels.find(c => c.kind === 'com');
  const global = group.channels.find(c => c.kind === 'com-chat-global');
  await api(owner, 'channels/' + global.id + '/messages', { text: 'keep this conversation' });
  db.exec(`DELETE FROM channels WHERE kind LIKE 'com-chat-%' AND kind!='com-chat-global';
    UPDATE channels SET kind=NULL,name='general' WHERE kind='com-chat-global';
    UPDATE channels SET kind='com-party',name='party-finder',position=0 WHERE kind='com-history';
    UPDATE channels SET position=1 WHERE kind='com'; UPDATE channels SET position=2 WHERE kind='com-ranks'`);
  db.prepare("INSERT INTO categories(id,group_id,name,position,created_at) VALUES ('voice',?,'Voice',1,0)").run(group.id);
  db.prepare("INSERT INTO rooms(id,group_id,name,category_id,created_at) VALUES ('old',?,'Lobby','voice',0)").run(group.id);
  db.prepare("INSERT INTO rooms(id,group_id,name,created_at) VALUES ('custom',?,'Custom room',0)").run(group.id);
  db.prepare('INSERT INTO com_ratings VALUES (?,5,1200,12,4)').run(owner.user.id);
  for (let i = 0; i < 2; i++) {
    await start();
    const upgraded = (await api(owner, path)).group;
    assert.deepEqual(upgraded.channels.map(c => c.name), ['play','rank-leaderboards','history','global','eu','na','sa','tr','asia']);
    assert.equal(upgraded.channels[0].id, play.id);
    assert.deepEqual(upgraded.rooms.map(r => r.name), ['Custom room']);
    assert.equal(upgraded.channels[3].id, global.id);
    assert.equal((await api(owner, 'channels/' + global.id + '/messages')).messages[0].text, 'keep this conversation');
    assert.equal((await api(owner, path + '/com/ranks/5')).leaders[0].rating, 1200);
  }
});

test('COM rankings respect channel access and exclude former members', async t => {
  const { db, api, fill, path } = await fixture(t);
  const [a, b] = await fill(2);
  const ranks = path + '/com/ranks/2';
  db.prepare('INSERT INTO com_ratings VALUES (?,2,1210,15,4)').run(b.user.id);
  db.exec("UPDATE channels SET view_roles='restricted' WHERE kind='com-ranks'");
  await api(b, ranks, null, 404);
  assert.equal((await api(a, ranks)).leaders[0].id, b.user.id);
  await api(b, path + '/leave', {});
  assert.deepEqual((await api(a, ranks)).leaders, []);
});

test('auto-host creates one private room, checks IDs, scores once without votes and closes it', async t => {
  const calls = [];
  let final = null;
  const host = { id: 42, room: { code: 'ABCD', has_password: true }, results: [], status: 'active' };
  const key = 'cops_' + 'a'.repeat(48);
  const cops = createCops({ apiKey: key, fetchImpl: async (url, opts) => {
    assert.equal(opts.headers.authorization, 'Bearer ' + key);
    const path = url.split('/api/public/v2/')[1];
    calls.push(path);
    if (path.startsWith('profile?usernames=')) {
      const name = path.split('=')[1];
      return Response.json([{ basic_info: { user_id: name === 'First' ? 101 : 202, name } }]);
    }
    if (path === 'status/servers') return Response.json({ 8: { name: 'EU', status: 'online' } });
    if (path === 'autohost/create') {
      const body = JSON.parse(opts.body);
      assert.equal(body.server_id, 8);
      assert.equal(body.game_mode_id, 18850);
      assert.match(body.password, /^\d{6}$/);
      return Response.json({ autohost: { id: 42, status: 'pending', room: { has_password: false } } });
    }
    if (path === 'autohost/poll?ids=42') {
      return Response.json({ autohosts: [{ ...host, scores: [3, 5], match_started_at: 10, results: final ? [final] : [] }] });
    }
    assert.equal(path, 'autohost/control');
    assert.deepEqual(JSON.parse(opts.body), { id: 42, command: 'close' });
    return Response.json({ autohost: host });
  } });
  const { api, fill, com, path } = await fixture(t, true, cops);
  const [a, b, spectator] = await fill(3);
  assert.equal((await api(null, 'health')).comHosting, true);
  const identify = (user, name, status) => api(user, path + '/com/player', { name }, status);
  const join = { action: 'join', size: 1 };
  await com(a, join, 409);
  await identify(a, 'First');
  await identify(b, 'First');
  await com(a, join);
  await identify(a, 'Second', 409);
  await com(b, join, 409);
  await identify(b, 'Second');
  const { match } = await com(b, join);
  assert.equal(match.autoHost, true);
  const active = (await com(a)).match;
  assert.equal(active.lobby, 'ABCD');
  assert.match(active.password, /^\d{6}$/);
  assert.deepEqual(active.scores, [3, 5]);
  assert.equal((await com(spectator)).match, undefined);
  await com(a, { action: 'vote', matchId: match.id, vote: 'A' }, 409);
  await com(b, { action: 'lobby', matchId: match.id, lobby: 'other' }, 409);
  final = { ended_at: 100, winning_team: 2, scores: [7, 13],
    players: [{ user_id: 202, team: 1, kills: 7 }, { user_id: 101, team: 2, kills: 13, deaths: 7, assists: 0, damage_dealt: 1200 }] };
  // No client has to keep pulsing for the worker to finish.
  t.mock.timers.tick(5000);
  await new Promise(resolve => setImmediate(resolve));
  t.mock.timers.tick(5000);
  await new Promise(resolve => setImmediate(resolve));
  const result = await com(a);
  assert.equal(result.match, undefined);
  assert.deepEqual(result.result, { outcome: 'win', size: 1, kills: 13, deaths: 7, assists: 0, damage: 1200, scores: [7, 13] });
  assert.equal(result.queues[2].rating, 1016);
  assert.equal((await com(b)).result.outcome, 'loss');
  assert.equal((await com(spectator)).result, null);
  assert.equal(calls.filter(p => p === 'autohost/create').length, 1);
  assert.equal(calls.filter(p => p === 'autohost/control').length, 1);
  assert.equal((await com(a, join)).result, null);
  const history = (await api(a, path + '/com/history')).history;
  assert.deepEqual(history, [{...result.result, ended: history[0].ended, rating: 1016, delta: 16}]);
  assert.ok(history[0].ended > 0);
  assert.deepEqual((await api(spectator, path + '/com/history')).history, []);
});

test('incomplete, duplicate, foreign or mixed rosters and missing winners never earn Elo', () => {
  const roster = [1, 2, 3, 4].map(game_id => ({ game_id, team: game_id <= 2 ? 'A' : 'B' }));
  const result = { winning_team: 0, ended_at: 20,
    players: roster.map(p => ({ user_id: p.game_id, team: p.team === 'A' ? 1 : 0 })) };
  assert.equal(readResult(result, roster).winner, 'B');
  for (const patch of [{ winning_team: null }, { ended_at: null }, { players: result.players.slice(1) },
    { players: result.players.map((p, i) => i ? p : { ...p, team: 0 }) },
    { players: result.players.map((p, i) => i ? p : { ...p, user_id: 2 }) },
    { players: result.players.map((p, i) => i ? p : { ...p, user_id: 8 }) }]) {
    assert.equal(readResult({ ...result, ...patch }, roster), null);
  }
});

test('a refused auto-host releases both teams without rating them or invoking a captain', async t => {
  const cops = createCops({ apiKey: 'cops_' + 'b'.repeat(48), fetchImpl: async url => {
    if (url.includes('profile?')) return Response.json([{ basic_info: { user_id: 1 + Number(url.endsWith('B')), name: url.at(-1) } }]);
    if (url.endsWith('servers')) return Response.json({ 8: { status: 'online' } });
    return new Response(null, { status: 403 });
  } });
  const { api, fill, path, com, start } = await fixture(t, true, cops);
  const [a, b] = await fill(2);
  for (const [user, name] of [[a, 'A'], [b, 'B']]) {
    await api(user, path + '/com/player', { name });
    await com(user, { action: 'join', size: 1 });
  }
  for (const u of [a, b]) {
    const status = await com(u);
    assert.equal(status.match, undefined);
    assert.equal(status.result.outcome, 'failed');
    assert.equal(status.queues[2].rating, 1000);
  }
  const first = (await com(a)).roomNotice;
  assert.ok(first.id && first.ended);
  assert.equal(first.size, 1);
  assert.equal(first.seen, 0);
  const read = { action: 'readRoomNotice', matchId: first.id };
  assert.equal((await com(a, read)).roomNotice.seen, 1);
  assert.equal((await com(b)).roomNotice.seen, 0);
  await start();
  assert.equal((await com(a)).roomNotice.seen, 1);
  assert.equal((await com(a, { action: 'join', size: 1 })).roomNotice.seen, 1);
  await com(b, { action: 'join', size: 1 });
  const second = (await com(a, read)).roomNotice;
  assert.notEqual(second.id, first.id);
  assert.equal(second.seen, 0);
});

test('a legacy COM room failure moves into the private inbox once, without inventing a date', async t => {
  const { db, owner, com, fill, start } = await fixture(t);
  const [, other] = await fill(2);
  db.prepare('INSERT INTO com_results VALUES (?, ?)').run(owner.user.id, JSON.stringify({ size: 2, outcome: 'failed' }));
  await start();
  assert.deepEqual((await com(owner)).roomNotice, { id: 'legacy', size: 2, ended: null, seen: 0 });
  assert.equal((await com(other)).roomNotice, undefined);
  await com(owner, { action: 'readRoomNotice', matchId: 'legacy' });
  await start();
  assert.equal((await com(owner)).roomNotice.seen, 1);
});

test('COM global and regional conversations are separate, persistent, members only and moderated', async t => {
  const { group, owner, api, signup, fill, start, db, path } = await fixture(t);
  const [, member] = await fill(2);
  const stranger = await signup('stranger');
  const rooms = group.channels.filter(c => c.kind.startsWith('com-chat-'));
  assert.equal(rooms.length, 6);
  for (const room of rooms) {
    const url = 'channels/' + room.id + '/messages';
    await api(stranger, url, null, 404);
    await api(stranger, url, { text: 'hi' }, 404);
    await api(owner, url, { text: 'message in ' + room.name });
    await api(owner, 'channels/' + room.id, null, 403, 'DELETE');
  }
  await start();
  for (const room of rooms) {
    const messages = (await api(member, 'channels/' + room.id + '/messages')).messages;
    assert.deepEqual(messages.map(m => m.text), ['message in ' + room.name]);
  }
  db.exec("UPDATE channels SET send_roles='restricted' WHERE kind='com-chat-eu'");
  await api(member, 'channels/' + rooms[1].id + '/messages', { text: 'restricted' }, 403);
  db.exec("UPDATE channels SET view_roles='restricted' WHERE kind='com-history'");
  await api(member, path + '/com/history', null, 404);
});

test('a COM invitation can be accepted in Notifications after the ten-second toast', async t => {
  const { com, fill } = await fixture(t);
  const [a, b] = await fill(2);
  const invite = {action:'invite',other:b.user.id};
  await com(a,invite);
  const first=(await com(b)).invites[0];
  assert.equal(first.remainingMs,120_000);
  t.mock.timers.tick(11_000);
  const later=(await com(b)).invites[0];
  assert.equal(later.sent,first.sent);
  assert.equal(later.remainingMs,109_000);
  assert.equal((await com(b,{action:'accept',other:a.user.id})).party.length,2);
  await com(a,{action:'depart'});
  await com(a,invite);
  assert.ok((await com(b)).invites[0].sent>later.sent);
  t.mock.timers.tick(120_000);
  assert.deepEqual((await com(b)).invites,[]);
  await com(b,{action:'accept',other:a.user.id},409);
});

async function hostedGame(t) {
  let seq = 0;
  const host = { status: 'active', players: [{ user_id: 1 }], room: { code: 'JOIN', has_password: true } };
  const closed = [];
  const cops = {
    routes() {},
    lookUp: async name => ({ name, id: name === 'First' ? 1 : 2 }),
    hosting: {
      createRoom: async details => {
        assert.equal(details.game_mode_id, 18850);
        host.id = ++seq;
        return host;
      },
      poll: async () => [host],
      close: async id => { closed.push(id); },
    },
  };
  const f = await fixture(t, true, cops);
  const [a, b] = await f.fill(2);
  await f.api(a, f.path + '/com/player', { name: 'First' });
  await f.api(b, f.path + '/com/player', { name: 'Second' });
  const join = async () => {
    await f.com(a, { action: 'join', size: 1 });
    await f.com(b, { action: 'join', size: 1 });
  };
  await join();
  const advance = async seconds => {
    for (let n = 0; n < seconds; n += 5) {
      t.mock.timers.tick(5000);
      await new Promise(resolve => setImmediate(resolve));
    }
  };
  return { ...f, host, a, b, advance, join, closed };
}

test('COM shows live attendance, closes after five minutes and escalates only confirmed no-shows', async t => {
  const { host, a, b, advance, com, join, closed, api, path } = await hostedGame(t);
  const { match } = await com(a);
  assert.equal(match.joinSeconds, 300);
  assert.equal(match.players.find(p => p.id === a.user.id).joined, true);
  assert.equal(match.players.find(p => p.id === b.user.id).joined, false);
  await advance(295);
  assert.equal((await com(b)).match.joinSeconds, 5);
  await advance(5);
  assert.deepEqual(closed, [1]);
  const ok = await com(a), missed = await com(b);
  assert.equal(ok.result.outcome, 'void');
  assert.equal(ok.cooldown, 0);
  assert.equal(ok.queues[2].rating, 1000);
  assert.equal(missed.result.outcome, 'missed');
  assert.equal(missed.cooldown, 300);
  assert.equal(missed.queues[2].rating, 900);
  assert.equal(missed.queues[2].losses, 0);
  assert.equal(missed.queues[1].rating, 1000);
  await com(b, { action: 'join', size: 2 }, 409);
  await com(a, { action: 'invite', other: b.user.id });
  await com(b, { action: 'accept', other: a.user.id });
  await com(a, { action: 'join', size: 2 }, 409);
  await com(a, { action: 'depart' });
  await advance(300);
  await join();
  host.match_started_at = 1; // Starting early does not excuse a never-seen player.
  await advance(300);
  assert.equal((await com(b)).cooldown, 900);
  assert.equal((await com(b)).queues[2].rating, 800);
  const history = (await api(b, path + '/com/history')).history;
  assert.deepEqual(history.map(r => [r.outcome, r.delta]), [['missed', -100], ['missed', -100]]);
  assert.deepEqual(closed, [1, 2]);
});

test('COM recognises players who arrived before the deadline even after disconnecting', async t => {
  const { host, a, b, advance, com } = await hostedGame(t);
  await advance(290);
  host.players.push({ user_id: 2 });
  await advance(5);
  assert.equal((await com(a)).match.joinSeconds, null);
  host.players = [{ user_id: 1 }];
  await advance(15);
  assert.equal((await com(b)).match.players.find(p => p.id === b.user.id).joined, false);
});

test('uncertain host attendance voids the game without penalising either player', async t => {
  const { host, a, b, advance, com } = await hostedGame(t);
  host.player_count = 2;
  await advance(295);
  assert.equal((await com(a)).match.players[1].joined, null);
  host.player_count = 1;
  await advance(5);
  for (const p of [a, b]) {
    const status = await com(p);
    assert.equal(status.result.outcome, 'void');
    assert.equal(status.cooldown, 0);
    assert.equal(status.queues[2].rating, 1000);
  }
});

test('2v2 releases both teams and penalises only the absent player, even after a restart', async t => {
  const host = { id: 22, status: 'active', players: [1, 2, 3].map(user_id => ({ user_id })),
    player_count: 3, room: { code: 'COM2', has_password: true } };
  const cops = {
    routes() {},
    lookUp: async name => ({ name, id: Number(name.slice(-1)) }),
    hosting: {
      createRoom: async details => {
        assert.notEqual(details.game_mode_id, 18850);
        return host;
      },
      poll: async () => [host],
      close: async () => {},
    },
  };
  const { owner, com, api, fill, start, path } = await fixture(t, true, cops);
  const squad = (await fill(5)).slice(1);
  for (const [i, p] of squad.entries()) {
    await api(p, path + '/com/player', { name: 'player' + (i + 1) });
    await com(p, { action: 'join', size: 2 });
  }
  const game = (await com(squad[0])).match;
  const chat = 'channels/' + game.chatId + '/messages';
  await api(owner, chat, null, 404);
  await api(squad[1], chat, { text: 'Ready' });
  for (let i = 0; i < 60; i++) {
    if (i === 30) {
      await start();
      assert.equal((await com(squad[0])).match.joinSeconds, 150);
      assert.equal((await api(squad[3], chat)).messages[0].text, 'Ready');
    }
    t.mock.timers.tick(5000);
    await new Promise(resolve => setImmediate(resolve));
  }
  await api(squad[0], chat, null, 404);
  for (const [i, p] of squad.entries()) {
    const status = await com(p);
    assert.equal(status.match, undefined);
    assert.equal(status.result.outcome, i === 3 ? 'missed' : 'void');
    assert.equal(status.cooldown, i === 3 ? 300 : 0);
    assert.equal(status.queues[1].rating, i === 3 ? 900 : 1000);
    assert.equal((await api(p, path)).group.rooms.length, 0);
  }
});
