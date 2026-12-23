// Idle and custom statuses: you can choose idle, the app can say you've stepped away (you show as idle only while your
// chosen status is online), and a short custom status line shows wherever people see you.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, at = base } = {}) {
  const response = await fetch(at + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username, at = base) {
  const { body } = await api('POST', '/api/signup', { at, body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}

test('idle: chosen, or shown while away with online chosen; the old statuses still work', async () => {
  const [ana, ben] = [await person('ana'), await person('ben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  await befriend(ana, ben);
  const benInServer = async () =>
    (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.members.find(m => m.id === ben.id).status;
  const benInFriends = async () => (await api('GET', '/api/friends', { token: ana.token })).body.friends.find(f => f.id === ben.id).status;

  for (const status of ['online', 'dnd', 'offline', 'idle']) {
    assert.equal((await api('PUT', '/api/me/status', { token: ben.token, body: { status } })).status, 200);
    assert.equal(await benInServer(), status);
  }
  assert.equal((await api('GET', '/api/me', { token: ben.token })).body.user.status, 'idle');
  assert.equal((await api('GET', `/api/users/${ben.id}`, { token: ana.token })).body.user.status, 'idle');
  assert.equal((await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'away' } })).status, 400);

  // Stepped away with online chosen: idle to others, though his chosen status stays online.
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'online' } });
  assert.equal((await api('PUT', '/api/me/away', { token: ben.token, body: { away: 'yes' } })).status, 400);
  const away = await api('PUT', '/api/me/away', { token: ben.token, body: { away: true } });
  assert.deepEqual(away.body, { away: true, status: 'idle' });
  assert.equal(await benInServer(), 'idle');
  assert.equal(await benInFriends(), 'idle');
  assert.equal((await api('GET', '/api/me', { token: ben.token })).body.user.status, 'online');
  await api('PUT', '/api/me/away', { token: ben.token, body: { away: false } });
  assert.equal(await benInServer(), 'online');

  // Away never changes do not disturb or offline.
  await api('PUT', '/api/me/away', { token: ben.token, body: { away: true } });
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'dnd' } });
  await api('PUT', '/api/me/away', { token: ben.token, body: { away: true } });
  assert.equal(await benInServer(), 'dnd');
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'offline' } });
  assert.equal(await benInServer(), 'offline');
  // Choosing a status means he's back.
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'online' } });
  assert.equal(await benInServer(), 'online');
});

test('a custom status shows in member, friend and DM lists, on the profile card and in /api/me', async () => {
  const [cal, dee] = [await person('cal'), await person('dee')];
  const group = (await api('POST', '/api/groups', { token: cal.token, body: { name: 'Club' } })).body.group;
  await api('POST', '/api/groups/join', { token: dee.token, body: { code: group.inviteCode } });
  await befriend(cal, dee);
  const set = await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: '  Playing   Valorant ', emoji: '🎮' } });
  assert.equal(set.status, 200);
  const custom = { text: 'Playing Valorant', emoji: '🎮' };
  assert.deepEqual(set.body.customStatus, custom);

  const members = (await api('GET', `/api/groups/${group.id}`, { token: cal.token })).body.group.members;
  const member = members.find(m => m.id === dee.id);
  assert.deepEqual(member.customStatus, custom);
  assert.equal(member.status, 'online'); // the status is still there as before
  // People without one have no customStatus at all (the same answers as before).
  assert.ok(!('customStatus' in members.find(m => m.id === cal.id)));
  assert.ok(!('customStatus' in (await api('GET', '/api/me', { token: cal.token })).body.user));
  assert.deepEqual((await api('GET', '/api/friends', { token: cal.token })).body.friends.find(f => f.id === dee.id).customStatus, custom);
  assert.deepEqual((await api('GET', `/api/users/${dee.id}`, { token: cal.token })).body.user.customStatus, custom);
  assert.deepEqual((await api('GET', '/api/me', { token: dee.token })).body.user.customStatus, custom);
  const dm = (await api('POST', '/api/dms', { token: cal.token, body: { userIds: [dee.id] } })).body.dm;
  const listed = (await api('GET', '/api/dms', { token: cal.token })).body.dms.find(d => d.id === dm.id);
  assert.deepEqual(listed.members.find(m => m.id === dee.id).customStatus, custom);

  // Too long, or not one emoji: refused. Text alone or an emoji alone is fine.
  assert.equal((await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: 'x'.repeat(61) } })).status, 400);
  assert.equal((await api('PUT', '/api/me/custom-status', { token: dee.token, body: { emoji: '🎮 🎮' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: 'hi', clearAfter: -5 } })).status, 400);
  assert.deepEqual((await api('PUT', '/api/me/custom-status', { token: dee.token, body: { emoji: '☕' } })).body.customStatus, { emoji: '☕' });

  // With a time to clear: it carries when, and reads as gone once that has passed.
  const timed = (await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: 'Lunch', clearAfter: 60 } })).body.customStatus;
  assert.equal(timed.text, 'Lunch');
  assert.ok(timed.until > Date.now() + 59 * 60e3 && timed.until <= Date.now() + 60 * 60e3);
  await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: 'Soon gone', clearAfter: 0.001 } });
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.ok(!('customStatus' in (await api('GET', `/api/users/${dee.id}`, { token: cal.token })).body.user));

  // Clearing: no text and no emoji.
  await api('PUT', '/api/me/custom-status', { token: dee.token, body: { text: 'Back' } });
  assert.deepEqual((await api('PUT', '/api/me/custom-status', { token: dee.token, body: {} })).body, { customStatus: null });
  assert.ok(!('customStatus' in (await api('GET', '/api/me', { token: dee.token })).body.user));
});

