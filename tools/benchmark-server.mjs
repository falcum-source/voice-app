// Run with Node 24 and the server's dependencies installed.
// node tools/benchmark-server.mjs path/to/voice-app/server
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const load = name => import(pathToFileURL(resolve(process.argv[2] ?? 'server', name)).href);
const { openDatabase } = await load('db.mjs');
const { createApp } = await load('app.mjs');
const { liveKit } = await load('livekit.mjs');

async function measure(endpoint, populate, check) {
  const db = openDatabase(':memory:');
  let calls = 0;
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const statement = prepare(sql);
    for (const method of ['get', 'all', 'iterate', 'run']) {
      const execute = statement[method].bind(statement);
      statement[method] = (...args) => { calls++; return execute(...args); };
    }
    return statement;
  };
  const voice = liveKit({});
  if (endpoint === 'groups') {
    voice.occupants = async rooms => new Map(rooms.map(room => [room, ['u1', 'u2', 'u1']]));
  }
  const server = createApp({ db, liveKit: voice }).listen(0, '127.0.0.1');
  try {
    await once(server, 'listening');
    const base = `http://127.0.0.1:${server.address().port}/api/`;
    const { token, user } = await (await fetch(base + 'signup', {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ username: 'tester', email: 'tester@example.com', password: 'password123' }),
    })).json();
    assert.ok(token);
    const run = (sql, ...args) => db.prepare(sql).run(...args);
    const group = (i, kind) => {
      const id = 'g' + i, other = 'u' + i;
      run('INSERT INTO users (id,username,email,password,created_at) VALUES (?,?,?,?,1)',
        other, 'user' + i, i + '@example.com', 'x');
      run('INSERT INTO groups (id,name,owner_id,invite_code,created_at,kind) VALUES (?,?,?,?,1,?)',
        id, kind === 'dm' ? '' : 'Group', kind === 'dm' ? user.id : other, 'code' + i, kind);
      for (const person of [user.id, other]) {
        run('INSERT INTO members(group_id,user_id,joined_at) VALUES (?,?,?)', id, person, i + 1);
      }
      return [id, other];
    };
    db.exec('BEGIN');
    populate(run, group);
    db.exec('COMMIT');
    const headers = { authorization: 'Bearer ' + token };
    const times = [], counts = [];
    for (let i = 0; i < 45; i++) {
      calls = 0;
      const start = performance.now();
      const response = await fetch(base + endpoint, { headers });
      const data = await response.json();
      const elapsed = performance.now() - start;
      assert.equal(response.status, 200);
      check(data);
      if (i >= 10) { times.push(elapsed); counts.push(calls); }
    }
    times.sort((a, b) => a - b);
    counts.sort((a, b) => a - b);
    console.log(endpoint, { medianCalls: counts[17], medianMs: +times[17].toFixed(2), p90Ms: +times[31].toFixed(2) });
  } finally {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    db.close();
  }
}

await measure('dms', (run, group) => {
  for (let i = 0; i < 200; i++) {
    const [id, other] = group(i, 'dm');
    run("INSERT INTO channels(id,group_id,name,created_at) VALUES (?,?,'dm',1)", 'c' + i, id);
    for (let j = 0; j < 5; j++) {
      run("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES (?,?,?,'hi',?)",
        `m${i}-${j}`, 'c' + i, other, i * 5 + j);
    }
  }
}, ({ dms }) => {
  assert.equal(dms.length, 200);
  assert.ok(dms.every(d => d.unread === 5 && d.last.text === 'hi' && d.members.length === 2));
});

await measure('groups', (run, group) => {
  for (let i = 0; i < 100; i++) {
    const [id, other] = group(i, 'server');
    for (let j = 0; j < 4; j++) {
      run("INSERT INTO rooms(id,group_id,name,created_at,position,view_roles) VALUES (?,?,'Voice',1,?,?)",
        `r${i}-${j}`, id, j, j === 0 && i % 2 === 0 ? '' : null);
    }
    for (let j = 0; j < 8; j++) {
      const channel = `c${i}-${j}`;
      run("INSERT INTO channels(id,group_id,name,created_at,view_roles) VALUES (?,?,'general',1,?)",
        channel, id, j === 0 && i % 7 === 0 ? '' : null);
      if (j === 0 && i % 4 === 0) {
        run("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES (?,?,?,'@tester hello',?)",
          'm' + i, channel, other, i + 1);
      }
    }
  }
}, ({ groups }) => {
  assert.equal(groups.length, 100);
  for (const row of groups) {
    const i = Number(row.id.slice(1));
    assert.equal(row.voice, i % 2 ? 12 : 9);
    assert.deepEqual(row.voicePeople, ['user1', 'user2']);
    assert.equal(row.unread, i % 4 === 0 && i % 7 !== 0);
  }
});

await measure('channels/c/messages', (run, group) => {
  const [id, other] = group(0, 'server');
  run("INSERT INTO channels(id,group_id,name,created_at) VALUES ('c',?,'general',1)", id);
  for (let i = 0; i < 60; i++) {
    run("INSERT INTO messages(id,channel_id,user_id,text,created_at,reply_to) VALUES (?,'c',?,?,?,?)",
      'm' + i, other, 'Message ' + i, i + 1, i < 10 ? null : 'm' + (i % 10));
  }
}, ({ messages }) => {
  assert.equal(messages.length, 50);
  for (const [i, message] of messages.entries()) assert.equal(message.replyTo.text, 'Message ' + (i % 10));
});
