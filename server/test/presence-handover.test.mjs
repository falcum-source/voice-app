// Who's online, passed on from one copy of the server to the next (presence.mjs): after an update nobody "comes online"
// again, and nobody shows as online, or not idle, who isn't.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

// Copies of the server on one database file, each with a connection of its own, as when a live update runs two.
function site(t) {
  const clock = now => t.mock.timers.enable({ apis: ['Date', 'setInterval'], now });
  clock(Date.UTC(2026, 11, 1, 12));
  const dir = mkdtempSync(join(tmpdir(), 'presence-'));
  const servers = [];
  t.after(() => {
    t.mock.timers.reset();
    for (const s of servers) s.close();
    rmSync(dir, { recursive: true, force: true });
  });
  return async function copy() {
    const db = openDatabase(dir);
    const app = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 });
    const server = app.listen(0, '127.0.0.1');
    await new Promise(resolve => server.once('listening', resolve));
    const base = `http://127.0.0.1:${server.address().port}`;
    async function api(method, path, who, body) {
      const response = await fetch(base + path, {
        method, headers: { 'content-type': 'application/json', ...(who && { authorization: 'Bearer ' + who.token }) },
        ...(body && { body: JSON.stringify(body) }),
      });
      const answer = await response.json();
      assert.equal(response.status, 200, `${path} ${JSON.stringify(answer)}`);
      return answer;
    }
    let closed = false;
    const me = {
      db, api, updating: () => app.locals.serverUpdating(),
      // As [viewer] sees the others: { name: status }, and the mark that changes when any of it does.
      async look(viewer, group) {
        const { mark, group: { members } } = await api('GET', `/api/groups/${group.id}`, viewer);
        return { mark, ...Object.fromEntries(members.map(m => [m.username.split('#')[0], m.status])) };
      },
      // The only copy there is ends, and its timers with it.
      stop() {
        const at = Date.now();
        t.mock.timers.reset();
        clock(at);
        me.close();
      },
      close() {
        if (closed) return;
        closed = true;
        server.closeAllConnections();
        server.close();
        db.close();
      },
    };
    servers.push(me);
    return me;
  };
}
async function people(on, ...names) {
  const all = [];
  for (const username of names) {
    const { token, user } = await on.api('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' });
    all.push({ token, id: user.id });
  }
  const { group } = await on.api('POST', '/api/groups', all[0], { name: 'Squad' });
  for (const who of all.slice(1)) await on.api('POST', '/api/groups/join', who, { code: group.inviteCode });
  return [group, ...all];
}
const note = db => Object.fromEntries(db.prepare("SELECT name, value FROM server_keys WHERE name LIKE 'presence%'").all().map(r => [r.name, r.value]));

test('after an update everyone is as they were, and coming back changes nothing for the others', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas, dan] = await people(old, 'ana', 'ben', 'cas', 'dan');
  await old.api('PUT', '/api/me/away', cas, { away: true });
  await old.api('PUT', '/api/me/status', dan, { status: 'offline' });
  // The new copy is already there when the old one is told to finish.
  const next = await copy();
  t.mock.timers.tick(5000);
  old.updating();
  const { mark, ...seen } = await next.look(ana, group);
  assert.deepEqual(seen, { ana: 'online', ben: 'online', cas: 'idle', dan: 'offline' });
  t.mock.timers.tick(2000);
  for (const who of [ben, cas, dan]) await next.api('GET', '/api/me', who);
  assert.deepEqual(await next.look(ana, group), { mark, ...seen });
  assert.equal((await next.api('GET', `/api/users/${dan.id}`, ana)).user.status, 'offline');

  // Cas comes back to the keyboard: told, as always.
  await next.api('PUT', '/api/me/away', cas, { away: false });
  const back = await next.look(ana, group);
  assert.equal(back.cas, 'online');
  assert.notEqual(back.mark, mark);
});

