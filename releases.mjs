// Held releases: a live release first reaches only the owners, Destinova's admins and people the owner lists, until an
// owner greenlights it for everyone (Settings → Admin → Releases). Nothing new needs building to greenlight.
//
// What is held, per platform:
//   - The Windows and Android app updates. A live release doesn't touch the site's downloads (web/downloads: the apps,
//     latest.json) any more: the deploy puts the new build on GitHub under its own name and records it in
//     held-apps.json (next to the server, not served). The server answers /downloads/latest.json itself: the owners,
//     admins and listed people get the newest build; everyone else (and apps that don't say who they are, which is
//     every app from before this) the last greenlit one. latest.json on disk is the starting point: the build that was
//     out for everyone before releases were held, or after an app_tag rollback (which is never held).
//   - The update notes' posts in the Updates channels (web, windows, android, ios). An entry the deploy marked `held`
//     (update-builds.json, see .github/update-build.mjs) is posted, but only shown to those people, until its platform
//     is greenlit; then the post is put out again as new, for everyone, with the usual notification (chat.mjs).
// Greenlighting a platform records its newest build and notes (release_greenlights); a newer live release is held
// again. Only an owner (ADMIN_EMAILS, see moderation.mjs isOwner) greenlights or changes the people; every admin sees
// the state. The app review accounts (*@review.invalid) are never offered a held build nor shown held notes, even when
// made an admin or listed.
//
// What can't be held: the website and the server go live for everyone on release (use feature switches,
// features.mjs, for new web or server features); the iPhone goes through TestFlight and the App Store, which the owner
// releases there (only its update post is held here); the Microsoft Store and Google Play copies update through their
// stores.

export const RELEASE_PLATFORMS = ['web', 'windows', 'android', 'ios'];
const APP_PLATFORMS = ['windows', 'android'];
const NAMES = { web: 'Website', windows: 'Windows', android: 'Android', ios: 'iOS' };
const SHA = /^[a-f0-9]{64}$/i;

// One app build as the apps read it: { version, name, build, url, sha256 } (version: the 0.1.<build> older apps compare).
function appEntry(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const { version, name, build, url, sha256 } = raw;
  if (typeof url !== 'string' || !url.trim() || typeof sha256 !== 'string' || !SHA.test(sha256)) return null;
  if (build != null && !(Number.isSafeInteger(build) && build > 0)) return null;
  return { ...(typeof version === 'string' && { version }), ...(typeof name === 'string' && { name }),
    ...(build != null && { build }), url, sha256: sha256.toLowerCase() };
}
// The build on disk (latest.json) for a platform: the top level is the Windows app's, `android` Android's.
function staticEntry(manifest, platform) {
  if (!manifest || typeof manifest !== 'object') return null;
  if (platform === 'android') return appEntry(manifest.android);
  const windows = manifest.windows;
  return windows && appEntry({ version: manifest.version, name: manifest.name, build: manifest.build, url: windows.url, sha256: windows.sha256 });
}
const buildOf = entry => entry?.build ?? 0;

