import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createCops } from '../cops.mjs';
import { createCatalog } from '../card-catalog.mjs';
import { bannerCard, christmasBanners, comBanners, wornBanner } from '../com-banners.mjs';
import { dailyMissions, divisionOf } from '../com-missions.mjs';
import { performanceElo, readResult, teamGone } from '../com-host.mjs';
import { eloChanges, eloBoost, shortShare, winValue, withPerformance } from '../com-result.mjs';

// Scope each app’s background sweeps to its test and advance host polling without real delays.
beforeEach(t => t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: Date.now() }));

// What a timer set off gets a few turns: on a busy computer its answer isn't always there after one.
async function turns() {
  for (let n = 0; n < 5; n++) await new Promise(resolve => setImmediate(resolve));
}

async function fixture(t, testSite = true, cops, directory = ':memory:', extra = {}) {
  const db = openDatabase(directory);
  const removed = [], kicked = [];
  const voice = { ...liveKit({ url: 'ws://localhost:7880', apiKey: 'devkey', apiSecret: 'secret' }),
    occupants: async names => new Map(names.map(n => [n, []])),
    removeAll: async id => { removed.push(id); }, removeParticipant: async (room, id) => { kicked.push([room, id]); }, status: async () => 'ok' };
  const options = { db, cops, liveKit: voice, attemptsPerMinute: 1000, accountsFrom: testSite ? 'https://example.test' : null,
    comOwnerEmailHash: createHash('sha256').update('host@example.test').digest('hex'), ...extra };
  let server;
  async function start() {
    server?.close();
    server = createApp(options).listen(0);
    await new Promise(resolve => server.once('listening', resolve));
  }
  await start();
  // Closed for good before the next test: what an earlier one's server still clears then (its mocked timers) would take
  // one of the next test's with it, as Node looks them up by their place in the queue.
  t.after(async () => {
    await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
    db.close();
  });
  const endpoint = path => `http://127.0.0.1:${server.address().port}/api/${path}`;
  async function api(user, path, body, status = 200, method = body ? 'POST' : 'GET') {
    const res = await fetch(endpoint(path), {
      method, headers: { 'content-type': 'application/json',
        ...(user?.build !== null && { 'x-app-build': user?.build ?? '2255' }), ...(user && { authorization: 'Bearer ' + user.token }) },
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
  if (!testSite) return { db, groups, api, owner, signup };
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
  return { db, path, owner, group, api, signup, invite, com, start, fill, removed, kicked, endpoint };
}

async function acceptAndVote(com, people) {
  const { offer } = await com(people[0]);
  assert.ok(offer);
  const matchId = offer.id;
  let state;
  for (const p of people) state = await com(p, { action: 'acceptMatch', matchId });
  const choices = state.offer.maps.map(m => m.name);
  assert.equal(new Set(choices).size, 3);
  const vote = offer.size === 1 ? 'Warehouse' : choices[0];
  for (const p of people) state = await com(p, { action: 'pickMap', matchId, vote });
  assert.equal(state.match.map, vote);
  return state.match;
}

test('COM waits for all players, ignores repeated accepts, and cancels without touching Elo on decline or timeout', async t => {
  const { com, fill, db, start, api, path } = await fixture(t);
  const [a, b, outsider] = await fill(3);
  const join = { action:'join', size:1 };
  await com(a, join);
  const { offer, match } = await com(b, join);
  assert.equal(match, undefined);
  assert.equal(offer.seconds, 20);
  assert.deepEqual(offer.maps, []);
  const accept = { action:'acceptMatch', matchId:offer.id };
  await com(outsider, accept, 409);
  await com(a, { ...accept, action:'pickMap', vote:'Warehouse' }, 409);
  await com(a, { ...accept, action:'lobby', lobby:'bypass' }, 409);
  await com(a, accept);
  assert.equal((await com(a, accept)).offer.accepted, 1);
  await start();
  assert.equal((await com(a)).offer.ready, true);
  assert.equal((await com(b)).offer.ready, false);
  assert.equal((await api(a, path)).group.channels.some(c=>c.id === offer.id), false);
  t.mock.timers.tick(20_000);
  assert.equal((await com(a)).offer, undefined);
  await com(b, accept, 409);
  t.mock.timers.tick(120_000);
  await com(a, join);
  const second = (await com(b, join)).offer;
  await com(a, accept, 409);
  await com(b, { action:'declineMatch', matchId:second.id });
  assert.equal((await com(a)).offer, undefined);
  await com(a, { action:'leave' });
  for (const table of ['com_matches','com_players','com_hosts','com_ready','com_ballots','com_history','com_penalties','com_ratings']) {
    assert.equal(db.prepare('SELECT count(*) n FROM '+table).get().n, 0, table);
  }
});

test('not accepting a COM match keeps only that player out of the queue for two minutes', async t => {
  const { com, fill, db, api, path, owner } = await fixture(t);
  const [, a, b, c, d] = await fill(5);
  const solo = { action:'join', size:1 }, duo = { action:'join', size:2 };
  const offer = async () => {
    await com(a, { action:'leave' });
    await com(a, solo);
    return (await com(b, solo)).offer;
  };
  const cooldowns = async () => [(await com(a)).cooldown, (await com(b)).cooldown];

  // Out of time: whoever accepted searches on, the other waits.
  await com(a, { action:'acceptMatch', matchId:(await offer()).id });
  t.mock.timers.tick(20_000);
  assert.deepEqual(await cooldowns(), [0,120]);
  assert.equal((await com(b)).timeoutReason, 'accept');
  await com(b, solo, 409);
  assert.equal((await com(a)).queued, 1);
  await com(a, { action:'leave' });
  t.mock.timers.tick(119_999);
  await com(b, solo, 409);
  t.mock.timers.tick(1);
  assert.deepEqual(await cooldowns(), [0,0]);

  // Declining counts too, and never blames someone who still had time.
  await com(a, { action:'declineMatch', matchId:(await offer()).id });
  assert.deepEqual(await cooldowns(), [120,0]);
  assert.equal((await com(b)).queued, 1);
  await com(b, { action:'leave' });
  // It's an ordinary timeout to staff: listed with its reason, and theirs to lift.
  assert.deepEqual((await api(owner, path+'/com/staff')).timeouts.map(p => [p.id,p.reason]), [[a.user.id,'accept']]);
  const lift = { target:a.user.id, action:'lift', reason:'correction' };
  const { version } = await api(owner, path+'/com/admin', lift);
  await api(owner, path+'/com/admin', { ...lift, confirm:version });
  assert.deepEqual(await cooldowns(), [0,0]);

  // A party waits for its member.
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  await com(c, { action:'invite', other:d.user.id });
  await com(d, { action:'accept', other:c.user.id });
  await com(a, duo);
  const team = (await com(c, duo)).offer;
  for (const p of [a,c,d]) await com(p, { action:'acceptMatch', matchId:team.id });
  t.mock.timers.tick(20_000);
  assert.deepEqual(await cooldowns(), [120,120]);
  await com(a, duo, 409);
  assert.equal((await com(a)).queued, null);
  for (const p of [c,d]) assert.equal((await com(p)).queued, 2);
  await com(c, { action:'leave' });
  await com(b, { action:'depart' });
  assert.deepEqual(await cooldowns(), [0,120]);
  t.mock.timers.tick(120_000);

  // The server restarted while they were asked: they may never have seen it.
  const lost = await offer();
  db.prepare('UPDATE com_matches SET created=0 WHERE id=?').run(lost.id);
  db.prepare('UPDATE com_ready SET deadline=? WHERE match_id=?').run(Date.now(), lost.id);
  assert.equal((await com(a)).offer, undefined);
  assert.equal((await com(a)).queued, null);
  assert.deepEqual(await cooldowns(), [0,0]);
});

test('whoever isn’t to blame for a cancelled COM match searches on, with the time they had waited', async t => {
  const { com, fill, api, path, owner, db } = await fixture(t);
  const [a, b, c, d, e] = await fill(5);
  const duo = { action:'join', size:2 }, pulse = { action:'pulse' };
  const answer = (p, action, { id }) => com(p, { action, matchId:id });
  const queued = async () => Promise.all([a,b,c,d,e].map(async p => (await com(p)).queued));
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  // The party waits for five minutes before two more come along.
  await com(a, duo);
  for (let i = 0; i < 10; i++) {
    t.mock.timers.tick(30_000);
    await com(a, pulse);
  }
  await com(c, duo);
  const first = (await com(d, duo)).offer;
  for (const p of [a,b,c]) await answer(p, 'acceptMatch', first);
  t.mock.timers.tick(10_000);
  await answer(d, 'declineMatch', first);
  assert.deepEqual(await queued(), [2,2,2,null,null]);
  assert.deepEqual([(await com(a)).secondsLeft, (await com(c)).secondsLeft], [1490, 1790]);
  assert.equal((await com(a)).range, 350);
  // Nobody has to press anything: the next player makes the match.
  const second = (await com(e, duo)).offer;
  assert.notEqual(second.id, first.id);
  assert.equal(second.accepted, 0);

  // Someone who still had time isn't to blame either. One declining takes their own party out, and only theirs.
  await answer(b, 'declineMatch', second);
  assert.deepEqual(await queued(), [null,null,2,null,2]);
  db.exec('DELETE FROM com_timeouts');

  // Without anyone answering, they all stop.
  for (const p of [c,e]) await com(p, pulse);
  const third = (await com(a, duo)).offer;
  t.mock.timers.tick(20_000);
  assert.equal((await com(a)).offer, undefined);
  assert.deepEqual(await queued(), [null,null,null,null,null]);
  assert.ok(third);
  db.exec('DELETE FROM com_timeouts');

  // Someone leaving the server: the others search on, but not what's left of their party.
  for (const p of [c,e]) await com(p, duo);
  const fourth = (await com(a, duo)).offer;
  assert.ok(fourth);
  await api(b, path + '/leave', {});
  t.mock.timers.tick(1000);
  assert.deepEqual(await Promise.all([a,c,e].map(async p => (await com(p)).queued)), [null,2,2]);

  // The usual 30 minutes still count from when they started.
  db.prepare('UPDATE com_players SET started=? WHERE user_id=?').run(Date.now() - 30 * 60_000 + 5000, c.user.id);
  await com(e, { action:'leave' });
  await com(a, { action:'invite', other:d.user.id });
  await com(d, { action:'accept', other:a.user.id });
  await com(e, duo);
  const fifth = (await com(a, duo)).offer;
  for (const p of [c,a,d]) await answer(p, 'acceptMatch', fifth);
  t.mock.timers.tick(10_000);
  await answer(e, 'declineMatch', fifth);
  assert.deepEqual(await Promise.all([a,d,c].map(async p => (await com(p)).queued)), [2,2,null]);

  // A pause takes everyone out.
  await com(d, { action:'leave' });
  db.exec('DELETE FROM com_timeouts');
  for (const p of [c,e]) await com(p, duo);
  assert.ok((await com(a, duo)).offer);
  await com(owner, { action:'setMatchmaking', enabled:false });
  assert.equal(db.prepare('SELECT count(*) n FROM com_players').get().n, 0);
});

for (const [size, mode, gameId, pool] of [
  [1,'Elimination',15775,['Impasse','Overhaul','Warehouse']],
  [2,'Wingman',18850,['Bureau','Canals','Castello','Legacy','Plaza','Raid','Village']],
  [5,'Tournament',15847,['Bureau','Canals','Castello','Grounded','Legacy','Plaza','Port','Raid','Soar','Village']],
]) test(`COM ${mode} saves three allowed maps, counts one vote per player and hosts the winner once`, async t => {
  const calls = [];
  const cops = { routes() {}, lookUp: async name => ({ name, id:Number(name) }), hosting:{
    createRoom: async body => { calls.push(body); return {id:123,status:'pending'}; },
    poll: async () => [], close: async () => {},
  } };
  const { api, path, com, fill, start, db } = await fixture(t,true,cops);
  const people = await fill(2*size);
  for (const [i,p] of people.entries()) {
    await api(p,path+'/com/player',{name:String(i+1)});
    await com(p,{action:'join',size});
  }
  const matchId = (await com(people[0])).offer.id;
  for (const p of people) await com(p,{action:'acceptMatch',matchId});
  const vote = (p,name,status) => com(p,{action:'pickMap',matchId,vote:name},status);
  const ballot = (await com(people[0])).offer;
  assert.equal(ballot.mode, mode);
  assert.equal(ballot.seconds, 15);
  assert.equal(ballot.accepted, 2*size);
  const names = ballot.maps.map(m=>m.name);
  assert.equal(new Set(names).size,3);
  assert.ok(names.every(n=>pool.includes(n)));
  await vote(people[0], 'Unknown', 409);
  await vote(people[0], names[0]);
  await vote(people[0], names[1]);
  await start();
  const after = (await com(people[0])).offer;
  assert.deepEqual(after.maps.map(m=>m.votes), [0,1,0]);
  assert.deepEqual(after.maps.map(m=>m.name),names);
  assert.equal(after.picked,names[1]);
  assert.equal((await com(people[1])).offer.picked,null);
  assert.equal(calls.length,0);
  assert.equal(db.prepare("SELECT count(*) n FROM rooms WHERE id LIKE 'com-%'").get().n,0);
  t.mock.timers.tick(15_000);
  await new Promise(resolve=>setImmediate(resolve));
  const game = (await com(people[0])).match;
  assert.equal(game.map,names[1]);
  assert.equal(game.mode,mode);
  assert.equal(calls.length,1);
  assert.equal(calls[0].game_mode_id,gameId);
  const ids = { Bureau:619, Canals:613, Castello:15391, Grounded:618, Legacy:617, Plaza:615,
    Port:6677, Raid:1360, Soar:8427, Village:13410, Impasse:14066, Overhaul:15028, Warehouse:6655 };
  assert.equal(calls[0].map_id,ids[names[1]]);
  await vote(people[1],names[0],409);
  assert.equal(calls.length,1);
});

test('COM breaks a tie only among leading maps and closes a ballot when a player leaves', async t => {
  const { com, fill, api, path } = await fixture(t);
  const [a,b] = await fill(2);
  const voteScreen = async () => {
    await com(a,{ action:'join', size:1 });
    const matchId = (await com(b,{ action:'join', size:1 })).offer.id;
    await com(a,{ action:'acceptMatch', matchId });
    return (await com(b,{ action:'acceptMatch', matchId })).offer;
  };
  const { id:matchId, maps } = await voteScreen();
  await com(a,{ action:'pickMap', matchId, vote:maps[1].name });
  const result = await com(b,{ action:'pickMap', matchId, vote:maps[2].name });
  assert.ok([maps[1].name, maps[2].name].includes(result.match.map));
  await com(a,{ action:'cancel', matchId });
  await com(b,{ action:'cancel', matchId });
  await voteScreen();
  await api(b, path + '/leave', {});
  const state = await com(a);
  assert.equal(state.offer,undefined);
  assert.equal(state.match,undefined);
  assert.equal(state.cooldown,0);
});

test('on live, COM is for its owner and the people its feature switch lets in', async t => {
  const live = await fixture(t, false);
  assert.equal(live.groups.length, 1);
  assert.equal(live.groups[0].name, 'COM');
  const path = 'groups/' + live.groups[0].id;
  const { group } = await live.api(live.owner, path);
  assert.ok(group.channels.some(c => c.kind === 'com'));
  await live.api(live.owner, path + '/com');
  const member = await live.signup('member');
  await live.api(member, 'groups/join', { code: group.inviteCode });
  const seen = async () => (await live.api(member, path)).group.channels.map(c => c.name);
  assert.deepEqual(await seen(), ['update-required']);
  await live.api(member, path + '/com', undefined, 404);
  live.db.prepare("INSERT INTO feature_flag_people (key, user_id) VALUES ('com', ?)").run(member.user.id);
  assert.ok((await seen()).includes('play'));
  await live.api(member, path + '/com');
  live.db.prepare("DELETE FROM feature_flag_people WHERE key='com'").run();
  live.db.prepare("INSERT INTO feature_flags (key, state, updated_at) VALUES ('com', 'everyone', 0)").run();
  assert.ok((await seen()).includes('play'));
});

test('COM is provisioned once for the owner email and available only by membership', async t => {
  const { db, path, owner, group, api, signup, invite, com, start } = await fixture(t);
  assert.equal((await api(null, 'health')).comReady, true);
  assert.deepEqual(group.channels.map(c => [c.kind, c.name]), [
    ['com', 'play'], ['com-ranks', 'rank-leaderboards'], ['com-history', 'history'],
    ...['global','eu','na','sa','tr','asia'].map(region => ['com-chat-' + region, region]),
    ['com-log', 'staff-log'], ['com-ticket', 'ticket'], ['text', 'update-required'],
  ]);
  assert.equal(group.members.length, 1);
  assert.ok(group.icon);
  const guest = await signup('visitor');
  await com(guest, undefined, 404);
  await com(guest, { action: 'join', size: 2 }, 404);
  const other = (await api(guest, 'groups', { name: 'COM' })).group;
  await api(guest, 'groups/' + other.id + '/com', null, 404);
  await api(guest, 'groups/' + other.id + '/channels', { name: 'copy', kind: 'com' }, 400);
  for (const ch of group.channels.filter(c => ['com', 'com-ranks', 'com-history', 'com-ticket'].includes(c.kind))) {
    await api(owner, 'channels/' + ch.id, null, 403, 'DELETE');
    await api(owner, 'channels/' + ch.id + '/messages', { text: 'test' }, 400);
    await api(guest, 'groups/' + other.id + '/channels', { name: 'copy', kind: ch.kind }, 400);
  }
  await invite(guest);
  await com(guest, { action: 'join', size: 3 }, 400);
  assert.equal((await com(guest, { action: 'join', size: 5 })).queued, 5);
  await com(guest, { action: 'join', size: 2 }, 409);
  assert.equal((await api(owner, path + '/dashboard')).dashboard.com.queued, 1);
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
  const stats = async () => (await api(owner, path + '/dashboard')).dashboard.com;
  for (const u of people.slice(0, -1)) await com(u, { action: 'join', size });
  assert.equal((await stats()).ongoing, 0);
  await acceptAndVote(com, people.slice(0, -1));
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
    assert.match(a.room.name, / · Coalition · /);
    assert.match(b.room.name, / · The Breach · /);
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
  assert.equal((await stats()).ongoing, 1);
  const result = { action: 'vote', matchId: a.id, vote: 'A' };
  await com(outsider, result, 409);
  if (size > 1) await com(games.find(p => !p.captain).u, result, 403);
  await com(a.u, result);
  await com(a.u, result);
  assert.ok((await com(b.u, { ...result, vote: 'B' })).match);
  // Ranks are on a profile opened in COM only: not from Home, a DM or another server they share.
  const inCom = '?server=' + group.id;
  const before = await api(b.u, 'users/' + a.u.user.id + inCom);
  const { group: elsewhere } = await api(a.u, 'groups', { name: 'Elsewhere' });
  await api(b.u, 'groups/join', { code: elsewhere.inviteCode });
  for (const from of ['', '?server=' + elsewhere.id]) {
    assert.equal((await api(b.u, 'users/' + a.u.user.id + from)).comRanks, undefined);
  }
  assert.ok(before.comRanks.every(r => r.title === 'Unranked'));
  assert.equal((await com(b.u, result)).match, undefined);
  await com(b.u, result, 409);
  const summary = await stats();
  assert.equal(summary.total, 1);
  assert.equal(summary.period, 1);
  assert.equal(summary.ongoing, 0);
  assert.deepEqual(summary.modes.flatMap(m => m.bands), [
    { size, low: 900, players: size }, { size, low: 1000, players: size },
  ]);
  assert.equal(removed.length, size===1 ? 0 : 2);
  await api(a.u,messages,null,404);
  assert.equal((await api(owner, path)).group.rooms.length, 0);
  if (size > 1) await api(a.u, 'rooms/' + a.room.id + '/token', {}, 404);
  for (const { u, team } of games) {
    const { comRanks } = await api(outsider, 'users/' + u.user.id + inCom);
    assert.deepEqual(comRanks.map(q => q.size), [5, 2, 1]);
    const r = comRanks.find(q => q.size === size);
    const recap = (await com(u)).result;
    assert.equal(recap.matchId, a.id);
    assert.equal(recap.scoreboard.length, size * 2);
    assert.equal(recap.scoreboard.filter(p => p.team === team).length, size);
    assert.equal(recap.scoreboard.some(p => p.kills != null), false);
    assert.equal(recap.delta, team === 'A' ? 46 : -16); // With the 30 a first win gives on top.
    assert.equal(recap.boost, team === 'A' ? 30 : undefined);
    assert.equal(r.wins + r.losses, 1);
    assert.equal(r.rating, team === 'A' ? 1046 : 984);
    assert.ok(comRanks.filter(q => q.size !== size).every(r => r.title === 'Unranked'));
  }
  const ranks = path + '/com/ranks/' + size;
  const { leaders } = await api(outsider, ranks);
  assert.equal((await com(outsider)).liveMatches, 0);
  assert.deepEqual(leaders.map(p => p.rating), Array(size).fill(1046).concat(Array(size).fill(984)));
  assert.deepEqual(leaders.map(p => p.place), Array.from({ length: 2 * size }, (_, i) => i + 1));
  assert.deepEqual((await api(outsider, path + '/com/ranks/' + (size === 1 ? 2 : 1))).leaders, []);
  await api(outsider, path + '/com/ranks/3', null, 400);
  await api(outsider, path + '/leave', {});
  await api(outsider, ranks, null, 404);
  await api(outsider, path+'/com/history', null, 404);
  const recent = (await api(a.u, path+'/com/history')).history;
  assert.equal(recent.length, 1);
  assert.equal(recent[0].outcome, 'win');
  assert.equal(recent[0].delta, 46);
  assert.equal((await api(b.u, path+'/com/history')).history[0].delta, -16);
  assert.equal((await api(outsider, 'users/' + outsider.user.id + inCom)).comRanks, undefined);
  assert.equal(group.rooms.length, 0);
});

test('cancellation, stale actions, leavers and timeouts cannot score or leave rooms behind', async t => {
  const { db, api, path, com, fill, removed } = await fixture(t);
  const [a, b] = await fill(2);
  const join = async () => {
    await com(a, { action: 'join', size: 1 });
    await com(b, { action: 'join', size: 1 });
    return (await acceptAndVote(com, [a,b])).id;
  };
  const cancel = { action: 'cancel', matchId: await join() };
  await com(a, cancel);
  await com(b, cancel);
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

test('Elo selects nearby opponents first, widens on pulse and always stops by thirty minutes', async t => {
  const { db, com, fill } = await fixture(t);
  const [a, b, c] = await fill(3);
  const join = { action: 'join', size: 1 };
  db.prepare('INSERT INTO com_ratings VALUES (?,1,1350,20,1)').run(a.user.id);
  assert.equal((await com(a, join)).range, 100);
  const two = await com(b, join);
  assert.equal(two.queued, 1);
  assert.equal(two.queues[2].waiting, 2);
  assert.ok(two.secondsLeft <= 1800 && two.secondsLeft > 1790);
  await com(c, join);
  const game = await acceptAndVote(com,[b,c]);
  assert.ok(game.players.some(p => p.id === b.user.id));
  assert.equal((await com(a)).queues[2].waiting, 1);
  for (const p of [b,c]) await com(p, { action: 'cancel', matchId: game.id });
  await com(b, join);
  db.exec('UPDATE com_players SET started=started-301000');
  await com(a, { action: 'pulse' });
  await acceptAndVote(com,[a,b]);
  const wider = (await com(a)).match;
  assert.ok(wider);
  const host = wider.team === 'A' ? a : b;
  await com(host, { action: 'lobby', matchId: wider.id, lobby: 'Duel' });
  const result = { action: 'vote', matchId: wider.id, vote: wider.team === 'A' ? 'B' : 'A' };
  await com(a, result);
  const upset = await com(b, result);
  assert.ok(upset.queues[2].rating > 1016, 'an upset earns more Elo than an even win');
  await com(a, join);
  db.exec('UPDATE com_players SET started=started-1790000');
  assert.equal((await com(a, { action: 'pulse' })).queued, 1);
  db.exec('UPDATE com_players SET started=started-11000');
  assert.equal((await com(a, { action: 'pulse' })).queued, null);
});

test('COM idle polls revalidate current state and never bypass membership', async t => {
  const { endpoint, path, fill, api, com } = await fixture(t);
  const [a,b] = await fill(2);
  const url = endpoint(path + '/com');
  const headers = { 'x-app-build':'2255', authorization:'Bearer '+b.token, 'cache-control':'max-age=0' };
  const first = await fetch(url,{headers});
  assert.equal(first.status,200);
  assert.equal((await first.json()).queues[0].waiting,0);
  headers['if-none-match'] = first.headers.get('etag');
  assert.ok(headers['if-none-match']);
  assert.equal((await fetch(url,{headers})).status,304);
  await com(a,{ action:'join', size:5 });
  const changed = await fetch(url,{headers});
  assert.equal(changed.status,200);
  assert.equal((await changed.json()).queues[0].waiting,1);
  headers['if-none-match'] = changed.headers.get('etag');
  await api(b,path+'/leave',{});
  const denied = await fetch(url,{headers});
  assert.equal(denied.status,404);
  await denied.body.cancel();
});

test('a failed COM search expires on the oldest widening and invalidates on rating and membership changes', async t => {
  const { db, com, fill, api, path } = await fixture(t);
  const [a,b] = await fill(2);
  const join = { action:'join', size:1 }, pulse = { action:'pulse' };
  db.prepare('INSERT INTO com_ratings VALUES (?,1,1150,5,0)').run(a.user.id);
  await com(a, join);
  t.mock.timers.tick(1234);
  assert.equal((await com(b, join)).queued, 1);
  t.mock.timers.tick(28765);
  await com(a, pulse); // still here: a search is dropped after a minute without one
  t.mock.timers.tick(30000);
  assert.equal((await com(b, pulse)).queues[2].waiting, 2);
  t.mock.timers.tick(1);
  const { offer } = await com(b, pulse);
  assert.equal(offer.size, 1);
  await com(b, { action:'declineMatch', matchId:offer.id });
  db.exec('DELETE FROM com_timeouts');
  await com(a, { action:'leave' });
  await com(a, join);
  assert.equal((await com(b, join)).queued, 1);
  db.exec('BEGIN; UPDATE com_ratings SET rating=1099; ROLLBACK');
  assert.equal((await com(a, pulse)).queued, 1);
  db.exec('UPDATE com_ratings SET rating=1100');
  const next = await com(a, pulse);
  assert.equal(next.offer.size, 1);
  await com(a, { action:'declineMatch', matchId:next.offer.id });
  assert.equal((await com(b)).queued, 1);
  assert.equal((await com(a)).queues[2].waiting, 1);
  await api(b, path + '/leave', {});
  assert.equal((await com(a)).queues[2].waiting, 0);
});

test('COM discards lobby counts and failed searches after commits on another connection', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'com-poll-'));
  const { db, com, fill } = await fixture(t, true, undefined, dir);
  const writer = openDatabase(dir);
  t.after(() => {
    writer.close();
    rmSync(dir, { recursive:true, force:true });
  });
  const [a,b] = await fill(2);
  db.prepare('INSERT INTO com_ratings VALUES (?,1,1300,2,0)').run(b.user.id);
  const enter = { action:'join', size:1 };
  await com(a, enter);
  assert.equal((await com(b, enter)).queues[2].waiting, 2);
  writer.prepare('DELETE FROM com_players WHERE user_id=?').run(b.user.id);
  assert.equal((await com(a)).queues[2].waiting, 1);
  assert.equal((await com(b, enter)).queued, 1);
  writer.exec('UPDATE com_ratings SET rating=1030');
  assert.equal((await com(a, { action:'pulse' })).offer.size, 1);
});

test('COM poll cleanup honours the last heartbeat and exact queue and invitation deadlines', async t => {
  const { com, fill } = await fixture(t);
  const [a,b,c] = await fill(3);
  await com(a, { action:'invite', other:c.user.id });
  assert.equal((await com(c)).invites[0].remainingMs, 120000);
  t.mock.timers.tick(61250);
  await com(b, { action:'join', size:5 });
  t.mock.timers.tick(58749);
  assert.equal((await com(c)).invites[0].remainingMs, 1);
  t.mock.timers.tick(1);
  assert.deepEqual((await com(c)).invites, []);
  t.mock.timers.tick(1249);
  assert.equal((await com(a)).queues[0].waiting, 1);
  t.mock.timers.tick(1);
  assert.equal((await com(b, { action:'pulse' })).queued, null);
});

test('a phone that gets a push keeps its search in the background and hears of the match', async t => {
  const sent = [];
  const apns = { send: async (token, sandbox, payload, headers) => {
    sent.push({ token, payload, headers });
    return { status: 200, reason: null };
  } };
  const { com, fill, api, group, db } = await fixture(t, true, undefined, ':memory:', { apns });
  const [phone, pc, old] = await fill(3);
  const join = { action:'join', size:1 }, reach = { reach:true };
  await api(phone, 'me/push', { token:'a'.repeat(64) });
  await api(old, 'me/push', { token:'b'.repeat(64) });
  await com(phone, { ...join, ...reach });
  t.mock.timers.tick(10 * 60_000);
  assert.equal((await com(pc)).queues[2].waiting, 1);
  // Its app looks at once too, if it's still running.
  const { mark } = await api(phone, 'calls');
  const woken = api(phone, 'calls?mark=' + encodeURIComponent(mark));
  const { offer } = await com(pc, join);
  assert.notEqual((await woken).mark, mark);
  const play = group.channels.find(c => c.kind === 'com').id;
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'a'.repeat(64));
  assert.equal(sent[0].payload.aps.sound, 'com_found.wav');
  assert.deepEqual(sent[0].payload.aps.alert, { title:'Match found', body:'1v1 Elimination. Accept within 20 seconds.' });
  assert.equal(sent[0].payload.target, `group:${group.id}:${play}`);
  assert.equal(sent[0].headers['apns-expiration'], String(Math.floor(Date.now() / 1000) + 20));
  assert.equal(db.prepare('SELECT count(*) n FROM push_shown').get().n, 0);
  // It searches on in the background when the other one declines.
  await com(pc, { action:'declineMatch', matchId:offer.id });
  t.mock.timers.tick(10 * 60_000);
  assert.equal((await com(pc)).queues[2].waiting, 1);
  await com(phone, { action:'leave' });

  // An app that doesn't say it gets the push, or one in Do not disturb, still has to check in every minute.
  await com(old, join);
  db.prepare("UPDATE users SET status='dnd' WHERE id=?").run(phone.user.id);
  t.mock.timers.tick(1);
  await com(phone, { action:'join', size:2, ...reach });
  t.mock.timers.tick(60_000);
  assert.deepEqual((await com(pc)).queues.map(q => q.waiting), [0, 0, 0]);
  // And never longer than a search lasts.
  db.prepare("UPDATE users SET status='online' WHERE id=?").run(phone.user.id);
  await com(phone, { ...join, ...reach });
  t.mock.timers.tick(30 * 60_000);
  assert.equal((await com(phone)).queued, null);
  assert.equal(sent.length, 1);
});

test('a COM party keeps searching while one of them checks in, and whoever went quiet hears of the match', async t => {
  const sent = [];
  const apns = { send: async token => { sent.push(token); return { status: 200, reason: null }; } };
  const { com, fill, api } = await fixture(t, true, undefined, ':memory:', { apns });
  const [a,b,c,d] = await fill(4);
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  // An app that doesn't say it gets the push (`reach`), as the ones from before it don't.
  await api(b, 'me/push', { token:'b'.repeat(64) });
  await api(a, 'me/push', { token:'a'.repeat(64) });
  const join = { action:'join', size:2 }, pulse = { action:'pulse' };
  const search = async (ms, who) => {
    for (let at = 0; at < ms; at += 20_000) {
      t.mock.timers.tick(20_000);
      await com(who, pulse);
    }
  };
  await com(a, join);
  await search(10 * 60_000, a);
  assert.equal((await com(a)).queued, 2);
  assert.equal((await com(b)).queued, 2);
  assert.equal((await com(c)).queues.find(q => q.size === 2).waiting, 2);
  // It doesn't matter which of them is there.
  await search(5 * 60_000, b);
  assert.equal((await com(a)).queued, 2);
  await search(60_000, a);
  await com(c, join);
  const { offer } = await com(d, join);
  assert.equal(offer.size, 2);
  assert.equal((await com(b)).offer.id, offer.id);
  assert.deepEqual(sent, ['b'.repeat(64)]);
  await com(d, { action:'declineMatch', matchId:offer.id });

  // It ends a minute after the last of them was there, and never lasts longer than a search does.
  for (const p of [a,c]) await com(p, { action:'leave' });
  await com(a, join);
  await search(60_000, a);
  t.mock.timers.tick(59_999);
  assert.equal((await com(a)).queued, 2);
  t.mock.timers.tick(1);
  assert.equal((await com(a)).queued, null);
  await com(a, pulse);
  await com(b, pulse);
  await com(a, join);
  await search(30 * 60_000 - 20_000, a);
  assert.equal((await com(a)).queued, 2);
  await search(20_000, a);
  assert.equal((await com(a)).queued, null);
});

test('COM parties outlast members being away, a match and a restart, and only end once everyone is long gone', async t => {
  const { db, com, fill, start } = await fixture(t);
  const [a,b,c,d] = await fill(4);
  for (const p of [b,c]) {
    await com(a, { action:'invite', other:p.user.id });
    await com(p, { action:'accept', other:a.user.id });
  }
  const ids = [a,b,c].map(p => p.user.id);
  const { partyChatId } = await com(a);
  const together = async () => {
    for (const p of [a,b,c]) {
      const state = await com(p);
      assert.deepEqual(state.party.map(u => u.id), ids);
      assert.equal(state.partyChatId, partyChatId);
    }
  };
  // Nobody has COM open: they're all in the game, or their phones are locked.
  t.mock.timers.tick(3600_000);
  await together();
  await start();
  await together();

  // A search only starts with everyone there to accept the match. The leader is, by starting it.
  const join = { action:'join', size:5 };
  // The leader hears who isn't.
  const name = p => db.prepare('SELECT username FROM users WHERE id=?').get(p.user.id).username;
  assert.deepEqual((await com(a, join, 409)).players, [b,c].map(name));
  await com(b, { action:'pulse' });
  const refused = await com(a, join, 409);
  assert.equal(refused.error, 'A party member is unavailable.');
  assert.deepEqual(refused.players, [name(c)]);
  await com(c, { action:'pulse' });
  db.prepare('INSERT INTO com_penalties VALUES (?,?,1,?)').run(c.user.id, Date.now(), Date.now() + 60_000);
  assert.deepEqual((await com(a, join, 409)).players, [name(c)]);
  // Alone, there's no one to name.
  db.prepare('UPDATE com_penalties SET user_id=?').run(d.user.id);
  const alone = await com(d, join, 409);
  assert.equal(alone.error, 'Your party has a matchmaking timeout.');
  assert.deepEqual(alone.players, []);
  db.exec('DELETE FROM com_penalties');
  t.mock.timers.tick(59_999);
  assert.equal((await com(a, join)).queued, 5);
  // Everyone going away ends the search, not the party.
  t.mock.timers.tick(60_000);
  assert.equal((await com(a)).queued, null);
  await together();

  // One member still around keeps it for the others.
  t.mock.timers.tick(11 * 3600_000);
  await com(b, { action:'pulse' });
  t.mock.timers.tick(12 * 3600_000 - 1);
  await together();
  t.mock.timers.tick(1);
  for (const p of [a,b,c]) assert.deepEqual((await com(p)).party, []);
  await com(d, { action:'invite', other:a.user.id });
  assert.equal((await com(a, { action:'accept', other:d.user.id })).party.length, 2);
});

test('COM names the party member whose Critical Ops player is already playing', async t => {
  const cops = { routes() {}, lookUp: async name => ({ name, id: Number(name) }),
    hosting: { createRoom: async () => ({}), poll: async () => [], close: async () => {}, addOwner: async () => {} } };
  const { db, api, com, fill, path } = await fixture(t, true, cops);
  const [a,b,c] = await fill(3);
  for (const [p, name] of [[a,'1'],[b,'2'],[c,'2']]) await api(p, path + '/com/player', { name });
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  await com(c, { action:'join', size:5 });
  const refused = await com(a, { action:'join', size:5 }, 409);
  assert.equal(refused.error, 'That Critical Ops player is already playing.');
  assert.deepEqual(refused.players, [db.prepare('SELECT username FROM users WHERE id=?').get(b.user.id).username]);
  assert.equal((await com(b)).queued, null);
});

test('COM needs a Critical Ops account at least a month old', async t => {
  // Player 1 is old enough, 2 is too new. Each search that has to ask is counted.
  const young = new Set([2]), asked = [];
  let down = false;
  const cops = { routes() {}, lookUp: async name => ({ name, id: Number(name), underAMonth: young.has(Number(name)) }),
    hosting: { createRoom: async () => ({}), poll: async () => [], close: async () => {}, addOwner: async () => {},
      underAMonth: async ids => {
        if (down) throw new Error('down');
        asked.push(ids);
        return ids.filter(n => young.has(n));
      } } };
  const { db, api, com, fill, path } = await fixture(t, true, cops);
  const [a,b,c] = await fill(3);
  const link = (p, name, status) => api(p, path + '/com/player', { name }, status);
  const tooNew = 'Critical Ops accounts have to be at least a month old to play COM.';
  const solo = { action:'join', size:1 }, squad = { action:'join', size:5 };

  // A new link is refused, and what was linked before stays.
  assert.equal((await link(a, '2', 403)).error, tooNew);
  assert.equal((await com(a)).gameName, null);
  await link(a, '1');
  await link(a, '2', 403);
  assert.equal((await com(a)).gameName, '1');
  assert.equal((await com(a, solo)).queued, 1);
  await com(a, { action:'leave' });
  assert.deepEqual(asked, []); // Known since it was linked.

  // Linked before this rule: asked once when they search.
  const before = db.prepare('INSERT OR REPLACE INTO com_accounts VALUES (?,?,?)');
  before.run(a.user.id, 1, 'Old');
  before.run(b.user.id, 2, 'New');
  down = true;
  await com(b, solo, 503);
  down = false;
  const alone = await com(b, solo, 409);
  assert.equal(alone.error, tooNew);
  assert.deepEqual(alone.players, []);
  await com(b, solo, 409);
  assert.deepEqual(asked, [[2]]);

  // In a party, its leader hears who it is.
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  const refused = await com(a, squad, 409);
  assert.equal(refused.error, tooNew);
  assert.deepEqual(refused.players, [db.prepare('SELECT username FROM users WHERE id=?').get(b.user.id).username]);
  assert.equal((await com(a)).queued, null);
  assert.deepEqual(asked, [[2], [1]]);

  // A month old by now: they can play, and it isn't asked again.
  young.clear();
  t.mock.timers.tick(3600_000);
  await com(b, { action:'pulse' });
  assert.equal((await com(a, squad)).queued, 5);
  await com(a, { action:'leave' });
  t.mock.timers.tick(3600_000);
  await com(b, { action:'pulse' });
  await com(a, squad);
  assert.deepEqual(asked, [[2], [1], [2]]);
});

test('COM party stays together after a match ends while everyone is in another app', async t => {
  const { com, fill } = await fixture(t);
  const people = await fill(4), [a,b] = people;
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  for (const p of [a, people[2], people[3]]) await com(p, { action:'join', size:2 });
  const game = await acceptAndVote(com, people);
  for (const p of people) await com(p, { action:'cancel', matchId:game.id });
  t.mock.timers.tick(600_000);
  assert.deepEqual((await com(b)).party.map(u => u.id), [a.user.id, b.user.id]);
});

test('COM leader can invite again after their only party member leaves the server', async t => {
  const { com, api, fill, path } = await fixture(t);
  const [a,b,c] = await fill(3);
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  await api(b, path + '/leave', {});
  await com(a, { action:'invite', other:c.user.id });
  assert.deepEqual((await com(c, { action:'accept', other:a.user.id })).party.map(u => u.id), [a.user.id, c.user.id]);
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
  assert.equal(search.fill, 2);
  assert.equal((await com(b)).queued, 2);
  await com(b, { action: 'depart' }, 409);
  await com(b, { action: 'leave' });
  assert.equal((await com(a)).queued, null);
  await com(a, join);
  await com(c, join);
  await com(d, join);
  await acceptAndVote(com,[a,b,c,d]);
  const game = (await com(d)).match;
  assert.equal((await com(a)).match.room.id, (await com(b)).match.room.id);
  assert.notEqual(game.room.id, (await com(a)).match.room.id);
  for (const p of [a,b,c,d]) await com(p, { action: 'cancel', matchId: game.id });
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
  const teams = matchTeams(rows, 5, 900_000);
  assert.deepEqual([0, 59_999, 60_000, 899_999, 900_000].map(spread), [100, 100, 150, 800, Infinity]);
  assert.ok(teams.every(side => side.length === 5));
  const sums = teams.map(side => side.reduce((n, p) => n + p.rating, 0));
  assert.equal(Math.abs(sums[0] - sums[1]), 150);
  for (const id of ['a','b','c','d']) assert.equal(teams.filter(side => side.some(p => p.leader === id)).length, 1);
  assert.equal(matchTeams([...rows.slice(0, 6), ...party('e', [1000, 1000, 1000, 1000])], 5, 960_000), null);
});

test('a COM party searches by the highest Elo in it', async () => {
  const { matchTeams } = await import('../com-queue.mjs');
  const party = (leader, ...values) => values.map(rating => ({ leader, rating, started: 0 }));
  const carried = party('carried', 1000, 2000);
  // Not the 1500 they are on average, nor the lower one's.
  for (const elo of [1000, 1500]) assert.equal(matchTeams([...carried, ...party('x', elo), ...party('y', elo)], 2, 0), null);
  const near = [...party('low', 1000), ...carried, ...party('mid', 1500), ...party('x', 1950), ...party('y', 2050), ...party('low2', 1000)];
  const teams = matchTeams(near, 2, 0).map(team => team.map(p => p.leader).toSorted().join());
  assert.deepEqual(teams.toSorted(), ['carried,carried', 'x,y']);
  // Who leads or joined first makes no difference.
  assert.ok(matchTeams([...carried.toReversed(), ...party('x', 2000), ...party('y', 2000)], 2, 0));
  // The teams are still even by what everyone really has.
  const five = [...carried, ...[2000, 2000, 2000, 1900, 1900, 1900, 1900, 1900].flatMap((elo, i) => party('s' + i, elo))];
  const sums = matchTeams(five, 5, 0).map(team => team.reduce((n, p) => n + p.rating, 0));
  assert.deepEqual(sums.toSorted(), [9000, 9500]);
});

test('a search counts only the players who could be in its match', async () => {
  const { matchFill, matchTeams, spread } = await import('../com-queue.mjs');
  const party = (leader, ...values) => values.map(rating => ({ leader, rating, started: 0 }));
  // Eleven searching, in two groups too far apart.
  const split = [...[1000, 1010, 1020, 1030].flatMap((elo, i) => party('low' + i, elo)),
    ...[1500, 1510, 1520, 1530, 1540, 1550, 1560].flatMap((elo, i) => party('high' + i, elo))];
  assert.equal(matchTeams(split, 5, 0), null);
  assert.equal(matchFill(split, 5, 0).low0, 4);
  assert.equal(matchFill(split, 5, 0).high0, 7);
  assert.equal(matchFill(split, 5, 900_000).low0, 10);
  // Parties that don't fit together don't count either.
  const trios = ['a', 'b', 'c', 'd'].flatMap(id => party(id, 1000, 1000, 1000));
  assert.deepEqual(matchFill(trios, 5, 0), { a: 6, b: 6, c: 6, d: 6 });
  // Someone who has waited longer reaches further, and takes you along.
  const long = [{ leader: 'long', rating: 1300, started: -300_000 }, ...party('new', 1000)];
  assert.equal(spread(300_000), 350);
  assert.deepEqual(matchFill(long, 1, 0), { long: 2, new: 2 });
  // It's full exactly when there's a match.
  let seed = 7;
  const random = n => (seed = seed * 48271 % 2147483647) % n;
  let full = 0;
  for (let round = 0; round < 1500; round++) {
    const size = [1, 2, 5][random(3)];
    const rows = Array.from({ length: 1 + random(9) }, (_, i) => {
      const started = -random(12) * 60_000;
      return Array.from({ length: 1 + random(size) }, () => ({ leader: 'p' + i, rating: 600 + random(1500), started }));
    }).flat();
    const match = Boolean(matchTeams(rows, size, 0));
    full += match;
    assert.equal(Object.values(matchFill(rows, size, 0)).includes(size * 2), match);
  }
  assert.ok(full > 100 && full < 1400);
});

test('COM matcher skips deep incompatible parties without changing queue, distance or captain tie breaks', async () => {
  const { matchTeams } = await import('../com-queue.mjs');
  const party = (leader, n, rating) => Array.from({length:n}, () => ({ leader, rating, started:0 }));
  const trios = Array.from({length:500}, (_, i) => party('t'+i, 3, 1000)).flat();
  assert.equal(matchTeams(trios, 5, 900000), null);
  // The first two duos are equally distant on opposite sides of the anchor.
  const rows = [...trios, ...party('hi',2,1100), ...party('lo',2,900), ...party('later',2,900)];
  const teams = matchTeams(rows, 5, 0);
  teams.sort((a,b) => a[0].leader.localeCompare(b[0].leader));
  assert.deepEqual(teams.map(team => team.map(p => p.leader)), [
    ['t0','t0','t0','hi','hi'], ['t1','t1','t1','lo','lo'],
  ]);
  // The trios have no nearby partners. The following solos still do.
  const solos = Array.from({length:11}, (_, i) => party('s'+i, 1, 2000)).flat();
  const selected = matchTeams([...trios,...solos], 5, 0);
  selected.sort((a,b) => a[0].leader.localeCompare(b[0].leader));
  assert.deepEqual(selected.map(team => team.map(p => p.leader)), [
    ['s0','s1','s2','s3','s4'], ['s5','s6','s7','s8','s9'],
  ]);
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
    assert.deepEqual(upgraded.channels.map(c => c.name), ['play','rank-leaderboards','history','global','eu','na','sa','tr','asia','staff-log','ticket','update-required']);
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
  await api(b, ranks + '?self=1', null, 404);
  assert.equal((await api(a, ranks)).leaders[0].id, b.user.id);
  await api(b, path + '/leave', {});
  assert.deepEqual((await api(a, ranks)).leaders, []);
});

test('COM top 100, own rank and profile agree across ties, renames and unranked members', async t => {
  const { db, api, owner, path, group } = await fixture(t);
  const board = path + '/com/ranks/5', profile = path + '/com/profiles/' + owner.user.id;
  const add = db.prepare('INSERT INTO users(id,email,username,password,created_at) VALUES (?,?,?,?,0)');
  const join = db.prepare('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,0)');
  const rank = db.prepare('INSERT INTO com_ratings VALUES (?,5,?,?,0)');
  for (let i=0; i<128; i++) {
    const id = 'p' + i;
    add.run(id, id+'@example.test', (i % 2 ? 'alpha' : 'Zulu') + i, 'unused');
    if (i !== 0) join.run(group.id,id);
    rank.run(id, i < 105 ? 1400 : 1350, i < 2 ? 0 : i % 3 + 1);
  }
  assert.deepEqual((await api(owner, board+'?self=1')).leaders, []);
  rank.run(owner.user.id, 1350, 2);
  const expected = db.prepare(`SELECT u.id,u.username,row_number() OVER (ORDER BY r.rating DESC,r.wins DESC,u.username) place
    FROM com_ratings r JOIN users u ON u.id=r.user_id JOIN members m ON m.user_id=u.id
    WHERE m.group_id=? AND r.size=5 AND r.wins+r.losses>0 ORDER BY place`);
  for (const [name,rating] of [['Host#5678',1350], ['AAAA#0001',1350], ['AAAA#0001',1500]]) {
    db.prepare('UPDATE users SET username=? WHERE id=?').run(name,owner.user.id);
    db.prepare('UPDATE com_ratings SET rating=? WHERE user_id=?').run(rating,owner.user.id);
    const ordered = expected.all(group.id);
    const me = ordered.find(p => p.id === owner.user.id);
    const { leaders } = await api(owner, board);
    assert.deepEqual(leaders.map(p => p.id), ordered.filter(p => p.place<=100 || p.id===me.id).map(p=>p.id));
    const own = (await api(owner, board+'?self=1')).leaders;
    assert.deepEqual(own, leaders.filter(p=>p.id===me.id));
    assert.equal(own[0].username, name);
    assert.equal(own[0].place, me.place);
    assert.equal((await api(owner,profile)).queues[0].place, me.place);
  }
  db.prepare('UPDATE com_ratings SET rating=1260 WHERE user_id=?').run(owner.user.id);
  const place = async () => (await api(owner,profile)).queues[0].place;
  const last = await place();
  db.prepare("DELETE FROM members WHERE group_id=? AND user_id='p2'").run(group.id);
  assert.equal(await place(), last-1);
  join.run(group.id,'p2');
  assert.equal(await place(), last);
});

test('COM dashboard reuses only current games and rating bands across ranges and membership changes', async t => {
  const { db, api, fill, owner, path, invite } = await fixture(t);
  const [,b] = await fill(2);
  const stats = async range => (await api(owner,path+'/dashboard?range='+range)).dashboard.com;
  const bands = async () => (await stats('7d')).modes[0].bands;
  assert.deepEqual(await bands(), []);
  db.prepare('INSERT INTO com_ratings VALUES (?,5,1201,1,1)').run(b.user.id);
  assert.deepEqual(await bands(), [{size:5,low:1200,players:1}]);
  db.exec('UPDATE com_ratings SET rating=1350');
  assert.deepEqual(await bands(), [{size:5,low:1300,players:1}]);
  await api(b,path+'/leave',{});
  assert.deepEqual(await bands(), []);
  await invite(b);
  assert.deepEqual(await bands(), [{size:5,low:1300,players:1}]);
  db.prepare('INSERT INTO com_history VALUES (?,?,?,?)').run(b.user.id,'old',Date.now()-14*86400000,
    JSON.stringify({ outcome:'win', rating:1350, size:5 }));
  assert.equal((await stats('7d')).total,1);
  assert.equal((await stats('7d')).period,0);
  assert.equal((await stats('30d')).period,1);
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted')");
  assert.equal((await stats('30d')).total,0);
});

test('COM dashboard counts who played and who searched, also from before searches were kept', async t => {
  const { db, api, com, fill, owner, path, start } = await fixture(t);
  const [a,b,c] = await fill(3);
  const people = async range => {
    const s = (await api(owner,path+'/dashboard?range='+range)).dashboard.com;
    return [s.players, s.playersPeriod, s.searchers, s.searchersPeriod];
  };
  assert.deepEqual(await people('7d'), [0,0,0,0]);
  // Leaving the queue again, twice, still counts once.
  for (let i = 0; i < 2; i++) {
    await com(a, { action:'join', size:5 });
    await com(a, { action:'leave' });
  }
  assert.deepEqual(await people('7d'), [0,0,1,1]);
  db.prepare('UPDATE com_searchers SET last=?').run(Date.now()-14*86400000);
  assert.deepEqual(await people('7d'), [0,0,1,0]);
  assert.deepEqual(await people('30d'), [0,0,1,1]);
  const game = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const old = Date.now()-14*86400000;
  for (const id of ['g1','g2']) game.run(b.user.id,id,old,JSON.stringify({ outcome:'win', size:5 }));
  game.run(c.user.id,'fix',old,JSON.stringify({ outcome:'adjusted', size:5 }));
  assert.deepEqual((await people('7d')).slice(0,2), [1,0]);
  assert.deepEqual((await people('30d')).slice(0,2), [1,1]);
  // An update of a server from before: found games and the queue fill it in, staff's Elo corrections don't.
  await com(a, { action:'join', size:5 });
  db.exec('DROP TRIGGER com_searched; DROP TABLE com_searchers');
  await start();
  assert.deepEqual(db.prepare('SELECT user_id FROM com_searchers ORDER BY user_id').all().map(r=>r.user_id),
    [a.user.id,b.user.id].sort());
  assert.deepEqual(await people('7d'), [1,0,2,1]);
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
    if (path === 'status/servers') return Response.json({
      1: { name: 'EU-FR-1', status: 'online' }, 4: { name: 'DE-1', status: 'offline' },
      8: { name: 'EU-DE-2', status: 'online' },
    });
    if (path === 'autohost/create') {
      const body = JSON.parse(opts.body);
      assert.equal(body.server_id, 8);
      assert.equal(body.game_mode_id, 15775);
      assert.equal(body.map_id, 6655);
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
  const { api, fill, com, path, start, db } = await fixture(t, true, cops);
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
  await com(b, join);
  const match = await acceptAndVote(com, [a,b]);
  assert.equal(match.autoHost, true);
  const active = (await com(a)).match;
  assert.equal(active.lobby, 'ABCD');
  assert.match(active.password, /^\d{6}$/);
  assert.deepEqual(active.scores, [3, 5]);
  assert.equal((await com(spectator)).match, undefined);
  await com(a, { action: 'vote', matchId: match.id, vote: 'A' }, 409);
  await com(b, { action: 'lobby', matchId: match.id, lobby: 'other' }, 409);
  final = { ended_at: 100, winning_team: 2, rounds_played: 20, scores: [7, 13],
    players: [{ user_id: 202, team: 1, kills: 7, deaths: 13, assists: 0, damage_dealt: 600 }, { user_id: 101, team: 2, kills: 13, deaths: 7, assists: 0, damage_dealt: 1200 }] };
  // No client has to keep pulsing for the worker to finish.
  t.mock.timers.tick(5000);
  await turns();
  t.mock.timers.tick(5000);
  await turns();
  const result = await com(a);
  assert.equal(result.match, undefined);
  const { scoreboard, matchId, team, firstTeam, mode, performance, boost, ...summary } = result.result;
  assert.equal(matchId, active.id);
  assert.equal(team, active.team);
  assert.equal(firstTeam, team === 'A' ? 'B' : 'A');
  assert.equal(mode, 'Elimination');
  assert.deepEqual([performance, boost], [1, 30]);
  assert.deepEqual(summary, { outcome: 'win', size: 1, kills: 13, deaths: 7, assists: 0, damage: 1200, rounds: 20, scores: [7, 13],
    rating: 1047, delta: 47, map: 'Warehouse', ended: summary.ended });
  assert.equal(scoreboard.length, 2);
  assert.deepEqual(scoreboard.find(p => p.id === a.user.id), { id: a.user.id, username: 'Host#5678', gameName: 'First',
    team, rating: 1047, delta: 47, kills: 13, deaths: 7, assists: 0, damage: 1200 });
  assert.deepEqual(scoreboard.find(p => p.id === b.user.id), { id: b.user.id, username: b.user.username, gameName: 'Second',
    team: firstTeam, rating: 983, delta: -17, kills: 7, deaths: 13, assists: 0, damage: 600 });
  const publicGame = (await api(spectator, path + '/com/profiles/' + a.user.id)).history[0];
  const rows = scoreboard.map(({ gameName, rating, ...row }) => row);
  assert.deepEqual(publicGame.scoreboard, rows);
  assert.equal(publicGame.rounds, 20);
  assert.equal(publicGame.map, 'Warehouse');
  // The first Missions open already has both players' match totals.
  const totals = db.prepare('SELECT totals FROM com_mission_progress WHERE user_id=?');
  assert.equal(JSON.parse(totals.get(a.user.id).totals).values.kills, 13);
  assert.equal(JSON.parse(totals.get(b.user.id).totals).values.kills, 7);
  const track = await api(a, path + '/com/missions?v=2');
  assert.equal(track.missions.find(m => m.id === 'kills').value, 13);
  assert.equal(track.xp, 0);
  assert.equal(result.queues[2].rating, 1047);
  assert.equal((await com(b)).result.outcome, 'loss');
  assert.equal((await com(spectator)).result, null);
  assert.equal(calls.filter(p => p === 'autohost/create').length, 1);
  assert.equal(calls.filter(p => p === 'autohost/control').length, 1);
  await start();
  assert.deepEqual((await com(a)).result, result.result);
  const exit = { action: 'dismissResult', matchId };
  assert.deepEqual((await com(a, { ...exit, matchId: 'stale' })).result, result.result);
  assert.equal((await com(a, exit)).result, null);
  assert.equal((await com(a)).result, null);
  assert.equal((await com(b)).result.delta, -17);
  assert.equal((await com(b, join)).result, null);
  const history = (await api(a, path + '/com/history')).history;
  assert.deepEqual(history, [{ ...summary, team, firstTeam, mode, scoreboard:rows }]);
  db.exec("UPDATE com_history SET summary=json_remove(summary,'$.team','$.firstTeam','$.mode')");
  const legacy = (await api(a, path + '/com/history')).history[0];
  assert.equal(legacy.team, 'W');
  assert.deepEqual(legacy.scoreboard.map(p => [p.team,p.kills]).sort(), [['L',7],['W',13]]);
  assert.ok(history[0].ended > 0);
  assert.deepEqual((await api(spectator, path + '/com/history')).history, []);
});

test('whoever plays above their Elo in a COM party gets more for a win and loses less, the others what they always did', () => {
  const people = [['a',1000,'p'],['a',2000,'p'],['b',2000],['b',2000]].map(([team, rating, party]) => ({ team: team.toUpperCase(), rating, party }));
  const change = (winner, left) => {
    const side = team => people.filter(p => p.team === team).reduce((n, p) => n + p.rating, 0) / 2;
    const value = winValue(side(winner) - side(winner === 'A' ? 'B' : 'A'));
    return eloChanges(people, { winner, value, left });
  };
  assert.deepEqual(change('A'), [32, 30, 30, 30].map((n, i) => i < 2 ? n : -n));
  assert.deepEqual(change('B'), [-1, -2, 2, 2]);
  // Walking out costs everyone on the team the same.
  assert.deepEqual(change('B', true), [-4, -4, 2, 2]);
  // Without a party, or with nobody higher in it, it's the team's.
  delete people[0].party;
  assert.deepEqual(change('A'), [30, 30, -30, -30]);
  // Never worse than without the party: the other team is far below them.
  const strong = [{ team:'A', rating:1500, party:'p' }, { team:'A', rating:2000, party:'p' }, { team:'B', rating:1000 }, { team:'B', rating:1000 }];
  const value = winValue(750), upset = winValue(-750);
  assert.deepEqual(eloChanges(strong, { winner:'A', value }).slice(0, 2), [winValue(500), value]);
  assert.deepEqual(eloChanges(strong, { winner:'B', value: upset }).slice(0, 2), [-winValue(-500), -upset]);
  // Playing well can't turn a small loss into a gain.
  assert.deepEqual([withPerformance(-1, 4), withPerformance(-16, 4), withPerformance(16, -4), withPerformance(0)], [-1, -12, 12, 0]);
});

test('a new COM player’s wins give extra Elo that fades out over ten games, too little to skip a rank', () => {
  const boosts = Array.from({ length: 12 }, (_, played) => eloBoost(played));
  assert.deepEqual(boosts, [30, 27, 24, 21, 18, 15, 12, 9, 6, 3, 0, 0]);
  const total = boosts.reduce((a, b) => a + b), climb = divisionOf(1225).elo - divisionOf(1000).elo;
  assert.ok(total < climb);
  // Ten wins out of ten against their equals is one rank up. Carried by a far stronger friend it's still not two.
  let even = 1000, carried = 1000;
  for (const boost of boosts.slice(0, 10)) {
    even += winValue(0) + boost;
    carried += eloChanges([{ team: 'A', rating: carried, party: 'p', boost }, { team: 'A', rating: 2000, party: 'p' },
      { team: 'B', rating: 2000 }, { team: 'B', rating: 2000 }], { winner: 'A', value: winValue((carried - 2000) / 2) })[0];
  }
  assert.deepEqual([divisionOf(even).title, divisionOf(carried).title], ['Vanguard', 'Vanguard']);
  // Only the winner's own Elo gets it: a defeat costs what it always did, and so does walking out.
  const people = [{ team: 'A', rating: 1000, boost: 30 }, { team: 'B', rating: 1000, boost: 14 }];
  assert.deepEqual(eloChanges(people, { winner: 'A', value: 16 }), [46, -16]);
  assert.deepEqual(eloChanges(people, { winner: 'B', value: 16 }), [-16, 30]);
  assert.deepEqual(eloChanges(people, { winner: 'B', value: 16, left: true }), [-32, 30]);
});

test('the COM new player boost goes by the games played in that mode, and a corrected game keeps the one it had', async t => {
  const { api, com, path, owner, db, people, play } = await moderation(t);
  const [a, b, c, d] = people.slice(1), endpoint = path + '/com/staff/result';
  const rate = db.prepare('INSERT INTO com_ratings VALUES (?,1,1000,?,?)');
  // Games lost count as much as games won.
  for (const [u, wins, losses] of [[a, 0, 9], [b, 5, 4], [c, 10, 0], [d, 0, 10]]) rate.run(u.user.id, wins, losses);
  const queue = async (u, size) => (await com(u)).queues.find(q => q.size === size);
  const winnerOf = (game, players) => players.find(u => game.players.some(p => p.id === u.user.id && p.team === 'A'));
  const tenth = await play([a, b]), won = winnerOf(tenth, [a, b]), lost = won === a ? b : a;
  assert.deepEqual([(await com(won)).result.boost, (await com(lost)).result.boost], [3, undefined]);
  assert.deepEqual([(await queue(won, 1)).rating, (await queue(lost, 1)).rating], [1019, 984]);
  const later = await play([c, d]), settled = winnerOf(later, [c, d]);
  assert.equal((await com(settled)).result.boost, undefined);
  assert.equal((await queue(settled, 1)).rating, 1016);
  // All four are still new to 2v2.
  const pair = await play([a, b, c, d]);
  for (const u of [a, b, c, d]) {
    assert.equal((await queue(u, 2)).rating, pair.players.find(p => p.id === u.user.id).team === 'A' ? 1046 : 984);
  }
  // By now it was their tenth game, not their next one, that a correction is about.
  const same = { matchId: tenth.id, winner: 'A', left: false, scores: [], players: [] };
  for (const change of (await api(owner, endpoint, same)).changes) assert.equal(change.before, change.after);
  const apply = async body => api(owner, endpoint, { ...body, confirm: (await api(owner, endpoint, body)).version });
  await apply({ ...same, winner: 'B' });
  assert.deepEqual([(await queue(won, 1)).rating, (await queue(lost, 1)).rating], [984, 1019]);
  await apply(same);
  assert.deepEqual([(await queue(won, 1)).rating, (await queue(lost, 1)).rating], [1019, 984]);
  // A game from before the boost never gets one.
  db.prepare(`UPDATE com_log SET details=json_remove(details,'$.players[0].boost','$.players[1].boost') WHERE match_id=?`).run(tenth.id);
  assert.deepEqual((await api(owner, endpoint, same)).changes.map(p => p.after - p.before).toSorted((x, y) => x - y), [-3, 0]);
});

test('everyone who played before the COM Elo boost gets all ten games of it, once, and keeps their Elo', async t => {
  const { com, db, people, play, start } = await moderation(t);
  const [a, b] = people.slice(1), queue = async u => (await com(u)).queues.find(q => q.size === 1);
  const rate = db.prepare('INSERT INTO com_ratings VALUES (?,1,1500,?,?)');
  rate.run(a.user.id, 30, 20);
  rate.run(b.user.id, 4, 3);
  db.exec('DROP TABLE com_boost_start'); // A server from before it.
  await start();
  for (const u of [a, b]) assert.equal((await queue(u)).rating, 1500);
  const boosts = [];
  for (let i = 0; i < 3; i++) {
    db.exec('UPDATE com_ratings SET rating=1500');
    const game = await play([a, b]);
    boosts.push((await com([a, b].find(u => game.players.some(p => p.id === u.user.id && p.team === 'A')))).result.boost);
    await start(); // Restarting doesn't hand out another ten.
  }
  assert.deepEqual(boosts, [30, 27, 24]);
});

test('COM staff turn on an Elo and XP boost for everyone, for as long as they choose', async t => {
  const { owner, mod, com, api, path, people, db, play, apply, start } = await moderation(t);
  const [, , , c, d] = people, url = path + '/com/staff', track = path + '/com/missions?v=3';
  const boost = { action: 'boost', elo: 10, xp: 2, minutes: 90 };
  await api(mod, url, boost, 403);
  await apply(owner, mod, { action: 'staff' });
  for (const wrong of [{ elo: 0, xp: 1 }, { elo: 500 }, { elo: '10' }, { xp: 10 }, { minutes: 0 }, { minutes: 1.5 }, { minutes: 43201 }]) {
    await api(mod, url, { ...boost, ...wrong }, 400);
  }
  assert.equal((await com(c)).boost, null);
  const rate = db.prepare('INSERT INTO com_ratings VALUES (?,1,1000,6,6)');
  for (const u of [c, d]) rate.run(u.user.id);
  // Something to claim: ten games won, five of them today's.
  const add = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  for (let i = 0; i < 10; i++) add.run(c.user.id, 'old' + i, Date.now() - 1000 + i, JSON.stringify({ outcome: 'win', size: 1, rating: 1000, delta: 1, kills: 20, assists: 9, damage: 5000 }));
  const read = () => api(c, track), before = await read();
  const claim = body => api(c, track, { action: 'xp', ...body });
  const [first, second] = before.daily;
  assert.equal((await claim({ mission: first.id, day: first.day })).xp, first.xp);

  const on = await api(mod, url, boost);
  assert.deepEqual([on.boost.elo, on.boost.xp, on.boost.until, on.canBoost], [10, 2, Date.now() + 90 * 60_000, true]);
  await start(); // It outlives a server update.
  assert.deepEqual((await com(d)).boost, on.boost);
  const now = await read();
  assert.deepEqual(now.daily.slice(0, 2).map(m => m.xp), [first.xp, 2 * second.xp]); // Claimed ones stay as they were.
  assert.equal(now.missions.find(m => m.id === 'games').xp, 200);
  await claim({ mission: second.id, day: second.day });
  const paid = first.xp + 2 * second.xp + 200;
  assert.equal((await claim({ mission: 'games' })).xp, paid);
  assert.equal((await claim({ mission: 'games' })).xp, paid); // Once.
  // Not on top of their own boost: the higher one counts.
  const boosts = async players => {
    const game = await play(players), won = players.find(u => game.players.some(p => p.id === u.user.id && p.team === 'A'));
    return (await com(won)).result.boost;
  };
  assert.equal(await boosts([c, d]), 10);
  assert.equal(await boosts([owner, mod]), 30);

  assert.equal((await api(mod, url, { action: 'endBoost' })).boost, null);
  await api(mod, url, { action: 'endBoost' });
  assert.equal(await boosts([c, d]), undefined);
  // What was claimed during it stays.
  assert.ok((await read()).xp >= paid);
  await api(mod, url, { ...boost, elo: 0, minutes: 5 });
  assert.equal((await com(c)).boost.xp, 2);
  t.mock.timers.tick(5 * 60_000);
  assert.equal((await com(c)).boost, null);
  const log = (await api(mod, url + '/log?topic=staff')).events.filter(e => /oost/.test(e.kind));
  assert.deepEqual(log.map(e => [e.kind, e.actor.id, e.elo, e.xp, e.minutes]), [['boost', mod.user.id, 0, 2, 5],
    ['endBoost', mod.user.id, undefined, undefined, undefined], ['boost', mod.user.id, 10, 2, 90]]);
});

test('performance compares the entire lobby and preserves the Elo pool and result sign', () => {
  for (const size of [1,2,5]) {
    const stats = new Map(Array.from({ length: 2 * size }, (_, i) =>
      [i, { kills: i*4, damage: 100+i*300, deaths: 10-i, assists: i }]));
    for (const base of [1,2,16,32]) {
      const changes = performanceElo(stats, base);
      assert.deepEqual(changes, performanceElo(new Map([...stats].reverse()), base));
      assert.equal([...changes.values()].reduce((a,b) => a+b), 0);
      assert.ok([...changes.values()].every(n => Number.isInteger(n) && Math.abs(n) <= 4 && Math.abs(n) < base));
      if (base > 1) {
        assert.ok(changes.get(0) < 0);
        assert.ok(changes.get(2*size-1) > 0);
      }
    }
  }
  const same = { kills: 9, deaths: 5, damage: 850, assists: 2 };
  const pair = other => performanceElo(new Map([[1,same],[2,other]]), 16);
  assert.equal(pair({ ...same, deaths: null }), null);
  assert.equal(pair(same).get(1), 0);
  assert.equal(pair({ ...same, damage: null }).get(1), 0);
  assert.ok(pair({ ...same, damage: 0 }).get(1) > 0);
  assert.ok(pair({ ...same, assists: 0 }).get(1) > 0);
  assert.ok(pair({ ...same, deaths: 0 }).get(1) < 0);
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
    if (url.endsWith('servers')) return Response.json({ 8: { name: 'DE-1', status: 'online' } });
    return new Response(null, { status: 403 });
  } });
  const { api, fill, path, com, start } = await fixture(t, true, cops);
  const [a, b] = await fill(2);
  for (const [user, name] of [[a, 'A'], [b, 'B']]) {
    await api(user, path + '/com/player', { name });
    await com(user, { action: 'join', size: 1 });
  }
  await acceptAndVote(com,[a,b]);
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
  await acceptAndVote(com,[a,b]);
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
        assert.equal(details.game_mode_id, 15775);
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
    await acceptAndVote(f.com,[a,b]);
  };
  await join();
  const advance = async seconds => {
    for (let n = 0; n < seconds; n += 5) {
      t.mock.timers.tick(5000);
      await turns();
    }
  };
  return { ...f, host, cops, a, b, advance, join, closed };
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

