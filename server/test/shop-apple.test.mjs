// In-app purchases from the iPhone (apple-store.mjs, shop.mjs): purchases signed by the App Store are checked and
// recorded for the account they were bought for; renewals and refunds come from Apple's notices.
//
// test/fixtures/apple holds a made-up certificate chain shaped like Apple's (a root, an intermediate and a signing
// certificate with Apple's App Store marks; plainleaf has no mark). Its keys are for these tests only.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { X509Certificate, createPrivateKey, sign } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { verifyAppleJws, APPLE_ROOT } from '../apple-store.mjs';
import { createShop } from '../shop.mjs';

const fixture = name => readFileSync(new URL(`./fixtures/apple/${name}`, import.meta.url));
const pemBody = pem => pem.toString().replace(/-----[^-]+-----|\s/g, '');
const root = new X509Certificate(fixture('root.pem'));
const b64url = value => Buffer.from(JSON.stringify(value)).toString('base64url');

/** A JWS like the App Store's, signed with the test chain ([leaf]: 'leaf', or 'plainleaf' without Apple's mark). */
function jws(payload, leaf = 'leaf') {
  const header = { alg: 'ES256', x5c: [pemBody(fixture(`${leaf}.pem`)), pemBody(fixture('inter.pem')), pemBody(fixture('root.pem'))] };
  const data = `${b64url(header)}.${b64url(payload)}`;
  const signature = sign('sha256', Buffer.from(data), { key: createPrivateKey(fixture(`${leaf}.key`)), dsaEncoding: 'ieee-p1363' });
  return `${data}.${signature.toString('base64url')}`;
}

const tx = (over = {}) => ({
  bundleId: 'com.destinovacall.app', environment: 'Sandbox', productId: 'style_holo', transactionId: '1001',
  originalTransactionId: '1001', signedDate: Date.now(), ...over,
});

test('only a JWS signed through a chain with Apple\'s marks to the root passes', () => {
  assert.equal(verifyAppleJws(jws(tx()), { root }).productId, 'style_holo');
  assert.throws(() => verifyAppleJws(jws(tx()), { root: APPLE_ROOT }), /Not signed by Apple/);
  assert.throws(() => verifyAppleJws(jws(tx(), 'plainleaf'), { root }), /Not signed by Apple/);
  const good = jws(tx());
  const [h, , s] = good.split('.');
  assert.throws(() => verifyAppleJws(`${h}.${b64url(tx({ productId: 'style_neon' }))}.${s}`, { root }), /Not signed by Apple/);
  assert.throws(() => verifyAppleJws('nonsense', { root }), /Not a signed purchase/);
});

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

