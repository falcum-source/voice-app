// The card catalog: every profile card style the shop knows, and how each is offered. The owner manages it in the app
// (Settings → Admin → Cards; only the owner changes it, admins see it read-only; the routes below): no build, release
// or AI needed, and agents never change it through the API.
//
// Kept in the database (server_keys 'card_catalog', one JSON record), seeded on first run from the constants below
// (what the shop had before it could be edited), so nothing changes for anyone until the owner edits it.
//
// Each style has a status:
//   'hidden'   only the owners and Destinova's admins see and use it (new batches start here); nobody else, not
//              testers or the app review accounts (even if made an admin), unless they already own it
//   'free'     free for everyone
//   'paid'     for sale at its own price (euro cents), while its shop window lasts (from / until, both optional)
//   'seasonal' free to claim while its window lasts (until is required), kept for good once claimed
//   'off'      not for sale: whoever owns it keeps it, nobody else gets it
//   'beta'     beta testers only: a thank-you the app's testers claim for free (shop.mjs, the 'beta-claims' feature
//              switch); never sold, never shown to anyone else in the pickers or the shop. Others see it on a tester's
//              card; whoever claimed it keeps it whatever the owner changes later
// Bundles: a name, the exact styles in it (nothing random), a price and a shop window. A bundle's styles are kept per
// version: someone who bought it keeps what was in it when they bought it, whatever the owner changes later. A removed
// bundle is only taken out of the shop (its id is never reused: App Store products are named after it).
//
// The app tells the server which styles it has (PUT /api/admin/cards/registry, sent by the owners' apps): a style the
// catalog doesn't know yet is added as 'free' (as every unknown style was before) or, from a batch that isn't out yet
// (card_upcoming_<batch>.dart in the app), as 'hidden'. A style the catalog doesn't know at all is left alone.

/** Prices in euro cents: what a new paid style or bundle costs unless the owner says otherwise, and the membership. */
export const PRICES = { style: 99, bundle: 299, membership: 399 };

/** Free for everyone: the plain card, the banner colour, your own gradient and the simple gradients. */
export const FREE_STYLES = ['plain', 'banner', 'custom', 'midnight', 'sunset', 'ocean', 'forest'];

/** Paid styles (each PRICES.style), with the effect each brings (for cards put together in the Customise menu). */
export const PAID_STYLES = {
  sakura: null, gold: null, neon: null, holo: null, ember: null, aurora: null, storm: 'lightning', smoke: 'smoke',
  inferno: 'fire', waves: 'water', dice: 'dice', jackpot: 'slots', 'royal-flush': 'cards', roulette: 'roulette',
  shootout: 'bullets', pixel: 'pixels',
};

/** Bundles of 5 paid styles (each PRICES.bundle). What's in one is fixed and shown: never anything random. */
export const BUNDLES = [
  { id: 'glow', name: 'Glow pack', styles: ['gold', 'neon', 'holo', 'ember', 'aurora'] },
  { id: 'casino', name: 'Casino pack', styles: ['dice', 'jackpot', 'royal-flush', 'roulette', 'shootout'] },
  { id: 'elements', name: 'Elements pack', styles: ['storm', 'smoke', 'inferno', 'waves', 'sakura'] },
];

/**
 * Seasonal cards: free to claim until `until`, kept for good once claimed; not claimable (or for sale) after that.
 * Each style with the effect it brings.
 */
export const SEASONS = [
  {
    id: 'winter-2026', name: 'Winter', until: Date.parse('2027-02-01T00:00:00+01:00'),
    styles: { christmas: 'lights', evergreen: 'snow', 'candy-cane': null, gingerbread: 'lights', snowfall: 'snow', frost: 'snow' },
  },
];

export const STATUSES = ['hidden', 'free', 'paid', 'seasonal', 'off', 'beta'];

/** Effects that have no style of their own, with the effect whose styles unlock them. */
export const UNLOCKED_BY = { inksmoke: 'smoke' };

const STYLE_ID = /^[a-z0-9][a-z0-9-]{0,47}$/;
const BATCH = /^[A-Za-z0-9][A-Za-z0-9 _-]{0,39}$/;
const DECOR = /^[A-Za-z][A-Za-z0-9]{0,47}$/;
const MAX_PRICE = 99_99;

