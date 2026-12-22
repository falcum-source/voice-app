// /search: Critical Ops players are looked up with the server's token; without one it isn't set up.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { createCops } from '../cops.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const quiet = { warn() {}, error() {} };

async function start(cops) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, cops }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token } = {}) => {
    const r = await fetch(base + path, { method, headers: { ...(token && { authorization: 'Bearer ' + token }) } });
    return { status: r.status, body: await r.json() };
  };
  const r = await fetch(base + '/api/signup', { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: 'c@example.com', username: 'copser', password: 'password123' }) });
  return { server, api, token: (await r.json()).token };
}

const profile = {
  basic_info: { user_id: 42, name: 'Player123', player_level: { level: 57 } },
  account_age: '1y', ban: null,
  clan: { basic_info: { id: 1, name: 'Tactical Squad', tag: 'TSQD' }, member_rank: 10 },
  stats: {
    seasonal_stats: [
      { season: 0, ranked: { k: 10, d: 5, a: 1, w: 2, l: 1 }, casual: { k: 5, d: 5, a: 0, w: 1, l: 1 }, custom: null },
      { season: 1, ranked: { k: 20, d: 10, a: 2, w: 3, l: 2 } },
    ],
    ranked: { rank: 7, highest_rank: 8, mmr: 2100, wins: 3, losses: 2, placement_matches_left: 0, global_position: 0 },
  },
};

test('without a token /search asks the old API, with no token sent', async () => {
  const asked = [];
  const fetchImpl = async (url, options) => {
    asked.push({ url: String(url), auth: options.headers.authorization });
    return { ok: true, status: 200, json: async () => [profile] };
  };
  const { server, api, token } = await start(createCops({ fetchImpl, log: quiet }));
  try {
    const r = await api('GET', '/api/cops/player?name=Player123', { token });
    assert.equal(r.status, 200);
    assert.equal(r.body.player.name, 'Player123');
    assert.match(asked[0].url, /\/api\/public\/profile\?usernames=Player123$/);
    assert.equal(asked[0].auth, undefined);
  } finally { server.close(); }
});

test('looks a player up with the token, sums their seasons, and keeps the answer', async () => {
  const asked = [];
  const fetchImpl = async (url, options) => {
    asked.push({ url: String(url), auth: options.headers.authorization });
    if (url.includes('Nobody')) return { ok: false, status: 404, text: async () => '{"error":{"code":"user_not_found"}}' };
    return { ok: true, status: 200, json: async () => [profile] };
  };
  const { server, api, token } = await start(createCops({ apiKey: 'cops_t', fetchImpl, log: quiet }));
  try {
    const r = await api('GET', '/api/cops/player?name=@Player123', { token });
    assert.equal(r.status, 200);
    const p = r.body.player;
    assert.equal(p.name, 'Player123');
    assert.equal(p.level, 57);
    assert.equal(p.accountAge, 'under a year');
    assert.deepEqual(p.clan, { name: 'Tactical Squad', tag: 'TSQD' });
    assert.equal(p.season, 1);
    assert.deepEqual(p.total, { kills: 35, deaths: 20, assists: 3, wins: 6, losses: 4 });
    assert.equal(p.ranked.mmr, 2100);
    assert.deepEqual(p.seasonRanked, { kills: 20, deaths: 10, assists: 2 });
    assert.match(asked[0].url, /\/v2\/profile\?usernames=Player123$/);
    assert.equal(asked[0].auth, 'Bearer cops_t');
    await api('GET', '/api/cops/player?name=player123', { token });
    assert.equal(asked.length, 1);
    const missing = await api('GET', '/api/cops/player?name=Nobody', { token });
    assert.equal(missing.status, 404);
    assert.equal((await api('GET', '/api/cops/player?name=a,b', { token })).status, 400);
    assert.equal((await api('GET', '/api/cops/player?name=x')).status, 401);
  } finally { server.close(); }
});

test('a refused token is logged on the server and the app is told to try later', async () => {
  const said = [];
  const log = { warn: m => said.push(m), error: m => said.push(m) };
  const fetchImpl = async () => ({ ok: false, status: 401, json: async () => ({}) });
  const { server, api, token } = await start(createCops({ apiKey: 'cops_short', fetchImpl, log }));
  try {
    assert.match(said[0], /doesn’t look like/);
    const r = await api('GET', '/api/cops/player?name=Player123', { token });
    assert.equal(r.status, 502);
    assert.match(said[1], /refused COPS_API_KEY/);
  } finally { server.close(); }
});