test('a COM match only counts once everyone has been in the room together for a while', async t => {
  const { host, a, b, advance, com } = await hostedGame(t);
  Object.assign(host, { match_started_at: 1, round: 3, scores: [1, 1] }); // Critical Ops plays on without them.
  // Everyone was there at some point, but never at the same time.
  host.players = [{ user_id: 2 }];
  await advance(5);
  host.players = [{ user_id: 1 }];
  await advance(60);
  assert.equal((await com(a)).match.joinSeconds, 235);
  // Together, but only for a moment.
  host.players = [{ user_id: 1 }, { user_id: 2 }];
  await advance(20);
  host.players = [{ user_id: 1 }, { user_id: 2, left_match: true }];
  await advance(30);
  const { match } = await com(a);
  assert.equal(match.joinSeconds, 185);
  assert.ok(match.closeVote);
  assert.equal(match.players.find(p => p.id === b.user.id).joined, false);
  // Back in time: from half a minute together it's a match, also after someone disconnects.
  host.players = [{ user_id: 1 }, { user_id: 2 }];
  await advance(30);
  assert.equal((await com(a)).match.joinSeconds, 155);
  await advance(5);
  assert.equal((await com(a)).match.joinSeconds, null);
  host.players = [{ user_id: 1 }];
  await advance(15);
  assert.deepEqual([(await com(b)).match.joinSeconds, (await com(b)).match.closeVote], [null, null]);
});

