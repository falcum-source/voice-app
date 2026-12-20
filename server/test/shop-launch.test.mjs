// Launching the shop for everyone (shop.mjs, createShopLaunch): an admin's switch, stored on the server, or
// SHOP_EVERYONE=1. Accounts from before the launch keep the styles they had; new ones get the trial and then buy. The app
// review accounts never see the shop.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createShop, createShopLaunch, PAID_STYLES, SEASONS } from '../shop.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });
const tick = () => new Promise(resolve => setTimeout(resolve, 5));

// [testersBefore]: when Destinova went public. By default it hasn't yet, so every account is a tester until the launch.
async function start(shop, db = openDatabase(':memory:'), testersBefore = Number.MAX_SAFE_INTEGER) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'], shop, testersBefore }).listen(0);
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
  return { call, signUp, db };
}

test('the launch switch: admins only, off by default; accounts from before keep their styles, new ones buy', async () => {
  const { call, signUp, db } = await start({ enabled: true });
  const boss = await signUp('boss@example.com', 'boss');
  const old = await signUp('old@example.com', 'old');
  // Off: nothing changes for anyone.
  let state = (await call('GET', '/api/admin/shop-launch', boss.token)).body;
  assert.equal(state.on, false);
  assert.equal(state.at, null);
  assert.equal(state.env, false);
  assert.equal(state.testers, 2);
  assert.equal(state.styles, Object.keys(PAID_STYLES).length + SEASONS.flatMap(season => Object.keys(season.styles)).length);
  assert.equal((await call('GET', '/api/admin/shop-launch', old.token)).status, 403);
  assert.equal((await call('PUT', '/api/admin/shop-launch', old.token, { on: true })).status, 403);
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: 'yes' })).status, 400);
  const testerWithoutShop = {
    shown: false, noWatermark: false, cards: { all: false, manage: false, hidden: [], added: [] },
    beta: { claims: 5, left: 5, claimed: [], betaOnly: [], owned: [], unreleased: [], claimable: [] },
  };
  assert.deepEqual((await call('GET', '/api/shop', old.token)).body, testerWithoutShop);
  assert.equal((await call('PUT', '/api/me/card-style', old.token, { style: 'holo' })).status, 200);
  const early = await signUp('early@example.com', 'early');
  await tick();

  // Launched.
  const before = Date.now();
  state = (await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).body;
  assert.equal(state.on, true);
  assert.ok(state.at >= before && state.at <= Date.now());
  assert.ok(state.by.startsWith('boss'));
  assert.equal(state.testers, 3);
  // Turning it on again keeps the first launch's time.
  await tick();
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).body.at, state.at);
  const launchedAt = state.at;
  await tick();
  const fresh = await signUp('new@example.com', 'fresh');

  // Accounts from before: testers, every style as before, their card stays.
  for (const who of [old, early]) {
    const shop = (await call('GET', '/api/shop', who.token)).body;
    assert.equal(shop.shown, true);
    assert.equal(shop.status, 'open');
    assert.equal(shop.stream1440, true);
    assert.ok(shop.styles.every(s => s.usable));
  }
  assert.equal((await call('GET', '/api/me', old.token)).body.profile.cardStyle, 'holo');
  assert.equal((await call('PUT', '/api/me/card-style', early.token, { style: 'mix_midnight_neon_none' })).status, 200);

  // A new account: the trial, then the shop.
  let shop = (await call('GET', '/api/shop', fresh.token)).body;
  assert.equal(shop.status, 'trial');
  assert.equal((await call('PUT', '/api/me/card-style', fresh.token, { style: 'holo' })).status, 200);
  // Its trial over (made after the launch, eight days ago on the shop's clock): held to the shop.
  const later = await start({ enabled: true, now: () => Date.now() + 8 * 864e5 }, db);
  shop = (await later.call('GET', '/api/shop', fresh.token)).body;
  assert.equal(shop.status, 'basic');
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  assert.equal((await later.call('GET', '/api/me', fresh.token)).body.profile.cardStyle, undefined);
  assert.equal((await later.call('PUT', '/api/me/card-style', fresh.token, { style: 'neon' })).status, 403);
  // The accounts from before still keep theirs.
  shop = (await later.call('GET', '/api/shop', old.token)).body;
  assert.equal(shop.status, 'open');
  assert.equal((await later.call('GET', '/api/me', old.token)).body.profile.cardStyle, 'holo');
  // The Tester badge follows the same line.
  const badges = (await later.call('GET', '/api/me', fresh.token)).body;
  assert.ok(!JSON.stringify(badges).includes('"tester"'));

  // Turned off again: back to as before for everyone.
  state = (await call('PUT', '/api/admin/shop-launch', boss.token, { on: false })).body;
  assert.equal(state.on, false);
  assert.ok(state.offAt >= launchedAt);
  assert.deepEqual((await call('GET', '/api/shop', fresh.token)).body, testerWithoutShop);
});

