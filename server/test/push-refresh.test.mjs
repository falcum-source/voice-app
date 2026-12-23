import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { openDatabase } from '../db.mjs';
import { createPush } from '../push.mjs';

test('a late Apple rejection cannot remove a refreshed iPhone registration', async t => {
  const db = new DatabaseSync(':memory:');
  t.after(() => db.close());
  db.exec(`
    CREATE TABLE users(id TEXT PRIMARY KEY, username TEXT, status TEXT, settings TEXT);
    CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user_id TEXT, used_at INTEGER);
    INSERT INTO users VALUES ('u', 'alice', 'online', '{}');
    INSERT INTO sessions VALUES ('s', 'u', 1);
  `);
  let respond;
  const sender = { send: () => new Promise(resolve => { respond = resolve; }) };
  let clock = 1;
  const push = createPush({ db, sender, now: () => clock, sessionCutoff: () => 0 });
  let register;
  push.routes({
    post(path, ...handlers) { if (path === '/api/me/push') register = handlers.at(-1); },
    delete() {},
  }, { route: f => f, limiter: () => {} });
  const save = () => register({ body: { token: 'a'.repeat(64) }, user: { id: 'u', username: 'alice' }, tokenHash: 's' });
  const dm = () => push.tell([{ userId: 'u', kind: 'dm', title: 'Bob', body: 'Hi', target: 'dm:1' }]);
  save();
  dm();
  clock++;
  save();
  respond({ status: 410, reason: 'Unregistered' });
  await Promise.resolve();
  assert.equal(push.report().devices.length, 1);
  dm();
  respond({ status: 400, reason: 'BadDeviceToken' });
  await Promise.resolve();
  assert.equal(push.report().devices.length, 0);
});

test('a ping of many people is noted in one write, also when it breaks off halfway', () => {
  const db = openDatabase(':memory:');
  const people = ['ann', 'bob', 'cat', 'dan'];
  for (const id of people) {
    db.exec(`INSERT INTO users (id, email, username, password, created_at) VALUES ('${id}', '${id}@example.com', '${id}#0001', 'x', 1);
      INSERT INTO sessions (token_hash, user_id, created_at, used_at) VALUES ('s-${id}', '${id}', 1, 1)`);
  }
  // Counts the writes to push_shown (each one waits for the disk).
  let writes = 0;
  let locked = false;
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const statement = prepare(sql);
    if (/INTO push_shown/.test(sql)) {
      const run = statement.run.bind(statement);
      statement.run = (...args) => { writes++; if (locked) throw new Error('database is locked'); return run(...args); };
    }
    return statement;
  };
  let breaksAt = null;
  const push = createPush({ db, now: Date.now, sessionCutoff: () => 0, fcm: async () => 'sent',
    sender: { send: token => { if (token === breaksAt) throw new Error('broken'); return Promise.resolve({ status: 200 }); } } });
  // Ann, Bob and Cat have an Android phone, Bob and Cat an iPhone too, Dan neither.
  for (const id of ['ann', 'bob', 'cat']) prepare('INSERT INTO android_push VALUES (?, ?, ?, 1)').run(`android-${id}`, `s-${id}`, 'b');
  for (const id of ['bob', 'cat']) prepare('INSERT INTO push_devices VALUES (?, ?, ?, 0, 1)').run(`iphone-${id}`, id, `s-${id}`);
  const ping = (target, kind = 'mention') => push.tell(people.map(userId => ({ userId, kind, title: 'a', body: 'b', target })));
  const shown = target => people.filter(id => push.shown(id, target));

  ping('group:one');
  assert.deepEqual(shown('group:one'), ['ann', 'bob', 'cat']);
  assert.equal(writes, 1);
  // A found match has nothing to read, so nothing is noted.
  ping('group:one:match', 'match');
  assert.deepEqual(shown('group:one:match'), []);
  // Those who were sent one before it broke off can still have it taken away again.
  breaksAt = 'iphone-bob';
  assert.throws(() => ping('group:two'), /broken/);
  assert.deepEqual(shown('group:two'), ['ann', 'bob']);
  // Sent but not noted (another process is writing): the message that pinged them hasn't failed, and admins can see why.
  breaksAt = null;
  locked = true;
  ping('group:three');
  assert.deepEqual(shown('group:three'), []);
  const [newest] = push.report().recent;
  assert.deepEqual([newest.event, newest.kind, newest.reason], ['error', 'shown', 'database is locked']);
  db.close();
});

test('finding who to push to never reads every sign-in', () => {
  const db = openDatabase(':memory:');
  const plans = [];
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    if (/JOIN sessions s/.test(sql)) plans.push(prepare('EXPLAIN QUERY PLAN ' + sql).all().map(row => row.detail).join(' | '));
    return prepare(sql);
  };
  createPush({ db, now: Date.now, sessionCutoff: () => 0, sender: null, fcm: null });
  assert.equal(plans.length, 2);
  for (const plan of plans) assert.doesNotMatch(plan, /SCAN/, plan);
  // iPhones: from the person's own ones to the sign-in each came with.
  assert.match(plans[1], /SEARCH d .*SEARCH s USING INDEX sqlite_autoindex_sessions_1/);
  db.close();
});
