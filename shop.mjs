// The shop: profile card styles to buy (one at a time or in bundles), seasonal cards to claim for free while their
// season lasts, a 7-day trial for new accounts, Supporter (cards, badge and links) and Streamer (streaming extras).
//
// For now it's hidden: it only shows on a server with the shop on (SHOP=1; on by itself on the test site), and there
// only to Destinova's admins, who pick in the shop whom they see it as (a tester, a new account in its trial, one whose
// trial is over). Nobody else is held to it: everyone keeps every style as before.
//
// Launching it for everyone: an admin's switch (Settings → Admins → Shop; stored on the server, see createShopLaunch)
// or SHOP_EVERYONE=1, either one. The launch time is recorded. Testers (see isTester in
// moderation.mjs) keep every style the shop had at the launch, and 1440p; everyone else gets the 7-day trial (from when
// their account was made, or from the launch if they joined before it) and then buys. Styles added after the launch are
// for sale to testers too.
// The app review accounts never see the shop, launched or not, unless `review` is on.
//
// Paying: on the iPhone through Apple's in-app purchases (see apple-store.mjs; each item has an App Store product id,
// appleProductId). Where the shop is in test mode (the test site), other apps can make pretend purchases (the item is
// given, no money changes hands). Stripe Checkout (Windows and website) records purchases the same
// way, with its own `source`.
//
// Beta testers' thank-you (the 'beta-claims' feature switch, features.mjs; betaOn): each of the app's testers (isTester:
// never the app review accounts) gets BETA_CLAIMS free cards to claim whenever
// they like, one card of their choice each, kept for good: any card they can't use yet, out or paid or not out yet
// (hidden, from batches not released, added later too). They see every card for it, unreleased ones included; nobody
// else does. Cards the owner marks 'beta' (card-catalog.mjs) are for them only, free to claim without a claim. A claimed
// card is a shop_items 'style' row with source 'beta-claim' (one of the free cards) or 'beta-free' (a beta-only card),
// so it's owned like a bought one. The owners and admins get the claims too, to try it. Off: nothing changes.
//
// Streamer keeps the original membership identifiers in the API, purchase records and phone stores. This preserves
// existing subscriptions, renewals and gifts. Both gifted and paid Streamer access remove the iPhone watermark.
import { isComCard, isDivisionCard } from './com-missions.mjs';
import { productSync } from './store-products.mjs';
import { createEarnings } from './earnings.mjs';
import { playBilling } from './google-play.mjs';
import { paypalRoutes } from './paypal.mjs';
import { stripeRoutes } from './stripe.mjs';
import { verifyAppleJws, APPLE_ROOT } from './apple-store.mjs';
import { createCatalog, catalogRoutes, SEED_VIEW, UNLOCKED_BY, PRICES, inWindow } from './card-catalog.mjs';

/** Shared App Store and Play product ids. */
export const appleProductId = (kind, item) =>
  kind === 'membership' ? 'member_monthly' : kind === 'supporter' ? 'supporter_monthly' : `${kind}_${String(item).replace(/-/g, '_')}`;

export const TRIAL_MS = 7 * 864e5;
export const MEMBERSHIP_MS = 30 * 864e5;
export const MEMBERSHIP = { name: 'Streamer', price: PRICES.membership, days: MEMBERSHIP_MS / 864e5, perks: [
  'Stream at 1440p and 60 fps with a bitrate of 16 Mbit/s',
  'Remove “Powered by Destinova” from your streams and replays',
] };
export const SUPPORTER = { name: 'Supporter', price: 2999, days: MEMBERSHIP_MS / 864e5, perks: [
  'Use every card in the shop while subscribed',
  'Show the optional Supporter badge on your profile card',
  'Request custom invite links for servers you manage with fewer than 100 members, subject to admin approval',
] };
const subscription = kind => kind === 'membership' || kind === 'supporter';
/** A given membership with no end runs until then. */
export const GIFT_FOREVER = Date.parse('2100-01-01T00:00:00Z');
/** How long an admin can give a membership for, in days (0: no end). */
export const GIFT_DAYS = [30, 90, 365, 0];
/** How many free cards each beta tester claims (see the top of this file). */
export const BETA_CLAIMS = 5;
/** The feature switch (features.mjs) the beta testers' free cards are behind. */
export const BETA_FEATURE = 'beta-claims';

// The catalog (which styles are free, paid, seasonal, hidden, in which bundles, for how long) is in the database and
// the owner edits it in the app: see card-catalog.mjs. Its seed is what the shop had before that.
export { PRICES, FREE_STYLES, PAID_STYLES, BUNDLES, SEASONS } from './card-catalog.mjs';

/**
 * Whether a saved card style (a style's id, custom-rrggbb-rrggbb, or mix_<colours>_<frame>_<effect>) only uses styles
 * in `allowed` (a function of a style's id), by the catalog [view] (the seeded one by default).
 */
export function styleAllowed(style, allowed, view = SEED_VIEW) {
  if (style == null || style === 'plain' || /^custom-[0-9a-f]{6}-[0-9a-f]{6}$/.test(style)) return true;
  const ok = id => (!view.known(id) && !isComCard(id)) || view.free(id) || allowed(id);
  const mix = /^mix_([^_]+)_([^_]+)_([^_]+)$/.exec(style);
  if (!mix) return ok(style);
  const [, colours, frame, decor] = mix;
  if (!/^[0-9a-f]{6}-[0-9a-f]{6}$/.test(colours) && !ok(colours)) return false;
  if (frame !== 'none' && !ok(frame)) return false;
  if (decor === 'none') return true;
  // An effect comes with the styles that have it: any of them will do. A hand-drawn take on an effect comes with it.
  // Hidden styles don't count, unless only hidden ones have it and the app's Customise menu doesn't list it for
  // everyone (an effect of a batch that isn't out yet).
  const effect = UNLOCKED_BY[decor] ?? decor;
  const { shown, hidden } = view.carriers(effect);
  if (shown.length) return shown.some(ok);
  if (hidden.length && !view.publicEffect(effect)) return hidden.some(ok);
  return true;
}