test('purchases from the iPhone, a renewal, a refund, and a purchase made for another account', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'], shop: { enabled: true, appleRoot: root } }).listen(0);
  servers.push(server);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (method, path, token, body) => {
    const response = await fetch(base + path, {
      method,
      headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const signUp = async (email, username) =>
    (await call('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).body;
  const boss = await signUp('boss@example.com', 'boss');
  const other = await signUp('other@example.com', 'other');
  const t = boss.token;
  const id = boss.user.id;
  await call('PUT', '/api/shop/preview', t, { as: 'expired' });

  // Not shown to someone the shop doesn't show for.
  assert.equal((await call('POST', '/api/shop/apple', other.token, { transactions: [jws(tx())] })).status, 404);

  // A style, and the products the app asks the App Store for.
  let shop = (await call('POST', '/api/shop/apple', t, { transactions: [jws(tx({ appAccountToken: id }))] })).body;
  assert.equal(shop.styles.find(s => s.id === 'holo').state, 'owned');
  assert.equal(shop.styles.find(s => s.id === 'royal-flush').apple, 'style_royal_flush');
  assert.equal(shop.bundles.find(b => b.id === 'glow').apple, 'bundle_glow');
  assert.equal(shop.membership.apple, 'member_monthly');
  // Sent again (restored): still one.
  shop = (await call('POST', '/api/shop/apple', t, { transactions: [jws(tx({ appAccountToken: id }))] })).body;
  assert.equal(shop.styles.find(s => s.id === 'holo').state, 'owned');

  // Bought for another account: not counted for this one.
  shop = (await call('POST', '/api/shop/apple', t, {
    transactions: [jws(tx({ productId: 'style_neon', transactionId: '2001', originalTransactionId: '2001', appAccountToken: other.user.id }))],
  })).body;
  assert.equal(shop.styles.find(s => s.id === 'neon').state, 'for-sale');
  // Another app's purchase, a forged one.
  assert.equal((await call('POST', '/api/shop/apple', t, { transactions: [jws(tx({ bundleId: 'com.other.app' }))] })).status, 400);
  assert.equal((await call('POST', '/api/shop/apple', t, { transactions: [jws(tx(), 'plainleaf')] })).status, 400);

  // A membership; Apple's notice of its renewal moves its end; its refund takes it away.
  const month = Date.now() + 30 * 864e5;
  const member = over => tx({ productId: 'member_monthly', transactionId: '3001', originalTransactionId: '3000', appAccountToken: id,
    expiresDate: month, ...over });
  shop = (await call('POST', '/api/shop/apple', t, { transactions: [jws(member())] })).body;
  assert.equal(shop.status, 'member');
  const notice = (data, type = 'X') => call('POST', '/api/apple/notifications', null, { signedPayload: jws({ notificationType: type, signedDate: Date.now(),
    data: { bundleId: 'com.destinovacall.app', signedTransactionInfo: jws(data) } }) });
  assert.equal((await notice(member({ transactionId: '3002', expiresDate: month + 30 * 864e5 }))).status, 200);
  shop = (await call('GET', '/api/shop', t)).body;
  assert.equal(shop.memberUntil, month + 30 * 864e5);
  await notice(member());
  await notice(member({ revocationDate: Date.now() }));
  assert.equal((await call('GET', '/api/shop', t)).body.memberUntil, month + 30 * 864e5);
  await notice(member({ transactionId: '3002', revocationDate: Date.now() }));
  shop = (await call('GET', '/api/shop', t)).body;
  assert.equal(shop.status, 'basic');
  // Supporter renews independently. Old notices and restored refunded receipts cannot undo the latest payment.
  const supporter = over => member({ productId: 'supporter_monthly', transactionId: '5001', originalTransactionId: '5000', ...over });
  const subscribe = async over => (await call('POST', '/api/shop/apple', t, { transactions: [jws(supporter(over))] })).body;
  assert.equal((await subscribe({ expiresDate: null })).recorded, false);
  assert.equal((await subscribe()).supporterUntil, month);
  const renewal = { transactionId: '5002', expiresDate: month + 30 * 864e5 };
  await notice(supporter(renewal));
  await notice(supporter({ revocationDate: Date.now() }));
  shop = (await call('GET', '/api/shop', t)).body;
  assert.equal(shop.supporterUntil, renewal.expiresDate);
  assert.equal(shop.memberUntil, null);
  assert.equal(shop.noWatermark, false);
  await notice(supporter({ ...renewal, revocationDate: Date.now() }));
  assert.equal((await subscribe(renewal)).supporterUntil, null);
  // A refunded style goes too.
  await notice(tx({ revocationDate: Date.now() }));
  shop = (await call('GET', '/api/shop', t)).body;
  assert.equal(shop.styles.find(s => s.id === 'holo').state, 'for-sale');
  // Unless Apple takes that refund back: then it's theirs again, and counts as sold again.
  const flush = tx({ productId: 'style_royal_flush', environment: 'Production', transactionId: '6001', originalTransactionId: '6001', appAccountToken: id, price: 990 });
  const sold = async () => {
    const { all } = (await call('GET', '/api/admin/earnings', t)).body;
    return [(await call('GET', '/api/shop', t)).body.styles.find(s => s.id === 'royal-flush').state, all.sales, all.refunds];
  };
  await call('POST', '/api/shop/apple', t, { transactions: [jws(flush)] });
  assert.deepEqual(await sold(), ['owned', 1, 0]);
  await notice({ ...flush, revocationDate: Date.now() }, 'REFUND');
  assert.deepEqual(await sold(), ['for-sale', 0, 1]);
  await notice(flush, 'REFUND_REVERSED');
  assert.deepEqual(await sold(), ['owned', 1, 0]);
  // A bundle the owner made in the app has its own product id, and a purchase of it counts.
  await call('POST', '/api/admin/cards/bundles', t, { name: 'Night pack', styles: ['neon', 'storm'] });
  shop = (await call('GET', '/api/shop', t)).body;
  assert.equal(shop.bundles.find(b => b.id === 'night-pack').apple, 'bundle_night_pack');
  shop = (await call('POST', '/api/shop/apple', t, {
    transactions: [jws(tx({ productId: 'bundle_night_pack', transactionId: '4001', originalTransactionId: '4001', appAccountToken: id }))],
  })).body;
  assert.equal(shop.bundles.find(b => b.id === 'night-pack').owned, true);
  assert.equal(shop.styles.find(s => s.id === 'storm').state, 'owned');
  // A notice not signed by Apple is refused.
  assert.equal((await call('POST', '/api/apple/notifications', null, { signedPayload: 'nope' })).status, 400);
});

test('with SHOP_REVIEW the app review accounts see the shop, held to it like a new account', () => {
  const db = openDatabase(':memory:');
  const options = { db, now: Date.now, fail: (status, message) => { throw new Error(message); },
    isAdmin: () => false, isTester: () => false, enabled: true,
    isReviewer: user => /@review\.invalid$/.test(user.email) };
  const reviewer = { id: 'r', email: 'applereview@review.invalid', created_at: 0 };
  // Without it (the first App Store review is without purchases), they don't see it and keep every style.
  const off = createShop(options);
  assert.equal(off.shown(reviewer), false);
  assert.equal(off.cardStyleAllowed(reviewer, 'holo'), true);
  const shop = createShop({ ...options, review: true });
  assert.equal(shop.shown(reviewer), true);
  assert.equal(shop.shape(reviewer).status, 'basic');
  assert.equal(shop.cardStyleAllowed(reviewer, 'holo'), false);
  assert.equal(shop.shown({ id: 'x', email: 'someone@example.com', created_at: 0 }), false);
});
