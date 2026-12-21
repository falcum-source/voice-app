// Play Developer API verification and Real-time Developer Notifications.
// Pull from a private subscription. A notification only prompts a fresh Play lookup.
import { createHash, createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';

const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const digest = value => createHash('sha256').update(value).digest('hex');
const oauth = 'https://oauth2.googleapis.com/token';
const publisher = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/';

export function publisherClient(file, request, pubsub = false) {
  let account, key;
  try {
    account = JSON.parse(readFileSync(file, 'utf8'));
    if (!account.client_email) throw Error();
    key = createPrivateKey(account.private_key);
  } catch {
    console.warn('Google Play credentials unavailable.');
    return null;
  }
  let access, expires = 0, pending;
  async function authorize() {
    const iat = Math.floor(Date.now() / 1000);
    const claims = { iss: account.client_email, aud: oauth, iat, exp: iat + 3600,
      scope: 'https://www.googleapis.com/auth/androidpublisher' + (pubsub ? ' https://www.googleapis.com/auth/pubsub' : '') };
    const input = encode({ alg: 'RS256', typ: 'JWT' }) + '.' + encode(claims);
    const assertion = input + '.' + sign('sha256', Buffer.from(input), key).toString('base64url');
    const res = await request(oauth, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }) });
    if (!res.ok) throw Error('Play authorization failed');
    const result = await res.json();
    if (!result.access_token) throw Error('Missing Play access token');
    access = result.access_token;
    expires = (iat + result.expires_in - 60) * 1000;
  }
  return async (url, method, body) => {
    if (!access || Date.now() >= expires) await (pending ??= authorize().finally(() => { pending = null; }));
    const response = await request(url, { method, redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: { authorization: 'Bearer ' + access, 'content-type': 'application/json',
        ...(method === 'PATCH' && { 'if-none-match': '*' }) }, body: JSON.stringify(body) });
    if (response.status === 401) access = null;
    return response;
  };
}

export function googlePlay(env, request = fetch) {
  const file = env.PLAY_SERVICE_ACCOUNT_FILE?.trim();
  const subscription = env.PLAY_PUBSUB_SUBSCRIPTION?.trim();
  if (!file || !/^projects\/[\w.-]+\/subscriptions\/[\w.-]+$/.test(subscription)) return null;
  const test = Boolean(env.ACCOUNTS_FROM?.trim()) || env.SHOP_TEST?.trim() === '1';
  const packageName = test ? 'com.destinovacall.app.test' : 'com.destinovacall.app';
  const send = publisherClient(file, request, true);
  if (!send) return null;
  async function call(url, body) {
    const response = await send(url, body ? 'POST' : 'GET', body);
    if (!response.ok) throw Error('Google Play request failed (' + response.status + ')');
    return body && !url.endsWith(':pull') ? null : response.json();
  }
  const base = publisher + packageName + '/purchases/';
  const sub = 'https://pubsub.googleapis.com/v1/' + subscription;
  return {
    packageName, test,
    get: (token, recurring) => call(base + (recurring ? 'subscriptionsv2' : 'productsv2') + '/tokens/' + encodeURIComponent(token)),
    acknowledge: (token, recurring, id) => call(base + (recurring ? 'subscriptions' : 'products') + '/' +
      encodeURIComponent(id) + '/tokens/' + encodeURIComponent(token) + ':acknowledge', {}),
    pull: () => call(sub + ':pull', { maxMessages: 20, returnImmediately: true }),
    done: ackIds => call(sub + ':acknowledge', { ackIds }),
  };
}

