// An app with a server open gets only the members something changed for (?have=), and ends up with the same server.
import { test } from 'node:test';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function setup(t, { dir = ':memory:' } = {}) {
  const db = openDatabase(dir);
  const inRooms = new Map();
  const voice = { ...liveKit({}), ready: true, known: () => true,
    occupants: async names => new Map(names.map(name => [name, inRooms.get(name) ?? []])) };
  const server = createApp({ db, liveKit: voice, attemptsPerMinute: 1e4, messagesPer10s: 1e4, levelCooldownMs: 0 }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); });
  await once(server, 'listening');
  const ask = (user, path, body, method = body ? 'POST' : 'GET', headers = {}) =>
    fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', ...(user && { authorization: 'Bearer ' + user.token }), ...headers },
      body: body && JSON.stringify(body),
    });
  async function api(user, path, body, method) {
    const response = await ask(user, path, body, method);
    const data = await response.json();
    assert.equal(response.status, 200, `${method ?? ''} ${path}: ${data.error}`);
    return data;
  }
  async function signUp(username) {
    const { user, token } = await api(null, 'signup', { username, email: username + '@example.com', password: 'password123' });
    return { id: user.id, username: user.username, token };
  }
  // As the app does it: keeps the server it last got, and puts the changed members in it.
  function follower(user, path) {
    const viewer = { user, page: null, small: 0, sent: 0 };
    viewer.full = () => api(user, path);
    viewer.look = async () => {
      const before = viewer.page;
      let answer = await api(user, `${path}${before ? `?have=${encodeURIComponent(before.mark)}` : ''}`);
      const { changedMembers, memberCount, ...rest } = answer.group;
      if (changedMembers && memberCount !== before.group.members.length) answer = await viewer.full();
      else if (changedMembers) {
        viewer.small++;
        viewer.sent += changedMembers.length;
        const now = new Map(changedMembers.map(m => [m.id, m]));
        answer = { mark: answer.mark, group: { ...rest, members: before.group.members.map(m => now.get(m.id) ?? m) } };
      }
      return viewer.page = answer;
    };
    return viewer;
  }
  return { db, ask, api, signUp, inRooms, follower };
}

test('someone’s status or a voice room changing sends only that person, or nobody', async t => {
  const { api, signUp, inRooms, follower } = await setup(t);
  const [ana, ben, cy] = [await signUp('ana'), await signUp('ben'), await signUp('cy')];
  const { group } = await api(ana, 'groups', { name: 'Team' });
  for (const user of [ben, cy]) await api(user, 'groups/join', { code: group.inviteCode });
  const path = `groups/${group.id}`;
  const viewer = follower(ana, path);
  await viewer.look();
  const look = async (small, sent) => {
    const before = [viewer.small, viewer.sent];
    const page = await viewer.look();
    assert.deepEqual([viewer.small - before[0], viewer.sent - before[1]], [small ? 1 : 0, sent]);
    assert.deepEqual(page, await viewer.full());
    return page.group;
  };
  const member = (group, user) => group.members.find(m => m.id === user.id);
  await look(true, 0);
  await api(ben, 'me/custom-status', { text: 'Ready' }, 'PUT');
  assert.equal(member(await look(true, 1), ben).customStatus.text, 'Ready');
  await api(ben, 'me/custom-status', { text: 'Later' }, 'PUT');
  await api(cy, 'me/custom-status', { text: 'Now' }, 'PUT');
  assert.equal(member(await look(true, 2), ben).customStatus.text, 'Later');
  // Who's in voice comes with the rest of the server.
  inRooms.set('room_' + group.rooms[0].id, [ben.id]);
  await api(ben, `rooms/${group.rooms[0].id}/state`, { micOff: true });
  assert.deepEqual((await look(true, 0)).rooms[0].inVoice.map(u => u.id), [ben.id]);
  // Everything else is the whole server again.
  await api(ana, path, { name: 'Renamed' }, 'PATCH');
  assert.equal((await look(false, 0)).name, 'Renamed');
  await api(ana, `${path}/members/${ben.id}/nickname`, { nickname: 'Benny' }, 'PUT');
  assert.equal(member(await look(false, 0), ben).nickname, 'Benny');
  // Someone with a new name has another place in the list.
  await api(ben, 'me/name', { name: 'zed' }, 'PUT');
  assert.deepEqual((await look(false, 0)).members.map(m => m.username.split('#')[0]), ['ana', 'cy', 'zed']);
  // An app that asks as before gets what it always got.
  const old = await api(cy, path);
  assert.deepEqual([old.group.members.length, 'changedMembers' in old.group, 'memberCount' in old.group], [3, false, false]);
  const [boot, version] = old.mark.split('.');
  for (const have of [`0000.${version}`, `${boot}.x`, boot, 'x', `${boot}.0`]) {
    assert.equal((await api(cy, `${path}?have=${have}`)).group.members.length, 3, have);
  }
});

