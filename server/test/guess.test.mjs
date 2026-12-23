// Guess-the-rank channels (chat.mjs guessRoutes): clips with a hidden rank, one guess each, points and a leaderboard.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createCops } from '../cops.mjs';

// A stand-in for Critical Ops' API: Player123 is Gold now (rank 4) and was Platinum (5) at best this season.
const profile = { basic_info: { user_id: 42, name: 'Player123', player_level: { level: 57 } },
  stats: { seasonal_stats: [], ranked: { rank: 4, highest_rank: 5 } } };
const fetchImpl = async url => /usernames=gold%20star$/i.test(url)
  ? { ok: true, status: 200, json: async () => [{ ...profile, basic_info: { ...profile.basic_info, name: 'Gold Star' } }] }
  : /usernames=player123/i.test(url)
  ? { ok: true, status: 200, json: async () => [profile] }
  : { ok: false, status: 404, text: async () => JSON.stringify({ error: 'user_not_found' }) };
const cops = createCops({ apiKey: 'cops_' + 'a'.repeat(48), fetchImpl, log: { warn() {}, error() {} } });

const KEY = 'k'.repeat(32);
let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['gadmin@example.com'], cops, ticketsKey: KEY }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}
const MP4 = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(2048)]);
async function uploadVideo(channel, token) {
  const response = await fetch(`${base}/api/channels/${channel}/videos?width=1280&height=720`, {
    method: 'POST', headers: { 'content-type': 'application/octet-stream', authorization: 'Bearer ' + token }, body: MP4,
  });
  return (await response.json()).video.id;
}

