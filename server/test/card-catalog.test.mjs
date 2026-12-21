// The card catalog (card-catalog.mjs): seeded from what the shop had, edited only by the owner in the app (statuses,
// prices, shop windows, bundles); hidden styles are only for the owner; what someone got stays theirs.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { FREE_STYLES, PAID_STYLES, BUNDLES, SEASONS, PRICES, appleProductId } from '../shop.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

let clock = Date.parse('2026-12-20T12:00:00Z');
const now = () => clock;

async function start(shop = { enabled: true, testMode: true }, db = openDatabase(':memory:')) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, mail: { ready: false, trustTestOwners: true },
    adminEmails: ['boss@example.com'], testersBefore: 0, shop: { now, ...shop } }).listen(0);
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

const registry = {
  styles: [
    { id: 'midnight', batch: null }, { id: 'eclipse', batch: null }, { id: 'holo', batch: null },
    { id: 'storm', batch: null, decor: 'lightning' },
    { id: 'nova', batch: 'Space', decor: 'planets' }, { id: 'comet', batch: 'Space', decor: 'meteors' },
    { id: 'gpt1-thorn-oath', batch: 'gpt-1', decor: 'gpt1ThornOath' },
  ],
  effects: ['snow', 'lights', 'lightning', 'smoke', 'inksmoke', 'fire', 'water', 'dice', 'slots', 'cards', 'roulette',
    'bullets', 'pixels', 'meteors'],
};

test('seeded from what the shop had: the same styles, prices, seasons and bundles', async () => {
  const { call, signUp } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  const shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.deepEqual(shop.prices, PRICES);
  assert.deepEqual(shop.styles.filter(s => s.state === 'free').map(s => s.id), FREE_STYLES.filter(id => id !== 'custom'));
  const paid = shop.styles.filter(s => s.price != null);
  assert.deepEqual(paid.map(s => s.id), Object.keys(PAID_STYLES));
  for (const s of paid) {
    assert.equal(s.price, PRICES.style);
    assert.equal(s.apple, appleProductId('style', s.id));
    assert.equal(s.state, 'for-sale');
  }
  const seasonal = shop.styles.filter(s => s.seasonName);
  assert.deepEqual(seasonal.map(s => s.id), Object.keys(SEASONS[0].styles));
  for (const s of seasonal) assert.deepEqual([s.season, s.seasonName, s.until, s.state], ['winter-2026', 'Winter', SEASONS[0].until, 'claimable']);
  assert.deepEqual(shop.bundles.map(b => [b.id, b.name, b.styles, b.price, b.apple]),
    BUNDLES.map(b => [b.id, b.name, b.styles, PRICES.bundle, `bundle_${b.id}`]));
  assert.deepEqual(shop.cards, { all: true, manage: true, hidden: [], added: [] });

  const admin = (await call('GET', '/api/admin/cards', boss.token)).body;
  assert.equal(admin.styles.length, FREE_STYLES.length + Object.keys(PAID_STYLES).length + Object.keys(SEASONS[0].styles).length);
  assert.deepEqual(admin.styles.find(s => s.id === 'storm'),
    { id: 'storm', status: 'paid', price: 99, from: null, until: null, seasonName: null, batch: null, decor: 'lightning',
      bundles: ['elements'], owners: 0, apple: 'style_storm', forSale: true, claimable: false });
});

test('a restart keeps the owner\'s edits (seeded only once)', async () => {
  const db = openDatabase(':memory:');
  const first = await start(undefined, db);
  const boss = await first.signUp('boss@example.com', 'boss');
  assert.equal((await first.call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'free' })).status, 200);
  const second = await start(undefined, db);
  const login = (await second.call('POST', '/api/login', null, { login: 'boss@example.com', password: 'hunter2hunter2' })).body;
  const cards = (await second.call('GET', '/api/admin/cards', login.token)).body;
  assert.equal(cards.styles.find(s => s.id === 'holo').status, 'free');
});

