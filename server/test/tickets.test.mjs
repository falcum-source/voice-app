// Tickets channels (chat.mjs ticketRoutes): bug reports, feature requests and questions with replies and votes.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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

test('a ticket opened after the newest one was deleted is new to everyone too', async () => {
  const [ana, ben] = [await person('dana'), await person('dben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Deleted tickets' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'bugs', kind: 'tickets' } })).body.channel.id;
  const open = async title => (await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token, body: { kind: 'bug', title, body: 'Broken.' } })).body.ticket;
  const list = async () => (await api('GET', `/api/channels/${channel}/tickets`, { token: ana.token })).body;
  await open('First one');
  const second = await open('Second one');
  await list();
  assert.equal((await api('DELETE', `/api/tickets/${second.id}`, { token: ben.token })).status, 200);
  const third = await open('Third one');
  const unread = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels.find(c => c.id === channel).unread;
  assert.equal(unread, 1);
  assert.ok(third.number > (await list()).seenUpTo);
});

const PNG = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000' + '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082', 'hex');
async function upload(channel, token) {
  const response = await fetch(`${base}/api/channels/${channel}/pictures?width=40&height=30`, {
    method: 'POST', headers: { 'content-type': 'image/png', authorization: 'Bearer ' + token }, body: PNG,
  });
  return (await response.json()).picture.id;
}

test('pictures with a ticket and its replies', async () => {
  const [ana, ben, cy] = [await person('pana'), await person('pben'), await person('pcy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Screens' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'bugs', kind: 'tickets' } })).body.channel.id;

  // Opened with two screenshots: everyone in the channel sees them, and can load them.
  const [one, two] = [await upload(channel, ben.token), await upload(channel, ben.token)];
  const ticket = (await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token,
    body: { kind: 'bug', title: 'Button cut off', body: 'See the pictures.', pictureIds: [one, two] } })).body.ticket;
  assert.equal(ticket.pictureCount, 2);
  assert.equal(ticket.channelId, channel);
  let detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: cy.token })).body;
  assert.deepEqual(detail.ticket.pictures.map(p => [p.id, p.width, p.height]), [[one, 40, 30], [two, 40, 30]]);
  const seen = await fetch(`${base}/api/pictures/${one}`, { headers: { authorization: 'Bearer ' + cy.token } });
  assert.equal(seen.status, 200);
  assert.equal(seen.headers.get('content-type'), 'image/png');

  // A picture can't be used twice, nor someone else's.
  assert.equal((await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token,
    body: { kind: 'bug', title: 'Again', body: 'x', pictureIds: [one] } })).status, 404);
  const anas = await upload(channel, ana.token);
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: ben.token, body: { text: 'hi', pictureIds: [anas] } })).status, 404);
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: ben.token, body: { text: 'hi', pictureIds: 'nope' } })).status, 400);
  const many = await Promise.all(Array.from({ length: 7 }, () => upload(channel, ben.token)));
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: ben.token, body: { text: 'lots', pictureIds: many } })).status, 400);

  // A reply can be only a picture.
  const three = await upload(channel, cy.token);
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: cy.token, body: { pictureIds: [three] } })).status, 200);
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: cy.token, body: {} })).status, 400);
  detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual(detail.replies.map(r => [r.text, r.pictures?.map(p => p.id)]), [['', [three]]]);

  // Editing: keep one, drop one (deleted), add a new one.
  const four = await upload(channel, ben.token);
  const changed = await api('PATCH', `/api/tickets/${ticket.id}`, { token: ben.token, body: { pictureIds: [two, four] } });
  assert.equal(changed.status, 200);
  detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual(detail.ticket.pictures.map(p => p.id), [two, four]);
  assert.equal((await fetch(`${base}/api/pictures/${one}`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 404);
  // A bad title changes nothing, pictures included.
  const five = await upload(channel, ben.token);
  assert.equal((await api('PATCH', `/api/tickets/${ticket.id}`, { token: ben.token, body: { title: 'x', pictureIds: [five] } })).status, 400);
  assert.deepEqual((await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body.ticket.pictures.map(p => p.id), [two, four]);

  // Deleting the ticket deletes its pictures and its replies' pictures.
  assert.equal((await api('DELETE', `/api/tickets/${ticket.id}`, { token: ben.token })).status, 200);
  for (const id of [two, four, three]) {
    assert.equal((await fetch(`${base}/api/pictures/${id}`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 404);
  }
});

const MP4 = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(2048)]);
async function uploadVideo(channel, token) {
  const response = await fetch(`${base}/api/channels/${channel}/videos?width=1280&height=720`, {
    method: 'POST', headers: { 'content-type': 'application/octet-stream', authorization: 'Bearer ' + token }, body: MP4,
  });
  return (await response.json()).video.id;
}

test('videos with a ticket and its replies (apps from before videos only see the pictures)', async () => {
  const [ana, ben] = [await person('vtana'), await person('vtben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Clip testers' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'bugs', kind: 'tickets' } })).body.channel.id;

  const [picture, video] = [await upload(channel, ben.token), await uploadVideo(channel, ben.token)];
  // A video isn't a picture, nor a picture a video.
  assert.equal((await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token,
    body: { kind: 'bug', title: 'Lag', body: 'x', pictureIds: [video] } })).status, 404);
  assert.equal((await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token,
    body: { kind: 'bug', title: 'Lag', body: 'x', videoIds: [picture] } })).status, 404);
  const ticket = (await api('POST', `/api/channels/${channel}/tickets`, { token: ben.token,
    body: { kind: 'bug', title: 'Stream stutters', body: 'See the video.', pictureIds: [picture], videoIds: [video] } })).body.ticket;
  assert.equal(ticket.pictureCount, 1);
  assert.equal(ticket.videoCount, 1);
  let detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual(detail.ticket.pictures.map(p => p.id), [picture]);
  assert.deepEqual(detail.ticket.videos.map(v => [v.id, v.width, v.height]), [[video, 1280, 720]]);
  assert.equal((await fetch(`${base}/api/pictures/${video}`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 200);

  // At most two videos; a reply can be only a video.
  const three = await Promise.all(Array.from({ length: 3 }, () => uploadVideo(channel, ben.token)));
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: ben.token, body: { videoIds: three } })).status, 400);
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: ben.token, body: { videoIds: [three[0]] } })).status, 200);
  detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual(detail.replies.map(r => [r.text, r.pictures, r.videos.map(v => v.id)]), [['', [], [three[0]]]]);

  // Changing only its pictures (as an app from before videos does) keeps its video; changing its videos can drop it.
  assert.equal((await api('PATCH', `/api/tickets/${ticket.id}`, { token: ben.token, body: { pictureIds: [] } })).status, 200);
  detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual([detail.ticket.pictures, detail.ticket.videos.map(v => v.id)], [[], [video]]);
  assert.equal((await api('PATCH', `/api/tickets/${ticket.id}`, { token: ben.token, body: { videoIds: [three[1]] } })).status, 200);
  detail = (await api('GET', `/api/tickets/${ticket.id}`, { token: ana.token })).body;
  assert.deepEqual(detail.ticket.videos.map(v => v.id), [three[1]]);
  assert.equal((await fetch(`${base}/api/pictures/${video}`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 404);
});

