import { test } from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync } from 'node:crypto';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fcmSender } from '../fcm.mjs';

test('FCM uses one access token for concurrent requests, short call expiry and explicit invalidation', async t => {
  assert.equal(fcmSender(), null);
  const dir = mkdtempSync(join(tmpdir(), 'qa-fcm-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'test.json');
  const { privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  writeFileSync(file, JSON.stringify({ project_id: 'qa', client_email: 'test@example.com',
    private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }) }));
  let auth = 0;
  const messages = [];
  const send = fcmSender(file, async (url, options) => {
    if (url === 'https://oauth2.googleapis.com/token') {
      auth++;
      assert.ok(options.body.get('assertion'));
      return Response.json({ access_token: 'fake', expires_in: 3600 });
    }
    assert.equal(url, 'https://fcm.googleapis.com/v1/projects/qa/messages:send');
    assert.equal(options.headers.authorization, 'Bearer fake');
    const { message } = JSON.parse(options.body);
    messages.push(message);
    if (message.token === 'old') return Response.json({ error: { details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 });
    return Response.json({ name: 'fake' });
  });
  assert.deepEqual(await Promise.all([send('new', { call: '1' }), send('old', { read: '[]' })]), ['sent', 'gone']);
  assert.equal(auth, 1);
  assert.equal(messages[0].android.ttl, '25s');
  assert.equal(messages[1].android.priority, 'NORMAL');
  await send('new', { kind: 'match' });
  assert.equal(messages[2].android.ttl, '20s');
});

test('FCM: a busy Google or an old access is tried again, a refused message is not', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'qa-fcm-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'test.json');
  const { privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  writeFileSync(file, JSON.stringify({ project_id: 'qa', client_email: 'test@example.com',
    private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }) }));
  let auth = 0, answers = [], sent = 0;
  const waits = [];
  const send = fcmSender(file, async url => {
    if (url === 'https://oauth2.googleapis.com/token') {
      auth++;
      return Response.json({ access_token: 'fake', expires_in: 3600 });
    }
    sent++;
    const status = answers.shift() ?? 200;
    if (status === 'timeout') throw new Error('timed out');
    return status === 502 ? new Response('<html>Bad gateway</html>', { status }) : Response.json({}, { status });
  }, async ms => { waits.push(ms); });
  const tries = async (data, ...list) => {
    answers = list;
    sent = 0;
    const result = await send('new', data).catch(error => error.message);
    return [result, sent];
  };
  assert.deepEqual(await tries({ kind: 'dm' }, 502, 'timeout'), ['sent', 3]);
  assert.deepEqual(waits, [1000, 5000]);
  assert.deepEqual(await tries({ kind: 'dm' }, 401), ['sent', 2]);
  assert.equal(auth, 2); // asked for a new access
  assert.deepEqual(await tries({ call: '1' }, 503, 503, 503), ['FCM delivery failed (503)', 2]); // a call is over soon
  assert.deepEqual(await tries({ kind: 'dm' }, 400), ['FCM delivery failed (400)', 1]);
});
