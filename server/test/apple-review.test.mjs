import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { generateKeyPairSync } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { appleDrafts, productSync } from '../store-products.mjs';
import { createCatalog } from '../card-catalog.mjs';
import { appleProductId } from '../shop.mjs';

const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2jygAAAAASUVORK5CYII=', 'base64');
const item = { id: 'bundle_glow', title: 'Glow pack', styles: ['neon', 'royal-flush'] };
const country = (id, available = true) => ({ attributes: { available }, relationships: { territory: { data: { id } } } });

async function setup(t) {
  const dir = await mkdtemp(join(tmpdir(), 'apple-review-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const db = new DatabaseSync(':memory:');
  t.after(() => db.close());
  let time = 0;
  const now = () => time;
  const catalog = createCatalog({ db, now });
  catalog.edit(data => {
    data.styles = {};
    data.bundles = [{ id: 'glow', name: item.title, price: 299, versions: [{ at: 0, styles: item.styles }] }];
  });
  const a = { productId: item.id, inAppPurchaseType: 'NON_CONSUMABLE', state: 'MISSING_METADATA' };
  const ctx = { dir, db, catalog, now, advance: ms => { time += ms; }, a, writes: [], parts: [], requests: 0 };
  const json = data => data ? Response.json({ data }) : new Response(null, { status: 404 });
  async function request(url, opts) {
    ctx.requests++;
    const { pathname, searchParams, hostname } = new URL(url);
    if (opts.method === 'PUT') {
      assert.equal(hostname, 'asset.apple.com');
      assert.equal(opts.headers.has('authorization'), false);
      assert.equal(opts.headers.get('x-part'), 'chunk');
      assert.equal(opts.redirect, 'error');
      if (ctx.failPart) return new Response(null, { status: 503 });
      ctx.parts.push(opts.body);
      return new Response(null);
    }
    assert.equal(hostname, 'api.appstoreconnect.apple.com');
    if (opts.method === 'GET') {
      if (pathname === '/v1/apps/123') return json({ attributes: { bundleId: 'com.destinovacall.app' } });
      if (pathname === '/v2/inAppPurchases/99') return json({ id: '99', attributes: a });
      if (pathname.endsWith('/appAvailabilityV2')) return json({ id: 'app' });
      if (pathname.endsWith('/territoryAvailabilities')) {
        assert.equal(searchParams.get('include'), 'territory');
        return Response.json({ data: [country('BEL'), country('CHN'), country('FRA', false)], links: { next: '/next' } });
      }
      if (pathname === '/next') return json([country('BEL'), country('HKG'), country('MAC'), country('TWN')]);
      if (pathname.endsWith('/inAppPurchaseAvailability')) return json(ctx.availability);
      if (pathname.endsWith('/appStoreReviewScreenshot')) return json(ctx.shot);
    }
    const { data } = JSON.parse(opts.body);
    ctx.writes.push({ pathname, method: opts.method, data });
    if (pathname === '/v2/inAppPurchases/99' && opts.method === 'PATCH') {
      a.reviewNote = data.attributes.reviewNote;
      return json(data);
    }
    if (pathname === '/v1/inAppPurchaseAvailabilities') return json(ctx.availability = data);
    if (pathname === '/v1/inAppPurchaseAppStoreReviewScreenshots') {
      const uploadOperations = [[20, png.length - 20], [0, 20]].map(([offset, length]) => ({
        offset, length, method: 'PUT', url: 'https://asset.apple.com/upload', requestHeaders: [{ name: 'x-part', value: 'chunk' }],
      }));
      return json(ctx.shot = { id: 'photo', attributes: { ...data.attributes, uploadOperations,
        assetDeliveryState: { state: 'AWAITING_UPLOAD' } } });
    }
    if (pathname === '/v1/inAppPurchaseAppStoreReviewScreenshots/photo' && opts.method === 'PATCH') {
      assert.equal(data.attributes.uploaded, true);
      assert.match(data.attributes.sourceFileChecksum, /^[a-f0-9]{32}$/);
      ctx.shot.attributes.assetDeliveryState.state = 'UPLOAD_COMPLETE';
      return json(ctx.shot);
    }
    throw Error('Unexpected request ' + pathname);
  }
  ctx.apple = appleDrafts({ dir, request, key: generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).privateKey,
    issuer: 'issuer', keyId: 'kid', appId: '123' });
  ctx.opts = { db, now, catalog, productId: appleProductId, providers: { Apple: ctx.apple } };
  return ctx;
}

test('backfills a completed pack, filters paginated countries, waits locally and resumes after restart', async t => {
  const c = await setup(t);
  const old = productSync({ ...c.opts, providers: { Apple: async (_, __, remember) => { remember('99'); return 'Draft created'; } } });
  await old.tick('Apple');
  const sync = productSync(c.opts);
  await Promise.all([sync.reviewTick(), productSync(c.opts).reviewTick()]);
  assert.equal(c.writes.length, 2);
  assert.match(c.a.reviewNote, /Bundles.*Glow pack.*neon, royal flush/);
  assert.equal(c.availability.attributes.availableInNewTerritories, false);
  assert.deepEqual(c.availability.relationships.availableTerritories.data.map(x => x.id), ['BEL', 'HKG', 'MAC', 'TWN']);
  assert.match(sync.status()[item.id][0], /Waiting for screenshot/);
  const before = c.requests;
  await sync.reviewTick();
  assert.equal(c.requests, before);
  await writeFile(join(c.dir, 'bundle_glow.png'), png);
  c.failPart = true;
  await sync.reviewTick();
  assert.match(sync.status()[item.id][0], /503/);
  c.failPart = false;
  c.advance(130000);
  await productSync(c.opts).reviewTick();
  assert.deepEqual(Buffer.concat(c.parts), png);
  assert.equal(c.writes.length, 4);
  assert.match(sync.status()[item.id][0], /Processing screenshot/);
  c.shot.attributes.assetDeliveryState.state = 'COMPLETE';
  c.advance(61000);
  await sync.reviewTick();
  assert.match(sync.status()[item.id][0], /Review details complete/);
  const after = c.requests;
  await sync.reviewTick();
  assert.equal(c.requests, after);
});

test('preserves manual fields, ignores submitted and mismatched products and never submits', async t => {
  const c = await setup(t);
  c.a.reviewNote = 'Manual notes';
  c.availability = { id: 'existing' };
  c.shot = { id: 'manual', attributes: { assetDeliveryState: { state: 'COMPLETE' } } };
  assert.equal(await c.apple.review(item, '99'), 'Review details complete');
  c.a.reviewNote = null;
  c.a.state = 'IN_REVIEW';
  assert.equal(await c.apple.review(item, '99'), 'Check draft in store');
  c.a.state = 'MISSING_METADATA';
  assert.equal(await c.apple.review({ ...item, id: 'style_gold' }, '99'), 'Check draft in store');
  assert.equal(c.writes.length, 0);
});

test('new style gets specific notes, invalid files and untrusted destinations never receive an upload', async t => {
  const c = await setup(t);
  const style = { id: 'style_gold', title: 'Gold' };
  c.a.productId = style.id;
  const path = join(c.dir, style.id + '.png');
  await writeFile(path, 'not a screenshot');
  await assert.rejects(c.apple.review(style, '99'), /screenshot size/);
  assert.match(c.a.reviewNote, /Styles.*Gold/);
  assert.equal(c.shot, undefined);
  await writeFile(path, png);
  c.failPart = true;
  await assert.rejects(c.apple.review(style, '99', null, () => {}), /503/);
  c.shot.attributes.uploadOperations[1].url = 'https://example.org/upload';
  await assert.rejects(c.apple.review(style, '99', 'photo'), /Invalid screenshot/);
  assert.equal(c.parts.length, 0);
});