test('each server sets up its own tickets channel: types, private tickets, votes, words and helper roles', async () => {
  const [ana, ben, cy, dee] = [await person('sana'), await person('sben'), await person('scy'), await person('sdee')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Shop' } })).body.group;
  for (const who of [ben, cy, dee]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Support' } })).body.group;
  const support = group.roles.find(r => r.name === 'Support').id;
  await api('PUT', `/api/groups/${group.id}/members/${dee.id}/roles`, { token: ana.token, body: { roleIds: [support] } });
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'support', kind: 'tickets' } })).body.channel.id;
  const list = who => api('GET', `/api/channels/${channel}/tickets`, { token: who.token });
  const setUp = (who, body) => api('PUT', `/api/channels/${channel}/ticket-settings`, { token: who.token, body });

  // The defaults, and who may change them.
  let got = (await list(ben)).body;
  assert.deepEqual(got.settings.types.map(t => t.id), ['bug', 'feature', 'question', 'other']);
  assert.equal(got.settings.private, false);
  assert.equal(got.settings.votes, true);
  assert.equal(got.settings.helperRoles, undefined);
  assert.equal(got.canSetUp, false);
  assert.equal((await setUp(ben, { private: true })).status, 403);
  assert.equal((await list(ana)).body.canSetUp, true);

  // Bad settings.
  assert.equal((await setUp(ana, { types: [] })).status, 400);
  assert.equal((await setUp(ana, { types: [{ name: '' }] })).status, 400);
  assert.equal((await setUp(ana, { types: Array.from({ length: 11 }, (_, i) => ({ name: `T${i}` })) })).status, 400);

  // Its own types, private tickets, no votes, words above the list, a helper role and no app info.
  const saved = await setUp(ana, {
    types: [{ name: 'Order problem', icon: 'shop', hint: 'Your order number?' }, { id: 'refund', name: 'Refund', icon: 'nonsense' }],
    private: true, votes: false, appInfo: false, intro: 'We answer within a day.', helperRoles: [support, 'not-a-role'],
  });
  assert.equal(saved.status, 200);
  const types = saved.body.settings.types;
  assert.equal(types.length, 2);
  assert.equal(types[1].id, 'refund');
  assert.equal(types[1].icon, 'note');
  assert.deepEqual(saved.body.settings.helperRoles, [support]);
  got = (await list(ben)).body;
  assert.equal(got.settings.intro, 'We answer within a day.');
  assert.equal(got.settings.private, true);

  const open = (who, kind, title) => api('POST', `/api/channels/${channel}/tickets`, {
    token: who.token, body: { kind, title, body: 'Help please.', appVersion: '0.1.9', platform: 'Windows' },
  });
  const mine = (await open(ben, types[0].id, 'Order 42 never came')).body.ticket;
  assert.equal(mine.kindName, 'Order problem');
  assert.equal(mine.kindIcon, 'shop');
  assert.equal(mine.appVersion, undefined); // app info is off
  // An app from before custom types sends a default type: it goes in as the first one.
  const old = (await open(cy, 'bug', 'Charged twice')).body.ticket;
  assert.equal(old.kind, types[0].id);
  assert.equal((await open(cy, 'nonsense', 'What')).status, 400);

  // Private: each person sees only their own; the owner and the helper role see them all.
  assert.deepEqual((await list(ben)).body.tickets.map(t => t.title), ['Order 42 never came']);
  assert.equal((await api('GET', `/api/tickets/${old.id}`, { token: ben.token })).status, 404);
  assert.equal((await api('POST', `/api/tickets/${old.id}/replies`, { token: ben.token, body: { text: 'me too' } })).status, 404);
  assert.equal((await list(ana)).body.tickets.length, 2);
  const helper = (await list(dee)).body;
  assert.equal(helper.tickets.length, 2);
  assert.equal(helper.canManage, true);
  assert.equal(helper.canSetUp, false);
  assert.equal((await api('PATCH', `/api/tickets/${old.id}`, { token: dee.token, body: { status: 'in_progress' } })).status, 200);
  assert.equal((await api('PATCH', `/api/tickets/${old.id}`, { token: ben.token, body: { status: 'done' } })).status, 404);

  // Others' new tickets light the channel up only for those who see them.
  const unread = async who => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group.channels.find(c => c.id === channel).unread;
  await open(cy, 'refund', 'Refund my order');
  assert.equal(await unread(ben), 0);
  assert.ok((await unread(dee)) > 0);

  // Votes are off.
  assert.equal((await api('PUT', `/api/tickets/${mine.id}/vote`, { token: ben.token, body: { vote: true } })).status, 400);

  // Private ticket files follow the ticket's permissions, even for replies from helpers.
  const photo = await upload(channel, cy.token);
  const clip = await uploadVideo(channel, cy.token);
  const reply = await upload(channel, dee.token);
  assert.equal((await api('PATCH', `/api/tickets/${old.id}`, { token: cy.token,
    body: { pictureIds: [photo], videoIds: [clip] } })).status, 200);
  assert.equal((await api('POST', `/api/tickets/${old.id}/replies`, {
    token: dee.token, body: { pictureIds: [reply] } })).status, 200);
  const media = (who, id) => fetch(`${base}/api/pictures/${id}`, { headers: { authorization: 'Bearer ' + who.token } });
  for (const id of [photo, clip, reply, clip + '/stream']) {
    assert.equal((await media(ben, id)).status, 404);
    assert.equal((await media(cy, id)).status, 200);
    assert.equal((await media(dee, id)).status, 200);
  }

  // Back to the defaults.
  const reset = await setUp(ana, { types: null, private: false, votes: true });
  const { url } = await (await media(ben, clip + '/stream')).json();
  assert.equal((await fetch(base + url)).status, 200);
  await setUp(ana, { private: true });
  assert.equal((await fetch(base + url)).status, 404);
  await setUp(ana, { private: false });
  assert.deepEqual(reset.body.settings.types.map(t => t.id), ['bug', 'feature', 'question', 'other']);
  assert.equal((await list(ben)).body.tickets.length, 3);
  // A ticket of a type that was taken out shows as "Other".
  assert.equal((await list(ben)).body.tickets.find(t => t.id === mine.id).kindName, 'Other');
  assert.equal((await api('PUT', `/api/tickets/${mine.id}/vote`, { token: ben.token, body: { vote: true } })).status, 200);
});