test('whoever joins a COM room and leaves before the match counts is a no-show, also after a restart', async t => {
  const { host, a, b, advance, com, start } = await hostedGame(t);
  host.players = [{ user_id: 1 }, { user_id: 2 }];
  await advance(15);
  host.players = [{ user_id: 1 }];
  await advance(100);
  await start();
  await advance(185);
  const stayed = await com(a), left = await com(b);
  assert.deepEqual([stayed.result.outcome, stayed.cooldown, stayed.queues[2].rating], ['void', 0, 1000]);
  assert.deepEqual([left.result.outcome, left.cooldown, left.queues[2].rating], ['missed', 300, 900]);
});

test('a COM room is not a no-show’s for whoever only just dropped out, and a late arrival is in time', async t => {
  const { host, a, b, advance, com, join } = await hostedGame(t);
  host.players = [{ user_id: 2 }];
  await advance(260);
  host.players = [{ user_id: 1 }];
  await advance(40);
  for (const p of [a, b]) {
    const { result, cooldown, queues } = await com(p);
    assert.deepEqual([result.outcome, cooldown, queues[2].rating], ['void', 0, 1000]);
  }
  await join();
  await advance(290);
  host.players = [{ user_id: 1 }, { user_id: 2 }];
  await advance(10);
  assert.equal((await com(a)).match.joinSeconds, null);
});

// Everyone in the room for long enough that the match counts.
const together = 35;

// Both players in the room, some rounds in.
async function startedGame(t) {
  const game = await hostedGame(t);
  const { host, advance } = game;
  const one = { user_id: 1, team: 0, kills: 4, deaths: 2, assists: 0, damage_dealt: 500, left_match: false };
  const two = { user_id: 2, team: 1, kills: 2, deaths: 4, assists: 1, damage_dealt: 300, left_match: false };
  Object.assign(host, { match_started_at: 1, round: 7, scores: [4, 2], players: [one, two] });
  await advance(together);
  return { ...game, one, two };
}

test('COM Friends shows the score of a game everyone joined, their own team first', async t => {
  const { db, host, a, b, advance, api, path, one, two } = await startedGame(t);
  const befriend = db.prepare('INSERT INTO friends(user_id,friend_id,created_at) VALUES (?,?,0)');
  befriend.run(a.user.id, b.user.id);
  befriend.run(b.user.id, a.user.id);
  const friend = async u => (await api(u, path + '/com/friends')).friends[0];
  assert.deepEqual([(await friend(b)).activity, (await friend(b)).score], ['match', [4, 2]]);
  assert.deepEqual((await friend(a)).score, [2, 4]);
  // The host can number the teams from one, in either order.
  Object.assign(host, { scores: [5, 6], players: [{ ...one, team: 2 }, { ...two, team: 1 }] });
  await advance(5);
  assert.deepEqual([(await friend(b)).score, (await friend(a)).score], [[6, 5], [5, 6]]);
  host.scores = [];
  await advance(5);
  assert.equal((await friend(b)).score, undefined);
  // Before everyone has joined there's no game to follow.
  host.scores = [5, 6];
  db.exec('UPDATE com_attendance SET full=0');
  assert.deepEqual([(await friend(b)).activity, (await friend(b)).score], ['match', undefined]);
});

test('COM scores a walkout after two minutes: double Elo and a timeout for whoever left, the win for whoever stayed', async t => {
  const { host, a, b, one, two, advance, com, join, closed, api, path, db, start } = await startedGame(t);
  const { match } = await com(a);
  assert.equal(match.walkout, null);
  host.players = [one];
  await advance(5);
  const gone = match.team === 'A' ? 'B' : 'A';
  assert.deepEqual((await com(a)).match.walkout, { team: gone, seconds: 120 });
  await advance(60);
  // Back in time: nothing happened, and the next time starts over.
  host.players = [one, two];
  await advance(5);
  assert.equal((await com(b)).match.walkout, null);
  host.players = [one];
  await advance(60);
  await start(); // A server update in between doesn't forget it.
  await advance(60);
  assert.equal((await com(a)).match.walkout.seconds, 5);
  await advance(5);
  assert.deepEqual([...new Set(closed)], [1]); // Both test servers are still polling.
  const won = await com(a), left = await com(b);
  assert.equal(won.result.outcome, 'win');
  assert.equal(won.result.left, true);
  assert.equal(won.result.delta, 46);
  assert.equal(won.result.performance, undefined);
  assert.equal(won.cooldown, 0);
  assert.deepEqual([won.queues[2].rating, won.queues[2].wins, won.queues[2].losses], [1046, 1, 0]);
  assert.equal(left.result.outcome, 'loss');
  assert.equal(left.result.left, true);
  assert.equal(left.result.delta, -32);
  assert.deepEqual([left.queues[2].rating, left.queues[2].wins, left.queues[2].losses], [968, 0, 1]);
  assert.equal(left.cooldown, 300);
  assert.equal(left.timeoutReason, 'left');
  await com(b, { action: 'join', size: 1 }, 409);
  // The game so far, though the host forgot about whoever left.
  assert.deepEqual(left.result.scores, [4, 2]);
  assert.equal(left.result.firstTeam, match.team);
  assert.deepEqual(left.result.scoreboard.find(p => p.id === b.user.id), { id: b.user.id, username: b.user.username, gameName: 'Second',
    team: gone, rating: 968, delta: -32, kills: 2, deaths: 4, assists: 1, damage: 300 });
  assert.equal((await api(a, path + '/com/profiles/' + b.user.id)).history[0].left, true);
  const log = kind => JSON.parse(db.prepare('SELECT details FROM com_log WHERE kind=? ORDER BY id DESC').get(kind).details);
  assert.deepEqual([log('ended').why, log('ended').winner, log('ended').left], ['won', match.team, gone]);
  assert.equal(log('missed').left, true);
  // Staff can lift it, and the next one lasts longer.
  const review = { action: 'lift', target: b.user.id, reason: 'other' };
  const { version } = await api(a, path + '/com/admin', review);
  await api(a, path + '/com/admin', { ...review, confirm: version });
  assert.equal((await com(b)).cooldown, 0);
  host.players = [one, two];
  await join();
  await advance(together);
  host.players = [one];
  await advance(125);
  assert.equal((await com(b)).cooldown, 900);
});

test('COM gives the win to whoever stayed longest when the room closes before the two minutes', async t => {
  const { host, a, b, one, advance, com } = await startedGame(t);
  host.players = [one];
  await advance(15);
  Object.assign(host, { status: 'ended', players: [], scores: [], match_started_at: null, room: { code: null, has_password: true } });
  await advance(5);
  assert.equal((await com(a)).result.delta, 46);
  assert.equal((await com(b)).result.delta, -32);
  assert.deepEqual((await com(b)).result.scores, [4, 2]);
  assert.equal((await com(b)).roomNotice, undefined);
});

test('COM blames nobody when everyone drops out at once, or while the host is out of reach', async t => {
  const { host, a, b, one, two, advance, com, join } = await startedGame(t);
  host.players = [one];
  await advance(5);
  Object.assign(host, { status: 'ended', players: [] });
  await advance(5);
  for (const p of [a, b]) {
    const status = await com(p);
    assert.equal(status.result.outcome, 'failed');
    assert.equal(status.queues[2].rating, 1000);
    assert.equal(status.cooldown, 0);
  }
  Object.assign(host, { status: 'open', players: [one, two] });
  await join();
  await advance(together);
  host.players = [one];
  await advance(60);
  host.player_count = 9; // Snapshots that don't add up.
  await advance(60);
  assert.equal((await com(a)).match.walkout, null);
  host.player_count = 1;
  await advance(5);
  assert.equal((await com(a)).match.walkout.seconds, 120);
});

test('COM goes by who left in a finished match, whatever team Critical Ops names the winner', async t => {
  const { host, a, b, one, two, advance, com } = await startedGame(t);
  host.results = [{ ended_at: 100, winning_team: 1, rounds_played: 6, scores: [4, 2],
    players: [one, { ...two, left_match: true, leave_reason: 'Left' }] }];
  await advance(5);
  assert.equal((await com(a)).result.delta, 46);
  assert.equal((await com(b)).result.delta, -32);
  assert.equal((await com(b)).result.rounds, 6);
  assert.equal((await com(b)).cooldown, 300);
});