export function createReleases({ db, now, fail, isAdmin, isOwner, isReviewer, userByName, heldApps = () => null,
  updateNotes = () => null, staticManifest = () => null, onGreenlight = () => {} }) {
  db.exec(`CREATE TABLE IF NOT EXISTS release_greenlights (
    platform TEXT PRIMARY KEY,
    build INTEGER,
    notes_id TEXT,
    entry TEXT,
    at INTEGER NOT NULL,
    by_user TEXT
  ) WITHOUT ROWID`);
  db.exec(`CREATE TABLE IF NOT EXISTS release_people (
    platform TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    PRIMARY KEY (platform, user_id)
  ) WITHOUT ROWID`);
  const q = {
    greenlit: db.prepare('SELECT * FROM release_greenlights WHERE platform = ?'),
    greenlight: db.prepare(`INSERT INTO release_greenlights (platform, build, notes_id, entry, at, by_user) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT (platform) DO UPDATE SET build = coalesce(excluded.build, build), notes_id = coalesce(excluded.notes_id, notes_id),
        entry = coalesce(excluded.entry, entry), at = excluded.at, by_user = excluded.by_user`),
    listed: db.prepare('SELECT 1 FROM release_people WHERE platform = ? AND user_id = ?'),
    people: db.prepare(`SELECT p.platform, u.id, u.username FROM release_people p JOIN users u ON u.id = p.user_id
      WHERE u.id != 'deleted' ORDER BY u.username`),
    add: db.prepare('INSERT OR IGNORE INTO release_people (platform, user_id) VALUES (?, ?)'),
    remove: db.prepare('DELETE FROM release_people WHERE platform = ? AND user_id = ?'),
  };

  const greenlit = platform => q.greenlit.get(platform) ?? null;
  const greenlitEntry = platform => {
    try { return appEntry(JSON.parse(greenlit(platform)?.entry ?? 'null')); } catch { return null; }
  };
  const held = () => { try { return heldApps() ?? {}; } catch { return {}; } };
  const notesList = () => {
    const current = updateNotes();
    return (Array.isArray(current) ? current : [current]).filter(n => n?.id && n.text);
  };

  /** Whether [user] gets held builds and notes of [platform]: owners, admins and listed people; never a reviewer. */
  function insider(user, platform) {
    if (!user || isReviewer(user)) return false;
    return isAdmin(user) || Boolean(platform && q.listed.get(platform, user.id));
  }

  /** The build everyone is offered: the newest of the one on disk and the one last greenlit. */
  function publicEntry(platform) {
    const disk = staticEntry(staticManifest(), platform);
    const lit = greenlitEntry(platform);
    return lit && buildOf(lit) > buildOf(disk) ? lit : disk;
  }
  /** The newest live build of an app, if it's newer than what everyone is offered (it's held). */
  function heldEntry(platform) {
    const entry = appEntry(held()[platform]);
    return entry && buildOf(entry) > buildOf(publicEntry(platform)) ? entry : null;
  }

  /** Whether an update-notes entry (see server.mjs) is still held: the deploy marked it, and its platform hasn't been
   * greenlit with these notes or a build as new as the entry's. */
  function notesHeld(notes) {
    if (!notes?.held || !notes.platform) return false;
    const row = greenlit(notes.platform);
    if (!row) return true;
    if (row.notes_id === notes.id) return false;
    return !(Number.isSafeInteger(notes.build) && row.build != null && row.build >= notes.build);
  }

  /** The newest build of [platform] that's out for everyone, going by its greenlight and its notes; 0 when not known. */
  function greenlitBuild(platform) {
    const out = notesList().filter(n => n.platform === platform && !notesHeld(n)).map(buildOf);
    return Math.max(0, greenlit(platform)?.build ?? 0, ...out);
  }

  /** Whether anything is held now or was ever greenlit: the server then answers /downloads/latest.json itself. */
  const managed = () => APP_PLATFORMS.some(p => appEntry(held()[p]) || greenlit(p));

  /** latest.json for [user] (null: signed out or an app that doesn't say), or null when the server doesn't manage it. */
  function manifest(user) {
    if (!managed()) return null;
    const base = staticManifest();
    const out = base && typeof base === 'object' ? { ...base } : {};
    for (const platform of APP_PLATFORMS) {
      const entry = (insider(user, platform) && heldEntry(platform)) || publicEntry(platform);
      if (!entry) continue;
      if (platform === 'windows') {
        Object.assign(out, { version: entry.version, name: entry.name, build: entry.build, windows: { url: entry.url, sha256: entry.sha256 } });
      } else {
        out.android = entry;
      }
    }
    return out;
  }

  /** The download everyone gets from the site's own link (/downloads/…) when it's one greenlit after the copy on disk. */
  function greenlitDownload(platform) {
    const disk = staticEntry(staticManifest(), platform);
    const lit = greenlitEntry(platform);
    return lit && buildOf(lit) > buildOf(disk) && /^https:\/\//.test(lit.url) ? lit.url : null;
  }

  /** Each platform's newest live build and notes, held or out for everyone, for the admins' Releases page. */
  function state(user) {
    const notes = new Map(notesList().filter(n => n.platform).map(n => [n.platform, n]));
    const people = new Map(RELEASE_PLATFORMS.map(p => [p, []]));
    for (const row of q.people.all()) people.get(row.platform)?.push({ id: row.id, username: row.username });
    return {
      canManage: isOwner(user),
      platforms: RELEASE_PLATFORMS.map(platform => {
        const n = notes.get(platform);
        const app = APP_PLATFORMS.includes(platform) ? heldEntry(platform) : null;
        const out = APP_PLATFORMS.includes(platform) ? publicEntry(platform) : null;
        const notesAreHeld = notesHeld(n);
        const row = greenlit(platform);
        return {
          platform, name: NAMES[platform],
          held: Boolean(app || notesAreHeld),
          // The newest build, if it's held (with its download, for trying it before the apps are offered it).
          build: app && { build: app.build ?? null, name: app.name ?? app.version ?? null, url: app.url },
          // What everyone is offered now.
          released: out && { build: out.build ?? null, name: out.name ?? out.version ?? null },
          notes: n ? { id: n.id, version: n.version ?? null, held: notesAreHeld, text: n.text } : null,
          greenlitAt: row?.at ?? null,
          people: people.get(platform),
        };
      }),
    };
  }

  function routes(app, { auth, route, limiter }) {
    const adminOnly = req => { if (!isAdmin(req.user)) fail(403, 'Admins only.'); };
    const ownerOnly = req => { if (!isOwner(req.user)) fail(403, 'Only the owners can release updates to everyone.'); };
    const known = platform => { if (!RELEASE_PLATFORMS.includes(platform)) fail(404, 'No such platform.'); return platform; };
    const limit = limiter(60, 600e3, req => req.user.id);

    app.get('/api/admin/releases', auth, route(req => { adminOnly(req); return state(req.user); }));
    // Greenlights a platform's newest build and notes for everyone. The body says what the owner saw (`build`,
    // `notesId`): if a newer release came in meanwhile, nothing changes and they're asked to look again.
    app.post('/api/admin/releases/:platform/greenlight', auth, limit, route(req => {
      ownerOnly(req);
      const platform = known(req.params.platform);
      const now_ = state(req.user).platforms.find(p => p.platform === platform);
      if (!now_.held) fail(400, `${NAMES[platform]} has nothing held.`);
      const build = now_.build?.build ?? null;
      const notesId = now_.notes?.held ? now_.notes.id : null;
      if ((req.body?.build ?? null) !== build || (req.body?.notesId ?? null) !== (now_.notes?.id ?? null)) {
        fail(409, 'A newer release came in meanwhile. Look again before releasing it.');
      }
      const entry = APP_PLATFORMS.includes(platform) ? heldEntry(platform) : null;
      const notes = notesList().find(n => n.platform === platform);
      const litBuild = entry?.build ?? (Number.isSafeInteger(notes?.build) ? notes.build : null);
      q.greenlight.run(platform, litBuild, notesId ?? notes?.id ?? null, entry ? JSON.stringify(entry) : null, now(), req.user.id);
      onGreenlight(platform);
      return state(req.user);
    }));
    app.post('/api/admin/releases/:platform/people', auth, limit, route(req => {
      ownerOnly(req);
      const platform = known(req.params.platform);
      const person = userByName(req.body?.name);
      if (isReviewer(person)) fail(400, 'App review accounts only get updates that are out for everyone.');
      q.add.run(platform, person.id);
      return state(req.user);
    }));
    app.delete('/api/admin/releases/:platform/people/:userId', auth, limit, route(req => {
      ownerOnly(req);
      q.remove.run(known(req.params.platform), req.params.userId);
      return state(req.user);
    }));
  }

  return { insider, notesHeld, manifest, greenlitDownload, greenlitBuild, state, routes };
}