/** The catalog as it was before it could be edited (see the constants above). */
export function seedCatalog() {
  const styles = {};
  for (const id of FREE_STYLES) styles[id] = { status: 'free' };
  for (const [id, decor] of Object.entries(PAID_STYLES)) styles[id] = { status: 'paid', price: PRICES.style, ...(decor && { decor }) };
  for (const season of SEASONS) {
    for (const [id, decor] of Object.entries(season.styles)) {
      styles[id] = { status: 'seasonal', season: season.id, seasonName: season.name, until: season.until, ...(decor && { decor }) };
    }
  }
  return {
    v: 1,
    prices: { style: PRICES.style, bundle: PRICES.bundle },
    styles,
    bundles: BUNDLES.map(b => ({ id: b.id, name: b.name, price: PRICES.bundle, versions: [{ at: 0, styles: [...b.styles] }] })),
    // The effects the app's Customise menu lists for everyone (sent with the registry); null: not sent yet.
    effects: null,
  };
}

/** Whether `at` is inside an item's shop window ({ from, until }, both optional). */
export const inWindow = (item, at) => (item.from == null || item.from <= at) && (item.until == null || item.until > at);

/** The questions the shop asks of a catalog record (see seedCatalog). */
export function catalogView(data) {
  const styles = data.styles ?? {};
  const bundles = data.bundles ?? [];
  const entry = id => (Object.hasOwn(styles, id) ? styles[id] : undefined);
  const status = id => entry(id)?.status ?? null;
  const ids = Object.keys(styles);
  const carriers = new Map();
  for (const id of ids) {
    const decor = styles[id].decor;
    if (!decor) continue;
    if (!carriers.has(decor)) carriers.set(decor, []);
    carriers.get(decor).push(id);
  }
  const publicEffects = Array.isArray(data.effects) ? new Set(data.effects) : null;
  const bundle = id => bundles.find(b => b.id === id);
  return {
    data,
    ids,
    prices: { ...PRICES, ...data.prices },
    entry,
    status,
    /** Whether the shop knows the style (and so may hold it back). Others (from a newer app) are left alone. */
    known: id => entry(id) !== undefined,
    free: id => status(id) === 'free',
    hidden: id => status(id) === 'hidden',
    /** Beta testers only (see STATUSES). */
    beta: id => status(id) === 'beta',
    decorOf: id => entry(id)?.decor ?? null,
    /** The styles that bring an effect: those anyone may see, and the hidden ones. */
    carriers: effect => {
      const all = carriers.get(effect) ?? [];
      return { shown: all.filter(id => status(id) !== 'hidden'), hidden: all.filter(id => status(id) === 'hidden') };
    },
    /** Whether the app's Customise menu lists the effect for everyone (unknown until an owner's app sent its list). */
    publicEffect: effect => publicEffects === null || publicEffects.has(effect),
    forSale: (id, at) => status(id) === 'paid' && inWindow(entry(id), at),
    claimable: (id, at) => status(id) === 'seasonal' && inWindow(entry(id), at),
    bundle,
    bundles,
    /** The styles in a bundle for someone who bought it at `at`: what it held then. */
    bundleStyles: (id, at = Infinity) => {
      const versions = bundle(id)?.versions ?? [];
      let pick = versions[0];
      for (const v of versions) if (v.at <= at) pick = v;
      return pick?.styles ?? [];
    },
    /** A bundle's styles now. */
    bundleNow: id => bundle(id)?.versions?.at(-1)?.styles ?? [],
    bundleForSale: (id, at) => {
      const b = bundle(id);
      return Boolean(b) && !b.removed && inWindow(b, at);
    },
  };
}

/** The catalog as it was seeded, for code that has no database (tests of styleAllowed). */
export const SEED_VIEW = catalogView(seedCatalog());

/**
 * The catalog kept in the database. Read each time (cached while unchanged), so every server process on the same data
 * agrees and an edit applies at once.
 */
export function createCatalog({ db, now }) {
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  const get = db.prepare("SELECT value FROM server_keys WHERE name = 'card_catalog'");
  const put = db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('card_catalog', ?)");
  db.prepare("INSERT OR IGNORE INTO server_keys (name, value) VALUES ('card_catalog', ?)").run(JSON.stringify(seedCatalog()));
  let raw = null;
  let view = SEED_VIEW;
  const read = () => {
    const value = get.get()?.value ?? null;
    if (value !== raw) {
      raw = value;
      try {
        const data = JSON.parse(value);
        view = data && typeof data === 'object' && data.styles ? catalogView(data) : SEED_VIEW;
      } catch {
        view = SEED_VIEW;
      }
    }
    return view;
  };
  /** Changes the record (a copy of it) with `change` and saves it. */
  const edit = change => {
    const data = structuredClone(read().data);
    change(data);
    put.run(JSON.stringify(data));
    return read();
  };
  return { view: read, edit, now };
}

/**
 * The owners' routes (Settings → Admin → Cards). Only an owner (ADMIN_EMAILS) changes anything; Destinova's admins
 * may look (read-only). Never the app review accounts, even if made an admin.
 */
