// node tools/benchmark-voice.mjs [path/to/server]
// Only loopback services and an in-memory database. No accounts or calls on a real site.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const load = name => import(pathToFileURL(resolve(process.argv[2] ?? 'server', name)).href);
const { liveKit } = await load('livekit.mjs');
const { openDatabase } = await load('db.mjs');
const { createApp } = await load('app.mjs');

async function measure(label, run, samples = 15) {
  const times = [];
  for (let i = 0; i < samples + 3; i++) {
    const start = performance.now();
    const counts = await run(i);
    if (i >= 3) times.push(performance.now() - start);
    if (times.length === samples) {
      times.sort((a, b) => a - b);
      console.log(label, { medianMs: +times[Math.floor(samples / 2)].toFixed(2),
        p90Ms: +times[Math.ceil(samples * .9) - 1].toFixed(2), ...counts });
    }
  }
}

let requests = 0;
const service = createServer(async (req, res) => {
  let body = '';
  for await (const chunk of req) body += chunk;
  requests++;
  const { names, room } = JSON.parse(body);
  const reply = room ? { participants: [{ identity: 'u' }] } :
    { rooms: names.filter(name => name === 'room_busy').map(name => ({ name })) };
  setTimeout(() => res.end(JSON.stringify(reply)), 12);
}).listen(0, '127.0.0.1');
await once(service, 'listening');
try {
  const voice = liveKit({ url: 'ws://127.0.0.1:' + service.address().port, apiKey: 'k', apiSecret: 's' });
  await measure('40 simultaneous reads of one occupied room, 12 ms per LiveKit reply', async () => {
    requests = 0;
    voice.forget('room_busy');
    const results = await Promise.all(Array.from({ length: 40 }, () => voice.occupants(['room_busy'])));
    assert.ok(results.every(r => r.get('room_busy').join() === 'u'));
    return { requests };
  });
  const rooms = Array.from({ length: 400 }, (_, i) => i ? 'room_' + i : 'room_busy');
  await measure('40 simultaneous lists of 400 cold rooms, one occupied', async () => {
    requests = 0;
    for (const room of rooms) voice.forget(room);
    const results = await Promise.all(Array.from({ length: 40 }, () => voice.occupants(rooms)));
    assert.ok(results.every(r => r.size === rooms.length && r.get('room_busy')[0] === 'u'));
    return { requests };
  });
  await measure('100 cached lists of 400 rooms', async () => {
    requests = 0;
    for (let i = 0; i < 100; i++) {
      const result = await voice.occupants(rooms, { wait: 400 });
      assert.equal(result.size, rooms.length);
      assert.equal(result.get('room_busy')[0], 'u');
    }
    return { requests };
  });
} finally {
  service.closeAllConnections();
  service.close();
}

