import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('registration, verification and login work across clients, and only completed accounts count once', async t => {
  const db = openDatabase(':memory:');
  const sent = new Map();
  const mail = { ready: true, send: async m => sent.set(m.to, m.text.match(/Your code: (\d{6})/)[1]) };
  t.mock.timers.enable({ apis: ['Date'], now: Date.UTC(2026, 11, 21, 12) });
  const server = createApp({
    db, liveKit: liveKit({}), mail, adminEmails: ['windows@example.com'], attemptsPerMinute: 1000,
  }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  await once(server, 'listening');
  async function call(platform, path, { body, token } = {}) {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method: body ? 'POST' : 'GET',
      headers: {
        'content-type': 'application/json', 'x-platform': platform, 'x-e2ee': '1',
        'user-agent': platform === 'web' ? 'Mozilla/5.0' : 'Dart/3.14 (dart:io)',
        ...(token && { authorization: 'Bearer ' + token }),
      },
      body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, 200, [platform, path, data.error].join(' '));
    return data;
  }

  let owner;
  for (const platform of ['windows', 'android', 'ios', 'web', 'other']) {
    const email = platform + '@example.com', password = 'Tést-🔑-password';
    assert.equal((await call(platform, 'health')).ok, true);
    const start = await call(platform, 'signup', { body: { email, username: platform, password, acceptedTerms: true } });
    assert.equal(start.verify, true);
    const code = sent.get(email);
    const created = await call(platform, 'signup/verify', { body: { email, code } });
    assert.ok(created.token);
    if (platform === 'windows') owner = created.token;
    const login = await call(platform, 'login', { body: { login: email, password } });
    assert.equal((await call(platform, 'me', { token: login.token })).user.id, created.user.id);
    // Opening a different client later mustn't change which app completed the registration.
    await call('web', 'me', { token: login.token });
  }
  await call('web', 'signup', { body: { email: 'pending@example.com', username: 'pending', password: 'testing1234' } });
  const stats = () => call('web', 'admin/stats', { token: owner });
  const today = await stats();
  assert.equal(today.users.today, 5);
  assert.deepEqual(today.signupsTodayByPlatform, { windows: 1, android: 1, ios: 1, browser: 1, unknown: 1 });
  t.mock.timers.tick(86400000);
  assert.deepEqual((await stats()).signupsTodayByPlatform, { windows: 0, android: 0, ios: 0, browser: 0, unknown: 0 });
});
