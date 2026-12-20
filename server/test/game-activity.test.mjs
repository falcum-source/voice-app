import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const minute = 60e3;
const day = 24 * 60 * minute;

// Keep the app's normal HTTP and SQLite paths, including the 15-second presence sweep.
async function setup(t, { disk = false } = {}) {
  const dir = disk ? mkdtempSync(join(tmpdir(), 'game-history-')) : ':memory:';
  const clock = t.mock.timers;
  let app, server, db;
  function close() {
    server.closeAllConnections();
    server.close();
    clock.reset();
    db.close();
  }
  async function start(at) {
    clock.enable({ apis: ['Date', 'setInterval'], now: at });
    db = openDatabase(dir);
    app = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 });
    server = app.listen(0);
    await new Promise(resolve => server.once('listening', resolve));
  }
  await start(Date.now());
  t.after(() => {
    close();
    if (disk) rmSync(dir, { recursive: true, force: true });
  });
  async function api(method, path, token, body, run) {
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }),
        ...(run && { 'x-activity-run': run }) },
      body: JSON.stringify(body),
    });
    const answer = await response.json();
    assert.equal(response.status, 200, path + ' ' + JSON.stringify(answer.error));
    return answer;
  }
  const password = 'password123';
  const { token, user } = await api('POST', 'signup', null, { email: 'player@example.com', username: 'player', password });
  return {
    api, token, clock,
    updating: () => app.locals.serverUpdating(),
    rows: () => db.prepare('SELECT count(*) AS n FROM game_play WHERE user_id = ?').get(user.id).n,
    login: async () => (await api('POST', 'login', null, { login: 'player@example.com', password })).token,
    enable: enabled => api('PUT', 'me/game-history', token, { enabled }),
    status: status => api('PUT', 'me/status', token, { status }),
    report: (name, extra = {}, from = token) => api('PUT', 'me/activity', from, { name, ...extra }),
    card: (viewer = token) => api('GET', 'users/' + user.id, viewer),
    async restart() {
      const at = Date.now();
      close();
      await start(at);
    },
  };
}

function played(name, ms) {
  return { name, hours24: ms, days7: ms, days30: ms };
}

test('the 20 minutes shown on the profile survive a restart mid-game and keep accumulating once', async t => {
  const { clock, report, card, enable, restart, rows } = await setup(t, { disk: true });
  assert.equal((await card()).gameHistory, null);
  await enable(true);
  const game = 'Zenless Zone Zero';
  await report(game, { since: Date.now() - 12 * 60 * minute });
  for (let i = 1; i <= 20; i++) {
    clock.tick(minute);
    if (i % 3 === 0) await report(game);
    else await card();
  }
  const shown = [played(game, 20 * minute)];
  assert.deepEqual((await card()).gameHistory, shown);
  assert.equal(rows(), 1);
  await restart();
  const back = await card();
  assert.deepEqual(back.gameHistory, shown);
  assert.equal(back.user.activity, undefined);
  clock.setTime(Date.now() + 2 * minute);
  await report(game);
  clock.tick(25e3);
  await report(null);
  await restart();
  assert.deepEqual((await card()).gameHistory, [played(game, 20 * minute + 25e3)]);
  assert.equal(rows(), 2);
  await enable(false);
  await restart();
  assert.equal((await card()).gameHistory, null);
  await enable(true);
  assert.deepEqual((await card()).gameHistory, []);
});

test('a short session is saved on a server update even if nobody opened the profile', async t => {
  const { clock, report, card, enable, restart, updating, api, token } = await setup(t, { disk: true });
  await enable(true);
  await report('Portal');
  clock.tick(11e3);
  await api('GET', 'me', token);
  clock.tick(2e3);
  updating();
  await restart();
  assert.deepEqual((await card()).gameHistory, [played('Portal', 11e3)]);
});

