// Performance reports: the apps send them while recording; they're kept encrypted and read back with TICKETS_KEY.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const KEY = 'k'.repeat(32);
let server, base, db;
const post = (path, body) => fetch(base + path, {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
});
const put = (path, text, token) => fetch(base + path, {
  method: 'PUT', headers: { 'content-type': 'text/plain; charset=utf-8', authorization: `Bearer ${token}` }, body: text,
});
const admin = (path, key = KEY) => fetch(base + path, { headers: { authorization: `Bearer ${key}` } });
const signUp = async (email, username) =>
  (await (await post('/api/signup', { email, username, password: 'hunter2hunter2', acceptedTerms: true })).json()).token;

before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), ticketsKey: KEY }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('apps send performance reports; they are stored encrypted and read back only with the key', async () => {
  const tester = await signUp('t@example.com', 'tester');
  const other = await signUp('o@example.com', 'other');
  const id = 'a1b2c3d4e5f60718';
  const first = 'Destinova performance report\nReadings\n12:00:00 | app 40% | PC 20%\n';
  assert.equal((await put(`/api/performance-reports/${id}?platform=windows&version=0.1.5`, first, tester)).status, 200);
  // Bigger than the app's usual JSON limit, and replacing the one before.
  const full = first + '12:00:02 | app 41% | PC 21% | 3D 12% | VideoEncode 30%\n'.repeat(4000);
  assert.equal((await put(`/api/performance-reports/${id}?platform=windows&version=0.1.5&done=1`, full, tester)).status, 200);
  // Not someone else's, not a made-up id, not signed out.
  assert.equal((await put(`/api/performance-reports/${id}`, 'mine now', other)).status, 404);
  assert.equal((await put('/api/performance-reports/NOT-AN-ID', 'x', tester)).status, 400);
  assert.equal((await fetch(`${base}/api/performance-reports/${id}`, { method: 'PUT', body: 'x' })).status, 401);

  // The database doesn't hold it readably.
  const row = db.prepare('SELECT data, size, done FROM performance_reports WHERE id = ?').get(id);
  assert.equal(row.size, Buffer.byteLength(full));
  assert.equal(row.done, 1);
  assert.ok(!Buffer.from(row.data).toString('latin1').includes('Destinova performance report'));

  assert.equal((await admin('/api/admin/performance-reports', 'w'.repeat(32))).status, 401);
  assert.equal((await admin('/api/admin/performance-reports', tester)).status, 401);
  const { reports } = await (await admin('/api/admin/performance-reports')).json();
  assert.equal(reports.length, 1);
  assert.equal(reports[0].id, id);
  assert.equal(reports[0].platform, 'windows');
  assert.equal(reports[0].appVersion, '0.1.5');
  assert.equal(reports[0].finished, true);
  const read = await admin(reports[0].report);
  assert.equal(read.status, 200);
  assert.equal(await read.text(), full);
  assert.equal((await admin('/api/admin/performance-reports/ffffffffffffffff')).status, 404);
});

test('without TICKETS_KEY reports aren’t taken', async () => {
  const plain = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}) }).listen(0);
  await new Promise(resolve => plain.once('listening', resolve));
  const at = `http://127.0.0.1:${plain.address().port}`;
  const token = (await (await fetch(at + '/api/signup', { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: 'x@example.com', username: 'xavier', password: 'hunter2hunter2', acceptedTerms: true }) })).json()).token;
  const sent = await fetch(at + '/api/performance-reports/a1b2c3d4e5f60718', { method: 'PUT',
    headers: { 'content-type': 'text/plain', authorization: `Bearer ${token}` }, body: 'report' });
  plain.closeAllConnections(); plain.close();
  assert.equal(sent.status, 404);
});

test('concurrent report uploads keep one owner and authenticate the encrypted bytes', async () => {
  const tokens = [await signUp('one@ex.com', 'one'), await signUp('two@ex.com', 'two')];
  const id = 'a1b2c3d4e5f60999';
  const path = '/api/performance-reports/' + id;
  const texts = ['α'.repeat(250000), 'β'.repeat(200000)];
  const results = await Promise.all(tokens.map((token, i) => put(path, texts[i], token)));
  const statuses = results.map(r => r.status);
  const winner = statuses.indexOf(200);
  assert.deepEqual([...statuses].sort(), [200, 404]);
  const read = () => admin('/api/admin/performance-reports/' + id);
  assert.equal(await (await read()).text(), texts[winner]);
  const { data } = db.prepare('SELECT data FROM performance_reports WHERE id = ?').get(id);
  data[12] ^= 1;
  db.prepare('UPDATE performance_reports SET data = ? WHERE id = ?').run(data, id);
  assert.equal((await read()).status, 410);
});

test('read a report written by the previous synchronous AES-GCM codec', async () => {
  const { createCipheriv, createHash, randomBytes } = await import('node:crypto');
  const { gzipSync } = await import('node:zlib');
  const key = createHash('sha256').update('destinova performance reports\0').update(KEY).digest();
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  const original = 'Earlier performance report 🧪';
  const encrypted = Buffer.concat([cipher.update(gzipSync(original)), cipher.final()]);
  const data = Buffer.concat([iv, cipher.getAuthTag(), encrypted]);
  const id = 'a0b0c0d0e0f01997';
  db.prepare(`INSERT INTO performance_reports (id, user_id, created_at, updated_at, done, size, data)
    VALUES (?, 'deleted', 0, 0, 1, ?, ?)`).run(id, Buffer.byteLength(original), data);
  const read = await admin('/api/admin/performance-reports/' + id);
  assert.equal(await read.text(), original);
});