test('guess the rank: only admins make one, ranks stay hidden until you guess, points and leaderboard', async () => {
  const [admin, ben, cy, eve] = [await person('gadmin'), await person('gben'), await person('gcy'), await person('geve')];
  const group = (await api('POST', '/api/groups', { token: admin.token, body: { name: 'Ranked' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });

  // Only Destinova's admins can make one, even in their own server.
  const bens = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'Mine' } })).body.group;
  assert.equal((await api('POST', `/api/groups/${bens.id}/channels`, { token: ben.token, body: { name: 'guess', kind: 'guess' } })).status, 403);
  const made = await api('POST', `/api/groups/${group.id}/channels`, { token: admin.token, body: { name: 'guess-the-rank', kind: 'guess' } });
  assert.equal(made.status, 200);
  const channel = made.body.channel.id;
  assert.equal((await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hi' } })).status, 400);

  let list = (await api('GET', `/api/channels/${channel}/guess`, { token: ben.token })).body;
  assert.equal(list.settings.ranks[0], 'Iron');
  assert.equal(list.canPost, true);
  assert.equal(list.canSetUp, false);

  // Looking up the player: the ranks they can post as (Gold now, Platinum at best).
  const lookup = `/api/channels/${channel}/guess/player?name=`;
  assert.equal((await api('GET', lookup + 'Gold+Star', { token: ben.token })).body.player.name, 'Gold Star');
  assert.equal((await api('GET', lookup + 'Gold%09Star', { token: ben.token })).status, 400);
  assert.equal((await api('GET', '/api/cops/player?name=Gold+Star', { token: ben.token })).status, 200);
  const looked = (await api('GET', `/api/channels/${channel}/guess/player?name=Player123`, { token: ben.token })).body.player;
  assert.deepEqual([looked.name, looked.current, looked.highest], ['Player123', 3, 4]);
  assert.equal((await api('GET', `/api/channels/${channel}/guess/player?name=Nobody`, { token: ben.token })).status, 404);

  // Posting a clip: an uploaded video, the player's in-game name, and a rank Critical Ops says they have.
  const video = await uploadVideo(channel, ben.token);
  const post = (who, body) => api('POST', `/api/channels/${channel}/guess`, { token: who.token, body: { videoId: video, ...body } });
  assert.equal((await post(ben, { rank: 99, ign: 'Player123' })).status, 400);
  assert.equal((await post(ben, { rank: 3 })).status, 400); // no name
  assert.equal((await post(ben, { rank: 3, ign: 'Nobody' })).status, 404);
  const lie = await post(ben, { rank: 8, ign: 'Player123' });
  assert.equal(lie.status, 400);
  assert.match(lie.body.error, /Gold \(highest this season: Platinum\)/);
  assert.equal((await post(cy, { rank: 3, ign: 'Player123' })).status, 404); // someone else's upload
  const clip = (await post(ben, { rank: 3, ign: 'gold star', note: 'Bind, attack' })).body.clip;
  assert.equal(clip.number, 1);
  assert.equal(clip.rank, 3); // your own clip shows its rank
  assert.equal(clip.checked, true);
  assert.equal(clip.ign, 'Gold Star'); // as the game spells it
  assert.equal((await post(ben, { rank: 3, ign: 'Player123' })).status, 404);

  // Others see it (unread) but not its rank until they guess.
  const unread = (await api('GET', `/api/groups/${group.id}`, { token: cy.token })).body.group.channels.find(c => c.id === channel).unread;
  assert.equal(unread, 1);
  list = (await api('GET', `/api/channels/${channel}/guess`, { token: cy.token })).body;
  assert.equal(list.clips.length, 1);
  assert.equal(list.clips[0].rank, undefined);
  assert.equal(list.clips[0].spread, undefined);
  assert.equal(list.clips[0].ign, undefined); // the name would give the rank away
  assert.equal(list.clips[0].checked, true);
  assert.equal(list.clips[0].note, 'Bind, attack');
  assert.equal(list.clips[0].author.username, 'Someone'); // who posted it would give the rank away too
  assert.equal(list.clips[0].author.id, '');
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: cy.token })).body.group.channels.find(c => c.id === channel).unread, 0);

  // One guess each, not on your own clip, and not from outside the server.
  assert.equal((await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: ben.token, body: { rank: 3 } })).status, 400);
  assert.equal((await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: eve.token, body: { rank: 3 } })).status, 404);
  const guessed = (await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: cy.token, body: { rank: 3 } })).body.clip;
  assert.equal(guessed.rank, 3);
  assert.equal(guessed.myGuess, 3);
  assert.equal(guessed.spread[3], 1);
  assert.equal(guessed.ign, 'Gold Star');
  assert.equal(shownName(guessed.author.username), 'gben'); // and who posted it
  const again = (await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: cy.token, body: { rank: 0 } })).body.clip;
  assert.equal(again.myGuess, 3);
  const adminGuess = (await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: admin.token, body: { rank: 4 } })).body.clip;
  assert.deepEqual(adminGuess.spread.slice(0, 5), [0, 0, 0, 1, 1]);
  assert.equal(adminGuess.guesses, 2);

  // Leaderboard: 3 for the exact rank, 1 for one off.
  list = (await api('GET', `/api/channels/${channel}/guess`, { token: ben.token })).body;
  assert.deepEqual(list.board.map(r => [shownName(r.user.username), r.points, r.exact]), [['gcy', 3, 1], ['gadmin', 1, 0]]);

  // Ranks: whoever can manage channels sets them.
  assert.equal((await api('PUT', `/api/channels/${channel}/guess-settings`, { token: ben.token, body: { ranks: ['A', 'B'] } })).status, 403);
  const set = await api('PUT', `/api/channels/${channel}/guess-settings`, { token: admin.token, body: { ranks: ['Low', 'Mid', 'High', 'Top', 'Pro'], intro: 'Guess!' } });
  assert.deepEqual(set.body.settings.ranks, ['Low', 'Mid', 'High', 'Top', 'Pro']);
  // With the Critical Ops check off, any of the ranks goes, without a name.
  await api('PUT', `/api/channels/${channel}/guess-settings`, { token: admin.token, body: { checkCops: false } });
  const free = (await api('POST', `/api/channels/${channel}/guess`, { token: cy.token, body: { videoId: await uploadVideo(channel, cy.token), rank: 1 } })).body.clip;
  assert.equal(free.checked, undefined);
  assert.equal((await api('DELETE', `/api/guess-clips/${free.id}`, { token: cy.token })).status, 200);

  // Deleting: the poster or a moderator.
  assert.equal((await api('DELETE', `/api/guess-clips/${clip.id}`, { token: cy.token })).status, 403);
  assert.equal((await api('DELETE', `/api/guess-clips/${clip.id}`, { token: ben.token })).status, 200);
  assert.equal((await fetch(`${base}/api/pictures/${video}`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);
  assert.equal((await api('GET', `/api/channels/${channel}/guess`, { token: ben.token })).body.clips.length, 0);
});