test('a custom status can have a custom emoji (yours or a server\'s), sent apart so older apps show just the text', async () => {
  const fay = await person('fay');
  const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
  const mine = await (await fetch(`${base}/api/me/custom-emojis?name=cool_cat`, { method: 'POST', body: png,
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + fay.token } })).json();
  const token = `<:cool_cat:${mine.mine[0].id}>`;
  const set = await api('PUT', '/api/me/custom-status', { token: fay.token, body: { text: 'Chilling', emoji: token } });
  assert.deepEqual(set.body.customStatus, { text: 'Chilling', customEmoji: token });
  assert.deepEqual((await api('GET', '/api/me', { token: fay.token })).body.user.customStatus, { text: 'Chilling', customEmoji: token });
  // One that doesn't exist: refused.
  const gone = await api('PUT', '/api/me/custom-status', { token: fay.token, body: { emoji: '<:nope:00000000-0000-0000-0000-000000000000>' } });
  assert.equal(gone.status, 400);
});

test('custom statuses are kept when the server restarts', async () => {
  const db = openDatabase(':memory:');
  const first = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => first.once('listening', resolve));
  const eve = await person('eve', `http://127.0.0.1:${first.address().port}`);
  await api('PUT', '/api/me/custom-status', { at: `http://127.0.0.1:${first.address().port}`, token: eve.token,
    body: { text: 'Studying', emoji: '📚' } });
  first.closeAllConnections(); first.close();

  const second = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => second.once('listening', resolve));
  const me = await api('GET', '/api/me', { at: `http://127.0.0.1:${second.address().port}`, token: eve.token });
  assert.deepEqual(me.body.user.customStatus, { text: 'Studying', emoji: '📚' });
  second.closeAllConnections(); second.close();
});

