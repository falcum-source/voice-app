// tools/restore-account.mjs brings a deleted account back from a daily copy: its servers with everyone in them, its
// messages elsewhere, and nothing anyone else did since.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const tool = new URL('../tools/restore-account.mjs', import.meta.url).pathname;

async function start(dir) {
  const db = openDatabase(dir);
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, accountGraceMs: 0 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const stop = () => { server.closeAllConnections(); server.close(); db.close(); };
  return { db, api, stop };
}

test('a deleted owner comes back with their server, its members and their messages', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'restore-'));
  try {
    let { db, api, stop } = await start(dir);
    const person = async username => {
      const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
      return { token: body.token, id: body.user.id };
    };
    const [owner, ben, cleo, dan] = [await person('rowner'), await person('rben'), await person('rcleo'), await person('rdan')];
    const mine = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Main' } })).body.group;
    const other = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'Bens' } })).body.group;
    for (const p of [ben, cleo, dan]) await api('POST', '/api/groups/join', { token: p.token, body: { code: mine.inviteCode } });
    await api('POST', '/api/groups/join', { token: owner.token, body: { code: other.inviteCode } });
    const mainChannel = (await api('GET', `/api/groups/${mine.id}`, { token: owner.token })).body.group.channels[0].id;
    const benChannel = (await api('GET', `/api/groups/${other.id}`, { token: ben.token })).body.group.channels[0].id;
    await api('POST', `/api/channels/${mainChannel}/messages`, { token: cleo.token, body: { text: 'in main' } });
    const elsewhere = (await api('POST', `/api/channels/${benChannel}/messages`, { token: owner.token, body: { text: 'hi ben' } })).body.message;

    // A video kept as a file has an empty image in the database; it must go back as empty, not NULL.
    db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, video, file)
      VALUES ('vid1', ?, ?, X'', 'video/mp4', 1, 1, 1, 1, 'vid1-file')`).run(mainChannel, owner.id);
    const copy = join(dir, 'backup.sqlite');
    db.exec(`VACUUM INTO '${copy}'`);
    // After the copy: dan deletes his own account, and ben says something new. Neither may be undone.
    assert.equal((await api('DELETE', '/api/me', { token: dan.token, body: { password: 'password123' } })).status, 200);
    await api('POST', `/api/channels/${benChannel}/messages`, { token: ben.token, body: { text: 'after' } });
    const backupAt = new Date(Date.now() - 1).toISOString();
    await person('rlate'); // signed up after the copy: not in it
    assert.equal((await api('DELETE', '/api/me', { token: owner.token, body: { password: 'password123' } })).status, 200);
    stop();

    const live = join(dir, 'destinova.db');
    const look = execFileSync('node', [tool, copy, live, 'rowner'], { encoding: 'utf8' });
    assert.match(look, /Servers: Main/);
    assert.match(look, /Nothing written/);
    execFileSync('node', [tool, copy, live, 'rowner', '--apply'], { encoding: 'utf8' });
    const rejoin = new URL('../tools/rejoin-members.mjs', import.meta.url).pathname;
    assert.match(execFileSync('node', [rejoin, live, 'Main', '--since', backupAt], { encoding: 'utf8' }), /To put back: 1\n  rlate#/);
    execFileSync('node', [rejoin, live, 'Main', '--since', backupAt, '--apply'], { encoding: 'utf8' });
    assert.match(execFileSync('node', [rejoin, live, 'Main', '--from', copy], { encoding: 'utf8' }), /To put back: 0/);

    let db2;
    ({ api, stop, db: db2 } = await start(dir));
    { const d = db2; db2 = () => d; }
    try {
      const login = await api('POST', '/api/login', { body: { login: 'rowner', password: 'password123' } });
      assert.equal(login.status, 200);
      const group = (await api('GET', `/api/groups/${mine.id}`, { token: login.body.token })).body.group;
      assert.equal(group.name, 'Main');
      assert.equal(group.isOwner, true);
      const listed = JSON.stringify(group.members.map(m => m.username));
      for (const n of ['rowner', 'rben', 'rcleo', 'rlate']) assert.ok(listed.includes(n), n);
      assert.ok(!listed.includes('rdan'));
      const messages = (await api('GET', `/api/channels/${mainChannel}/messages`, { token: login.body.token })).body.messages;
      assert.ok(messages.some(m => m.text === 'in main'));
      const video = db2().prepare("SELECT length(image) AS n, image IS NULL AS missing FROM pictures WHERE id = 'vid1'").get();
      assert.deepEqual({ ...video }, { n: 0, missing: 0 });
      const benMessages = (await api('GET', `/api/channels/${benChannel}/messages`, { token: login.body.token })).body.messages;
      assert.equal(benMessages.find(m => m.id === elsewhere.id).mine, true);
      assert.ok(benMessages.some(m => m.text === 'after'));
      assert.equal((await api('POST', '/api/login', { body: { login: 'rdan', password: 'password123' } })).status, 401);
    } finally {
      stop();
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
