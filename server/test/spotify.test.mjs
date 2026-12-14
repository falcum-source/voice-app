// "Listening on Spotify": linking an account through Spotify's sign-in, what's playing showing to others (and not
// while paused, hidden or offline), and unlinking. Spotify itself is faked.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createSpotify, nowPlayingFrom } from '../spotify.mjs';

const song = (id, name, progress = 30e3, extra = {}) => ({
  is_playing: true, currently_playing_type: 'track', progress_ms: progress,
  item: { id, type: 'track', name, duration_ms: 200e3, artists: [{ name: 'The Band' }, { name: 'A Friend' }],
    album: { name: 'First Album', images: [{ url: 'https://i.scdn.co/image/big', width: 640 }, { url: 'https://i.scdn.co/image/mid', width: 300 },
      { url: 'https://i.scdn.co/image/small', width: 64 }] },
    external_urls: { spotify: `https://open.spotify.com/track/${id}` }, ...extra },
});

test('what Spotify says is playing, kept small', () => {
  const at = 1_000_000;
  assert.deepEqual(nowPlayingFrom(song('abc', 'Hello'), at), {
    kind: 'track', id: 'abc', title: 'Hello', artist: 'The Band, A Friend', album: 'First Album', image: 'https://i.scdn.co/image/mid',
    url: 'https://open.spotify.com/track/abc', duration: 200e3, started: at - 30e3,
  });
  assert.equal(nowPlayingFrom({ ...song('abc', 'Hello'), is_playing: false }), null);
  assert.equal(nowPlayingFrom({ is_playing: true, currently_playing_type: 'ad', item: null }), null);
  // A picture or link from anywhere else is left out.
  const odd = nowPlayingFrom(song('x', 'Odd', 0, { album: { name: 'A', images: [{ url: 'https://evil.example/x.png', width: 300 }] },
    external_urls: { spotify: 'https://evil.example/' } }));
  assert.equal(odd.image, undefined);
  assert.equal(odd.url, undefined);
  const episode = nowPlayingFrom({ is_playing: true, currently_playing_type: 'episode', progress_ms: 0,
    item: { id: 'ep', type: 'episode', name: 'Episode 1', show: { name: 'A Podcast' }, images: [{ url: 'https://i.scdn.co/image/ep', width: 300 }] } });
  assert.equal(episode.kind, 'episode');
  assert.equal(episode.artist, 'A Podcast');
  assert.equal(episode.image, 'https://i.scdn.co/image/ep');
});

