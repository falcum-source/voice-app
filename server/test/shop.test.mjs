import { paypalConfig } from '../paypal.mjs';
import { createHmac } from 'node:crypto';
import { stripeConfig } from '../stripe.mjs';
// The shop (shop.mjs): hidden from everyone but admins, who can look at it as a new account; seasonal cards to claim,
// test purchases, a 7-day trial and a membership.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { BETA_CLAIMS, styleAllowed } from '../shop.mjs';
import { createCatalog } from '../card-catalog.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

async function start(shop, db = openDatabase(':memory:')) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'], testersBefore: 0, shop }).listen(0);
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
  return { call, signUp, base };
}

test('a style put together in the Customise menu needs each of its parts', () => {
  const owns = ids => id => ids.includes(id);
  assert.equal(styleAllowed(null, owns([])), true);
  assert.equal(styleAllowed('midnight', owns([])), true);
  assert.equal(styleAllowed('custom-112233-445566', owns([])), true);
  assert.equal(styleAllowed('holo', owns([])), false);
  assert.equal(styleAllowed('holo', owns(['holo'])), true);
  // Free colours, a paid frame.
  assert.equal(styleAllowed('mix_midnight_neon_none', owns([])), false);
  assert.equal(styleAllowed('mix_midnight_neon_none', owns(['neon'])), true);
  // Your own gradient with no frame and an effect that comes with a paid style.
  assert.equal(styleAllowed('mix_112233-445566_none_dice', owns([])), false);
  assert.equal(styleAllowed('mix_112233-445566_none_dice', owns(['dice'])), true);
  // Snow comes with any of the winter cards.
  assert.equal(styleAllowed('mix_ocean_none_snow', owns(['frost'])), true);
  // Hand-drawn smoke comes with the smoke style.
  assert.equal(styleAllowed('mix_ocean_none_inksmoke', owns([])), false);
  assert.equal(styleAllowed('mix_ocean_none_inksmoke', owns(['smoke'])), true);
  // A style the shop doesn't know (from a newer app) is left alone.
  assert.equal(styleAllowed('someday', owns([])), true);
});

test('the shop is hidden from everyone but admins, and nothing changes for anyone else', async () => {
  const { call, signUp } = await start({ enabled: true, testMode: true });
  const boss = await signUp('boss@example.com', 'boss');
  const tess = await signUp('t@example.com', 'tess');
  assert.deepEqual((await call('GET', '/api/shop', tess.token)).body, { shown: false, noWatermark: false, cards: { all: false, manage: false, hidden: [], added: [] } });
  assert.equal((await call('POST', '/api/shop/test-buy', tess.token, { kind: 'style', item: 'holo' })).status, 404);
  // A tester keeps every style.
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'holo' })).status, 200);
  const shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.shown, true);
  assert.equal(shop.status, 'open');
  assert.equal(shop.stream1440, true);

  // Turned off (the live site): not even admins see it.
  const off = await start({});
  const offBoss = await off.signUp('boss@example.com', 'boss');
  // (The owner also gets the beta testers' free cards to try: the 'beta-claims' switch starts on for the owners.)
  const { beta, ...offShop } = (await off.call('GET', '/api/shop', offBoss.token)).body;
  assert.deepEqual(offShop, { shown: false, noWatermark: false, cards: { all: true, manage: true, hidden: [], added: [] } });
  assert.equal(beta.left, BETA_CLAIMS);
  // A COM rank card can't be had with a free card: only by reaching the rank. Mission cards can, as before.
  await off.call('PUT', '/api/admin/cards/registry', offBoss.token, { styles: [
    { id: 'com-tide', batch: 'COM', decor: 'comTide' }, { id: 'com-legend', batch: 'COM', decor: 'comLegend' }] });
  const { claimable, unreleased } = (await off.call('GET', '/api/shop', offBoss.token)).body.beta;
  assert.ok(claimable.includes('com-tide'));
  assert.ok(!claimable.includes('com-legend') && !unreleased.includes('com-legend'));
  assert.equal((await off.call('POST', '/api/cards/beta-claim', offBoss.token, { style: 'com-legend' })).status, 409);
});