test('someone blocked or restricted while the old copy still ran sees them as offline at the new one', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas] = await people(old, 'ana', 'ben', 'cas');
  await old.api('POST', `/api/restricts/${ben.id}`, cas, {});
  const next = await copy(); // it knows of cas's
  await old.api('POST', `/api/blocks/${cas.id}`, ana, {});
  await old.api('POST', `/api/restricts/${cas.id}`, ben, {});
  await old.api('DELETE', `/api/restricts/${ben.id}`, cas);
  old.updating();
  const { mark, ...seen } = await next.look(cas, group);
  assert.deepEqual(seen, { ana: 'offline', ben: 'offline', cas: 'online' });
  assert.equal((await next.look(ben, group)).cas, 'online'); // no longer restricted
  // And once they are there themselves.
  await next.api('GET', '/api/me', ana);
  const later = await next.look(cas, group);
  assert.deepEqual([later.ana, later.ben], ['offline', 'offline']);
});

test('whoever doesn’t come back is offline a minute after they were last heard from, and the others are told', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben] = await people(old, 'ana', 'ben');
  t.mock.timers.tick(30e3);
  old.updating();
  old.stop();
  const next = await copy();
  const before = await next.look(ana, group);
  assert.equal(before.ben, 'online');
  t.mock.timers.tick(30e3);
  assert.equal((await next.look(ana, group)).ben, 'online'); // to the minute, as on one copy
  t.mock.timers.tick(1);
  assert.equal((await next.look(ana, group)).ben, 'offline');
  t.mock.timers.tick(15e3);
  const after = await next.look(ana, group);
  assert.equal(after.ben, 'offline');
  assert.notEqual(after.mark, before.mark);
  await next.api('GET', '/api/me', ben);
  const again = await next.look(ana, group);
  assert.equal(again.ben, 'online');
  assert.notEqual(again.mark, after.mark);
});

test('a restart nobody was told about has a note of the last quarter of a minute', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, , cas] = await people(old, 'ana', 'ben', 'cas');
  t.mock.timers.tick(15e3);
  // Away right after the note was written: known all the same.
  await old.api('PUT', '/api/me/away', cas, { away: true });
  old.stop();
  t.mock.timers.tick(3000);
  const next = await copy();
  const { mark, ...seen } = await next.look(ana, group);
  assert.deepEqual(seen, { ana: 'online', ben: 'online', cas: 'idle' });
});

test('someone who chose to appear offline while the old copy still ran isn’t left online at the new one', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben] = await people(old, 'ana', 'ben');
  t.mock.timers.tick(15e3);
  const next = await copy();
  const before = await next.look(ana, group);
  assert.equal(before.ben, 'online');
  await old.api('PUT', '/api/me/status', ben, { status: 'offline' });
  assert.equal((await next.look(ana, group)).ben, 'offline');
  await next.api('GET', '/api/me', ben);
  const told = await next.look(ana, group);
  assert.notEqual(told.mark, before.mark); // whoever looked before that hears of it, once
  await next.api('GET', '/api/me', ben);
  assert.equal((await next.look(ana, group)).mark, told.mark);
});

test('nor when they never get to the new one: the others are told once their minute is over', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas] = await people(old, 'ana', 'ben', 'cas');
  await old.api('PUT', '/api/me/status', cas, { status: 'offline' });
  t.mock.timers.tick(15e3);
  const next = await copy();
  const before = await next.look(ana, group);
  assert.deepEqual([before.ben, before.cas], ['online', 'offline']);
  await old.api('PUT', '/api/me/status', ben, { status: 'offline' });
  for (let s = 0; s < 90; s += 15) {
    t.mock.timers.tick(15e3);
    await next.api('GET', '/api/me', ana);
  }
  assert.notEqual((await next.look(ana, group)).mark, before.mark); // she still had him as online
});