test('a linked Spotify account shows what’s playing, until it’s paused, hidden or unlinked', async () => {
  // Spotify, faked: what's playing for each access token, and the codes and tokens it gives out.
  let playing = null, refreshes = 0, revoked = false;
  const answer = (status, json, headers = {}) => new Response(json === undefined ? null : JSON.stringify(json),
    { status, headers: { 'content-type': 'application/json', ...headers } });
  const fakeFetch = async (url, options = {}) => {
    const { pathname } = new URL(url);
    if (pathname === '/api/token') {
      const body = new URLSearchParams(options.body);
      assert.match(options.headers.authorization, /^Basic /);
      if (body.get('grant_type') === 'authorization_code') {
        if (body.get('code') !== 'good-code') return answer(400, { error: 'invalid_grant' });
        assert.match(body.get('redirect_uri'), /\/spotify-auth$/);
        return answer(200, { access_token: 'access-1', refresh_token: 'refresh-1', expires_in: 3600 });
      }
      refreshes++;
      if (revoked) return answer(400, { error: 'invalid_grant', error_description: 'Refresh token revoked' });
      return answer(200, { access_token: 'access-2', expires_in: 3600 });
    }
    if (pathname === '/v1/me') return answer(200, { id: 'coolperson', display_name: 'Cool Person' });
    if (pathname === '/v1/me/player/currently-playing' && revoked) return answer(401, { error: { status: 401, message: 'The access token expired' } });
    if (pathname === '/v1/me/player/currently-playing') return playing ? answer(200, playing) : new Response(null, { status: 204 });
    return answer(404, {});
  };
  const spotify = createSpotify({ clientId: 'client', clientSecret: 'secret', fetchImpl: fakeFetch });
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, spotify, spotifyCheckMs: 40, spotifyTickMs: 15 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  after(() => { server.closeAllConnections(); server.close(); });
  const at = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(at + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json() };
  };
  const person = async username => {
    const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
    return { token: body.token, id: body.user.id, username: body.user.username };
  };
  const [cool, fan] = [await person('coolcool'), await person('fanfanfan')];
  await api('POST', '/api/friends', { token: cool.token, body: { username: fan.username } });
  await api('POST', `/api/friends/${cool.id}/accept`, { token: fan.token });
  const card = async () => (await api('GET', `/api/users/${cool.id}`, { token: fan.token })).body.user.listening;
  const inFriends = async () => (await api('GET', '/api/friends', { token: fan.token })).body.friends.find(f => f.id === cool.id).listening;
  const until = async check => { for (let i = 0; i < 150 && !await check(); i++) await new Promise(r => setTimeout(r, 20)); };

  assert.deepEqual((await api('GET', '/api/me/spotify', { token: cool.token })).body, { ready: true, linked: false, show: true });

  // Linking: the app gets Spotify's sign-in address; Spotify sends the browser back with a code and the same state.
  const { url } = (await api('POST', '/api/me/spotify/link', { token: cool.token })).body;
  const asked = new URL(url);
  assert.equal(asked.host, 'accounts.spotify.com');
  assert.equal(asked.searchParams.get('client_id'), 'client');
  assert.equal(asked.searchParams.get('scope'), 'user-read-currently-playing user-read-playback-state');
  const state = asked.searchParams.get('state');
  // A made-up state links nothing.
  assert.match(await (await fetch(`${at}/spotify-auth?state=madeup&code=good-code`)).text(), /run out/);
  assert.equal((await api('GET', '/api/me/spotify', { token: cool.token })).body.linked, false);
  // Spotify sends the browser back: a page asks whether to link it to this account, and pressing Link does it.
  const confirm = body => fetch(`${at}/spotify-auth`, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body });
  assert.match(await (await fetch(`${at}/spotify-auth?state=${state}&code=good-code`)).text(), /Link Spotify to[^<]*\?/);
  const page = await (await confirm(`state=${state}&code=good-code`)).text();
  assert.match(page, /Linked as Cool Person/);
  assert.match(await (await fetch(`${at}/spotify-auth?state=${state}&code=good-code`)).text(), /run out/); // only once
  assert.deepEqual((await api('GET', '/api/me/spotify', { token: cool.token })).body, { ready: true, linked: true, name: 'Cool Person', show: true });
  // Only the refresh token is kept, and not as it is.
  const kept = db.prepare('SELECT spotify_token FROM users WHERE id = ?').get(cool.id).spotify_token;
  assert.ok(kept && !kept.includes('refresh-1'));
  assert.equal(spotify.open(kept), 'refresh-1');

  // Nothing playing: nothing shows. A song: it shows to the people who see her, with how far in it is.
  assert.equal(await card(), undefined);
  playing = song('abc', 'Hello');
  await until(async () => (await card())?.title === 'Hello');
  const shown = await card();
  assert.deepEqual({ ...shown, started: 0 }, { on: 'spotify', kind: 'track', title: 'Hello', artist: 'The Band, A Friend', album: 'First Album',
    image: 'https://i.scdn.co/image/mid', url: 'https://open.spotify.com/track/abc', duration: 200e3, started: 0 });
  assert.ok(Math.abs(shown.started - (Date.now() - 30e3)) < 5e3);
  assert.equal((await inFriends()).title, 'Hello');
  assert.equal((await api('GET', '/api/me/spotify', { token: cool.token })).body.listening.title, 'Hello');
  // A title with swearing in it is left out; the rest still shows.
  playing = song('def', 'What the fuck');
  await until(async () => (await card())?.url === 'https://open.spotify.com/track/def');
  assert.equal((await card()).title, undefined);
  assert.equal((await card()).artist, 'The Band, A Friend');

  // Paused: gone.
  playing = { ...song('def', 'x'), is_playing: false };
  await until(async () => await card() === undefined);
  // Hidden by her: gone, and not asked for.
  playing = song('ghi', 'Again');
  await until(async () => (await card())?.title === 'Again');
  assert.equal((await api('PUT', '/api/me/spotify', { token: cool.token, body: { show: false } })).body.show, false);
  assert.equal(await card(), undefined);
  await api('PUT', '/api/me/spotify', { token: cool.token, body: { show: true } });
  await until(async () => (await card())?.title === 'Again');
  // Showing as offline: hidden.
  await api('PUT', '/api/me/status', { token: cool.token, body: { status: 'offline' } });
  assert.equal(await card(), undefined);
  await api('PUT', '/api/me/status', { token: cool.token, body: { status: 'online' } });

  // Unlinked: gone, and nothing kept.
  await until(async () => (await card())?.title === 'Again');
  assert.deepEqual((await api('DELETE', '/api/me/spotify', { token: cool.token })).body, { ready: true, linked: false, show: true });
  assert.equal(await card(), undefined);
  assert.equal(db.prepare('SELECT spotify_token FROM users WHERE id = ?').get(cool.id).spotify_token, null);
  assert.ok(refreshes === 0); // the first access token was still good

  // Linked again, then the permission is taken back in Spotify: unlinked by itself once the token runs out.
  const again = new URL((await api('POST', '/api/me/spotify/link', { token: cool.token })).body.url).searchParams.get('state');
  await confirm(`state=${again}&code=good-code`);
  await until(async () => (await card())?.title === 'Again');
  revoked = true;
  // Spotify stops taking the access token, and won't give a new one: unlinked by itself, and gone from her card.
  await until(async () => !(await api('GET', '/api/me/spotify', { token: cool.token })).body.linked);
  assert.ok(refreshes > 0);
  assert.equal(await card(), undefined);
  assert.equal(db.prepare('SELECT spotify_token FROM users WHERE id = ?').get(cool.id).spotify_token, null);
});