test('a custom status can\'t have swearing or slurs; one set before loses its text at the next start', async () => {
  const fay = await person('fayeee');
  for (const text of ['n1gg4 lol', 'what the fuck', 'N.I.G.G.E.R']) {
    const bad = await api('PUT', '/api/me/custom-status', { token: fay.token, body: { text } });
    assert.equal(bad.status, 400, text);
  }
  assert.equal((await api('GET', '/api/me', { token: fay.token })).body.user.customStatus, undefined);
  assert.equal((await api('PUT', '/api/me/custom-status', { token: fay.token, body: { text: 'Assisting in class' } })).status, 200);

  // One saved before the filter: the text goes when the server starts, the emoji stays.
  const db = openDatabase(':memory:');
  const first = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => first.once('listening', resolve));
  const at1 = `http://127.0.0.1:${first.address().port}`;
  const [gus, hal] = [await person('gussie', at1), await person('halley', at1)];
  first.closeAllConnections(); first.close();
  db.prepare('UPDATE users SET custom_status = ?, custom_status_emoji = ? WHERE id = ?').run('fuck off', '😀', gus.id);
  db.prepare('UPDATE users SET custom_status = ? WHERE id = ?').run('nigga', hal.id);

  const second = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => second.once('listening', resolve));
  const at2 = `http://127.0.0.1:${second.address().port}`;
  assert.deepEqual((await api('GET', '/api/me', { at: at2, token: gus.token })).body.user.customStatus, { emoji: '😀' });
  assert.equal((await api('GET', '/api/me', { at: at2, token: hal.token })).body.user.customStatus, undefined);
  assert.equal(db.prepare('SELECT custom_status FROM users WHERE id = ?').get(hal.id).custom_status, null);
  second.closeAllConnections(); second.close();
});

test('what you’re playing shows to others while you play, and not while you show as offline', async () => {
  const [gamer, player] = [await person('gamer'), await person('player')];
  const group = (await api('POST', '/api/groups', { token: gamer.token, body: { name: 'Games' } })).body.group;
  await api('POST', '/api/groups/join', { token: player.token, body: { code: group.inviteCode } });
  const playerInServer = async () =>
    (await api('GET', `/api/groups/${group.id}`, { token: gamer.token })).body.group.members.find(m => m.id === player.id).activity;
  const playerCard = async () => (await api('GET', `/api/users/${player.id}`, { token: gamer.token })).body.user.activity;
  assert.equal(await playerCard(), undefined);

  const started = Date.now() - 60e3;
  const set = await api('PUT', '/api/me/activity', { token: player.token, body: { name: '  Hollow   Knight ', since: started } });
  assert.equal(set.status, 200);
  assert.deepEqual(set.body.activity, { kind: 'playing', name: 'Hollow Knight', since: started });
  assert.deepEqual(await playerCard(), { kind: 'playing', name: 'Hollow Knight', since: started });
  assert.equal((await playerInServer()).name, 'Hollow Knight');
  assert.equal((await api('GET', '/api/me', { token: player.token })).body.user.activity.name, 'Hollow Knight');
  // Said again: the same start, whatever the app sends.
  await api('PUT', '/api/me/activity', { token: player.token, body: { name: 'Hollow Knight', since: Date.now() } });
  assert.equal((await playerCard()).since, started);
  // A start in the future or long ago is taken as now.
  await api('PUT', '/api/me/activity', { token: player.token, body: { name: 'Celeste', since: Date.now() + 864e5 } });
  assert.ok(Math.abs((await playerCard()).since - Date.now()) < 5e3);

  // Hidden while she shows as offline.
  await api('PUT', '/api/me/status', { token: player.token, body: { status: 'offline' } });
  assert.equal(await playerCard(), undefined);
  assert.equal(await playerInServer(), undefined);
  await api('PUT', '/api/me/status', { token: player.token, body: { status: 'online' } });
  assert.equal((await playerCard()).name, 'Celeste');

  assert.equal((await api('PUT', '/api/me/activity', { token: player.token, body: { name: 'x'.repeat(65) } })).status, 400);
  for (const body of [{ name: ['Portal'] }, { name: 'Editor', kind: 'app' }]) {
    assert.equal((await api('PUT', '/api/me/activity', { token: player.token, body })).status, 400);
    assert.equal((await playerCard()).name, 'Celeste');
  }
  assert.equal((await api('PUT', '/api/me/game-history', { token: player.token, body: { enabled: 'false' } })).status, 400);
  assert.deepEqual((await api('PUT', '/api/me/activity', { token: player.token, body: { name: null } })).body, { activity: null });
  assert.equal(await playerCard(), undefined);
});