test('COM 2v2 goes on when one player leaves, and only a whole team gone loses double', async t => {
  const room = ids => ids.map(user_id => ({ user_id, team: user_id % 2, kills: user_id, deaths: 1, assists: 0, damage_dealt: 100 }));
  const host = { id: 51, status: 'open', players: room([1, 2, 3, 4]), match_started_at: 1, room: { code: 'DUO', has_password: true } };
  const cops = { routes() {}, lookUp: async name => ({ name, id: Number(name) }),
    hosting: { createRoom: async () => host, poll: async () => [host], close: async () => {}, addOwner: async () => {} } };
  const { api, com, fill, path } = await fixture(t, true, cops);
  const people = await fill(4);
  for (const [i, p] of people.entries()) {
    await api(p, path + '/com/player', { name: String(i + 1) });
    await com(p, { action: 'join', size: 2 });
  }
  const match = await acceptAndVote(com, people);
  const teamOf = p => match.players.find(x => x.id === p.user.id).team;
  const idsOf = team => people.flatMap((p, i) => teamOf(p) === team ? [i + 1] : []);
  const advance = async seconds => {
    for (let n = 0; n < seconds; n += 5) {
      t.mock.timers.tick(5000);
      await turns();
    }
  };
  await advance(together);
  host.players = room([...idsOf('A'), idsOf('B')[0]]);
  await advance(300);
  assert.equal((await com(people[0])).match.walkout, null);
  // One of the winners being away at the end doesn't matter.
  host.players = room([idsOf('A')[0]]);
  await advance(125);
  for (const p of people) {
    const { result, cooldown } = await com(p);
    assert.deepEqual([result.delta, cooldown], teamOf(p) === 'A' ? [46, 0] : [-32, 300]);
  }
});

test('being players short gives more for a win and takes less for a defeat, never for whoever walked out', () => {
  assert.deepEqual([0, 0.5, 1, 1.5, 4].map(shortShare), [0, 0.25, 0.5, 0.75, 0.75]);
  const people = [{ team: 'A', rating: 1000, short: 0.5, boost: 30 }, { team: 'A', rating: 1000 }, { team: 'B', rating: 1000 }];
  assert.deepEqual(eloChanges(people, { winner: 'A', value: 16 }), [54, 46 - 30, -16]);
  assert.deepEqual(eloChanges(people, { winner: 'B', value: 16 }), [-8, -16, 16]);
  assert.deepEqual(eloChanges(people, { winner: 'B', value: 16, left: true }), [-32, -32, 16]);
  // Whoever left for good loses double or wins nothing, boost or party or not.
  const quit = people.map((p, i) => i ? p : { ...p, party: 'p', leaver: true });
  assert.deepEqual(eloChanges(quit, { winner: 'A', value: 16 }), [0, 16, -16]);
  assert.deepEqual(eloChanges(quit, { winner: 'B', value: 16 }), [-32, -16, 16]);
  // Nobody in a party gets it, whoever it was that left.
  const party = people.map(p => p.team === 'A' ? { ...p, party: 'p' } : p);
  for (const winner of ['A', 'B']) {
    assert.deepEqual(eloChanges(party, { winner, value: 16 }), eloChanges(party.map(p => ({ ...p, short: 0 })), { winner, value: 16 }));
  }
  // A defeat always costs something.
  assert.equal(eloChanges(people, { winner: 'B', value: 1 })[0], -1);
});

for (const wins of [true, false]) {
  test(`COM 5v5 gives the team that played on short-handed Elo after a ${wins ? 'win' : 'defeat'}, and penalises whoever left`, async t => {
    const all = Array.from({ length: 10 }, (_, i) => i + 1);
    let teams;
    const row = id => ({ user_id: id, team: teams ? Number(teams.B.includes(id)) : id % 2, kills: 5, deaths: 5, assists: 1, damage_dealt: 100 });
    const host = { id: 61, status: 'open', players: [], match_started_at: 1, room: { code: 'FIVE', has_password: true } };
    const cops = { routes() {}, lookUp: async name => ({ name, id: Number(name) }),
      hosting: { createRoom: async () => host, poll: async () => [host], close: async () => {}, addOwner: async () => {} } };
    const { api, com, fill, path, owner, start, db } = await fixture(t, true, cops);
    const people = await fill(10);
    for (const [i, p] of people.entries()) await api(p, path + '/com/player', { name: String(i + 1) });
    // The first two are in a party, everyone else is on their own.
    await com(people[0], { action: 'invite', other: people[1].user.id });
    await com(people[1], { action: 'accept', other: people[0].user.id });
    for (const p of people.toSpliced(1, 1)) await com(p, { action: 'join', size: 5 });
    const match = await acceptAndVote(com, people);
    const idsOf = team => people.flatMap((p, i) => match.players.find(x => x.id === p.user.id).team === team ? [i + 1] : []);
    teams = { A: idsOf('A'), B: idsOf('B') };
    // The party's team is the one that gets short, as [A].
    if (teams.B.includes(1)) teams = { A: teams.B, B: teams.A };
    const short = match.players.find(p => p.id === people[0].user.id).team;
    const advance = async seconds => {
      for (let n = 0; n < seconds; n += 5) {
        t.mock.timers.tick(5000);
        await turns();
      }
    };
    const room = gone => { host.players = all.filter(id => !gone.includes(id)).map(row); };
    const [leaver, brief] = teams.A.filter(id => id > 2);
    room([]);
    await advance(5);
    await advance(290);
    // One of each team gone: nobody is short of the other.
    room([brief, teams.B[0]]);
    await advance(10);
    room([leaver]);
    await advance(150);
    await start(); // A server update in between doesn't forget it.
    await advance(150);
    host.results = [{ ended_at: 100, winning_team: wins ? 0 : 1, rounds_played: 6, scores: [4, 2],
      // Whoever was removed didn't leave, and a drop just before the end is no reason for a penalty.
      players: all.map(id => ({ ...row(id), left_match: [leaver, teams.B[0], teams.B[1]].includes(id),
        leave_reason: id === teams.B[1] ? 'Kicked' : id === leaver ? 'Left' : 'Timeout' })) }];
    await advance(5);
    // Half of the game a player short: a quarter of the 16 a win between equal teams is worth.
    for (const [i, p] of people.entries()) {
      const { result, cooldown, timeoutReason } = await com(p), inA = teams.A.includes(i + 1), helped = inA && i > 1 && i + 1 !== leaver;
      const won = inA === wins;
      if (i + 1 === leaver) {
        assert.deepEqual([result.outcome, result.delta, result.leaver, result.boost, result.performance, result.shortBonus],
          [won ? 'win' : 'loss', won ? 0 : -32, true, undefined, undefined, undefined]);
        assert.deepEqual([cooldown, timeoutReason], [300, 'left']);
        assert.equal((await api(p, path + '/com/history')).history[0].leaver, true);
        continue;
      }
      assert.deepEqual([cooldown, result.leaver], [0, undefined]);
      assert.deepEqual([result.outcome, result.delta, result.shortBonus],
        [won ? 'win' : 'loss', (won ? 46 : -16) + (helped ? 4 : 0), helped ? 4 : undefined]);
    }
    // Correcting it to the same result changes nothing, so the bonus is kept.
    const same = { matchId: match.id, winner: wins ? short : short === 'A' ? 'B' : 'A', left: false, scores: [], players: [] };
    for (const c of (await api(owner, path + '/com/staff/result', same)).changes) assert.equal(c.before, c.after);
    // Corrected to the other result, whoever left still left.
    const quitter = people[leaver - 1], other = { ...same, winner: same.winner === 'A' ? 'B' : 'A' };
    const { version, changes } = await api(owner, path + '/com/staff/result', other);
    assert.equal(changes.find(c => c.id === quitter.user.id).after, wins ? 968 : 1000);
    await api(owner, path + '/com/staff/result', { ...other, confirm: version });
    assert.equal((await com(quitter)).cooldown, 300);
    // Reverting the game takes the timeout back too.
    const revert = { action: 'revert', target: quitter.user.id, matchId: match.id, reason: 'other' };
    const review = await api(owner, path + '/com/admin', revert);
    await api(owner, path + '/com/admin', { ...revert, confirm: review.version });
    assert.equal((await com(quitter)).cooldown, 0);
    assert.equal(db.prepare('SELECT 1 FROM com_penalties WHERE user_id=?').get(quitter.user.id), undefined);
  });
}

test('only a whole team gone counts as a walkout, and never one that was removed', () => {
  const roster = [1, 2, 3, 4].map(game_id => ({ game_id, team: game_id <= 2 ? 'A' : 'B' }));
  const gone = (ids, leave_reason = 'Left') => teamGone({ players: roster.map(p => ({ user_id: p.game_id,
    ...(ids.includes(p.game_id) ? { left_match: true, leave_reason } : { left_match: false, leave_reason: null }) })) }, roster);
  assert.equal(gone([]), null);
  assert.equal(gone([1]), null);
  assert.equal(gone([1, 3]), null);
  assert.equal(gone([1, 2]), 'A');
  assert.equal(gone([1, 2, 3], 'Timeout'), 'A');
  assert.equal(gone([3, 4], 'AFK'), 'B');
  assert.equal(gone([1, 2, 3, 4]), 'both');
  for (const reason of ['Kicked', 'Banned', 'PingLimit']) assert.equal(gone([3, 4], reason), null);
  assert.equal(teamGone({ players: [] }, roster), null);
  assert.equal(teamGone(null, roster), null);
});

test('a room that closed on a cheater’s ban says so to the others, and changes nobody’s Elo', async t => {
  const { host, cops, a, b, one, two, advance, com, join, db, api, path } = await startedGame(t);
  const asked = [];
  let banned = [];
  cops.hosting.hackers = async ids => {
    asked.push(ids);
    if (!banned) throw new Error('down');
    return banned;
  };
  const again = async () => {
    Object.assign(host, { status: 'open', players: [one, two], results: [] });
    await join();
    await advance(5);
  };
  const ended = () => JSON.parse(db.prepare("SELECT details FROM com_log WHERE kind='ended' ORDER BY id DESC").get().details);

  // Banned by Critical Ops, which closes the room.
  banned = [2];
  Object.assign(host, { status: 'ended', players: [] });
  await advance(5);
  assert.deepEqual(asked[0], [1, 2]);
  const honest = await com(a), cheater = await com(b);
  assert.deepEqual([honest.result.outcome, honest.result.cheater, honest.result.delta], ['void', true, 0]);
  assert.equal(honest.roomNotice, undefined);
  assert.deepEqual([cheater.result.outcome, cheater.result.cheater], ['void', undefined]);
  for (const { queues } of [honest, cheater]) assert.deepEqual([queues[2].rating, queues[2].wins, queues[2].losses], [1000, 0, 0]);
  assert.deepEqual([ended().why, ended().cheater], ['hacking', b.user.id]);
  // Nobody is told who it was.
  assert.ok(!JSON.stringify(honest.result).includes(b.user.id));
  assert.equal((await api(a, path + '/com/history')).history[0].cheater, true);

  // The same when the game stops the match without a winner.
  await again();
  host.results = [{ ended_at: 100, winning_team: -1, rounds_played: 6, scores: [4, 2],
    players: [one, { ...two, left_match: true, leave_reason: 'Banned' }] }];
  await advance(5);
  assert.equal((await com(a)).result.cheater, true);

  // No ban for hacking, or no answer: a room that failed, as ever.
  for (banned of [[], null]) {
    await again();
    Object.assign(host, { status: 'ended', players: [] });
    await advance(5);
    const { result, roomNotice } = await com(a);
    assert.deepEqual([result.outcome, result.cheater], ['failed', undefined]);
    assert.ok(roomNotice);
  }

  // A game with a winner counts, and isn't looked into.
  await again();
  const before = asked.length;
  banned = [2];
  host.results = [{ ended_at: 100, winning_team: 0, rounds_played: 6, scores: [4, 2], players: [one, two] }];
  await advance(5);
  assert.deepEqual([(await com(a)).result.outcome, (await com(a)).result.cheater], ['win', undefined]);
  assert.equal(asked.length, before);
});

test('a COM admin’s ban for cheating closes the live game as a cheater’s, any other ban doesn’t', async t => {
  for (const reason of ['cheating', 'griefing']) {
    const { a, b, com, api, path, db } = await startedGame(t);
    const ban = { action: 'ban', target: b.user.id, reason, reverse: false };
    const { version } = await api(a, path + '/com/admin', ban);
    await api(a, path + '/com/admin', { ...ban, confirm: version });
    const { result } = await com(a);
    assert.deepEqual([result.outcome, result.cheater], ['void', reason === 'cheating' ? true : undefined]);
    assert.equal(JSON.parse(db.prepare("SELECT details FROM com_log WHERE kind='ended'").get().details).why, 'banned');
    // Not to the banned player, should they ever be let back in.
    assert.equal(JSON.parse(db.prepare('SELECT summary FROM com_results WHERE user_id=?').get(b.user.id).summary).cheater, undefined);
  }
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
        assert.equal(details.game_mode_id, 18850);
        return host;
      },
      poll: async () => [host],
      close: async () => {},
      addOwner: async () => {},
    },
  };
  const { owner, com, api, fill, start, path } = await fixture(t, true, cops);
  const squad = (await fill(5)).slice(1);
  for (const [i, p] of squad.entries()) {
    await api(p, path + '/com/player', { name: 'player' + (i + 1) });
    await com(p, { action: 'join', size: 2 });
  }
  await acceptAndVote(com,squad);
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
    await turns();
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

for (const size of [1, 2, 5]) test(`COM ${size}v${size} ${size > 1 ? 'makes one player per team an owner of the room, so they can restart it' : 'has no room owners'}`, async t => {
  const host = { id: 31, status: 'pending', players: [], room: { code: null, has_password: true } };
  const asked = [];
  let refuse = true;
  const cops = {
    routes() {},
    lookUp: async name => ({ name, id: Number(name) }),
    hosting: {
      createRoom: async () => host,
      poll: async () => [host],
      close: async () => {},
      addOwner: async (id, player) => {
        asked.push([id, player]);
        if (refuse) throw Object.assign(new Error('Not open yet'), { status: 404 });
      },
    },
  };
  t.mock.method(console, 'warn', () => {});
  const { api, com, fill, path } = await fixture(t, true, cops);
  const people = await fill(size * 2);
  for (const [i, p] of people.entries()) {
    await api(p, path + '/com/player', { name: String(i + 1) });
    await com(p, { action: 'join', size });
  }
  await acceptAndVote(com, people);
  const tick = async () => {
    t.mock.timers.tick(5000);
    await turns();
  };
  await tick();
  assert.deepEqual(asked, []); // The room isn't open yet.
  Object.assign(host, { status: 'open', room: { code: 'OWN', has_password: true },
    players: people.map((_, i) => ({ user_id: i + 1 })) });
  await tick();
  const { match } = await com(people[0]);
  const captains = match.players.filter(p => p.captain);
  assert.deepEqual(captains.map(p => p.team), ['A', 'B']);
  const expected = size === 1 ? []
    : captains.map(p => [31, people.findIndex(u => u.user.id === p.id) + 1]).sort((a, b) => a[1] - b[1]);
  const sorted = () => asked.splice(0).sort((a, b) => a[1] - b[1]);
  assert.deepEqual(sorted(), expected);
  refuse = false;
  await tick();
  assert.deepEqual(sorted(), expected); // Refused the first time, so asked once more.
  await tick();
  assert.deepEqual(asked, []);
  // A restart by an owner starts the score over and keeps the match going.
  Object.assign(host, { match_started_at: 1, round: 4, scores: [3, 1] });
  await tick();
  assert.deepEqual((await com(people[0])).match.scores, [3, 1]);
  Object.assign(host, { match_started_at: 2, round: 0, scores: [0, 0] });
  await tick();
  const after = (await com(people[0])).match;
  assert.equal(after.id, match.id);
  assert.deepEqual(after.scores, [0, 0]);
  assert.deepEqual(asked, []);
});

test('COM stops asking for a room owner Critical Ops keeps refusing, and the match goes on', async t => {
  const host = { id: 32, status: 'open', players: [1, 2, 3, 4].map(user_id => ({ user_id })), room: { code: 'OWN', has_password: true } };
  let asked = 0;
  const cops = {
    routes() {},
    lookUp: async name => ({ name, id: Number(name) }),
    hosting: {
      createRoom: async () => host, poll: async () => [host], close: async () => {},
      addOwner: async () => { asked++; throw Object.assign(new Error('No'), { status: 400 }); },
    },
  };
  t.mock.method(console, 'warn', () => {});
  const { api, com, fill, path } = await fixture(t, true, cops);
  const people = await fill(4);
  for (const [i, p] of people.entries()) {
    await api(p, path + '/com/player', { name: String(i + 1) });
    await com(p, { action: 'join', size: 2 });
  }
  await acceptAndVote(com, people);
  for (let i = 0; i < 20; i++) {
    t.mock.timers.tick(5000);
    await turns();
  }
  assert.equal(asked, 20); // Ten times for each of the two.
  assert.equal((await com(people[0])).match.lobby, 'OWN');
});

for (const size of [1,2,5]) test(`COM ${size}v${size} needs independent team majorities to close a map`, async t => {
  const { com, fill, db, start } = await fixture(t);
  const people = await fill(size*2 + 1), observer = people.pop();
  for (const p of people) await com(p, {action:'join', size});
  const match = await acceptAndVote(com,people);
  const side = team => match.players.filter(p => p.team===team).map(p=> people.find(u=>u.user.id===p.id));
  const a = side('A'), b = side('B'), needed = Math.floor(size/2)+1;
  const yes = {action:'closeMap',matchId:match.id,vote:true};
  await com(observer,yes,409);
  await com(a[0],yes);
  assert.equal((await com(a[0],yes)).match.closeVote.a,1);
  assert.equal((await com(a[0],{...yes,vote:false})).match.closeVote.a,0);
  for (const p of a) await com(p,yes);
  await start();
  for (const p of b.slice(0,needed-1)) await com(p,yes);
  assert.deepEqual((await com(a[0])).match.closeVote,{a:size,b:needed-1,voted:true,passed:false,needed});
  await com(b[needed-1],yes);
  assert.equal((await com(a[0])).match, undefined);
  for (const table of ['com_ratings','com_penalties','com_matches','com_close_votes']) {
    assert.equal(db.prepare('SELECT count(*) n FROM '+table).get().n,0);
  }
});

test('host checks attendance before honoring a vote and closes agreed rooms exactly once', async t => {
  const { a,b,com,join,closed,advance,host } = await hostedGame(t);
  const close = async () => {
    const matchId = (await com(a)).match.id;
    await com(a,{action:'closeMap',matchId,vote:true});
    await com(b,{action:'closeMap',matchId,vote:true});
    await advance(5);
    return matchId;
  };
  host.match_started_at = 1;
  host.round = 1;
  host.players = [];
  host.scores = [0,0];
  await advance(5);
  assert.ok((await com(a)).match.closeVote);
  host.players = [{ user_id: 1 }];
  await advance(5);
  assert.ok((await com(b)).match.closeVote);
  await close();
  assert.deepEqual(closed,[1]);
  assert.equal((await com(b)).result.outcome,'void');
  await join();
  host.players.push({ user_id: 2 }); // Last player arrives between the ballot and the poll.
  const matchId = await close();
  await advance(30);
  host.players.pop();
  await advance(5);
  assert.deepEqual(closed,[1]);
  assert.equal((await com(a)).match.closeVote,null);
  await com(b,{action:'cancel',matchId},409);
  await com(a,{action:'closeMap',matchId,vote:true},409);
});

async function moderation(t) {
  const f = await fixture(t);
  const people = await f.fill(5);
  const [owner,mod,other] = people;
  const endpoint = f.path + '/com/admin';
  const review = (actor, target, body, status) => f.api(actor,endpoint,{target:target.user.id,...body},status);
  async function apply(actor,target,body) {
    const preview = await review(actor,target,body);
    assert.ok(preview.version);
    assert.equal((await review(actor,target,{...body,confirm:preview.version})).applied,true);
    return preview;
  }
  async function play(players) {
    for (const p of players) await f.com(p,{action:'join',size:players.length/2});
    const game = await acceptAndVote(f.com,players);
    for (const side of ['A','B']) {
      const captain = game.players.find(p=>p.team===side && p.captain);
      const u = players.find(p=>p.user.id===captain.id);
      if (side==='A') await f.com(u,{action:'lobby',matchId:game.id,lobby:'Game'});
      await f.com(u,{action:'vote',matchId:game.id,vote:'A'});
    }
    return game;
  }
  return {...f,people,owner,mod,other,review,apply,play};
}

test('COM owner delegates admin, protects other admins and stops a timed-out party from requeueing', async t => {
  const {owner,mod,other,com,review,apply,api,path,start} = await moderation(t);
  const grant = {action:'grant'};
  const timeout = {action:'timeout',minutes:15,reason:'toxicity'};
  await review(mod,other,timeout,403);
  await apply(owner,mod,grant);
  await start();
  assert.equal((await com(mod)).isAdmin,true);
  await review(mod,other,grant,403);
  await review(mod,owner,timeout,403);
  await review(mod,mod,timeout,403);
  await review(mod,other,{...timeout,minutes:-1},400);
  await review(mod,other,{...timeout,reason:'junk'},400);
  await com(owner,{action:'invite',other:other.user.id});
  await com(other,{action:'accept',other:owner.user.id});
  await com(owner,{action:'join',size:2});
  await apply(mod,other,timeout);
  assert.equal((await com(owner)).queued,null);
  assert.equal((await com(other)).cooldown,900);
  await com(owner,{action:'join',size:2},409);
  await apply(mod,other,{action:'lift',reason:'correction'});
  assert.equal((await com(other)).cooldown,0);
  await apply(owner,mod,{action:'revoke'});
  await review(mod,other,timeout,403);
  await apply(owner,mod,grant);
  await api(mod,path+'/leave',{});
  assert.equal((await api(owner,path)).group.members.some(m=>m.id===mod.user.id),false);
  await review(mod,other,timeout,404);
});

test('COM staff only handle queue timeouts and reports, below admins, and only the owner gives the role', async t => {
  const {owner,mod,other,people,com,review,apply,api,path,db,start,play} = await moderation(t);
  const [, , ,d,e] = people;
  const staff = {action:'staff'}, grant = {action:'grant'}, revoke = {action:'revoke'};
  const timeout = {action:'timeout',minutes:15,reason:'toxicity'}, lift = {action:'lift',reason:'correction'};
  const roles = async u => { const s = await com(u); return [s.isAdmin,s.isStaff,s.canReview]; };
  const game = await play([other,d]);
  await api(other,path+'/com/reports',{target:d.user.id,game:game.id,proof:'Clip'});
  assert.deepEqual(await roles(mod),[false,false,false]);
  await review(owner,mod,revoke,409);
  await apply(owner,mod,staff);
  await apply(owner,e,grant);
  await start();
  assert.deepEqual(await roles(mod),[false,true,true]);
  await review(owner,mod,staff,409);
  assert.equal((await review(owner,mod,{action:'inspect'})).role,'staff');
  // What staff can do.
  assert.equal((await review(mod,other,{action:'inspect'})).role,null);
  await apply(mod,other,timeout);
  assert.equal((await com(other)).cooldown,900);
  await apply(mod,other,lift);
  assert.equal((await com(other)).cooldown,0);
  const {tickets} = await api(mod,path+'/com/tickets',{});
  assert.equal(tickets.length,1);
  assert.equal((await api(mod,path+'/com/tickets',{close:tickets[0].id})).tickets.length,0);
  const [a,b] = people.slice(3), live = path+'/com/staff';
  for (const u of [a,b]) await com(u,{action:'join',size:1});
  const open = await acceptAndVote(com,[a,b]);
  const view = await api(mod,live,{action:'join',matchId:open.id});
  assert.equal(view.canClose,false);
  await api(mod,'channels/'+open.id+'/messages');
  await api(mod,live,{action:'close',matchId:open.id,reason:'other'},403);
  assert.equal((await api(owner,live,{action:'close',matchId:open.id,reason:'other'})).canClose,true);
  assert.equal((await api(mod,live+'/log?topic=staff')).events.filter(x=>x.kind==='staff').length,1);
  // What only admins or the owner can.
  const adminOnly = [{action:'ban',reverse:false,reason:'cheating'},{action:'elo',size:1,rating:2000,reason:'correction'},
    {action:'revert',matchId:game.id,reason:'other'}];
  for (const body of [...adminOnly,staff,grant,revoke]) await review(mod,other,body,403);
  await review(mod,mod,adminOnly[1],403);
  await com(mod,{action:'setMatchmaking',enabled:false},403);
  for (const target of [owner,e,mod]) await review(mod,target,timeout,403);
  await apply(owner,d,staff);
  await review(mod,d,timeout,403);
  // Admins manage staff, but not who is staff.
  await apply(e,mod,timeout);
  await apply(e,mod,lift);
  for (const body of [staff,grant]) await review(e,other,body,403);
  await review(e,mod,revoke,403);
  // One role at a time.
  await apply(owner,mod,grant);
  assert.deepEqual(await roles(mod),[true,false,true]);
  await apply(owner,mod,staff);
  assert.deepEqual(await roles(mod),[false,true,true]);
  await review(mod,other,adminOnly[0],403);
  await apply(owner,mod,revoke);
  assert.deepEqual(await roles(mod),[false,false,false]);
  await review(mod,other,timeout,403);
  await api(mod,live,null,403);
  assert.equal((await api(owner,live+'/log?topic=staff')).events[0].role,'staff');
  await api(d,path+'/leave',{});
  assert.equal(db.prepare('SELECT count(*) n FROM com_staff').get().n,0);
});

