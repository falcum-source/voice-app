// Beta testers' thank-you (shop.mjs, the 'beta-claims' feature switch): 10 free cards each, kept for good, on any card
// they can't use yet (unreleased ones too); cards the owner marks 'beta' are theirs only, free. Nobody else sees or gets
// any of it; the app review accounts never do.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { BETA_CLAIMS } from '../shop.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

// Well after the accounts' own 7-day trials (made now, by the real clock).
const clock = Date.parse('2027-06-01T12:00:00Z');

async function start(options = { enabled: true, testMode: true }) {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, mail: { ready: false, trustTestOwners: true },
    adminEmails: ['boss@example.com'], testersBefore: 0, shop: { now: () => clock, ...options } }).listen(0);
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
  // The owner, a tester (testersBefore is 0 here: an admin made them one), someone new, and a review account that is a
  // tester and an admin.
  const boss = await signUp('boss@example.com', 'boss');
  const tess = await signUp('tess@example.com', 'tess');
  const newbie = await signUp('new@example.com', 'newbie');
  const rev = await signUp('rev@example.com', 'rev');
  db.prepare('UPDATE users SET app_tester = 1 WHERE id IN (?, ?)').run(tess.user.id, rev.user.id);
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: rev.user.username })).status, 200);
  db.prepare("UPDATE users SET email = 'applereview@review.invalid' WHERE id = ?").run(rev.user.id);
  // The owner's app sends its styles: a batch that isn't out comes in hidden.
  const batch = Array.from({ length: 12 }, (_, i) => ({ id: `nova-${i}`, batch: 'Space', decor: null }));
  assert.equal((await call('PUT', '/api/admin/cards/registry', boss.token, { styles: [{ id: 'eclipse', batch: null }, ...batch] })).status, 200);
  const shop = async who => (await call('GET', '/api/shop', who.token)).body;
  const claim = (who, style) => call('POST', '/api/cards/beta-claim', who.token, { style });
  const switchTo = state => call('PUT', '/api/admin/features/beta-claims', boss.token, { state });
  return { call, db, boss, tess, newbie, rev, shop, claim, switchTo };
}

test('switch off for them: nothing changes (no claims, nothing unreleased shown)', async () => {
  const { tess, newbie, rev, boss, shop, claim, switchTo, call } = await start();
  // A new switch starts on for the owners and admins (and chosen people) only.
  for (const who of [tess, newbie, rev]) {
    const body = await shop(who);
    assert.equal(body.beta, undefined);
    assert.deepEqual(body.cards, { all: false, manage: false, hidden: [], added: [] });
    assert.equal((await claim(who, 'nova-0')).status, 403);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'nova-0' })).status, 403);
  }
  // The owner gets the claims to try it.
  assert.equal((await shop(boss)).beta.left, BETA_CLAIMS);
  await switchTo('off');
  assert.equal((await shop(boss)).beta, undefined);
  assert.equal((await claim(boss, 'nova-0')).status, 403);
});