test('an admin looking as a new account: trial, then basic, claims, test purchases and a membership', async () => {
  const { call, signUp } = await start({ enabled: true, testMode: true });
  const boss = await signUp('boss@example.com', 'boss');
  const t = boss.token;
  await call('PUT', '/api/me/card-style', t, { style: 'holo' });

  let shop = (await call('PUT', '/api/shop/preview', t, { as: 'trial' })).body;
  assert.equal(shop.status, 'trial');
  assert.ok(shop.trialUntil > Date.now() + 6 * 864e5);
  assert.equal(shop.stream1440, true);

  shop = (await call('PUT', '/api/shop/preview', t, { as: 'expired' })).body;
  assert.equal(shop.status, 'basic');
  assert.equal(shop.stream1440, false);
  // The paid style they had shows as the plain card, and can't be picked again.
  assert.equal((await call('GET', '/api/me', t)).body.profile.cardStyle, undefined);
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'neon' })).status, 403);
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'ocean' })).status, 200);
  // Seasonal cards: claimed for free while the season lasts.
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'frost' })).status, 403);
  shop = (await call('POST', '/api/shop/claim', t, { style: 'frost' })).body;
  assert.equal(shop.styles.find(s => s.id === 'frost').state, 'claimed');
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'frost' })).status, 200);
  assert.equal((await call('POST', '/api/shop/claim', t, { style: 'holo' })).status, 400);

  // A style, then a bundle.
  shop = (await call('POST', '/api/shop/test-buy', t, { kind: 'style', item: 'neon' })).body;
  assert.equal(shop.styles.find(s => s.id === 'neon').usable, true);
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'mix_midnight_neon_none' })).status, 200);
  shop = (await call('POST', '/api/shop/test-buy', t, { kind: 'bundle', item: 'casino' })).body;
  assert.equal(shop.bundles.find(b => b.id === 'casino').owned, true);
  assert.equal(shop.styles.find(s => s.id === 'roulette').usable, true);
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);

  // Streamer keeps the original membership billing ID and only unlocks streaming extras.
  shop = (await call('POST', '/api/shop/test-buy', t, { kind: 'membership' })).body;
  assert.equal(shop.status, 'member');
  assert.equal(shop.membership.name, 'Streamer');
  assert.equal(shop.membership.price, 399);
  assert.ok(!shop.membership.perks.some(p => /style|card|badge/i.test(p)));
  assert.equal(shop.stream1440, true);
  assert.equal(shop.noWatermark, true);
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  assert.equal((await call('PUT', '/api/me/card-style', t, { style: 'holo' })).status, 403);
  assert.ok(!(await call('GET', '/api/me', t)).body.badges.available.includes('supporter'));
  shop = (await call('POST', '/api/shop/test-buy', t, { kind: 'supporter' })).body;
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, true);
  assert.equal(shop.noWatermark, true);
  shop = (await call('POST', '/api/shop/test-end-supporter', t)).body;
  assert.equal(shop.supporterUntil, null);
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  assert.equal(shop.stream1440, true);
  shop = (await call('POST', '/api/shop/test-end-membership', t)).body;
  assert.equal(shop.status, 'basic');
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  assert.equal(shop.styles.find(s => s.id === 'neon').usable, true);

  // Starting over, then back to themselves (a tester: everything).
  shop = (await call('POST', '/api/shop/test-reset', t)).body;
  assert.equal(shop.styles.find(s => s.id === 'neon').usable, false);
  assert.equal(shop.styles.find(s => s.id === 'frost').state, 'claimable');
  shop = (await call('PUT', '/api/shop/preview', t, { as: 'me' })).body;
  assert.equal(shop.status, 'open');
  assert.equal((await call('GET', '/api/me', t)).body.profile.cardStyle, 'mix_midnight_neon_none');
});

