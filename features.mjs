// Feature switches: a new feature can go out in a live release but only reach some people until the owner turns it on
// for everyone, without a new build or release.
//
// Each switch is declared in FEATURES below (the one place: key, name, description). Its state is kept in the database:
//   'testers'  the owners, Destinova's admins and the people listed for it (the default for a new switch)
//   'everyone' everyone
//   'off'      nobody
// The app gets the keys that are on for the signed-in person (`features` in GET /api/me, and GET /api/features) and
// checks them with Features.on('key') (app/lib/features.dart). A key the app doesn't get is off, so apps from before
// a switch existed, and switches a server doesn't know, are unaffected.
//
// Only an owner (ADMIN_EMAILS, see moderation.mjs isOwner) changes a switch's state or its people; every admin sees the
// list. The app review accounts (Apple, Google, Microsoft; *@review.invalid) are treated like everyone else: they only
// get 'everyone' switches, never 'testers' ones, even when made an admin or listed.

export const STRIPE_CHECKOUT = 'stripe-checkout';
export const SUPPORTER_SUBSCRIPTION = 'supporter-subscription';
export const STOP_TESTERS = 'stop-new-testers';
export const COM_FEATURE = 'com';
export const CREATOR_ALERTS = 'creator-alerts';
export const SERVER_STORIES = 'server-stories';

/**
 * The feature switches, newest last. `key`: what the app checks (lowercase letters, digits and dashes; never reuse
 * one); `name`, `description`: what the owner sees in Settings → Feature switches. Remove a switch (and its check in
 * the app) once its feature is on for everyone for good.
 * @type {{ key: string, name: string, description: string }[]}
 */
export const FEATURES = [
  { key: 'beta-claims', name: 'Beta tester free cards',
    description: 'Testers get 5 free cards of their choice, can look through every '
      + 'card including unreleased ones, and can claim the cards marked "Beta testers only" in Admin → Cards.' },
  { key: 'mirror-recorder', name: 'Phone mirror recorder',
    description: 'Record, save replays and adjust phone volume in Windows mirror windows.' },
  { key: STRIPE_CHECKOUT, name: 'Card payments via Stripe',
    description: 'Allow new card payments on Windows and the website once Stripe approves live charges. '
      + 'PayPal and existing payment confirmations stay available when this is off.' },
  { key: STOP_TESTERS, name: 'Stop adding new testers',
    description: 'Leave off until 0.1.41 is fully released. Existing testers keep their badge and remaining free banners.' },
  { key: COM_FEATURE, name: 'COM (Critical Ops matchmaking)',
    description: 'Live site: who can use the COM server (play, queues, ranks and its chats). Its owner always can; '
      + 'other members see only its update notice. The test site ignores this.' },
  { key: SUPPORTER_SUBSCRIPTION, name: 'Supporter subscription',
    description: 'Offer Supporter in the shop. Current subscribers keep their cards, badge and custom link requests if sales are paused.' },
  { key: SERVER_STORIES, name: 'Post as a server',
    description: 'Let people with Manage Server post stories as their server. All members can watch them for 24 hours.' },
  { key: CREATOR_ALERTS, name: 'YouTube and Twitch alerts',
    description: 'Server owners can post automatically from their account when creators go live or upload videos or Shorts.' },
];

export const FEATURE_STATES = ['off', 'testers', 'everyone'];
const DEFAULT_STATE = 'testers';
const KEY = /^[a-z0-9][a-z0-9-]{0,47}$/;