test('a tester: 10 free cards, any card they can\'t use yet (unreleased ones too), kept for good', async () => {
  const { tess, newbie, rev, boss, shop, claim, switchTo, call } = await start();
  await switchTo('everyone');
  let body = await shop(tess);
  assert.equal(body.beta.claims, BETA_CLAIMS);
  assert.equal(body.beta.left, BETA_CLAIMS);
  assert.deepEqual(body.beta.claimed, []);
  assert.ok(body.beta.unreleased.includes('nova-0'));
  assert.ok(body.beta.claimable.includes('nova-0'));
  // Before the launch a tester can use every paid card already: nothing to spend a free card on.
  assert.ok(!body.beta.claimable.includes('holo'));
  assert.equal((await claim(tess, 'holo')).status, 409);
  // Free cards and cards nobody knows can't be claimed.
  assert.equal((await claim(tess, 'midnight')).status, 400);
  assert.equal((await claim(tess, 'nothing')).status, 400);

  // Non-testers (even with the switch on for everyone) and the review accounts get nothing, and see nothing unreleased.
  for (const who of [newbie, rev]) {
    const theirs = await shop(who);
    assert.equal(theirs.beta, undefined);
    assert.deepEqual(theirs.cards.added, []);
    assert.equal((await claim(who, 'nova-0')).status, 403);
  }

  // A claim: one free card spent, the card is theirs (in the pickers, usable).
  const claimed = await claim(tess, 'nova-0');
  assert.equal(claimed.status, 200);
  assert.equal(claimed.body.beta.left, BETA_CLAIMS - 1);
  assert.deepEqual(claimed.body.beta.claimed, ['nova-0']);
  assert.ok(!claimed.body.beta.claimable.includes('nova-0'));
  assert.deepEqual(claimed.body.cards.added, ['nova-0']);
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'nova-0' })).status, 200);
  assert.equal((await claim(tess, 'nova-0')).status, 409);
  assert.equal((await shop(tess)).beta.left, BETA_CLAIMS - 1);

  // Others see the card on them (the newbie can't pick it).
  await call('POST', '/api/friends', newbie.token, { username: tess.user.username });
  assert.equal((await call('GET', `/api/users/${tess.user.id}`, newbie.token)).body.user.cardStyle, 'nova-0');
  assert.equal((await call('PUT', '/api/me/card-style', newbie.token, { style: 'nova-0' })).status, 403);

  // Down to none: never below 0.
  for (let i = 1; i < BETA_CLAIMS; i++) assert.equal((await claim(tess, `nova-${i}`)).status, 200);
  body = await shop(tess);
  assert.equal(body.beta.left, 0);
  assert.equal((await claim(tess, `nova-${BETA_CLAIMS}`)).status, 409);
  assert.equal((await shop(tess)).beta.left, 0);

  // The switch off again: what they claimed stays theirs; the claims are gone from view.
  await switchTo('off');
  body = await shop(tess);
  assert.equal(body.beta, undefined);
  assert.ok(body.cards.added.includes('nova-3'));
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'nova-3' })).status, 200);
  // Made paid later: still theirs.
  await call('PUT', '/api/admin/cards/styles/nova-3', boss.token, { status: 'paid' });
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 200);
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'nova-3' })).status, 200);
});

test('after the launch a tester spends a free card on a card added since (which they\'d have to buy)', async () => {
  const { tess, boss, shop, claim, switchTo, call } = await start();
  await switchTo('everyone');
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 200);
  await call('PUT', '/api/admin/cards/styles/eclipse', boss.token, { status: 'paid' });
  let body = await shop(tess);
  assert.equal(body.styles.find(s => s.id === 'eclipse').usable, false);
  assert.ok(body.beta.claimable.includes('eclipse'));
  // What they keep from the launch isn't claimable.
  assert.ok(!body.beta.claimable.includes('holo'));
  body = (await claim(tess, 'eclipse')).body;
  assert.equal(body.styles.find(s => s.id === 'eclipse').state, 'owned');
  assert.equal(body.styles.find(s => s.id === 'eclipse').usable, true);
  assert.equal(body.beta.left, BETA_CLAIMS - 1);
});