test('only the owner changes the catalog; admins only look; users and the app review accounts neither', async () => {
  const { call, signUp, db } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  const ada = await signUp('ada@example.com', 'ada');
  const sam = await signUp('sam@example.com', 'sam');
  const rev = await signUp('rev@example.com', 'rev');
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: ada.user.username })).status, 200);
  // A review account made an admin is still a review account.
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: rev.user.username })).status, 200);
  db.prepare("UPDATE users SET email = 'applereview@review.invalid' WHERE id = ?").run(rev.user.id);
  const look = await call('GET', '/api/admin/cards', ada.token);
  assert.equal(look.status, 200);
  assert.equal(look.body.canManage, false);
  assert.equal((await call('GET', '/api/admin/cards', boss.token)).body.canManage, true);
  for (const who of [sam, rev]) assert.equal((await call('GET', '/api/admin/cards', who.token)).status, 403);
  for (const who of [ada, sam, rev]) {
    assert.equal((await call('PUT', '/api/admin/cards/registry', who.token, registry)).status, 403);
    assert.equal((await call('PUT', '/api/admin/cards/styles/holo', who.token, { status: 'free' })).status, 403);
    assert.equal((await call('POST', '/api/admin/cards/bundles', who.token, { name: 'X', styles: ['holo'] })).status, 403);
    assert.equal((await call('PUT', '/api/admin/cards/bundles/glow', who.token, { price: 1 })).status, 403);
    assert.equal((await call('DELETE', '/api/admin/cards/bundles/glow', who.token)).status, 403);
  }
  assert.equal((await call('GET', '/api/admin/cards', boss.token)).status, 200);
  // Bad input.
  assert.equal((await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'gone' })).status, 400);
  assert.equal((await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'paid', price: -5 })).status, 400);
  assert.equal((await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'seasonal' })).status, 400);
  assert.equal((await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'paid', from: 20, until: 10 })).status, 400);
  assert.equal((await call('PUT', '/api/admin/cards/styles/nothing', boss.token, { status: 'free' })).status, 404);
  assert.equal((await call('POST', '/api/admin/cards/bundles', boss.token, { name: 'X', styles: ['midnight'] })).status, 400);
  assert.equal((await call('PUT', '/api/admin/cards/registry', boss.token, { styles: [{ id: 'Bad Id' }] })).status, 400);
});

test('hidden styles: only the owner and admins see and use them, the server holds everyone else to it', async () => {
  const { call, signUp, db } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  const adam = await signUp('adam@example.com', 'adam');
  const ada = await signUp('ada@example.com', 'ada');
  const tess = await signUp('tess@example.com', 'tess');
  const rev = await signUp('rev@example.com', 'rev');
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: adam.user.username })).status, 200);
  // A review account, even made an admin, never sees hidden cards.
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: rev.user.username })).status, 200);
  db.prepare("UPDATE users SET email = 'applereview@review.invalid' WHERE id = ?").run(rev.user.id);

  // The owner's app sends its styles: a new batch comes in hidden; one already out that the catalog didn't know is free.
  const cards = (await call('PUT', '/api/admin/cards/registry', boss.token, registry)).body;
  assert.equal(cards.styles.find(s => s.id === 'nova').status, 'hidden');
  assert.equal(cards.styles.find(s => s.id === 'nova').batch, 'Space');
  assert.equal(cards.styles.find(s => s.id === 'eclipse').status, 'free');
  assert.equal(cards.styles.find(s => s.id === 'holo').status, 'paid');

  for (const who of [ada, tess, rev]) {
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'nova' })).status, 403);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'gpt1-thorn-oath' })).status, 403);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'mix_midnight_nova_none' })).status, 403);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'mix_midnight_none_planets' })).status, 403);
    // An effect the menu lists for everyone stays usable, even though a hidden style has it.
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'mix_midnight_none_meteors' })).status, 200);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'eclipse' })).status, 200);
    assert.deepEqual((await call('GET', '/api/shop', who.token)).body.cards, { all: false, manage: false, hidden: [], added: [] });
  }
  // The owner and admins can use it (admins can't change the catalog), and others see their card as plain.
  assert.equal((await call('PUT', '/api/me/card-style', boss.token, { style: 'nova' })).status, 200);
  assert.deepEqual((await call('GET', '/api/shop', boss.token)).body.cards, { all: true, manage: true, hidden: [], added: [] });
  assert.equal((await call('PUT', '/api/me/card-style', adam.token, { style: 'mix_midnight_nova_planets' })).status, 200);
  assert.deepEqual((await call('GET', '/api/shop', adam.token)).body.cards, { all: true, manage: false, hidden: [], added: [] });
  assert.equal((await call('PUT', '/api/admin/cards/styles/nova', adam.token, { status: 'free' })).status, 403);
  assert.equal((await call('POST', '/api/admin/cards/bundles', adam.token, { name: 'X', styles: ['nova'] })).status, 403);
  assert.equal((await call('GET', `/api/users/${adam.user.id}`, adam.token)).body.user.cardStyle, 'mix_midnight_nova_planets');
  await call('POST', '/api/friends', tess.token, { username: boss.user.username });
  assert.equal((await call('GET', `/api/users/${boss.user.id}`, tess.token)).body.user.cardStyle, undefined);
  assert.equal((await call('GET', `/api/users/${boss.user.id}`, boss.token)).body.user.cardStyle, 'nova');

  // Made free: everyone gets it, the apps list it.
  await call('PUT', '/api/admin/cards/styles/nova', boss.token, { status: 'free' });
  assert.deepEqual((await call('GET', '/api/shop', tess.token)).body.cards, { all: false, manage: false, hidden: [], added: ['nova'] });
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'nova' })).status, 200);
  assert.equal((await call('GET', `/api/users/${boss.user.id}`, tess.token)).body.user.cardStyle, 'nova');

  // A style that's out hidden again: the apps are told; whoever already has it keeps it.
  await call('PUT', '/api/admin/cards/styles/nova', boss.token, { status: 'hidden' });
  await call('PUT', '/api/admin/cards/styles/midnight', boss.token, { status: 'hidden' });
  // Launched for everyone, so ada sees the shop.
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 200);
  assert.deepEqual((await call('GET', '/api/shop', ada.token)).body.cards, { all: false, manage: false, hidden: ['midnight'], added: [] });
  assert.equal((await call('PUT', '/api/me/card-style', ada.token, { style: 'midnight' })).status, 403);
  assert.ok((await call('GET', '/api/shop', ada.token)).body.styles.some(s => s.id === 'midnight' && s.state === 'hidden' && !s.usable));
  assert.equal((await call('POST', '/api/shop/test-buy', ada.token, { kind: 'style', item: 'holo' })).status, 200);
  await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'hidden' });
  assert.equal((await call('PUT', '/api/me/card-style', ada.token, { style: 'holo' })).status, 200);
  assert.equal((await call('POST', '/api/shop/test-buy', ada.token, { kind: 'style', item: 'neon' })).status, 200);
});

