import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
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