test('guess the rank: clips brought in with the site key, as an account that can post there', async () => {
  const [admin, bot, fan] = [await person('gadmin2'), await person('gclips'), await person('gfan')];
  // Only Destinova's admins make the channel: the first test's admin signs in again for it.
  const owner = (await api('POST', '/api/login', { body: { login: 'gadmin@example.com', password: 'password123' } })).body;
  const mine = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Clips' } })).body.group;
  for (const who of [bot, fan]) await api('POST', '/api/groups/join', { token: who.token, body: { code: mine.inviteCode } });
  const channel = (await api('POST', `/api/groups/${mine.id}/channels`, { token: owner.token, body: { name: 'guess', kind: 'guess' } })).body.channel.id;
  const general = (await api('GET', `/api/groups/${mine.id}`, { token: owner.token })).body.group?.channels?.find(c => c.kind === 'text')?.id;

  const send = (path, key, body, type = 'application/json') => fetch(base + path, {
    method: 'POST', headers: { 'content-type': type, ...(key && { authorization: 'Bearer ' + key }) }, body });
  const videos = `/api/admin/guess/${channel}/videos?as=gclips&width=1280&height=720`;
  assert.equal((await send(videos, 'wrong'.repeat(8), MP4, 'application/octet-stream')).status, 401);
  assert.equal((await send(videos, null, MP4, 'application/octet-stream')).status, 401);
  assert.equal((await send(videos.replace('gclips', 'nobody'), KEY, MP4, 'application/octet-stream')).status, 404);
  // Someone who isn't in the server can't be posted as, and only a guess-the-rank channel takes them.
  assert.equal((await send(videos.replace('gclips', 'gadmin2'), KEY, MP4, 'application/octet-stream')).status >= 400, true);
  assert.equal((await send(`/api/admin/guess/${general}/videos?as=gclips`, KEY, MP4, 'application/octet-stream')).status, 400);

  const listed = await (await fetch(base + '/api/admin/guess', { headers: { authorization: 'Bearer ' + KEY } })).json();
  assert.deepEqual(listed.channels.find(c => c.id === channel).ranks.slice(0, 2), ['Iron', 'Bronze']);
  assert.equal((await fetch(base + '/api/admin/guess')).status, 401);
  const up = await send(videos, KEY, MP4, 'application/octet-stream');
  assert.equal(up.status, 200);
  const videoId = (await up.json()).video.id;
  // Diamond (5), although Critical Ops says Player123 is Gold: an import isn't checked.
  const posted = await send(`/api/admin/guess/${channel}/clips?as=gclips`, KEY, JSON.stringify({ videoId, rank: 5, ign: 'Player123', note: 'From Discord' }));
  assert.equal(posted.status, 200);
  const clip = (await posted.json()).clip;
  assert.equal(clip.rank, undefined);

  const seen = (await api('GET', `/api/channels/${channel}/guess`, { token: fan.token })).body.clips;
  assert.equal(seen.length, 1);
  assert.equal(seen[0].rank, undefined);
  const guessed = await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: fan.token, body: { rank: 5 } });
  assert.equal(guessed.body.clip.rank, 5);
  // It's the server's clip: shown under the server's name, and whoever it's kept under can guess it too.
  assert.deepEqual(guessed.body.clip.author, { id: '', username: 'Clips' });
  const bots = (await api('GET', `/api/channels/${channel}/guess`, { token: bot.token })).body.clips[0];
  assert.equal(bots.mine, false);
  assert.equal((await api('PUT', `/api/guess-clips/${clip.id}/guess`, { token: bot.token, body: { rank: 4 } })).status, 200);

  // Without ?as= it's kept under the server's owner, who sees it as new and can guess it.
  const up2 = await send(`/api/admin/guess/${channel}/videos?width=1280&height=720`, KEY, MP4, 'application/octet-stream');
  const second = await send(`/api/admin/guess/${channel}/clips`, KEY, JSON.stringify({ videoId: (await up2.json()).video.id, rank: 1 }));
  assert.equal(second.status, 200);
  const id2 = (await second.json()).clip.id;
  assert.equal((await api('PUT', `/api/guess-clips/${id2}/guess`, { token: owner.token, body: { rank: 1 } })).body.clip.author.username, 'Clips');

  // One that was brought in can be taken out again with the key; someone's own clip can't.
  const gone = await fetch(`${base}/api/admin/guess/${channel}/clips/${id2}`, { method: 'DELETE', headers: { authorization: 'Bearer ' + KEY } });
  assert.equal(gone.status, 200);
  assert.equal((await api('GET', `/api/channels/${channel}/guess`, { token: fan.token })).body.clips.length, 1);
  await api('PUT', `/api/channels/${channel}/guess-settings`, { token: owner.token, body: { checkCops: false } });
  const own = await api('POST', `/api/channels/${channel}/guess`, { token: fan.token, body: { videoId: await uploadVideo(channel, fan.token), rank: 0 } });
  assert.equal(own.status, 200);
  assert.equal((await fetch(`${base}/api/admin/guess/${channel}/clips/${own.body.clip.id}`, { method: 'DELETE', headers: { authorization: 'Bearer ' + KEY } })).status, 404);
});

test('guess the rank: a clip posted after the newest one was deleted is new to everyone too', async () => {
  const [ben, fan] = [await person('gben3'), await person('gfan3')];
  const owner = (await api('POST', '/api/login', { body: { login: 'gadmin@example.com', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Deleted clips' } })).body.group;
  for (const who of [ben, fan]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'guess', kind: 'guess' } })).body.channel.id;
  await api('PUT', `/api/channels/${channel}/guess-settings`, { token: owner.token, body: { checkCops: false } });
  const post = async () => (await api('POST', `/api/channels/${channel}/guess`, { token: ben.token, body: { videoId: await uploadVideo(channel, ben.token), rank: 0 } })).body.clip;
  const unread = async () => (await api('GET', `/api/groups/${group.id}`, { token: fan.token })).body.group.channels.find(c => c.id === channel).unread;
  const first = await post();
  assert.equal(await unread(), 1);
  await api('GET', `/api/channels/${channel}/guess`, { token: fan.token });
  assert.equal(await unread(), 0);
  assert.equal((await api('DELETE', `/api/guess-clips/${first.id}`, { token: ben.token })).status, 200);
  await post();
  assert.equal(await unread(), 1);
});
