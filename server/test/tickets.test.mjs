// Tickets channels (chat.mjs ticketRoutes): bug reports, feature requests and questions with replies and votes.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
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
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('opening tickets, adding to them, voting, and the most voted first', async () => {
  const [ana, ben, cy, eve] = [await person('tana'), await person('tben'), await person('tcy'), await person('teve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Testers' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const made = await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'feedback', kind: 'tickets' } });
  assert.equal(made.status, 200);
  const channel = made.body.channel.id;
  const kinds = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.channels.map(c => c.kind);
  assert.ok(kinds.includes('tickets'));

  // Plain messages don't go in a tickets channel, and tickets don't go in a plain one.
  assert.equal((await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hi' } })).status, 400);
  const general = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.channels.find(c => c.kind === 'text').id;
  assert.equal((await api('GET', `/api/channels/${general}/tickets`, { token: ben.token })).status, 400);

  const open = (who, kind, title, body = 'Steps: open it.') =>
    api('POST', `/api/channels/${channel}/tickets`, { token: who.token, body: { kind, title, body, appVersion: '0.1.210', platform: 'Windows' } });
  assert.equal((await open(ben, 'nonsense', 'Hello there')).status, 400);
  assert.equal((await open(ben, 'bug', 'x')).status, 400);
  assert.equal((await open(eve, 'bug', 'Outsider report')).status, 404);
  const bug = (await open(ben, 'bug', 'Crash on start', 'It crashes.\n\n\n\nEvery time.')).body.ticket;
  assert.equal(bug.number, 1);
  assert.equal(bug.status, 'open');
  assert.equal(bug.appVersion, '0.1.210');
  const idea = (await open(cy, 'feature', 'Dark mode')).body.ticket;
  assert.equal(idea.number, 2);

  // Replies build on a ticket; everyone in the channel reads them.
  assert.equal((await api('POST', `/api/tickets/${idea.id}/replies`, { token: ben.token, body: { text: 'And a black theme too' } })).status, 200);
  assert.equal((await api('POST', `/api/tickets/${idea.id}/replies`, { token: eve.token, body: { text: 'me' } })).status, 404);
  const detail = (await api('GET', `/api/tickets/${idea.id}`, { token: ana.token })).body;
  assert.equal(detail.ticket.body, 'Steps: open it.');
  assert.deepEqual(detail.replies.map(r => [shownName(r.author.username), r.text]), [['tben', 'And a black theme too']]);
  assert.equal(detail.canManage, true);
  assert.equal((await api('GET', `/api/tickets/${bug.id}`, { token: ben.token })).body.ticket.body, 'It crashes.\n\nEvery time.');

  // Votes: one each, taken back with vote false, and the most voted show first.
  for (const who of [ana, ben, ben]) await api('PUT', `/api/tickets/${idea.id}/vote`, { token: who.token, body: {} });
  let list = (await api('GET', `/api/channels/${channel}/tickets`, { token: cy.token })).body;
  assert.deepEqual(list.tickets.map(t => [t.title, t.votes, t.voted]), [['Dark mode', 2, false], ['Crash on start', 0, false]]);
  assert.equal(list.tickets[0].replies, 1);
  assert.equal(list.canOpen, true);
  assert.equal(list.canManage, false);
  for (const who of [ana, ben, cy]) await api('PUT', `/api/tickets/${bug.id}/vote`, { token: who.token, body: {} });
  await api('PUT', `/api/tickets/${idea.id}/vote`, { token: ben.token, body: { vote: false } });
  list = (await api('GET', `/api/channels/${channel}/tickets`, { token: cy.token })).body;
  assert.deepEqual(list.tickets.map(t => [t.title, t.votes, t.voted]), [['Crash on start', 3, true], ['Dark mode', 1, false]]);
  assert.equal((await api('PUT', `/api/tickets/${bug.id}/vote`, { token: eve.token, body: {} })).status, 404);

  // Status: moderators set it; whoever opened it can close it and open it again, but not mark it done.
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { status: 'done' } })).status, 403);
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: cy.token, body: { status: 'closed' } })).status, 403);
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { status: 'closed' } })).body.ticket.status, 'closed');
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { status: 'open' } })).body.ticket.status, 'open');
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ana.token, body: { status: 'in_progress' } })).body.ticket.status, 'in_progress');
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { status: 'open' } })).status, 403);
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ana.token, body: { status: 'nope' } })).status, 400);
  const history = (await api('GET', `/api/tickets/${bug.id}`, { token: ben.token })).body.replies;
  assert.deepEqual(history.map(r => [r.kind, r.text]), [['status', 'closed'], ['status', 'open'], ['status', 'in_progress']]);

  // Editing: whoever opened it, or a moderator.
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: cy.token, body: { title: 'Mine now' } })).status, 403);
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { title: 'Crash on start (Windows)' } })).body.ticket.title, 'Crash on start (Windows)');
  const edited = (await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { kind: 'question', body: 'Does it crash for you?' } })).body.ticket;
  assert.equal(edited.kind, 'question');
  assert.ok(edited.editedAt);
  assert.equal((await api('GET', `/api/tickets/${bug.id}`, { token: cy.token })).body.ticket.body, 'Does it crash for you?');
  assert.equal((await api('PATCH', `/api/tickets/${bug.id}`, { token: ben.token, body: { kind: 'nope' } })).status, 400);

  // Deleting: whoever opened it, or a moderator (which the audit log shows).
  assert.equal((await api('DELETE', `/api/tickets/${idea.id}`, { token: ben.token })).status, 403);
  assert.equal((await api('DELETE', `/api/tickets/${idea.id}`, { token: ana.token })).status, 200);
  assert.equal((await api('GET', `/api/tickets/${idea.id}`, { token: cy.token })).status, 404);
  assert.equal((await api('DELETE', `/api/tickets/${bug.id}`, { token: ben.token })).status, 200);
  assert.deepEqual((await api('GET', `/api/channels/${channel}/tickets`, { token: cy.token })).body.tickets, []);
});

