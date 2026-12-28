// The two systemd sites previously shared a bearer credential. In their
// private data directories, keep independent bearer and encryption keys.
// Neither the checkout nor the SQLite backup contains these files.
import { createHash, randomBytes, webcrypto } from 'node:crypto';
import { existsSync, lstatSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';
import { join, resolve } from 'node:path';

export const reportKeyFor = token =>
  createHash('sha256').update('destinova performance reports\0').update(token).digest();

function checkPrivate(path, folder) {
  const stat = lstatSync(path);
  if (!(folder ? stat.isDirectory() : stat.isFile() && stat.nlink === 1) ||
      (process.platform !== 'win32' && (stat.uid !== process.getuid() || (stat.mode & 0o077)))) {
    throw Error('Unsafe ticket key storage');
  }
}

function readKey(path) {
  checkPrivate(path, false);
  const value = readFileSync(path, 'utf8');
  if (!/^[a-f0-9]{64}\n?$/.test(value)) throw Error('Invalid ticket key file');
  return value.trim();
}

export function siteKeys(dataDir, previous) {
  const folder = join(dataDir, '.ticket-keys');
  if (!existsSync(folder)) {
    // Publish a complete set in one rename. A concurrent process uses the
    // winner's keys. Never regenerate just one missing or unreadable file.
    const tmp = mkdtempSync(join(dataDir, '.ticket-init-'));
    try {
      for (const name of ['tickets.key', 'reports.key']) {
        writeFileSync(join(tmp, name), randomBytes(32).toString('hex') + '\n',
          { flag: 'wx', mode: 0o600, flush: true });
      }
      try { renameSync(tmp, folder); }
      catch (err) {
        if (!['EEXIST','ENOTEMPTY'].includes(err.code) || !existsSync(folder)) throw err;
      }
    } finally { rmSync(tmp, { recursive: true, force: true }); }
  }
  checkPrivate(folder, true);
  const ticketsKey = readKey(join(folder, 'tickets.key'));
  const reports = readKey(join(folder, 'reports.key'));
  if (ticketsKey === reports || ticketsKey === previous || reports === previous)
    throw Error('Ticket key rotation requires independent secrets');
  return { ticketsKey, reportEncryptionKey: Buffer.from(reports, 'hex'),
    previousReportKey: reportKeyFor(previous) };
}

export function ticketSettings(dataDir, configured) {
  const token = configured?.trim();
  if (!token || token.length < 24) return { ticketsKey: null };
  const dir = resolve(dataDir);
  if (dir === '/var/lib/destinova/live' || dir === '/var/lib/destinova/test')
    return siteKeys(dir, token);
  // Other installations and developer machines retain their own settings.
  return { ticketsKey: token };
}

// Keep the existing IV | authentication tag | ciphertext format. The old
// key can only decrypt, and never participates in bearer authentication.
export function reportCipher(current, previous) {
  const { subtle } = webcrypto;
  const key = subtle.importKey('raw', current, 'AES-GCM', false, ['encrypt', 'decrypt']);
  const legacy = previous && subtle.importKey('raw', previous, 'AES-GCM', false, ['decrypt']);
  const seal = async packed => {
    const iv = randomBytes(12);
    const sealed = Buffer.from(await subtle.encrypt({ name: 'AES-GCM', iv }, await key, packed));
    return Buffer.concat([iv, sealed.subarray(-16), sealed.subarray(0, -16)]);
  };
  const decrypt = async (data, using) => {
    const bytes = Buffer.concat([data.subarray(28), data.subarray(12, 28)]);
    return Buffer.from(await subtle.decrypt({ name:'AES-GCM', iv:data.subarray(0, 12) }, await using, bytes));
  };
  const open = async data => {
    try { return await decrypt(data, key); }
    catch (error) {
      if (!legacy || error.name !== 'OperationError') throw error;
      return decrypt(data, legacy);
    }
  };
  async function migrate(db) {
    if (!legacy) return 0;
    const ids = db.prepare('SELECT id FROM performance_reports').all();
    const read = db.prepare('SELECT data FROM performance_reports WHERE id = ?');
    const write = db.prepare('UPDATE performance_reports SET data = ? WHERE id = ? AND data = ?');
    let updated = 0;
    for (const { id } of ids) {
      await sleep(20);
      const row = read.get(id);
      if (!row) continue;
      let packed;
      try { packed = await decrypt(row.data, legacy); }
      catch (error) {
        if (error.name === 'OperationError') continue; // already migrated or unknown, leave untouched
        throw error;
      }
      const next = await seal(packed);
      if (!(await decrypt(next, key)).equals(packed)) throw Error('Report verification failed');
      // An upload or deletion that completed while crypto ran always wins.
      updated += write.run(next, id, row.data).changes;
    }
    return updated;
  }
  return { seal, open, migrate };
}
