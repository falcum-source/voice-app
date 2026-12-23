// Push notifications for the iPhone app, through Apple (APNs). The app can't keep a connection open in the background
// (iOS freezes it a few seconds after you leave it), so without these nothing tells you about a DM or a mention while
// it's closed. The app sends its device token (POST /api/me/push) once you allow notifications; a new DM or group chat
// message, or an @mention of you or a reply to you in a server, is then sent to each of your iPhones, as you chose in
// Settings → Notifications (each kind's "Notification", muted servers, Do not disturb). While the app is open in
// front it doesn't show them (it tells you itself).
//
// Reading a chat on another device (the PC app, the website, another iPhone or iPad) takes its pushes out of
// Notification Centre again: the server sends the iPhone a push iOS doesn't show (`read`), which wakes the app for a
// moment to remove them (AppDelegate.swift).
//
// Off unless APNS_KEY_ID, APNS_TEAM_ID and the key (APNS_KEY_FILE: the .p8 file from Apple's developer site, or
// APNS_KEY: its text) are set. The token is kept with the sign-in it came with, so signing out stops them.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import http2 from 'node:http2';

const HOSTS = { production: 'https://api.push.apple.com', sandbox: 'https://api.sandbox.push.apple.com' };

/// Sends to Apple: `send(token, sandbox, payload, headers)` → { status, reason }. Off (null) without a key.
export function apnsSender({ keyId, teamId, key, keyFile, topic = 'com.destinovacall.app', connect = http2.connect, timeoutMs = 15e3 } = {}) {
  keyId = keyId?.trim();
  teamId = teamId?.trim();
  let pem = key?.trim();
  if (!pem && keyFile?.trim()) {
    try { pem = readFileSync(keyFile.trim(), 'utf8'); } catch (error) { console.error('APNS_KEY_FILE:', error.message); }
  }
  if (!keyId || !teamId || !pem) return null;
  // A key pasted on one line (\n written out) still reads.
  const privateKey = createPrivateKey(pem.replace(/\\n/g, '\n'));
  const b64 = value => Buffer.from(typeof value === 'string' ? value : JSON.stringify(value)).toString('base64url');
  let jwt = null;
  let jwtAt = 0;
  // Apple wants a new one at most every 20 minutes and at least every hour.
  const bearer = () => {
    if (!jwt || Date.now() - jwtAt > 40 * 60e3) {
      jwtAt = Date.now();
      const head = `${b64({ alg: 'ES256', kid: keyId })}.${b64({ iss: teamId, iat: Math.floor(jwtAt / 1000) })}`;
      jwt = `${head}.${sign('sha256', Buffer.from(head), { key: privateKey, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
    }
    return jwt;
  };
  const sessions = {};
  const session = host => {
    let s = sessions[host];
    if (!s || s.closed || s.destroyed) {
      s = sessions[host] = connect(host);
      s.on('error', () => { if (sessions[host] === s) delete sessions[host]; });
      s.on('goaway', () => { if (sessions[host] === s) delete sessions[host]; });
      s.unref?.();
    }
    return s;
  };
  return {
    send: (token, sandbox, payload, headers = {}) => new Promise(resolve => {
      const host = sandbox ? HOSTS.sandbox : HOSTS.production;
      let s, req;
      try {
        s = session(host);
        req = s.request({
          ':method': 'POST', ':path': `/3/device/${token}`, authorization: `bearer ${bearer()}`,
          'apns-topic': topic, 'apns-push-type': 'alert', 'apns-priority': '10', ...headers,
        });
      } catch (error) {
        resolve({ status: 0, reason: error.message });
        return;
      }
      let status = 0;
      let body = '';
      // No answer: the connection may have died without a word, and would swallow every push after this one too. The
      // next push opens a new one.
      req.setTimeout(timeoutMs, () => {
        if (sessions[host] === s) delete sessions[host];
        resolve({ status: 0, reason: 'No answer from Apple' });
        req.close();
        s.close();
      });
      req.on('response', h => { status = h[':status']; });
      req.on('data', chunk => { body += chunk; });
      req.on('end', () => {
        let reason = null;
        try { reason = body ? JSON.parse(body).reason : null; } catch {}
        resolve({ status, reason });
      });
      req.on('error', error => resolve({ status: 0, reason: error.message }));
      req.end(JSON.stringify(payload));
    }),
  };
}

// alert: the owners' own warnings about the server (size-alerts.mjs). match: COM found you a match (com.mjs).
const KINDS = ['dm', 'groupChat', 'mention', 'reply', 'alert', 'match'];

/// The tokens, the routes the app uses, and `tell` for a new message. `sender` null: push is off (tokens are still kept).
export function createPush({ db, now, sessionCutoff, sender, fcm, fail }) {
  db.exec(`CREATE TABLE IF NOT EXISTS push_devices (
    token TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    session TEXT NOT NULL,
    sandbox INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS android_push (
    token TEXT PRIMARY KEY, session TEXT UNIQUE NOT NULL REFERENCES sessions(token_hash) ON DELETE CASCADE,
    binding TEXT NOT NULL, created_at INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS push_devices_by_user ON push_devices(user_id);
  -- Chats someone was sent a push about and hasn't read since ('dm:…' or 'group:…', the push's target): only those
  -- need taking out of Notification Centre once they're read somewhere else (see read below).
  CREATE TABLE IF NOT EXISTS push_shown (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    target TEXT NOT NULL,
    PRIMARY KEY (user_id, target)
  )`);
  const android = db.prepare(`SELECT d.token, d.binding, d.session, u.username, u.status, u.settings
    FROM android_push d JOIN sessions s ON s.token_hash = d.session JOIN users u ON u.id = s.user_id
    WHERE s.user_id = ? AND s.used_at >= ? ORDER BY d.created_at DESC LIMIT 10`);
  const removeAndroid = db.prepare('DELETE FROM android_push WHERE session = ? AND token = ?');
  function deliver(device, data) {
    fcm(device.token, { ...data, binding: device.binding }).then(status => {
      if (status === 'gone') removeAndroid.run(device.session, device.token);
    }).catch(error => note({ event: 'Android delivery failed', reason: error.message }));
  }
  const q = {
    save: db.prepare(`INSERT INTO push_devices (token, user_id, session, sandbox, created_at) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, session = excluded.session, sandbox = excluded.sandbox,
        created_at = excluded.created_at`),
    remove: db.prepare('DELETE FROM push_devices WHERE token = ? AND user_id = ?'),
    // An account's newest ten devices get its notifications (each one is a request to Apple for every notification).
    trim: db.prepare(`DELETE FROM push_devices WHERE user_id = ? AND token NOT IN
      (SELECT token FROM push_devices WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 10)`),
    forget: db.prepare('DELETE FROM push_devices WHERE token = ? AND session = ? AND created_at = ? AND sandbox = ?'),
    // Only tokens whose sign-in is still there: signing out (or a password change ending it) stops them.
    // From the person's iPhones (CROSS JOIN keeps that order), not from each of their sign-ins: most people have none.
    devices: db.prepare(`SELECT d.token, d.sandbox, d.session, d.created_at, u.username, u.status, u.settings FROM push_devices d
      CROSS JOIN sessions s ON s.token_hash = d.session JOIN users u ON u.id = d.user_id WHERE d.user_id = ? AND s.user_id = d.user_id AND s.used_at >= ?`),
    name: db.prepare('SELECT username FROM users WHERE id = ?'),
    show: db.prepare('INSERT OR IGNORE INTO push_shown (user_id, target) SELECT value, ? FROM json_each(?)'),
    shown: db.prepare('SELECT 1 FROM push_shown WHERE user_id = ? AND target = ?'),
    unshow: db.prepare('DELETE FROM push_shown WHERE user_id = ? AND target = ?'),
    // Every saved iPhone, for the admins' check: whether its sign-in is still there (gone: it gets nothing).
    all: db.prepare(`SELECT d.token, d.sandbox, d.created_at, u.username, u.status,
        EXISTS (SELECT 1 FROM sessions s WHERE s.token_hash = d.session AND s.user_id = d.user_id AND s.used_at >= ?) AS signed_in
      FROM push_devices d JOIN users u ON u.id = d.user_id ORDER BY d.created_at DESC LIMIT 500`),
  };

  // What happened to the last pushes, for /api/admin/push (the server's admins can't see the server's log from
  // anywhere): Apple's answer, or why none was sent. Kept in memory only, newest last.
  const recent = [];
  const note = entry => {
    recent.push({ at: now(), ...entry });
    if (recent.length > 100) recent.shift();
  };

  // People whose pushes come without a sound for now (user id → until when): an iPhone in a voice room with the
  // "silent notifications in voice" fix asks for this, renewing it every minute, as friends heard the sound through its mic.
  const quietUntil = new Map();

  function routes(app, { auth, route, limiter }) {
    // { token: the hex device token, sandbox: true for a development build }
    app.post('/api/me/push/android', auth, limiter(60, 600e3, req => req.user.id), route(req => {
      const { token, binding } = req.body ?? {};
      if (typeof token !== 'string' || !/^[A-Za-z0-9_:-]{20,4096}$/.test(token) ||
          typeof binding !== 'string' || !/^[a-f0-9]{64}$/.test(binding)) fail(400, 'Bad request.');
      if (fcm) db.prepare('INSERT OR REPLACE INTO android_push VALUES (?, ?, ?, ?)').run(token, req.tokenHash, binding, now());
      return { on: Boolean(fcm) };
    }));
    app.delete('/api/me/push/android', auth, route(req => {
      removeAndroid.run(req.tokenHash, String(req.body?.token ?? ''));
      return { ok: true };
    }));
    app.post('/api/me/push', auth, limiter(30, 600e3, req => req.user.id), route(req => {
      const token = String(req.body?.token ?? '').toLowerCase();
      if (!/^[0-9a-f]{32,200}$/.test(token)) fail(400, 'Bad request.');
      q.save.run(token, req.user.id, req.tokenHash, req.body?.sandbox === true ? 1 : 0, now());
      q.trim.run(req.user.id, req.user.id);
      note({ event: 'token saved', user: req.user.username, token: token.slice(-6), sandbox: req.body?.sandbox === true });
      return { ok: true, on: Boolean(sender) };
    }));
    // { seconds: how long pushes stay silent, at most 10 minutes; 0 ends it }
    app.post('/api/me/push/quiet', auth, limiter(60, 600e3, req => req.user.id), route(req => {
      const seconds = Math.min(600, Math.max(0, Number(req.body?.seconds) || 0));
      if (seconds > 0) quietUntil.set(req.user.id, now() + seconds * 1000);
      else quietUntil.delete(req.user.id);
      return { ok: true };
    }));
    app.delete('/api/me/push', auth, route(req => {
      q.remove.run(String(req.body?.token ?? req.query.token ?? '').toLowerCase(), req.user.id);
      return { ok: true };
    }));
  }

  // What the person chose for [kind] (on by default), and whether they muted the server.
  function pushChoice(device, kind, groupId) {
    if (device.status === 'dnd') return null;
    let n = null;
    try { n = JSON.parse(device.settings ?? '{}')?.notifications; } catch {}
    if (groupId && Array.isArray(n?.muted) && n.muted.includes(groupId)) return null;
    const choice = n?.choices?.[kind];
    return choice?.notify === false ? null : { sound: choice?.sound !== false };
  }

  /// Whether a push of [kind] reaches [userId] now: a phone signed in, and not in Do not disturb.
  function reaches(userId, kind) {
    const wants = d => pushChoice(d, kind) !== null;
    return Boolean((sender && q.devices.all(userId, sessionCutoff()).some(wants)) ||
      (fcm && android.all(userId, sessionCutoff()).some(wants)));
  }

  /// Tells each of [recipients] ({ userId, kind, title, body, subtitle, target, groupId, sealed, from }) on their iPhones.
  /// `sealed`: an encrypted message for the iPhone to open itself ({ c: chat, v: key version, m: the scrambled words,
  /// k: the chat key locked for them }); iOS then runs the app's notification extension before showing it.
  /// `from`: who sent it ({ u: username, p: a signed link to their picture or null }); the extension then shows it as
  /// a message from them, with their picture and the app's logo in its corner.
  /// `seconds` (a match): how long it's any use. It has its own sound, and isn't shown once that's over.
  function tell(recipients) {
    if (!sender && !fcm) return;
    // Who was sent a push about each target, noted in one go: noted one by one, each person tagged by an @everyone
    // made everyone else wait for the disk.
    const told = new Map();
    try {
      tellEach(recipients, told);
    } finally {
      for (const [target, userIds] of told) {
        // They're on their way by now. When this can't be noted (the other server of a live update is writing), the
        // message mustn't look as if it failed: sent again, all their phones would ring twice. All that's lost is that
        // reading it on another device leaves the notification on the phone.
        try { q.show.run(target, JSON.stringify([...userIds])); } catch (error) {
          note({ event: 'error', kind: 'shown', reason: error.message });
        }
      }
    }
  }
  function tellEach(recipients, told) {
    const noteTold = r => {
      if (r.kind === 'match') return;
      if (!told.has(r.target)) told.set(r.target, new Set());
      told.get(r.target).add(r.userId);
    };
    for (const r of recipients) {
      if (!KINDS.includes(r.kind)) continue;
      if (fcm && r.kind !== 'alert') {
        for (const d of android.all(r.userId, sessionCutoff())) {
          const choice = pushChoice(d, r.kind, r.groupId);
          if (!choice) continue;
          noteTold(r);
          deliver(d, { target: r.target, kind: r.kind, sound: String(choice.sound),
            ...(r.channelId && { channelId: r.channelId, messageId: r.messageId }), ...(r.call && { call: '1' }) });
        }
      }
      if (!sender || r.call) continue;
      let devices;
      try { devices = q.devices.all(r.userId, sessionCutoff()); } catch (error) {
        note({ event: 'error', kind: r.kind, reason: error.message });
        continue;
      }
      if (!devices.length) {
        note({ event: 'no iPhone', kind: r.kind, user: q.name.get(r.userId)?.username ?? null });
        continue;
      }
      // The settings and status come from the same user row on every device.
      const choice = pushChoice(devices[0], r.kind, r.groupId);
      if (!choice) {
        for (const d of devices) {
          note({ event: 'skipped (their choice, muted or Do not disturb)', kind: r.kind, user: d.username, token: d.token.slice(-6) });
        }
        continue;
      }
      const sound = choice.sound && (quietUntil.get(r.userId) ?? 0) <= now();
      const payload = {
        aps: {
          alert: { title: r.title, ...(r.subtitle && { subtitle: r.subtitle }), body: r.body },
          // In the app itself (ios/Runner/com_found.wav); an app without it plays the usual one.
          ...(sound && { sound: r.kind === 'match' ? 'com_found.wav' : 'default' }),
          'thread-id': r.target,
          ...((r.sealed || r.from) && { 'mutable-content': 1 }),
        },
        target: r.target,
        ...(r.channelId && { channelId: r.channelId, messageId: r.messageId }),
        ...(r.sealed && { e: r.sealed }),
        ...(r.from && { f: r.from }),
      };
      // Include older clients’ full ciphertext whenever it fits. Never split an
      // authenticated message. Give the preview priority over a long group title.
      const tooBig = () => Buffer.byteLength(JSON.stringify(payload)) > 4096;
      if (tooBig() && payload.aps.alert.subtitle) {
        payload.aps.alert.subtitle = Array.from(r.subtitle).slice(0, 60).join('');
      }
      if (tooBig()) delete payload.e;
      if (tooBig()) delete payload.aps.alert.subtitle;
      noteTold(r);
      const headers = r.seconds ? { 'apns-expiration': String(Math.floor(now() / 1000) + r.seconds) } : {};
      for (const d of devices) {
        sender.send(d.token, d.sandbox === 1, payload, headers).then(answered(d, { event: 'sent', kind: r.kind }), () => {});
      }
    }
  }

  // Apple's answer to a push, kept for the admins' check.
  const answered = (d, entry) => ({ status, reason }) => {
    note({ ...entry, user: d.username, token: d.token.slice(-6), sandbox: d.sandbox === 1, status, reason: reason ?? null });
    // The app was deleted, or the token is no longer good: no more sends to it.
    if (status === 410 || (status === 400 && ['BadDeviceToken', 'DeviceTokenNotForTopic'].includes(reason))) {
      // A late rejection must not erase a registration refreshed while the request was in flight.
      q.forget.run(d.token, d.session, d.created_at, d.sandbox);
    } else if (status !== 200) {
      console.error(`Push to an iPhone failed: ${status} ${reason ?? ''}`);
    }
  };

  /// Whether [userId] was sent a push about [target] and hasn't read it since.
  const shown = (userId, target) => Boolean(sender || fcm) && q.shown.get(userId, target) !== undefined;

  /// [userId] read these chats ([targets], each a push's `target`) on the device signed in as [session]: their pushes
  /// leave Notification Centre and the lock screen on their iPhones and iPads (the one they read it on takes its own
  /// away). Sent as a push iOS doesn't show: it wakes the app for a moment, which removes them (AppDelegate.swift).
  /// iOS doesn't pass it on to an app swiped away in the app switcher; opening the app clears them then.
  function read(userId, targets, session = null) {
    if (!sender && !fcm) return;
    const read = targets.filter(target => q.unshow.run(userId, target).changes > 0);
    if (!read.length) return;
    if (fcm) for (const d of android.all(userId, sessionCutoff())) {
      if (d.session === session) continue;
      for (let i = 0; i < read.length; i += 60) deliver(d, { read: JSON.stringify(read.slice(i, i + 60)) });
    }
    if (!sender) return;
    let devices;
    try { devices = q.devices.all(userId, sessionCutoff()); } catch (error) {
      note({ event: 'error', kind: 'read', reason: error.message });
      return;
    }
    for (const d of devices) {
      if (d.session === session) continue;
      // A push holds 4 KB: many chats read at once ("mark all read") go in several.
      for (let i = 0; i < read.length; i += 60) {
        sender.send(d.token, d.sandbox === 1, { aps: { 'content-available': 1 }, read: read.slice(i, i + 60) },
          { 'apns-push-type': 'background', 'apns-priority': '5' }).then(answered(d, { event: 'read' }), () => {});
      }
    }
  }

  /// For the server's admins (GET /api/admin/push): whether Apple's key is set, the saved iPhones and the last pushes.
  function report() {
    const iso = ms => new Date(ms).toISOString();
    return {
      on: Boolean(sender),
      devices: q.all.all(sessionCutoff()).map(d => ({
        user: d.username, token: d.token.slice(-6), sandbox: d.sandbox === 1, signedIn: d.signed_in === 1,
        doNotDisturb: d.status === 'dnd', savedAt: iso(d.created_at),
      })),
      recent: recent.map(e => ({ ...e, at: iso(e.at) })).reverse(),
    };
  }

  /// A test push to [username]'s iPhones (admins), whatever their choices: Apple's answers show up in report().
  function test(username) {
    const user = db.prepare('SELECT id FROM users WHERE username = ? COLLATE NOCASE').get(String(username ?? ''));
    if (!user) fail(404, 'No such person.');
    if (!sender) return { sent: 0, on: false };
    const devices = q.devices.all(user.id, sessionCutoff());
    for (const d of devices) {
      sender.send(d.token, d.sandbox === 1, { aps: { alert: { title: 'Destinova', body: 'Test notification' }, sound: 'default' } })
        .then(({ status, reason }) => note({ event: 'test', user: d.username, token: d.token.slice(-6), sandbox: d.sandbox === 1, status, reason: reason ?? null }),
          () => {});
    }
    return { sent: devices.length, on: true };
  }

  return { routes, tell, reaches, read, shown, report, test, on: Boolean(sender || fcm) };
}
