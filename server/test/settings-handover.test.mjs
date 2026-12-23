// What people set while a live update runs two copies of the server: the new copy, which read everyone's channels,
// Spotify account and custom status when it started, has what they changed at the old one after that.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createSpotify } from '../spotify.mjs';

// Copies of the server on one database file, each with a connection of its own, and Spotify, Twitch and YouTube faked.
function site(t, options = {}) {
  t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: Date.UTC(2026, 11, 1, 12) });
  const dir = mkdtempSync(join(tmpdir(), 'settings-'));
  const servers = [];
  t.after(() => {
    t.mock.timers.reset();
    for (const s of servers) s.close();
    rmSync(dir, { recursive: true, force: true });
  });
  // Each code Spotify gives out is the account's name and its tokens too, and what plays for it is in `songs`. `gone`:
  // refresh tokens it takes no more. `refreshed`: the new one it hands out with an answer, and what that waits for.
  const songs = {}, gone = new Set(), live = {};
  const refreshed = { hold: null, next: null };
  const answer = (status, json) => new Response(JSON.stringify(json), { status, headers: { 'content-type': 'application/json' } });
  const spotify = createSpotify({ clientId: 'client', clientSecret: 'secret', fetchImpl: async (url, { body, headers }) => {
    const { pathname } = new URL(url), who = headers.authorization.replace('Bearer ', '');
    if (pathname === '/api/token') {
      const asked = new URLSearchParams(body);
      if (asked.get('code')) return answer(200, { access_token: asked.get('code'), refresh_token: asked.get('code'), expires_in: 3600 });
      const token = asked.get('refresh_token'), next = refreshed.next;
      await refreshed.hold;
      if (gone.has(token)) return answer(400, { error: 'invalid_grant' });
      return answer(200, { access_token: token, ...(next && { refresh_token: next }), expires_in: 3600 });
    }
    if (pathname === '/v1/me') return answer(200, { id: who, display_name: who });
    const name = songs[who];
    if (!name) return new Response(null, { status: 204 });
    return answer(200, { is_playing: true, currently_playing_type: 'track', progress_ms: 0, item: { id: name, name, duration_ms: 200e3 } });
  } });
  const liveChannels = { check: async (_, channel) => live[channel] ? { live: true, url: `https://example.com/${channel}` } : { live: false } };
  async function copy() {
    const db = openDatabase(dir);
    const app = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, spotify, liveChannels, ...options });
    const server = app.listen(0, '127.0.0.1');
    await new Promise(resolve => server.once('listening', resolve));
    const base = `http://127.0.0.1:${server.address().port}`;
    async function api(method, path, who, body) {
      const response = await fetch(base + path, {
        method, headers: { 'content-type': 'application/json', ...(who && { authorization: 'Bearer ' + who.token }) },
        ...(body && { body: JSON.stringify(body) }),
      });
      const json = await response.json();
      assert.equal(response.status, 200, `${path} ${JSON.stringify(json)}`);
      return json;
    }
    let closed = false;
    const me = {
      db, api,
      channels: (who, twitch, youtube, show) => api('PUT', '/api/me/channels', who, { twitch, youtube, show }),
      status: (who, text, emoji, clearAfter) => api('PUT', '/api/me/custom-status', who, { text, emoji, clearAfter }),
      async link(who, code) {
        const { url } = await api('POST', '/api/me/spotify/link', who);
        const page = await fetch(base + '/spotify-auth', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
          body: new URLSearchParams({ state: new URL(url).searchParams.get('state'), code }) });
        assert.match(await page.text(), /Linked as/);
      },
      // [who] as [viewer] sees them on their card, and whether their Spotify is linked and shown as they see it.
      async look(viewer, who) {
        const { user } = await api('GET', `/api/users/${who.id}`, viewer);
        return { status: user.customStatus?.text, channels: user.channels?.map(c => c.channel), live: user.live?.map(c => c.channel),
          song: user.listening?.title };
      },
      async spotify(who) {
        const { linked, name, show } = await api('GET', '/api/me/spotify', who);
        return linked ? `${name}${show ? '' : ' (hidden)'}` : null;
      },
      // Told that it's being replaced, and gone.
      handOver() { app.locals.serverUpdating(); me.close(); },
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
  }
  return { copy, songs, gone, live, refreshed };
}
// People who all are in one server.
async function people(on, ...names) {
  const all = {};
  let group;
  for (const username of names) {
    const { token, user } = await on.api('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' });
    all[username] = { token, id: user.id };
    if (group) await on.api('POST', '/api/groups/join', all[username], { code: group.inviteCode });
    else ({ group } = await on.api('POST', '/api/groups', all[username], { name: 'Squad' }));
  }
  return { ...all, group };
}
const mark = async (on, viewer, group) => (await on.api('GET', `/api/groups/${group.id}`, viewer)).mark;
async function until(check, what) {
  for (let i = 0; i < 250; i++) {
    if (await check()) return;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  assert.fail(`never: ${what}`);
}

test('channels changed at the old copy after the new one started', async t => {
  const { copy } = site(t);
  const old = await copy();
  const { ana, ben, cas, dan, eve } = await people(old, 'ana', 'ben', 'cas', 'dan', 'eve');
  for (const who of [ben, cas, dan]) await old.channels(who, 'before', '@before');
  const next = await copy();
  await old.channels(ben, 'after', '@before');
  await old.channels(cas, null, null); // unlinked
  await old.channels(dan, 'before', '@before', false); // not on the card any more
  await old.channels(eve, 'first', null);
  old.handOver();
  const cards = {};
  for (const [name, who] of Object.entries({ ben, cas, dan, eve })) cards[name] = (await next.look(ana, who)).channels;
  assert.deepEqual(cards, { ben: ['after', '@before'], cas: undefined, dan: undefined, eve: ['first'] });
  assert.deepEqual((await next.api('GET', '/api/me/channels', cas)).channels, { twitch: null, youtube: null });
  assert.equal((await next.api('GET', '/api/me/channels', dan)).show, false);
  // An app that doesn't say whether to show them keeps the choice made at the old copy.
  assert.equal((await next.channels(dan, 'other', null)).show, false);
});

test('a Spotify account linked, unlinked or hidden at the old copy after the new one started', async t => {
  const { copy } = site(t);
  const old = await copy();
  const { ana, ben, cas, dan } = await people(old, 'ana', 'ben', 'cas', 'dan');
  for (const who of [ana, ben, cas]) await old.link(who, 'before');
  const next = await copy();
  await old.link(ana, 'after');
  await old.api('DELETE', '/api/me/spotify', ben);
  await old.api('PUT', '/api/me/spotify', cas, { show: false });
  await old.link(dan, 'first');
  old.handOver();
  const linked = {};
  for (const [name, who] of Object.entries({ ana, ben, cas, dan })) linked[name] = await next.spotify(who);
  assert.deepEqual(linked, { ana: 'after', ben: null, cas: 'before (hidden)', dan: 'first' });
});

test('a custom status set or cleared at the old copy after the new one started', async t => {
  const { copy } = site(t);
  const old = await copy();
  const { ana, ben, cas, dan } = await people(old, 'ana', 'ben', 'cas', 'dan');
  for (const who of [ben, cas]) await old.status(who, 'before');
  const next = await copy();
  await old.status(ben, 'after');
  await old.status(cas, '');
  await old.status(dan, 'first');
  old.handOver();
  const statuses = {};
  for (const [name, who] of Object.entries({ ben, cas, dan })) statuses[name] = (await next.look(ana, who)).status;
  assert.deepEqual(statuses, { ben: 'after', cas: undefined, dan: 'first' });
});

test('what’s live and playing stays at the new copy, and stops for who unlinked at the old one: whoever looked is told', async t => {
  // Looked up once at the new copy, and not again during the test.
  const { copy, songs, live } = site(t, { liveCheckMs: 3600e3, spotifyCheckMs: 3600e3 });
  const old = await copy();
  const { ana, ben, cas, group } = await people(old, 'ana', 'ben', 'cas');
  for (const [who, name] of [[ben, 'ben'], [cas, 'cas']]) {
    await old.channels(who, name, null);
    await old.link(who, name);
    live[name] = true;
    songs[name] = `Song of ${name}`;
  }
  const next = await copy();
  for (const who of [ben, cas]) await next.api('GET', '/api/me', who); // here too
  t.mock.timers.tick(20e3);
  for (const who of [ben, cas]) {
    await until(async () => { const { live, song } = await next.look(ana, who); return live && song; }, 'live and playing');
  }
  const before = await mark(next, ana, group);
  const shown = await next.look(ana, ben);
  assert.deepEqual(shown, { status: undefined, channels: ['ben'], live: ['ben'], song: 'Song of ben' });

  // Another change of Ben's, and nothing that shows any more for Cas. Spotify and Twitch aren't asked again.
  delete live.ben;
  delete songs.ben;
  await old.status(ben, 'busy');
  await old.channels(cas, null, null);
  await old.api('DELETE', '/api/me/spotify', cas);
  assert.deepEqual(await next.look(ana, cas), { status: undefined, channels: undefined, live: undefined, song: undefined });
  assert.deepEqual(await next.look(ana, ben), { ...shown, status: 'busy' });
  assert.notEqual(await mark(next, ana, group), before);

  // The old copy goes without a word (as the standby of a live update does), and its last change is there as well.
  await old.api('PUT', '/api/me/spotify', ben, { show: false });
  old.close();
  assert.deepEqual(await next.look(ana, ben), { ...shown, status: 'busy', song: undefined });
  // From then on nothing is read again.
  const now = await mark(next, ana, group);
  await next.look(ana, ben);
  assert.equal(await mark(next, ana, group), now);
});

const kept = (on, who) => {
  const { t } = on.db.prepare('SELECT spotify_token AS t FROM users WHERE id = ?').get(who.id);
  return t && createSpotify({ clientId: 'client', clientSecret: 'secret' }).open(t);
};

test('a new copy still asking Spotify with the link from before doesn’t undo one made at the old copy', async t => {
  const { copy, gone, refreshed } = site(t);
  const old = await copy();
  const { ana } = await people(old, 'ana');
  await old.link(ana, 'before');
  const next = await copy();
  await next.api('GET', '/api/me', ana);
  let answered;
  refreshed.hold = new Promise(resolve => { answered = resolve; });
  t.mock.timers.tick(5e3); // it asks
  gone.add('before');
  await old.link(ana, 'after');
  answered();
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.equal(kept(old, ana), 'after');
  assert.equal(await next.spotify(ana), 'after');
});

test('nor does it link an account again that was unlinked at the old copy', async t => {
  const { copy, refreshed } = site(t);
  const old = await copy();
  const { ana, ben } = await people(old, 'ana', 'ben');
  await old.link(ana, 'ana');
  await old.link(ben, 'ben');
  const next = await copy();
  for (const who of [ana, ben]) await next.api('GET', '/api/me', who);
  let answered;
  refreshed.hold = new Promise(resolve => { answered = resolve; });
  refreshed.next = 'renewed'; // Spotify's answers come with a new token to keep
  t.mock.timers.tick(5e3);
  await old.api('DELETE', '/api/me/spotify', ana);
  answered();
  await until(() => kept(old, ben) === 'renewed', 'Ben’s new token kept');
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.equal(kept(old, ana), null);
  assert.equal(await next.spotify(ana), null);
});

test('a status whose time is up at the new copy, but was replaced at the old one, stays', async t => {
  const { copy } = site(t);
  const old = await copy();
  const { ana, ben } = await people(old, 'ana', 'ben');
  await old.status(ana, 'for a minute', '', 1);
  const next = await copy();
  await old.status(ana, 'for good');
  t.mock.timers.tick(75e3);
  assert.equal(next.db.prepare('SELECT custom_status AS s FROM users WHERE id = ?').get(ana.id).s, 'for good');
  assert.equal((await next.look(ben, ana)).status, 'for good');
});