test('Supporter includes the current shop, optional badge and reviewed small-server links until expiry', async () => {
  let time = Date.now();
  const now = () => time;
  const db = openDatabase(':memory:');
  const { call, signUp, base } = await start({ enabled: true, everyone: true, testMode: true, now }, db);
  const admin = await signUp('boss@example.com', 'boss');
  const owner = await signUp('owner@example.com', 'organiser');
  const viewer = await signUp('viewer@example.com', 'viewer');
  const t = owner.token;
  time += 8 * 864e5;
  createCatalog({ db, now }).edit(data => {
    data.styles.neon.status = 'off'; // Only in the Glow pack.
    data.styles.frost.until = now() + 35 * 864e5;
    data.styles.private = { status: 'hidden' };
    data.styles.beta = { status: 'beta' };
    data.styles.soon = { status: 'paid', from: now() + 864e5 };
    data.styles.retired = { status: 'off' };
  });
  const shop = async () => (await call('GET', '/api/shop', t)).body;
  const buy = () => call('POST', '/api/shop/test-buy', t, { kind: 'supporter' });
  const wear = style => call('PUT', '/api/me/card-style', t, { style });
  const badge = show => call('PUT', '/api/me/badges', t, { badges: show ? ['supporter'] : [] });
  const card = async () => (await call('GET', '/api/users/' + owner.user.id, viewer.token)).body.user;
  const group = (await call('POST', '/api/groups', t, { name: 'Local' })).body.group;
  await call('POST', '/api/groups/join', viewer.token, { code: group.inviteCode });
  const path = '/api/groups/' + group.id;
  const request = code => call('POST', path + '/invite-request', t, { code });
  const queue = '/api/admin/invite-requests';
  const approve = async () => {
    const [row] = (await call('GET', queue, admin.token)).body.requests;
    return call('POST', queue + '/' + row.id, admin.token, { approve: true });
  };
  const feature = '/api/admin/features/supporter-subscription';
  assert.equal((await shop()).status, 'basic');
  assert.equal((await shop()).supporter, undefined);
  assert.doesNotMatch(await (await fetch(base + '/shop')).text(), /id="supporter"/);
  assert.equal((await buy()).status, 400);
  assert.equal((await call('POST', feature + '/people', admin.token, { name: owner.user.username })).status, 200);
  assert.equal((await shop()).supporter.price, 2999);
  assert.equal((await shop()).supporter.apple, 'supporter_monthly');
  assert.equal((await request('small')).status, 403);
  assert.equal((await wear('holo')).status, 403);
  await call('POST', '/api/shop/test-buy', t, { kind: 'style', item: 'dice' });
  const active = (await buy()).body;
  assert.equal(active.supporterUntil, time + 30 * 864e5);
  assert.equal(active.status, 'supporter');
  assert.equal(active.stream1440, false);
  assert.equal(active.noWatermark, false);
  assert.equal(active.memberUntil, null);
  assert.ok(active.styles.filter(s => s.state === 'for-sale').every(s => s.usable));
  assert.equal(active.bundles.find(b => b.id === 'glow').owned, false);
  assert.equal((await buy()).status, 409);
  for (const style of ['private', 'beta', 'soon', 'retired']) assert.equal((await wear(style)).status, 403, style);
  for (const style of ['neon', 'frost', 'mix_midnight_holo_lightning', 'holo'])
    assert.equal((await wear(style)).status, 200, style);
  assert.equal((await card()).cardStyle, 'holo');
  await call('POST', '/api/shop/claim', t, { style: 'frost' });
  assert.deepEqual((await call('GET', '/api/me', t)).body.badges, { available: ['supporter'], shown: [] });
  await badge(true);
  assert.deepEqual((await card()).badges, ['supporter']);
  await badge(false);
  assert.equal((await card()).badges, undefined);
  const other = (await call('POST', '/api/groups', viewer.token, { name: 'Other' })).body.group;
  await call('POST', '/api/groups/join', t, { code: other.inviteCode });
  assert.equal((await call('POST', '/api/groups/' + other.id + '/invite-request', t, { code: 'small' })).status, 403);
  assert.equal((await call('POST', path + '/invite', t, { code: 'small' })).status, 403);
  assert.equal((await request('small')).body.pendingInvite, 'SMALL');
  assert.equal((await request('again')).status, 409);
  assert.equal((await approve()).body.inviteCode, 'SMALL');
  await badge(true);
  assert.equal((await request('second')).status, 200);
  await call('PUT', feature, admin.token, { state: 'off' });
  time += 864e5;
  assert.equal((await wear('soon')).status, 200);
  time = active.supporterUntil;
  assert.equal((await approve()).status, 403);
  assert.equal((await request('third')).status, 403);
  assert.equal((await shop()).supporterUntil, null);
  assert.equal((await card()).badges, undefined);
  assert.equal((await card()).cardStyle, undefined);
  assert.deepEqual((await badge(true)).body.badges.available, []);
  assert.equal((await wear('neon')).status, 403);
  assert.equal((await wear('dice')).status, 200);
  assert.equal((await wear('frost')).status, 200);
  assert.equal((await call('GET', '/api/invites/small', t)).body.invite.groupId, group.id);
  await call('POST', '/api/admin/supporters', admin.token, { name: owner.user.username });
  assert.deepEqual((await card()).badges, ['supporter']);
  assert.equal((await wear('neon')).status, 403);
  assert.equal((await approve()).status, 403);
});

