import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { playBilling } from '../google-play.mjs';

test('Play notifications recheck the store, apply renewed expiry, and retry after verification failure', async () => {
  const db = new DatabaseSync(':memory:');
  db.exec("CREATE TABLE users (id TEXT PRIMARY KEY); INSERT INTO users VALUES ('u')");
  const now = Date.now();
  let until = now + 100000;
  let stored, hash, offline = false;
  const acknowledged = [];
  const play = {
    packageName: 'com.destinovacall.app',
    async pull() {
      const data = Buffer.from(JSON.stringify({ packageName: play.packageName,
        subscriptionNotification: { purchaseToken: 'renewal', notificationType: 2 } })).toString('base64');
      return { receivedMessages: [{ message: { data }, ackId: 'message' }] };
    },
    async get(token, subscription) {
      assert.equal(token, 'renewal');
      assert.equal(subscription, true);
      if (offline) throw Error('unavailable');
      return { subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE',
        externalAccountIdentifiers: { obfuscatedExternalAccountId: hash },
        lineItems: [{ productId: 'member_monthly', expiryTime: new Date(until).toISOString() }] };
    },
    async done(ids) { acknowledged.push(...ids); },
  };
  const billing = playBilling({ db, play, now: () => now, fail: () => { throw Error('rejected'); },
    itemFor: () => ({ kind: 'membership', item: 'member' }),
    q: {
      byRef: { get: () => stored },
      addRef: { run: (user, kind, item, source, at, expiry, ref) => {
        assert.equal(user, 'u');
        assert.equal(source, 'google');
        assert.notEqual(ref, 'renewal');
        stored = { user_id: user, until: expiry };
      } },
      setUntil: { run: expiry => { stored.until = expiry; } },
    },
  });
  hash = billing.register('u');
  await billing.poll();
  assert.equal(stored.until, until);
  until += 864e5;
  offline = true;
  await billing.poll();
  assert.deepEqual(acknowledged, ['message']);
  offline = false;
  await billing.poll();
  assert.equal(stored.until, until);
  assert.deepEqual(acknowledged, ['message', 'message']);
  db.close();
});