test('whatever happens in a server, the changes put together are the server as everyone may see it', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'destinova-changes-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const { api, signUp, inRooms, follower } = await setup(t, { dir });
  const [ana, ben, cy, dan, eve] = [await signUp('ana'), await signUp('ben'), await signUp('cy'), await signUp('dan'), await signUp('eve')];
  const { group } = await api(ana, 'groups', { name: 'Team' });
  const path = `groups/${group.id}`, chat = `channels/${group.channels[0].id}/messages`;
  for (const user of [ben, cy, dan]) await api(user, 'groups/join', { code: group.inviteCode });
  await api(ana, `${path}/settings`, { levelsOn: true }, 'PATCH');
  const open = group.rooms[0].id;
  const secret = (await api(ana, `${path}/rooms`, { name: 'Private' })).group.rooms.find(r => r.name === 'Private').id;
  await api(ana, `rooms/${secret}`, { viewRoles: [] }, 'PATCH');
  const people = [ana, ben, cy, dan], viewers = [ana, ben, cy].map(user => follower(user, path));
  let seed = 11, inside = false;
  const random = n => (seed = (seed * 48271) % 2147483647) % n;
  const pick = list => list[random(list.length)];
  const flip = new Set();
  const toggle = key => { const on = !flip.has(key); flip[on ? 'add' : 'delete'](key); return on; };
  const steps = {
    status: () => api(pick(people), 'me/custom-status', { text: `s${random(100)}` }, 'PUT'),
    away: () => { const who = pick(people); return api(who, 'me/away', { away: toggle('away' + who.id) }, 'PUT'); },
    share: () => { const who = pick(people.slice(0, 2)); return api(who, 'me/streaming', { room: toggle('share' + who.id) ? pick([open, who === ana ? secret : open]) : null }, 'PUT'); },
    voice: async () => {
      const who = pick(people), room = 'room_' + open, there = inRooms.get(room) ?? [];
      inRooms.set(room, there.includes(who.id) ? there.filter(id => id !== who.id) : [...there, who.id]);
      await api(who, `rooms/${open}/state`, { micOff: random(2) === 1 });
    },
    write: () => api(pick([ana, cy]), chat, { text: `m${random(1000)}` }),
    restrict: () => (toggle('restrict') ? api(dan, `restricts/${ben.id}`, {}) : api(dan, `restricts/${ben.id}`, undefined, 'DELETE')),
    block: () => (toggle('block') ? api(cy, `blocks/${dan.id}`, {}) : api(cy, `blocks/${dan.id}`, undefined, 'DELETE')),
    nickname: () => api(ana, `${path}/members/${pick(people).id}/nickname`, { nickname: `n${random(100)}` }, 'PUT'),
    role: () => api(ana, `${path}/roles`, { name: `r${random(1000)}`, color: '#123456', auto: random(2) === 1 }),
    display: () => api(dan, 'me/display-name', { displayName: `d${random(100)}` }, 'PUT'),
    joinOrLeave: async () => { await (inside ? api(eve, `${path}/leave`, {}) : api(eve, 'groups/join', { code: group.inviteCode })); inside = !inside; },
    mute: () => (toggle('mute') ? api(ana, `${path}/members/${ben.id}/mute`, { minutes: 5 }) : api(ana, `${path}/members/${ben.id}/mute`, undefined, 'DELETE')),
  };
  const small = ['status', 'away', 'share', 'voice'];
  const names = [...small, ...small, ...small, ...small, ...Object.keys(steps)];
  for (let i = 0; i < 160; i++) {
    const what = pick(names);
    await steps[what]();
    for (const viewer of viewers) if (random(3) > 0) {
      const kept = await viewer.look();
      assert.deepEqual(kept, await viewer.full(), `${i}: ${what}, seen by ${viewer.user.username}`);
    }
  }
  assert.ok(viewers.every(v => v.small > 30), 'most changes came small');
  // What another copy of the server writes isn't told here: then all of it comes.
  const viewer = viewers[0];
  await viewer.look();
  const copy = openDatabase(dir);
  copy.prepare('UPDATE members SET nickname = ? WHERE group_id = ? AND user_id = ?').run('From the copy', group.id, cy.id);
  copy.close();
  await api(dan, 'me/custom-status', { text: 'hey' }, 'PUT');
  assert.equal((await viewer.look()).group.members.find(m => m.id === cy.id).nickname, 'From the copy');
});

