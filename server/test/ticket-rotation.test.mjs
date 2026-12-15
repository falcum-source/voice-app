import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { randomBytes } from 'node:crypto';
import { gzipSync } from 'node:zlib';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { siteKeys, ticketSettings, reportCipher, reportKeyFor } from '../ticket-secrets.mjs';

function directory(t) {
  const dir = mkdtempSync(join(tmpdir(), 'destinova-keys-'));
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  return dir;
}

test('independent ticket and report secrets persist across restarts and fail closed on damage', t => {
  const old = randomBytes(32).toString('hex'), dir = directory(t);
  const a = siteKeys(dir, old), b = siteKeys(directory(t), old);
  assert.ok(a.ticketsKey !== b.ticketsKey && a.ticketsKey !== old && b.ticketsKey !== old);
  assert.ok(!a.reportEncryptionKey.equals(b.reportEncryptionKey));
  assert.ok(a.ticketsKey === siteKeys(dir, old).ticketsKey);
  const file = join(dir,'.ticket-keys','tickets.key');
  if (process.platform !== 'win32') assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.equal(ticketSettings(dir,'').ticketsKey,null);
  writeFileSync(file, 'invalid');
  assert.throws(() => siteKeys(dir,old), /Invalid ticket key/);
});

test('legacy and other-site tokens fail, old reports migrate and new uploads use only the independent key', async t => {
  const old = randomBytes(32).toString('hex'), dir = directory(t);
  const client = siteKeys(dir,old), other = siteKeys(directory(t),old);
  const db = openDatabase(':memory:');
  const app = createApp({db,liveKit:liveKit({}),...client});
  const server = app.listen(0,'127.0.0.1');
  t.after(() => { server.closeAllConnections();server.close();db.close(); });
  await once(server,'listening');
  const base = 'http://127.0.0.1:'+server.address().port+'/api/';
  const auth = key => ({authorization:'Bearer '+key});
  const admin = (route,key) => fetch(base+'admin/'+route,{headers:auth(key)});
  for (const route of ['tickets','performance-reports','busy-times']) {
    for (const key of [old, other.ticketsKey,client.reportEncryptionKey.toString('hex')])
      assert.equal((await admin(route,key)).status,401);
    assert.equal((await admin(route,client.ticketsKey)).status,200);
  }
  const legacy = reportCipher(reportKeyFor(old));
  const current = reportCipher(siteKeys(dir,old).reportEncryptionKey);
  const insert = db.prepare("INSERT INTO performance_reports(id,user_id,created_at,updated_at,done,size,data) VALUES (?,'deleted',1,1,1,8,?)");
  const get = id => db.prepare('SELECT data FROM performance_reports WHERE id=?').get(id).data;
  const id = 'a'.repeat(16);
  insert.run(id,await legacy.seal(gzipSync('original')));
  const corrupt = randomBytes(60);
  insert.run('c'.repeat(16),corrupt);
  const read = () => admin('performance-reports/'+id,client.ticketsKey);
  assert.equal((await admin('performance-reports/'+id,old)).status,401);
  assert.equal(await (await read()).text(),'original');
  assert.equal(await app.locals.rekeyReports(),1);
  assert.equal(await app.locals.rekeyReports(),0);
  assert.equal(await (await read()).text(),'original');
  assert.ok(Buffer.from(get('c'.repeat(16))).equals(corrupt));
  await assert.rejects(legacy.open(get(id)));
  assert.ok((await current.open(get(id))).equals(gzipSync('original')));
  const {token} = await (await fetch(base+'signup',{method:'POST', headers:{'content-type':'application/json'},
    body:JSON.stringify({username:'tester',email:'tester@example.com',password:'only-for-testing'})})).json();
  const fresh = 'b'.repeat(16);
  assert.equal((await fetch(base+'performance-reports/'+fresh,{method:'PUT',headers:auth(token),body:'fresh'})).status,200);
  assert.ok((await current.open(get(fresh))).equals(gzipSync('fresh')));
  await assert.rejects(legacy.open(get(fresh)));
});

test('an in-flight rotation never overwrites a newer version', async () => {
  const key = randomBytes(32), old = randomBytes(32);
  const cipher = reportCipher(key,old);
  const data = await reportCipher(old).seal(gzipSync('old'));
  const newer = await cipher.seal(gzipSync('new'));
  let stored = data;
  const fake = {prepare:sql => ({
    all:()=>[{id:'test'}], get:()=>{const row={data:stored};stored=newer;return row;},
    run:(next,id,prior)=>{
      assert.match(sql,/AND data = \?/);
      if (!stored.equals(prior)) return {changes:0};
      stored = next; return {changes:1};
    },
  })};
  assert.equal(await cipher.migrate(fake),0);
  assert.ok(stored.equals(newer));
});
