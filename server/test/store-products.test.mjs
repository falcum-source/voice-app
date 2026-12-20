import { test } from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { appleDrafts, playDrafts, storeProviders, productSync } from '../store-products.mjs';
import { createCatalog } from '../card-catalog.mjs';
import { appleProductId } from '../shop.mjs';

test('live-only catalog writes require separate explicit opt-ins', () => {
  const keys = { APPLE_CATALOG_SYNC: '1', PLAY_CATALOG_SYNC: '1' };
  for (const env of [{}, { ...keys, ACCOUNTS_FROM: 'live' }, { ...keys, SHOP_TEST: '1' }, { ...keys, SHOP: '0' }])
    assert.deepEqual(storeProviders(env), {});
});

test('backfill and new products, scheduled items, restart, independent retries, no reprice', async () => {
  const db = new DatabaseSync(':memory:');
  let at = 100;
  const now = () => at;
  const catalog = createCatalog({ db, now });
  catalog.edit(data => {
    data.styles = { plain: { status: 'free' }, test: { status: 'beta' }, foo: { status: 'hidden' },
      x: { status: 'off' }, ice: { status: 'seasonal' }, old: { status: 'paid', until: at },
      'royal-flush': { status: 'paid', from: at + 100, price: 180 } };
    data.bundles = [{ id: 'expired', until: at }, { id: 'gone', removed: true }];
  });
  const calls = [];
  const opts = { db, now, catalog, productId: appleProductId, providers: {
    Apple: async (item, saved, remember) => {
      calls.push(item);
      if (!saved) { remember('partial'); throw Error('private'); }
      assert.equal(saved, 'partial');
      return 'Draft created';
    },
    Google: async item => { calls.push(item); return 'Already exists'; },
  } };
  const sync = productSync(opts);
  assert.deepEqual(Object.keys(sync.status()), ['style_royal_flush']);
  await Promise.all([sync.tick('Apple'), productSync(opts).tick('Apple'), sync.tick('Google')]);
  assert.equal(calls.length, 2);
  assert.equal(calls[0].cents, 180);
  assert.doesNotMatch(JSON.stringify(sync.status()), /private/);
  const restarted = productSync(opts);
  at += 61000;
  await restarted.tick('Apple');
  assert.deepEqual(restarted.status().style_royal_flush, ['Apple: Draft created', 'Google: Already exists']);
  catalog.edit(data => {
    data.styles['royal-flush'].price = 299;
    data.bundles.push({ id: 'new-pack', name: 'New pack', price: 499, versions: [{ at, styles: ['royal-flush'] }] });
  });
  await restarted.tick('Google');
  await restarted.tick('Google');
  assert.equal(calls.length, 4);
  assert.equal(calls.at(-1).id, 'bundle_new_pack');
  assert.match(restarted.status().style_royal_flush[0], /Catalog changed/);
  db.close();
});