/**
 * Whether the shop is launched for everyone: the admins' switch (kept in server_keys as 'shop_launch') or
 * SHOP_EVERYONE=1 ([envEveryone]). Each launch records when (`at`) and which styles
 * the shop had then (`styles`: what testers keep). Started with SHOP_EVERYONE=1 and no launch recorded, it records one.
 * Read from the database each time, so every server process on the same data agrees.
 */
/** The styles testers keep at the launch: every style the shop holds back then that anyone may see (not free, not hidden). */
const launchStyles = view => view.ids.filter(id => !view.free(id) && !view.hidden(id) && !view.beta?.(id));

export function createShopLaunch({ db, now, envEveryone = false, catalog = createCatalog({ db, now }) }) {
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  const get = db.prepare("SELECT value FROM server_keys WHERE name = 'shop_launch'");
  const put = db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('shop_launch', ?)");
  let raw = null;
  let saved = {};
  const read = () => {
    const value = get.get()?.value ?? null;
    if (value !== raw) {
      raw = value;
      try { saved = JSON.parse(value ?? '{}') ?? {}; } catch { saved = {}; }
    }
    return saved;
  };
  const write = value => put.run(JSON.stringify(value));
  const on = () => envEveryone || read().on === true;
  /** Turns the launch on (recording now, who and the shop's styles) or off. Turning it on while on changes nothing. */
  function set(value, by = null) {
    const was = read();
    if (value && was.on) return;
    if (value) write({ on: true, at: now(), by, styles: launchStyles(catalog.view()) });
    else write({ ...was, on: false, offAt: now(), offBy: by });
  }
  if (envEveryone && !read().on) set(true, null);
  return {
    on,
    /** Whether SHOP_EVERYONE=1 is set (then it can't be turned off from the app). */
    env: envEveryone,
    /** When the shop was launched (null: not launched now). */
    at: () => (on() ? (read().at ?? null) : null),
    /** The styles testers keep (null: every style, before the launch). */
    kept: () => (on() && Array.isArray(read().styles) ? read().styles : null),
    /** The whole record, for the admins. */
    record: () => ({ ...read(), on: on() }),
    /** How many styles testers keep (every one the shop holds back, before the launch). */
    keptCount: () => (on() && Array.isArray(read().styles) ? read().styles : launchStyles(catalog.view())).length,
    catalog,
    set,
  };
}

