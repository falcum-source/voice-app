// Stripe-hosted, one-time payments. The browser return page never grants an item.
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';

export function stripeConfig(env) {
  const test = Boolean(env.ACCOUNTS_FROM?.trim()) || env.SHOP_TEST?.trim() === '1';
  const key = env.STRIPE_SECRET_KEY?.trim();
  const secret = env.STRIPE_WEBHOOK_SECRET?.trim();
  if (!key || !secret || !secret.startsWith('whsec_') || !key.match(test ? /^(sk|rk)_test_/ : /^(sk|rk)_live_/)) return null;
  return { test, key, secret, origin: test ? 'https://test.destinovacall.com' : 'https://destinovacall.com' };
}

function signed(raw, header, secret) {
  if (!Buffer.isBuffer(raw)) return false;
  const parts = (header ?? '').split(',');
  const time = parts.find(p => p.startsWith('t='))?.slice(2);
  if (!/^\d+$/.test(time) || Math.abs(Date.now() / 1000 - Number(time)) > 300) return false;
  const expected = createHmac('sha256', secret).update(time + '.').update(raw).digest();
  return parts.some(p => /^v1=[a-f0-9]{64}$/.test(p) && timingSafeEqual(expected, Buffer.from(p.slice(3), 'hex')));
}

export function stripeRoutes(app, { db, now, fail, auth, limit, route, quote, grant, refund,
  config: { key, secret, test, origin, request = fetch } }) {
  // Retain the checkout-time catalog version even if a bundle changes before payment.
  db.exec(`CREATE TABLE IF NOT EXISTS shop_checkouts (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, item TEXT NOT NULL, price INTEGER NOT NULL, started INTEGER NOT NULL,
    session TEXT UNIQUE, url TEXT, expires INTEGER NOT NULL
  ); CREATE INDEX IF NOT EXISTS shop_checkout_user ON shop_checkouts(user_id, kind, item)`);
  const clearExpired = db.prepare('UPDATE shop_checkouts SET url=NULL WHERE user_id=? AND expires<=? AND url IS NOT NULL');
  const pending = db.prepare('SELECT * FROM shop_checkouts WHERE user_id=? AND kind=? AND item=? AND expires>?');
  const insert = db.prepare('INSERT INTO shop_checkouts(id,user_id,kind,item,price,started,expires) VALUES (?,?,?,?,?,?,?)');
  const save = db.prepare('UPDATE shop_checkouts SET session=?, url=?, expires=? WHERE id=?');
  const find = db.prepare('SELECT * FROM shop_checkouts WHERE session=?');
  const finish = db.prepare('UPDATE shop_checkouts SET url=NULL, expires=0 WHERE session=?');
  const discard = db.prepare('DELETE FROM shop_checkouts WHERE id=? AND session IS NULL');

  app.post('/api/shop/checkout', auth, limit, route(async req => {
    const { kind, item, price, name, styles } = quote(req);
    if (price < 50) fail(400, 'Stripe requires at least €0.50 per purchase.');
    const user = req.user.id;
    clearExpired.run(user, now());
    const previous = pending.get(user, kind, item, now());
    if (previous) {
      if (!previous.url || previous.price !== price || (styles && !styles(previous.started)))
        fail(409, 'Another checkout is open. Please try again later.');
      return { url: previous.url };
    }
    const id = randomUUID();
    insert.run(id, user, kind, item, price, now(), now() + 30000);
    const line = 'line_items[0]';
    const body = new URLSearchParams({
      mode: 'payment', 'adaptive_pricing[enabled]': 'false', 'payment_method_types[0]': 'card', client_reference_id: id,
      success_url: origin + '/api/shop/return', cancel_url: origin + '/api/shop/cancel',
      expires_at: String(Math.floor(Date.now() / 1000) + 1860),
      [line + '[quantity]']: '1', [line + '[price_data][currency]']: 'eur',
      [line + '[price_data][unit_amount]']: String(price),
      [line + '[price_data][product_data][name]']: 'Destinova · ' + name,
    });
    let unavailable = false;
    try {
      const response = await request('https://api.stripe.com/v1/checkout/sessions', {
        method: 'POST', headers: { authorization: 'Bearer ' + key, 'Idempotency-Key': id },
        body, signal: AbortSignal.timeout(15000),
      });
      if (!response.ok) {
        const { error } = await response.json();
        // Keep account details and Stripe dashboard URLs out of customer-facing errors.
        unavailable = response.status === 400 && error?.message === 'Your account cannot currently make live charges.';
        throw Error();
      }
      const session = await response.json();
      if (session.livemode !== !test || !session.id || !Number.isInteger(session.expires_at) ||
          new URL(session.url).origin !== 'https://checkout.stripe.com') throw Error();
      save.run(session.id, session.url, session.expires_at * 1000, id);
      return { url: session.url };
    } catch {
      discard.run(id);
      if (unavailable) fail(503, 'Card payments are currently unavailable. You have not been charged.');
      fail(502, 'Could not open Stripe Checkout. Please try again later.');
    }
  }));

  app.post('/api/shop/stripe', route(req => {
    if (!signed(req.stripeRaw, req.get('stripe-signature'), secret)) fail(400, 'Invalid Stripe signature.');
    const event = req.body;
    if (event.livemode !== !test) fail(400, 'Wrong Stripe mode.');
    const obj = event.data.object;
    if (event.type === 'charge.refunded' && obj.refunded === true && obj.payment_intent) {
      refund(obj.payment_intent);
    }
    if (event.type !== 'checkout.session.completed' || obj.payment_status !== 'paid') return;
    const order = find.get(obj.id);
    if (!order) return; // A different product on this Stripe account, or a deleted account.
    if (order.id !== obj.client_reference_id || obj.mode !== 'payment' || obj.amount_total !== order.price ||
        obj.currency !== 'eur' || !obj.payment_intent) fail(400, 'Payment does not match checkout.');
    grant(order, obj.payment_intent);
    finish.run(obj.id);
  }));
  app.get('/api/shop/return', (_req, res) => res.type('text').send(
    'Return to the Destinova shop. Your purchase will appear once Stripe confirms payment. You can close this tab.'));
  app.get('/api/shop/cancel', (_req, res) => res.type('text').send(
    'Checkout cancelled. You can close this tab and return to Destinova.'));
}