test('the Spotify app on a computer says what’s playing, without a linked account', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  after(() => { server.closeAllConnections(); server.close(); });
  const at = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(at + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json() };
  };
  const person = async username => {
    const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
    return { token: body.token, id: body.user.id, username: body.user.username };
  };
  const [dj, fan] = [await person('djdjdj'), await person('fanfan')];
  await api('POST', '/api/friends', { token: dj.token, body: { username: fan.username } });
  await api('POST', `/api/friends/${dj.id}/accept`, { token: fan.token });
  const card = async () => (await api('GET', `/api/users/${dj.id}`, { token: fan.token })).body.user.listening;

  // "Artist - Song": split at the first " - " (a song's own " - Remastered" stays in its title).
  const said = await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'The Band - Hello - Remastered 2011' } });
  assert.equal(said.body.listening.title, 'Hello - Remastered 2011');
  const shown = await card();
  assert.deepEqual({ ...shown, started: 0 }, { on: 'spotify', kind: 'track', title: 'Hello - Remastered 2011', artist: 'The Band', started: 0,
    url: 'https://open.spotify.com/search/Hello%20-%20Remastered%202011%20The%20Band' });
  assert.equal((await api('GET', '/api/friends', { token: fan.token })).body.friends.find(f => f.id === dj.id).listening.artist, 'The Band');
  // The same song again keeps its start; a title that isn't a song ("Spotify Free", paused) ends it.
  await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'The Band - Hello - Remastered 2011' } });
  assert.equal((await card()).started, shown.started);
  await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'Spotify Free' } });
  assert.equal(await card(), undefined);
  // Swearing: that part is left out, and so is the search link (it has the words in it).
  await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'The Band - Fuck this' } });
  assert.deepEqual(Object.keys(await card()).sort(), ['artist', 'kind', 'on', 'started']);
  // Turned off: not shown, and not kept while it's off.
  await api('PUT', '/api/me/spotify', { token: dj.token, body: { show: false } });
  assert.equal(await card(), undefined);
  assert.equal((await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'The Band - Hello' } })).body.listening, null);
  assert.equal(await card(), undefined);
  await api('PUT', '/api/me/spotify', { token: dj.token, body: { show: true } });
  await api('PUT', '/api/me/listening', { token: dj.token, body: { window: 'The Band - Hello' } });
  assert.equal((await card()).title, 'Hello');
  // Showing as offline: hidden. {}: over.
  await api('PUT', '/api/me/status', { token: dj.token, body: { status: 'offline' } });
  assert.equal(await card(), undefined);
  await api('PUT', '/api/me/status', { token: dj.token, body: { status: 'online' } });
  assert.equal((await card()).title, 'Hello');
  await api('PUT', '/api/me/listening', { token: dj.token, body: {} });
  assert.equal(await card(), undefined);
});

test('without Spotify’s keys, linking says it isn’t set up', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const at = `http://127.0.0.1:${server.address().port}`;
  const { body } = await (await fetch(`${at}/api/signup`, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: 'nokeys@example.com', username: 'nokeys', password: 'password123' }) })).json().then(b => ({ body: b }));
  const headers = { 'content-type': 'application/json', authorization: 'Bearer ' + body.token };
  assert.deepEqual(await (await fetch(`${at}/api/me/spotify`, { headers })).json(), { ready: false, linked: false, show: true });
  assert.equal((await fetch(`${at}/api/me/spotify/link`, { method: 'POST', headers })).status, 503);
  server.closeAllConnections(); server.close();
});