export function createShop({ db, now, fail, isAdmin, isOwner = isAdmin, isTester, enabled = false, everyone = false, testMode = false, stripe = null, stripeOn = () => false, paypal = null, play = null, providers = {},
  isReviewer = () => false, review = false, betaOn = () => false, supporterOn = () => false,
  appleBundleId = 'com.destinovacall.app', appleRoot = APPLE_ROOT,
  launch = createShopLaunch({ db, now, envEveryone: everyone }), countTesters = () => null, catalog = launch.catalog ?? createCatalog({ db, now }) }) {
  db.exec(`CREATE TABLE IF NOT EXISTS shop_items (
    id INTEGER PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,            -- 'style', 'bundle', 'membership', 'supporter' or 'claim' (a seasonal card)
    item TEXT NOT NULL,            -- the style's or bundle's id; 'member' for a membership
    source TEXT NOT NULL,          -- 'test' (pretend), later 'apple', 'google', 'stripe'...
    created_at INTEGER NOT NULL,
    until INTEGER                  -- a subscription's end; null: for good
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS shop_items_user ON shop_items (user_id)');
  // A purchase's own id where it was paid (Apple's original transaction id...), so the same one is only counted once and
  // a renewal or a refund finds it.
  if (!db.prepare('PRAGMA table_info(shop_items)').all().some(c => c.name === 'ref')) db.exec('ALTER TABLE shop_items ADD COLUMN ref TEXT');
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS shop_items_ref ON shop_items (source, ref) WHERE ref IS NOT NULL');
  // Whom an admin sees the shop as: null (themselves), 'trial' (a new account in its trial, from preview_at) or
  // 'expired' (a new account whose trial is over).
  for (const column of ['shop_preview TEXT', 'shop_preview_at INTEGER']) {
    const name = column.split(' ')[0];
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === name)) db.exec(`ALTER TABLE users ADD COLUMN ${column}`);
  }
  db.exec('CREATE TABLE IF NOT EXISTS shop_refunds (source TEXT NOT NULL, ref TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (source, ref)) WITHOUT ROWID');
  const q = {
    items: db.prepare('SELECT kind, item, until, created_at FROM shop_items WHERE user_id = ?'),
    add: db.prepare('INSERT INTO shop_items (user_id, kind, item, source, created_at, until) VALUES (?, ?, ?, ?, ?, ?)'),
    expiry: db.prepare('SELECT max(until) AS until FROM shop_items WHERE user_id = ? AND kind = ?'),
    endTest: db.prepare("UPDATE shop_items SET until = ? WHERE user_id = ? AND kind = ? AND source = 'test' AND until > ?"),
    clearTest: db.prepare("DELETE FROM shop_items WHERE user_id = ? AND source = 'test'"),
    byRef: db.prepare('SELECT id, user_id, kind, until FROM shop_items WHERE source = ? AND ref = ?'),
    addRef: db.prepare('INSERT INTO shop_items (user_id, kind, item, source, created_at, until, ref) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    setUntil: db.prepare('UPDATE shop_items SET until = ? WHERE id = ?'),
    remove: db.prepare('DELETE FROM shop_items WHERE id = ?'),
    userExists: db.prepare('SELECT 1 FROM users WHERE id = ?'),
    user: db.prepare('SELECT * FROM users WHERE id = ?'),
    noteRefund: db.prepare('INSERT OR IGNORE INTO shop_refunds (source, ref, at) VALUES (?, ?, ?)'),
    refunded: db.prepare('SELECT 1 FROM shop_refunds WHERE source = ? AND ref = ?'),
    forgetRefund: db.prepare('DELETE FROM shop_refunds WHERE source = ? AND ref = ?'),
    preview: db.prepare('SELECT shop_preview, shop_preview_at FROM users WHERE id = ?'),
    setPreview: db.prepare('UPDATE users SET shop_preview = ?, shop_preview_at = ? WHERE id = ?'),
    owners: db.prepare(`SELECT kind, item, count(DISTINCT user_id) AS n FROM shop_items WHERE kind IN ('style', 'claim', 'bundle')
      GROUP BY kind, item`),
    gifts: db.prepare(`SELECT s.user_id AS id, u.username, max(s.until) AS until FROM shop_items s JOIN users u ON u.id = s.user_id
      WHERE s.kind = 'membership' AND s.source = 'gift' AND s.until > ? GROUP BY s.user_id ORDER BY u.username`),
    endGift: db.prepare("UPDATE shop_items SET until = ? WHERE user_id = ? AND kind = 'membership' AND source = 'gift' AND until > ?"),
    betaRows: db.prepare("SELECT item, source FROM shop_items WHERE user_id = ? AND kind = 'style' AND source IN ('beta-claim', 'beta-free')"),
  };

  // Every payment and refund, for the owners' earnings (earnings.mjs). The list price where a store gives none.
  const earnings = createEarnings({ db, now, listPrice: (kind, item) => {
    const v = catalog.view();
    if (kind === 'membership') return PRICES.membership;
    if (kind === 'supporter') return SUPPORTER.price;
    if (kind === 'bundle') {
      const b = v.bundles.find(b => b.id === item);
      return b ? b.price ?? v.prices.bundle : v.prices.bundle;
    }
    return v.known(item) ? v.entry(item).price ?? v.prices.style : v.prices.style;
  } });

  /** Active subscriptions, whether the shop shows for the account or not. */
  function activeUntil(userId, kind) {
    const until = userId && q.expiry.get(userId, kind)?.until;
    return until > now() ? until : null;
  }
  const isMember = user => Boolean(activeUntil(user?.id, 'membership'));
  // Independent of the admin-granted badge and of whether new sales are currently enabled.
  const supporterUntil = userId => activeUntil(userId, 'supporter');
  /** Members' streams and recordings have no "Powered by Destinova" (the iPhone draws it). */
  const noWatermark = isMember;

  /** Whether the shop shows for this person at all. */
  // The app review accounts see it only when `review` is on (Apple reviews the in-app purchases), held to it like a new
  // account; otherwise never, not even once it's launched for everyone (they get the normal app without the shop).
  const reviewing = user => review && isReviewer(user);
  const shown = user => enabled && Boolean(user) && (isReviewer(user) ? review : launch.on() || isAdmin(user));

  const isOwnerNow = user => Boolean(user) && isOwner(user) && !isReviewer(user);
  /** Who sees (and may use) every style, hidden ones too: the owners and Destinova's admins, never a review account.
   * Only the owners change the catalog. */
  const seesAll = user => Boolean(user) && (isOwner(user) || isAdmin(user)) && !isReviewer(user);
  /** What they got in the shop, whatever the catalog says now: bought styles (a bundle's as it was when they bought
   * it) and claimed seasonal cards. */
  function holdings(user) {
    const v = catalog.view();
    const owned = new Set();
    const claimed = new Set();
    const bundles = new Set();
    for (const row of q.items.all(user.id)) {
      if (row.kind === 'style') owned.add(row.item);
      if (row.kind === 'bundle') {
        bundles.add(row.item);
        for (const id of v.bundleStyles(row.item, row.created_at)) owned.add(id);
      }
      if (row.kind === 'claim') claimed.add(row.item);
    }
    return { owned, claimed, bundles };
  }

  /** The cards they got as a beta tester: with one of their free cards ('beta-claim') or beta-only ones ('beta-free'). */
  function betaHeld(userId) {
    const claimed = new Set();
    const free = new Set();
    for (const r of q.betaRows.all(userId)) (r.source === 'beta-claim' ? claimed : free).add(r.item);
    return { claimed, free, all: new Set([...claimed, ...free]) };
  }

  /**
   * Whether they may see and use a style the owner keeps hidden (and, with [beta], one for beta testers only): the
   * owners and admins, and whoever got it (before it was hidden, or claimed it). [wearerId]: whose card it is, when
   * [user] only looks at it: a card a beta tester claimed shows to everyone who sees them.
   */
  function hiddenAllowed(user, style, { beta = true, wearerId = null } = {}) {
    if (seesAll(user)) return true;
    const v = catalog.view();
    let mine = null;
    let theirs = null;
    return styleAllowed(style, id => {
      // New COM rewards are held back even before the owner's first registry sync.
      if (!(isComCard(id) && !v.known(id)) && !v.hidden(id) && !(beta && v.beta(id))) return true;
      mine ??= user ? holdings(user) : { owned: new Set(), claimed: new Set() };
      if (mine.owned.has(id) || mine.claimed.has(id)) return true;
      if (wearerId && isComCard(id) && holdings({ id:wearerId }).owned.has(id)) return true;
      theirs ??= wearerId ? betaHeld(wearerId).all : new Set();
      return theirs.has(id);
    }, v);
  }

  /** Whether the beta testers' free cards are on for them: a tester (or an owner or admin, to try it) with the switch on;
   * never an app review account. */
  const betaTester = user => Boolean(user) && !isReviewer(user) && Boolean(betaOn(user)) && (isTester(user) || seesAll(user));

  /**
   * Where this person stands: null when the shop doesn't hold them to anything (every style, 1440p: as before);
   * otherwise { tester, trialUntil, memberUntil, owned (Set of style ids), claimed (Set), preview }.
   */
  function standing(user) {
    if (!shown(user)) return null;
    const p = q.preview.get(user.id) ?? {};
    const preview = isAdmin(user) && (p.shop_preview === 'trial' || p.shop_preview === 'expired') ? p.shop_preview : null;
    // The owners and Destinova's admins use every style and 1440p, bought or not (the owner, Dec 20, 2026), unless
    // they look as someone new in the shop.
    if (!preview && seesAll(user)) return null;
    // Testers keep everything (once launched:
    // every style the shop had then), unless an admin looks as someone new.
    const tester = !preview && isTester(user);
    const everyone = launch.on();
    if (!tester && !preview && !everyone && !reviewing(user)) return null;
    // The 7 days start when their account was made, or when the shop opened if that was later: someone who joined
    // between Destinova going public and the shop opening still gets their week.
    const trialFrom = preview === 'trial' ? (p.shop_preview_at ?? now()) : preview === 'expired' ? -Infinity
      : tester ? user.created_at : Math.max(user.created_at, launch.at() ?? 0);
    const { owned, claimed, bundles } = holdings(user);
    const memberUntil = activeUntil(user.id, 'membership');
    const supporter = supporterUntil(user.id);
    // Include cards offered only in a current pack. Never turn a subscription into permanent ownership.
    const v = catalog.view();
    const packStyles = supporter && new Set(v.bundles.filter(b => v.bundleForSale(b.id, now())).flatMap(b => v.bundleNow(b.id)));
    const kept = launch.kept();
    return { tester, kept: tester && kept ? new Set(kept) : null, preview, trialUntil: trialFrom + TRIAL_MS,
      memberUntil, supporterUntil: supporter, packStyles, owned, claimed, bundles };
  }

  /** The styles that are really theirs (ids): free for everyone, bought, claimed or earned. Not those that are only open
   * to them for now: before the launch, as a tester, in a trial or as a Supporter. COM's banners go by it (com.mjs). */
  function ownedStyles(user) {
    const v = catalog.view(), { owned, claimed } = holdings(user);
    return new Set([...v.ids.filter(v.free), ...owned, ...claimed]);
  }

  const inTrial = s => s.trialUntil > now();
  /** Whether everything (every style, 1440p) is open to them now. */
  const allOpen = s => !s || s.tester || inTrial(s);

  /** Whether they may use a style (by id) now, as far as the shop goes (hidden ones: see hiddenAllowed). */
  function mayUse(s, id, v = catalog.view()) {
    if (!s || inTrial(s) || !v.known(id) || v.free(id)) return true;
    // A tester keeps every style the shop had when it was launched (all of them, before).
    if (s.tester && (!s.kept || s.kept.has(id))) return true;
    if (s.owned.has(id) || s.claimed.has(id)) return true;
    if (s.supporterUntil && !v.hidden(id) && !v.beta(id)) {
      if (v.status(id) === 'seasonal') return v.claimable(id, now());
      if (v.forSale(id, now()) || s.packStyles.has(id)) return true;
    }
    return false;
  }

  /** Whether they may use this saved card style (see styleAllowed): nothing hidden they don't have, and the shop's say. */
  const cardStyleAllowed = (user, style) => {
    if (!hiddenAllowed(user, style)) return false;
    const s = standing(user);
    return !s || styleAllowed(style, id => mayUse(s, id), catalog.view());
  };

  /**
   * Which styles the app shows this person in its pickers (`cards` in GET /api/shop, shop or not): `hidden`, styles
   * the app has out that the owner hid (not ones they have); `added`, styles of batches that aren't out in the app yet
   * that the owner made available. `all`: they see every style (the owners and admins; hidden ones marked as such),
   * `manage`: they change the catalog (the owners).
   */
  function cards(user) {
    const v = catalog.view();
    const owner = seesAll(user);
    const mine = user && !owner ? holdings(user) : null;
    const has = id => owner || (mine && (mine.owned.has(id) || mine.claimed.has(id)));
    const hidden = [];
    const added = [];
    for (const id of v.ids) {
      const e = v.entry(id);
      // Beta testers' cards show in the pickers only for whoever has them (the owners and admins see them all).
      const held = e.status === 'hidden' || e.status === 'beta';
      if (e.batch == null) {
        if (held && (owner || !has(id))) hidden.push(id);
      } else if (!held || (!owner && has(id))) {
        // Seasonal cards before their window are kept back like hidden ones.
        if (e.status === 'seasonal' && e.from != null && e.from > now() && !has(id)) continue;
        added.push(id);
      }
    }
    for (const id of mine?.owned ?? []) {
      if (isComCard(id) && !v.known(id)) added.push(id);
    }
    return { all: owner, manage: isOwnerNow(user), hidden, added };
  }

  function shape(user) {
    const s = standing(user);
    const t = now();
    const v = catalog.view();
    const owner = seesAll(user);
    const mine = s ?? holdings(user);
    const supporter = s ? s.supporterUntil : supporterUntil(user.id);
    const has = id => mine.owned.has(id) || mine.claimed.has(id);
    const styles = [];
    for (const id of v.ids) {
      const e = v.entry(id);
      const usable = mayUse(s, id, v);
      if (e.status === 'free') {
        if (id !== 'custom') styles.push({ id, state: 'free', usable: true });
      } else if (e.status === 'hidden' || e.status === 'beta') {
        // Not in the shop. Listed (locked) for others only when it's a style their app has out, so apps hide it.
        if (e.status === 'beta' && has(id)) {
          styles.push({ id, state: 'owned', usable: true });
          continue;
        }
        if (owner || e.batch != null) continue;
        styles.push(has(id) ? { id, state: 'owned', usable } : { id, state: 'hidden', usable: false });
      } else if (e.status === 'seasonal') {
        if (!owner && e.from != null && e.from > t && !has(id)) continue;
        styles.push({ id, state: mine.claimed.has(id) ? 'claimed' : inWindow(e, t) ? 'claimable' : 'gone', usable,
          season: e.season ?? null, seasonName: e.seasonName ?? 'Seasonal', until: e.until ?? null, from: e.from ?? null });
      } else {
        // Paid (for sale in its window) or off (not for sale). One for sale, or yours, shows with its price.
        const sale = v.forSale(id, t);
        const state = mine.owned.has(id) ? 'owned' : sale ? 'for-sale' : 'not-for-sale';
        styles.push({ id, state, usable, ...((sale || state === 'owned') && { price: e.price ?? v.prices.style,
          apple: appleProductId('style', id) }), ...(sale && e.until != null && { shopUntil: e.until }) });
      }
    }
    const bundles = [];
    for (const b of v.bundles) {
      const list = v.bundleNow(b.id);
      const owned = list.every(id => mine.owned.has(id)) || mine.bundles?.has(b.id) === true;
      const sale = v.bundleForSale(b.id, t);
      if (!sale && !(owned && !b.removed)) continue;
      bundles.push({ id: b.id, name: b.name, styles: list, price: b.price ?? v.prices.bundle, owned,
        apple: appleProductId('bundle', b.id), ...(sale && b.until != null && { shopUntil: b.until }) });
    }
    return {
      shown: true,
      test: testMode,
      ...(google && !isReviewer(user) && !user.email.endsWith('@guest.test') && { playAccount: google.register(user.id) }),
      ...(paypal && !isReviewer(user) && { paypal: true, paypalTest: paypal.test }),
      ...(stripe && !isReviewer(user) && stripeOn(user) && { stripe: true, stripeTest: stripe.test }),
      admin: isAdmin(user),
      owner: isOwnerNow(user),
      preview: s?.preview ?? null,
      // Older apps use 'member' for Streamer. The two expiry fields are independent, including during a trial.
      status: !s || s.tester ? 'open' : inTrial(s) ? 'trial' : s.memberUntil ? 'member' : supporter ? 'supporter' : 'basic',
      tester: !s || s.tester,
      trialUntil: s && !s.tester ? s.trialUntil : null,
      memberUntil: s ? s.memberUntil : activeUntil(user.id, 'membership'),
      supporterUntil: supporter,
      ...((supporter || supporterOn(user)) && { supporter: { ...SUPPORTER, apple: appleProductId('supporter') } }),
      stream1440: allOpen(s) || Boolean(s.memberUntil),
      noWatermark: noWatermark(user),
      prices: { style: v.prices.style, bundle: v.prices.bundle, membership: PRICES.membership },
      currency: 'EUR',
      styles,
      bundles,
      membership: { ...MEMBERSHIP, apple: appleProductId('membership') },
      cards: cards(user),
      ...beta(user),
    };
  }

  /**
   * The beta testers' free cards (`beta` in GET /api/shop, for them only): { claims (how many each gets), left,
   * claimed (got with a free card), betaOnly (cards for beta testers only: free to claim), unreleased (cards that aren't
   * out: hidden ones and those of batches not out yet), claimable (cards a free card gets them now: any they can't use
   * yet) }. Nothing for anyone else.
   */
  function beta(user) {
    if (!betaTester(user)) return {};
    const v = catalog.view();
    const mine = holdings(user);
    const got = betaHeld(user.id);
    const has = id => mine.owned.has(id) || mine.claimed.has(id);
    const admin = seesAll(user);
    const s = standing(user);
    // Whether they can use it now (hidden and beta cards only if they have them; the shop's say).
    const usableNow = id => !v.hidden(id) && (!s || mayUse(s, id));
    const betaOnly = [];
    const unreleased = [];
    const claimable = [];
    for (const id of v.ids) {
      const status = v.status(id);
      if (status === 'beta') {
        betaOnly.push(id);
        continue;
      }
      // Reaching the division is the only way to its card.
      if (status === 'free' || isDivisionCard(id)) continue;
      if (status === 'hidden') unreleased.push(id);
      // A seasonal card in its season is free to claim in the shop anyway.
      if (v.claimable(id, now())) continue;
      // The owners and admins can use everything: to try the claims, anything they don't have counts.
      if (!has(id) && (admin || !usableNow(id))) claimable.push(id);
    }
    return { beta: { claims: BETA_CLAIMS, left: Math.max(0, BETA_CLAIMS - got.claimed.size), claimed: [...got.claimed],
      betaOnly, owned: betaOnly.filter(has), unreleased, claimable } };
  }

  /** Claims [id] for a beta tester: a beta-only card for free, any other they can't use yet with one of their free cards. */
  function betaClaim(user, id) {
    if (!betaTester(user)) fail(403, 'Only Destinova\'s beta testers can claim free cards.');
    const v = catalog.view();
    if (!v.known(id)) fail(400, 'No such card.');
    if (v.free(id)) fail(400, 'That card is free for everyone.');
    const mine = holdings(user);
    if (mine.owned.has(id) || mine.claimed.has(id)) fail(409, 'That card is already yours.');
    if (v.beta(id)) {
      q.add.run(user.id, 'style', id, 'beta-free', now(), null);
      return;
    }
    if (!beta(user).beta.claimable.includes(id)) fail(409, 'You can already use that card.');
    // One query and one insert, with nothing between them that waits: two claims at once can't both take the last one.
    if (betaHeld(user.id).claimed.size >= BETA_CLAIMS) fail(409, 'You\'ve used all your free cards.');
    q.add.run(user.id, 'style', id, 'beta-claim', now(), null);
  }

  // ---------- Apple ----------
  // Every style and bundle the catalog has (in the shop now or not: a purchase Apple took money for is honoured).
  const storeItem = productId => {
    if (productId === appleProductId('membership')) return { kind: 'membership', item: 'member' };
    if (productId === appleProductId('supporter')) return { kind: 'supporter', item: 'supporter' };
    const v = catalog.view();
    const style = v.ids.find(id => !v.free(id) && appleProductId('style', id) === productId);
    if (style) return { kind: 'style', item: style };
    const bundle = v.bundles.find(b => appleProductId('bundle', b.id) === productId);
    return bundle ? { kind: 'bundle', item: bundle.id } : null;
  };

  const drafts = !testMode && enabled && Object.keys(providers).length
    ? productSync({ db, catalog, providers, productId: appleProductId, now }) : null;
  drafts?.start();
  const google = play && playBilling({ db, play, now, fail, q, itemFor: storeItem, isAdmin, testMode, earnings });
  // An old renewal or refund can arrive after a newer transaction for the same subscription.
  db.exec(`CREATE TABLE IF NOT EXISTS apple_renewals (
    source TEXT, ref TEXT, payment TEXT NOT NULL, until INTEGER NOT NULL,
    PRIMARY KEY (source, ref)) WITHOUT ROWID`);
  const latest = db.prepare('SELECT payment, until FROM apple_renewals WHERE source=? AND ref=?');
  const remember = db.prepare('INSERT OR REPLACE INTO apple_renewals VALUES (?,?,?,?)');

  /**
   * Records one App Store transaction (the payload of its JWS) for [userId] (null: whoever it was recorded for
   * before, or its appAccountToken's account). A refunded or revoked one is taken back; a renewal moves the
   * membership's end. [reversed]: Apple took its refund back, so it counts again. Gives whether anything was recorded.
   */
  function applyApple(tx, userId = null, reversed = false) {
    if (tx.bundleId !== appleBundleId) fail(400, 'That purchase is for another app.');
    if (tx.environment !== 'Production' && tx.environment !== 'Sandbox') fail(400, 'That purchase can\'t be used.');
    const what = storeItem(tx.productId);
    if (!what) return false;
    const source = tx.environment === 'Sandbox' ? 'apple-sandbox' : 'apple';
    const ref = String(tx.originalTransactionId ?? tx.transactionId ?? '');
    if (!ref) return false;
    const token = typeof tx.appAccountToken === 'string' ? tx.appAccountToken.toLowerCase() : null;
    const before = q.byRef.get(source, ref);
    // Bought for another account (the purchase names the account it was for): not yours to use.
    if (userId && token && token !== userId) return false;
    if (before && ((userId && userId !== before.user_id) || (token && token !== before.user_id))) return false;
    const owner = before?.user_id ?? (token && q.userExists.get(token) ? token : null);
    if (!owner) return false;
    // A refunded purchase stays refunded: its receipt from before the refund (which says nothing of it) doesn't bring
    // it back. A membership is noted by the payment refunded, as later payments share its original id.
    if (before && before.kind !== what.kind) return false;
    const recurring = subscription(what.kind);
    const refundKey = recurring ? `${ref}:${tx.transactionId ?? ''}` : ref;
    const renewal = recurring && latest.get(source, ref);
    if (reversed) {
      q.forgetRefund.run(source, refundKey);
      if (source === 'apple') earnings.unrefund('apple', tx.transactionId ?? ref);
    } else if (tx.revocationDate) {
      q.noteRefund.run(source, refundKey, now());
      if (source === 'apple') earnings.refund('apple', tx.transactionId ?? ref, Number(tx.revocationDate) || now());
      if (renewal && renewal.payment !== String(tx.transactionId)) return false;
      if (before) q.remove.run(before.id);
      return Boolean(before);
    }
    if (q.refunded.get(source, refundKey)) return false;
    // Purchases made in Apple's test environment (TestFlight, App Review) cost nothing: on the live shop they count
    // only for the admins and the app review accounts.
    if (source === 'apple-sandbox' && !testMode) {
      const buyer = q.user.get(owner);
      if (!buyer || !(isAdmin(buyer) || isReviewer(buyer))) return false;
    }
    const until = recurring ? Number(tx.expiresDate) || null : null;
    if (recurring) {
      if (!Number.isSafeInteger(until) || !tx.transactionId) return false;
      if (until < Math.max(before?.until ?? 0, renewal?.until ?? 0)) return true;
      remember.run(source, ref, String(tx.transactionId), until);
    }
    // A payment (a renewal is one too): the price Apple reports is in thousandths of its currency.
    if (source === 'apple' && (!before || recurring)) {
      earnings.record({ source: 'apple', payment: tx.transactionId ?? ref, userId: owner, kind: what.kind, item: what.item,
        amount: Number.isFinite(tx.price) ? tx.price / 10 : null, currency: tx.currency ?? 'EUR',
        at: Number(tx.purchaseDate) || now() });
    }
    if (before) {
      if (until && until !== before.until) q.setUntil.run(until, before.id);
    } else {
      q.addRef.run(owner, what.kind, what.item, source, Number(tx.purchaseDate) || now(), until, ref);
    }
    return true;
  }

  const verifyApple = jws => {
    try {
      return verifyAppleJws(jws, { root: appleRoot, at: now() });
    } catch (error) {
      fail(400, error.message);
    }
  };

  function routes(app, { auth, route, limiter, transaction }) {
    const shopUser = req => {
      if (!shown(req.user)) fail(404, 'Not found.');
      return req.user;
    };
    const limit = limiter(120, 3600e3, req => req.user.id);
    const shopNow = user => {
      if (shown(user)) return shape(user);
      const until = supporterUntil(user.id);
      return { shown: false, noWatermark: noWatermark(user), ...(until && { supporterUntil: until }), cards: cards(user), ...beta(user) };
    };
    app.get('/api/shop', auth, route(req => shopNow(req.user)));
    // The owners' earnings (Settings → Statistics → Earnings; earnings.mjs). Owners only, never a review account.
    app.get('/api/admin/earnings', auth, route(req => {
      if (!isOwnerNow(req.user)) fail(403, 'Only the owners see the earnings.');
      const members = db.prepare(`SELECT source, count(DISTINCT user_id) AS n FROM shop_items
        WHERE kind = 'membership' AND until > ? GROUP BY source`).all(now());
      return earnings.report({
        members: Object.fromEntries(members.map(m => [m.source, m.n])),
        supporters: db.prepare(`SELECT count(DISTINCT user_id) AS n FROM shop_items
          WHERE kind = 'supporter' AND until > ? AND source IN ('apple','google','stripe','paypal')`).get(now()).n,
        shopLaunchedAt: launch.on() ? launch.at() : null,
      });
    }));
    // Beta testers: claims a card ({ style }; see beta). Shop or not. Gives what GET /api/shop gives.
    app.post('/api/cards/beta-claim', auth, limit, route(req => {
      betaClaim(req.user, String(req.body?.style ?? ''));
      return shopNow(req.user);
    }));
    // The owner's card catalog (Settings → Admin → Cards; see card-catalog.mjs).
    catalogRoutes(app, { auth, route, limiter, catalog, drafts, fail, isOwner, isAdmin, isReviewer, appleProductId, owners: () => {
      const styles = new Map();
      const bundles = new Map();
      for (const r of q.owners.all()) {
        if (r.kind === 'bundle') bundles.set(r.item, r.n);
        else styles.set(r.item, (styles.get(r.item) ?? 0) + r.n);
      }
      return { styles, bundles };
    } });
    // Claims a seasonal card while its season lasts (free; kept for good).
    app.post('/api/shop/claim', auth, limit, route(req => {
      const user = shopUser(req);
      const id = String(req.body?.style ?? '');
      const v = catalog.view();
      if (v.status(id) !== 'seasonal' || !hiddenAllowed(user, id)) fail(400, 'That card can\'t be claimed.');
      if (!v.claimable(id, now())) fail(410, (v.entry(id).until ?? Infinity) <= now() ? 'That card\'s season is over.' : 'That card can\'t be claimed yet.');
      if (!holdings(user).claimed.has(id)) q.add.run(user.id, 'claim', id, 'free', now(), null);
      return shape(user);
    }));
    const checkout = (source, config) => ({
      config, db, now, fail, auth, limit, route, limiter,
      quote(req) {
        const user = shopUser(req);
        if (isReviewer(user) || user.email.endsWith('@guest.test')) fail(403, 'Use a personal account to buy.');
        // Also protect against older apps and shops left open when card payments were paused.
        if (source === 'stripe' && !stripeOn(user)) fail(403, 'Card payments are paused. Reopen the shop for available payment methods.');
        const { kind, item, price, styles } = req.body;
        const shop = shape(user);
        if (kind === 'membership' && !isMember(user) && price === shop.membership.price)
          return { kind, item: 'member', price, name: '30 days of Streamer' };
        if (kind === 'supporter' && shop.supporter && !shop.supporterUntil && price === SUPPORTER.price)
          return { kind, item: 'supporter', price, name: '30 days of Supporter' };
        if (shop.supporterUntil && (kind === 'style' || kind === 'bundle'))
          fail(409, 'These cards are included with Supporter.');
        if (kind === 'style' && shop.styles.some(s => s.id === item && s.state === 'for-sale' && s.price === price))
          return { kind, item, price, name: 'Card style · ' + item };
        if (kind === 'bundle') {
          const b = shop.bundles.find(b => b.id === item && !b.owned && b.price === price);
          const matches = list => JSON.stringify(list) === JSON.stringify(styles);
          if (b && matches(b.styles)) return { kind, item, price, name: b.name,
            styles: at => matches(catalog.view().bundleStyles(item, at)) };
        }
        fail(409, 'This offer has changed or is already yours. Reopen the shop.');
      },
      grant(order, ref) {
        transaction(() => {
          if (q.refunded.get(source, ref) || q.byRef.get(source, ref)) return;
          const until = subscription(order.kind) ? (activeUntil(order.user_id, order.kind) ?? now()) + MEMBERSHIP_MS : null;
          q.addRef.run(order.user_id, order.kind, order.item, source, order.started, until, ref);
          earnings.record({ source, payment: ref, userId: order.user_id, kind: order.kind, item: order.item,
            amount: order.price, at: now() });
        });
      },
      refund(ref) {
        transaction(() => {
          q.noteRefund.run(source, ref, now());
          earnings.refund(source, ref);
          const row = q.byRef.get(source, ref);
          if (row) q.remove.run(row.id);
        });
      },
    });
    if (stripe) stripeRoutes(app, checkout('stripe', stripe));
    if (paypal) paypalRoutes(app, checkout('paypal', paypal));
    // A pretend purchase (test mode only): the style, bundle or a month of membership is given; no money is taken.
    app.post('/api/shop/test-buy', auth, limit, route(req => {
      const user = shopUser(req);
      if (!testMode) fail(403, 'Test purchases are only on the test site.');
      const kind = String(req.body?.kind ?? '');
      const item = String(req.body?.item ?? '');
      const v = catalog.view();
      if (kind === 'style' && v.forSale(item, now())) q.add.run(user.id, 'style', item, 'test', now(), null);
      else if (kind === 'bundle' && v.bundleForSale(item, now())) q.add.run(user.id, 'bundle', item, 'test', now(), null);
      else if (kind === 'membership') {
        const from = activeUntil(user.id, kind) ?? now();
        q.add.run(user.id, kind, 'member', 'test', now(), from + MEMBERSHIP_MS);
      } else if (kind === 'supporter' && supporterOn(user)) {
        if (supporterUntil(user.id)) fail(409, 'Supporter is already active.');
        q.add.run(user.id, kind, 'supporter', 'test', now(), now() + MEMBERSHIP_MS);
      } else fail(400, 'Nothing like that is for sale.');
      return shape(user);
    }));
    // End just the simulated plan. Gifts and verified purchases have their own end dates.
    for (const kind of ['membership', 'supporter']) {
      app.post('/api/shop/test-end-' + kind, auth, limit, route(req => {
        const user = shopUser(req);
        if (!testMode) fail(403, 'Only on the test site.');
        q.endTest.run(now(), user.id, kind, now());
        return shape(user);
      }));
    }
    // Test mode: forgets your test purchases and claims (beta testers' ones too), to start over.
    app.post('/api/shop/test-reset', auth, limit, route(req => {
      const user = shopUser(req);
      if (!testMode) fail(403, 'Only on the test site.');
      q.clearTest.run(user.id);
      db.prepare("DELETE FROM shop_items WHERE user_id = ? AND kind = 'claim'").run(user.id);
      db.prepare("DELETE FROM shop_items WHERE user_id = ? AND source IN ('beta-claim', 'beta-free')").run(user.id);
      return shape(user);
    }));
    app.post('/api/shop/play', auth, limit, route(async req => {
      const user = shopUser(req);
      if (!google || isReviewer(user) || user.email.endsWith('@guest.test')) fail(403, 'Google Play is unavailable.');
      await google.sync(req.body.token, req.body.subscription === true, user.id);
      return shape(user);
    }));
    // Purchases (and restored ones) from the iPhone app: the JWS StoreKit gave for each.
    app.post('/api/shop/apple', auth, limit, route(req => {
      const user = shopUser(req);
      const list = req.body?.transactions;
      if (!Array.isArray(list) || list.length === 0 || list.length > 100) fail(400, 'Bad request.');
      const recorded = list.map(jws => applyApple(verifyApple(jws), user.id));
      return { ...shape(user), recorded: recorded.every(Boolean) };
    }));
    // Apple's own notices (App Store Server Notifications V2): renewals, refunds, expiries. Set as the server URL
    // for this app in App Store Connect (App Information), for production and sandbox.
    app.post('/api/apple/notifications', route(req => {
      const notice = verifyApple(req.body?.signedPayload);
      const data = notice.data ?? {};
      if (data.bundleId && data.bundleId !== appleBundleId) fail(400, 'That notice is for another app.');
      if (data.signedTransactionInfo) applyApple(verifyApple(data.signedTransactionInfo), null, notice.notificationType === 'REFUND_REVERSED');
      return { ok: true };
    }));
    // Admins: memberships given without payment (for now, while people can't pay everywhere). Any admin gives ({ name:
    // name#1234 or a name only one person has, days: one of GIFT_DAYS, 0 for no end }) or ends them; a paid one stays.
    const admin = req => {
      if (!isAdmin(req.user)) fail(403, 'Admins only.');
    };
    const gifts = () => ({ days: GIFT_DAYS, members: q.gifts.all(now()).map(g => ({ id: g.id, username: g.username,
      until: g.until >= GIFT_FOREVER ? null : g.until })) });
    const byName = input => {
      const name = String(input ?? '').trim().replace(/^@/, '');
      if (!name) fail(400, 'Type their name.');
      let user = db.prepare("SELECT id, username FROM users WHERE username = ? AND id != 'deleted'").get(name);
      if (!user && /^[A-Za-z0-9_.]{2,24}$/.test(name)) {
        const named = db.prepare("SELECT id, username FROM users WHERE username LIKE ? ESCAPE '\\' AND id != 'deleted' LIMIT 2")
          .all(name.replace(/[\\%_]/g, '\\$&') + '#____');
        if (named.length > 1) fail(400, `More than one person is called ${name}. Add their # number (like ${name}#1234).`);
        user = named[0];
      }
      if (!user) fail(404, `Nobody is called ${name}.`);
      return user;
    };
    app.get('/api/admin/memberships', auth, route(req => {
      admin(req);
      return gifts();
    }));
    app.post('/api/admin/memberships', auth, limit, route(req => {
      admin(req);
      const days = Number(req.body?.days);
      if (!GIFT_DAYS.includes(days)) fail(400, 'Pick how long.');
      const user = byName(req.body?.name);
      q.add.run(user.id, 'membership', 'member', 'gift', now(), days === 0 ? GIFT_FOREVER : now() + days * 864e5);
      return gifts();
    }));
    app.delete('/api/admin/memberships/:userId', auth, limit, route(req => {
      admin(req);
      q.endGift.run(now(), req.params.userId, now());
      return gifts();
    }));
    // Admins: the switch that launches the shop for everyone (see createShopLaunch). Off by default; SHOP_EVERYONE=1
    // turns it on too, and then it can't be turned off here. { on, at, by, env, enabled, testers (accounts that keep
    // their styles), styles (how many they keep) }.
    const launchState = () => {
      const r = launch.record();
      const name = id => (id ? q.user.get(id)?.username ?? null : null);
      return { on: r.on, at: r.on ? r.at ?? null : null, by: r.on ? name(r.by) : null, env: launch.env, enabled,
        offAt: r.on ? null : r.offAt ?? null, testers: countTesters(), styles: launch.keptCount() };
    };
    app.get('/api/admin/shop-launch', auth, route(req => {
      admin(req);
      return launchState();
    }));
    app.put('/api/admin/shop-launch', auth, limit, route(req => {
      admin(req);
      // Launching (or hiding) the shop for everyone is the owner's call, not every admin's.
      if (!isOwner(req.user)) fail(403, 'Only the owner can launch or hide the shop.');
      const on = req.body?.on;
      if (typeof on !== 'boolean') fail(400, 'Say on or off.');
      if (on && !enabled) fail(409, 'The shop is turned off on this server (SHOP=0).');
      if (!on && launch.env) fail(409, 'SHOP_EVERYONE=1 is set on this server. Take it out of the server\'s settings to turn the shop off for everyone.');
      launch.set(on, req.user.id);
      return launchState();
    }));
    // Admins: whom they see the shop as ('me', 'trial': a new account's trial starting now, 'expired').
    app.put('/api/shop/preview', auth, limit, route(req => {
      const user = shopUser(req);
      if (!isAdmin(user)) fail(403, 'Admins only.');
      const as = req.body?.as;
      if (!['me', 'trial', 'expired'].includes(as)) fail(400, 'Pick me, trial or expired.');
      q.setPreview.run(as === 'me' ? null : as, as === 'trial' ? now() : null, user.id);
      return shape(user);
    }));
  }

  /** Whether [viewer] may see someone's card in this style (one using a style the owner hid shows them as plain). */
  // Beta testers' cards show on their cards to everyone (only the pickers and the shop keep them for testers); a card
  // a beta tester claimed before it's out shows on their card too ([wearerId]: whose card it is).
  const cardStyleVisibleTo = (viewer, style, wearerId = null) => hiddenAllowed(viewer, style, { beta: false, wearerId });

  return { routes, launch, catalog, earnings, isMember, supporterUntil, shown, standing, seesAll, ownedStyles, cardStyleAllowed, cardStyleVisibleTo, cards, shape, beta, noWatermark, mayStream1440: user => { const s = standing(user); return allOpen(s) || Boolean(s.memberUntil); } };
}
