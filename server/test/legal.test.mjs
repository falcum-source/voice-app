// The privacy policy and terms of use pages, recording when the terms were accepted, and downloading your data.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    legal: { name: 'Test Operator', address: '1 Test Street, Testville', email: 'privacy@example.com', number: 'BE 0123.456.789' } }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

test('privacy policy, terms and support pages', async () => {
  for (const path of ['/privacy', '/terms', '/support']) {
    const response = await fetch(base + path);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type'), /text\/html/);
    const html = await response.text();
    if (path !== '/support') assert.match(html, /Test Operator/);
    assert.match(html, /privacy@example\.com/);
    if (path !== '/support') assert.match(html, /enterprise number BE 0123\.456\.789/);
    assert.doesNotMatch(html, /not set yet/);
  }
});

test('only the email is needed: no name or address shows nothing personal', async () => {
  const { legalPages } = await import('../legal.mjs');
  const { privacy, terms } = legalPages({ email: 'privacy@example.com' });
  for (const html of [privacy, terms]) {
    assert.doesNotMatch(html, /not set yet/);
    assert.match(html, /Destinova \("we"\)|controller of your personal data is Destinova\./);
  }
  assert.match(legalPages({}).privacy, /LEGAL_EMAIL not set yet/);
});

test('terms acceptance is recorded, and you can download your data', async () => {
  const accepted = (await api('POST', '/api/signup', { body: { email: 'ana@example.com', username: 'ana', password: 'password123', acceptedTerms: true } })).body;
  const older = (await api('POST', '/api/signup', { body: { email: 'ben@example.com', username: 'ben', password: 'password123' } })).body;
  const termsAt = id => db.prepare('SELECT terms_at FROM users WHERE id = ?').get(id).terms_at;
  assert.ok(termsAt(accepted.user.id) > 0);
  assert.equal(termsAt(older.user.id), null);

  const server = (await api('POST', '/api/groups', { token: accepted.token, body: { name: 'Squad' } })).body.group;
  const channel = (await api('GET', `/api/groups/${server.id}`, { token: accepted.token })).body.group.channels[0].id;
  await api('POST', `/api/channels/${channel}/messages`, { token: accepted.token, body: { text: 'my words' } });

  assert.equal((await api('POST', '/api/me/export')).status, 401);
  const { url } = (await api('POST', '/api/me/export', { token: accepted.token })).body;
  const download = await fetch(base + url);
  assert.equal(download.status, 200);
  assert.match(download.headers.get('content-disposition'), /attachment; filename="destinova-data-ana\.json"/);
  const data = await download.json();
  assert.equal(data.account.email, 'ana@example.com');
  assert.ok(data.account.termsAcceptedAt);
  assert.deepEqual(data.memberships.map(m => [m.name, m.owner]), [['Squad', true]]);
  assert.deepEqual(data.messages.map(m => m.text), ['my words']);
  // The link works once.
  assert.equal((await fetch(base + url)).status, 404);
});