test('no test purchases outside test mode, and seasons end', async () => {
  let clock = Date.parse('2027-03-01T12:00:00Z');
  const { call, signUp } = await start({ enabled: true, everyone: true, now: () => clock });
  const boss = await signUp('boss@example.com', 'boss');
  await call('PUT', '/api/shop/preview', boss.token, { as: 'expired' });
  assert.equal((await call('POST', '/api/shop/test-buy', boss.token, { kind: 'style', item: 'holo' })).status, 403);
  assert.equal((await call('POST', '/api/shop/claim', boss.token, { style: 'frost' })).status, 410);
  const shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.styles.find(s => s.id === 'frost').state, 'gone');
});

test('admins give memberships without payment: no watermark, shop or not, until it ends', async () => {
  // The live site: the shop is off, a given membership still takes the watermark away.
  const { call, signUp } = await start({});
  const boss = await signUp('boss@example.com', 'boss');
  const sam = await signUp('s@example.com', 'sam');
  assert.equal((await call('GET', '/api/admin/memberships', sam.token)).status, 403);
  assert.equal((await call('POST', '/api/admin/memberships', sam.token, { name: 'sam', days: 0 })).status, 403);
  assert.equal((await call('POST', '/api/admin/memberships', boss.token, { name: 'sam', days: 7 })).status, 400);
  assert.equal((await call('POST', '/api/admin/memberships', boss.token, { name: 'nobody', days: 30 })).status, 404);
  let list = (await call('POST', '/api/admin/memberships', boss.token, { name: 'sam', days: 30 })).body;
  assert.equal(list.members.length, 1);
  assert.equal(list.members[0].username.startsWith('sam'), true);
  assert.ok(list.members[0].until > Date.now() + 29 * 864e5);
  assert.deepEqual((await call('GET', '/api/shop', sam.token)).body, { shown: false, noWatermark: true, cards: { all: false, manage: false, hidden: [], added: [] } });
  // No end.
  list = (await call('POST', '/api/admin/memberships', boss.token, { name: 'sam', days: 0 })).body;
  assert.equal(list.members[0].until, null);
  // Ended: the watermark is back.
  list = (await call('DELETE', `/api/admin/memberships/${list.members[0].id}`, boss.token)).body;
  assert.deepEqual(list.members, []);
  assert.deepEqual((await call('GET', '/api/shop', sam.token)).body, { shown: false, noWatermark: false, cards: { all: false, manage: false, hidden: [], added: [] } });
});

test('a member sees the watermark perk, and a test membership takes it away', async () => {
  const { call, signUp } = await start({ enabled: true, testMode: true });
  const boss = await signUp('boss@example.com', 'boss');
  let shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.noWatermark, false);
  assert.ok(shop.membership.perks.some(p => p.includes('Powered by Destinova')));
  shop = (await call('POST', '/api/shop/test-buy', boss.token, { kind: 'membership' })).body;
  assert.equal(shop.noWatermark, true);
  shop = (await call('POST', '/api/shop/test-end-membership', boss.token)).body;
  assert.equal(shop.noWatermark, false);
});

