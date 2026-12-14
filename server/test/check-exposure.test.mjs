import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, randomBytes } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { checkExposure } from '../tools/check-exposure.mjs';

test('offline check distinguishes public, private, session, server and unrelated values without exposing them', () => {
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE user_keys(public_key TEXT); CREATE TABLE sessions(token_hash TEXT); CREATE TABLE server_keys(value TEXT)');
  const pair = generateKeyPairSync('x25519').privateKey.export({ format: 'jwk' });
  const token = randomBytes(32).toString('base64url');
  const media = randomBytes(32).toString('base64url');
  db.prepare('INSERT INTO user_keys VALUES (?)').run(Buffer.from(pair.x, 'base64url').toString('base64'));
  db.prepare('INSERT INTO sessions VALUES (?)').run(createHash('sha256').update(token).digest('hex'));
  db.prepare('INSERT INTO server_keys VALUES (?)').run(media);
  db.exec('PRAGMA query_only=ON');
  const matches = value => Object.entries(checkExposure(db, value)).filter(([, hit]) => hit).map(([name]) => name);
  assert.deepEqual(matches(pair.d), ['matchesPrivateKey']);
  assert.deepEqual(matches(pair.x), ['matchesPublicKey']);
  assert.deepEqual(matches(token), ['matchesStoredSession']);
  assert.deepEqual(matches(media), ['matchesServerKey']);
  assert.deepEqual(matches(randomBytes(32).toString('base64url')), []);
  assert.throws(() => matches('invalid'));
  db.close();
});