test('a ticket with more replies than it shows has the newest ones', async () => {
  const kim = await person('tkim');
  const group = (await api('POST', '/api/groups', { token: kim.token, body: { name: 'Busy' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: kim.token, body: { name: 'feedback', kind: 'tickets' } })).body.channel.id;
  const { ticket } = (await api('POST', `/api/channels/${channel}/tickets`, { token: kim.token,
    body: { kind: 'bug', title: 'A long one', body: 'It goes on.' } })).body;
  const add = db.prepare('INSERT INTO ticket_replies (id, ticket_id, user_id, text, created_at) VALUES (?, ?, ?, ?, ?)');
  const at = Date.now() - 5000;
  for (let i = 0; i < 1001; i++) add.run(`busy-${i}`, ticket.id, kim.id, `old ${i}`, at + Math.floor(i / 2)); // two at a time
  assert.equal((await api('POST', `/api/tickets/${ticket.id}/replies`, { token: kim.token, body: { text: 'the newest' } })).status, 200);
  const { replies } = (await api('GET', `/api/tickets/${ticket.id}`, { token: kim.token })).body;
  assert.equal(replies.length, 1000);
  assert.deepEqual([replies[0].text, replies[1].text, replies.at(-2).text, replies.at(-1).text], ['old 2', 'old 3', 'old 1000', 'the newest']);
});
