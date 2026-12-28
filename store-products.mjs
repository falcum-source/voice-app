// Create missing permanent purchases only. Never activate, submit, delete or reprice an existing listing.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { StoreError, appleReview, reviewQueue } from './apple-review.mjs';
import { publisherClient } from './google-play.mjs';

const bundleId = 'com.destinovacall.app';
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const short = (s, n) => [...s].slice(0, n).join('').trim();
const ref = (type, id) => ({ data: { type, id } });

async function read(response, step) {
  if (!response.ok) {
    // Surface structured validation codes and field names, never response bodies or credentials.
    const error = (await response.json().catch(() => null))?.errors?.[0];
    const code = /^[A-Z][A-Z0-9_.-]{1,100}$/.test(error?.code) ? error.code : '';
    const field = error?.source?.pointer?.match?.(/^\/data\/attributes\/(name|description|locale)$/)?.[1];
    throw new StoreError([step + ' (HTTP ' + response.status + ')', code, field].filter(Boolean).join(' '));
  }
  return response.json();
}

export function appleDrafts({ appId, issuer, keyId, key, request = fetch, dir }) {
  const origin = 'https://api.appstoreconnect.apple.com';
  async function call(path, body, method = body ? 'POST' : 'GET') {
    const url = new URL(path, origin);
    if (url.origin !== origin) throw Error();
    const iat = Math.floor(Date.now() / 1000);
    const input = encode({ alg: 'ES256', kid: keyId, typ: 'JWT' }) + '.' +
      encode({ iss: issuer, iat, exp: iat + 600, aud: 'appstoreconnect-v1' });
    const jwt = input + '.' + sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url');
    return request(url.href, { method, redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: { authorization: 'Bearer ' + jwt, 'content-type': 'application/json' }, body: JSON.stringify(body) });
  }
  let checked = false;
  async function checkApp() {
    if (!checked) {
      const app = await read(await call('/v1/apps/' + appId), 'Check Apple app');
      if (app.data.attributes.bundleId !== bundleId) throw new StoreError('Wrong Apple app ID');
      checked = true;
    }
  }
  const draft = async ({ id, title, description, cents }, saved, remember) => {
    await checkApp();
    const list = await read(await call('/v1/apps/' + appId + '/inAppPurchasesV2?filter[productId]=' + id), 'Find product');
    let product = list.data.find(p => p.attributes.productId === id);
    if (product) {
      if (product.attributes.inAppPurchaseType !== 'NON_CONSUMABLE') throw new StoreError('Product type mismatch');
      if (!saved) return 'Already exists';
      if (product.id !== saved || !['MISSING_METADATA', 'PREPARE_FOR_SUBMISSION'].includes(product.attributes.state)) return 'Check in store';
    } else {
      if (saved || list.data.length) throw new StoreError('Check product ID');
      const attributes = { name: id, productId: id, inAppPurchaseType: 'NON_CONSUMABLE' };
      product = (await read(await call('/v2/inAppPurchases', { data: { type: 'inAppPurchases', attributes,
        relationships: { app: ref('apps', appId) } } }), 'Create product')).data;
      if (!product.id) throw Error();
      remember(product.id);
    }
    const base = '/v2/inAppPurchases/' + encodeURIComponent(product.id);
    const purchase = ref('inAppPurchases', product.id);
    // Newer App Store Connect drafts keep the localization on the editable version.
    const versions = await call(base + '/versions');
    const records = versions.status === 404 ? [] : (await read(versions, 'Check draft version')).data;
    const version = records.find(v => v.attributes.state === 'PREPARE_FOR_SUBMISSION');
    if (records.length && !version) return 'Check in store';
    const path = version ? '/v1/inAppPurchaseVersions/' + encodeURIComponent(version.id) + '/localizations'
      : base + '/inAppPurchaseLocalizations';
    const locales = await read(await call(path), 'Check translations');
    if (!locales.data.some(l => l.attributes.locale === 'en-US')) {
      const endpoint = version ? '/v2/inAppPurchaseLocalizations' : '/v1/inAppPurchaseLocalizations';
      const relationships = version ? { version: ref('inAppPurchaseVersions', version.id) } : { inAppPurchaseV2: purchase };
      // Apple's limits are 30 characters for the display name and 45 for the description.
      const copy = id.startsWith('bundle_') ? 'Keep every profile card style in this pack.' : description;
      await read(await call(endpoint, { data: { type: 'inAppPurchaseLocalizations', relationships,
        attributes: { locale: 'en-US', name: short(title, 30), description: short(copy, 45) } } }), 'Add translation');
    }
    const schedule = await call(base + '/iapPriceSchedule');
    if (schedule.ok && (await schedule.json()).data) return 'Check in store';
    if (!schedule.ok && schedule.status !== 404) throw new StoreError('Check price (HTTP ' + schedule.status + ')');
    let next = base + '/pricePoints?filter[territory]=BEL&limit=200';
    for (let page = 0; next && page < 12; page++) {
      const points = await read(await call(next), 'Find EUR price');
      const point = points.data.find(p => Number(p.attributes.customerPrice) === cents / 100);
      if (!point) { next = points.links?.next; continue; }
      const price = { type: 'inAppPurchasePrices', id: '${price}' };
      await read(await call('/v1/inAppPurchasePriceSchedules', {
        data: { type: 'inAppPurchasePriceSchedules', relationships: { inAppPurchase: purchase,
          baseTerritory: ref('territories', 'BEL'), manualPrices: { data: [price] } } },
        included: [{ ...price, attributes: { startDate: null }, relationships: {
          inAppPurchaseV2: purchase, inAppPurchasePricePoint: ref('inAppPurchasePricePoints', point.id) } }],
      }), 'Set price');
      return 'Draft created';
    }
    return 'Choose price in store';
  };
  if (dir) {
    draft.review = appleReview({ appId, call, read, request, dir, checkApp });
    draft.dir = dir;
  }
  return draft;
}