test('beta-only cards: set by the owner only, free for testers, never for anyone else, shown on testers\' cards', async () => {
  const { tess, newbie, rev, boss, shop, claim, switchTo, call, db } = await start();
  // Admins look, only the owner sets it.
  const adam = (await call('POST', '/api/signup', null, { email: 'adam@example.com', username: 'adam', password: 'hunter2hunter2', acceptedTerms: true })).body;
  assert.equal((await call('POST', '/api/admin/admins', boss.token, { name: adam.user.username })).status, 200);
  assert.equal((await call('PUT', '/api/admin/cards/styles/holo', adam.token, { status: 'beta' })).status, 403);
  const set = await call('PUT', '/api/admin/cards/styles/holo', boss.token, { status: 'beta' });
  assert.equal(set.status, 200);
  assert.ok(set.body.statuses.includes('beta'));
  assert.equal(set.body.styles.find(s => s.id === 'holo').status, 'beta');
  assert.equal((await call('PUT', '/api/admin/cards/styles/nova-0', boss.token, { status: 'beta' })).status, 200);
  // Not in a bundle, not for sale.
  assert.equal((await call('POST', '/api/admin/cards/bundles', boss.token, { name: 'X', styles: ['holo'] })).status, 400);

  await switchTo('everyone');
  // Nobody uses it before claiming it (testers keep every style, but not this one), and nobody else sees it.
  for (const who of [tess, newbie, rev]) {
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'holo' })).status, 403);
    assert.equal((await call('PUT', '/api/me/card-style', who.token, { style: 'nova-0' })).status, 403);
    assert.deepEqual((await shop(who)).cards.hidden, ['holo']);
  }
  let body = await shop(tess);
  assert.deepEqual(body.beta.betaOnly.sort(), ['holo', 'nova-0']);
  assert.deepEqual(body.beta.owned, []);
  assert.ok(!body.beta.claimable.includes('holo'));
  for (const who of [newbie, rev]) assert.equal((await claim(who, 'holo')).status, 403);

  // Free: no free card spent.
  body = (await claim(tess, 'holo')).body;
  assert.equal(body.beta.left, BETA_CLAIMS);
  assert.deepEqual(body.beta.owned, ['holo']);
  assert.deepEqual(body.cards.hidden, []);
  assert.equal((await claim(tess, 'holo')).status, 409);
  body = (await claim(tess, 'nova-0')).body;
  assert.deepEqual(body.cards.added, ['nova-0']);
  assert.equal(body.beta.left, BETA_CLAIMS);
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'holo' })).status, 200);
  // Others see it on them, but can't get it.
  await call('POST', '/api/friends', newbie.token, { username: tess.user.username });
  assert.equal((await call('GET', `/api/users/${tess.user.id}`, newbie.token)).body.user.cardStyle, 'holo');

  // Launched: still not in the shop for anyone else; the tester's stays theirs, in the shop as owned.
  assert.equal((await call('PUT', '/api/admin/shop-launch', boss.token, { on: true })).status, 200);
  const theirs = await shop(newbie);
  assert.deepEqual(theirs.styles.find(s => s.id === 'holo'), { id: 'holo', state: 'hidden', usable: false });
  assert.equal(theirs.styles.some(s => s.id === 'nova-0'), false);
  assert.equal((await call('POST', '/api/shop/test-buy', newbie.token, { kind: 'style', item: 'holo' })).status, 400);
  // Not kept by testers at the launch (it isn't theirs unless claimed).
  const launch = JSON.parse(db.prepare("SELECT value FROM server_keys WHERE name = 'shop_launch'").get().value);
  assert.ok(!launch.styles.includes('holo'));
  body = await shop(tess);
  assert.deepEqual(body.styles.find(s => s.id === 'holo'), { id: 'holo', state: 'owned', usable: true });
  // The switch off: kept.
  await switchTo('off');
  assert.equal((await call('PUT', '/api/me/card-style', tess.token, { style: 'holo' })).status, 200);
  assert.equal((await call('GET', `/api/users/${tess.user.id}`, newbie.token)).body.user.cardStyle, 'holo');
});

test('owners and admins: claims to try it on anything they don\'t have', async () => {
  const { boss, shop, claim, call } = await start();
  const body = await shop(boss);
  assert.ok(body.beta.claimable.includes('holo'));
  assert.ok(body.beta.claimable.includes('nova-0'));
  const after = (await claim(boss, 'holo')).body;
  assert.equal(after.beta.left, BETA_CLAIMS - 1);
  assert.ok(!after.beta.claimable.includes('holo'));
  // The test site's "Forget my test purchases" gives them back.
  assert.equal((await call('POST', '/api/shop/test-reset', boss.token)).body.beta.left, BETA_CLAIMS);
});
