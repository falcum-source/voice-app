// "Connect your phone to your PC": your own devices find each other and pass messages (POST /api/phone-link).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';

let server, base;
before(async () => {
  const app = createApp({ db: openDatabase(':memory:'), adminEmails: [], attemptsPerMinute: 1000 });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
const signup = name => api('POST', '/api/signup', { body: { email: name + '@example.com', username: name, password: 'password123' } })
  .then(r => r.body);

test('your devices find each other and pass messages, only to your own', async () => {
  const me = await signup('linker');
  const other = await signup('stranger');
  const beat = (token, body) => api('POST', '/api/phone-link', { token, body });

  assert.equal((await beat(me.token, { device: 'short', kind: 'pc' })).status, 400);
  assert.equal((await beat(me.token, { device: 'pc-device-1', kind: 'tv' })).status, 400);

  const pc = await beat(me.token, { device: 'pc-device-1', kind: 'pc', name: 'Desk' });
  assert.equal(pc.status, 200);
  assert.deepEqual(pc.body.devices, []);

  // Someone else's devices are never listed, and can't send to yours.
  await beat(other.token, { device: 'stranger-phone', kind: 'phone', send: [{ to: 'pc-device-1', message: { hi: 1 } }] });

  const phone = await beat(me.token, {
    device: 'phone-device-1', kind: 'phone', name: 'iPhone',
    send: [{ to: 'pc-device-1', message: { type: 'offer', key: 'abc', port: 47823 } }],
  });
  assert.deepEqual(phone.body.devices, [{ device: 'pc-device-1', kind: 'pc', name: 'Desk' }]);

  const got = await beat(me.token, { device: 'pc-device-1', kind: 'pc', name: 'Desk' });
  assert.deepEqual(got.body.devices, [{ device: 'phone-device-1', kind: 'phone', name: 'iPhone' }]);
  assert.deepEqual(got.body.inbox, [{ from: 'phone-device-1', message: { type: 'offer', key: 'abc', port: 47823 } }]);
  // Each message is handed over once.
  assert.deepEqual((await beat(me.token, { device: 'pc-device-1', kind: 'pc' })).body.inbox, []);

  // Leaving: no longer listed.
  await api('POST', '/api/phone-link/left', { token: me.token, body: { device: 'pc-device-1' } });
  assert.deepEqual((await beat(me.token, { device: 'phone-device-1', kind: 'phone' })).body.devices, []);
  assert.equal((await api('POST', '/api/phone-link', { body: { device: 'pc-device-1', kind: 'pc' } })).status, 401);
});