export function playDrafts(send) {
  const base = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/' + bundleId;
  return async ({ id, title, description, cents }) => {
    const product = await send(base + '/oneTimeProducts/' + id, 'GET');
    if (product.status !== 404) {
      const current = await read(product, 'Find product');
      if (!current.purchaseOptions?.some(o => o.buyOption)) throw new StoreError('Check purchase options');
      return 'Already exists';
    }
    const price = { currencyCode: 'EUR', units: String(Math.floor(cents / 100)), nanos: (cents % 100) * 10000000 };
    const conversion = await read(await send(base + '/pricing:convertRegionPrices', 'POST', { price }), 'Check regions');
    const version = conversion.regionVersion?.version;
    if (!version) throw new StoreError('Missing regions version');
    const query = new URLSearchParams({ allowMissing: 'true', updateMask: 'listings', 'regionsVersion.version': version });
    // Play uses different casing for GET and PATCH. New purchase options start inactive.
    const result = await read(await send(base + '/onetimeproducts/' + id + '?' + query, 'PATCH', {
      packageName: bundleId, productId: id, listings: [{ languageCode: 'en-US', title, description }],
      purchaseOptions: [{ purchaseOptionId: 'buy', buyOption: { legacyCompatible: true, multiQuantityEnabled: false },
        regionalPricingAndAvailabilityConfigs: [{ regionCode: 'BE', availability: 'AVAILABLE', price }] }],
    }), 'Create product');
    if (result.productId !== id) throw new StoreError('Check product ID');
    return 'Draft created';
  };
}

export function storeProviders(env, request = fetch) {
  const stores = {};
  if (env.ACCOUNTS_FROM?.trim() || env.SHOP_TEST?.trim() === '1' || env.SHOP?.trim() === '0') return stores;
  if (env.APPLE_CATALOG_SYNC === '1') {
    try {
      const { ASC_APP_ID: appId, ASC_ISSUER_ID: issuer, ASC_KEY_ID: keyId } = env;
      if (!/^\d+$/.test(appId) || !issuer || !keyId) throw Error();
      const key = createPrivateKey(readFileSync(env.ASC_KEY_FILE));
      const dir = env.ASC_REVIEW_DIR?.trim() || join(env.DATA_DIR?.trim() || '/var/lib/destinova/live', 'apple-review');
      stores.Apple = appleDrafts({ appId, issuer, keyId, key, request, dir });
    } catch { stores.Apple = null; }
  }
  if (env.PLAY_CATALOG_SYNC === '1') {
    const send = publisherClient(env.PLAY_CATALOG_ACCOUNT_FILE, request);
    stores.Google = send && playDrafts(send);
  }
  return stores;
}

