// Run locally against an authorized copy of the database. No network, login
// attempts, secret output, or reads of encrypted private keys or messages.
import { createHash, createPrivateKey, createPublicKey } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { createInterface } from 'node:readline/promises';
import { Writable } from 'node:stream';
import { pathToFileURL } from 'node:url';

export function checkExposure(db, value) {
  const raw = Buffer.from(value, 'base64url');
  if (raw.length !== 32 || ![raw.toString('base64url'), raw.toString('base64')].includes(value)) {
    throw new Error('Expected one 32-byte value in Base64 or Base64URL.');
  }
  // RFC 8410 PKCS#8 prefix for a 32-byte X25519 private key.
  const key = createPrivateKey({
    format: 'der', type: 'pkcs8',
    key: Buffer.concat([Buffer.from('302e020100300506032b656e04220420', 'hex'), raw]),
  });
  const derived = createPublicKey(key).export({ format: 'jwk' }).x;
  const known = db.prepare('SELECT 1 FROM user_keys WHERE public_key = ? LIMIT 1');
  return {
    matchesPrivateKey: !!known.get(Buffer.from(derived, 'base64url').toString('base64')),
    matchesPublicKey: !!known.get(raw.toString('base64')),
    matchesStoredSession: !!db.prepare('SELECT 1 FROM sessions WHERE token_hash = ?')
      .get(createHash('sha256').update(value).digest('hex')),
    matchesServerKey: !!db.prepare('SELECT 1 FROM server_keys WHERE value = ?').get(value),
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.argv.length !== 3 || !process.stdin.isTTY) {
    throw new Error('Run node tools/check-exposure.mjs /path/to/destinova.db in a private terminal.');
  }
  const db = new DatabaseSync(process.argv[2], { readOnly: true });
  const muted = new Writable({ write(_chunk, _encoding, done) { done(); } });
  const prompt = createInterface({ input: process.stdin, output: muted, terminal: true, historySize: 0 });
  try {
    process.stderr.write('Suspected value (hidden): ');
    const value = await prompt.question('');
    process.stderr.write('\n');
    console.log(checkExposure(db, value.trim()));
    console.log('Only stored records were checked. No match cannot rule out a previous exposure or a link signature.');
  } finally {
    prompt.close();
    db.close();
  }
}