test('COM admins review changes, reverse a single game once, ban with all remaining games across modes and keep unrelated Elo', async t => {
  const {owner,mod,other,people,com,review,apply,api,path,db,play,group} = await moderation(t);
  const [, , ,d,e] = people;
  await apply(owner,mod,{action:'grant'});
  const first = await play([other,d]);
  await play([other,d,e,owner]);
  const changes = {action:'ban',reverse:true,reason:'cheating'};
  const preview = await review(mod,other,changes);
  assert.equal(preview.games,2);
  assert.equal(preview.changes.length,6);
  assert.equal((await review(mod,other,{action:'inspect'})).games.length,2);
  const undo = {action:'revert',matchId:first.id,reason:'griefing'};
  await review(mod,e,undo,409);
  await apply(mod,other,undo);
  await review(mod,other,undo,409);
  await review(mod,other,{...changes,confirm:preview.version},409);
  assert.equal((await com(d)).queues[2].rating,1000);
  assert.equal((await com(d)).queues[2].wins+(await com(d)).queues[2].losses,0);
  await play([other,e]);
  const elo = {action:'elo',size:5,rating:1210,reason:'correction'};
  await review(mod,d,{...elo,rating:-1},400);
  await apply(mod,d,elo);
  const final = await apply(mod,other,changes);
  assert.equal(final.games,2);
  assert.equal(final.changes.length,6);
  for (const p of [owner,d,e]) {
    const queues = (await com(p)).queues;
    for (const rank of queues) assert.equal(rank.rating, p===d && rank.size===5 ? 1210 : 1000);
    assert.ok(queues.every(r=>r.wins+r.losses===0));
  }
  assert.equal(db.prepare('SELECT sum(wins+losses) n FROM com_ratings').get().n,0);
  assert.equal(db.prepare("SELECT reason FROM com_actions WHERE action='ban'").get().reason,'cheating');
  await com(other,null,404);
  await api(other,'groups/join',{code:group.inviteCode},403);
  assert.equal((await api(d,path+'/com/history')).history.filter(g=>g.outcome==='reverted').length,2);
  assert.deepEqual((await api(d,path+'/com/ranks/2')).leaders,[]);
});

test('COM reverting a game leaves nothing of it: stats, scoreboard, Elo after later games, peak or an entry giving it back', async t => {
  const { host, a, b, one, two, advance, com, join, api, path, db, start } = await startedGame(t);
  const players = [one, two];
  const finishGame = async (winner, kills) => {
    host.results = [{ ended_at: 100, winning_team: winner, rounds_played: 6, scores: [4, 2],
      players: players.map(p => ({ ...p, kills: p.user_id === 1 ? kills : 1 })) }];
    await advance(5);
    host.results = [];
  };
  const again = async () => { await join(); await advance(together); };
  await finishGame(0, 30);
  await again();
  await finishGame(1, 7);
  await again();
  await finishGame(0, 3);
  const history = async p => (await api(p, path + '/com/history')).history;
  const missions = async p => Object.fromEntries((await api(p, path + '/com/missions?v=2')).missions.map(m => [m.id, m.value]));
  const review = async body => {
    const request = { target: b.user.id, reason: 'cheating', ...body };
    const { version } = await api(a, path + '/com/admin', request);
    await api(a, path + '/com/admin', { ...request, confirm: version });
  };
  const before = { [a.user.id]: await history(a), [b.user.id]: await history(b) };
  assert.equal(before[a.user.id].at(-1).kills, 30);
  assert.equal(before[a.user.id].at(-1).scoreboard.length, 2);
  assert.equal((await missions(a)).best, 30);
  const first = db.prepare('SELECT match_id FROM com_history WHERE user_id=? ORDER BY ended,rowid').get(a.user.id).match_id;
  await review({ action: 'revert', matchId: first });
  for (const p of [a, b]) {
    const [third, second, reverted, ...more] = await history(p), old = before[p.user.id];
    assert.equal(more.length, 0);
    assert.deepEqual(Object.keys(reverted).sort(), ['ended', 'map', 'mode', 'outcome', 'size']);
    assert.equal(reverted.outcome, 'reverted');
    const gone = old[2].delta;
    assert.notEqual(gone, 0);
    for (const [now, was] of [[third, old[0]], [second, old[1]]]) assert.deepEqual(now, { ...was, rating: was.rating - gone });
    // As if they had started with the second game.
    assert.equal(second.rating - second.delta, 1000);
    const queue = (await com(p)).queues[2];
    assert.deepEqual([queue.rating, queue.wins, queue.losses], [third.rating, 1, 1]);
  }
  const progress = await missions(a);
  assert.deepEqual([progress.games, progress.best, progress.kills], [2, 7, 10]);
  assert.equal(progress.elo, (await history(a))[0].rating);
  assert.equal((await api(b, path + '/com/profiles/' + a.user.id)).history.length, 2);
  // Nothing left to do on a restart.
  const rows = () => db.prepare('SELECT * FROM com_history ORDER BY rowid').all();
  const kept = rows();
  await start();
  assert.deepEqual(rows(), kept);
  await review({ action: 'ban', reverse: true });
  assert.deepEqual((await history(a)).map(g => g.outcome), ['reverted', 'reverted', 'reverted']);
  assert.equal((await com(a)).queues[2].rating, 1000);
  assert.equal((await missions(a)).kills, 0);
});

test('COM reverting a walkout takes back its timeout and strike, but not a timeout staff gave', async t => {
  const { host, a, b, one, two, advance, com, join, api, path, db } = await startedGame(t);
  const walkOut = async () => {
    host.players = [one];
    await advance(130);
    return db.prepare('SELECT match_id id FROM com_history WHERE user_id=? ORDER BY ended DESC,rowid DESC').get(b.user.id).id;
  };
  const again = async () => { host.players = [one, two]; await join(); await advance(together); };
  const act = async body => {
    const request = { target: b.user.id, reason: 'toxicity', ...body };
    const { version } = await api(a, path + '/com/admin', request);
    await api(a, path + '/com/admin', { ...request, confirm: version });
  };
  const strikes = () => db.prepare('SELECT strikes FROM com_penalties WHERE user_id=?').get(b.user.id)?.strikes;
  const first = await walkOut();
  assert.deepEqual([(await com(b)).cooldown > 0, strikes()], [true, 1]);
  await act({ action: 'revert', matchId: first });
  assert.deepEqual([(await com(b)).cooldown, strikes()], [0, undefined]);
  assert.equal((await com(b)).queues[2].rating, 1000);
  await again();
  const second = await walkOut();
  assert.equal(strikes(), 1);
  await act({ action: 'lift' });
  await again();
  const third = await walkOut();
  assert.equal(strikes(), 2);
  // The earlier one goes: the timeout of the latest stays.
  await act({ action: 'revert', matchId: second });
  assert.equal(strikes(), 1);
  assert.equal((await com(b)).timeoutReason, 'left');
  await act({ action: 'timeout', minutes: 60 });
  await act({ action: 'revert', matchId: third });
  assert.equal(strikes(), undefined);
  assert.deepEqual([(await com(b)).cooldown, (await com(b)).timeoutReason], [3600, 'toxicity']);
});

test('COM clears games reverted before their numbers went too, once, and keeps everything else', async t => {
  const { db, api, com, fill, path, start } = await fixture(t);
  const [a] = await fill(1);
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const put = (id, ended, summary) => save.run(a.user.id, id, ended, JSON.stringify({ size: 1, map: 'Raid', ...summary }));
  put('one', 1, { outcome: 'win', rating: 1016, delta: 16, kills: 5 });
  put('two', 2, { outcome: 'reverted', rating: 1032, delta: 16, kills: 40, deaths: 1, damage: 4000, scores: [4, 0], team: 'A' });
  put('other', 2, { size: 2, outcome: 'win', rating: 1200, delta: 16, kills: 9 });
  put('three', 3, { outcome: 'loss', rating: 1017, delta: -15, kills: 6 });
  put('undo-1', 4, { map: undefined, outcome: 'refund', rating: 1001, delta: -16 });
  put('four', 5, { outcome: 'win', rating: 1017, delta: 16, kills: 7 });
  db.prepare('INSERT INTO com_ratings VALUES (?,1,1017,2,1)').run(a.user.id);
  for (let i = 0; i < 2; i++) {
    await start();
    const { history } = await api(a, path + '/com/history');
    assert.deepEqual(history.map(g => [g.outcome, g.size, g.rating, g.delta, g.kills]), [
      ['win', 1, 1017, 16, 7], ['loss', 1, 1001, -15, 6], ['win', 2, 1200, 16, 9], ['reverted', 1, undefined, undefined, undefined],
      ['win', 1, 1016, 16, 5]]);
    assert.deepEqual(Object.keys(history[3]).sort(), ['ended', 'map', 'outcome', 'size']);
    assert.equal((await com(a)).queues[2].rating, 1017);
  }
});

test('COM bans can preserve ratings and revoke access even during a ready check', async t => {
  const {owner,mod,other,com,review,apply,play} = await moderation(t);
  await play([mod,other]);
  const original = (await com(mod)).queues[2];
  const ban = {action:'ban',reason:'cheating',reverse:false};
  await review(owner,other,{...ban,reverse:undefined},400);
  for (const p of [mod,other]) await com(p,{action:'join',size:1});
  assert.ok((await com(mod)).offer);
  assert.equal((await apply(owner,other,ban)).games,0);
  const after = await com(mod);
  assert.equal(after.offer,undefined);
  // Only the banned player is out. Whoever they were matched with searches on.
  assert.equal(after.queued,1);
  await com(mod,{action:'leave'});
  assert.deepEqual((await com(mod)).queues[2],original);
});

test('COM bulk reversal covers older games beyond the profile limit and preserves no-shows and independent changes', async t => {
  const { db, other, mod, owner, com, apply, review } = await moderation(t);
  const put = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  for (const [user,delta] of [[other,5],[mod,-5]]) {
    for (let i=0;i<60;i++) put.run(user.user.id,'match-'+i,i,JSON.stringify({size:1,outcome:delta>0?'win':'loss',delta}));
    put.run(user.user.id,'miss',61,JSON.stringify({size:1,outcome:'missed',delta:-100}));
    db.prepare('INSERT INTO com_ratings VALUES (?,1,?,?,?)').run(user.user.id,900+delta*60,delta>0?60:0,delta<0?60:0);
  }
  const last = await review(owner,other,{action:'inspect',offset:40});
  assert.equal(last.games.length,20);
  assert.equal(last.more,false);
  const result = await apply(owner,other,{action:'ban',reason:'cheating',reverse:true});
  assert.equal(result.games,60);
  assert.equal((await com(mod)).queues[2].rating,900);
  assert.equal(db.prepare("SELECT count(*) n FROM com_history WHERE json_extract(summary,'$.outcome')='missed'").get().n,2);
});

test('COM joinReady cannot skip acceptance or voting even for a full 1v1 queue', async t => {
  const {api,com,db,fill}=await fixture(t);
  const [a,b]=await fill(2);
  assert.equal((await api(null,'health')).comReadyCheck,true);
  assert.equal((await com(a)).readyCheck,true);
  await com(a,{action:'joinReady',size:1});
  const found=await com(b,{action:'joinReady',size:1});
  assert.equal(found.match,undefined);
  assert.equal(found.offer.accepted,0);
  assert.equal(found.offer.seconds,20);
  assert.equal(db.prepare('SELECT count(*) n FROM com_hosts').get().n,0);
  const matchId=found.offer.id;
  await com(a,{action:'acceptMatch',matchId});
  const vote=await com(b,{action:'acceptMatch',matchId});
  assert.equal(vote.match,undefined);
  assert.deepEqual(vote.offer.maps.map(m=>m.name).sort(),['Impasse','Overhaul','Warehouse']);
});

test('COM read receipts survive reload and restart, are private and cannot mark later invites read', async t=>{
  const {com,db,fill,start}=await fixture(t);
  const [a,b,c]=await fill(3);
  const send={action:'invite',other:b.user.id};
  db.prepare('INSERT INTO com_results VALUES (?, ?)').run(b.user.id, JSON.stringify({size:1,outcome:'failed'}));
  await start();
  await com(a,send);
  const {id,sent,seen,shown}=(await com(b)).invites[0];
  assert.equal(seen,0);
  assert.equal(shown,0);
  const toast={action:'inviteShown',invites:[{id,sent}]};
  const read={...toast,action:'readNotifications',matchId:'legacy'};
  await com(c,read);
  assert.equal((await com(b)).invites[0].shown,0);
  await com(b,toast);
  assert.equal((await com(b)).invites[0].shown,1);
  assert.equal((await com(b)).invites[0].seen,0);
  await com(b,read);
  await com(b,toast);
  await start();
  const after=await com(b);
  assert.equal(after.roomNotice.seen,1);
  assert.equal(after.invites[0].seen,1);
  await com(b,{action:'dismissRoomNotice',matchId:'legacy'});
  await start();
  assert.equal((await com(b)).roomNotice,undefined);
  await com(b,{action:'decline',other:id});
  t.mock.timers.tick(1000);
  await com(a,send);
  const newer=await com(b,read);
  assert.equal(newer.invites[0].seen,0);
  assert.equal(newer.invites[0].shown,0);
  assert.equal(newer.roomNotice,undefined);
  assert.equal((await com(b,{action:'accept',other:id})).party.length,2);
});

test('COM mission progress is private, spans the full rated history and ignores voids and reversals', async t => {
  const { db, api, fill, signup, path } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=2';
  const outsider = await signup('stranger');
  await api(outsider, url, null, 404);
  await api(outsider, url, { action:'claim', reward:'com-tide' }, 404);
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  let n = 0;
  const game = (outcome, extra = {}) => save.run(a.user.id, 'g'+(++n), n, JSON.stringify({
    outcome, size:2, rating:1100, kills:6, assists:1, damage:700, map:'Bureau', ...extra,
  }));
  for (const outcome of ['missed','void','refund','adjusted','reverted']) game(outcome,{ rating:4000, kills:200 });
  game('win',{ kills:undefined });
  assert.equal((await api(a,url)).xp, 0);
  game('win',{ size:1, rating:1270, kills:18, map:'Impasse' });
  game('win');
  game('loss');
  game('win');
  for (let i=0; i<53; i++) game('loss');
  const status = await api(a, url);
  assert.deepEqual(Object.fromEntries(status.missions.map(m => [m.id, m.value])), {
    games:57, wins:3, streak:2, best:18, kills:354, assists:57, damage:39900, elo:1270, modes:2,
  });
  assert.equal(status.xp, 800);
  assert.equal(status.level, 2);
  assert.equal((await api(b,url)).xp, 0);
  db.prepare("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted') WHERE match_id='g7'").run();
  const after = await api(a,url);
  assert.ok(after.xp < status.xp);
  assert.equal(after.missions.find(m => m.id === 'streak').value, 1);
});

test('COM a great first game stays below level 1 and the first levels take several games', async t => {
  const { db, api, fill, path } = await fixture(t);
  const [a] = await fill(1);
  const url = path + '/com/missions?v=2';
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const game = i => save.run(a.user.id, 'g'+i, i, JSON.stringify({ outcome:i%2 ? 'win' : 'loss', size:5,
    rating:1000+i%2*16, kills:i === 1 ? 22 : 15, assists:3, damage:1600, map:'Map'+i%10 }));
  game(1);
  const first = await api(a, url);
  assert.deepEqual([first.xp, first.level], [100, 0]);
  await api(a, url, { action:'claim', reward:'com-tide' }, 409);
  for (let i=2; i<=10; i++) game(i);
  const ten = await api(a, url);
  assert.deepEqual([ten.xp, ten.level], [200, 1]);
});

test('COM mission XP is claimed by the player, once, and goes again with a reverted game', async t => {
  const { db, api, fill, path, start } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=3';
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const game = (id, kills) => save.run(a.user.id, id, 1, JSON.stringify({ outcome:'loss', size:2, rating:990, kills }));
  const best = track => track.missions.find(m => m.id === 'best');
  game('one', 26);
  let track = await api(a, url);
  assert.deepEqual([track.xp, track.level], [0, 0]);
  assert.deepEqual(best(track), { id:'best', value:26, targets:[20,25,28,30], completed:2, claimed:0, xp:100 });
  assert.equal(track.missions.some(m => m.id === 'maps'), false);
  await api(a, url, { action:'xp', mission:'kills' }, 409);
  await api(a, url, { action:'xp', mission:'toString' }, 400);
  await api(a, url, { action:'xp' }, 400);
  await api(b, url, { action:'xp', mission:'best' }, 409);
  await Promise.all([1,2].map(() => api(a, url, { action:'xp', mission:'best' })));
  await start();
  track = await api(a, url);
  assert.deepEqual([track.xp, track.level, best(track).claimed], [200, 1, 2]);
  await api(a, url, { action:'claim', reward:'com-tide' });
  // One more milestone reached doesn't pay until it's claimed.
  game('two', 28);
  assert.equal((await api(a, url)).xp, 200);
  assert.equal((await api(a, url, { action:'xp', mission:'best' })).xp, 300);
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted')");
  track = await api(a, url);
  assert.deepEqual([track.xp, best(track).completed, best(track).claimed], [0, 0, 0]);
  assert.ok(track.rewards[0].claimed);
  // An app without the claim button: the milestones pay by themselves, there and in the new app.
  save.run(b.user.id, 'one', 1, JSON.stringify({ outcome:'loss', size:2, rating:990, kills:20 }));
  assert.equal((await api(b, url)).xp, 0);
  const older = await api(b, path + '/com/missions?v=2');
  assert.deepEqual([older.xp, older.daily], [100, undefined]);
  assert.equal((await api(b, url)).xp, 100);
});

test('COM daily missions change each day, are claimed once and only count that day’s rated games', async t => {
  const { db, api, fill, path } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=3';
  const length = 86400000, today = Math.floor(Date.now() / length);
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const game = (id, at, extra) => save.run(a.user.id, id, at, JSON.stringify({ outcome:'win', size:5, rating:1016,
    kills:15, assists:4, damage:2500, ...extra }));
  const first = await api(a, url);
  assert.deepEqual(first.daily.map(m => [m.id, m.targets[0], m.xp]), dailyMissions(today).map(m => [m.id, m.goal, m.xp]));
  assert.ok(first.daily.every(m => m.day === today && m.value === 0 && !m.completed && !m.claimed));
  assert.ok(first.nextDaily > 0 && first.nextDaily <= 86400);
  for (let day=0; day<40; day++) {
    const ids = dailyMissions(day).map(m => m.id);
    assert.equal(new Set(ids).size, 3);
    assert.notDeepEqual(ids, dailyMissions(day + 1).map(m => m.id));
  }
  // Yesterday counts apart from today; votes without stats and voids never do.
  for (let i=0; i<4; i++) game('y'+i, (today - 1) * length + i, { kills:20 });
  game('old', (today - 2) * length);
  game('vote', today * length, { kills:undefined });
  game('void', today * length, { outcome:'void' });
  let track = await api(a, url);
  assert.deepEqual(track.daily.map(m => m.day), [today,today,today,today-1,today-1,today-1]);
  assert.ok(track.daily.slice(0,3).every(m => m.value === 0));
  const claim = (mission, day) => ({ action:'xp', mission, day });
  const [one, two] = dailyMissions(today - 1);
  await api(a, url, claim(dailyMissions(today)[0].id, today), 409);
  await api(a, url, claim(dailyMissions(today - 2)[0].id, today - 2), 400);
  await api(a, url, claim('elo', today), 400);
  await api(b, url, claim(one.id, today - 1), 409);
  await Promise.all([1,2].map(() => api(a, url, claim(one.id, today - 1))));
  track = await api(a, url, claim(two.id, today - 1));
  assert.equal(track.xp, one.xp + two.xp);
  assert.equal(track.daily.length, 4);
  // Losing one of the four games to a revert leaves both finished; losing them all takes the XP back.
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted') WHERE match_id='y0'");
  assert.equal((await api(a, url)).xp, one.xp + two.xp);
  db.exec("DELETE FROM com_history WHERE match_id LIKE 'y%'");
  assert.equal((await api(a, url)).xp, 0);
  for (let i=0; i<4; i++) game('t'+i, today * length + i, { kills:20 });
  track = await api(a, url);
  assert.ok(track.daily.every(m => m.completed && !m.claimed));
  const { id, xp } = track.daily[0];
  track = await api(a, url, claim(id, today));
  assert.equal(track.xp, xp);
  assert.deepEqual(track.daily.map(m => m.claimed), [1,0,0]);
});

test('COM progress checkpoints preserve streaks and ties, handle late games and roll back with history', async t => {
  const { db, api, fill, path, start } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=2';
  const checkpoint = db.prepare('SELECT through FROM com_mission_progress WHERE user_id=?');
  const save = db.prepare('INSERT OR REPLACE INTO com_history VALUES (?,?,?,?)');
  const win = { size:2, rating:1100, outcome:'win', map:'Raid', kills:null };
  const game = (id, ended, extra={}) => save.run(a.user.id, id, ended, JSON.stringify({ ...win, ...extra }));
  const values = async () => Object.fromEntries((await api(a,url)).missions.map(m => [m.id,m.value]));
  game('legacy', null, { kills:10000 });
  for (let i=1; i<=510; i++) game('g'+i, i, { outcome:'loss' });
  game('a', 511);
  game('b', 512);
  game('c', 512, { map:'Plaza', size:5, kills:14, assists:9, damage:1110 });
  game('d', 513);
  // Two reads can share the work but neither can see an incomplete total.
  const [first,second] = await Promise.all([values(), values()]);
  assert.deepEqual(first, second);
  assert.deepEqual(first, { games:514, wins:4, streak:4, best:14, kills:14, assists:9, damage:1110, elo:1100, modes:2 });
  save.run(b.user.id,'unrelated',1,JSON.stringify(win));
  await api(b,url);
  await start();
  assert.equal(checkpoint.get(a.user.id).through, 513);
  game('e',514);
  assert.equal(checkpoint.get(a.user.id).through, 513);
  assert.equal((await values()).streak, 5);
  db.exec('BEGIN');
  game('earlier',511,{ outcome:'loss' });
  assert.equal(checkpoint.get(a.user.id), undefined);
  db.exec('ROLLBACK');
  assert.equal(checkpoint.get(a.user.id).through, 514);
  game('earlier',511,{ outcome:'loss' });
  assert.equal((await values()).streak, 4);
  game('tied',514);
  assert.equal((await values()).streak, 5);
  game('c',515, { outcome:'reverted' });
  const after = await values();
  assert.equal(after.kills, 0);
  assert.equal(after.modes, 1);
  db.exec("DELETE FROM com_history WHERE match_id='earlier'");
  assert.equal((await values()).streak, 5);
  assert.equal(checkpoint.get(b.user.id).through, 1);
});

test('COM yields between batches even for tied end times and rechecks access before granting a card', async t => {
  const { db, api, fill, group, path } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=2';
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const summary = JSON.stringify({ outcome:'win', rating:1350, size:2, kills:8 });
  const leave = db.prepare('DELETE FROM members WHERE group_id=? AND user_id=?');
  for (const { user } of [a,b]) {
    for (let i=0; i<1200; i++) save.run(user.id, 'game'+i, 7, summary);
  }
  // Schedule an unrelated operation on the event loop after the first batch.
  db.function('after_batch', id => {
    if (id === b.user.id) queueMicrotask(() => leave.run(group.id,id));
    return 0;
  });
  db.exec(`CREATE TEMP TRIGGER observe_batch AFTER INSERT ON com_mission_progress BEGIN
    SELECT after_batch(NEW.user_id);
  END`);
  const progress = await api(a,url);
  assert.equal(progress.missions.find(m=>m.id==='streak').value, 1200);
  await api(b,url,{ action:'claim', reward:'com-tide' },404);
  assert.equal(db.prepare("SELECT count(*) n FROM shop_items WHERE source='com-mission'").get().n, 0);
});

test('COM recomputes eligibility before a reward write and never revokes an earned card', async t => {
  const { db, api, path, owner } = await fixture(t);
  const url = path + '/com/missions?v=2';
  const claim = reward => ({ action:'claim', reward });
  db.prepare('INSERT INTO com_history VALUES (?,?,?,?)').run(owner.user.id, 'win', 1,
    JSON.stringify({ outcome:'win', rating:1300, kills:30, size:5 }));
  assert.equal((await api(owner,url)).xp, 700);
  await api(owner,url,claim('com-tide'));
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted')");
  await api(owner,url,claim('com-dune'),409);
  const equipped = await api(owner,url,{ action:'equip', reward:'com-tide' });
  assert.equal(equipped.xp, 0);
  assert.equal(equipped.rewards[0].equipped, true);
  assert.equal(equipped.rewards[1].claimed, false);
});

test('COM claims are earned once, survive restart and equip only the requested owned art', async t => {
  const { db, api, fill, path, start, com } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=2';
  const claim = { action:'claim', reward:'com-tide' };
  await api(a, url, {...claim, xp:3000, level:5}, 409);
  await api(a, url, {...claim, reward:'../tide'}, 400);
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  for (let i=0; i<175; i++) save.run(a.user.id, 'g'+i, i, JSON.stringify({
    outcome:'win', size:[1,2,5][i%3], rating:1300, kills:20, assists:3, damage:2000, map:'Map'+i%10,
  }));
  db.prepare("INSERT INTO com_daily_claims(user_id,day,mission,goal,xp) VALUES (?,1,'wins',2,2500)").run(a.user.id);
  const status = await api(a, url);
  // Every milestone but the last for games and the kills in one match past 20, and earlier daily missions.
  assert.equal(status.xp, 5400);
  assert.equal(status.level, 9);
  assert.equal(status.rewards.length, 10);
  // Apps from before the second set keep the track they know.
  const before2 = await api(a, path + '/com/missions');
  assert.deepEqual(before2.rewards.map(r => [r.id, r.xp, r.level]), [['com-tide',200,1], ['com-ascent',900,2],
    ['com-neon',2000,3], ['com-frost',3500,4], ['com-eclipse',5400,5]]);
  assert.equal(before2.level, 5);
  assert.equal(before2.divisions, undefined);
  await api(a, url, { action:'claim', reward:'com-glass' }, 409);
  await api(a, url, { action:'equip', reward:'com-tide' }, 403);
  await Promise.all([api(a,url,claim),api(a,url,claim)]);
  assert.equal(db.prepare("SELECT count(*) n FROM shop_items WHERE source='com-mission'").get().n, 1);
  assert.equal(db.prepare('SELECT * FROM banners').get(), undefined);
  await start();
  assert.ok((await api(a,url)).rewards[0].claimed);
  await api(b, url, { action:'equip', reward:'com-tide', userId:a.user.id }, 403);
  await api(b, 'me/card-style', { style:'com-tide' }, 403, 'PUT');
  await api(b, 'me/card-style', { style:'mix_com-tide_none_none' }, 403, 'PUT');
  db.prepare("INSERT INTO banners VALUES (?,?,?,?)").run(a.user.id,Buffer.from('original'),'image/webp',1234);
  await com(a, { action:'invite', other:b.user.id });
  assert.equal(Object.keys((await com(a)).appearanceVersions).length,2);
  await com(b, { action:'accept', other:a.user.id });
  let before = (await com(b)).appearanceVersions;
  assert.deepEqual((await com(b)).appearanceVersions,before);
  const art = new Set();
  for (const {id} of status.rewards.filter(r => r.xp <= status.xp)) {
    await api(a,url,{...claim, reward:id});
    const equipped = await api(a,url,{action:'equip',reward:id});
    assert.deepEqual(equipped.rewards.filter(r => r.equipped).map(r => r.id),[id]);
    assert.equal(equipped.profile.cardStyle,id);
    assert.equal(equipped.profile.banner,(1234).toString(36));
    assert.equal((await api(b,'users/'+a.user.id)).user.cardStyle,id);
    const after = (await com(b)).appearanceVersions;
    assert.notEqual(after[a.user.id],before[a.user.id]);
    assert.equal(after[b.user.id],before[b.user.id]);
    before = after;
    art.add(id);
  }
  assert.equal(art.size,9);
  assert.equal(Buffer.from(db.prepare('SELECT image FROM banners WHERE user_id=?').get(a.user.id).image).toString(),'original');
  await api(a,'me/card-style',{style:null},200,'PUT');
  assert.ok((await api(a,url)).rewards.every(r => r.claimed === (r.id !== 'com-glass') && !r.equipped));
  await api(a,'me/card-style',{style:'com-neon'},200,'PUT');
  assert.ok((await api(a,'shop')).cards.added.includes('com-neon'));
});