// Scan the saved catalog, including scheduled releases, so startup also covers older purchases.
// One product per store per tick. The database lease covers overlapping server processes.
export function productSync({ db, catalog, providers, productId, now }) {
  db.exec(`CREATE TABLE IF NOT EXISTS store_drafts (
    store TEXT, product TEXT, snapshot TEXT, remote TEXT, status TEXT, retry INTEGER, attempts INTEGER,
    PRIMARY KEY (store, product))`);
  const row = db.prepare('SELECT * FROM store_drafts WHERE store=? AND product=?');
  const claim = db.prepare(`INSERT INTO store_drafts VALUES (?,?,?,NULL,'Preparing',?,1)
    ON CONFLICT(store,product) DO UPDATE SET snapshot=excluded.snapshot, status='Preparing',
    retry=excluded.retry, attempts=attempts+1 WHERE retry IS NOT NULL AND retry<=?`);
  const save = db.prepare('UPDATE store_drafts SET remote=? WHERE store=? AND product=? AND attempts=?');
  const finish = db.prepare('UPDATE store_drafts SET status=?, retry=? WHERE store=? AND product=? AND attempts=?');
  function products() {
    const v = catalog.view();
    const items = [];
    for (const id of v.ids) {
      const e = v.entry(id);
      if (e.status !== 'paid' || (e.until != null && e.until <= now())) continue;
      const title = id.replace(/-/g, ' ').replace(/\b[a-z]/g, c => c.toUpperCase());
      items.push({ id: productId('style', id), title, cents: e.price ?? v.prices.style,
        description: 'Unlock this profile card style permanently.' });
    }
    for (const b of v.bundles) {
      if (b.removed || (b.until != null && b.until <= now())) continue;
      items.push({ id: productId('bundle', b.id), title: b.name, cents: b.price ?? v.prices.bundle,
        description: 'Unlock this collection of profile card styles permanently.', styles: v.bundleNow(b.id) });
    }
    return items;
  }
  const reviews = providers.Apple?.review && reviewQueue({ db, now, review: providers.Apple.review, dir: providers.Apple.dir });
  const reviewTick = () => reviews?.tick(products(), id => row.get('Apple', id));
  const busy = new Set();
  async function tick(store) {
    if (!providers[store] || busy.has(store)) return;
    busy.add(store);
    try {
      for (const item of products()) {
        const previous = row.get(store, item.id);
        if (previous && (previous.retry == null || previous.retry > now())) continue;
        if (!claim.run(store, item.id, JSON.stringify(item), now() + 300000, now()).changes) continue;
        const { attempts, remote } = row.get(store, item.id);
        const args = [store, item.id, attempts];
        try {
          const status = await providers[store](item, remote, id => save.run(id, ...args));
          finish.run(status, null, ...args);
        } catch (e) {
          const reason = e instanceof StoreError ? e.message : 'Check connection and credentials';
          finish.run(reason + ' · retry pending', now() + Math.min(3600000, 60000 * 2 ** (attempts - 1)), ...args);
          console.warn('Store draft:', store, item.id, reason);
        }
        break;
      }
    } finally { busy.delete(store); }
  }
  const stores = Object.keys(providers);
  function status() {
    const result = {};
    for (const item of products()) {
      result[item.id] = stores.map(store => {
        const r = row.get(store, item.id);
        const state = !providers[store] ? 'Check configuration' : !r ? 'Queued'
          : r.snapshot !== JSON.stringify(item) ? 'Catalog changed, review in store' : r.status;
        const extra = store === 'Apple' && r?.snapshot === JSON.stringify(item) && reviews?.status(item.id, r);
        return store + ': ' + state + (extra ? ' · ' + extra : '');
      });
    }
    return result;
  }
  function start() {
    if (reviews) setInterval(() => reviewTick().catch(() => console.warn('Store sync failed: Apple review')), 5000).unref();
    for (const store of stores) {
      if (providers[store]) setInterval(() => tick(store).catch(() => console.warn('Store sync failed:', store)), 5000).unref();
      else console.warn('Store sync configuration incomplete:', store);
    }
  }
  return { tick, reviewTick, status, start };
}