test('Stripe requires matching credentials and never accepts live keys on test', () => {
  const env = { STRIPE_SECRET_KEY: 'sk_live_fake', STRIPE_WEBHOOK_SECRET: 'whsec_fake' };
  assert.equal(stripeConfig(env).test, false);
  assert.equal(stripeConfig({ ...env, ACCOUNTS_FROM: 'live', SHOP_TEST: '0' }), null);
  assert.equal(stripeConfig({ ...env, STRIPE_WEBHOOK_SECRET: '' }), null);
  assert.equal(stripeConfig({ ...env, STRIPE_SECRET_KEY: 'sk_test_fake' }), null);
});

test('Stripe Checkout binds paid sessions to the server quote, applies once and honors refunds', async () => {
  let n = 0, session;
  const stripe = { test: true, key: 'fake', secret: 'whsec_fake', origin: 'https://test.destinovacall.com',
    request: async (_, { body }) => {
      session = { id: 'cs_' + ++n, client_reference_id: body.get('client_reference_id'), mode: body.get('mode'),
        amount_total: Number(body.get('line_items[0][price_data][unit_amount]')), currency: 'eur',
        payment_intent: 'pi_' + n, payment_status: 'paid' };
      return Response.json({ ...session, livemode: false, expires_at: Number(body.get('expires_at')), url: 'https://checkout.stripe.com/' + n });
    } };
  const { call, signUp, base } = await start({ enabled: true, stripe });
  const { token } = await signUp('boss@example.com', 'boss');
  const switchStripe = state => call('PUT', '/api/admin/features/stripe-checkout', token, { state });
  const other = await signUp('other@example.com', 'other');
  const buy = (body, t = token) => call('POST', '/api/shop/checkout', t, body);
  const shop = async () => (await call('GET', '/api/shop', token)).body;
  const send = async (object, type = 'checkout.session.completed', key = stripe.secret, age = 0) => {
    const body = JSON.stringify({ type, livemode: false, data: { object } }, null, 2);
    const t = Math.floor(Date.now() / 1000) - age;
    const sig = createHmac('sha256', key).update(t + '.' + body).digest('hex');
    return (await fetch(base + '/api/shop/stripe', { method: 'POST', body,
      headers: { 'content-type': 'application/json', 'stripe-signature': 't=' + t + ',v1=' + sig } })).status;
  };
  const style = { kind: 'style', item: 'holo', price: 99 };
  assert.equal((await shop()).stripe, undefined);
  assert.equal((await buy(style)).status, 403);
  assert.equal(n, 0);
  assert.equal((await switchStripe('testers')).status, 200);
  assert.equal((await shop()).stripe, true);
  assert.equal((await buy(style, other.token)).status, 404);
  assert.equal((await buy({ ...style, price: 1 })).status, 409);
  assert.equal((await buy(style)).status, 200);
  assert.equal((await buy(style)).body.url, 'https://checkout.stripe.com/1');
  await switchStripe('off');
  assert.equal((await buy(style)).status, 403);
  assert.equal(await send(session, undefined, 'wrong'), 400);
  assert.equal(await send(session, undefined, undefined, 600), 400);
  assert.equal(await send({ ...session, amount_total: 1 }), 400);
  assert.equal(await send({ ...session, payment_status: 'unpaid' }), 200);
  const owned = async () => (await shop()).styles.find(s => s.id === 'holo').state === 'owned';
  assert.equal(await owned(), false);
  assert.equal(await send(session), 200);
  assert.equal(await owned(), true); // A payment already in flight still counts.
  await switchStripe('testers');
  assert.equal((await buy(style)).status, 409);
  assert.equal(await send({ ...session, refunded: true }, 'charge.refunded'), 200);
  await send(session);
  assert.equal(await owned(), false);
  const b = (await shop()).bundles.find(b => b.id === 'casino');
  const bundle = { kind: 'bundle', item: b.id, price: b.price, styles: b.styles };
  assert.equal((await buy({ ...bundle, styles: [] })).status, 409);
  assert.equal((await buy(bundle)).status, 200);
  assert.equal(await send(session), 200);
  assert.equal((await shop()).bundles.find(entry => entry.id === b.id).owned, true);
  assert.equal((await buy({ kind: 'membership', price: 399 })).status, 200);
  assert.equal(await send(session), 200);
  const until = (await shop()).memberUntil;
  assert.ok(until > Date.now() + 29 * 864e5);
  assert.equal(await send(session), 200);
  assert.equal((await shop()).memberUntil, until);
  const supporter = { kind: 'supporter', price: 2999 };
  assert.equal((await buy({ ...supporter, price: 1 })).status, 409);
  assert.equal((await buy(supporter)).status, 200);
  assert.equal(await send(session), 200);
  const expiry = (await shop()).supporterUntil;
  assert.ok(expiry > Date.now() + 29 * 864e5);
  assert.equal(await send(session), 200);
  assert.equal((await shop()).supporterUntil, expiry);
  assert.equal((await buy(supporter)).status, 409);
  assert.equal((await buy(style)).status, 409);
  const report = (await call('GET', '/api/admin/earnings', token)).body;
  assert.equal(report.supporters, 1);
  assert.equal(report.byKind.find(k => k.key === 'supporter').gross, 2999);
  assert.equal(await send({ ...session, refunded: true }, 'charge.refunded'), 200);
  await send(session);
  assert.equal((await shop()).supporterUntil, null);
  assert.equal((await shop()).memberUntil, until);
});

