// Reading every ticket with TICKETS_KEY (GET /api/admin/tickets), for Claude: only with the right key, read only.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const KEY = 'k'.repeat(32);
let servers = [], base, bare;
before(async () => {
  const start = async options => {
    const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, ...options }).listen(0);
    await new Promise(resolve => server.once('listening', resolve));
    servers.push(server);
    return `http://127.0.0.1:${server.address().port}`;
  };
  base = await start({ ticketsKey: KEY });
  bare = await start({});
});
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

async function api(method, path, { token, body, at = base } = {}) {
  const response = await fetch(at + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}

test('the tickets can be read with the key, and only with it', async () => {
  const ana = (await api('POST', '/api/signup', { body: { email: 'tx@example.com', username: 'txana', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Bugs' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'tickets', kind: 'tickets' } })).body.channel;
  const opened = (await api('POST', `/api/channels/${channel.id}/tickets`, { token: ana.token,
    body: { kind: 'bug', title: 'Sound cuts out', body: 'In voice, after a minute.', appVersion: '0.1.1-test.229', platform: 'windows' } })).body.ticket;
  await api('POST', `/api/tickets/${opened.id}/replies`, { token: ana.token, body: { text: 'Still happens.' } });

  assert.equal((await api('GET', '/api/admin/tickets')).status, 401);
  assert.equal((await api('GET', '/api/admin/tickets', { token: 'x'.repeat(32) })).status, 401);
  assert.equal((await api('GET', '/api/admin/tickets', { token: ana.token })).status, 401); // an account's pass isn't the key
  assert.equal((await api('GET', '/api/admin/tickets', { token: KEY, at: bare })).status, 404); // no key set: not there

  const { tickets } = (await api('GET', '/api/admin/tickets', { token: KEY })).body;
  assert.equal(tickets.length, 1);
  const [t] = tickets;
  assert.deepEqual([t.server, t.channel, t.number, t.kind, t.status, t.title, t.body, shownName(t.author), t.appVersion, t.platform],
    ['Bugs', 'tickets', 1, 'bug', 'open', 'Sound cuts out', 'In voice, after a minute.', 'txana', '0.1.1-test.229', 'windows']);
  assert.deepEqual(t.replies.map(r => [shownName(r.author), r.text]), [['txana', 'Still happens.']]);
  assert.equal((await api('GET', '/api/admin/tickets?status=done', { token: KEY })).body.tickets.length, 0);
});

test('a ticket’s pictures can be fetched with the key', async () => {
  const PNG = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000' + '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082', 'hex');
  const ana = (await api('POST', '/api/signup', { body: { email: 'txpic@example.com', username: 'txpic', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pics' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'tickets', kind: 'tickets' } })).body.channel;
  const upload = async () => (await (await fetch(`${base}/api/channels/${channel.id}/pictures?width=1&height=1`, {
    method: 'POST', headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token }, body: PNG })).json()).picture.id;
  const [one, two, loose] = [await upload(), await upload(), await upload()];
  const opened = (await api('POST', `/api/channels/${channel.id}/tickets`, { token: ana.token,
    body: { kind: 'bug', title: 'Looks wrong', body: 'Picture.', pictureIds: [one] } })).body.ticket;
  await api('POST', `/api/tickets/${opened.id}/replies`, { token: ana.token, body: { pictureIds: [two] } });
  const t = (await api('GET', '/api/admin/tickets', { token: KEY })).body.tickets.find(x => x.title === 'Looks wrong');
  assert.deepEqual(t.pictures, [`/api/admin/tickets/pictures/${one}`]);
  assert.deepEqual(t.replies[0].pictures, [`/api/admin/tickets/pictures/${two}`]);
  const get = (id, token) => fetch(`${base}/api/admin/tickets/pictures/${id}`, { headers: token ? { authorization: 'Bearer ' + token } : {} });
  assert.equal((await get(one, KEY)).status, 200);
  assert.equal((await get(two, KEY)).headers.get('content-type'), 'image/png');
  assert.equal((await get(one)).status, 401);
  assert.equal((await get(one, ana.token)).status, 401);
  assert.equal((await get(loose, KEY)).status, 404); // not in a ticket: not readable with the key
});

test('a ticket can be closed with the key, with a reply, as the server’s owner', async () => {
  const ana = (await api('POST', '/api/signup', { body: { email: 'txclose@example.com', username: 'txclose', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Close' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'tickets', kind: 'tickets' } })).body.channel;
  const opened = (await api('POST', `/api/channels/${channel.id}/tickets`, { token: ana.token,
    body: { kind: 'feature', title: 'Dark mode', body: 'Please.' } })).body.ticket;
  const listed = (await api('GET', '/api/admin/tickets', { token: KEY })).body.tickets.find(t => t.title === 'Dark mode');
  assert.equal(listed.id, opened.id);

  const close = (body, token = KEY) => api('POST', `/api/admin/tickets/${opened.id}/status`, { token, body });
  assert.equal((await close({ status: 'done' }, ana.token)).status, 401);
  assert.equal((await api('POST', `/api/admin/tickets/${opened.id}/status`, { token: KEY, at: bare, body: { status: 'done' } })).status, 404);
  assert.equal((await close({ status: 'gone' })).status, 400);
  assert.equal((await api('POST', '/api/admin/tickets/nope/status', { token: KEY, body: { status: 'done' } })).status, 404);
  assert.equal((await close({ status: 'done', reply: 'Already added in 0.1.12.' })).status, 200);

  const seen = (await api('GET', `/api/tickets/${opened.id}`, { token: ana.token })).body;
  assert.equal(seen.ticket.status, 'done');
  assert.deepEqual(seen.replies.map(r => [r.kind ?? null, r.text, shownName(r.author.username)]),
    [[null, 'Already added in 0.1.12.', 'txclose'], ['status', 'done', 'txclose']]);
  assert.equal((await api('GET', '/api/admin/tickets?status=done', { token: KEY })).body.tickets.some(t => t.id === opened.id), true);
});