test('COM can show a separate card without touching the profile card', async t => {
  const { db, api, com, signup, fill, path } = await fixture(t);
  const [a,b] = await fill(2);
  const put = (body, status = 200) => api(a, path+'/com/card', body, status, 'PUT');
  const seen = async (viewer = b) => { const p = await api(viewer, 'users/'+a.user.id); return [p.user.cardStyle, p.comCard]; };
  const own = (id, item) => db.prepare(`INSERT INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style',?,'com-mission',1,?)`).run(id, item, id+item);
  await api(a, 'me/card-style', { style:'ocean', keepBannerEffect:true }, 200, 'PUT');
  assert.deepEqual(await seen(), ['ocean', undefined]);
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  let version = (await com(b)).appearanceVersions[a.user.id];
  const changed = async () => {
    const next = (await com(b)).appearanceVersions[a.user.id];
    assert.notEqual(next, version);
    version = next;
  };
  const outsider = await signup('stranger');
  await api(outsider, path+'/com/card', { style:'ocean' }, 404, 'PUT');
  // Unearned, unknown and malformed choices leave nothing behind.
  await put({ style:'com-legend' }, 403);
  await put({ style:'Not A Style' }, 400);
  await put({ style:'forest', keepBannerEffect:'yes' }, 400);
  assert.deepEqual(await seen(), ['ocean', undefined]);

  assert.deepEqual(await put({ style:'forest', keepBannerEffect:true }), { comCard:{ cardStyle:'forest', keepBannerEffect:true } });
  assert.deepEqual(await seen(), ['ocean', { cardStyle:'forest', keepBannerEffect:true }]);
  await changed();
  // Leaving the banner choice out keeps it; the plain card is a choice of its own.
  assert.deepEqual(await put({ style:null }), { comCard:{ keepBannerEffect:true } });
  assert.deepEqual(await seen(), ['ocean', { keepBannerEffect:true }]);
  assert.deepEqual(await put({ style:'plain', keepBannerEffect:false }), { comCard:{} });

  // Missions put a card on in COM when it has its own, else on the profile.
  own(a.user.id, 'com-tide'); own(a.user.id, 'com-dune');
  const url = path + '/com/missions?v=2';
  let result = await api(a, url, { action:'equip', reward:'com-tide' });
  assert.deepEqual([result.profile.cardStyle, result.comCard], ['ocean', { cardStyle:'com-tide' }]);
  assert.deepEqual(result.rewards.filter(r => r.equipped).map(r => r.id), ['com-tide']);
  assert.deepEqual(await seen(), ['ocean', { cardStyle:'com-tide' }]);
  // Losing the right to a style shows the plain card, as on the profile.
  db.prepare("DELETE FROM shop_items WHERE item='com-tide'").run();
  assert.deepEqual(await seen(), ['ocean', {}]);

  version = (await com(b)).appearanceVersions[a.user.id];
  assert.deepEqual(await put({ same:true }), { comCard:null });
  await changed();
  assert.deepEqual(await seen(), ['ocean', undefined]);
  result = await api(a, url, { action:'equip', reward:'com-dune' });
  assert.deepEqual([result.profile.cardStyle, result.comCard], ['com-dune', null]);
  assert.deepEqual(await seen(), ['com-dune', undefined]);
});

// Every banner's card, as the owner's app reports them; [status] for each, unless [some] says otherwise.
const bannerCards = (db, status, some = {}) => createCatalog({ db, now:Date.now }).edit(data => {
  for (const banner of comBanners) data.styles[bannerCard(banner)] = { status:some[banner] ?? status, batch:'claude-2' };
});

test('a COM profile keeps the banner its owner picked', async t => {
  const { db, api, com, signup, fill, path } = await fixture(t);
  const [a,b] = await fill(2);
  bannerCards(db, 'free');
  const put = (banner, status = 200) => api(a, path+'/com/banner', { banner }, status, 'PUT');
  const seen = async (viewer = b) => (await api(viewer, 'users/'+a.user.id)).comBanner;
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  let version = (await com(b)).appearanceVersions[a.user.id];
  const changed = async () => {
    const next = (await com(b)).appearanceVersions[a.user.id];
    assert.notEqual(next, version);
    version = next;
  };
  assert.equal(await seen(), undefined);
  for (const bad of ['nowhere', 'claude2-nowhere', 'COM-TIDE', '', 7, ['clutch'], undefined]) await put(bad, 400);
  await put('com-tide', 403);
  const outsider = await signup('stranger');
  await api(outsider, path+'/com/banner', { banner:'clutch' }, 404, 'PUT');
  assert.equal(await seen(), undefined);

  for (const banner of comBanners.filter((_, i) => i % 9 === 0 || i === comBanners.length - 1)) {
    assert.deepEqual(await put(banner), { comBanner:banner });
  }
  assert.equal(await seen(), comBanners.at(-1));
  assert.equal(await seen(a), comBanners.at(-1));
  await changed();
  // A card's own banner comes with the card, and goes with it.
  db.prepare(`INSERT INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style','com-tide','com-mission',1,'tide')`).run(a.user.id);
  assert.deepEqual(await put('com-tide'), { comBanner:'com-tide' });
  assert.equal(await seen(), 'com-tide');
  await changed();
  db.prepare("DELETE FROM shop_items WHERE item='com-tide'").run();
  assert.equal(await seen(), undefined);
  await put('clutch');
  assert.deepEqual(await put(null), { comBanner:null });
  assert.equal(await seen(), undefined);
});

test('the banner of a card style is for whoever owns the style, not for a trial', async t => {
  const { db, api, fill, path } = await fixture(t, true, undefined, ':memory:',
    { shop:{ enabled:true, everyone:true }, testersBefore:0 });
  const [,a,b] = await fill(3);
  createCatalog({ db, now:Date.now }).edit(data => {
    data.styles.nova = { status:'hidden', batch:'next' };
    data.styles['claude2-clutch'] = { status:'free', batch:'next' };
  });
  const put = (banner, status = 200) => api(a, path+'/com/banner', { banner }, status, 'PUT');
  const seen = async () => (await api(b, 'users/'+a.user.id)).comBanner;
  for (const banner of ['ocean', 'claude2-clutch', 'clutch']) {
    assert.deepEqual(await put(banner), { comBanner:banner });
    assert.equal(await seen(), banner);
  }
  await put('nova', 403);
  // In their first week they may wear every card, but this one isn't theirs.
  await api(a, 'me/card-style', { style:'sakura' }, 200, 'PUT');
  await put('sakura', 403);
  assert.equal(await seen(), 'clutch');
  db.prepare(`INSERT INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style','sakura','test',1,'sakura')`).run(a.user.id);
  assert.deepEqual(await put('sakura'), { comBanner:'sakura' });
  t.mock.timers.setTime(Date.now() + 8 * 24 * 3600e3);
  assert.equal(await seen(), 'sakura');
});

test('before the shop opens, a card anyone may wear doesn’t bring its banner', async t => {
  const { db, api, signup, invite, path } = await fixture(t, true, undefined, ':memory:',
    { mail:{ ready:false, trustTestOwners:true }, adminEmails:['boss@example.test'], shop:{ enabled:true } });
  const people = {};
  for (const name of ['boss', 'plain', 'friend']) await invite(people[name] = await signup(name));
  const { boss, plain, friend } = people;
  bannerCards(db, 'hidden');
  const profile = (who, viewer = who) => api(viewer, 'users/'+who.user.id);
  const put = (banner, status = 200) => api(plain, path+'/com/banner', { banner }, status, 'PUT');
  const wear = style => api(plain, 'me/card-style', { style }, 200, 'PUT');
  const buy = (item, kind = 'style') => db.prepare(`INSERT INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,?,?,'test',1,?)`).run(plain.user.id, kind, item, item);

  // Paid, seasonal and not out yet: none of them theirs, whatever they wear.
  const mine = (await profile(plain)).comBanners;
  assert.ok(mine.includes('ocean') && mine.includes('custom'));
  for (const banner of ['sakura', 'inferno', 'christmas', 'frost', 'com-tide']) await put(banner, 403);
  for (const banner of ['sakura', 'inferno', 'christmas', 'frost', 'com-tide', ...comBanners]) {
    assert.ok(!mine.includes(banner), banner);
  }
  assert.equal((await profile(plain, friend)).comBanners, undefined, 'nobody else’s business');
  assert.equal((await profile(boss)).comBanners, undefined, 'the owner has them all');
  for (const [style, auto] of [['inferno', false], ['ocean', 'ocean'], ['mix_gold_none_none', false],
    ['mix_102030-405060_gold_none', 'custom'], ['frost', false]]) {
    await wear(style);
    for (const viewer of [plain, friend]) {
      const seen = await profile(plain, viewer);
      assert.equal(seen.user.cardStyle, style, 'the card itself stays as it is');
      assert.equal(seen.comBannerAuto, auto || undefined, style);
    }
  }
  // Theirs once claimed or bought.
  buy('frost', 'claim');
  buy('inferno');
  assert.equal((await profile(plain, friend)).comBannerAuto, 'frost', 'the card they still wear');
  const now = (await profile(plain)).comBanners;
  assert.ok(now.includes('frost') && now.includes('inferno') && !now.includes('sakura'));
  assert.deepEqual(await put('inferno'), { comBanner:'inferno' });
  assert.equal((await profile(plain, friend)).comBanner, 'inferno');
});

test('the banner that goes with a card someone wears', () => {
  for (const [style, banner] of [['com-tide', 'com-tide'], ['ocean', 'ocean'], ['claude2-gas-station', 'gas-station'],
    ['mix_ocean_gold_none', 'ocean'], ['mix_plain_gold_none', 'gold'], ['custom-102030-405060', 'custom'],
    ['mix_102030-405060_gold_none', 'custom'], ['plain', null], ['banner', null], ['mix_plain_none_fire', null],
    [undefined, null]]) assert.equal(wornBanner(style), banner, style);
});

test('a banner is only for who has its card, except for the owners and admins', async t => {
  const { db, api, signup, invite, path } = await fixture(t, true, undefined, ':memory:',
    { mail:{ ready:false, trustTestOwners:true }, adminEmails:['boss@example.test'], shop:{ enabled:true, everyone:true } });
  const people = {};
  for (const name of ['boss', 'mod', 'plain', 'friend', 'reviewer']) await invite(people[name] = await signup(name));
  const { boss, mod, plain, friend, reviewer } = people;
  await api(boss, 'admin/admins', { name:mod.user.username });
  await api(boss, 'admin/admins', { name:reviewer.user.username });
  db.prepare("UPDATE users SET email='reviewer@review.invalid' WHERE id=?").run(reviewer.user.id);
  const put = (who, banner, status = 200) => api(who, path+'/com/banner', { banner }, status, 'PUT');
  const seen = async (who, viewer = who) => (await api(viewer, 'users/'+who.user.id)).comBanner;

  // Before the owner's app has told the server about the cards, and while they're hidden after it.
  for (const known of [false, true]) {
    if (known) bannerCards(db, 'hidden');
    for (const banner of ['clutch', 'koi-leap', comBanners.at(-1)]) {
      for (const who of [plain, friend, reviewer]) await put(who, banner, 403);
      for (const who of [boss, mod]) {
        assert.deepEqual(await put(who, banner), { comBanner:banner });
        assert.equal(await seen(who), banner);
        assert.equal(await seen(who, plain), undefined, 'a hidden banner shows to nobody else');
      }
      assert.equal(await seen(mod, boss), banner);
    }
  }

  // One picked before it needed its card is kept, and shows once they have the card.
  db.prepare("INSERT OR REPLACE INTO com_banners VALUES (?,'clutch')").run(plain.user.id);
  assert.equal(await seen(plain), undefined);
  assert.equal(await seen(plain, friend), undefined);
  db.prepare(`INSERT INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style','claude2-clutch','test',1,'x')`).run(plain.user.id);
  assert.equal(await seen(plain), 'clutch');
  assert.deepEqual(await put(plain, 'clutch'), { comBanner:'clutch' });
  await put(plain, 'koi-leap', 403);
  // Out for everyone.
  bannerCards(db, 'hidden', { 'koi-leap':'free' });
  assert.deepEqual(await put(plain, 'koi-leap'), { comBanner:'koi-leap' });
  assert.equal(await seen(plain, friend), 'koi-leap');
  await put(friend, 'clutch', 403);
});

test('opening COM collects one Christmas banner a day, for five days after the first', async t => {
  t.mock.timers.setTime(Date.parse('2026-12-23T20:00:00Z'));
  const day = 86400_000, until = Date.parse('2026-12-29T00:00:00Z');
  const { db, api, com, start, fill, path } = await fixture(t, true, undefined, ':memory:', { shop:{ enabled:true, everyone:true } });
  const [,a,b,late] = await fill(4);
  bannerCards(db, 'hidden');
  const put = (who, banner, status = 200) => api(who, path+'/com/banner', { banner }, status, 'PUT');
  const seen = async (who, viewer) => (await api(viewer, 'users/'+who.user.id)).comBanner;
  const at = when => t.mock.timers.setTime(Date.parse(when));

  // Only COM itself counts: not a profile, nor being signed in.
  await api(b, 'users/'+a.user.id);
  await api(a, path);
  assert.equal(db.prepare('SELECT count(*) AS n FROM com_collected_banners').get().n, 0);
  const [first, second, ...rest] = christmasBanners;
  assert.equal(christmasBanners.length, 5);
  await put(a, first, 403);
  assert.deepEqual((await com(a)).christmas, { banners:[first], today:first, total:5, until });
  assert.deepEqual((await com(a)).christmas.banners, [first], 'one a day');
  // Your own profile page knows them too, someone else's says nothing.
  const profile = async (who, of) => (await api(who, path+'/com/profiles/'+of.user.id)).christmas;
  const listed = async who => (await api(who, 'users/'+who.user.id)).comBanners.filter(b => christmasBanners.includes(b));
  assert.deepEqual(await listed(a), [first]);
  assert.deepEqual(await listed(b), []);
  assert.deepEqual(await profile(a, a), { banners:[first], today:first, total:5, until });
  assert.equal(await profile(b, a), undefined);
  assert.deepEqual(await put(a, first), { comBanner:first });
  assert.equal(await seen(a, b), first, 'everyone sees a collected one, whatever its card is');
  await put(a, second, 403);
  await put(b, first, 403);

  // The next day (UTC), after a restart too.
  at('2026-12-24T00:00:01Z');
  await start();
  assert.deepEqual((await com(a)).christmas, { banners:[first, second], today:second, total:5, until });
  // A day missed: the next one still comes.
  for (const [i, banner] of rest.entries()) {
    at(`2026-12-${26 + i}T12:00:00Z`);
    const { christmas } = await com(a);
    assert.equal(christmas.today, banner);
    assert.deepEqual(christmas.banners, christmasBanners.slice(0, i + 3));
  }
  // Nobody else got any of it, and the last moment still counts.
  t.mock.timers.setTime(until - 1000);
  assert.deepEqual((await com(b)).christmas, { banners:[first], today:first, total:5, until });
  assert.deepEqual((await com(a)).christmas.banners, christmasBanners);

  // Over: what's collected stays, and nothing new comes.
  t.mock.timers.setTime(until);
  assert.equal((await com(late)).christmas, undefined);
  t.mock.timers.setTime(until + 30 * day);
  await start();
  assert.deepEqual((await com(b)).christmas, { banners:[first] });
  assert.deepEqual((await com(a)).christmas, { banners:christmasBanners });
  assert.equal(await seen(a, b), first);
  assert.deepEqual(await put(a, christmasBanners.at(-1)), { comBanner:christmasBanners.at(-1) });
  await put(b, second, 403);
});

