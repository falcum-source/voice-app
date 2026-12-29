// Account-wide limits supplement, rather than replace, per-channel slow mode.
// Destinations are conversation IDs (each direct pair has one DM) or server IDs.
// Store only the latest time per destination and per sender-scoped link/channel.
import { createHash } from 'node:crypto';
import { hasLink } from './links.mjs';

const minute = 60_000;
const horizon = 10 * minute;
const signIn = 'Sending paused for unusual activity. Sign out and sign back in with your password to resume.';

function fingerprints(userId, text) {
  const keys = new Set();
  // Explicit web URLs and bare domains. Never fetch a URL or process ciphertext.
  const urls = /https?:\/\/[^\s<>"`]+|(?<![\w@.-])(?:[a-z0-9-]{1,63}\.)+[a-z]{2,63}\b(?:[/?#][^\s<>"`]*)?/gi;
  for (const [part] of text.matchAll(urls)) {
    const raw = part.replace(/[.,!?;:)\]}]+$/, '');
    const explicit = /^https?:\/\//i.test(raw);
    if (!explicit && !hasLink(raw)) continue;
    let url;
    try { url = new URL(explicit ? raw : 'https://' + raw); } catch { continue; }
    // Fragments and campaign tags often vary between copies of one link.
    for (const name of [...url.searchParams.keys()]) if (/^(utm_|fbclid$|gclid$)/i.test(name)) url.searchParams.delete(name);
    url.searchParams.sort();
    const key = url.host.replace(/^www\./, '') + url.pathname + url.search;
    keys.add(createHash('sha256').update(userId + '\0' + key).digest('hex'));
    if (keys.size > 24) break;
  }
  return keys;
}

export function createOutboundGuard({ db, now, transaction, fail, report, revoke, active, guests }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS outbound_recent (
      sender TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      bucket TEXT NOT NULL, destination TEXT NOT NULL, parent TEXT NOT NULL,
      at INTEGER NOT NULL, expires INTEGER NOT NULL,
      PRIMARY KEY(sender, bucket, destination)
    ) WITHOUT ROWID;
    CREATE INDEX IF NOT EXISTS outbound_expiry ON outbound_recent(expires);
    CREATE TABLE IF NOT EXISTS outbound_holds (
      sender TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      flagged INTEGER NOT NULL, verified INTEGER NOT NULL DEFAULT 0
    );
  `);
  const recent = db.prepare('SELECT destination, parent, at FROM outbound_recent WHERE sender=? AND bucket=? AND expires>?');
  const save = db.prepare(`INSERT INTO outbound_recent VALUES (?,?,?,?,?,?)
    ON CONFLICT(sender,bucket,destination) DO UPDATE SET at=excluded.at, expires=excluded.expires`);
  const prune = db.prepare('DELETE FROM outbound_recent WHERE expires<=?');
  const hold = db.prepare('SELECT * FROM outbound_holds WHERE sender=?');
  const freeze = db.prepare('INSERT OR REPLACE INTO outbound_holds(sender, flagged) VALUES (?,?)');
  const verify = db.prepare('UPDATE outbound_holds SET verified=? WHERE sender=? AND verified=0');
  const clean = db.prepare('DELETE FROM outbound_holds WHERE verified>0 AND flagged<=?');
  let nextPrune = 0;

  // Called only after password verification or a completed password reset.
  // A copied old session must never regain access when the owner signs back in.
  function recover(id) {
    if (verify.run(now(), id).changes) revoke(id);
  }

  function send(req, group, channel, plaintext, write, automated = false) {
    const { user, tokenHash } = req;
    const id = user.id;
    const time = now();
    const guest = guests && user.email === 'guest-' + id + '@guest.test';
    if (time >= nextPrune) {
      prune.run(time);
      clean.run(time - horizon);
      nextPrune = time + minute;
    }
    // An asynchronous lookup (for example a clip's rank) may have outlived its session.
    if (!automated && !active(id, tokenHash)) fail(401, 'Please sign in again.');
    const previous = hold.get(id);
    if (previous && !previous.verified) fail(403, signIn);
    const links = plaintext ? fingerprints(id, plaintext) : new Set();
    if (links.size > 24) fail(400, 'Send at most 24 different links in one message.');
    // Keep the windows intact across recovery, but don't treat old sends as
    // fresh evidence for another forced sign-out on an immediate retry.
    const verifiedAt = previous?.verified ?? 0;
    const bucket = group.kind === 'server' ? 'servers' : 'private chats';
    const places = recent.all(id, bucket, time);
    let reason;
    let urgent = false;
    const lastMinute = places.filter(p => p.at > time - minute);
    if (lastMinute.length >= 5 && !lastMinute.some(p => p.destination === group.id)) {
      reason = 'Attempted to post to more than 5 ' + bucket + ' in one minute.';
      urgent = lastMinute.filter(p => p.at > time - 5000 && p.at >= verifiedAt).length >= 5;
    } else if (places.length >= 15 && !places.some(p => p.destination === group.id)) {
      reason = 'Attempted to post to more than 15 ' + bucket + ' in ten minutes.';
    }
    for (const link of links) {
      const copies = recent.all(id, link, time);
      if (copies.length < 2 || copies.some(p => p.destination === channel.id)) continue;
      reason = 'Repeated the same link across three channels in one minute.';
      const parents = new Set(copies.filter(p => p.at > time - 10000 && p.at >= verifiedAt).map(p => p.parent));
      urgent ||= parents.size >= 2 && !parents.has(group.id);
      if (urgent) break;
    }
    if (reason) {
      // Wait out the same limits for scheduled posts. A creator going live in several
      // servers at once isn't evidence of stolen credentials.
      if (automated) fail(429, 'Too many destinations. Wait before sending to another chat.');
      // Retain rolling limits after recovery. Don't immediately lock the owner
      // out again for retrying the same blocked send after password sign-in.
      if (previous?.verified && previous.flagged > time - horizon && (!urgent || guest)) {
        fail(429, 'Too many destinations. Wait before sending to another chat.');
      }
      const terminate = urgent && !guest;
      transaction(() => {
        freeze.run(id, time);
        if (guest) verify.run(time, id); // Test guests have no recovery password.
        if (terminate) revoke(id);
        if (!previous || previous.flagged <= time - horizon || terminate) {
          report({ target: user, source: 'security', category: 'spam',
            reason: 'Potential account takeover. ' + reason + (terminate ? ' Sessions revoked.' :
              guest ? ' Guest rate limited.' : ' Sending paused until password sign-in.') });
        }
      });
      if (guest) fail(429, 'Too many destinations. Wait before sending to another chat.');
      if (terminate) fail(401, 'Unusual sending activity. All sessions ended. Sign in with your password.');
      fail(403, signIn);
    }
    // Only successful writes count. A failed insert rolls back both records.
    const record = () => {
      const result = write();
      save.run(id, bucket, group.id, group.id, time, time + horizon);
      for (const link of links) save.run(id, link, channel.id, group.id, time, time + minute);
      return result;
    };
    // The alert's cursor and message already share a transaction.
    return automated ? record() : transaction(record);
  }
  return { send, recover, alert: (user, group, channel, words, write) => send({ user }, group, channel, words, write, true) };
}
