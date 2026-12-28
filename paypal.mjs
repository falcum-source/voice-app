// PayPal Orders v2. Only verified provider events can trigger capture or fulfillment.
import { randomUUID } from 'node:crypto';

export function paypalConfig(env) {
  const test = Boolean(env.ACCOUNTS_FROM?.trim()) || env.SHOP_TEST?.trim() === '1';
  const client = env.PAYPAL_CLIENT_ID?.trim();
  const secret = env.PAYPAL_CLIENT_SECRET?.trim();
  const webhook = env.PAYPAL_WEBHOOK_ID?.trim();
  if (!client || !secret || !webhook || env.PAYPAL_MODE?.trim() !== (test ? 'sandbox' : 'live')) return null;
  return { test, client, secret, webhook };
}

export function paypalRoutes(app, { db, now, fail, auth, limit, route, quote, grant, refund, limiter,
  config: { test, client, secret, webhook, request = fetch } }) {
  const api = test ? 'https://api-m.sandbox.paypal.com' : 'https://api-m.paypal.com';
  const host = test ? 'www.sandbox.paypal.com' : 'www.paypal.com';
  const origin = test ? 'https://test.destinovacall.com' : 'https://destinovacall.com';
  const money = cents => (cents / 100).toFixed(2);
  let token, expires = 0;
  async function send(path, headers, body) {
    try {
      const result = await request(api + path, { method: body ? 'POST' : 'GET', headers, body,
        signal: AbortSignal.timeout(9000), redirect: 'error' });
      if (result.status === 401) token = null;
      if (!result.ok) throw Error();
      return await result.json();
    } catch { fail(502, 'PayPal could not confirm the request. Please try again later.'); }
  }
  async function call(path, body, id) {
    if (!token || expires <= now()) {
      const auth = await send('/v1/oauth2/token', {
        authorization: 'Basic ' + Buffer.from(client + ':' + secret).toString('base64'),
        'content-type': 'application/x-www-form-urlencoded',
      }, 'grant_type=client_credentials');
      token = auth.access_token;
      expires = now() + (auth.expires_in - 60) * 1000;
      if (!token) fail(502, 'PayPal authentication failed.');
    }
    return send(path, { authorization: 'Bearer ' + token, 'content-type': 'application/json',
      ...(id && { 'PayPal-Request-Id': id, Prefer: 'return=representation' }) }, JSON.stringify(body));
  }

  db.exec(`CREATE TABLE IF NOT EXISTS paypal_orders (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, item TEXT NOT NULL, price INTEGER NOT NULL, started INTEGER NOT NULL,
    provider_id TEXT UNIQUE, url TEXT, capture TEXT UNIQUE, expires INTEGER NOT NULL
  ); CREATE INDEX IF NOT EXISTS paypal_user ON paypal_orders(user_id, kind, item)`);
  const pending = db.prepare('SELECT * FROM paypal_orders WHERE user_id=? AND kind=? AND item=? AND expires>?');
  const insert = db.prepare('INSERT INTO paypal_orders(id,user_id,kind,item,price,started,expires) VALUES (?,?,?,?,?,?,?)');
  const find = db.prepare('SELECT * FROM paypal_orders WHERE provider_id=?');
  const save = db.prepare('UPDATE paypal_orders SET provider_id=?, url=?, expires=? WHERE id=?');
  const finish = db.prepare('UPDATE paypal_orders SET capture=?, url=NULL, expires=0 WHERE id=?');
  const discard = db.prepare('DELETE FROM paypal_orders WHERE id=? AND provider_id IS NULL');

  app.post('/api/shop/paypal/checkout', auth, limit, route(async req => {
    const { kind, item, price, name, styles } = quote(req);
    const previous = pending.get(req.user.id, kind, item, now());
    if (previous) {
      if (!previous.url || previous.price !== price || (styles && !styles(previous.started)))
        fail(409, 'Another PayPal checkout is open. Please try again later.');
      return { url: previous.url };
    }
    const id = randomUUID();
    insert.run(id, req.user.id, kind, item, price, now(), now() + 30000);
    try {
      const result = await call('/v2/checkout/orders', {
        intent: 'CAPTURE',
        purchase_units: [{ custom_id: id, description: ('Destinova · ' + name).slice(0, 120),
          amount: { currency_code: 'EUR', value: money(price) } }],
        payment_source: { paypal: { experience_context: {
          shipping_preference: 'NO_SHIPPING', user_action: 'PAY_NOW',
          return_url: origin + '/api/shop/paypal/return', cancel_url: origin + '/api/shop/paypal/cancel',
        } } },
      }, id);
      const url = result.links?.find(l => ['payer-action', 'approve'].includes(l.rel))?.href;
      if (!/^[A-Z0-9]+$/.test(result.id ?? '') || !url?.startsWith('https://' + host + '/'))
        fail(502, 'PayPal did not provide a checkout address.');
      save.run(result.id, url, now() + 3 * 3600000, id);
      return { url };
    } catch (error) {
      discard.run(id);
      throw error;
    }
  }));

  app.get('/api/shop/paypal/return', (_req, res) => res.type('text').send(
    'Return to the Destinova shop. Your purchase will appear once PayPal confirms payment.'));
  app.get('/api/shop/paypal/cancel', (_req, res) => res.type('text').send(
    'PayPal checkout cancelled. You can close this tab and return to Destinova.'));

  app.post('/api/shop/paypal/webhook', limiter(300, 60000), route(async req => {
    const event = req.body;
    const proof = { webhook_id: webhook, webhook_event: event };
    for (const field of ['auth_algo', 'cert_url', 'transmission_id', 'transmission_sig', 'transmission_time']) {
      proof[field] = req.get('paypal-' + field.replaceAll('_', '-'));
      if (!proof[field]) fail(400, 'Missing PayPal signature.');
    }
    const verified = await call('/v1/notifications/verify-webhook-signature', proof);
    if (verified.verification_status !== 'SUCCESS') fail(400, 'Invalid PayPal signature.');
    const { event_type: type, resource } = event;
    const related = resource.supplementary_data?.related_ids;
    const up = resource.links?.find(l => l.rel === 'up')?.href;
    const ref = related?.capture_id ?? up?.match(/\/captures\/([A-Z0-9]+)$/)?.[1];
    // Its resource is a refund of the capture (which links up to it), or the capture itself.
    if (type === 'PAYMENT.CAPTURE.REVERSED') return refund(ref ?? resource.id);
    if (type === 'PAYMENT.CAPTURE.REFUNDED') {
      if (!ref) fail(400, 'Missing PayPal capture.');
      const capture = await call('/v2/payments/captures/' + encodeURIComponent(ref));
      if (capture.id === ref && capture.status === 'REFUNDED') refund(ref);
      return;
    }
    if (!['CHECKOUT.ORDER.APPROVED', 'PAYMENT.CAPTURE.COMPLETED'].includes(type)) return;
    const order = find.get(type === 'CHECKOUT.ORDER.APPROVED' ? resource.id : related?.order_id ?? '');
    if (!order || order.capture) return;
    const path = '/v2/checkout/orders/' + order.provider_id;
    const matches = amount => amount?.currency_code === 'EUR' && amount.value === money(order.price);
    let data = await call(path);
    const unit = data.purchase_units?.[0];
    if (data.id !== order.provider_id || data.purchase_units?.length !== 1 || unit.custom_id !== order.id || !matches(unit.amount))
      fail(400, 'PayPal order does not match the purchase.');
    if (data.status === 'APPROVED' && type === 'CHECKOUT.ORDER.APPROVED')
      data = await call(path + '/capture', {}, 'capture-' + order.id);
    const capture = data.purchase_units?.[0]?.payments?.captures?.[0];
    if (capture?.status === 'PENDING' && type === 'CHECKOUT.ORDER.APPROVED') return;
    if (capture?.status === 'REFUNDED' || capture?.status === 'DECLINED') return;
    if (data.id !== order.provider_id || data.status !== 'COMPLETED' || capture?.status !== 'COMPLETED' ||
        !capture.id || !matches(capture.amount)) fail(502, 'Waiting for PayPal confirmation.');
    grant(order, capture.id);
    finish.run(capture.id, order.id);
  }));
}
