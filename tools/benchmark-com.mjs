// node tools/benchmark-com.mjs [path/to/server]
// Only a disposable database and loopback HTTP.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const load = name => import(pathToFileURL(resolve(process.argv[2] ?? 'server', name)).href);
const { createApp } = await load('app.mjs');
const { openDatabase } = await load('db.mjs');
const { matchTeams } = await load('com-queue.mjs');

async function measure(label, run, samples = 21, batch = 1) {
  const times = [];
  for (let i = 0; i < samples + 3; i++) {
    const start = performance.now();
    for (let n = 0; n < batch; n++) await run();
    if (i >= 3) times.push((performance.now() - start) / batch);
  }
  times.sort((a, b) => a - b);
  const ms = fraction => times[Math.floor(fraction * times.length)].toFixed(3);
  console.log(`${label}  median ${ms(.5)} ms  p95 ${ms(.95)} ms`);
}

const db = openDatabase(':memory:');
const email = 'host@example.test';
const server = createApp({
  db, liveKit: { occupants: async () => new Map() }, accountsFrom: 'https://example.test',
  comOwnerEmailHash: createHash('sha256').update(email).digest('hex'),
}).listen(0, '127.0.0.1');
try {
  await once(server, 'listening');
  const base = `http://127.0.0.1:${server.address().port}/api/`;
  const headers = { 'content-type': 'application/json', 'x-app-build': '2255' };
  async function request(path, body) {
    const res = await fetch(base + path, { headers, ...(body && { method:'POST', body:JSON.stringify(body) }) });
    const data = await res.json();
    assert.equal(res.status, 200, path + ' ' + (data.error ?? ''));
    return data;
  }
  const { user, token } = await request('signup', { username:'Host', email, password:'pass-the-test' });
  headers.authorization = 'Bearer ' + token;
  const { id } = (await request('groups')).groups[0];
  const path = `groups/${id}/com`;
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const game = i => save.run(user.id, 'match' + i, i, JSON.stringify({
    size:5, map:'Bureau', outcome:i % 3 ? 'win' : 'loss', rating:1100, delta:12,
    scores:[13,7], rounds:20, kills:12, deaths:8, assists:4, damage:1540,
  }));
  const add = db.prepare('INSERT INTO users(id,email,username,password,created_at) VALUES (?,?,?,?,0)');
  const join = db.prepare('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,0)');
  const rank = db.prepare('INSERT INTO com_ratings VALUES (?,?,?,?,?)');
  const queue = db.prepare('INSERT INTO com_players(user_id,group_id,size,seen,leader,party_size,started) VALUES (?,?,5,?,?,3,?)');
  const at = Date.now();
  db.exec('BEGIN');
  for (let i = 0; i < 10_000; i++) {
    game(i);
    const player = 'p' + i;
    add.run(player, player + '@example.test', player, 'unused');
    join.run(id, player);
    for (const size of [1,2,5]) rank.run(player, size, 1000 + (i * 13) % 500, i % 23, 7);
    if (i < 600) queue.run(player, id, at, 'p' + (i - i % 3), at);
  }
  db.exec('COMMIT');

  const missions = () => request(path + '/missions');
  const start = performance.now();
  const progress = await missions();
  console.log('First Missions read, 10k games', (performance.now() - start).toFixed(3), 'ms');
  assert.equal(progress.missions.find(m => m.id === 'games').value, 10000);
  const edit = db.prepare("UPDATE com_history SET summary=summary WHERE user_id=? AND match_id='match0'");
  await measure('Rebuild Missions after a history edit', async () => {
    edit.run(user.id);
    assert.equal((await missions()).missions.find(m => m.id === 'games').value, 10000);
  }, 11);
  await measure('Repeat Missions read', missions, 13);
  let end = 10000;
  await measure('Append one game and read Missions', async () => {
    game(end++);
    assert.equal((await missions()).missions.find(m => m.id === 'games').value, end);
  }, 10);
  const poll = () => request(path);
  assert.equal((await poll()).queues[0].waiting, 600);
  await measure('Idle state with 600 players queued', poll, 61);
  await measure('Leaderboard, 10k players', () => request(path + '/ranks/5'));
  await measure('Player profile, 3 x 10k ratings', () => request(path + '/profiles/p4321'));
  const dashboard = () => request(`groups/${id}/dashboard`);
  assert.equal((await dashboard()).dashboard.com.total, end);
  await measure('Dashboard, 10k players and games', dashboard, 17);

  const rows = db.prepare('SELECT leader,started,1000 AS rating FROM com_players ORDER BY rowid').all();
  assert.equal(matchTeams(rows, 5, at), null);
  await measure('200 incompatible trios', () => matchTeams(rows, 5, at));
  // One solo cannot fill both spots left by a trio.
  const pulse = () => request(path, { action:'pulse' });
  assert.equal((await request(path, { action:'join', size:5 })).queued, 5);
  await measure('Queue heartbeat, 200 trios + 1 solo', pulse);
  assert.equal((await pulse()).queued, 5);
  const solos = Array.from({length:10}, (_, i) => ({ leader:'p' + i, rating:1000 + i * 7, started:at }));
  assert.equal(matchTeams(solos, 5, at).flat().length, 10);
  await measure('Balanced 5v5, 10 solos', () => matchTeams(solos, 5, at), 31, 100);
} finally {
  server.close();
  db.close();
}