test('confirmed time is durable between reports even when the server restarts without warning', async t => {
  const { clock, report, card, enable, restart, api, token } = await setup(t, { disk: true });
  await enable(true);
  await report('Portal');
  clock.tick(32e3);
  await api('GET', 'me', token);
  clock.tick(13e3); // the regular presence sweep, without a profile read or another game report
  await restart();
  assert.deepEqual((await card()).gameHistory, [played('Portal', 32e3)]);
});

test('a second sign-in cannot clear a desktop game or add time after the desktop disappears', async t => {
  const { clock, login, card, report, enable, api, token } = await setup(t);
  const phone = await login();
  await enable(true);
  await report('Celeste');
  clock.tick(35e3);
  await api('GET', 'me', token);
  await report(null, {}, phone);
  assert.equal((await card(phone)).user.activity?.name, 'Celeste');
  for (let i = 0; i < 12; i++) {
    clock.tick(30e3);
    await api('GET', 'me', phone);
  }
  const back = await card();
  assert.equal(back.user.activity, undefined);
  assert.deepEqual(back.gameHistory, [played('Celeste', 35e3)]);
});

test('a short game survives an abrupt app exit while the same account stays online elsewhere', async t => {
  const { clock, login, card, report, enable, api } = await setup(t);
  const other = await login();
  await enable(true);
  await report('Portal');
  clock.tick(20e3);
  const shown = (await card()).gameHistory;
  assert.deepEqual(shown, [played('Portal', 20e3)]);
  for (let i = 0; i < 12; i++) {
    clock.tick(30e3);
    await api('GET', 'me', other);
  }
  await report(null); // reopening the app with no game running
  assert.deepEqual((await card()).gameHistory, shown);
});

test('a quick restart with the same sign-in cannot add the time the app was closed', async t => {
  const { clock, api, token, card, enable } = await setup(t);
  const playing = run => api('PUT', 'me/activity', token, { name: 'Hades' }, run);
  const touch = run => api('GET', 'me', token, undefined, run);
  await enable(true);
  const first = await playing('one');
  clock.tick(11e3);
  await touch('one');
  clock.tick(30e3); // crashed, opening again before the usual 60-second timeout
  await touch('two');
  const back = await playing('two');
  assert.equal(back.activity.since, first.activity.since);
  assert.deepEqual((await card()).gameHistory, [played('Hades', 11e3)]);
  clock.tick(8e3);
  await touch('two');
  clock.tick(15e3); // crashed again, this time no game on reopening
  await touch('three');
  await api('PUT', 'me/activity', token, { name: null }, 'three');
  assert.deepEqual((await card()).gameHistory, [played('Hades', 19e3)]);
});

test('desktop requests alone cannot keep an unreported game alive forever', async t => {
  const { clock, card, report, enable, api, token } = await setup(t);
  await enable(true);
  await report('Portal');
  for (let i = 0; i < 9; i++) {
    clock.tick(30e3);
    await api('GET', 'me', token);
  }
  clock.tick(30e3);
  const expired = await card();
  assert.equal(expired.user.activity, undefined);
  assert.deepEqual(expired.gameHistory, [played('Portal', 270e3)]);
});

test('a game swap and a quick relaunch never count an app, a closed interval or a client start time twice', async t => {
  const { clock, card, report, enable } = await setup(t);
  await enable(true);
  const since = Date.now() - 3 * minute;
  await report('Hades', { since });
  clock.tick(30e3);
  await report('Celeste');
  clock.tick(15e3);
  await report('Hades', { kind: 'using' });
  clock.tick(10e3);
  await report(null);
  clock.tick(5e3);
  await report('Hades', { since });
  clock.tick(5e3);
  await report(null);
  const totals = [played('Hades', 35e3), played('Celeste', 15e3)];
  assert.deepEqual((await card()).gameHistory, totals);
  assert.deepEqual((await card()).gameHistory, totals);
});

test('missed heartbeats expire without losing confirmed time or crediting the gap before cleanup', async t => {
  const { clock, report, card, enable, api, token } = await setup(t);
  await enable(true);
  await report('Portal');
  clock.tick(25e3);
  await api('GET', 'me', token);
  // The next request can arrive before the expiry timer runs, e.g. after sleep.
  clock.setTime(Date.now() + 10 * minute);
  const resumed = await report('Portal');
  assert.equal(resumed.activity.since, Date.now());
  clock.tick(15e3);
  await report('Editor', { kind: 'using' });
  clock.tick(20e3);
  await report(null);
  assert.deepEqual((await card()).gameHistory, [played('Portal', 40e3)]);
});

