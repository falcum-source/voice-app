import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createOutboundGuard } from '../outbound.mjs';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

function fixture(t) {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  let time = 1_000_000;
  const reports = [], revoked = [];
  const user = { id: 'alice', username: 'Alice' };
  db.prepare("INSERT INTO users(id,email,username,password,created_at) VALUES (?, 'a@example.com', 'alice', 'unused', 1)").run(user.id);
  const setup = () => createOutboundGuard({
    db, now: () => time, active: () => true,
    transaction: fn => {
      db.exec('BEGIN');
      try { const result = fn(); db.exec('COMMIT'); return result; }
      catch (error) { db.exec('ROLLBACK'); throw error; }
    },
    fail: (status, msg) => { throw Object.assign(new Error(msg), { status }); },
    report: data => reports.push(data), revoke: id => revoked.push(id),
  });
  let guard = setup();
  return { db, reports, revoked, advance: ms => { time += ms; }, restart: () => { guard = setup(); },
    send: (id, kind = 'dm', words = null, channel = id, write = () => {}) =>
      guard.send({ user }, { id: String(id), kind }, { id: String(channel) }, words, write),
  };
}

test('rolling private-chat limits count distinct destinations, survive restart and roll back failed sends', t => {
  const f = fixture(t);
  assert.throws(() => f.send('failed', 'dm', null, 'failed', () => { throw Error('failed write'); }));
  for (let i = 0; i < 5; i++) { f.send(i); f.advance(3000); }
  f.send(0);
  f.restart();
  assert.throws(() => f.send(5), { status: 403 });
  f.advance(610000);
  assert.throws(() => f.send(0, 'server'), { status: 403 });
  assert.equal(f.reports.length, 1);
  assert.equal(f.revoked.length, 0);
});

test('16th private destination in ten minutes is stopped even when spread across minutes', t => {
  const f = fixture(t);
  for (let i = 0; i < 15; i++) { f.send(i); f.advance(20000); }
  assert.throws(() => f.send(15, 'group'), { status: 403 });
  assert.match(f.reports[0].reason, /15 private chats/);
});

test('boundaries are rolling and independent for servers and private chats', t => {
  const f = fixture(t);
  for (let i = 0; i < 5; i++) f.send(i);
  f.advance(60000);
  for (let i = 5; i < 10; i++) f.send(i);
  f.advance(600000);
  for (let i = 0; i < 5; i++) f.send(i, 'server');
  f.send(0, 'server', 'hello', 'another-channel');
  f.send('one');
  assert.throws(() => f.send(5, 'server'), { status: 401 });
  assert.deepEqual(f.revoked, ['alice']);
  assert.match(f.reports[0].reason, /5 servers/);
});

test('links count different channels, expire and leave no raw URL in detection or alert data', t => {
  const f = fixture(t);
  f.send(1, 'server', 'https://example.com/secret#section', 'a');
  f.send(1, 'server', 'https://example.com/secret', 'a');
  f.send(1, 'server', 'example.com/secret', 'b');
  f.advance(60000);
  for (const channel of ['c', 'd']) f.send(1, 'server', 'https://EXAMPLE.com/secret?utm_source=new', channel);
  assert.throws(() => f.send(1, 'server', 'http://www.example.com/secret', 'e'), { status: 403 });
  assert.doesNotMatch(JSON.stringify(f.db.prepare('SELECT * FROM outbound_recent').all()), /secret|example/);
  assert.doesNotMatch(JSON.stringify(f.reports), /secret|example/);
  assert.equal(f.revoked.length, 0);
});