test('SHOP_EVERYONE=1 launches it too (recording the launch), and then it can\'t be turned off in the app', async () => {
  const db = openDatabase(':memory:');
  const first = await start({ enabled: true }, db);
  const boss = await first.signUp('boss@example.com', 'boss');
  const old = await first.signUp('old@example.com', 'old');
  await tick();
  const { call, signUp } = await start({ enabled: true, everyone: true }, db);
  const state = (await call('GET', '/api/admin/shop-launch', boss.token)).body;
  assert.equal(state.on, true);
  assert.equal(state.env, true);
  assert.ok(state.at > 0);
  assert.equal(state.by, null);
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: false })).status, 409);
  await tick();
  const fresh = await signUp('new@example.com', 'fresh');
  assert.equal((await call('GET', '/api/shop', old.token)).body.status, 'open');
  assert.equal((await call('GET', '/api/shop', fresh.token)).body.status, 'trial');
});

test('Destinova went public before the shop opened: whoever joined in between is no tester, and their week starts at the launch', async () => {
  const db = openDatabase(':memory:');
  const first = await start({ enabled: true }, db);
  const boss = await first.signUp('boss@example.com', 'boss');
  const old = await first.signUp('old@example.com', 'old');
  await tick();
  const wentPublic = Date.now();
  await tick();
  // Joined after Destinova went public, ten days before the shop opens (on the shop's clock).
  const between = await first.signUp('between@example.com', 'between');
  const day = 864e5;
  const atLaunch = await start({ enabled: true, now: () => Date.now() + 10 * day }, db, wentPublic);
  // Before the launch nobody is held to anything, but only the accounts from before going public are testers.
  assert.equal((await atLaunch.call('PUT', '/api/me/card-style', between.token, { style: 'holo' })).status, 200);
  assert.deepEqual((await atLaunch.call('GET', '/api/me', between.token)).body.badges.available, []);
  assert.deepEqual((await atLaunch.call('GET', '/api/me', old.token)).body.badges.available, ['tester']);
  const state = (await atLaunch.call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).body;
  assert.equal(state.on, true);
  assert.equal(state.testers, 2);
  // Their account is older than 7 days, but the week counts from the launch.
  let shop = (await atLaunch.call('GET', '/api/shop', between.token)).body;
  assert.equal(shop.status, 'trial');
  assert.equal(shop.tester, false);
  assert.equal(shop.trialUntil, state.at + 7 * day);
  assert.equal((await atLaunch.call('GET', '/api/shop', old.token)).body.status, 'open');
  // Eight days after the launch: held to the shop; the tester keeps everything.
  const later = await start({ enabled: true, now: () => Date.now() + 18 * day }, db, wentPublic);
  shop = (await later.call('GET', '/api/shop', between.token)).body;
  assert.equal(shop.status, 'basic');
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  shop = (await later.call('GET', '/api/shop', old.token)).body;
  assert.equal(shop.status, 'open');
  assert.ok(shop.styles.every(s => s.usable));
});

test('the switch can\'t launch a shop that is turned off on the server', async () => {
  const { call, signUp } = await start({});
  const boss = await signUp('boss@example.com', 'boss');
  assert.equal((await call('GET', '/api/admin/shop-launch', boss.token)).body.enabled, false);
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 409);
});

