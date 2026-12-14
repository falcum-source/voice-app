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

// ---------- Roles, limits per route, uploads ----------
const person = async (name, ip) => {
  sent.length = 0;
  await api('POST', '/api/signup', { ip, body: { email: name + '@example.com', username: name, password: 'password123' } });
  return (await api('POST', '/api/signup/verify', { ip, body: { email: name + '@example.com', code: codeIn(sent.at(-1)) } })).body;
};

test('a role manager cannot hand out, to everyone who joins, a role with more than they have', async () => {
  const owner = await person('roleowner', '10.5.0.1');
  const manager = await person('rolemanager', '10.5.0.2');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, ip: '10.5.0.1', body: { name: 'Roles' } })).body;
  await api('POST', '/api/groups/join', { token: manager.token, ip: '10.5.0.2', body: { code: group.inviteCode } });
  const role = async body => (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, ip: '10.5.0.1', body })).body.group.roles
    .find(r => r.name === body.name);
  const mods = await role({ name: 'Managers', permissions: ['manage_roles'] });
  const bots = await role({ name: 'Bots', permissions: ['admin'] });
  const plain = await role({ name: 'Plain', permissions: [] });
  await api('PUT', `/api/groups/${group.id}/members/${manager.user.id}/roles`, { token: owner.token, ip: '10.5.0.1', body: { roleIds: [mods.id] } });
  const patch = (id, body) => api('PATCH', `/api/roles/${id}`, { token: manager.token, ip: '10.5.0.2', body });
  assert.equal((await patch(bots.id, { auto: true })).status, 403);
  assert.equal((await patch(plain.id, { auto: true })).status, 200);
  assert.equal((await api('PATCH', `/api/roles/${bots.id}`, { token: owner.token, ip: '10.5.0.1', body: { auto: true } })).status, 200);
});

test('routes that write for others to see have a limit of their own', async () => {
  const a = await person('limita', '10.6.0.1');
  const { group } = (await api('POST', '/api/groups', { token: a.token, ip: '10.6.0.1', body: { name: 'Limits' } })).body;
  const channel = group.channels[0].id;
  const { message } = (await api('POST', `/api/channels/${channel}/messages`, { token: a.token, ip: '10.6.0.1', body: { text: 'pin me' } })).body;
  const pins = [];
  for (let i = 0; i < 12; i++) {
    pins.push((await api('POST', `/api/messages/${message.id}/pin`, { token: a.token, ip: '10.6.0.1', body: { pinned: i % 2 === 0 } })).status);
  }
  assert.deepEqual(pins, [...Array(10).fill(200), 429, 429]);
  const searches = [];
  for (let i = 0; i < 22; i++) searches.push((await api('GET', `/api/groups/${group.id}/search?q=pin`, { token: a.token, ip: '10.6.0.1' })).status);
  assert.deepEqual(searches.slice(20), [429, 429]);
  // Deleting a message twice writes one line in the audit log, not two.
  await api('POST', `/api/groups/${group.id}/channels`, { token: a.token, ip: '10.6.0.1', body: { name: 'log', kind: 'audit' } });
  const del = () => api('DELETE', `/api/messages/${message.id}`, { token: a.token, ip: '10.6.0.1' });
  assert.equal((await del()).status, 200);
  assert.equal((await del()).status, 200);
  const detail = (await api('GET', `/api/groups/${group.id}`, { token: a.token, ip: '10.6.0.1' })).body.group;
  const log = detail.channels.find(c => c.kind === 'audit');
  const lines = (await api('GET', `/api/channels/${log.id}/messages`, { token: a.token, ip: '10.6.0.1' })).body.messages;
  assert.equal(lines.filter(m => /deleted their own message/.test(m.text)).length, 1);
});

test('one account cannot hold more than a few dozen waiting requests open', async () => {
  const a = await person('waiter', '10.7.0.1');
  const { group } = (await api('POST', '/api/groups', { token: a.token, ip: '10.7.0.1', body: { name: 'Waits' } })).body;
  const channel = group.channels[0].id;
  const { mark } = (await api('GET', `/api/channels/${channel}/messages`, { token: a.token, ip: '10.7.0.1' })).body;
  const stop = new AbortController();
  const held = Array.from({ length: 40 }, () => fetch(`${base}/api/channels/${channel}/messages?mark=${mark}`, {
    headers: { authorization: 'Bearer ' + a.token, 'x-forwarded-for': '10.7.0.1' }, signal: stop.signal }).catch(() => null));
  await new Promise(resolve => setTimeout(resolve, 300));
  const extra = await api('GET', `/api/channels/${channel}/messages?mark=${mark}`, { token: a.token, ip: '10.7.0.1' });
  assert.equal(extra.status, 429);
  stop.abort();
  await Promise.all(held);
  await new Promise(resolve => setTimeout(resolve, 200));
  // Once they're closed there's room again (answered at once: the mark is old).
  assert.equal((await api('GET', `/api/channels/${channel}/messages?mark=old`, { token: a.token, ip: '10.7.0.1' })).status, 200);
});