test('an app you added shows with your own text and its icon', async () => {
  const [ivy, jon] = [await person('ivyivy'), await person('jonjon')];
  await befriend(ivy, jon);
  const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from('rest of a picture')]);
  const set = await api('PUT', '/api/me/activity',
    { token: ivy.token, body: { name: 'Making beats', kind: 'using', icon: png.toString('base64') } });
  assert.equal(set.status, 200);
  assert.equal(set.body.activity.kind, 'using');
  const card = (await api('GET', `/api/users/${ivy.id}`, { token: jon.token })).body.user.activity;
  assert.equal(card.name, 'Making beats');
  assert.ok(card.icon);
  const icon = await fetch(`${base}/api/users/${ivy.id}/activity-icon`, { headers: { authorization: 'Bearer ' + jon.token } });
  assert.equal(icon.status, 200);
  assert.equal(icon.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await icon.arrayBuffer()), png);
  const iconStatus = async (viewer, version = card.icon) => {
    const response = await fetch(`${base}/api/users/${ivy.id}/activity-icon?v=${version}`,
      { headers: { authorization: 'Bearer ' + viewer.token } });
    await response.arrayBuffer();
    return response.status;
  };
  assert.equal(await iconStatus(jon), 200);
  assert.equal(await iconStatus(jon, 'previous-icon'), 404);
  assert.equal(await iconStatus(await person('unrelatedviewer')), 404);
  await api('POST', '/api/restricts/' + jon.id, { token: ivy.token });
  assert.equal(await iconStatus(jon), 404);
  await api('DELETE', '/api/restricts/' + jon.id, { token: ivy.token });
  assert.equal(await iconStatus(jon), 200);
  await api('PUT', '/api/me/status', { token: ivy.token, body: { status: 'offline' } });
  assert.equal(await iconStatus(jon), 404);
  await api('PUT', '/api/me/status', { token: ivy.token, body: { status: 'online' } });
  // Not a PNG, or too big: refused.
  assert.equal((await api('PUT', '/api/me/activity', { token: ivy.token, body: { name: 'x', icon: 'aGVsbG8=' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/activity',
    { token: ivy.token, body: { name: 'x', icon: Buffer.concat([png, Buffer.alloc(21e3)]).toString('base64') } })).status, 400);
  // Stopped: no icon either.
  await api('PUT', '/api/me/activity', { token: ivy.token, body: { name: null } });
  assert.equal((await fetch(`${base}/api/users/${ivy.id}/activity-icon`, { headers: { authorization: 'Bearer ' + jon.token } })).status, 404);
});

test('sharing your screen shows as streaming now, only to those who can get into that call', async () => {
  const [host, streamer, friend] = [await person('hosthost'), await person('streamer'), await person('farfriend')];
  const group = (await api('POST', '/api/groups', { token: host.token, body: { name: 'Stream team' } })).body.group;
  await api('POST', '/api/groups/join', { token: streamer.token, body: { code: group.inviteCode } });
  await befriend(streamer, friend);
  const room = group.rooms[0];
  const card = async viewer => (await api('GET', `/api/users/${streamer.id}`, { token: viewer.token })).body.user.streaming;
  const inServer = async () =>
    (await api('GET', `/api/groups/${group.id}`, { token: host.token })).body.group.members.find(m => m.id === streamer.id).streaming;
  const inFriends = async () =>
    (await api('GET', '/api/friends', { token: friend.token })).body.friends.find(f => f.id === streamer.id).streaming;
  assert.equal(await card(host), undefined);

  const set = await api('PUT', '/api/me/streaming', { token: streamer.token, body: { room: room.id } });
  assert.equal(set.status, 200);
  const since = set.body.streaming.since;
  assert.ok(Math.abs(since - Date.now()) < 5e3);
  // Someone in the server sees it, with where; a friend who isn't in it isn't told at all.
  const where = { since, server: group.id, serverName: 'Stream team', room: room.id, roomName: room.name };
  assert.deepEqual(await card(host), where);
  assert.deepEqual(await inServer(), where);
  assert.deepEqual((await api('GET', '/api/me', { token: streamer.token })).body.user.streaming, where);
  assert.equal(await card(friend), undefined);
  assert.equal(await inFriends(), undefined);
  // Said again: the same start.
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.equal((await api('PUT', '/api/me/streaming', { token: streamer.token, body: { room: room.id } })).body.streaming.since, since);

  // Hidden while she shows as offline.
  await api('PUT', '/api/me/status', { token: streamer.token, body: { status: 'offline' } });
  assert.equal(await card(host), undefined);
  assert.equal(await inServer(), undefined);
  await api('PUT', '/api/me/status', { token: streamer.token, body: { status: 'online' } });
  assert.equal((await card(host)).room, room.id);

  // In a DM's call: the one she's calling sees it, the others don't.
  const { dm } = (await api('POST', '/api/dms', { token: streamer.token, body: { userIds: [friend.id] } })).body;
  assert.equal((await api('PUT', '/api/me/streaming', { token: streamer.token, body: { call: dm.id } })).status, 200);
  const inCall = await card(friend);
  assert.deepEqual(inCall, { since: inCall.since, call: dm.id });
  assert.deepEqual(await inFriends(), inCall);
  assert.equal(await card(host), undefined);
  assert.equal(await inServer(), undefined);

  // Not a room or chat of hers: refused. Stopped: gone.
  assert.equal((await api('PUT', '/api/me/streaming', { token: friend.token, body: { room: room.id } })).status, 404);
  assert.equal((await api('PUT', '/api/me/streaming', { token: host.token, body: { call: dm.id } })).status, 404);
  assert.equal((await api('PUT', '/api/me/streaming', { token: streamer.token, body: { call: group.id } })).status, 404);
  assert.deepEqual((await api('PUT', '/api/me/streaming', { token: streamer.token, body: {} })).body, { streaming: null });
  assert.equal(await card(friend), undefined);
});