export function createFeatures({ db, now, fail, isAdmin, isOwner, isReviewer, userByName, transaction, releaseReady, features = FEATURES }) {
  const declared = new Map();
  for (const f of features) {
    if (!KEY.test(f.key ?? '') || declared.has(f.key)) throw new Error(`Bad or repeated feature key: ${f.key}`);
    declared.set(f.key, { key: f.key, name: String(f.name ?? f.key), description: String(f.description ?? '') });
  }
  db.exec(`CREATE TABLE IF NOT EXISTS feature_flags (
    key TEXT PRIMARY KEY,
    state TEXT NOT NULL CHECK (state IN ('off', 'testers', 'everyone')),
    updated_at INTEGER NOT NULL,
    updated_by TEXT
  ) WITHOUT ROWID`);
  db.exec(`CREATE TABLE IF NOT EXISTS feature_flag_people (
    key TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    PRIMARY KEY (key, user_id)
  ) WITHOUT ROWID`);
  db.exec('CREATE INDEX IF NOT EXISTS feature_flag_people_user ON feature_flag_people (user_id)');
  const q = {
    states: db.prepare('SELECT key, state FROM feature_flags'),
    setState: db.prepare(`INSERT INTO feature_flags (key, state, updated_at, updated_by) VALUES (?, ?, ?, ?)
      ON CONFLICT (key) DO UPDATE SET state = excluded.state, updated_at = excluded.updated_at, updated_by = excluded.updated_by`),
    listedFor: db.prepare('SELECT key FROM feature_flag_people WHERE user_id = ?'),
    people: db.prepare(`SELECT p.key, u.id, u.username FROM feature_flag_people p JOIN users u ON u.id = p.user_id
      WHERE u.id != 'deleted' ORDER BY u.username`),
    add: db.prepare('INSERT OR IGNORE INTO feature_flag_people (key, user_id) VALUES (?, ?)'),
    remove: db.prepare('DELETE FROM feature_flag_people WHERE key = ? AND user_id = ?'),
  };

  // The saved transition time is the enrollment cutoff. Seed once so later admin removals survive restarts.
  const enrollment = db.prepare('SELECT state, updated_at FROM feature_flags WHERE key = ?');
  if (declared.has(STOP_TESTERS) && !enrollment.get(STOP_TESTERS)) {
    transaction(() => {
      const seed = db.prepare('INSERT OR IGNORE INTO feature_flags (key, state, updated_at) VALUES (?, ?, ?)');
      if (!seed.run(STOP_TESTERS, 'off', now()).changes) return;
      db.exec(`UPDATE users SET app_tester = 0 WHERE app_tester = -1 AND id != 'deleted'
        AND email NOT LIKE '%.invalid' AND email NOT LIKE '%@guest.test'`);
      // Grant the five picks to all testers once. Later owner changes and previous claims are preserved.
      q.setState.run('beta-claims', 'everyone', now(), null);
    });
  }
  function testersBefore() {
    const row = enrollment.get(STOP_TESTERS);
    return row?.state === 'everyone' ? row.updated_at : Number.MAX_SAFE_INTEGER;
  }

  const statesNow = () => {
    const saved = new Map(q.states.all().map(r => [r.key, r.state]));
    return new Map([...declared.keys()].map(key => [key, saved.get(key) ?? (key === STRIPE_CHECKOUT ? 'off' : DEFAULT_STATE)]));
  };

  /** The keys of the switches that are on for this person. */
  function on(user) {
    if (!user) return [];
    const states = statesNow();
    const reviewer = isReviewer(user);
    const insider = !reviewer && isAdmin(user);
    const listed = reviewer ? new Set() : new Set(q.listedFor.all(user.id).map(r => r.key));
    return [...states].filter(([key, state]) => state === 'everyone' || (state === 'testers' && (insider || listed.has(key))))
      .map(([key]) => key);
  }

  /** Every switch with its state and people, for the admins' list. */
  function list(user) {
    const states = statesNow();
    const people = new Map();
    for (const row of q.people.all()) {
      if (!declared.has(row.key)) continue;
      if (!people.has(row.key)) people.set(row.key, []);
      people.get(row.key).push({ id: row.id, username: row.username });
    }
    return {
      canManage: isOwner(user),
      states: FEATURE_STATES,
      features: [...declared.values()].map(f => ({ ...f, state: states.get(f.key), people: people.get(f.key) ?? [] })),
    };
  }

  function routes(app, { auth, route, limiter }) {
    const adminOnly = req => { if (!isAdmin(req.user)) fail(403, 'Admins only.'); };
    const ownerOnly = req => { if (!isOwner(req.user)) fail(403, 'Only the owners can change feature switches.'); };
    const known = key => { if (!declared.has(key)) fail(404, 'No such feature switch.'); return key; };
    const limit = limiter(120, 600e3, req => req.user.id);

    app.get('/api/features', auth, route(req => ({ features: on(req.user) })));
    app.get('/api/admin/features', auth, route(req => { adminOnly(req); return list(req.user); }));
    app.put('/api/admin/features/:key', auth, limit, route(req => {
      ownerOnly(req);
      const key = known(req.params.key);
      const state = req.body?.state;
      if (!FEATURE_STATES.includes(state)) fail(400, 'The state is off, testers or everyone.');
      if (key === STOP_TESTERS) {
        if (state === 'testers') fail(400, 'Tester enrollment applies to everyone.');
        if (enrollment.get(key).state === state) return list(req.user);
        if (state === 'everyone' && (req.body?.released !== '0.1.41' || !releaseReady(req.user))) {
          fail(409, 'Fully release 0.1.41 before closing tester enrollment.');
        }
      }
      q.setState.run(key, state, now(), req.user.id);
      return list(req.user);
    }));
    app.post('/api/admin/features/:key/people', auth, limit, route(req => {
      ownerOnly(req);
      const key = known(req.params.key);
      if (key === STOP_TESTERS) fail(400, 'Manage individual testers in Admins.');
      const person = userByName(req.body?.name);
      if (isReviewer(person)) fail(400, 'App review accounts only get features that are on for everyone.');
      q.add.run(key, person.id);
      return list(req.user);
    }));
    app.delete('/api/admin/features/:key/people/:userId', auth, limit, route(req => {
      ownerOnly(req);
      q.remove.run(known(req.params.key), req.params.userId);
      return list(req.user);
    }));
  }

  return { on, list, routes, testersBefore, everyone: key => statesNow().get(key) === 'everyone' };
}