test('shop windows: a style is only for sale (or a seasonal card claimable) while its window lasts', async () => {
  clock = Date.parse('2026-12-20T12:00:00Z');
  const { call, signUp } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  await call('PUT', '/api/shop/preview', boss.token, { as: 'expired' });
  const day = 864e5;
  await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'paid', price: 149, from: clock + day, until: clock + 3 * day });
  let shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.deepEqual(shop.styles.find(s => s.id === 'holo'), { id: 'holo', state: 'not-for-sale', usable: false });
  assert.equal((await call('POST', '/api/shop/test-buy', boss.token, { kind: 'style', item: 'holo' })).status, 400);
  clock += 2 * day;
  shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.deepEqual(shop.styles.find(s => s.id === 'holo'),
    { id: 'holo', state: 'for-sale', usable: false, price: 149, apple: 'style_holo', shopUntil: Date.parse('2026-12-20T12:00:00Z') + 3 * day });
  assert.equal((await call('POST', '/api/shop/test-buy', boss.token, { kind: 'style', item: 'holo' })).status, 200);
  clock += 2 * day;
  shop = (await call('GET', '/api/shop', boss.token)).body;
  // Out of the shop, still yours.
  assert.equal(shop.styles.find(s => s.id === 'holo').state, 'owned');
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, true);
  assert.equal((await call('POST', '/api/shop/test-buy', boss.token, { kind: 'style', item: 'neon' })).status, 200);

  // A seasonal card that opens later.
  await call('PUT', '/api/admin/cards/styles/sakura', boss.token, { status: 'seasonal', seasonName: 'Spring', from: clock + day, until: clock + 9 * day });
  assert.equal((await call('POST', '/api/shop/claim', boss.token, { style: 'sakura' })).status, 410);
  clock += 2 * day;
  shop = (await call('POST', '/api/shop/claim', boss.token, { style: 'sakura' })).body;
  assert.deepEqual(shop.styles.find(s => s.id === 'sakura').state, 'claimed');
  assert.equal(shop.styles.find(s => s.id === 'sakura').seasonName, 'Spring');
  clock += 60 * day;
  assert.equal((await call('POST', '/api/shop/claim', boss.token, { style: 'evergreen' })).status, 410);
  assert.equal((await call('PUT', '/api/me/card-style', boss.token, { style: 'sakura' })).status, 200);
  clock = Date.parse('2026-12-20T12:00:00Z');
});