test('testers keep the styles the shop had at the launch; styles added later are for sale to them too', () => {
  const db = openDatabase(':memory:');
  const options = { db, now: Date.now, fail: (status, message) => { throw new Error(message); },
    isAdmin: () => false, isTester: user => user.created_at === 0, enabled: true,
    isReviewer: user => /@review\.invalid$/.test(user.email) };
  const launch = createShopLaunch({ db, now: Date.now });
  const shop = createShop({ ...options, launch });
  const tester = { id: 't', email: 't@example.com', created_at: 0 };
  // Before the launch: not shown, every style.
  assert.equal(shop.shown(tester), false);
  assert.equal(shop.cardStyleAllowed(tester, 'pixel'), true);
  // Launched when the shop didn't have 'pixel' yet (it came later).
  db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('shop_launch', ?)")
    .run(JSON.stringify({ on: true, at: 1, by: null, styles: [...Object.keys(PAID_STYLES).filter(id => id !== 'pixel'),
      ...SEASONS.flatMap(season => Object.keys(season.styles))] }));
  assert.equal(shop.shown(tester), true);
  assert.equal(shop.cardStyleAllowed(tester, 'holo'), true);
  assert.equal(shop.cardStyleAllowed(tester, 'pixel'), false);
  const shape = shop.shape(tester);
  assert.equal(shape.status, 'open');
  assert.equal(shape.styles.find(s => s.id === 'pixel').usable, false);
  assert.equal(shape.styles.find(s => s.id === 'pixel').state, 'for-sale');
  // Winter cards existed at the launch: kept, claimed or not.
  assert.equal(shop.cardStyleAllowed(tester, 'frost'), true);
});

test('the app review accounts never see the shop, launched or not, unless review is on', () => {
  const db = openDatabase(':memory:');
  const options = { db, now: Date.now, fail: (status, message) => { throw new Error(message); },
    isAdmin: () => false, isTester: () => false, enabled: true,
    isReviewer: user => /@review\.invalid$/.test(user.email) };
  const reviewer = { id: 'r', email: 'applereview@review.invalid', created_at: Date.now() };
  const someone = { id: 's', email: 'someone@example.com', created_at: Date.now() };
  // Launched with SHOP_EVERYONE=1.
  const env = createShop({ ...options, everyone: true });
  assert.equal(env.shown(someone), true);
  assert.equal(env.shown(reviewer), false);
  assert.equal(env.standing(reviewer), null);
  assert.equal(env.cardStyleAllowed(reviewer, 'holo'), true);
  assert.equal(env.mayStream1440(reviewer), true);
  // Launched with the switch.
  const db2 = openDatabase(':memory:');
  const launch = createShopLaunch({ db: db2, now: Date.now });
  const shop = createShop({ ...options, db: db2, launch });
  launch.set(true, null);
  assert.equal(launch.on(), true);
  assert.equal(shop.shown(someone), true);
  assert.equal(shop.shown(reviewer), false);
  assert.equal(shop.cardStyleAllowed(reviewer, 'holo'), true);
});

test('over HTTP: a review account gets the normal app without the shop after the launch', async () => {
  const db = openDatabase(':memory:');
  const { call, signUp } = await start({ enabled: true }, db);
  const boss = await signUp('boss@example.com', 'boss');
  const r = await signUp('reviewer@example.com', 'reviewer');
  await tick();
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 200);
  // Made after the launch, with a review account's address.
  db.prepare("UPDATE users SET email = 'applereview@review.invalid', created_at = ? WHERE id = ?").run(Date.now() + 1, r.user.id);
  assert.deepEqual((await call('GET', '/api/shop', r.token)).body, { shown: false, noWatermark: false, cards: { all: false, manage: false, hidden: [], added: [] } });
  assert.equal((await call('PUT', '/api/me/card-style', r.token, { style: 'holo' })).status, 200);
  assert.equal((await call('POST', '/api/shop/claim', r.token, { style: 'frost' })).status, 404);
});

test('after the launch, the owners and admins use every style and 1440p, bought or not', () => {
  const db = openDatabase(':memory:');
  const admin = { id: 'a', email: 'a@example.com', created_at: Date.now() - 30 * 864e5 };
  const options = { db, now: Date.now, fail: (status, message) => { throw new Error(message); },
    isAdmin: user => user.id === 'a', isTester: () => false, enabled: true,
    isReviewer: user => /@review\.invalid$/.test(user.email) };
  const launch = createShopLaunch({ db, now: Date.now });
  const shop = createShop({ ...options, launch });
  db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('shop_launch', ?)")
    .run(JSON.stringify({ on: true, at: 1, by: null, styles: [] }));
  assert.equal(shop.cardStyleAllowed(admin, 'pixel'), true);
  assert.equal(shop.mayStream1440(admin), true);
  // Someone else past their trial still buys it.
  const other = { id: 'o', email: 'o@example.com', created_at: 0 };
  assert.equal(shop.cardStyleAllowed(other, 'pixel'), false);
});