export function catalogRoutes(app, { auth, route, limiter, catalog, drafts, fail, isOwner, isAdmin = () => false, isReviewer, owners,
  appleProductId }) {
  const ownerOnly = req => {
    if (!isOwner(req.user) || isReviewer(req.user)) fail(403, 'Only the owner manages the cards.');
  };
  // Destinova's admins see the catalog (read-only), never a review account.
  const canLook = req => {
    if (!(isOwner(req.user) || isAdmin(req.user)) || isReviewer(req.user)) fail(403, 'Only the owner and admins see the cards.');
  };
  const limit = limiter(600, 600e3, req => req.user.id);
  const time = (value, what) => {
    if (value == null || value === '') return null;
    const n = Number(value);
    if (!Number.isFinite(n) || n < 0 || n > 4102444800000) fail(400, `The ${what} date isn't right.`);
    return Math.round(n);
  };
  const price = (value, fallback) => {
    if (value == null || value === '') return fallback;
    const n = Number(value);
    if (!Number.isInteger(n) || n < 1 || n > MAX_PRICE) fail(400, 'The price is in cents, from 1 to 9999.');
    return n;
  };
  const window = (body, item) => {
    const from = 'from' in body ? time(body.from, 'start') : item.from ?? null;
    const until = 'until' in body ? time(body.until, 'end') : item.until ?? null;
    if (from != null && until != null && until <= from) fail(400, 'The shop window ends before it starts.');
    return { from, until };
  };
  const put = (target, key, value) => {
    if (value == null) delete target[key];
    else target[key] = value;
  };

  const shape = req => {
    const v = catalog.view();
    const t = catalog.now();
    const counts = owners();
    const inBundles = id => v.bundles.filter(b => !b.removed && v.bundleNow(b.id).includes(id)).map(b => b.id);
    return {
      canManage: isOwner(req.user) && !isReviewer(req.user),
      now: t,
      statuses: STATUSES,
      ...(drafts && isOwner(req.user) && { storeDrafts: drafts.status() }),
      prices: v.prices,
      styles: v.ids.map(id => {
        const e = v.entry(id);
        return { id, status: e.status, price: e.status === 'paid' ? e.price ?? v.prices.style : null, from: e.from ?? null,
          until: e.until ?? null, seasonName: e.seasonName ?? null, batch: e.batch ?? null, decor: e.decor ?? null,
          bundles: inBundles(id), owners: counts.styles.get(id) ?? 0,
          apple: e.status === 'paid' || e.status === 'off' ? appleProductId('style', id) : null,
          forSale: v.forSale(id, t), claimable: v.claimable(id, t) };
      }),
      bundles: v.bundles.map(b => ({ id: b.id, name: b.name, styles: v.bundleNow(b.id), price: b.price ?? v.prices.bundle,
        from: b.from ?? null, until: b.until ?? null, removed: b.removed === true, owners: counts.bundles.get(b.id) ?? 0,
        apple: appleProductId('bundle', b.id), forSale: v.bundleForSale(b.id, t) })),
    };
  };

  app.get('/api/admin/cards', auth, route(req => {
    canLook(req);
    return shape(req);
  }));

  // The styles the owner's app has ({ styles: [{ id, batch (null: out; else the batch's name), decor }], effects: the
  // effects its Customise menu lists for everyone }). New ones are added (a batch's as hidden); known ones get their
  // batch and effect from the app, their status stays.
  app.put('/api/admin/cards/registry', auth, limit, route(req => {
    ownerOnly(req);
    const list = req.body?.styles;
    if (!Array.isArray(list) || list.length > 5000) fail(400, 'Bad request.');
    const effects = req.body?.effects;
    if (effects != null && (!Array.isArray(effects) || effects.length > 500 || !effects.every(e => typeof e === 'string' && DECOR.test(e)))) {
      fail(400, 'Bad request.');
    }
    const seen = list.map(s => {
      const id = String(s?.id ?? '');
      const batch = s?.batch == null ? null : String(s.batch);
      const decor = s?.decor == null || s.decor === 'none' ? null : String(s.decor);
      if (!STYLE_ID.test(id) || (batch !== null && !BATCH.test(batch)) || (decor !== null && !DECOR.test(decor))) fail(400, 'Bad request.');
      return { id, batch, decor };
    });
    catalog.edit(data => {
      for (const { id, batch, decor } of seen) {
        const e = Object.hasOwn(data.styles, id) ? data.styles[id] : (data.styles[id] = { status: batch ? 'hidden' : 'free' });
        put(e, 'batch', batch);
        put(e, 'decor', decor);
      }
      if (effects) data.effects = [...new Set(effects)].sort();
    });
    return shape(req);
  }));

  // One style: { status, price (cents, paid), from, until (ms; a seasonal card needs until), seasonName }.
  app.put('/api/admin/cards/styles/:id', auth, limit, route(req => {
    ownerOnly(req);
    const id = req.params.id;
    const body = req.body ?? {};
    const was = catalog.view().entry(id);
    if (!was) fail(404, 'No such card.');
    const status = body.status ?? was.status;
    if (!STATUSES.includes(status)) fail(400, 'The status is hidden, free, paid, seasonal, off or beta.');
    const { from, until } = window(body, was);
    const next = { status, ...(was.decor && { decor: was.decor }), ...(was.batch && { batch: was.batch }) };
    if (status === 'paid' || status === 'off') {
      next.price = price(body.price, was.price ?? catalog.view().prices.style);
    }
    if (status === 'paid' || status === 'seasonal') {
      put(next, 'from', from);
      put(next, 'until', until);
    }
    if (status === 'seasonal') {
      if (until == null) fail(400, 'A seasonal card needs a date until which it can be claimed.');
      const name = String(body.seasonName ?? was.seasonName ?? '').trim().slice(0, 40) || 'Seasonal';
      next.seasonName = name;
      next.season = was.seasonName === name && was.season ? was.season
        : `${name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'season'}-${new Date(until).getUTCFullYear()}`;
    }
    catalog.edit(data => { data.styles[id] = next; });
    return shape(req);
  }));

  const bundleStyles = list => {
    if (!Array.isArray(list) || list.length < 1 || list.length > 30) fail(400, 'A bundle has 1 to 30 styles.');
    const v = catalog.view();
    const ids = [...new Set(list.map(String))];
    for (const id of ids) {
      if (!v.known(id)) fail(400, `No such card: ${id}.`);
      if (v.free(id)) fail(400, 'Free cards can\'t be in a bundle.');
      if (v.beta(id)) fail(400, 'Beta testers\' cards can\'t be in a bundle.');
    }
    return ids;
  };
  const bundleName = value => {
    const name = String(value ?? '').trim().slice(0, 40);
    if (!name) fail(400, 'Give the bundle a name.');
    return name;
  };

  // A new bundle: { name, styles, price, from, until }. Its id comes from its name and is never used again.
  app.post('/api/admin/cards/bundles', auth, limit, route(req => {
    ownerOnly(req);
    const body = req.body ?? {};
    const name = bundleName(body.name);
    const styles = bundleStyles(body.styles);
    const { from, until } = window(body, {});
    const cost = price(body.price, catalog.view().prices.bundle);
    catalog.edit(data => {
      const base = name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 30) || 'bundle';
      let id = base;
      for (let n = 2; data.bundles.some(b => b.id === id); n++) id = `${base}-${n}`;
      const b = { id, name, price: cost, versions: [{ at: catalog.now(), styles }] };
      put(b, 'from', from);
      put(b, 'until', until);
      data.bundles.push(b);
    });
    return shape(req);
  }));

  // Changes a bundle (any of name, styles, price, from, until, removed). New styles are a new version: whoever bought it
  // before keeps what it had then.
  app.put('/api/admin/cards/bundles/:id', auth, limit, route(req => {
    ownerOnly(req);
    const body = req.body ?? {};
    const was = catalog.view().bundle(req.params.id);
    if (!was) fail(404, 'No such bundle.');
    const name = 'name' in body ? bundleName(body.name) : was.name;
    const styles = 'styles' in body ? bundleStyles(body.styles) : null;
    const { from, until } = window(body, was);
    const cost = 'price' in body ? price(body.price, was.price) : was.price;
    if ('removed' in body && typeof body.removed !== 'boolean') fail(400, 'Bad request.');
    catalog.edit(data => {
      const b = data.bundles.find(x => x.id === was.id);
      b.name = name;
      b.price = cost;
      put(b, 'from', from);
      put(b, 'until', until);
      if ('removed' in body) put(b, 'removed', body.removed || null);
      const last = b.versions.at(-1)?.styles ?? [];
      if (styles && (styles.length !== last.length || styles.some((s, i) => s !== last[i]))) {
        b.versions.push({ at: Math.max(catalog.now(), (b.versions.at(-1)?.at ?? 0) + 1), styles });
      }
    });
    return shape(req);
  }));

  // Takes a bundle out of the shop (kept for whoever bought it; its id isn't used again).
  app.delete('/api/admin/cards/bundles/:id', auth, limit, route(req => {
    ownerOnly(req);
    if (!catalog.view().bundle(req.params.id)) fail(404, 'No such bundle.');
    catalog.edit(data => { data.bundles.find(x => x.id === req.params.id).removed = true; });
    return shape(req);
  }));
}
