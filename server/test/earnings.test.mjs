import { test } from 'node:test';
import assert from 'node:assert/strict';
import { openDatabase } from '../db.mjs';
import { createEarnings, FEES, WEB_VAT } from '../earnings.mjs';
import { createShop } from '../shop.mjs';

const DAY = 864e5;

test('earnings: each payment once, refunds taken off, fees and web VAT estimated', () => {
  const db = openDatabase(':memory:');
  let t = Date.UTC(2026, 11, 20, 12);
  const e = createEarnings({ db, now: () => t, listPrice: kind => (kind === 'bundle' ? 299 : 99) });
  e.record({ source: 'stripe', payment: 'pi_1', userId: 'a', kind: 'style', item: 'gold', amount: 99 });
  e.record({ source: 'stripe', payment: 'pi_1', userId: 'a', kind: 'style', item: 'gold', amount: 99 }); // again: once
  e.record({ source: 'apple', payment: '1000', userId: 'b', kind: 'bundle', item: 'glow' }); // no price: list price
  e.record({ source: 'paypal', payment: 'CAP', userId: 'c', kind: 'membership', item: 'member', amount: 399, at: t - 40 * DAY });
  e.record({ source: 'test', payment: 'x', kind: 'style', item: 'gold', amount: 99 }); // not a sale
  e.refund('paypal', 'CAP');
  const r = e.report();
  assert.equal(r.all.sales, 2);
  assert.equal(r.all.gross, 99 + 299);
  assert.equal(r.all.refunds, 1);
  assert.equal(r.all.refunded, 399);
  assert.equal(r.all.buyers, 2);
  assert.equal(r.today.gross, 398);
  assert.equal(r.estimated, 1);
  const stripeFee = Math.round(99 * FEES.stripe.share + FEES.stripe.fixed);
  const stripeVat = Math.round(99 - 99 / (1 + WEB_VAT));
  const appleFee = Math.round(299 * FEES.apple.share);
  assert.equal(r.all.fees, stripeFee + appleFee);
  assert.equal(r.all.vat, stripeVat);
  assert.equal(r.all.net, 99 + 299 - stripeFee - appleFee - stripeVat);
  assert.equal(r.perDay.length, 30);
  assert.equal(r.perDay.at(-1).gross, 398);
  assert.deepEqual(r.bySource.map(s => s.key), ['apple', 'stripe', 'paypal']);
});

test('earnings: payments from before the ledger are filled in from what people have', () => {
  const db = openDatabase(':memory:');
  const now = () => Date.UTC(2026, 11, 20);
  createShop({ db, now, fail: m => { throw new Error(m); }, isAdmin: () => false, isTester: () => false });
  db.prepare("INSERT INTO users (id, email, username, password, created_at) VALUES ('u', 'u@example.com', 'u', '', 0)").run();
  db.prepare(`INSERT INTO shop_items (user_id, kind, item, source, created_at, until, ref)
    VALUES ('u', 'style', 'gold', 'apple', 5, NULL, 'T1'), ('u', 'style', 'neon', 'test', 6, NULL, NULL)`).run();
  const e = createEarnings({ db, now, listPrice: () => 99 });
  const r = e.report();
  assert.equal(r.all.sales, 1);
  assert.equal(r.latest[0].estimated, true);
});

test('earnings: a Google Play membership counts once, also after the server restarts', () => {
  const db = openDatabase(':memory:');
  const now = () => Date.UTC(2026, 11, 20);
  const start = () => createShop({ db, now, fail: m => { throw new Error(m); }, isAdmin: () => false, isTester: () => false });
  const shop = start();
  db.prepare("INSERT INTO users (id, email, username, password, created_at) VALUES ('u', 'u@example.com', 'u', '', 0)").run();
  // As google-play.mjs keeps it: the membership under the purchase's hash, each payment under its order's id.
  db.prepare(`INSERT INTO shop_items (user_id, kind, item, source, created_at, until, ref)
    VALUES ('u', 'membership', 'member', 'google', ?, ?, 'purchase hash')`).run(now(), now() + 30 * DAY);
  shop.earnings.record({ source: 'google', payment: 'GPA.1', userId: 'u', kind: 'membership', item: 'member' });
  assert.equal(shop.earnings.report().all.sales, 1);
  assert.equal(start().earnings.report().all.sales, 1);
});

test('only the owners get the earnings', async () => {
  const db = openDatabase(':memory:');
  const routes = new Map();
  const app = { get: (path, ...fns) => routes.set('GET ' + path, fns.at(-1)), post: () => {}, put: () => {}, delete: () => {} };
  const shop = createShop({ db, now: Date.now, fail: (status, message) => { throw Object.assign(new Error(message), { status }); },
    isAdmin: u => u.id !== 'x', isOwner: u => u.id === 'o', isTester: () => false, enabled: true });
  shop.routes(app, { auth: (_q, _s, next) => next?.(), route: fn => fn, limiter: () => (_q, _s, next) => next?.(), transaction: fn => fn() });
  const earnings = routes.get('GET /api/admin/earnings');
  assert.equal(earnings({ user: { id: 'o', email: 'o@example.com' } }).currency, 'EUR');
  assert.throws(() => earnings({ user: { id: 'a', email: 'a@example.com' } }), /Only the owners/);
});