const db = openDatabase(':memory:');
let statements = 0, directories = 0;
const prepare = db.prepare.bind(db);
db.prepare = sql => {
  const query = prepare(sql);
  for (const method of ['get', 'all', 'iterate', 'run']) {
    const execute = query[method].bind(query);
    const directory = sql.includes('u.id, u.username, u.status FROM members');
    query[method] = (...args) => {
      statements++;
      if (directory) directories++;
      return execute(...args);
    };
  }
  return query;
};
const run = (sql, ...args) => db.prepare(sql).run(...args);
db.exec('BEGIN');
run("INSERT INTO users(id,username,email,password,created_at,display_name) VALUES('u','host','host@example.com','x',1,'Host')");
for (let i = 0; i < 24; i++) {
  run("INSERT INTO groups(id,name,owner_id,invite_code,created_at,kind) VALUES(?,'','u',?,1,'dm')", 'd'+i, 'dm'+i);
  run("INSERT INTO members(group_id,user_id,joined_at) VALUES(?,'u',1)", 'd'+i);
  run("INSERT INTO channels(id,group_id,name,created_at) VALUES(?,?,'dm',1)", 'c'+i, 'd'+i);
  run("INSERT INTO messages(id,channel_id,user_id,text,kind,created_at) VALUES(?,?,'u','started a call','call',1)", 'm'+i, 'c'+i);
}
db.exec('COMMIT');
let checked = [];
const voice = {
  ...liveKit({}), ready: true, rooms: async () => [],
  async occupants(names) {
    checked.push(...names);
    return new Map(names.map(name => [name, name.startsWith('call_') ? ['u'] : []]));
  },
};
const server = createApp({ db, liveKit: voice, attemptsPerMinute: 1000 }).listen(0, '127.0.0.1');
await once(server, 'listening');
try {
  const base = 'http://127.0.0.1:' + server.address().port + '/api/';
  const { user, token } = await (await fetch(base + 'signup', { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ username: 'tester', email: 'tester@example.com', password: 'password123' }) })).json();
  assert.ok(token);
  run('INSERT INTO members(group_id,user_id,joined_at) VALUES(?,?,1)', 'd0', user.id);
  db.exec('BEGIN');
  for (let i = 0; i < 100; i++) {
    run("INSERT INTO groups(id,name,owner_id,invite_code,created_at,kind) VALUES(?,'Voice','u',?,1,'server')", 'g'+i, 'code'+i);
    for (const id of ['u', user.id]) run('INSERT INTO members(group_id,user_id,joined_at) VALUES(?,?,1)', 'g'+i, id);
    for (let j = 0; j < 4; j++) {
      run("INSERT INTO rooms(id,group_id,name,created_at) VALUES(?,?,'Voice',1)", 'r'+i+'-'+j, 'g'+i);
    }
  }
  db.exec('COMMIT');
  const headers = { authorization: 'Bearer ' + token, 'content-type': 'application/json' };
  const post = async path => {
    checked = [];
    statements = 0;
    const response = await fetch(base + path, { method: 'POST', headers, body: JSON.stringify({ device: 'bench-device' }) });
    assert.equal(response.status, 200);
    await response.json();
    assert.ok(checked.includes('call_d0'));
    return { statements, callsChecked: checked.filter(n => n.startsWith('call_')).length };
  };
  await measure('Leaving one of 24 active calls', () => post('dms/d0/call/left'));
  await measure('Startup cleanup, 100 servers, 400 rooms and one active DM', () => post('voice/leave'));

  db.exec(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 2998)
    INSERT INTO users(id,username,email,password,created_at)
      SELECT 'm'||i, 'member'||i, 'm'||i||'@example.com', 'x', 1 FROM n;
    INSERT INTO members(group_id,user_id,joined_at) SELECT 'g0',id,1 FROM users WHERE id LIKE 'm%';
    INSERT INTO roles(id,group_id,name,color,position,created_at) VALUES('role','g0','Member',0,1,1);
    INSERT INTO member_roles(role_id,group_id,user_id) SELECT 'role','g0',user_id FROM members WHERE group_id='g0'`);
  voice.occupants = async names => new Map(names.map(name => [name, name === 'room_r0-0' ? [user.id] : []]));
  voice.known = () => true;
  const get = async path => {
    const response = await fetch(base + path, { headers });
    assert.equal(response.status, 200);
    return response.json();
  };
  let { mark } = await get('groups/g0');
  await measure('Mute change with 8 open views and 3000 members', async i => {
    directories = 0;
    const views = Array.from({ length: 8 }, () => get('groups/g0?mark=' + mark));
    const micOff = i % 2 === 0;
    const response = await fetch(base + 'rooms/r0-0/state', { method: 'POST', headers, body: JSON.stringify({ micOff }) });
    assert.equal(response.status, 200);
    await response.json();
    const results = await Promise.all(views);
    assert.notEqual(results[0].mark, mark);
    mark = results[0].mark;
    for (const result of results) {
      assert.equal(result.mark, mark);
      assert.equal(result.group.rooms[0].inVoice[0].muted, micOff);
      assert.equal(result.group.members.length, 3000);
      assert.equal(result.group.members[0].displayName, 'Host');
      assert.deepEqual(result.group.members.at(-1).roleIds, ['role']);
    }
    return { directories };
  }, 9);
} finally {
  server.closeAllConnections();
  server.close();
  db.close();
}