test('status changes split recorded time and an explicit opt-out clears only the history', async t => {
  const { clock, report, card, enable, status } = await setup(t);
  await report('Hades');
  clock.tick(15e3);
  await enable(true);
  clock.tick(20e3);
  await enable(true);
  clock.tick(10e3);
  await status('offline');
  clock.tick(45e3);
  await report('Hades');
  await status('idle');
  clock.tick(10e3);
  await report(null);
  assert.deepEqual((await card()).gameHistory, [played('Hades', 40e3)]);
  await report('Portal');
  clock.tick(5e3);
  await enable(false);
  assert.equal((await card()).user.activity.name, 'Portal');
  await enable(true);
  await status('offline'); // same millisecond as opt-in
  clock.tick(20e3);
  await report(null);
  assert.deepEqual((await card()).gameHistory, []);
});

test('signing out the desktop saves the last partial minute and clears presence immediately', async t => {
  const { api, token, clock, login, report, card, enable } = await setup(t);
  const other = await login();
  await enable(true);
  await report('Celeste');
  clock.tick(12e3);
  await api('POST', 'logout', token);
  const saved = await card(other);
  assert.equal(saved.user.activity, undefined);
  assert.deepEqual(saved.gameHistory, [played('Celeste', 12e3)]);
});

test('only the reporting device can stop game, screen and music activity, including at sign-out', async t => {
  const { api, token, clock, login, report, card, enable } = await setup(t);
  const other = await login();
  const { group } = await api('POST', 'groups', token, { name: 'Games' });
  const room = group.rooms[0].id;
  await enable(true);
  await report('Portal');
  await api('PUT', 'me/streaming', token, { room });
  await api('PUT', 'me/listening', token, { window: 'Band - Title' });
  await report(null, {}, other);
  await api('PUT', 'me/streaming', other, {});
  await api('PUT', 'me/listening', other, {});
  const shared = (await card(other)).user;
  assert.equal(shared.activity?.name, 'Portal');
  assert.equal(shared.streaming?.room, room);
  assert.equal(shared.listening?.title, 'Title');
  clock.tick(15e3);
  await api('POST', 'logout', token);
  const ended = await card(other);
  for (const field of ['activity', 'streaming', 'listening']) assert.equal(ended.user[field], undefined);
  assert.deepEqual(ended.gameHistory, [played('Portal', 15e3)]);
});

test('an unrelated logout leaves the game in progress, while sign-out everywhere ends it', async t => {
  const { api, token, clock, login, report, card, enable } = await setup(t);
  const other = await login();
  await enable(true);
  await report('Portal');
  clock.tick(10e3);
  await api('POST', 'logout', other);
  assert.equal((await card()).user.activity.name, 'Portal');
  clock.tick(10e3);
  await api('POST', 'logout-all', token, { password: 'password123' });
  const saved = await card(await login());
  assert.equal(saved.user.activity, undefined);
  assert.deepEqual(saved.gameHistory, [played('Portal', 20e3)]);
});

test('rolling windows clip saved sessions after a restart', async t => {
  const { clock, report, card, enable, restart } = await setup(t, { disk: true });
  await enable(true);
  const start = Date.now();
  await report('Portal');
  clock.tick(40e3);
  await report(null);
  await restart();
  for (const [days, hours24, days7, days30] of [[1, 20000, 40000, 40000], [7, 0, 20000, 40000], [30, 0, 0, 20000]]) {
    clock.setTime(start + days * day + 20e3);
    assert.deepEqual((await card()).gameHistory, [{ name: 'Portal', hours24, days7, days30 }]);
  }
  clock.setTime(start + 30 * day + 40e3);
  assert.deepEqual((await card()).gameHistory, []);
});
