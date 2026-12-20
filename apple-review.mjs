// Only fill missing information on drafts created by our catalog worker.
// No review submissions, price updates, or changes to existing territory choices.
import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { open, lstat } from 'node:fs/promises';
import { join } from 'node:path';

export class StoreError extends Error {}

const assets = 'inAppPurchaseAppStoreReviewScreenshots';
const pending = 'Waiting for screenshot';
const pathFor = (dir, id) => {
  if (!/^(style|bundle)_[a-z0-9_]+$/.test(id)) throw new StoreError('Check product ID');
  return join(dir, id + '.png');
};

function note(item) {
  const bundle = Boolean(item.styles);
  const names = item.styles?.map(id => id.replace(/-/g, ' ')).join(', ');
  return 'Open Settings → Shop → ' + (bundle ? 'Bundles' : 'Styles') + ' and select the price for ' + item.title + '. ' +
    (bundle ? 'This fixed pack permanently unlocks these profile card styles: ' + names + '. '
      : 'This one-time purchase permanently unlocks the ' + item.title + ' profile card style. ') +
    'The designs are cosmetic. There are no random rewards, wagers or cash prizes.';
}

async function loadPng(path) {
  let file;
  try {
    file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    const info = await file.stat();
    if (!info.isFile() || info.size > 10 * 1024 * 1024 || info.size < 33) throw new StoreError('Check screenshot size');
    const data = await file.readFile();
    if (data.length !== info.size || data.toString('hex', 0, 16) !== '89504e470d0a1a0a0000000d49484452' ||
        data.toString('ascii', data.length - 8, data.length - 4) !== 'IEND') throw new StoreError('Check PNG screenshot');
    return data;
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error instanceof StoreError ? error : new StoreError('Check screenshot permissions');
  } finally { await file?.close(); }
}

// Signed upload URLs are separate from App Store Connect. Never forward our API token.
async function upload(request, operations, bytes) {
  if (!Array.isArray(operations) || !operations.length) throw new StoreError('Check screenshot reservation');
  let cursor = 0;
  for (const op of [...operations].sort((a, b) => a.offset - b.offset)) {
    const url = new URL(op.url);
    if (op.method !== 'PUT' || url.protocol !== 'https:' || !/\.(apple\.com|icloud\.com|mzstatic\.com)$/.test(url.hostname)
        || url.port || url.username || url.password || op.offset !== cursor || !Number.isSafeInteger(op.length)
        || op.length <= 0 || cursor + op.length > bytes.length) throw new StoreError('Invalid screenshot upload instructions');
    const headers = new Headers();
    for (const { name, value } of op.requestHeaders ?? []) headers.set(name, value);
    const res = await request(url.href, { method: 'PUT', redirect: 'error', headers,
      body: bytes.subarray(cursor, cursor + op.length), signal: AbortSignal.timeout(30000) });
    if (!res.ok) throw new StoreError('Upload screenshot (HTTP ' + res.status + ')');
    cursor += op.length;
  }
  if (cursor !== bytes.length) throw new StoreError('Incomplete screenshot upload');
}