export function playBilling({ db, play, now, fail, q, itemFor, isAdmin, testMode, earnings = null }) {
  // The account hash goes to Play before payment. No raw purchase tokens are kept.
  db.exec('CREATE TABLE IF NOT EXISTS play_accounts (hash TEXT PRIMARY KEY, user_id TEXT UNIQUE REFERENCES users(id) ON DELETE CASCADE)');
  const account = db.prepare('INSERT OR IGNORE INTO play_accounts VALUES (?,?)');
  const owner = db.prepare('SELECT user_id FROM play_accounts WHERE hash=?');
  const register = id => {
    const hash = digest('destinova-play:' + id);
    account.run(hash, id);
    return hash;
  };
  const inflight = new Map();
  async function apply(token, recurring, userId) {
    const data = await play.get(token, recurring);
    const hash = recurring ? data.externalAccountIdentifiers?.obfuscatedExternalAccountId : data.obfuscatedExternalAccountId;
    const id = owner.get(hash ?? '')?.user_id;
    if (!id || (userId && id !== userId)) fail(403, 'Use the Destinova account that bought this item.');
    const sandbox = Boolean(data.testPurchase || data.testPurchaseContext);
    if ((play.test && !sandbox) || (sandbox && !testMode && !play.test && !isAdmin(q.user.get(id))))
      fail(403, 'This Google Play purchase cannot be used here.');
    const line = recurring ? data.lineItems?.[0] : data.productLineItem?.[0];
    const what = itemFor(line?.productId);
    if (!what || recurring !== (what.kind === 'membership' || what.kind === 'supporter')) fail(400, 'Unknown Play product.');
    const source = sandbox ? 'google-test' : 'google';
    const ref = digest(token);
    const before = q.byRef.get(source, ref);
    if (before && before.user_id !== id) fail(403, 'Wrong account.');
    if (before?.kind && before.kind !== what.kind) fail(400, 'Google Play product changed.');
    const until = recurring ? Date.parse(line.expiryTime) : null;
    const state = recurring ? data.subscriptionState : data.purchaseStateContext?.purchaseState;
    const active = recurring ? ['SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD',
      'SUBSCRIPTION_STATE_CANCELED'].includes(state) && until > now() : state === 'PURCHASED';
    if (!active) {
      if (before && ['CANCELLED', 'SUBSCRIPTION_STATE_EXPIRED', 'SUBSCRIPTION_STATE_ON_HOLD',
        'SUBSCRIPTION_STATE_PAUSED', 'SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED'].includes(state)) q.remove.run(before.id);
      // A one-time purchase cancelled after it was paid: refunded.
      if (!recurring && state === 'CANCELLED' && source === 'google') earnings?.refund('google', ref);
      if (userId) fail(409, 'Google Play has not confirmed an active purchase.');
      return;
    }
    const at = Date.parse(recurring ? data.startTime : data.purchaseCompletionTime);
    // Each payment once (a renewal has its own order id). Play doesn't give the price here: the list price.
    if (source === 'google') earnings?.record({ source, payment: (recurring ? line.latestSuccessfulOrderId ?? data.latestOrderId : null) ?? ref,
      userId: id, kind: what.kind, item: what.item, at: recurring && before ? now() : Number.isFinite(at) ? at : now() });
    if (before) {
      if (recurring) q.setUntil.run(until, before.id);
    } else {
      q.addRef.run(id, what.kind, what.item, source, Number.isFinite(at) ? at : now(), until, ref);
    }
    if (data.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING')
      await play.acknowledge(token, recurring, line.productId);
  }
  async function sync(token, recurring, userId = null) {
    if (typeof token !== 'string' || !token || token.length > 4096 || token === '.' || token === '..') fail(400, 'Invalid purchase.');
    // Serialize a restore racing a renewal or cancellation for the same purchase.
    const task = (inflight.get(token) ?? Promise.resolve()).catch(() => {}).then(() => apply(token, recurring, userId));
    inflight.set(token, task);
    try { await task; } finally { if (inflight.get(token) === task) inflight.delete(token); }
  }
  let polling = false;
  async function poll() {
    if (polling) return;
    polling = true;
    try {
      const { receivedMessages = [] } = await play.pull();
      const ids = [];
      for (const { message, ackId } of receivedMessages) {
        try {
          const notice = JSON.parse(Buffer.from(message.data, 'base64').toString());
          const info = notice.subscriptionNotification ?? notice.oneTimeProductNotification ?? notice.voidedPurchaseNotification;
          if (info && notice.packageName === play.packageName)
            await sync(info.purchaseToken, Boolean(notice.subscriptionNotification) || info.productType === 1);
          ids.push(ackId);
        } catch { console.warn('Play notification could not be verified. Will retry.'); }
      }
      if (ids.length) await play.done(ids);
    } finally { polling = false; }
  }
  if (play.pull) {
    const timer = setInterval(() => {
      if (db.isOpen === false) return clearInterval(timer);
      poll().catch(() => console.warn('Play notification pull failed. Check Pub/Sub access.'));
    }, 30000);
    timer.unref();
  }
  return { register, sync, poll };
}