test('a tickets channel only some roles can see', async () => {
  const [ana, ben] = [await person('rana'), await person('rben')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Roles' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Tester' } })).body.group;
  const tester = group.roles.find(r => r.name === 'Tester').id;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'reports', kind: 'tickets' } })).body.channel.id;
  await api('PATCH', `/api/channels/${channel}`, { token: ana.token, body: { viewRoles: [tester] } });
  const ticket = (await api('POST', `/api/channels/${channel}/tickets`, { token: ana.token, body: { kind: 'question', title: 'Who can see this?', body: '?' } })).body.ticket;
  assert.equal((await api('GET', `/api/channels/${channel}/tickets`, { token: ben.token })).status, 404);
  assert.equal((await api('GET', `/api/tickets/${ticket.id}`, { token: ben.token })).status, 404);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [tester] } });
  assert.equal((await api('GET', `/api/tickets/${ticket.id}`, { token: ben.token })).status, 200);
});

test('a new ticket lights the channel up for the others until they look at the list', async () => {
  const [ana, ben] = [await person('nana'), await person('nben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'New tickets' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'bugs', kind: 'tickets' } })).body.channel.id;
  const unread = async who => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group.channels.find(c => c.id === channel).unread;
  const open = (who, title) => api('POST', `/api/channels/${channel}/tickets`, { token: who.token, body: { kind: 'bug', title, body: 'Broken.' } });

  assert.equal(await unread(ana), 0);
  await open(ben, 'First one');
  await open(ben, 'Second one');
  assert.equal(await unread(ana), 2);
  assert.equal(await unread(ben), 0); // your own tickets aren't new to you
  const servers = (await api('GET', '/api/groups', { token: ana.token })).body;
  assert.ok((servers.groups ?? servers).find(g => g.id === group.id).unread);

  // Looking at the list sees them, and says how far you had seen so the app can tag the new ones.
  const first = (await api('GET', `/api/channels/${channel}/tickets`, { token: ana.token })).body;
  assert.equal(first.seenUpTo, 0);
  assert.equal(await unread(ana), 0);
  await open(ben, 'Third one');
  assert.equal(await unread(ana), 1);
  assert.equal((await api('GET', `/api/channels/${channel}/tickets`, { token: ana.token })).body.seenUpTo, 2);
  // Reading the (empty) messages of the channel doesn't undo it.
  await api('POST', `/api/channels/${channel}/read`, { token: ana.token, body: {} });
  assert.equal(await unread(ana), 0);
});