test('a linked Twitch or YouTube channel shows to everyone while it’s live', async () => {
  // What the sites would say, for the test to change.
  const sites = { 'twitch:coolstreamer': { live: false }, 'youtube:@CoolStreamer': { live: false } };
  const asked = [];
  const liveChannels = { check: async (on, channel) => { asked.push(`${on}:${channel}`); return sites[`${on}:${channel}`]; },
    exists: async (on, channel) => on === 'twitch' ? channel !== 'nobodyhere' : null };
  const second = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    liveChannels, liveCheckMs: 150, liveTickMs: 20 }).listen(0);
  await new Promise(resolve => second.once('listening', resolve));
  after(() => { second.closeAllConnections(); second.close(); });
  const at = `http://127.0.0.1:${second.address().port}`;
  const [cool, fan] = [await person('coolcool', at), await person('fanfanfan', at)];
  await api('POST', '/api/friends', { at, token: cool.token, body: { username: fan.username } });
  await api('POST', `/api/friends/${cool.id}/accept`, { at, token: fan.token });
  // The streams' pictures (addresses on this server) are kept aside in `pictures`, checked on their own below.
  const pictures = [];
  const plain = live => live?.map(({ picture, ...rest }) => { pictures.push(picture); return rest; });
  const card = async () => plain((await api('GET', `/api/users/${cool.id}`, { at, token: fan.token })).body.user.live);
  const onCard = async () => (await api('GET', `/api/users/${cool.id}`, { at, token: fan.token })).body.user.channels;
  const inFriends = async () => plain((await api('GET', '/api/friends', { at, token: fan.token })).body.friends.find(f => f.id === cool.id).live);
  const until = async check => { for (let i = 0; i < 100 && !await check(); i++) await new Promise(r => setTimeout(r, 20)); };

  // Typed as a link or a name: kept tidy. Something that isn't a channel is refused.
  assert.deepEqual((await api('GET', '/api/me/channels', { at, token: cool.token })).body, { channels: { twitch: null, youtube: null }, show: true, live: [] });
  assert.equal((await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: 'not a channel!' } })).status, 400);
  // A Twitch name nobody has (known with Twitch's API) is said at once.
  const nobody = await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: 'NobodyHere' } });
  assert.equal(nobody.status, 400);
  assert.match(nobody.body.error, /no Twitch channel called “nobodyhere”/);
  assert.equal(await onCard(), undefined);
  assert.equal((await api('PUT', '/api/me/channels', { at, token: cool.token, body: { youtube: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ' } })).status, 400);
  const set = await api('PUT', '/api/me/channels', { at, token: cool.token,
    body: { twitch: 'https://www.twitch.tv/CoolStreamer', youtube: 'youtube.com/@CoolStreamer/streams' } });
  assert.deepEqual(set.body, { channels: { twitch: 'coolstreamer', youtube: '@CoolStreamer' }, show: true, live: [] });
  assert.deepEqual(asked.sort(), ['twitch:coolstreamer', 'youtube:@CoolStreamer']); // looked at right away
  assert.equal(await card(), undefined);
  // The channels are on her card all the time, live or not, unless she chose not to show them. Only on the card.
  const shown = [{ on: 'twitch', channel: 'coolstreamer', url: 'https://www.twitch.tv/coolstreamer' },
    { on: 'youtube', channel: '@CoolStreamer', url: 'https://www.youtube.com/@CoolStreamer' }];
  assert.deepEqual(await onCard(), shown);
  assert.deepEqual((await api('GET', `/api/users/${cool.id}`, { at, token: cool.token })).body.user.channels, shown);
  assert.equal((await api('GET', '/api/friends', { at, token: fan.token })).body.friends.find(f => f.id === cool.id).channels, undefined);
  const hidden = await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: 'coolstreamer', youtube: '@CoolStreamer', show: false } });
  assert.deepEqual(hidden.body, { channels: { twitch: 'coolstreamer', youtube: '@CoolStreamer' }, show: false, live: [] });
  assert.equal(await onCard(), undefined);
  // An app that doesn't send the choice keeps it.
  assert.equal((await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: 'coolstreamer', youtube: '@CoolStreamer' } })).body.show, false);
  assert.equal((await api('GET', '/api/me/channels', { at, token: cool.token })).body.show, false);
  await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: 'coolstreamer', youtube: '@CoolStreamer', show: true } });
  assert.deepEqual(await onCard(), shown);

  // Live on Twitch: everyone who sees her sees it, with the link; a title with swearing is left out.
  const since = Date.now() - 60e3;
  sites['twitch:coolstreamer'] = { live: true, url: 'https://www.twitch.tv/coolstreamer', title: 'Ranked grind', game: 'Critical Ops', since };
  await until(async () => (await card())?.length === 1);
  const twitch = { on: 'twitch', channel: 'coolstreamer', url: 'https://www.twitch.tv/coolstreamer', title: 'Ranked grind', game: 'Critical Ops', since };
  assert.deepEqual(await card(), [twitch]);
  assert.deepEqual(await inFriends(), [twitch]);
  sites['youtube:@CoolStreamer'] = { live: true, url: 'https://www.youtube.com/watch?v=abcdefghijk', title: 'what the fuck is this' };
  await until(async () => (await card())?.length === 2);
  assert.deepEqual((await card())[1], { on: 'youtube', channel: '@CoolStreamer', url: 'https://www.youtube.com/watch?v=abcdefghijk' });
  // Each comes with the stream's picture there, fetched through this server.
  const [onTwitch, onYoutube] = pictures.slice(-2).map(p => new URL(p, 'http://x').searchParams.get('u'));
  assert.match(onTwitch, /^https:\/\/static-cdn\.jtvnw\.net\/previews-ttv\/live_user_coolstreamer-440x248\.jpg\?t=\d+$/);
  assert.match(onYoutube, /^https:\/\/i\.ytimg\.com\/vi\/abcdefghijk\/maxresdefault_live\.jpg\?t=\d+$/);

  // Not live any more: gone. A site that can't be read for a moment: what was known stays; for longer: gone too.
  sites['twitch:coolstreamer'] = { live: false };
  await until(async () => (await card())?.[0]?.on === 'youtube');
  sites['youtube:@CoolStreamer'] = null;
  const askedBefore = asked.filter(a => a.startsWith('youtube')).length;
  await until(() => asked.filter(a => a.startsWith('youtube')).length > askedBefore);
  assert.equal((await card())?.[0]?.on, 'youtube');
  await until(async () => await card() === undefined);
  assert.equal(await card(), undefined);
  // Hidden while she shows as offline; unlinked: gone for good.
  sites['youtube:@CoolStreamer'] = { live: true, url: 'https://www.youtube.com/watch?v=abcdefghijk' };
  await api('PUT', '/api/me/status', { at, token: cool.token, body: { status: 'offline' } });
  assert.equal(await card(), undefined);
  await api('PUT', '/api/me/status', { at, token: cool.token, body: { status: 'online' } });
  await until(async () => (await card())?.length === 1);
  const cleared = await api('PUT', '/api/me/channels', { at, token: cool.token, body: { twitch: '', youtube: null } });
  assert.deepEqual(cleared.body, { channels: { twitch: null, youtube: null }, show: true, live: [] });
  assert.equal(await card(), undefined);
  assert.equal(await onCard(), undefined);
});

