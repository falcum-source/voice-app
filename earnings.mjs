// The shop's earnings, for the owners only (Settings → Statistics → Earnings; GET /api/admin/earnings).
//
// Every payment is written down once in shop_sales when it's made: what was bought, by whom, where (Stripe, PayPal,
// the App Store, Google Play), for how much, and when it was refunded. A membership renewal on the iPhone or Android
// is a payment of its own. shop_items only says what someone has, so payments from before this ledger are filled in
// from it once (at the price paid where the checkout kept it, else the list price, marked as estimated).
//
// The figures are what buyers paid, VAT included. What reaches the owner is estimated from the usual fees (FEES
// below: Apple's and Google's small-business rate, Stripe's and PayPal's European card rates), and the VAT owed on the
// web sales (Stripe, PayPal) is estimated at Belgium's rate: Apple and Google pay the VAT on their sales themselves.
// Only the stores' and processors' own reports are exact: the dashboard says so.

/** The fee each place keeps, as a share of the price and a fixed part (euro cents). Estimates. */
export const FEES = {
  apple: { share: 0.15, fixed: 0, label: 'Apple (15%, Small Business Program)' },
  google: { share: 0.15, fixed: 0, label: 'Google Play (15%)' },
  stripe: { share: 0.015, fixed: 25, label: 'Stripe (1.5% + €0.25, European cards)' },
  paypal: { share: 0.0349, fixed: 35, label: 'PayPal (3.49% + €0.35)' },
};
/** VAT on web sales (Stripe, PayPal): Belgium's standard rate. Prices include it. */
export const WEB_VAT = 0.21;
/** Where payments come from (other sources, like 'test', 'gift' or the beta testers' cards, aren't sales). */
export const PAID_SOURCES = Object.keys(FEES);

const DAY = 864e5;