test('an app that only shows a dot for what’s unread isn’t sent the server again for each message', async t => {
  const { ask, api, signUp } = await setup(t);
  const [ana, ben] = [await signUp('ana'), await signUp('ben')];
  const { group } = await api(ana, 'groups', { name: 'Team' });
  await api(ben, 'groups/join', { code: group.inviteCode });
  const path = `groups/${group.id}`, chat = `channels/${group.channels[0].id}`;
  const tickets = (await api(ana, `${path}/channels`, { name: 'tickets', kind: 'tickets' })).channel.id;
  await api(ana, `channels/${tickets}/ticket-settings`, { private: true }, 'PUT');
  await api(ben, `${chat}/read`, {});
  // As the app asks, and as one from before asks: the count and mentions of the chat, and the count of the tickets.
  const look = async (user, query) => {
    const { group } = await api(user, `${path}${query}`), of = id => group.channels.find(c => c.id === id);
    return [of(chat.split('/')[1]).unread, of(chat.split('/')[1]).mentions, of(tickets).unread];
  };
  const still = async (query, tag) => (await ask(ben, `${path}${query}`, undefined, 'GET', { 'if-none-match': tag, 'cache-control': 'max-age=0' })).status === 304;
  const tagOf = async query => { const response = await ask(ben, `${path}${query}`); await response.json(); return response.headers.get('etag'); };
  const { mark } = await api(ben, `${path}?dots=1&mark=`);
  const have = `?dots=1&mark=&have=${mark}`;
  assert.deepEqual(await look(ben, '?dots=1&mark='), [0, 0, 0]);
  const read = await tagOf('?dots=1&mark=');
  await api(ana, `${chat}/messages`, { text: 'one' });
  assert.ok(!await still('?dots=1&mark=', read));
  const [dots, changes, counts] = [await tagOf('?dots=1&mark='), await tagOf(have), await tagOf('?mark=')];
  assert.deepEqual([await look(ben, '?dots=1&mark='), await look(ben, have), await look(ben, '?mark=')], [[1, 0, 0], [1, 0, 0], [1, 0, 0]]);
  await api(ana, `${chat}/messages`, { text: 'two' });
  assert.deepEqual([await still('?dots=1&mark=', dots), await still(have, changes), await still('?mark=', counts)], [true, true, false]);
  assert.deepEqual([await look(ben, '?dots=1&mark='), await look(ben, have), await look(ben, '?mark='), await look(ben, '')],
    [[1, 0, 0], [1, 0, 0], [2, 0, 0], [2, 0, 0]]);
  // Messages for you are still counted.
  for (let i = 0; i < 3; i++) await api(ana, `${chat}/messages`, { text: `@${ben.username} ${i}` });
  assert.deepEqual([await look(ben, '?dots=1&mark='), await look(ben, '?mark=')], [[1, 3, 0], [5, 3, 0]]);
  // Reading takes the dot away, and what comes after brings the same dot back.
  await api(ben, `${chat}/read`, {});
  assert.deepEqual(await look(ben, '?dots=1&mark='), [0, 0, 0]);
  await api(ana, `${chat}/messages`, { text: 'three' });
  assert.deepEqual(await look(ben, '?dots=1&mark='), [1, 0, 0]);
  // Others' private tickets are only new to those who look after them.
  const cy = await signUp('cy');
  await api(cy, 'groups/join', { code: group.inviteCode });
  for (const title of ['First one', 'Second one']) await api(cy, `channels/${tickets}/tickets`, { title, body: 'words', kind: 'bug' });
  assert.deepEqual([await look(ben, '?dots=1&mark='), await look(ana, '?dots=1&mark='), await look(ana, '?mark=')].map(l => l[2]), [0, 1, 2]);
});

