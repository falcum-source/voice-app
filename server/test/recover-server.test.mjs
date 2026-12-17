// tools/recover-server.mjs finds a deleted server's newest members and messages in the database files' unused space,
// after a restore from an older copy.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const tool = name => new URL(`../tools/${name}`, import.meta.url).pathname;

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
  return { db, api, stop: () => { server.closeAllConnections(); server.close(); db.close(); } };
}

test('a restored server gets back the members and messages it had after the copy', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'recover-'));
  try {
    let { db, api, stop } = await start(dir);
    const person = async name => {
      const { body } = await api('POST', '/api/signup', { body: { email: `${name}@example.com`, username: name, password: 'password123' } });
      return { token: body.token, id: body.user.id };
    };
    const owner = await person('fowner');
    const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Falcon' } })).body.group;
    const channel = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.channels[0].id;
    await api('POST', `/api/channels/${channel}/messages`, { token: owner.token, body: { text: 'before the copy' } });
    assert.equal((await api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'audit-logs', kind: 'audit' } })).status, 200);
    const copy = join(dir, 'backup.sqlite');
    db.exec(`VACUUM INTO '${copy}'`);
    const since = new Date(Date.now() - 1).toISOString();

    const late = await person('flate');
    await api('POST', '/api/groups/join', { token: late.token, body: { code: group.inviteCode } });
    for (let i = 0; i < 30; i++) await api('POST', `/api/channels/${channel}/messages`, { token: late.token, body: { text: `after ${i} ${'x'.repeat(200)}` } });
    // Joined after the copy, wrote, and left again: stays out.
    const left = await person('fleft');
    await api('POST', '/api/groups/join', { token: left.token, body: { code: group.inviteCode } });
    await api('POST', `/api/channels/${channel}/messages`, { token: left.token, body: { text: 'bye soon' } });
    assert.equal((await api('POST', `/api/groups/${group.id}/leave`, { token: left.token })).status, 200);
    const gone = (await api('POST', `/api/channels/${channel}/messages`, { token: late.token, body: { text: 'deleted on purpose' } })).body.message;
    await api('DELETE', `/api/messages/${gone.id}`, { token: late.token });
    assert.equal((await api('DELETE', '/api/me', { token: owner.token, body: { password: 'password123' } })).status, 200);
    const live = join(dir, 'destinova.db');
    // The copy taken to scan: the database and its -wal file as they are, with the site running.
    copyFileSync(live, join(dir, 'scan.db'));
    if (existsSync(`${live}-wal`)) copyFileSync(`${live}-wal`, join(dir, 'scan.db-wal'));
    stop();

    execFileSync('node', [tool('restore-account.mjs'), copy, live, 'fowner', '--apply']);
    const scan = ['--scan', join(dir, 'scan.db'), ...(existsSync(join(dir, 'scan.db-wal')) ? ['--scan', join(dir, 'scan.db-wal')] : [])];
    const look = execFileSync('node', [tool('recover-server.mjs'), live, 'Falcon', '--since', since, ...scan], { encoding: 'utf8' });
    assert.match(look, /members: 1 \(flate#/);
    assert.match(look, /#general: 31\b/);
    assert.match(look, /left out \(left, kicked or banned\): fleft#/);
    execFileSync('node', [tool('recover-server.mjs'), live, 'Falcon', '--since', since, ...scan, '--apply']);

    ({ api, stop } = await start(dir));
    try {
      const login = (await api('POST', '/api/login', { body: { login: 'fowner', password: 'password123' } })).body;
      const members = (await api('GET', `/api/groups/${group.id}`, { token: login.token })).body.group.members.map(m => m.username);
      assert.ok(members.some(n => n.startsWith('flate#')), members.join());
      assert.ok(!members.some(n => n.startsWith('fleft#')), members.join());
      const texts = (await api('GET', `/api/channels/${channel}/messages`, { token: login.token })).body.messages.map(m => m.text);
      assert.ok(texts.includes('before the copy'));
      assert.ok(texts.filter(t => t.startsWith('after ')).length >= 30, `${texts.length}`);
      // In the order they were sent.
      const after = texts.filter(t => t.startsWith('after ')).map(t => Number(t.split(' ')[1]));
      assert.deepEqual(after, [...after].sort((a, b) => a - b));
      assert.ok(!texts.includes('deleted on purpose'));
    } finally {
      stop();
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