test('a stream the app stopped saying is over after a while', async () => {
  const second = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, streamMs: 60 }).listen(0);
  await new Promise(resolve => second.once('listening', resolve));
  after(() => { second.closeAllConnections(); second.close(); });
  const at = `http://127.0.0.1:${second.address().port}`;
  const [ana, ben] = [await person('lapseana', at), await person('lapseben', at)];
  const group = (await api('POST', '/api/groups', { at, token: ana.token, body: { name: 'Lapse' } })).body.group;
  await api('POST', '/api/groups/join', { at, token: ben.token, body: { code: group.inviteCode } });
  const first = (await api('PUT', '/api/me/streaming', { at, token: ben.token, body: { room: group.rooms[0].id } })).body.streaming;
  assert.ok((await api('GET', `/api/users/${ben.id}`, { at, token: ana.token })).body.user.streaming);
  await new Promise(resolve => setTimeout(resolve, 90));
  assert.equal((await api('GET', `/api/users/${ben.id}`, { at, token: ana.token })).body.user.streaming, undefined);
  // Saying it again after that is a new stream.
  const again = (await api('PUT', '/api/me/streaming', { at, token: ben.token, body: { room: group.rooms[0].id } })).body.streaming;
  assert.ok(again.since > first.since);
});

test('game history is opt-in, groups games within rolling windows and clears on opt-out', async () => {
  const player = await person('historyplayer'), viewer = await person('historyviewer');
  const group = (await api('POST', '/api/groups', { token: viewer.token, body: { name: 'History' } })).body.group;
  const token = player.token;
  await api('POST', '/api/groups/join', { token, body: { code: group.inviteCode } });
  const card = async () => (await api('GET', '/api/users/' + player.id, { token: viewer.token })).body.gameHistory;
  const enable = enabled => api('PUT', '/api/me/game-history', { token, body: { enabled } });
  const report = (name, kind) => api('PUT', '/api/me/activity', { token, body: { name, kind } });
  assert.equal(await card(), undefined);
  assert.equal((await enable(true)).status, 200);
  await report('Studio', 'using');
  await report('Celeste');
  await report('Celeste');
  await report(null);
  const day = 864e5, at = Date.now();
  const add = db.prepare('INSERT INTO game_play VALUES (?, ?, ?, ?)');
  for (const days of [1, 7, 30]) add.run(player.id, 'Portal', at - days * day - 60000, at - days * day + 60000);
  const games = await card();
  assert.deepEqual(games.map(g => g.name), ['Celeste', 'Portal']);
  assert.ok(games[0].hours24 > 0);
  const portal = games[1];
  assert.ok(Math.abs(portal.hours24 - 60000) < 5000);
  assert.equal(portal.days7 - portal.hours24, 120000);
  assert.equal(portal.days30 - portal.days7, 120000);
  await api('POST', '/api/restricts/' + viewer.id, { token });
  assert.equal(await card(), undefined);
  await api('DELETE', '/api/restricts/' + viewer.id, { token });
  assert.equal((await card()).length, 2);
  await api('POST', '/api/blocks/' + viewer.id, { token });
  assert.equal(await card(), undefined);
  await api('DELETE', '/api/blocks/' + viewer.id, { token });
  assert.equal((await card()).length, 2);
  await api('PUT', '/api/me/status', { token, body: { status: 'offline' } });
  assert.equal(await card(), undefined);
  await enable(false);
  assert.equal(db.prepare('SELECT count(*) AS n FROM game_play WHERE user_id = ?').get(player.id).n, 0);
});