export function appleReview({ appId, call, read, request, dir, checkApp }) {
  let cache;
  async function countries() {
    if (cache?.until > Date.now()) return cache.list;
    const availability = await read(await call('/v1/apps/' + appId + '/appAvailabilityV2'), 'Check app availability');
    let next = '/v2/appAvailabilities/' + encodeURIComponent(availability.data.id) +
      '/territoryAvailabilities?include=territory&limit=200';
    const ids = new Set();
    for (let page = 0; next && page < 20; page++) {
      const result = await read(await call(next), 'Read app countries');
      for (const row of result.data) {
        if (row.attributes.available !== true) continue;
        const id = row.relationships?.territory?.data?.id;
        if (!/^[A-Z]{3}$/.test(id)) throw new StoreError('Missing app country');
        if (id !== 'CHN') ids.add(id);
      }
      next = result.links?.next;
    }
    if (!ids.size || next) throw new StoreError('Check app countries');
    cache = { until: Date.now() + 300000, list: [...ids].map(id => ({ type: 'territories', id })) };
    return cache.list;
  }
  async function optional(path, step) {
    const response = await call(path);
    return response.status === 404 ? null : (await read(response, step)).data;
  }

  return async (item, remote, reservation, remember) => {
    await checkApp();
    const base = '/v2/inAppPurchases/' + encodeURIComponent(remote);
    const purchase = { type: 'inAppPurchases', id: remote };
    const product = (await read(await call(base), 'Check draft')).data;
    const a = product.attributes;
    if (product.id !== remote || a.productId !== item.id || a.inAppPurchaseType !== 'NON_CONSUMABLE' ||
        !['MISSING_METADATA', 'PREPARE_FOR_SUBMISSION', 'READY_TO_SUBMIT'].includes(a.state)) return 'Check draft in store';
    if (!a.reviewNote?.trim()) {
      await read(await call(base, { data: { ...purchase, attributes: { reviewNote: note(item) } } }, 'PATCH'), 'Add review notes');
    }
    if (!await optional(base + '/inAppPurchaseAvailability', 'Check availability')) {
      await read(await call('/v1/inAppPurchaseAvailabilities', { data: { type: 'inAppPurchaseAvailabilities',
        attributes: { availableInNewTerritories: false }, relationships: {
          inAppPurchase: { data: purchase }, availableTerritories: { data: await countries() },
        } } }), 'Set availability');
    }
    let shot = await optional(base + '/appStoreReviewScreenshot', 'Check screenshot');
    if (!shot && reservation) {
      // A new reservation may take time to appear on the product.
      shot = await optional('/v1/' + assets + '/' + encodeURIComponent(reservation), 'Check upload');
    }
    if (shot) {
      const state = shot.attributes.assetDeliveryState?.state;
      if (state === 'COMPLETE') return 'Review details complete';
      if (state === 'UPLOAD_COMPLETE') return 'Processing screenshot';
      if (state !== 'AWAITING_UPLOAD' || shot.id !== reservation) throw new StoreError('Check screenshot in App Store Connect');
    }
    const bytes = await loadPng(pathFor(dir, item.id));
    if (!bytes) return pending;
    const checksum = createHash('md5').update(bytes).digest('hex'); // Apple upload protocol
    const fileName = item.id + '-' + checksum + '.png';
    if (!shot) {
      shot = (await read(await call('/v1/' + assets, { data: { type: assets,
        attributes: { fileName, fileSize: bytes.length }, relationships: { inAppPurchaseV2: { data: purchase } } } }),
      'Reserve screenshot')).data;
      if (!shot.id) throw new StoreError('Missing screenshot ID');
      remember(shot.id);
    } else if (shot.attributes.fileName !== fileName) throw new StoreError('Screenshot changed during upload');
    if (!shot.attributes.uploadOperations?.length) {
      shot = (await read(await call('/v1/' + assets + '/' + encodeURIComponent(shot.id)), 'Get upload instructions')).data;
    }
    await upload(request, shot.attributes.uploadOperations, bytes);
    const committed = await read(await call('/v1/' + assets + '/' + encodeURIComponent(shot.id), {
      data: { type: assets, id: shot.id, attributes: { uploaded: true, sourceFileChecksum: checksum } },
    }, 'PATCH'), 'Confirm screenshot');
    return committed.data.attributes.assetDeliveryState?.state === 'COMPLETE' ? 'Review details complete' : 'Processing screenshot';
  };
}

// Separate work from product creation so completed drafts from earlier releases are picked up once.
// Waiting for a screenshot only checks the private directory, without polling Apple.
export function reviewQueue({ db, now, review, dir }) {
  db.exec(`CREATE TABLE IF NOT EXISTS apple_review_jobs (
    product TEXT PRIMARY KEY, remote TEXT NOT NULL, status TEXT, retry INTEGER, attempts INTEGER, reservation TEXT)`);
  const get = db.prepare('SELECT * FROM apple_review_jobs WHERE product=?');
  const claim = db.prepare(`INSERT INTO apple_review_jobs VALUES (?,?,'Preparing review details',?,1,NULL)
    ON CONFLICT(product) DO UPDATE SET status=excluded.status, retry=excluded.retry, attempts=attempts+1
    WHERE remote=excluded.remote AND retry IS NOT NULL AND retry<=?`);
  const save = db.prepare('UPDATE apple_review_jobs SET reservation=? WHERE product=? AND attempts=?');
  const finish = db.prepare('UPDATE apple_review_jobs SET status=?, retry=? WHERE product=? AND attempts=?');
  const eligible = r => r?.remote && r.retry == null && ['Draft created', 'Check in store', 'Choose price in store'].includes(r.status);
  const status = (id, r) => eligible(r) ? get.get(id)?.status ?? 'Review details queued' : null;
  let busy = false;
  async function tick(items, lookup) {
    if (busy) return;
    busy = true;
    try {
      for (const item of items) {
        const r = lookup(item.id);
        if (!eligible(r) || r.snapshot !== JSON.stringify(item)) continue;
        const previous = get.get(item.id);
        if (previous && (previous.retry == null || previous.retry > now())) continue;
        if (previous?.status === pending) {
          const info = await lstat(pathFor(dir, item.id)).catch(e => e.code === 'ENOENT' ? null : true);
          if (!info) continue;
        }
        if (!claim.run(item.id, r.remote, now() + 600000, now()).changes) continue;
        const { attempts, reservation } = get.get(item.id);
        try {
          const result = await review(item, r.remote, reservation, id => save.run(id, item.id, attempts));
          const retry = result === pending ? now() : result === 'Processing screenshot' ? now() + 60000 : null;
          finish.run(result, retry, item.id, attempts);
        } catch (e) {
          const message = e instanceof StoreError ? e.message : 'Check Apple connection';
          finish.run(message + ' · retry pending', now() + Math.min(3600000, 60000 * 2 ** (attempts - 1)), item.id, attempts);
          console.warn('Store draft: Apple review', item.id, message);
        }
        break;
      }
    } finally { busy = false; }
  }
  return { tick, status };
}
