// Holes found in the December 2026 security pass: each stays closed.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { createLinks } from '../links.mjs';
import { hasBlockedWord, hasProfanity } from '../word-filter.mjs';

const fakeLiveKit = {
  ready: false, url: '', status: async () => 'not set up', occupants: async rooms => new Map(rooms.map(room => [room, []])),
  forget() {}, removeAll: async () => {}, removeDevice: async () => {}, removeParticipant: async () => {},
};
const sent = [];
const mail = { ready: true, send: async message => { sent.push(message); } };

let server, base;
before(async () => {
  // trustProxy: each request can come "from" another address (x-forwarded-for), as an attacker with many would.
  const app = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, mail, trustProxy: true });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, ip } = {}) {
  const response = await fetch(base + path, {
    method, headers: { ...(body !== undefined && { 'content-type': 'application/json' }), ...(token && { authorization: 'Bearer ' + token }),
      ...(ip && { 'x-forwarded-for': ip }) },
    ...(body !== undefined && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const codeIn = message => /\b(\d{6})\b/.exec(message.subject)[1];

test('codes for one email are limited whatever address asks or guesses', async () => {
  const email = 'target@example.com';
  const statuses = [];
  for (let i = 0; i < 8; i++) {
    statuses.push((await api('POST', '/api/signup', { ip: `10.1.0.${i}`, body: { email, username: 'target', password: 'password123' } })).status);
  }
  assert.deepEqual(statuses, [200, 200, 200, 200, 200, 200, 429, 429]);
  const guesses = [];
  for (let i = 0; i < 17; i++) {
    guesses.push((await api('POST', '/api/signup/verify', { ip: `10.2.0.${i}`, body: { email, code: '000000' } })).status);
  }
  assert.equal(guesses.filter(s => s === 429).length, 2);
  assert.ok(guesses.slice(0, 15).every(s => s === 400));
});

test('a sign-up is finished only from where it was started', async () => {
  const email = 'mine@example.com';
  sent.length = 0;
  await api('POST', '/api/signup', { ip: '10.3.0.1', body: { email, username: 'mine', password: 'my-password-1' } });
  // Someone who knows the address signs up over it; the newest code now belongs to their password.
  await api('POST', '/api/signup', { ip: '10.3.0.2', body: { email, username: 'mine', password: 'their-password' } });
  const code = codeIn(sent.at(-1));
  assert.equal((await api('POST', '/api/signup/verify', { ip: '10.3.0.1', body: { email, code } })).status, 400);
  // Sending again from the first address makes it theirs again.
  await api('POST', '/api/signup', { ip: '10.3.0.1', body: { email, username: 'mine', password: 'my-password-1' } });
  const done = await api('POST', '/api/signup/verify', { ip: '10.3.0.1', body: { email, code: codeIn(sent.at(-1)) } });
  assert.equal(done.status, 200);
  assert.equal((await api('POST', '/api/login', { ip: '10.3.0.9', body: { login: email, password: 'their-password' } })).status, 401);
});

test('a word list or message made to be slow to check is checked quickly', () => {
  const list = Array.from({ length: 200 }, (_, i) => 'a '.repeat(27) + 'b' + i);
  hasProfanity('warm up');
  const started = Date.now();
  assert.equal(hasBlockedWord('a '.repeat(1000), list), false);
  assert.equal(hasProfanity('a' + 's'.repeat(1998) + 'x'), false);
  assert.equal(hasProfanity('a' + 's'.repeat(1998)), true);
  assert.equal(hasProfanity('a' + 's5'.repeat(999) + 'x'), false);
  assert.equal(hasBlockedWord('ﷺ'.repeat(2000), ['x']), true);
  assert.ok(Date.now() - started < 500, `took ${Date.now() - started} ms`);
  assert.equal(hasBlockedWord('bad   \n word', ['Bad Word']), true);
  assert.equal(hasBlockedWord('category', ['cat']), false);
  assert.equal(hasBlockedWord('bobcat category', ['*cat', 'dog']), true);
});

test('a page made to be slow to read gives no card, quickly', async t => {
  const evil = '<meta '.repeat(128000);
  const page = http.createServer((req, res) => res.setHeader('content-type', 'text/html').end(req.url === '/ok'
    ? '<html><head><TITLE lang=en>Hello &amp; hi</TITLE><metadata a><meta property="og:description" content="words"></head><body>' : evil));
  await new Promise(resolve => page.listen(0, '127.0.0.1', resolve));
  t.after(() => page.close());
  const links = createLinks({ allowPrivate: true });
  const started = Date.now();
  await links.preview(`http://127.0.0.1:${page.address().port}/slow`).catch(() => null);
  assert.ok(Date.now() - started < 2000, `took ${Date.now() - started} ms`);
  const card = await links.preview(`http://127.0.0.1:${page.address().port}/ok`);
  assert.equal(card.title, 'Hello & hi');
  assert.equal(card.description, 'words');
});

test('blocking the same person over and over tells nobody again, and is limited', async () => {
  const a = (await api('POST', '/api/signup', { ip: '10.4.0.1', body: { email: 'blocker@example.com', username: 'blocker', password: 'password123' } }));
  sent.length = 0;
  const signup = async (name, ip) => {
    await api('POST', '/api/signup', { ip, body: { email: name + '@example.com', username: name, password: 'password123' } });
    return (await api('POST', '/api/signup/verify', { ip, body: { email: name + '@example.com', code: codeIn(sent.at(-1)) } })).body;
  };
  assert.equal(a.status, 200);
  const me = await signup('blockera', '10.4.0.2');
  const other = await signup('blockerb', '10.4.0.3');
  const statuses = [];
  for (let i = 0; i < 62; i++) statuses.push((await api('POST', `/api/blocks/${other.user.id}`, { token: me.token, ip: '10.4.0.2' })).status);
  assert.equal(statuses.filter(s => s === 200).length, 60);
  assert.equal(statuses.at(-1), 429);
});