test('rapid cross-server link edits revoke every session, notify admins and require normal password sign-in', async t => {
  const db = openDatabase(':memory:');
  const mail = { ready: false, trustTestOwners: true };
  const notices = [];
  const server = createApp({ db, liveKit: liveKit({}), mail, adminEmails: ['admin@example.com'] }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  async function api(method, path, token, body, expected = 200) {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, expected, path + ' ' + (data.error ?? ''));
    return data;
  }
  const register = username => api('POST', 'signup', null, { username, email: username + '@example.com', password: 'password123' });
  const a = await register('alex');
  const admin = await register('admin');
  const login = (password = 'password123', status = 200) => api('POST', 'login', null, { login: 'alex', password }, status);
  const second = await login();
  const channels = [];
  for (const name of ['First', 'Second', 'Third']) {
    channels.push((await api('POST', 'groups', a.token, { name })).group.channels[0].id);
  }
  mail.ready = true;
  mail.send = async notice => notices.push(notice);
  const path = id => 'channels/' + id + '/messages';
  const original = await api('POST', path(channels[2]), a.token, { text: 'unchanged' });
  const text = 'https://example.com/link';
  await api('POST', path(channels[0]), a.token, { text });
  await api('POST', path(channels[1]), second.token, { text });
  await api('PATCH', 'messages/' + original.message.id, second.token, { text }, 401);
  assert.equal(db.prepare('SELECT text FROM messages WHERE id=?').get(original.message.id).text, 'unchanged');
  for (const token of [a.token, second.token]) await api('GET', 'me', token, undefined, 401);
  const { reports } = await api('GET', 'admin/reports', admin.token);
  assert.equal(reports.length, 1);
  assert.equal(reports[0].category, 'spam');
  assert.match(reports[0].reason, /Sessions revoked/);
  assert.equal(notices.length, 1);
  assert.doesNotMatch(notices[0].text, /example.com\/link/);
  await login('incorrect', 401);
  assert.equal(db.prepare('SELECT verified FROM outbound_holds').get().verified, 0);
  const recovered = await login();
  await api('POST', path(channels[2]), recovered.token, { text: 'back' });
  await api('GET', 'me', a.token, undefined, 401);
});

test('revisiting older conversations still respects the one-minute window', t => {
  const f = fixture(t);
  f.send('older');
  f.advance(60000);
  for (let i = 0; i < 5; i++) { f.send(i); f.advance(2000); }
  assert.throws(() => f.send('older'), { status: 403 });
});

test('encrypted DM fan-out pauses all posting until sign-in, without touching encrypted history', async t => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}) }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const api = async (path, token, body, expected = 200) => {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method: 'POST', headers: { 'content-type': 'application/json', 'x-e2ee': '1',
        ...(token && { authorization: 'Bearer ' + token }) }, body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, expected, path + ' ' + (data.error ?? ''));
    return data;
  };
  const signup = username => api('signup', null, { username, email: username + '@example.com', password: 'password123' });
  const a = await signup('sam');
  const b = await signup('ben');
  await api('friends', a.token, { username: b.user.username });
  await api('friends/' + a.user.id + '/accept', b.token, {});
  const dm = (await api('dms', a.token, { userIds: [b.user.id] })).dm;
  const channel = (await api('groups', a.token, { name: 'Chat' })).group.channels[0].id;
  const path = id => 'channels/' + id + '/messages';
  db.prepare('INSERT INTO chat_keys(group_id,version,user_id,public_key,key,created_at) VALUES (?,1,?,?,?,?)')
    .run(dm.id, a.user.id, 'public', 'wrapped', Date.now());
  const seed = db.prepare('INSERT INTO outbound_recent VALUES (?,?,?,?,?,?)');
  for (let i = 0; i < 5; i++) seed.run(a.user.id, 'private chats', 'prior'+i, 'prior'+i, Date.now()-20000, Date.now()+580000);
  const packet = { cipher: Buffer.alloc(60, 33).toString('base64'), enc: 1 };
  await api(path(dm.channelId), a.token, packet, 403);
  await api(path(channel), a.token, { text: 'still frozen' }, 403);
  await api(path(dm.channelId), b.token, packet);
  assert.equal(db.prepare('SELECT count(*) AS n FROM reports').get().n, 1);
  const { token } = await api('login', null, { login: 'sam', password: 'password123' });
  await api(path(channel), a.token, { text: 'stale session' }, 401);
  await api(path(channel), token, { text: 'recovered' });
  await api(path(dm.channelId), token, packet, 429);
  db.prepare('DELETE FROM outbound_recent WHERE sender=?').run(a.user.id);
  await api(path(dm.channelId), token, packet);
  assert.equal(db.prepare('SELECT key FROM chat_keys WHERE user_id=?').get(a.user.id).key, 'wrapped');
  assert.equal(db.prepare("SELECT count(*) AS n FROM outbound_recent WHERE sender=? AND bucket!='private chats'").get(a.user.id).n, 0);
});