const item = { id: 'bundle_glow', title: 'Glow pack', description: 'Unlock permanently.', cents: 299 };
test('Apple verifies app, creates non-consumable, localizes and selects exact paginated Belgian price', async () => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  let existing = false;
  const posts = [];
  const draft = appleDrafts({ appId: '123', issuer: 'issuer', keyId: 'kid', key: privateKey, request: async (url, opts) => {
    const [head, payload, sig] = opts.headers.authorization.slice(7).split('.');
    assert.ok(verify('sha256', Buffer.from(head + '.' + payload), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url')));
    const { origin, pathname, searchParams } = new URL(url);
    assert.equal(origin, 'https://api.appstoreconnect.apple.com');
    if (opts.method === 'POST') {
      posts.push([pathname, JSON.parse(opts.body)]);
      return Response.json({ data: { id: '99' } });
    }
    if (pathname === '/v1/apps/123') return Response.json({ data: { attributes: { bundleId: 'com.destinovacall.app' } } });
    if (pathname.endsWith('/inAppPurchasesV2')) {
      assert.equal(searchParams.get('filter[productId]'), item.id);
      return Response.json({ data: existing ? [{ id: '99', attributes: { productId: item.id, inAppPurchaseType: 'NON_CONSUMABLE' } }] : [] });
    }
    if (pathname.endsWith('/versions')) return new Response(null, { status: 404 });
    if (pathname.endsWith('/inAppPurchaseLocalizations')) return Response.json({ data: [] });
    if (pathname.endsWith('/iapPriceSchedule')) return new Response(null, { status: 404 });
    if (pathname === '/next') return Response.json({ data: [{ id: 'exact', attributes: { customerPrice: '2.99' } }] });
    assert.equal(searchParams.get('filter[territory]'), 'BEL');
    return Response.json({ data: [{ attributes: { customerPrice: '3.00' } }], links: { next: '/next' } });
  } });
  let remote;
  assert.equal(await draft(item, null, id => { remote = id; }), 'Draft created');
  assert.equal(remote, '99');
  existing = true;
  assert.equal(await draft(item), 'Already exists');
  assert.deepEqual(posts.map(([path]) => path), ['/v2/inAppPurchases', '/v1/inAppPurchaseLocalizations', '/v1/inAppPurchasePriceSchedules']);
  assert.equal(posts[0][1].data.attributes.inAppPurchaseType, 'NON_CONSUMABLE');
  assert.equal(posts[2][1].included[0].relationships.inAppPurchasePricePoint.data.id, 'exact');
});

test('Play only creates after a 404 and leaves the buy option inactive', async () => {
  let status = 403;
  const writes = [];
  const draft = playDrafts(async (url, method, body) => {
    if (method === 'GET') return Response.json({ purchaseOptions: [{ buyOption: {} }] }, { status });
    if (url.endsWith('pricing:convertRegionPrices')) return Response.json({ regionVersion: { version: '123' } });
    writes.push({ url, body, method });
    return Response.json(body);
  });
  await assert.rejects(draft(item), /403/);
  status = 404;
  assert.equal(await draft(item), 'Draft created');
  status = 200;
  assert.equal(await draft(item), 'Already exists');
  assert.equal(writes.length, 1);
  assert.equal(writes[0].method, 'PATCH');
  assert.match(writes[0].url, /onetimeproducts\/bundle_glow\?allowMissing=true.*regionsVersion.version=123/);
  const option = writes[0].body.purchaseOptions[0];
  assert.equal(option.state, undefined);
  assert.deepEqual(option.regionalPricingAndAvailabilityConfigs[0].price, { currencyCode: 'EUR', units: '2', nanos: 990000000 });
});

test('Apple resumes an incomplete pack on the editable version after a localization conflict', async () => {
  const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  let state = 'PREPARE_FOR_SUBMISSION';
  let writes = 0;
  const draft = appleDrafts({ appId: '123', issuer: 'issuer', keyId: 'kid', key: privateKey, request: async (url, opts) => {
    const path = new URL(url).pathname;
    if (path === '/v1/apps/123') return Response.json({ data: { attributes: { bundleId: 'com.destinovacall.app' } } });
    if (path.endsWith('/inAppPurchasesV2')) return Response.json({ data: [{ id: '99', attributes: {
      productId: item.id, inAppPurchaseType: 'NON_CONSUMABLE', state: 'MISSING_METADATA' } }] });
    if (path === '/v2/inAppPurchases/99/versions') return Response.json({ data: [{ id: '21', attributes: { state } }] });
    if (path === '/v1/inAppPurchaseVersions/21/localizations') return Response.json({ data: [] });
    if (path.endsWith('/iapPriceSchedule')) return new Response(null, { status: 404 });
    if (path.endsWith('/pricePoints')) return Response.json({ data: [{ id: 'exact', attributes: { customerPrice: '2.99' } }] });
    assert.equal(opts.method, 'POST');
    if (path === '/v1/inAppPurchasePriceSchedules') return Response.json({ data: {} });
    assert.equal(path, '/v2/inAppPurchaseLocalizations');
    const { attributes, relationships } = JSON.parse(opts.body).data;
    assert.equal(relationships.version.data.id, '21');
    assert.ok(attributes.description.length <= 45 && attributes.description.endsWith('.'));
    assert.equal(attributes.name.length, 30);
    if (++writes === 1) return Response.json({ errors: [{ code: 'ENTITY_ERROR.ATTRIBUTE.INVALID',
      source: { pointer: '/data/attributes/description' }, detail: 'private' }] }, { status: 409 });
    return Response.json({ data: {} });
  } });
  const retry = () => draft({ ...item, title: 'X'.repeat(40),
    description: 'Unlock this collection of profile card styles permanently.' }, '99');
  await assert.rejects(retry(), { message: 'Add translation (HTTP 409) ENTITY_ERROR.ATTRIBUTE.INVALID description' });
  assert.equal(await retry(), 'Draft created');
  state = 'IN_REVIEW';
  assert.equal(await retry(), 'Check in store');
  assert.equal(writes, 2);
});