test('uploads that are never sent run into a limit', async () => {
  const a = await person('uploader', '10.8.0.1');
  const { group } = (await api('POST', '/api/groups', { token: a.token, ip: '10.8.0.1', body: { name: 'Uploads' } })).body;
  const channel = group.channels[0].id;
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==', 'base64');
  const statuses = [];
  for (let i = 0; i < 42; i++) {
    const response = await fetch(`${base}/api/channels/${channel}/pictures?width=1&height=1`, { method: 'POST', body: png,
      headers: { authorization: 'Bearer ' + a.token, 'x-forwarded-for': '10.8.0.1', 'content-type': 'image/png' } });
    statuses.push(response.status);
    await response.arrayBuffer();
  }
  assert.deepEqual(statuses, [...Array(40).fill(200), 429, 429]);
});

test('a page with no line breaks, or with letters that change length in lower case, still gives its card', async t => {
  const page = http.createServer((req, res) => res.setHeader('content-type', 'text/html; charset=utf-8').end(req.url === '/tight'
    ? '<html><head><meta property="og:title" content="Tight"><meta property="og:description" content="all there"><meta property="og:site_name" content="Site"></head><body>'
    : '<html><head><meta name="x" content="İİİİİİİİİİ"><title>İstanbul</title><meta property="og:description" content="şehir"></head><body>'));
  await new Promise(resolve => page.listen(0, '127.0.0.1', resolve));
  t.after(() => page.close());
  const links = createLinks({ allowPrivate: true });
  const tight = await links.preview(`http://127.0.0.1:${page.address().port}/tight`);
  assert.equal(tight.title, 'Tight');
  assert.equal(tight.description, 'all there');
  assert.equal(tight.site, 'Site');
  const turkish = await links.preview(`http://127.0.0.1:${page.address().port}/tr`);
  assert.equal(turkish.title, 'İstanbul');
  assert.equal(turkish.description, 'şehir');
});

test('one person can change network between asking for a sign-up code and typing it', async () => {
  const email = 'roaming@example.com';
  sent.length = 0;
  await api('POST', '/api/signup', { ip: '2001:db8:1:1::1', body: { email, username: 'roaming', password: 'my-password-1' } });
  const done = await api('POST', '/api/signup/verify', { ip: '10.9.0.1', body: { email, code: codeIn(sent.at(-1)) } });
  assert.equal(done.status, 200);
});

test('odd input is refused, not a server error', async () => {
  assert.equal((await api('POST', '/api/login', { body: { login: { toString: 1 }, password: { valueOf: 2 } } })).status, 401);
  assert.equal((await fetch(base + '/api/channels/%ff/messages')).status, 400);
  const raw = body => fetch(base + '/api/login', { method: 'POST', headers: { 'content-type': 'application/json' }, body });
  assert.equal((await raw('{"login":{"to\\u0053tring":1},"password":"x"}')).status, 401);
  assert.equal((await raw('{"login":' + '['.repeat(9000) + ']'.repeat(9000) + '}')).status, 400);
});

test('a code a stranger asked for later cannot finish a sign-up started elsewhere', async () => {
  const email = 'waiting@example.com';
  sent.length = 0;
  await api('POST', '/api/signup', { ip: '10.4.0.1', body: { email, username: 'waiting', password: 'my-password-1' } });
  await api('POST', '/api/signup', { ip: '10.4.0.2', body: { email, username: 'waiting', password: 'their-password' } });
  assert.equal((await api('POST', '/api/signup/verify', { ip: '10.4.0.1', body: { email, code: codeIn(sent.at(-1)) } })).status, 400);
});

test('a link tag made to be slow to read is read quickly, and its icon is still found', async t => {
  const evil = '<html><head>' + ('<link ' + 'rel='.repeat(480) + '>').repeat(380) + '<title>t</title></head>';
  const page = http.createServer((req, res) => res.setHeader('content-type', 'text/html').end(req.url === '/ok'
    ? '<html><head><title>Icon</title><link rel="shortcut icon" href="/i.png"><link rel=canonical href=/c></head><body>' : evil));
  await new Promise(resolve => page.listen(0, '127.0.0.1', resolve));
  t.after(() => page.close());
  const links = createLinks({ allowPrivate: true });
  const started = Date.now();
  await links.preview(`http://127.0.0.1:${page.address().port}/slow`).catch(() => null);
  assert.ok(Date.now() - started < 1000, `took ${Date.now() - started} ms`);
  assert.equal((await links.preview(`http://127.0.0.1:${page.address().port}/ok`)).title, 'Icon');
});