test('someone back at the new copy isn’t made idle again by a later note of the old one', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas] = await people(old, 'ana', 'ben', 'cas');
  await old.api('PUT', '/api/me/away', cas, { away: true });
  t.mock.timers.tick(15e3); // cas is away in the note
  const next = await copy();
  await next.api('PUT', '/api/me/away', cas, { away: false });
  assert.equal((await next.look(ana, group)).cas, 'online');
  // Dee only shows up at the old copy after the first note was read, and is in its last one.
  const dee = (await old.api('POST', '/api/signup', null, { email: 'dee@example.com', username: 'dee', password: 'password123' }));
  await old.api('POST', '/api/groups/join', { token: dee.token }, { code: group.inviteCode });
  await old.api('GET', '/api/me', cas); // still an open connection there
  const before = await next.look(ana, group);
  assert.deepEqual({ cas: before.cas, dee: before.dee }, { cas: 'online', dee: 'offline' });
  t.mock.timers.tick(1000);
  old.updating();
  const eve = await next.api('POST', '/api/signup', null, { email: 'eve@example.com', username: 'eve', password: 'password123' });
  await next.api('GET', '/api/me', { token: eve.token }); // someone new here: the newer note is read
  const after = await next.look(ana, group);
  assert.deepEqual({ ben: after.ben, cas: after.cas, dee: after.dee }, { ben: 'online', cas: 'online', dee: 'online' });
  assert.notEqual(after.mark, before.mark); // ana already looked, so she's told about dee

  // From then on the old copy leaves the note alone.
  t.mock.timers.tick(15e3);
  assert.equal(JSON.parse(note(next.db).presence_away).length, 0);
  assert.ok(eve.user.id in JSON.parse(note(next.db).presence));
});

test('away from a note is over when the app doesn’t say it again', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas] = await people(old, 'ana', 'ben', 'cas');
  await old.api('PUT', '/api/me/away', ben, { away: true });
  await old.api('PUT', '/api/me/away', cas, { away: true });
  old.updating();
  old.stop();
  const next = await copy();
  let shown = await next.look(ana, group);
  assert.deepEqual({ ben: shown.ben, cas: shown.cas }, { ben: 'idle', cas: 'idle' });
  // Both apps are there all along, but only Ben's says he's still away.
  for (let s = 0; s < 6 * 60; s += 15) {
    t.mock.timers.tick(15e3);
    for (const who of [ana, ben, cas]) await next.api('GET', '/api/me', who);
    if (s === 300) await next.api('PUT', '/api/me/away', ben, { away: true });
  }
  shown = await next.look(ana, group);
  assert.deepEqual({ ben: shown.ben, cas: shown.cas }, { ben: 'idle', cas: 'online' });
});

test('a closed account, or someone signed out everywhere, isn’t taken over', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana, ben, cas] = await people(old, 'ana', 'ben', 'cas');
  t.mock.timers.tick(15e3);
  await old.api('DELETE', '/api/me', ben, { password: 'password123' });
  await old.api('POST', '/api/logout', cas);
  old.stop();
  const next = await copy();
  assert.ok(ben.id in JSON.parse(note(next.db).presence)); // the note is from before that
  const shown = await next.look(ana, group);
  assert.notEqual(shown.ben, 'online');
  assert.equal(shown.cas, 'offline');
});

test('without a note, or with one that can’t be read or written, it’s as it always was', async t => {
  const copy = site(t);
  const old = await copy();
  const [group, ana] = await people(old, 'ana', 'ben');
  const put = (name, value) => old.db.prepare('INSERT OR REPLACE INTO server_keys (name, value) VALUES (?, ?)').run(name, value);
  const broken = [[], ['{', '[]'], ['null', 'null'], ['[1,2]', '{}'], [`{"${ana.id}":"soon","nobody":1}`, '7']];
  for (const [online, away] of broken) {
    old.db.exec("DELETE FROM server_keys WHERE name LIKE 'presence%'");
    if (online) { put('presence_at', String(Date.now())); put('presence', online); put('presence_away', away); }
    const next = await copy();
    const shown = await next.look(ana, group);
    assert.deepEqual({ ana: shown.ana, ben: shown.ben }, { ana: 'online', ben: 'offline' }, String(online));
  }
});

test('another copy writing to the database just then doesn’t stop this one', async t => {
  const copy = site(t);
  const old = await copy();
  const [, ana] = await people(old, 'ana', 'ben');
  t.mock.timers.tick(15e3);
  old.db.exec("DELETE FROM server_keys WHERE name LIKE 'presence%'");
  const { db: other } = await copy();
  other.exec('BEGIN IMMEDIATE');
  t.mock.timers.tick(15e3);
  assert.equal((await old.api('PUT', '/api/me/away', ana, { away: true })).status, 'idle');
  other.exec('ROLLBACK');
  assert.deepEqual(note(old.db), {});
  t.mock.timers.tick(15e3); // and then it's written
  assert.ok(ana.id in JSON.parse(note(old.db).presence));
  assert.deepEqual(JSON.parse(note(old.db).presence_away), [ana.id]);
});