export function createEarnings({ db, now, listPrice }) {
  db.exec(`CREATE TABLE IF NOT EXISTS shop_sales (
    id INTEGER PRIMARY KEY,
    source TEXT NOT NULL,          -- 'stripe', 'paypal', 'apple' or 'google'
    payment TEXT NOT NULL,         -- the payment's own id there (a renewal is a new one)
    user_id TEXT,
    kind TEXT NOT NULL,            -- 'style', 'bundle', 'membership' or 'supporter'
    item TEXT NOT NULL,
    amount INTEGER NOT NULL,       -- what the buyer paid, in cents of [currency], VAT included
    currency TEXT NOT NULL,
    estimated INTEGER NOT NULL,    -- 1: the list price, not the price the store reported
    at INTEGER NOT NULL,
    refunded_at INTEGER,
    UNIQUE (source, payment)
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS shop_sales_at ON shop_sales (at)');
  const q = {
    add: db.prepare(`INSERT OR IGNORE INTO shop_sales (source, payment, user_id, kind, item, amount, currency, estimated, at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    refund: db.prepare('UPDATE shop_sales SET refunded_at = ? WHERE source = ? AND payment = ? AND refunded_at IS NULL'),
    unrefund: db.prepare('UPDATE shop_sales SET refunded_at = NULL WHERE source = ? AND payment = ?'),
    all: db.prepare('SELECT * FROM shop_sales ORDER BY at'),
  };

  /** Writes a payment down (once: the same payment again changes nothing). [amount]: cents; null: the list price. */
  function record({ source, payment, userId = null, kind, item, amount = null, currency = 'EUR', at = now() }) {
    if (!PAID_SOURCES.includes(source) || !payment) return;
    const estimated = !Number.isFinite(amount);
    const cents = estimated ? listPrice(kind, item) : Math.round(amount);
    if (!Number.isFinite(cents)) return;
    q.add.run(source, String(payment), userId, kind, item, cents, String(currency || 'EUR').toUpperCase(), estimated ? 1 : 0,
      Number.isFinite(at) ? at : now());
  }
  const refund = (source, payment, at = now()) => {
    if (payment) q.refund.run(at, source, String(payment));
  };

  const unrefund = (source, payment) => {
    if (payment) q.unrefund.run(source, String(payment));
  };

  // Payments from before the ledger, once (INSERT OR IGNORE: what's already written stays as it is).
  const hasTable = name => Boolean(db.prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?").get(name));
  const paid = (table, where) => (hasTable(table) ? db.prepare(`SELECT price FROM ${table} WHERE ${where}`) : null);
  const stripePrice = paid('shop_checkouts', 'user_id = ? AND kind = ? AND item = ? AND started = ?');
  const paypalPrice = paid('paypal_orders', 'capture = ?');
  const backfill = hasTable('shop_items') && db.prepare('PRAGMA table_info(shop_items)').all().some(c => c.name === 'ref');
  // Supporter started after the ledger. A store subscription reference can differ from its payment IDs, so what has a
  // sale written already isn't added again (Google Play's memberships are kept under the purchase, not its orders).
  if (backfill) for (const r of db.prepare(`SELECT * FROM shop_items WHERE ref IS NOT NULL AND kind != 'supporter' AND source IN (${PAID_SOURCES.map(() => '?').join(',')})
    AND NOT EXISTS (SELECT 1 FROM shop_sales s WHERE s.source = shop_items.source AND s.user_id = shop_items.user_id
      AND s.kind = shop_items.kind AND s.item = shop_items.item)`)
    .all(...PAID_SOURCES)) {
    const price = r.source === 'stripe' ? stripePrice?.get(r.user_id, r.kind, r.item, r.created_at)?.price
      : r.source === 'paypal' ? paypalPrice?.get(r.ref)?.price : null;
    record({ source: r.source, payment: r.ref, userId: r.user_id, kind: r.kind, item: r.item, amount: price ?? null,
      at: r.created_at });
  }

  /** What reaches the owner of [cents] paid at [source], after its fee and (web sales) the VAT. */
  const split = (source, cents) => {
    const fee = FEES[source] ? Math.round(cents * FEES[source].share + FEES[source].fixed) : 0;
    const vat = source === 'stripe' || source === 'paypal' ? Math.round(cents - cents / (1 + WEB_VAT)) : 0;
    return { fee, vat, net: cents - fee - vat };
  };

  /**
   * The owners' dashboard: totals for today, 7 and 30 days, this month and ever; by place, by kind and by item; per
   * day for the last 30 days; refunds; members; the newest sales. [extra]: figures the shop knows (members, trials).
   */
  function report(extra = {}) {
    const t = now();
    const rows = q.all.all();
    const eur = rows.filter(r => r.currency === 'EUR');
    const sum = list => {
      let gross = 0, fees = 0, vat = 0, net = 0, refunds = 0, refunded = 0;
      for (const r of list) {
        if (r.refunded_at) {
          refunds++;
          refunded += r.amount;
          continue;
        }
        const s = split(r.source, r.amount);
        gross += r.amount;
        fees += s.fee;
        vat += s.vat;
        net += s.net;
      }
      return { sales: list.length - refunds, gross, fees, vat, net, refunds, refunded,
        buyers: new Set(list.filter(r => !r.refunded_at && r.user_id).map(r => r.user_id)).size };
    };
    const since = from => sum(eur.filter(r => r.at >= from));
    const today = new Date(t);
    const startOfDay = Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate());
    const startOfMonth = Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), 1);
    const group = key => {
      const out = new Map();
      for (const r of eur) {
        const k = key(r);
        if (!out.has(k)) out.set(k, []);
        out.get(k).push(r);
      }
      return [...out].map(([k, list]) => ({ key: k, ...sum(list) })).sort((a, b) => b.gross - a.gross);
    };
    const perDay = [];
    for (let i = 29; i >= 0; i--) {
      const from = startOfDay - i * DAY;
      const day = sum(eur.filter(r => r.at >= from && r.at < from + DAY));
      perDay.push({ day: new Date(from).toISOString().slice(0, 10), gross: day.gross, net: day.net, sales: day.sales });
    }
    const months = group(r => new Date(r.at).toISOString().slice(0, 7)).sort((a, b) => (a.key < b.key ? 1 : -1)).slice(0, 12);
    return {
      currency: 'EUR',
      today: since(startOfDay),
      week: since(t - 7 * DAY),
      month: since(t - 30 * DAY),
      thisMonth: since(startOfMonth),
      all: sum(eur),
      months,
      bySource: group(r => r.source).map(g => ({ ...g, label: FEES[g.key]?.label ?? g.key })),
      byKind: group(r => r.kind),
      byItem: group(r => (r.kind === 'membership' || r.kind === 'supporter' ? r.kind : `${r.kind}:${r.item}`)).slice(0, 20),
      perDay,
      latest: rows.slice(-15).reverse().map(r => ({ source: r.source, kind: r.kind, item: r.item, amount: r.amount,
        currency: r.currency, at: r.at, refunded: Boolean(r.refunded_at), estimated: Boolean(r.estimated), userId: r.user_id })),
      otherCurrencies: rows.length - eur.length,
      estimated: rows.filter(r => r.estimated).length,
      fees: Object.values(FEES).map(f => f.label),
      webVat: WEB_VAT,
      ...extra,
    };
  }

  return { record, refund, unrefund, report, split };
}