test('the server and the app have the same COM banners', () => {
  const app = ['com_banners', 'com_banners_more']
    .map(name => readFileSync(new URL(`../../app/lib/ui/${name}.dart`, import.meta.url), 'utf8')).join('\n');
  assert.deepEqual([...app.matchAll(/^ +ComBanner\('([^']+)'/gm)].map(m => m[1]), comBanners);
  assert.equal(new Set(comBanners).size, comBanners.length);
});

test('COM rank cards need the Elo from a rated game and stay earned after a drop', async t => {
  const { db, api, fill, path } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/missions?v=2';
  const claim = reward => ({ action:'claim', reward });
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const game = (id, outcome, rating) => save.run(a.user.id, id, Number(id), JSON.stringify({ outcome, rating, size:2, kills:3 }));
  // Nobody has a rank card before a rated game, not even for the starting Elo.
  await api(a, url, claim('com-striker'), 409);
  game('1', 'adjusted', 5000);
  await api(a, url, claim('com-legend'), 409);
  game('2', 'win', 1499);
  await api(a, url, claim('com-ace'), 409);
  game('3', 'win', 1500);
  game('4', 'loss', 1180);
  const status = await api(a, url);
  assert.equal(status.peak, 1500);
  assert.deepEqual(status.divisions.map(d => [d.title, d.elo, d.id]), [['Recruit',0,undefined], ['Scout',800,undefined],
    ['Striker',1000,'com-striker'], ['Vanguard',1225,'com-vanguard'], ['Ace',1500,'com-ace'],
    ['Elite',1800,'com-elite'], ['Legend',1800,'com-legend']]);
  assert.deepEqual(status.divisions.map(d => d.reached), [true,true,true,true,true,false,false]);
  assert.deepEqual(status.divisions.map(d => d.top).filter(Boolean), [100]);
  await api(a, url, claim('com-ace'));
  await api(a, url, claim('com-elite'), 409);
  await api(b, 'me/card-style', { style:'com-ace' }, 403, 'PUT');
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted')");
  const worn = await api(a, url, { action:'equip', reward:'com-ace' });
  assert.equal(worn.peak, 0);
  assert.equal(worn.profile.cardStyle, 'com-ace');
  assert.equal(worn.divisions.find(d => d.id === 'com-ace').equipped, true);
});

test('COM names each rank from its first Elo up to Elite at 1800, and the top 100 from there Legend', () => {
  assert.deepEqual([0,799,800,999,1000,1224,1225,1499,1500,1799,1800,3000].map(n => divisionOf(n).title),
    ['Recruit','Recruit','Scout','Scout','Striker','Striker','Vanguard','Vanguard','Ace','Ace','Elite','Elite']);
  assert.deepEqual([[1800,1],[1800,100],[1800,101],[3000,101],[1799,1],[700,1]].map(r => divisionOf(...r).title),
    ['Legend','Legend','Elite','Elite','Ace','Recruit']);
});

// [n] other ranked members of the server with this Elo.
function rivals({ db, group }, n, size, rating, name = 'rival') {
  for (let i = 0; i < n; i++) {
    const id = name + i;
    db.prepare('INSERT INTO users(id,email,username,password,created_at) VALUES (?,?,?,?,0)').run(id, id+'@example.test', id, 'unused');
    db.prepare('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,0)').run(group.id, id);
    db.prepare('INSERT INTO com_ratings VALUES (?,?,?,1,0)').run(id, size, rating);
  }
}

test('COM shows Legend only for the top 100 of a queue, the same everywhere, and it moves with the leaderboard', async t => {
  const f = await fixture(t), { db, api, com, fill, path, group } = f;
  const [a,b] = await fill(2);
  const rate = (u, size, rating, wins = 1) => db.prepare(`INSERT INTO com_ratings VALUES (?,?,?,?,0) ON CONFLICT DO UPDATE SET
    rating=excluded.rating,wins=excluded.wins`).run(u.user.id, size, rating, wins);
  const seen = async size => {
    const board = (await api(a, path+'/com/ranks/'+size)).leaders.find(p => p.id === a.user.id);
    const titles = [board, (await api(a, path+'/com/ranks/'+size+'?self=1')).leaders[0],
      ...[(await com(a)).queues, (await api(b, path+'/com/profiles/'+a.user.id)).queues,
        (await api(b, 'users/'+a.user.id+'?server='+group.id)).comRanks].map(q => q.find(r => r.size === size))].map(r => r.title);
    assert.equal(new Set(titles).size, 1, titles.join());
    return [board.place, titles[0]];
  };
  // First of a queue nobody else is good in yet doesn't make a Legend. No rated game doesn't either.
  rate(a, 1, 1799);
  assert.deepEqual(await seen(1), [1, 'Ace']);
  rate(a, 1, 1800);
  assert.deepEqual(await seen(1), [1, 'Legend']);
  rate(a, 1, 1800, 0);
  assert.equal((await com(a)).queues[2].title, 'Unranked');
  rivals(f, 100, 5, 1900);
  rate(a, 5, 1850);
  assert.deepEqual(await seen(5), [101, 'Elite']);
  assert.ok((await api(a, path+'/com/ranks/5')).leaders.slice(0, 100).every(p => p.title === 'Legend'));
  // Someone above leaves the server, and comes back.
  db.prepare("DELETE FROM members WHERE user_id='rival0'").run();
  assert.deepEqual(await seen(5), [100, 'Legend']);
  db.prepare("INSERT INTO members(group_id,user_id,joined_at) VALUES (?,'rival0',0)").run(group.id);
  assert.deepEqual(await seen(5), [101, 'Elite']);
  // The same Elo with more wins goes first.
  rate(a, 5, 1900, 2);
  assert.deepEqual(await seen(5), [1, 'Legend']);
});

test('COM remembers a game that made someone a Legend, for its results and the card', async t => {
  const f = await startedGame(t), { db, api, com, a, b, one, host, advance, path } = f;
  const url = path + '/com/missions?v=2', claim = { action:'claim', reward:'com-legend' };
  rivals(f, 99, 1, 1900);
  rivals(f, 1, 1, 1805, 'last');
  const rate = db.prepare('INSERT INTO com_ratings VALUES (?,1,?,6,6)');
  rate.run(a.user.id, 1800);
  rate.run(b.user.id, 1801);
  await api(a, url, claim, 409);
  host.players = [one];
  await advance(130);
  const won = await com(a), lost = await com(b);
  assert.deepEqual([won.result.rating, won.result.legend, won.queues[2].title], [1816, [false,true], 'Legend']);
  assert.deepEqual([lost.result.legend, lost.queues[2].title], [undefined, 'Ace']);
  assert.deepEqual((await api(a, path+'/com/history')).history[0].legend, [false,true]);
  assert.deepEqual((await api(b, path+'/com/profiles/'+a.user.id)).history[0].legend, [false,true]);
  await api(b, url, claim, 409);
  // Passed by someone else since: no Legend any more, but the card is theirs to claim.
  db.exec("UPDATE com_ratings SET rating=1850 WHERE user_id='last0'");
  rivals(f, 1, 1, 1900, 'new');
  assert.equal((await com(a)).queues[2].title, 'Elite');
  assert.equal((await api(a, url)).divisions.at(-1).reached, true);
  const { divisions } = await api(a, url, claim);
  assert.deepEqual([divisions.at(-1).id, divisions.at(-1).claimed], ['com-legend', true]);
  // Correcting its result keeps what it says, unless it turns out they lost it.
  const correct = async (winner, scores) => {
    const body = { matchId:won.result.matchId, winner, left:false, scores, players:[] };
    const { version } = await api(a, path+'/com/staff/result', body);
    await api(a, path+'/com/staff/result', { ...body, confirm:version });
    return (await api(a, path+'/com/history')).history[0].legend;
  };
  const mine = won.result.team, other = mine === 'A' ? 'B' : 'A';
  assert.deepEqual(await correct(mine, [4,2]), [false,true]);
  assert.deepEqual(await correct(other, [2,4]), [false,false]);
  assert.deepEqual((await api(a, url)).divisions.slice(-1).map(d => [d.reached, d.claimed]), [[false,true]]);
});

test('COM takes the Legend card out of reach when reverted games leave less than its Elo', async t => {
  const { db, api, fill, path } = await fixture(t);
  const [a] = await fill(1);
  const url = path + '/com/missions?v=2';
  const reached = async () => (await api(a, url)).divisions.at(-1).reached;
  db.prepare('INSERT INTO com_history VALUES (?,?,1,?)').run(a.user.id, 'g',
    JSON.stringify({ outcome:'win', rating:1810, delta:16, legend:[false,true], size:1, kills:3 }));
  assert.equal(await reached(), true);
  db.exec("UPDATE com_history SET summary=json_set(summary,'$.rating',1794)");
  assert.equal(await reached(), false);
});

test('COM member profiles expose only rated results and ranks, never private match or account data', async t => {
  const { db, api, fill, path, signup } = await fixture(t);
  const [a,b] = await fill(2);
  const url = path + '/com/profiles/';
  const other = await signup('outside');
  await api(other,url + b.user.id,null,404);
  await api(a,url + other.user.id,null,404);
  db.prepare('INSERT INTO com_accounts VALUES (?,?,?)').run(b.user.id,123456,'Echo');
  db.prepare('INSERT INTO com_ratings VALUES (?,?,?,?,?)').run(b.user.id,2,1275,3,1);
  for (const outcome of ['win','adjusted','missed','reverted','refund','void']) {
    db.prepare('INSERT INTO com_history VALUES (?,?,?,?)').run(b.user.id,outcome,100,JSON.stringify({
      outcome, size:2, rating:1275, delta:15, kills:11, password:'private', reason:'private',
    }));
  }
  const info = await api(a,url + b.user.id);
  assert.equal(info.gameName,'Echo');
  assert.equal(info.queues.length,3);
  assert.equal(info.queues.find(r=>r.size===2).place,1);
  assert.deepEqual(info.history,[{ outcome:'win', size:2, rating:1275, delta:15, kills:11, ended:100 }]);
  assert.deepEqual(Object.keys(info).sort(),['gameName','history','queues']);
  await api(b,'blocks/'+a.user.id,{},200,'POST');
  await api(a,url+b.user.id,null,404);
});

test('COM party chat follows accepted members and ends on disband', async t => {
  const { com, api, fill, path } = await fixture(t);
  const [a,b,c] = await fill(3);
  const act = (who, action, other) => com(who, { action, other: other.user.id });
  await act(a,'invite',b);
  const { partyChatId } = await act(b,'accept',a);
  assert.ok(partyChatId);
  const messages = 'channels/' + partyChatId + '/messages';
  await api(a, messages, { text: 'Ready?' });
  assert.equal((await api(b, messages)).messages[0].text, 'Ready?');
  assert.equal((await com(b)).partyUnread, 1);
  assert.equal((await com(a)).partyUnread, 0); // your own
  await api(b, 'channels/' + partyChatId + '/read', {}, 200, 'POST');
  assert.equal((await com(b)).partyUnread, 0);
  await act(a,'invite',c);
  await api(c, messages, null, 404);
  await api(c, messages, { text: 'No' }, 404);
  assert.ok(!(await api(c, path)).group.channels.some(ch => ch.id === partyChatId));
  await act(c,'accept',a);
  await act(a,'transfer',c);
  assert.equal((await com(c)).partyChatId, partyChatId);
  await act(c,'kick',b);
  await api(b, messages, null, 404);
  await api(c, messages, { text: 'Go' });
  await com(a, { action: 'depart' });
  await api(c, messages, null, 404);
  await act(a,'invite',b);
  assert.notEqual((await act(b,'accept',a)).partyChatId, partyChatId);
});

test('COM party voice is private to the party, follows it and closes with it', async t => {
  const { com, api, fill, path, db, removed, kicked, owner } = await fixture(t);
  const [,a,b,c,d] = await fill(5);
  const act = (who, action, other) => com(who, { action, other: other.user.id });
  const join = (who, room, status) => api(who, `rooms/${room}/token`, {}, status);
  const rooms = async who => (await api(who, path)).group.rooms.map(r => r.id);
  assert.equal((await com(a)).partyVoiceId, undefined);
  await act(a,'invite',b);
  const { partyVoiceId } = await act(b,'accept',a);
  assert.ok(partyVoiceId);
  assert.equal((await com(a)).partyVoiceId, partyVoiceId);
  for (const p of [a,b]) {
    assert.ok((await join(p, partyVoiceId)).token);
    assert.ok((await rooms(p)).includes(partyVoiceId));
  }
  // Nobody else sees it or gets in, the server's owner included, until they're in the party.
  await act(a,'invite',c);
  for (const p of [owner,c]) {
    await join(p, partyVoiceId, 404);
    assert.ok(!(await rooms(p)).includes(partyVoiceId));
  }
  await act(c,'accept',a);
  await join(c, partyVoiceId);
  // The same room under a new leader. Someone kicked is taken out of the call, the others stay.
  await act(a,'transfer',c);
  assert.equal((await com(c)).partyVoiceId, partyVoiceId);
  await act(c,'kick',b);
  await join(b, partyVoiceId, 404);
  assert.deepEqual(kicked.map(([room, id]) => [room.endsWith(partyVoiceId), id]), [[true, b.user.id]]);
  assert.equal(removed.length, 0);
  await join(a, partyVoiceId);
  // It stays through a search and a match, beside the team's own voice.
  await com(c, { action:'join', size:2 });
  for (const p of [b,d]) await com(p, { action:'join', size:2 });
  const game = await acceptAndVote(com, [a,b,c,d]);
  assert.equal((await com(a)).partyVoiceId, partyVoiceId);
  await join(a, partyVoiceId);
  for (const p of [a,b,c,d]) await com(p, { action:'cancel', matchId:game.id });
  removed.length = 0;
  await com(a, { action:'depart' });
  assert.ok(removed.length === 1 && removed[0].endsWith(partyVoiceId));
  await join(c, partyVoiceId, 404);
  assert.equal((await com(c)).partyVoiceId, undefined);
  assert.equal(db.prepare("SELECT count(*) n FROM rooms WHERE id LIKE 'com-party-%'").get().n, 0);
});

test('COM party voice opens for parties from before it and closes when the leader leaves the server', async t => {
  const { com, api, fill, path, db, removed, start } = await fixture(t);
  const [,a,b] = await fill(3);
  await com(a, { action:'invite', other:b.user.id });
  await com(b, { action:'accept', other:a.user.id });
  db.exec("DELETE FROM rooms WHERE id LIKE 'com-party-%'");
  await start();
  const { partyVoiceId } = await com(b);
  assert.ok((await api(b, `rooms/${partyVoiceId}/token`, {})).token);
  await api(a, path + '/leave', {});
  await api(b, `rooms/${partyVoiceId}/token`, {}, 404);
  t.mock.timers.tick(30_000);
  assert.ok(removed.some(room => room.endsWith(partyVoiceId)));
  assert.equal((await com(b)).partyVoiceId, undefined);
});

test('COM party voice rooms leave room for matches however many parties there are', async t => {
  const { com, fill, db, group } = await fixture(t);
  const people = await fill(4);
  await com(people[0], { action:'invite', other:people[1].user.id });
  await com(people[1], { action:'accept', other:people[0].user.id });
  const add = db.prepare('INSERT INTO rooms(id,group_id,name,created_at,view_roles) VALUES (?,?,?,?,?)');
  const party = db.prepare('INSERT INTO com_party(group_id,leader,user_id,seen,chat_id) VALUES (?,?,?,?,?)');
  const user = db.prepare('INSERT INTO users(id,email,username,password,created_at) VALUES (?,?,?,?,0)');
  const member = db.prepare('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,?)');
  for (let i = 0; i < 25; i++) {
    const id = 'extra' + i;
    user.run(id, id + '@example.test', id, '-');
    member.run(group.id, id, Date.now());
    party.run(group.id, id, id, Date.now(), 'chat' + i);
    add.run('com-party-chat' + i, group.id, 'Party voice', Date.now(), '');
  }
  for (const p of [people[0], people[2], people[3]]) await com(p, { action:'join', size:2 });
  assert.ok((await acceptAndVote(com, people)).room.id);
  assert.equal(db.prepare("SELECT count(*) n FROM rooms WHERE id LIKE 'com-party-%'").get().n, 26);
});

test('COM leaders can revoke, transfer and kick only within their idle party', async t => {
  const { com, fill, start } = await fixture(t);
  const [a,b,c,d] = await fill(4);
  const act = (who, action, other, code) => com(who, { action,other:other.user.id }, code);
  for (const person of [b,c]) {
    await act(a,'invite',person);
    await act(person,'accept',a);
  }
  await act(a,'invite',d);
  assert.equal((await com(b)).pending[0].id,d.user.id);
  await act(a,'revoke',d);
  await act(d,'accept',a,409);
  await act(a,'invite',d);
  for (const action of ['transfer','kick']) {
    await act(b,action,c,403);
    await act(a,action,d,409);
    await act(a,action,a,400);
  }
  await act(a,'transfer',c);
  await start();
  assert.equal((await com(a)).party[0].id,c.user.id);
  await act(d,'accept',a,409);
  await act(a,'kick',b,403);
  await act(c,'kick',b);
  assert.deepEqual((await com(b)).party,[]);
  assert.equal((await com(c,{ action:'join',size:2 })).queued,2);
  await act(c,'transfer',a,409);
  await act(c,'kick',a,409);
  await com(c,{action:'leave'});
  await act(c,'kick',a);
  assert.deepEqual((await com(c)).party,[]);
  assert.deepEqual((await com(a)).party,[]);
});

test('COM exposes only the owner-written update channel on older or unknown builds', async t => {
  const { db, api, com, path, group, owner, signup, invite, start } = await fixture(t);
  const guest = await signup('oldclient');
  const old = { ...guest, build: '2254' };
  const updates = group.channels.find(c => c.name === 'update-required');
  assert.equal(updates.kind, 'text');
  assert.equal(updates.canSend, true);
  assert.deepEqual((await invite(old)).group.channels.map(c => c.id), [updates.id]);
  const global = group.channels.find(c => c.name === 'global');
  const messages = 'channels/' + updates.id + '/messages';
  await api(owner, messages, { text: 'Install the update' });
  await api(owner, 'channels/' + global.id + '/messages', { text: 'Playing today' });
  await api(owner, 'channels/' + updates.id, null, 403, 'DELETE');
  await api(owner, 'channels/' + updates.id, { sendRoles: null }, 403, 'PATCH');
  db.prepare("INSERT INTO rooms(id,group_id,name,created_at) VALUES ('custom',?,'Custom room',0)").run(group.id);
  db.prepare('INSERT INTO com_admins VALUES (?,?)').run(group.id, guest.user.id);
  await start();
  for (const build of [null, '0', '2254', '2255x']) {
    const client = { ...guest, build };
    const limited = (await api(client, path)).group;
    assert.deepEqual(limited.channels.map(c => [c.id, c.kind, c.canSend]), [[updates.id, 'text', false]]);
    assert.deepEqual(limited.categories, []);
    assert.deepEqual(limited.rooms, []);
    assert.equal((await api(client, messages)).messages[0].text, 'Install the update');
    await api(client, messages, { text: 'No' }, 403);
    await com(client, null, 404);
    await com(client, { action: 'joinReady', size: 1 }, 404);
    await api(client, 'channels/' + global.id + '/messages', null, 404);
    await api(client, 'rooms/custom/token', {}, 404);
    assert.deepEqual((await api(client, path + '/search?q=Playing')).messages, []);
  }
  const oldOwner = { ...owner, build: '1440' };
  assert.deepEqual((await api(oldOwner, path)).group.channels.map(c => c.id), [updates.id]);
  await api(oldOwner, messages, { text: 'Updated instructions' });
  for (const build of ['2255', '2256']) {
    const client = { ...guest, build };
    const current = (await api(client, path)).group;
    assert.equal(current.channels[0].kind, 'com');
    assert.equal(current.channels.some(c => c.id === updates.id), false);
    await api(client, messages, null, 404);
    assert.equal((await com(client)).isAdmin, true);
    assert.equal((await api(old, path)).group.channels.length, 1);
  }
  const other = (await api(old, 'groups', { name: 'COM' })).group;
  assert.ok(other.channels.some(c => c.name === 'general' && c.canSend));
});

test('only the owner can pause COM, clearing queues and pending games while active games finish', async t => {
  const { db, com, fill, start, group, api } = await fixture(t);
  const [owner, a, b, c, d, e, f, g] = await fill(8);
  const join = { action: 'joinReady', size: 1 };
  const stop = { action: 'setMatchmaking', enabled: false };
  assert.equal((await com(owner)).paused, false);
  await com(a, stop, 403);
  db.prepare('INSERT INTO com_admins VALUES (?,?)').run(group.id, a.user.id);
  await com(a, stop, 403);
  await com(owner, { ...stop, enabled: 'false' }, 400);
  for (const u of [a, b]) await com(u, join);
  const active = await acceptAndVote(com, [a, b]);
  for (const u of [c, d]) await com(u, join);
  const matchId = (await com(c)).offer.id;
  for (const u of [c, d]) await com(u, { action: 'acceptMatch', matchId });
  for (const u of [e, f]) await com(u, join);
  assert.equal((await com(g, { ...join, size: 5 })).queued, 5);
  assert.equal((await com(owner, stop)).paused, true);
  await start();
  t.mock.timers.tick(25000);
  for (const u of [c, d, e, f, g]) {
    const state = await com(u, { action: 'pulse' });
    assert.equal(state.paused, true);
    assert.equal(state.readyCheck, false);
    assert.equal(state.queued, null);
    assert.equal(state.offer, undefined);
    assert.equal(state.match, undefined);
    assert.equal(state.cooldown, 0);
    assert.equal(state.liveMatches, 1);
    assert.ok(state.queues.every(q => q.waiting === 0));
  }
  await com(g, join, 409);
  await com(owner, { action: 'join', size: 2 }, 409);
  await com(c, { action: 'pickMap', matchId, vote: 'Warehouse' }, 409);
  assert.equal((await com(a)).match.id, active.id);
  await api(a, 'channels/' + active.chatId + '/messages', { text: 'Still playing' });
  const first = (await com(a)).match.team === 'A' ? a : b;
  await com(first, { action: 'lobby', matchId: active.id, lobby: 'match' });
  for (const u of [a,b]) await com(u, { action: 'vote', matchId: active.id, vote: 'A' });
  assert.equal((await com(first)).queues.find(q => q.size === 1).wins, 1);
  assert.equal((await com(owner, { ...stop, enabled: true })).paused, false);
  assert.equal((await com(g, join)).queued, 1);
});

test('COM reports verify who was in the match, keep evidence private and require staff review', async t => {
  const {people,owner,api,path,play,apply,start} = await moderation(t);
  const [,a,b,c,d] = people;
  const game = await play([a,b,c,d]);
  const team = p => game.players.find(x=>x.id===p.user.id).team;
  const target = [b,c,d].find(p=>team(p)!==team(a));
  const mate = [b,c,d].find(p=>team(p)===team(a));
  const reports = path+'/com/reports', tickets = path+'/com/tickets';
  const body = {target:target.user.id,game:game.id,proof:'clip at 00:45',reason:'griefing'};
  assert.equal((await api(a,path+'/com/profiles/'+body.target)).encounters[0].id,game.id);
  for (const reason of ['junk','correction','constructor',5]) await api(a,reports,{...body,reason},400);
  await api(a,reports,{...body,proof:' '},400);
  await api(owner,reports,body,403);
  assert.ok((await api(a,path+'/com/opponents')).opponents.some(p=>p.id===body.target && p.games[0].id===game.id));
  // A team killer's own team can report them too, but nobody can report themselves.
  assert.equal((await api(a,path+'/com/profiles/'+mate.user.id)).encounters[0].id,game.id);
  assert.deepEqual((await api(a,path+'/com/opponents')).opponents.map(p=>p.id).sort(),[b,c,d].map(p=>p.user.id).sort());
  const { chatId } = await api(a,reports,body);
  await api(a,reports,body,409);
  assert.ok(!(await api(a,path+'/com/opponents')).opponents.some(p=>p.id===body.target));
  await api(a,tickets,{close:1},403);
  const [ticket] = (await api(owner,tickets,{})).tickets;
  assert.equal(ticket.proof,body.proof);
  assert.equal(ticket.reason,'griefing');
  assert.equal(ticket.target,body.target);
  await api(target,tickets,{close:ticket.id},403);
  await apply(owner,mate,{action:'grant'});
  assert.equal((await api(mate,tickets,{})).tickets.length,1);
  assert.equal(ticket.chatId,chatId);

  // The report is its own channel under ticket, for its reporter and staff only.
  const channels = async who => (await api(who,path)).group.channels.filter(c=>['com-ticket','com-report'].includes(c.kind));
  const messages = 'channels/'+chatId+'/messages';
  for (const who of [a,owner,mate]) {
    const [entry,report] = await channels(who);
    assert.equal(entry.name,'ticket');
    assert.equal(report.id,chatId);
    assert.equal(report.categoryId,entry.categoryId);
    assert.ok(report.position>entry.position);
  }
  assert.equal((await channels(owner))[1].unread,1);
  const other = [b,c,d].find(p=>p!==target && p!==mate);
  for (const who of [target,other]) {
    assert.deepEqual((await channels(who)).map(c=>c.kind),['com-ticket']);
    await api(who,messages,null,404);
    await api(who,messages,{text:'No'},404);
    assert.deepEqual((await api(who,tickets,{})).tickets,[]);
  }
  assert.match((await api(owner,messages)).messages[0].text,/^Report: \S+ · Griefing\n[^]*clip at 00:45/);
  await api(owner,messages,{text:'Do you have a longer clip?'});
  await api(a,messages,{text:'Yes'});
  assert.equal((await api(mate,messages)).messages.length,3);
  await api(owner,'channels/'+(await channels(a))[0].id+'/messages',{text:'No'},400);
  await api(owner,'channels/'+chatId,{name:'x'},403,'PATCH');
  await api(owner,'channels/'+chatId,null,403,'DELETE');

  // Staff never see a report about themselves.
  await apply(owner,target,{action:'grant'});
  await api(target,messages,null,404);
  assert.deepEqual((await api(target,tickets,{close:ticket.id})).tickets,[]);
  await start();
  assert.equal((await channels(a)).length,2);

  assert.deepEqual((await api(mate,tickets,{close:ticket.id})).tickets,[]);
  for (const who of [a,owner,mate]) {
    assert.equal((await channels(who)).length,1);
    await api(who,messages,null,404);
  }
  const [mine] = (await api(a,tickets,{})).tickets;
  assert.equal(mine.closed,true);
  assert.equal(mine.chatId,undefined);
});

test('a COM teammate can be reported, during the match too, and an app that doesn’t ask why still can', async t => {
  const {people,owner,com,api,path,play} = await moderation(t);
  const [,a,b,c,d] = people;
  const report = (from,on,game,more,code) =>
    api(from,path+'/com/reports',{target:on.user.id,game:game.id,proof:'clip',...more},code);
  const played = await play([a,b,c,d]);
  const mateOf = (game,p) => [a,b,c,d].find(x => x!==p &&
    game.players.find(y=>y.id===x.user.id).team===game.players.find(y=>y.id===p.user.id).team);
  await report(a,mateOf(played,a),played,{reason:'teamkill'});
  for (const p of [a,b,c,d]) await com(p,{action:'join',size:2});
  const open = await acceptAndVote(com,[a,b,c,d]);
  assert.equal((await api(b,path+'/com/opponents')).opponents.length,3);
  await report(b,mateOf(open,b),open);
  assert.deepEqual((await api(owner,path+'/com/tickets',{})).tickets.map(x=>x.reason),[null,'teamkill']);
  const log = (await api(owner,path+'/com/staff/log?topic=player')).events.filter(e=>e.kind==='report');
  assert.deepEqual(log.map(e=>e.reason),[undefined,'teamkill']);
});

test('COM preset timeouts go up for each offence by itself, and lifting one takes it back', async t => {
  const {owner,mod,other,com,review,apply,api,path,db} = await moderation(t);
  await apply(owner,mod,{action:'staff'});
  const give = (reason,more) => apply(mod,other,{action:'timeout',reason,...more});
  const lift = () => apply(mod,other,{action:'lift',reason:'correction'});
  const counts = async () => Object.fromEntries((await review(mod,other,{action:'inspect'})).offences
    .filter(o=>o.count).map(o=>[o.reason,o.count]));
  // As if everything so far happened a month ago.
  const later = () => db.exec('UPDATE com_actions SET at=at-2592000000; DELETE FROM com_timeouts');
  const { offences } = await review(mod,other,{action:'inspect'});
  assert.deepEqual(offences.map(o=>o.reason),['teamkill','griefing','afk','toxicity','cheating','abuse']);
  for (const { steps } of offences) {
    assert.deepEqual(steps,[...new Set(steps)].sort((a,b)=>a-b));
    assert.ok(steps[0]>=1 && steps.at(-1)<=43200);
  }
  // Every other reason needs a time.
  for (const reason of ['other','correction']) await review(mod,other,{action:'timeout',reason},400);

  const [first,second] = offences[0].steps;
  assert.deepEqual([(await give('teamkill')).minutes,(await com(other)).cooldown,(await com(other)).timeoutReason],
    [first,first*60,'teamkill']);
  later();
  const preview = await review(mod,other,{action:'timeout',reason:'teamkill'});
  assert.deepEqual([preview.minutes,preview.offence],[second,2]);
  await give('teamkill');
  assert.equal((await com(other)).cooldown,second*60);
  // Another offence starts at its own first step. The longer timeout stays, with its reason.
  assert.equal((await give('afk')).minutes,offences[2].steps[0]);
  assert.deepEqual([(await com(other)).cooldown,(await com(other)).timeoutReason],[second*60,'teamkill']);
  assert.deepEqual(await counts(),{teamkill:2,afk:1});
  const [afk,teamkill] = (await api(owner,path+'/com/staff/log?topic=staff')).events;
  assert.deepEqual([afk.offence,teamkill.offence,teamkill.minutes],[1,2,second]);

  // Lifting takes back what was running, not the one from a month ago.
  await lift();
  assert.equal((await com(other)).cooldown,0);
  assert.deepEqual(await counts(),{teamkill:1});
  // A time of your own counts as well. Past the last step, the last one repeats.
  await give('teamkill',{minutes:1});
  assert.equal((await com(other)).cooldown,60);
  for (let i=2;i<8;i++) { later(); await give('teamkill'); }
  assert.deepEqual([await counts(),(await com(other)).cooldown],[{teamkill:8},offences[0].steps.at(-1)*60]);
  // A confirmation from before someone else's timeout no longer counts.
  const old = await review(mod,other,{action:'timeout',reason:'abuse'});
  await apply(owner,other,{action:'timeout',reason:'abuse'});
  await review(mod,other,{action:'timeout',reason:'abuse',confirm:old.version},409);
});

test('COM says whose timeout keeps a party from searching, and what for only to themselves', async t => {
  const {owner,other,com,apply,db} = await moderation(t);
  const why = async u => { const s = await com(u); return [s.cooldown,s.timeoutReason,s.timeoutPlayer]; };
  await com(owner,{action:'invite',other:other.user.id});
  await com(other,{action:'accept',other:owner.user.id});
  await apply(owner,other,{action:'timeout',reason:'afk'});
  assert.deepEqual(await why(other),[900,'afk',undefined]);
  assert.deepEqual(await why(owner),[900,undefined,other.user.id]);
  // A missed game that lasts longer is what keeps them out: no reason of its own.
  db.prepare('INSERT INTO com_penalties VALUES (?,?,1,?)').run(other.user.id,Date.now(),Date.now()+7200_000);
  assert.deepEqual((await why(other)).slice(1),[undefined,undefined]);
});

test('A COM report tells its reporter and staff who it is about and how that game went', async t => {
  const {people,owner,api,path,play,apply,db,com} = await moderation(t);
  const [,a,b,c,d] = people;
  const game = await play([a,b,c,d]);
  const team = p => game.players.find(x=>x.id===p.user.id).team;
  const target = [b,c,d].find(p=>team(p)!==team(a)), other = [b,c,d].find(p=>p!==target);
  const { chatId } = await api(a,path+'/com/reports',{target:target.user.id,game:game.id,proof:'clip'});
  const about = path+'/com/reports/'+chatId;
  for (const who of [a,owner]) {
    const report = await api(who,about);
    assert.deepEqual([report.target.id,report.target.username],[target.user.id,target.user.username]);
    assert.equal(report.reporter.id,a.user.id);
    assert.equal(report.game.id,game.id);
    assert.equal(report.live,false);
    // The game as the reported player had it, with everyone in it.
    assert.equal(report.result.outcome,team(target)==='A' ? 'win' : 'loss');
    assert.equal(report.result.size,2);
    assert.equal(report.result.map,report.game.map);
    assert.equal(report.result.scoreboard.length,4);
  }
  await api(target,about,null,404);
  await api(other,about,null,404);
  await api(a,path+'/com/reports/nothing',null,404);

  // Someone who blocks whoever looks into the report stays on its scoreboard; their profile is still closed to them.
  await api(target,'blocks/'+owner.user.id,{});
  assert.ok((await api(owner,about)).result.scoreboard.some(p=>p.id===target.user.id));
  await api(owner,path+'/com/profiles/'+target.user.id,null,404);
  await api(target,'blocks/'+owner.user.id,null,200,'DELETE');

  // A staff member who's reported doesn't get to it either.
  await apply(owner,target,{action:'grant'});
  await api(target,about,null,404);

  // A game reported while it's played has no stats until it's over.
  for (const p of [a,b]) await com(p,{action:'join',size:1});
  const live = await acceptAndVote(com,[a,b]);
  const second = await api(a,path+'/com/reports',{target:b.user.id,game:live.id,proof:'clip'});
  const playing = await api(a,path+'/com/reports/'+second.chatId);
  assert.equal(playing.live,true);
  assert.equal(playing.result,null);
  assert.equal(playing.game.size,1);
});

test('COM admins void a reported game for everyone in it, or set its result, from the report', async t => {
  const {people,owner,mod,api,path,play,apply,com} = await moderation(t);
  const [, ,a,b,c] = people, endpoint = path+'/com/staff/result', players = [owner,a,b,c];
  await apply(owner,mod,{action:'staff'});
  const rank = async u => (({ rating, wins, losses }) => [rating, wins, losses])((await com(u)).queues[1]);
  const ranks = () => Promise.all(players.map(rank));
  const game = await play(players), after = await ranks();
  const side = u => game.players.find(p=>p.id===u.user.id).team;
  const { chatId } = await api(a,path+'/com/reports',{target:b.user.id,game:game.id,proof:'clip',reason:'cheating'});
  const about = who => api(who,path+'/com/reports/'+chatId);
  assert.deepEqual([(await about(owner)).canCorrect,(await about(owner)).reason],[true,'cheating']);
  // Not the reporter, COM staff, or an admin who played in it: only the server's owner may still.
  assert.equal((await about(a)).canCorrect,false);
  assert.equal((await about(mod)).canCorrect,false);
  const body = { matchId:game.id, void:true, reason:'cheating', note:' Aimbot ' };
  await api(mod,endpoint,body,403);
  await apply(owner,c,{action:'grant'});
  assert.equal((await about(c)).canCorrect,false);
  await api(c,endpoint,body,403);
  await apply(owner,mod,{action:'grant'});
  assert.equal((await about(mod)).canCorrect,true);

  for (const wrong of [{reason:'junk'},{reason:undefined},{note:5},{note:'x'.repeat(201)}]) await api(mod,endpoint,{...body,...wrong},400);
  await api(mod,endpoint,{...body,matchId:'legacy'},409);
  assert.deepEqual((({rated,voided})=>[rated,voided])(await api(mod,endpoint,{matchId:game.id})),[true,false]);
  const preview = await api(mod,endpoint,body);
  assert.deepEqual(await ranks(),after); // Only looking changes nothing.
  assert.deepEqual(preview.changes.map(p=>[p.id,p.after]).sort(),players.map(p=>[p.user.id,1000]).sort());
  await api(mod,endpoint,{...body,reason:'other',confirm:preview.version},409);
  await api(mod,endpoint,{...body,confirm:preview.version});
  for (const p of players) {
    assert.deepEqual(await rank(p),[1000,0,0]);
    assert.deepEqual((await api(p,path+'/com/history')).history.map(g=>g.outcome),['reverted']);
  }
  await api(mod,endpoint,body,409); // Once.
  // The report shows it, and so does the log, on the game itself too.
  assert.equal((await about(a)).result.outcome,'reverted');
  const log = async () => (await api(owner,path+'/com/staff/log?match='+game.id)).events;
  const [entry] = await log(), ended = (await log()).find(e=>e.kind==='ended');
  assert.deepEqual([entry.kind,entry.target,entry.actor.id,entry.reason,entry.note,entry.size,entry.changes.length],
    ['revert',null,mod.user.id,'cheating','Aimbot',2,4]);
  assert.equal(ended.voided,true);

  // Its result can still be set, and then it counts again.
  const now = await api(mod,endpoint,{matchId:game.id});
  assert.deepEqual([now.rated,now.voided,now.winner],[false,true,'A']);
  const result = { matchId:game.id, winner:'B', left:false, scores:[], players:[] };
  await api(mod,endpoint,{...result,confirm:(await api(mod,endpoint,result)).version});
  for (const p of players) assert.deepEqual((await rank(p)).slice(1),side(p)==='B' ? [1,0] : [0,1]);
  assert.equal((await log()).find(e=>e.kind==='ended').voided,undefined);
  // Someone who left the server since gets theirs back too.
  await api(b,path+'/leave',{});
  await api(owner,endpoint,{...body,confirm:(await api(owner,endpoint,body)).version});
  for (const p of [owner,a,c]) assert.deepEqual(await rank(p),[1000,0,0]);

  // Not while it's still being played.
  for (const p of [a,c]) await com(p,{action:'join',size:1});
  const live = await acceptAndVote(com,[a,c]);
  const second = await api(a,path+'/com/reports',{target:c.user.id,game:live.id,proof:'clip'});
  assert.equal((await api(owner,path+'/com/reports/'+second.chatId)).canCorrect,false);
  await api(owner,endpoint,{...body,matchId:live.id},409);
});

test('COM gives reports from before channels their own one, and drops it with the reported account', async t => {
  const {people,owner,api,path,play,db,start} = await moderation(t);
  const [,a,b] = people;
  const game = await play([a,b]);
  await api(a,path+'/com/reports',{target:b.user.id,game:game.id,proof:'clip'});
  db.exec("UPDATE com_reports SET chat_id=NULL; DELETE FROM channels WHERE kind IN ('com-report','com-ticket'); DELETE FROM categories WHERE name='Report'");
  await start();
  await start();
  const { categories, channels } = (await api(owner,path)).group;
  assert.equal(categories.filter(c=>c.name==='Report').length,1);
  assert.equal(channels.filter(c=>c.kind==='com-ticket').length,1);
  assert.equal(channels.filter(c=>c.kind==='com-report').length,1);
  db.prepare('DELETE FROM users WHERE id=?').run(b.user.id);
  assert.equal(db.prepare("SELECT count(*) n FROM channels WHERE kind='com-report'").get().n,0);
});

test('COM Friends lists only your friends with their queue, party or match, and nothing for someone who looks offline', async t => {
  const { com, api, fill, path, db, signup } = await fixture(t);
  const [me, solo, lead, mate, stranger] = await fill(5);
  const outside = await signup('outside');
  const befriend = db.prepare('INSERT INTO friends(user_id,friend_id,created_at) VALUES (?,?,0)');
  for (const p of [solo, lead, mate, outside]) {
    befriend.run(me.user.id, p.user.id);
    befriend.run(p.user.id, me.user.id);
  }
  const list = async () => Object.fromEntries((await api(me, path + '/com/friends')).friends.map(({ id, ...f }) => [id, f]));
  const doing = async p => {
    const { activity, size, party } = (await list())[p.user.id];
    return [activity, size, party].filter(v => v !== undefined);
  };
  let all = await list();
  assert.deepEqual(Object.keys(all).sort(), [solo, lead, mate, outside].map(p => p.user.id).sort());
  assert.equal(all[outside.user.id].member, false);
  assert.equal(all[solo.user.id].member, true);
  assert.deepEqual(await doing(solo), []);
  await api(outside, path + '/com/friends', null, 404);

  await com(lead, { action:'invite', other:mate.user.id });
  await com(mate, { action:'accept', other:lead.user.id });
  assert.deepEqual(await doing(mate), ['party', 2]);
  await com(lead, { action:'join', size:2 });
  assert.deepEqual(await doing(mate), ['queue', 2]);
  await com(solo, { action:'join', size:1 });
  assert.deepEqual(await doing(solo), ['queue', 1]);
  await com(stranger, { action:'join', size:1 });
  assert.ok((await com(solo)).offer);
  assert.deepEqual(await doing(solo), ['queue', 1]); // not a game until the map is chosen
  await acceptAndVote(com, [solo, stranger]);
  assert.deepEqual(await doing(solo), ['match', 1]);
  assert.equal((await list())[stranger.user.id], undefined);

  db.prepare("UPDATE users SET status='offline' WHERE id=?").run(solo.user.id);
  all = await list();
  assert.equal(all[solo.user.id].status, 'offline');
  assert.deepEqual(await doing(solo), []);
  await api(lead, `restricts/${me.user.id}`, {});
  assert.equal((await list())[lead.user.id].status, 'offline');
  assert.deepEqual(await doing(lead), []);
});

test('COM staff log: games from found to finished, joining a chat openly, closing a game and who may do what', async t => {
  const { db, com, api, path, people, owner, apply, play, start } = await moderation(t);
  const [, mod, a, b, player] = people;
  const staff = path + '/com/staff', log = async (u, query = '') => (await api(u, staff + '/log' + query)).events;
  const channel = async u => (await api(u, path)).group.channels.find(c => c.kind === 'com-log');
  for (const endpoint of [staff, staff + '/log']) await api(player, endpoint, null, 403);
  await api(player, staff, { action: 'join', matchId: 'x' }, 403);
  assert.equal(await channel(player), undefined);
  const { id: logChannel } = await channel(owner);
  await api(player, 'channels/' + logChannel + '/messages', null, 404);
  await api(owner, 'channels/' + logChannel + '/messages', { text: 'hi' }, 400);
  await apply(owner, mod, { action: 'grant' });
  assert.ok(await channel(mod));

  await com(a, { action: 'join', size: 1 });
  let view = await api(mod, staff);
  assert.equal(view.queue[0].players[0].id, a.user.id);
  assert.deepEqual(view.games, []);
  await com(b, { action: 'join', size: 1 });
  view = await api(mod, staff);
  const pending = view.games[0];
  assert.equal(pending.stage, 'ready');
  await api(mod, staff, { action: 'join', matchId: pending.id }, 409);
  await com(a, { action: 'declineMatch', matchId: pending.id });
  assert.equal((await log(mod))[0].why, 'declined');
  assert.equal((await log(mod))[0].by, a.user.id);

  t.mock.timers.tick(120_000);
  for (const u of [a, b]) await com(u, { action: 'join', size: 1 });
  const game = await acceptAndVote(com, [a, b]);
  const messages = 'channels/' + game.id + '/messages';
  await api(a, messages, { text: 'gl' });
  for (const u of [owner, mod]) await api(u, messages, null, 404);
  view = await api(mod, staff, { action: 'join', matchId: game.id });
  assert.equal(view.games[0].watching, true);
  assert.equal(view.games[0].password, undefined);
  await api(mod, staff, { action: 'join', matchId: game.id });
  const seen = (await api(a, messages)).messages;
  assert.deepEqual(seen.map(m => m.kind ?? 'text'), ['text', 'join']);
  assert.match(seen[1].text, /COM staff/);
  await api(mod, messages, { text: 'Hello' });
  await api(owner, messages, null, 404);
  await start();
  await api(mod, messages);
  await api(mod, staff, { action: 'leave', matchId: game.id });
  await api(mod, messages, null, 404);
  await api(mod, staff, { action: 'join', matchId: game.id });
  await apply(owner, mod, { action: 'revoke' });
  await api(mod, messages, null, 404);
  await api(mod, staff, null, 403);
  await apply(owner, mod, { action: 'grant' });
  await api(mod, messages, null, 404);

  const close = { action: 'close', matchId: game.id, reason: 'toxicity', note: 'Fighting' };
  await api(mod, staff, { ...close, reason: 'bored' }, 400);
  await apply(owner, a, { action: 'grant' });
  await api(a, staff, { ...close }, 403); // Playing in it.
  await api(mod, staff, close);
  assert.equal((await com(a)).match, undefined);
  await api(mod, staff, close, 409);
  await api(a, messages, null, 404);
  assert.equal(db.prepare('SELECT count(*) n FROM com_watchers').get().n, 0);
  assert.equal((await com(a)).queues.find(q => q.size === 1).rating, 1000);
  const about = await log(mod, '?match=' + game.id);
  assert.deepEqual(about.map(e => e.kind), ['ended', 'close', 'watch', 'unwatch', 'watch', 'opened', 'found']);
  assert.equal(about[0].why, 'staff');
  assert.equal(about[1].note, 'Fighting');
  assert.equal(about[1].actor.id, mod.user.id);

  const rated = await play([a, b]);
  const [ended] = await log(mod, '?topic=game&match=' + rated.id);
  assert.equal(ended.winner, 'A');
  assert.equal(ended.players.length, 2);
  assert.ok(ended.players.every(p => p.username && p.delta === (p.team === 'A' ? 46 : -16)));
  assert.ok((await log(mod, '?topic=staff')).every(e => ['grant', 'revoke', 'watch', 'unwatch', 'close'].includes(e.kind)));
  assert.equal((await log(mod, '?search=nobody%25')).length, 0);
  assert.ok((await log(mod, '?search=' + a.user.username.slice(0, 5))).length > 3);
  await api(mod, staff + '/log?topic=junk', null, 400);
  db.prepare('DELETE FROM users WHERE id=?').run(b.user.id);
  const [after] = await log(mod, '?topic=game&match=' + rated.id);
  assert.equal(after.players.filter(p => p.username === null && p.id === null).length, 1);
  assert.equal(after.players.length, 2);
  db.prepare('UPDATE com_log SET at=at-?').run(91 * 86400_000);
  t.mock.timers.tick(60_000);
  assert.equal(db.prepare('SELECT count(*) n FROM com_log').get().n, 0);
});

test('COM staff listen in on a team without taking its seat, and leave its voice with the chat', async t => {
  const { com, api, path, people, owner } = await moderation(t);
  const players = people.slice(1), staff = path + '/com/staff';
  for (const u of players) await com(u, { action: 'join', size: 2 });
  const game = await acceptAndVote(com, players);
  await api(owner, 'rooms/' + game.room.id + '/token', {}, 404);
  const [live] = (await api(owner, staff, { action: 'join', matchId: game.id })).games;
  assert.equal(live.rooms.length, 2);
  for (const room of live.rooms) await api(owner, 'rooms/' + room.id + '/token', {});
  for (const u of players) await api(u, 'rooms/' + (await com(u)).match.room.id + '/token', {});
  await api(owner, staff, { action: 'leave', matchId: game.id });
  await api(owner, 'rooms/' + live.rooms[0].id + '/token', {}, 404);
});

test('COM staff access never opens a private party chat', async t => {
  const { com, api, path, people, owner } = await moderation(t);
  const [, a, b] = people;
  await com(a, { action: 'invite', other: b.user.id });
  const { partyChatId } = await com(b, { action: 'accept', other: a.user.id });
  const messages = 'channels/' + partyChatId + '/messages';
  await api(a, messages, { text: 'Private' });
  await api(owner, path + '/com/staff', { action: 'join', matchId: partyChatId }, 409);
  await api(owner, messages, null, 404);
});

test('a reported staff member never sees the report about them in the log', async t => {
  const { people, owner, api, path, play, apply } = await moderation(t);
  const [, a, b] = people;
  const game = await play([a, b]);
  await api(a, path + '/com/reports', { target: b.user.id, game: game.id, proof: 'clip' });
  await apply(owner, b, { action: 'grant' });
  const reports = async u => (await api(u, path + '/com/staff/log?topic=player')).events.filter(e => e.kind === 'report');
  assert.equal((await reports(owner)).length, 1);
  assert.equal((await reports(b)).length, 0);
});

test('the staff log reaches an existing COM server once and starts with earlier admin actions', async t => {
  const { db, path, owner, api, apply, people, start } = await moderation(t);
  await apply(owner, people[2], { action: 'timeout', minutes: 15, reason: 'toxicity' });
  db.exec(`DELETE FROM channels WHERE kind='com-log'; DROP TABLE com_log_people; DROP TABLE com_log; DROP TABLE com_watchers`);
  for (let i = 0; i < 2; i++) {
    await start();
    assert.equal((await api(owner, path)).group.channels.filter(c => c.kind === 'com-log').length, 1);
    const { events } = await api(owner, path + '/com/staff/log');
    assert.deepEqual(events.map(e => [e.kind, e.reason, e.minutes]), [['timeout', 'toxicity', 15]]);
  }
});

test('COM admins set the result of a game that ended without one, and correct it without counting it twice', async t => {
  const { host, a, b, one, two, advance, com, api, path, db, owner, fill, join } = await startedGame(t);
  const { match } = await com(a), stayed = match.team, gone = stayed === 'A' ? 'B' : 'A';
  // Everyone drops out at once: nobody won, and nothing is in anyone's history.
  Object.assign(host, { status: 'ended', players: [] });
  await advance(5);
  assert.equal((await com(a)).result.outcome, 'failed');
  assert.equal((await api(a, path + '/com/history')).history.length, 0);
  const endpoint = path + '/com/staff/result', matchId = match.id;
  const [, , admin, , player] = await fill(5);
  const grant = async (user, action) => {
    const body = { action, target: user.user.id };
    await api(owner, path + '/com/admin', { ...body, confirm: (await api(owner, path + '/com/admin', body)).version });
  };
  await api(player, endpoint, { matchId }, 403);
  await grant(player, 'staff');
  await api(player, endpoint, { matchId }, 403);
  assert.equal((await api(player, path + '/com/staff/log')).canCorrect, false);
  await grant(admin, 'grant');
  assert.equal((await api(admin, path + '/com/staff/log')).canCorrect, true);
  await api(admin, endpoint, { matchId: 'none' }, 409);

  const before = await api(admin, endpoint, { matchId });
  assert.deepEqual([before.winner, before.left, before.size, before.map], [null, false, 1, 'Warehouse']);
  assert.deepEqual(before.players.map(p => p.id).sort(), [a.user.id, b.user.id].sort());
  const stats = (u, kills, deaths, assists) => ({ id: u.user.id, kills, deaths, assists, damage: null });
  const result = { matchId, winner: stayed, left: true, scores: stayed === 'A' ? [13, 1] : [1, 13], note: 'They left',
    players: [stats(a, 15, 4, 3), stats(b, 3, 14, 2)] };
  for (const wrong of [{ winner: 'C' }, { left: null }, { scores: [13] }, { scores: [13, -1] }, { scores: [13, null] }, { players: null },
    { players: [stats(admin, 1, 1, 1)] }, { players: [stats(a, 1.5, 1, 1)] }, { note: 5 }]) {
    await api(admin, endpoint, { ...result, ...wrong }, 400);
  }
  const apply = async (body, by = admin) => {
    const { version, changes } = await api(by, endpoint, body);
    await api(by, endpoint, { ...body, confirm: version });
    return changes;
  };
  const rank = async u => { const r = (await com(u)).queues[2]; return [r.rating, r.wins, r.losses]; };
  const preview = await api(admin, endpoint, result);
  assert.deepEqual(await rank(a), [1000, 0, 0]); // Only looking changes nothing.
  await apply(result);
  await api(admin, endpoint, { ...result, confirm: preview.version }, 409);
  assert.deepEqual([await rank(a), await rank(b)], [[1046, 1, 0], [968, 0, 1]]);
  for (const u of [a, b]) {
    const state = await com(u);
    assert.deepEqual([state.result, state.roomNotice], [null, undefined]);
  }
  const [mine] = (await api(a, path + '/com/history')).history, [theirs] = (await api(b, path + '/com/history')).history;
  assert.deepEqual([mine.outcome, mine.delta, mine.rating, mine.kills, mine.damage, mine.left, mine.team], ['win', 46, 1046, 15, null, true, stayed]);
  assert.deepEqual([theirs.outcome, theirs.delta, theirs.deaths, theirs.scoreboard.length], ['loss', -32, 14, 2]);
  assert.equal((await api(a, path + '/com/missions')).missions.find(m => m.id === 'wins').value, 1);
  const about = async query => (await api(admin, path + '/com/staff/log?match=' + matchId + query)).events;
  for (const topic of ['game', 'staff']) {
    const [event] = await about('&topic=' + topic);
    assert.deepEqual([event.kind, event.winner, event.left, event.note, event.actor.id], ['result', stayed, gone, 'They left', admin.user.id]);
  }

  // A game played since keeps what it gave.
  t.mock.timers.tick(300_000);
  Object.assign(host, { status: 'open', players: [one, two], results: [] });
  await join();
  await advance(together);
  host.results = [{ ended_at: 100, winning_team: 0, rounds_played: 6, scores: [4, 2], players: [one, two] }];
  await advance(5);
  const [later] = await rank(a), won = later - 1046;
  assert.ok(won > 0);
  // Not left after all: a normal loss, and as in any game how well they played counts.
  const now = await api(admin, endpoint, { matchId });
  assert.deepEqual([now.winner, now.left, now.scores], [stayed, true, result.scores]);
  assert.equal(now.players.find(p => p.id === a.user.id).kills, 15);
  await apply({ ...result, left: false });
  const again = (await api(a, path + '/com/history')).history.find(g => g.kills === 15);
  assert.ok(again.delta > 46);
  assert.deepEqual(await rank(a), [1000 + again.delta + won, 2, 0]);
  // The other team won. Without stats only the result counts.
  const bare = { matchId, winner: gone, left: false, scores: [], players: [a, b].map(u => stats(u, null, null, null)) };
  const changes = await apply(bare);
  assert.deepEqual(await rank(a), [1000 - 16 + won, 1, 1]);
  assert.deepEqual(changes.map(c => c.wins + c.losses), [0, 0]);
  assert.equal((await api(a, path + '/com/history')).history.length, 2);
  // The Elo shown after the later game follows every correction.
  const shown = async () => (await api(a, path + '/com/history')).history.map(g => g.rating ?? null);
  assert.deepEqual(await shown(), [1000 - 16 + won, 1000 - 16]);
  // Reverting the game takes back exactly that, and it can be rated again.
  const undo = { action: 'revert', target: a.user.id, matchId, reason: 'correction' };
  await api(owner, path + '/com/admin', { ...undo, confirm: (await api(owner, path + '/com/admin', undo)).version });
  assert.deepEqual(await rank(a), [1000 + won, 1, 0]);
  assert.deepEqual(await shown(), [1000 + won, null]);
  await apply(bare);
  assert.deepEqual(await rank(a), [1000 - 16 + won, 1, 1]);
  assert.deepEqual(await shown(), [1000 - 16 + won, 1000 - 16]);

  // Not a game they played in, except for the server's owner.
  assert.equal(a, owner);
  await api(owner, endpoint, { matchId });
  await grant(b, 'grant');
  await api(b, endpoint, { matchId }, 403);
  // An account that's gone since doesn't keep the others from getting theirs.
  db.prepare('DELETE FROM users WHERE id=?').run(b.user.id);
  await apply({ ...result, players: [stats(a, 15, 4, 3)] });
  assert.deepEqual(await rank(a), [1046 + won, 2, 0]);
  assert.equal((await about(''))[0].players.filter(p => p.id === null).length, 1);
  await apply({ ...result, players: [] });
  assert.deepEqual(await rank(a), [1046 + won, 2, 0]);
});

test('a COM party with a lower player plays at its highest Elo, and correcting the game keeps what that player got', async t => {
  const { api, com, path, owner, db, people, play } = await moderation(t);
  const [low, high, x, y] = people.slice(1), endpoint = path + '/com/staff/result';
  const elo = db.prepare('INSERT INTO com_ratings VALUES (?,2,?,6,4)');
  for (const [u, rating] of [[low, 1000], [high, 2000], [x, 2000], [y, 2000]]) elo.run(u.user.id, rating);
  await com(low, { action: 'invite', other: high.user.id });
  await com(high, { action: 'accept', other: low.user.id });
  const rating = async u => (await com(u)).queues[1].rating;
  // The leader searches for both, whoever it is.
  await com(low, { action: 'join', size: 2 });
  for (const u of [x, y]) await com(u, { action: 'join', size: 2 });
  const game = await acceptAndVote(com, [low, high, x, y]);
  const teamOf = u => game.players.find(p => p.id === u.user.id).team, side = teamOf(low);
  assert.equal(teamOf(high), side);
  for (const team of ['A', 'B']) {
    const captain = [low, high, x, y].find(u => game.players.some(p => p.id === u.user.id && p.team === team && p.captain));
    if (team === 'A') await com(captain, { action: 'lobby', matchId: game.id, lobby: 'Game' });
    await com(captain, { action: 'vote', matchId: game.id, vote: side });
  }
  const now = () => Promise.all([low, high, x, y].map(rating));
  assert.deepEqual(await now(), [1032, 2030, 1970, 1970]);
  const other = side === 'A' ? 'B' : 'A';
  const same = { matchId: game.id, winner: side, left: false, scores: [], players: [] };
  for (const c of (await api(owner, endpoint, same)).changes) assert.equal(c.before, c.after);
  const apply = async body => api(owner, endpoint, { ...body, confirm: (await api(owner, endpoint, body)).version });
  await apply({ ...same, winner: other });
  assert.deepEqual(await now(), [999, 1998, 2002, 2002]);
  await apply(same); // Also from the corrected result.
  assert.deepEqual(await now(), [1032, 2030, 1970, 1970]);
});

test('correcting a COM game goes by the teams’ Elo back then and leaves a no-show’s penalty alone', async t => {
  const { api, com, path, owner, db, people, play } = await moderation(t);
  const players = people.slice(1), endpoint = path + '/com/staff/result';
  const rate = db.prepare('INSERT INTO com_ratings VALUES (?,2,?,6,4)');
  for (const [i, p] of players.entries()) rate.run(p.user.id, i ? 1000 : 1060);
  const game = await play(players), rating = async u => (await com(u)).queues[1].rating;
  const teamOf = u => game.players.find(p => p.id === u.user.id).team;
  const first = new Map();
  for (const p of players) first.set(p, await rating(p));
  // Something else changed their Elo since. The game is still worth what it was.
  db.prepare('UPDATE com_ratings SET rating=rating+500 WHERE user_id=?').run(players[1].user.id);
  const same = { matchId: game.id, winner: 'A', left: false, scores: [], players: [] };
  for (const c of (await api(owner, endpoint, same)).changes) assert.equal(c.before, c.after);
  const swapped = { ...same, winner: 'B' };
  const { version, changes } = await api(owner, endpoint, swapped);
  assert.equal(changes.length, 4);
  await api(owner, endpoint, { ...swapped, confirm: version });
  for (const p of players) {
    const now = await rating(p), change = now - first.get(p) - (p === players[1] ? 500 : 0);
    assert.equal(change, teamOf(p) === 'B' ? 32 : -32);
  }
  const late = players.find(p => teamOf(p) === 'A');
  db.prepare("UPDATE com_history SET summary=json_set(summary,'$.outcome','missed','$.delta',-100) WHERE user_id=?").run(late.user.id);
  const review = await api(owner, endpoint, { ...same, left: true });
  assert.ok(!review.changes.some(c => c.id === late.user.id));
});

test('a COM match cancelled for not being accepted can still get the result of the game its players had', async t => {
  const { com, api, path, owner, people } = await moderation(t);
  const [, a, b] = people, endpoint = path + '/com/staff/result';
  for (const u of [a, b]) await com(u, { action: 'join', size: 1 });
  const { offer } = await com(a), matchId = offer.id;
  // Not while it can still be accepted.
  await api(owner, endpoint, { matchId }, 409);
  await com(a, { action: 'acceptMatch', matchId });
  t.mock.timers.tick(21_000);
  assert.equal((await com(b)).offer, undefined);
  const [event] = (await api(owner, path + '/com/staff/log?match=' + matchId)).events;
  assert.deepEqual([event.kind, event.why], ['cancelled', 'expired']);
  const game = await api(owner, endpoint, { matchId }), teamOf = u => game.players.find(p => p.id === u.user.id).team;
  assert.deepEqual([game.winner, game.scores, game.size], [null, [], 1]);
  const body = { matchId, winner: teamOf(a), left: true, scores: teamOf(a) === 'A' ? [13, 1] : [1, 13],
    players: [{ id: a.user.id, kills: 15, deaths: 4, assists: 3, damage: null }] };
  const { version, changes } = await api(owner, endpoint, body);
  assert.deepEqual(changes.map(c => c.after - c.before).toSorted((x, y) => x - y), [-32, 46]);
  await api(owner, endpoint, { ...body, confirm: version });
  assert.deepEqual((({ rating, wins, losses }) => [rating, wins, losses])((await com(a)).queues[2]), [1046, 1, 0]);
  assert.deepEqual((({ rating, wins, losses }) => [rating, wins, losses])((await com(b)).queues[2]), [968, 0, 1]);
  const [mine] = (await api(a, path + '/com/history')).history;
  assert.deepEqual([mine.outcome, mine.rating, mine.kills, mine.scoreboard.length, mine.ended], ['win', 1046, 15, 2, event.at]);
});

test('a COM walkout corrected to a normal loss takes back its timeout and strike', async t => {
  const { host, a, b, one, advance, com, api, path } = await startedGame(t);
  const { match } = await com(a), endpoint = path + '/com/staff/result';
  host.players = [one];
  await advance(125);
  assert.equal((await com(b)).cooldown, 300);
  const game = await api(a, endpoint, { matchId: match.id });
  assert.deepEqual([game.winner, game.left, game.scores.toSorted()], [match.team, true, [2, 4]]);
  const apply = async left => {
    const body = { matchId: match.id, winner: match.team, left, scores: game.scores, players: [] };
    const { version } = await api(a, endpoint, body);
    await api(a, endpoint, { ...body, confirm: version });
  };
  await apply(true); // Still a walkout.
  assert.equal((await com(b)).cooldown, 300);
  await apply(false);
  const now = await com(b);
  assert.deepEqual([now.cooldown, now.queues[2].losses], [0, 1]);
  assert.ok(now.queues[2].rating > 968);
  const [mine] = (await api(b, path + '/com/history')).history;
  assert.deepEqual([mine.left, mine.kills, mine.deaths], [undefined, 2, 4]);
});