test('bundles: made, changed and removed by the owner; buyers keep what was in it when they bought it', async () => {
  const { call, signUp } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  await call('PUT', '/api/shop/preview', boss.token, { as: 'expired' });
  let cards = (await call('POST', '/api/admin/cards/bundles', boss.token, { name: 'Glow pack', styles: ['neon', 'holo'], price: 149 })).body;
  // Its id comes from its name, never one used before.
  const made = cards.bundles.at(-1);
  assert.equal(made.id, 'glow-pack');
  assert.deepEqual(made.styles, ['neon', 'holo']);
  assert.equal(made.apple, 'bundle_glow_pack');
  let shop = (await call('POST', '/api/shop/test-buy', boss.token, { kind: 'bundle', item: 'glow-pack' })).body;
  assert.ok(shop.bundles.find(b => b.id === 'glow-pack').owned);
  clock += 1000;
  cards = (await call('PUT', '/api/admin/cards/bundles/glow-pack', boss.token, { styles: ['gold', 'ember'], name: 'Gold pack' })).body;
  assert.deepEqual(cards.bundles.find(b => b.id === 'glow-pack').styles, ['gold', 'ember']);
  assert.deepEqual(cards.styles.find(s => s.id === 'gold').bundles, ['glow', 'glow-pack']);
  shop = (await call('GET', '/api/shop', boss.token)).body;
  for (const id of ['neon', 'holo']) assert.equal(shop.styles.find(s => s.id === id).usable, true);
  for (const id of ['gold', 'ember']) assert.equal(shop.styles.find(s => s.id === id).usable, false);
  // Removed: out of the shop, still theirs.
  cards = (await call('DELETE', '/api/admin/cards/bundles/glow', boss.token)).body;
  assert.equal(cards.bundles.find(b => b.id === 'glow').removed, true);
  shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.bundles.some(b => b.id === 'glow'), false);
  assert.equal((await call('POST', '/api/shop/test-buy', boss.token, { kind: 'bundle', item: 'glow' })).status, 400);
  assert.equal((await call('PUT', '/api/me/card-style', boss.token, { style: 'neon' })).status, 200);
  // A bundle in a window.
  await call('PUT', '/api/admin/cards/bundles/casino', boss.token, { until: clock - 1 });
  assert.equal((await call('GET', '/api/shop', boss.token)).body.bundles.some(b => b.id === 'casino'), false);
  // A new bundle with the same name gets another id.
  cards = (await call('POST', '/api/admin/cards/bundles', boss.token, { name: 'Glow pack', styles: ['gold'] })).body;
  assert.equal(cards.bundles.at(-1).id, 'glow-pack-2');
  assert.equal(cards.bundles.at(-1).price, PRICES.bundle);
});

test('what was bought stays owned: a style taken off sale, made seasonal or hidden', async () => {
  const { call, signUp } = await start();
  const boss = await signUp('boss@example.com', 'boss');
  await call('PUT', '/api/shop/preview', boss.token, { as: 'expired' });
  await call('POST', '/api/shop/test-buy', boss.token, { kind: 'style', item: 'gold' });
  await call('POST', '/api/shop/test-buy', boss.token, { kind: 'membership' });
  await call('PUT', '/api/admin/cards/styles/gold', boss.token, { status: 'off' });
  await call('PUT', '/api/admin/cards/styles/neon', boss.token, { status: 'off' });
  let shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.styles.find(s => s.id === 'gold').usable, true);
  // Streamer grants no card styles, even paid ones currently on sale.
  assert.deepEqual(shop.styles.find(s => s.id === 'neon'), { id: 'neon', state: 'not-for-sale', usable: false });
  assert.equal(shop.styles.find(s => s.id === 'holo').usable, false);
  await call('PUT', '/api/admin/cards/styles/gold', boss.token, { status: 'seasonal', until: clock + 864e5 });
  shop = (await call('GET', '/api/shop', boss.token)).body;
  assert.equal(shop.styles.find(s => s.id === 'gold').usable, true);
  assert.equal((await call('PUT', '/api/me/card-style', boss.token, { style: 'gold' })).status, 200);
});
