// Polls: making one in a server channel, voting (one or several answers), live updates, ending it, and the
// readable stand-in for apps from before polls. Not in DMs and group chats (they are end-to-end encrypted).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('a poll: made in a channel, voted on, changed, ended', async () => {
  const [ana, ben, cy] = [await person('qana'), await person('qben'), await person('qcy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Polls' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });
  const general = group.channels[0].id;
  const make = (body, token = ana.token) => api('POST', `/api/channels/${general}/polls`, { token, body });

  // Bad polls are refused.
  assert.equal((await make({ question: '', options: ['a', 'b'] })).status, 400);
  assert.equal((await make({ question: 'Map?', options: ['a'] })).status, 400);
  assert.equal((await make({ question: 'Map?', options: Array.from({ length: 11 }, (_, i) => `o${i}`) })).status, 400);
  assert.equal((await make({ question: 'Map?', options: ['Dust', 'dust'] })).status, 400);
  assert.equal((await make({ question: 'Map?', options: ['a', 'b'], duration: 5 })).status, 400);

  const made = await make({ question: '  Which   map? ', options: ['Dust', ' Mirage ', ''], duration: 3600 });
  assert.equal(made.status, 200);
  const poll = made.body.message;
  // Older apps read the text: the question, the options and how to vote.
  assert.equal(poll.text, '📊 Poll: Which map?\n1. Dust\n2. Mirage\nUpdate Destinova to vote.');
  assert.equal(poll.poll.question, 'Which map?');
  assert.deepEqual(poll.poll.options, [{ text: 'Dust', votes: 0, mine: false }, { text: 'Mirage', votes: 0, mine: false }]);
  assert.equal(poll.poll.multi, false);
  assert.equal(poll.poll.voters, 0);
  assert.equal(poll.poll.ended, false);
  assert.ok(poll.poll.endsAt > Date.now() + 3500e3);

  // A held request wakes when someone votes.
  const opened = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  const waiting = api('GET', `/api/channels/${general}/messages?mark=${opened.mark}`, { token: ana.token });
  await new Promise(resolve => setTimeout(resolve, 100));
  const vote = (token, options) => api('PUT', `/api/messages/${poll.id}/vote`, { token, body: { options } });
  assert.equal((await vote(ben.token, [1])).body.message.poll.options[1].mine, true);
  const woke = (await waiting).body.messages.find(m => m.id === poll.id).poll;
  assert.deepEqual(woke.options.map(o => [o.votes, o.mine]), [[0, false], [1, false]]);

  // One answer only; out of range is refused; changing a vote moves it; an empty list takes it back.
  assert.equal((await vote(cy.token, [0, 1])).status, 400);
  assert.equal((await vote(cy.token, [2])).status, 400);
  await vote(cy.token, [1]);
  const changed = (await vote(cy.token, [0])).body.message.poll;
  assert.deepEqual(changed.options.map(o => o.votes), [1, 1]);
  assert.equal(changed.voters, 2);
  assert.equal((await vote(cy.token, [])).body.message.poll.voters, 1);

  // A poll can't be edited; only its creator (or a moderator) ends it, and then nobody can vote.
  assert.equal((await api('PATCH', `/api/messages/${poll.id}`, { token: ana.token, body: { text: 'x' } })).status, 400);
  assert.equal((await api('POST', `/api/messages/${poll.id}/poll/end`, { token: ben.token })).status, 403);
  const ended = (await api('POST', `/api/messages/${poll.id}/poll/end`, { token: ana.token })).body.message.poll;
  assert.equal(ended.ended, true);
  assert.ok(ended.endedAt <= Date.now());
  assert.equal((await vote(ben.token, [0])).status, 400);

  // Several answers: pick and unpick any of them.
  const multi = (await make({ question: 'Snacks?', options: ['Chips', 'Fruit', 'Cake'], multi: true }, ben.token)).body.message;
  assert.equal(multi.poll.multi, true);
  assert.equal(multi.poll.endsAt, undefined);
  const picked = (await api('PUT', `/api/messages/${multi.id}/vote`, { token: cy.token, body: { options: [0, 2] } })).body.message.poll;
  assert.deepEqual(picked.options.map(o => [o.votes, o.mine]), [[1, true], [0, false], [1, true]]);
  assert.equal(picked.voters, 1);
  // The same voter on adjacent polls counts once on each, including
  // when the second ballot contributes multiple choices.
  await api('PUT', `/api/messages/${multi.id}/vote`, { token: ben.token, body: { options: [0, 1] } });
  const page = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages;
  assert.equal(page.find(m => m.id === poll.id).poll.voters, 1);
  const second = page.find(m => m.id === multi.id).poll;
  assert.equal(second.voters, 2);
  assert.deepEqual(second.options.map(o => [o.votes, o.mine]), [[2, true], [1, true], [1, false]]);
  await api('PUT', `/api/messages/${multi.id}/vote`, { token: ben.token, body: { options: [] } });
  // Others see the counts, not as theirs.
  const seen = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages.find(m => m.id === multi.id).poll;
  assert.deepEqual(seen.options.map(o => [o.votes, o.mine]), [[1, false], [0, false], [1, false]]);

  // A deleted poll is gone.
  await api('DELETE', `/api/messages/${multi.id}`, { token: ben.token });
  assert.equal((await api('PUT', `/api/messages/${multi.id}/vote`, { token: cy.token, body: { options: [1] } })).status, 404);
});

test('no polls in DMs: they are end-to-end encrypted', async () => {
  const [dan, eve] = [await person('qdan'), await person('qeve')];
  await api('POST', '/api/friends', { token: dan.token, body: { username: eve.username } });
  await api('POST', `/api/friends/${dan.id}/accept`, { token: eve.token });
  const dm = (await api('POST', '/api/dms', { token: dan.token, body: { userIds: [eve.id] } })).body.dm;
  const tried = await api('POST', `/api/channels/${dm.channelId}/polls`, { token: dan.token, body: { question: 'Pizza?', options: ['Yes', 'No'] } });
  assert.equal(tried.status, 400);
});