test('an app that put the changes into its own copy hears that it’s right without getting it again', async t => {
  const { ask, api, signUp } = await setup(t);
  const [ana, ben] = [await signUp('ana'), await signUp('ben')];
  const { group } = await api(ana, 'groups', { name: 'Tëam 🎮 "and" ","mark":"x"}' });
  await api(ben, 'groups/join', { code: group.inviteCode });
  await api(ben, 'me/display-name', { displayName: 'Bén 日本 👩‍👩‍👧' }, 'PUT');
  const path = `groups/${group.id}?dots=1&mark=`;
  // The tag the app works out for the text all of the server would come with (see _tagOf in the app's api.dart).
  const tagOf = body => `W/"${Buffer.byteLength(body).toString(16)}-${createHash('sha1').update(body).digest('base64').slice(0, 27)}"`;
  const get = async (query, headers) => {
    const response = await ask(ana, path + query, undefined, 'GET', { 'accept-encoding': 'identity', ...headers });
    return { status: response.status, tag: response.headers.get('etag'), text: await response.text() };
  };
  const first = await get('');
  assert.equal(first.tag, tagOf(first.text));
  let kept = JSON.parse(first.text);
  await api(ben, 'me/custom-status', { text: 'Læser 📚 "\\' }, 'PUT');
  const some = JSON.parse((await get(`&have=${kept.mark}`)).text);
  assert.deepEqual(some.group.changedMembers.map(m => m.id), [ben.id]);
  // Its copy with that in it, as text.
  const now = new Map(some.group.changedMembers.map(m => [m.id, m]));
  const fields = Object.entries(some.group).filter(([key]) => key !== 'memberCount')
    .map(([key, value]) => (key === 'changedMembers' ? ['members', kept.group.members.map(m => now.get(m.id) ?? m)] : [key, value]));
  kept = JSON.stringify({ group: Object.fromEntries(fields), mark: some.mark });
  const same = await get('', { 'if-none-match': tagOf(kept), 'cache-control': 'max-age=0' });
  assert.deepEqual([same.status, same.text], [304, '']);
  assert.equal((await get('')).text, kept);
  // Anything else, also what nobody is told of: all of it.
  await api(ben, `channels/${group.channels[0].id}/messages`, { text: 'hello' });
  const after = await get('', { 'if-none-match': tagOf(kept), 'cache-control': 'max-age=0' });
  assert.equal(after.status, 200);
  assert.equal(JSON.parse(after.text).mark, some.mark);
});
