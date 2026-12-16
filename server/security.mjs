import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { chmodSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// Keep the key outside SQLite (and its snapshots). Never silently replace a lost key.
export function securityKey(dir, configured, db) {
  const file = join(dir, 'security.key');
  let value = configured?.trim();
  if (!value) {
    try {
      value = readFileSync(file, 'utf8').trim();
      chmodSync(file, 0o600);
    }
    catch (error) {
      if (error.code !== 'ENOENT') throw error;
      if (db.prepare('SELECT 1 FROM authenticators LIMIT 1').get()) throw new Error('Restore the original security key before starting.');
      value = randomBytes(32).toString('hex');
      writeFileSync(file, value, { mode: 0o600, flag: 'wx' });
    }
  }
  if (!/^[a-f0-9]{64}$/i.test(value)) throw new Error('Security key must be 32 bytes encoded as hex.');
  return Buffer.from(value, 'hex');
}

// RFC 6238, compatible with the default manual entry settings in authenticator apps.
export function totp(secret, counter) {
  const bytes = Buffer.alloc(8);
  bytes.writeBigUInt64BE(BigInt(counter));
  const digest = createHmac('sha1', secret).update(bytes).digest();
  return String((digest.readUInt32BE(digest[19] & 15) & 0x7fffffff) % 1000000).padStart(6, '0');
}

function base32(bytes) {
  const bits = Array.from(bytes, n => n.toString(2).padStart(8, '0')).join('');
  return bits.match(/.{5}/g).map(group => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'[parseInt(group, 2)]).join('');
}
const recoveryHash = code => createHash('sha256').update(code).digest('hex');

export function authenticators({ db, key, fail, now = Date.now, alert }) {
  const get = db.prepare('SELECT * FROM authenticators WHERE user_id = ?');
  const enabled = db.prepare('SELECT 1 FROM authenticators WHERE user_id = ?');
  const drop = db.prepare('DELETE FROM authenticators WHERE user_id = ?');
  const pending = new Map();
  const encryptionKey = createHmac('sha256', key).update('authenticator-v1').digest();
  function seal(id, secret) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', encryptionKey, iv);
    cipher.setAAD(Buffer.from(id));
    return Buffer.concat([iv, cipher.update(secret), cipher.final(), cipher.getAuthTag()]);
  }
  function open({ user_id, secret }) {
    const cipher = createDecipheriv('aes-256-gcm', encryptionKey, secret.subarray(0, 12));
    cipher.setAAD(Buffer.from(user_id));
    cipher.setAuthTag(secret.subarray(-16));
    return Buffer.concat([cipher.update(secret.subarray(12, -16)), cipher.final()]);
  }
  const first = db.prepare('SELECT * FROM authenticators LIMIT 1').get();
  if (first) open(first); // Detect a misconfigured key before accepting requests.

  function match(secret, code, last = -1) {
    if (typeof code !== 'string' || !/^\d{6}$/.test(code)) return null;
    const step = Math.floor(now() / 30000);
    for (const n of [step, step - 1, step + 1]) {
      if (n > last && timingSafeEqual(Buffer.from(totp(secret, n)), Buffer.from(code))) return n;
    }
    return null;
  }

  function begin(id, session) {
    if (enabled.get(id)) fail(409, 'Two-factor sign-in is already on.');
    for (const [user, setup] of pending) if (setup.until <= now()) pending.delete(user);
    if (pending.size >= 1000) fail(429, 'Try again later.');
    const secret = randomBytes(20);
    const recovery = randomBytes(16).toString('hex');
    pending.set(id, { session, secret, hash: recoveryHash(recovery), until: now() + 600000, attempts: 0 });
    return { secret: base32(secret), recovery };
  }

  function confirm(id, session, code) {
    const setup = pending.get(id);
    if (!setup || setup.session !== session || setup.until <= now() || setup.attempts >= 5) fail(400, 'Start setup again.');
    setup.attempts++;
    const step = match(setup.secret, code);
    if (step === null) fail(400, 'Check the authenticator code and try again.');
    db.prepare('INSERT INTO authenticators (user_id, secret, recovery, last_step) VALUES (?, ?, ?, ?)')
      .run(id, seal(id, setup.secret), setup.hash, step);
    pending.delete(id);
  }

  // This is synchronous. Consume a code before issuing a session, including on password reset.
  function verify(id, value, keepSession = null) {
    const row = get.get(id);
    if (!row) return;
    if (!value) fail(428, 'Enter your authenticator code or recovery code.');
    const code = typeof value === 'string' ? value.trim().toLowerCase() : '';
    if (row.recovery && timingSafeEqual(Buffer.from(row.recovery), Buffer.from(recoveryHash(code)))) {
      // Recovery replaces a lost authenticator. Leave no other active sessions.
      drop.run(id);
      db.prepare('DELETE FROM sessions WHERE user_id = ? AND token_hash IS NOT ?').run(id, keepSession);
      alert('recovery_used', id);
      return;
    }
    const step = match(open(row), code, row.last_step);
    if (step === null) {
      alert('factor_rejected', id);
      fail(403, 'Use a fresh authenticator code or your unused recovery code.');
    }
    db.prepare('UPDATE authenticators SET last_step = ? WHERE user_id = ?').run(step, id);
  }
  return { begin, confirm, verify, enabled: id => Boolean(enabled.get(id)), disable: id => drop.run(id) };
}

// Only fixed event names and opaque account IDs reach the log. Throttle mail per event across the process.
export function securityAlerts({ mail, to, log = console.warn, now = Date.now }) {
  const last = new Map();
  return (event, account) => {
    const record = JSON.stringify({ security: event, account, time: new Date(now()).toISOString() });
    log(record);
    if (!to || !mail.ready || now() - (last.get(event) ?? -Infinity) < 900000) return;
    last.set(event, now());
    Promise.resolve().then(() => mail.send({ to, subject: 'Destinova security alert: ' + event, text: record }))
      .catch(() => log('Security alert delivery failed.'));
  };
}
