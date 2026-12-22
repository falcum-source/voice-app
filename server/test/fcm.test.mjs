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