test('Play checks account, product, payment and test status before acknowledging and restoring', async () => {
  const calls = [];
  let data;
  const play = {
    get: async () => data,
    acknowledge: async (...args) => calls.push(args),
  };
  const { call, signUp } = await start({ enabled: true, everyone: true, play });
  const a = await signUp('buyer@example.com', 'buyer');
  const b = await signUp('second@example.com', 'second');
  const read = async () => (await call('GET', '/api/shop', a.token)).body;
  const submit = (subscription = false, token = a.token) =>
    call('POST', '/api/shop/play', token, { subscription, token: subscription ? 'subscription' : 'product' });
  const account = (await read()).playAccount;
  assert.match(account, /^[a-f0-9]{64}$/);
  data = { obfuscatedExternalAccountId: account, productLineItem: [{ productId: 'style_holo' }],
    purchaseStateContext: { purchaseState: 'PENDING' }, acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING' };
  assert.equal((await submit()).status, 409);
  data.purchaseStateContext.purchaseState = 'PURCHASED';
  assert.equal((await submit(false, b.token)).status, 403);
  data.testPurchaseContext = {};
  assert.equal((await submit()).status, 403);
  delete data.testPurchaseContext;
  assert.equal(calls.length, 0);
  assert.equal((await submit()).status, 200);
  assert.deepEqual(calls, [['product', false, 'style_holo']]);
  data.acknowledgementState = 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED';
  assert.equal((await submit()).status, 200);
  assert.equal(calls.length, 1);
  const own = async () => (await read()).styles.find(s => s.id === 'holo').state;
  assert.equal(await own(), 'owned');
  data.purchaseStateContext.purchaseState = 'CANCELLED';
  await submit();
  assert.equal(await own(), 'for-sale');
  const until = Date.now() + 30 * 864e5;
  data = { externalAccountIdentifiers: { obfuscatedExternalAccountId: account },
    subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING',
    lineItems: [{ productId: 'member_monthly', expiryTime: new Date(until).toISOString() }] };
  assert.equal((await submit(true)).body.memberUntil, until);
  assert.deepEqual(calls.at(-1), ['subscription', true, 'member_monthly']);
  data.subscriptionState = 'SUBSCRIPTION_STATE_CANCELED';
  assert.equal((await submit(true)).body.memberUntil, until);
  data.subscriptionState = 'SUBSCRIPTION_STATE_ON_HOLD';
  await submit(true);
  assert.equal((await read()).memberUntil, null);
  data.lineItems[0].productId = 'supporter_monthly';
  data.subscriptionState = 'SUBSCRIPTION_STATE_ACTIVE';
  assert.equal((await submit(true, b.token)).status, 403);
  assert.equal((await submit(true)).body.supporterUntil, until);
  assert.deepEqual(calls.at(-1), ['subscription', true, 'supporter_monthly']);
  data.lineItems[0].expiryTime = new Date(until + 30 * 864e5).toISOString();
  assert.equal((await submit(true)).body.supporterUntil, until + 30 * 864e5);
  data.subscriptionState = 'SUBSCRIPTION_STATE_EXPIRED';
  await submit(true);
  assert.equal((await read()).supporterUntil, null);
});

test('PayPal uses only matching modes, verifies approval, captures once and handles refunds', async () => {
  const env = { PAYPAL_MODE: 'sandbox', PAYPAL_CLIENT_ID: 'client', PAYPAL_CLIENT_SECRET: 'secret', PAYPAL_WEBHOOK_ID: 'hook' };
  assert.equal(paypalConfig(env), null);
  const config = paypalConfig({ ...env, ACCOUNTS_FROM: 'live' });
  assert.equal(config.test, true);
  let order, captures = 0, refunded = false;
  const paypal = { ...config, request: async (url, opts) => {
    assert.ok(url.startsWith('https://api-m.sandbox.paypal.com/'));
    if (url.endsWith('/oauth2/token')) return Response.json({ access_token: 'test', expires_in: 3600 });
    const data = opts.body && JSON.parse(opts.body);
    if (url.endsWith('verify-webhook-signature')) return Response.json({
      verification_status: data.transmission_sig === 'ok' && data.webhook_id === 'hook' ? 'SUCCESS' : 'FAILURE',
    });
    if (url.endsWith('/orders')) {
      order = { id: 'ORDER1', status: 'APPROVED', purchase_units: data.purchase_units,
        links: [{ rel: 'payer-action', href: 'https://www.sandbox.paypal.com/checkoutnow?token=ORDER1' }] };
      return Response.json(order);
    }
    if (url.endsWith('/orders/ORDER1')) return Response.json(order);
    if (url.endsWith('/orders/ORDER1/capture')) {
      captures++;
      order.status = 'COMPLETED';
      const unit = order.purchase_units[0];
      unit.payments = { captures: [{ status: 'PENDING', id: 'CAP1', amount: unit.amount }] };
      return Response.json(order);
    }
    if (url.endsWith('/captures/CAP1')) return Response.json({ id: 'CAP1', status: refunded ? 'REFUNDED' : 'PARTIALLY_REFUNDED' });
    throw Error('Unexpected request');
  } };
  const { base, call, signUp } = await start({ enabled: true, paypal, stripe: { test: true } });
  const { token } = await signUp('boss@example.com', 'boss');
  const buy = price => call('POST', '/api/shop/paypal/checkout', token, { kind: 'style', item: 'holo', price });
  const read = async () => (await call('GET', '/api/shop', token)).body;
  const owned = async () => (await read()).styles.find(s => s.id === 'holo').state === 'owned';
  const event = async (type, resource, signature = 'ok') => (await fetch(base + '/api/shop/paypal/webhook', {
    method: 'POST', headers: { 'content-type': 'application/json', 'paypal-transmission-sig': signature,
      'paypal-transmission-id': 'id', 'paypal-transmission-time': 'time', 'paypal-cert-url': 'url', 'paypal-auth-algo': 'algo' },
    body: JSON.stringify({ event_type: type, resource }),
  })).status;
  assert.equal((await read()).stripe, undefined);
  assert.equal((await read()).paypalTest, true);
  assert.equal((await buy(1)).status, 409);
  assert.match((await buy(99)).body.url, /^https:\/\/www\.sandbox\.paypal\.com\//);
  assert.equal(order.purchase_units[0].amount.value, '0.99');
  await fetch(base + '/api/shop/paypal/return?token=ORDER1');
  assert.equal(await owned(), false);
  const approve = sig => event('CHECKOUT.ORDER.APPROVED', { id: order.id }, sig);
  assert.equal(await approve('bad'), 400);
  order.purchase_units[0].amount.currency_code = 'USD';
  assert.equal(await approve(), 400);
  assert.equal(captures, 0);
  order.purchase_units[0].amount.currency_code = 'EUR';
  assert.equal(await approve(), 200);
  assert.equal(await approve(), 200);
  assert.equal(captures, 1);
  assert.equal(await owned(), false);
  order.purchase_units[0].payments.captures[0].status = 'COMPLETED';
  const complete = () => event('PAYMENT.CAPTURE.COMPLETED', { id: 'CAP1',
    supplementary_data: { related_ids: { order_id: order.id } } });
  assert.equal(await complete(), 200);
  assert.equal(await complete(), 200);
  assert.equal(await owned(), true);
  const refund = () => event('PAYMENT.CAPTURE.REFUNDED', { links: [{ rel: 'up', href: 'https://api-m.sandbox.paypal.com/v2/payments/captures/CAP1' }] });
  await refund();
  assert.equal(await owned(), true);
  refunded = true;
  await refund();
  await approve();
  assert.equal(await owned(), false);
});

test('a payment PayPal reverses takes the item back, whichever way the notice names it', async () => {
  const paypal = { ...paypalConfig({ PAYPAL_MODE: 'sandbox', PAYPAL_CLIENT_ID: 'client', PAYPAL_CLIENT_SECRET: 'secret',
    PAYPAL_WEBHOOK_ID: 'hook', ACCOUNTS_FROM: 'live' }), request: async url => Response.json(
    url.endsWith('/oauth2/token') ? { access_token: 'test', expires_in: 3600 } : { verification_status: 'SUCCESS' }) };
  const db = openDatabase(':memory:');
  const { base, signUp } = await start({ enabled: true, paypal }, db);
  const { user } = await signUp('boss@example.com', 'boss');
  const add = db.prepare("INSERT INTO shop_items (user_id, kind, item, source, created_at, ref) VALUES (?, 'style', 'holo', 'paypal', 1, ?)");
  const kept = () => db.prepare('SELECT ref FROM shop_items ORDER BY ref').all().map(r => r.ref);
  for (const ref of ['CAP1', 'CAP2', 'CAP3']) add.run(user.id, ref);
  const reversed = async resource => (await fetch(base + '/api/shop/paypal/webhook', {
    method: 'POST', headers: { 'content-type': 'application/json', 'paypal-transmission-sig': 'ok', 'paypal-transmission-id': 'id',
      'paypal-transmission-time': 'time', 'paypal-cert-url': 'url', 'paypal-auth-algo': 'algo' },
    body: JSON.stringify({ event_type: 'PAYMENT.CAPTURE.REVERSED', resource }),
  })).status;
  const link = path => [{ rel: 'up', href: 'https://api-m.sandbox.paypal.com/v2/' + path }];
  // A refund of the capture (what PayPal documents), then the capture itself, which links up to its order.
  assert.equal(await reversed({ id: 'REFUND1', links: link('payments/captures/CAP1') }), 200);
  assert.deepEqual(kept(), ['CAP2', 'CAP3']);
  assert.equal(await reversed({ id: 'CAP2', links: link('checkout/orders/ORDER2') }), 200);
  assert.deepEqual(kept(), ['CAP3']);
});

test('Stripe live charge restriction gives a safe message and does not block the next checkout', async () => {
  let restricted = true;
  const stripe = { test: false, key: 'fake', secret: 'fake', origin: 'https://destinovacall.com',
    request: async () => restricted
      ? Response.json({ error: { message: 'Your account cannot currently make live charges.', request_log_url: 'private' } }, { status: 400 })
      : Response.json({ id: 'cs_example', livemode: true, expires_at: 2000000000, url: 'https://checkout.stripe.com/example' }) };
  const { call, signUp } = await start({ enabled: true, stripe });
  const { token } = await signUp('boss@example.com', 'boss');
  await call('PUT', '/api/admin/features/stripe-checkout', token, { state: 'testers' });
  const checkout = () => call('POST', '/api/shop/checkout', token, { kind: 'style', item: 'holo', price: 99 });
  assert.deepEqual(await checkout(), { status: 503,
    body: { error: 'Card payments are currently unavailable. You have not been charged.' } });
  restricted = false;
  assert.equal((await checkout()).status, 200);
});