test('an address that is gone (plain Endpoint Not Found) is not "no such player"', async () => {
  const said = [];
  const log = { warn: m => said.push(m), error: m => said.push(m) };
  const fetchImpl = async () => ({ ok: false, status: 404, text: async () => 'Endpoint Not Found.' });
  const { server, api, token } = await start(createCops({ fetchImpl, log }));
  try {
    const r = await api('GET', '/api/cops/player?name=falcum', { token });
    assert.equal(r.status, 502);
    assert.match(said[0], /set COPS_API_KEY/);
  } finally { server.close(); }
});

test('COM and profiles share the key limit, reserve room polls and respect Retry-After', async () => {
  let at = 0, calls = 0;
  const cops = createCops({ apiKey: 'cops_' + 'e'.repeat(48), now: () => at, fetchImpl: async url => {
    calls++;
    if (url.endsWith('=busy')) return new Response(null, { status: 429, headers: { 'Retry-After': '8' } });
    return url.includes('/profile?') ? Response.json([]) : Response.json({ autohosts: [] });
  } });
  for (let i = 0; i < 90; i++) await cops.lookUp('user' + i);
  await assert.rejects(cops.lookUp('next'), { busy: true });
  for (let i = 0; i < 30; i++) await cops.hosting.poll([1, 2]);
  await assert.rejects(cops.hosting.poll([1]), { busy: true });
  assert.equal(calls, 120);
  at += 60_001;
  await assert.rejects(cops.lookUp('busy'), { busy: true });
  await assert.rejects(cops.hosting.poll([1]), { busy: true });
  at += 8000;
  assert.deepEqual(await cops.hosting.poll([1]), []);
  assert.equal(calls, 122);
});

test('an account is too new for COM while Critical Ops says it is under a month old', async () => {
  const ages = ['1w', '1m', '3m', '1y', '5y+'];
  const cops = createCops({ apiKey: 'cops_' + 'a'.repeat(48), fetchImpl: async url => {
    const { searchParams } = new URL(url);
    const ids = (searchParams.get('ids') ?? searchParams.get('usernames')).split(',').map(Number);
    return Response.json(ids.map(n => ({ basic_info: { user_id: n, name: String(n) }, account_age: ages[n - 1] })));
  } });
  assert.deepEqual(await cops.hosting.underAMonth([1, 2, 3, 4, 5]), [1, 2]);
  for (const [i] of ages.entries()) assert.equal((await cops.lookUp(String(i + 1))).underAMonth, i < 2);
});

test('COM hosts on online German servers only, including after the server cache expires', async () => {
  let time = 0, name = 'Frankfurt', online = true;
  const rooms = [];
  const cops = createCops({ apiKey: 'cops_' + 'c'.repeat(48), now: () => time, fetchImpl: async (url, opts) => {
    if (url.endsWith('status/servers')) return Response.json({
      1: { name: 'EU-FR-1', status: 'online' }, 2: { name: 'EU', status: 'online' },
      3: { name: 'Denver', status: 'online' }, 4: { name, status: online ? 'online' : 'offline' },
    });
    rooms.push(JSON.parse(opts.body).server_id);
    return Response.json({ autohost: { id: 8 } });
  } });
  for (name of ['DE1', 'EU-DE-1', 'Europe (Germany)', 'Frankfurt']) {
    time += 61000;
    await cops.hosting.createRoom({});
  }
  online = false;
  time += 61000;
  await assert.rejects(cops.hosting.createRoom({}), /No German server online/);
  assert.deepEqual(rooms, [4, 4, 4, 4]);
});

test('COM makes a player an owner of a hosted room', async () => {
  const sent = [];
  const cops = createCops({ apiKey: 'cops_' + 'c'.repeat(48), fetchImpl: async (url, opts) => {
    sent.push([url.split('/v2/')[1], JSON.parse(opts.body)]);
    return Response.json({ autohost: { id: 8 } }, { status: 202 });
  } });
  await cops.hosting.addOwner(8, 1234567);
  assert.deepEqual(sent, [['autohost/control', { id: 8, command: 'room_owner_add', user_id: 1234567 }]]);
});

test('COM asks which players of a room are banned for hacking, and for nothing else', async () => {
  const bans = { 1: null, 2: { type: 0, reason: 2, days_left: 0 }, 3: { type: 1, reason: 4, days_left: 3 }, 4: { type: 1, reason: 12, days_left: 0 } };
  let asked;
  const cops = createCops({ apiKey: 'cops_' + 'c'.repeat(48), fetchImpl: async url => {
    asked = url.split('/v2/')[1];
    return Response.json(Object.entries(bans).map(([id, ban]) => ({ basic_info: { user_id: Number(id), name: 'P' + id }, ban })));
  } });
  assert.deepEqual(await cops.hosting.hackers([1, 2, 3, 4]), [2]);
  assert.equal(asked, 'profile?ids=1,2,3,4');
});
