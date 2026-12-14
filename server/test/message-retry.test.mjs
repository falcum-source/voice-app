import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('a lost send acknowledgment survives a restart and is private to the sender and channel', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'send-retry-'));
  let db, server;
  async function start() {
    db = openDatabase(dir);
    server = createApp({ db, liveKit: liveKit({}) }).listen(0, '127.0.0.1');
    await once(server, 'listening');
  }
  async function stop() {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    db.close();
  }
  await start();
  t.after(async () => { await stop(); rmSync(dir, { recursive: true, force: true }); });
  const post = async (path, body, token) => {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method: 'POST', headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, 200, JSON.stringify(data));
    return data;
  };
  const person = username => post('signup', { username, email: username + '@example.com', password: 'password123' });
  const alice = await person('aliceretry'), ben = await person('benretry');
  const { group } = await post('groups', { name: 'Retry' }, alice.token);
  await post('groups/join', { code: group.inviteCode }, ben.token);
  const channel = group.channels[0].id;
  const other = (await post(`groups/${group.id}/channels`, { name: 'other' }, alice.token)).channel.id;
  const send = async (id, token) => (await post(`channels/${id}/messages`, { text: 'once', sendTag: 'ab'.repeat(16) }, token)).message.id;
  const original = await send(channel, alice.token);
  await stop();
  await start();
  assert.equal(await send(channel, alice.token), original);
  assert.notEqual(await send(channel, ben.token), original);
  assert.notEqual(await send(other, alice.token), original);
  assert.equal(db.prepare("SELECT count(*) AS n FROM messages WHERE text = 'once'").get().n, 3);
});
