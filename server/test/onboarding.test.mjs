// A server's onboarding: a welcome, rules to accept and questions whose answers give roles. Until someone who joined
// goes through it, they can read but not write.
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
    method, headers: { 'content-type': 'application/json', 'user-agent': 'Dart/3.9 (dart:io)', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}
const detail = (group, who) => api('GET', `/api/groups/${group.id}`, { token: who.token }).then(r => r.body.group);
const say = (channel, who) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text: 'hi' } });

test('onboarding: set up, gated writing, answers give roles, changing answers', async () => {
  const [ana, ben, cy] = [await person('obana'), await person('obben'), await person('obcy')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Board' } })).body.group;
  const general = group.channels[0].id;
  const role = async (name, permissions) => {
    group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name } })).body.group;
    const id = group.roles.find(r => r.name === name).id;
    if (permissions) await api('PATCH', `/api/roles/${id}`, { token: ana.token, body: { name, permissions } });
    return id;
  };
  const [gamer, artist, mod] = [await role('Gamer'), await role('Artist'), await role('Mod', ['kick'])];
  // Cy joins before onboarding: never asked.
  await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });

  const setup = body => api('PUT', `/api/groups/${group.id}/onboarding`, { token: ana.token, body });
  const config = {
    enabled: true, title: 'Hi to {server}', text: 'Read this.\nThen pick.', color: 0x5865f2, button: 'Let me in',
    rules: ['Be kind', ' ', 'No spam'],
    questions: [{ id: 'likes', title: 'What do you like?', multiple: true, required: true, options: [
      { id: 'games', label: 'Games', emoji: '🎮', roleIds: [gamer] }, { id: 'art', label: 'Art', roleIds: [artist] }] }],
  };
  // A role with permissions can't be handed out by an answer; only server managers can set it up.
  const refused = await setup({ ...config, questions: [{ title: 'Q', options: [{ label: 'x', roleIds: [mod] }] }] });
  assert.equal(refused.status, 400);
  assert.match(refused.body.error, /permissions/);
  assert.equal((await api('PUT', `/api/groups/${group.id}/onboarding`, { token: cy.token, body: config })).status, 403);
  // "Start here" channels: only public ones, up to three.
  const secret = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'secret' } })).body.channel.id;
  await api('PATCH', `/api/channels/${secret}`, { token: ana.token, body: { viewRoles: [gamer] } });
  assert.equal((await setup({ ...config, channels: [secret] })).status, 400);
  config.channels = [general];
  const saved = await setup(config);
  assert.equal(saved.status, 200);
  assert.deepEqual(saved.body.group.onboarding.rules, ['Be kind', 'No spam']);
  assert.equal(saved.body.group.onboarding.questions[0].options[0].emoji, '🎮');
  assert.equal(saved.body.group.onboardingPending, undefined);
  assert.deepEqual(saved.body.group.onboarding.channels, [general]);
  // Nor can a role in an answer get permissions afterwards; the rest of it can still be changed.
  const powerful = await api('PATCH', `/api/roles/${gamer}`, { token: ana.token, body: { name: 'Gamer', permissions: ['kick'] } });
  assert.equal(powerful.status, 400);
  assert.match(powerful.body.error, /onboarding/);
  assert.equal((await api('PATCH', `/api/roles/${gamer}`, { token: ana.token, body: { name: 'Gamers', permissions: [] } })).status, 200);

  const joined = await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  assert.equal(joined.body.group.onboardingPending, true);
  assert.equal(joined.body.group.onboarding.title, 'Hi to {server}');
  assert.equal((await say(general, ben)).status, 403);
  assert.equal((await say(general, cy)).status, 200);

  const answer = body => api('POST', `/api/groups/${group.id}/onboarding`, { token: ben.token, body });
  assert.equal((await answer({ answers: { likes: ['games'] } })).status, 400); // rules not accepted
  assert.equal((await answer({ rulesAccepted: true, answers: {} })).status, 400); // required question
  const done = await answer({ rulesAccepted: true, answers: { likes: ['games', 'art', 'nope'] } });
  assert.equal(done.status, 200);
  assert.equal(done.body.group.onboardingPending, undefined);
  assert.deepEqual(done.body.group.onboardingAnswers, { likes: ['games', 'art'] });
  const roles = g => g.members.find(m => m.id === ben.id).roleIds.sort();
  assert.deepEqual(roles(done.body.group), [gamer, artist].sort());
  assert.equal((await say(general, ben)).status, 200);

  // Changing answers later takes the roles of answers no longer picked.
  const again = await answer({ rulesAccepted: true, answers: { likes: ['art'] } });
  assert.deepEqual(roles(again.body.group), [artist]);

  // Turned off: nobody is held back and members don't get it any more; managers still see it to edit.
  const dan = await person('obdan');
  await api('POST', '/api/groups/join', { token: dan.token, body: { code: group.inviteCode } });
  assert.equal((await say(general, dan)).status, 403);
  await setup({ ...config, enabled: false });
  assert.equal((await say(general, dan)).status, 200);
  assert.equal((await detail(group, dan)).onboarding, undefined);
  assert.equal((await detail(group, ana)).onboarding.enabled, false);
});

test('a welcome screen from before becomes onboarding', async () => {
  const { mkdtempSync } = await import('node:fs');
  const { join } = await import('node:path');
  const { tmpdir } = await import('node:os');
  const file = mkdtempSync(join(tmpdir(), 'ob-'));
  let db = openDatabase(file);
  db.exec("INSERT INTO users (id, username, email, password, created_at) VALUES ('u1', 'old', 'old@example.com', 'x', 0)");
  db.exec("INSERT INTO groups (id, name, owner_id, invite_code, created_at) VALUES ('g1', 'Old', 'u1', 'OLDCODE1', 0)");
  db.prepare('INSERT INTO server_settings (group_id, welcome_screen) VALUES (?, ?)')
    .run('g1', JSON.stringify({ greeting: 'Hello!', rules: 'Be kind.\nNo spam.', channels: [] }));
  db.close();
  db = openDatabase(file);
  const row = db.prepare('SELECT * FROM onboarding WHERE group_id = ?').get('g1');
  assert.equal(row.enabled, 1);
  assert.equal(row.text, 'Hello!');
  assert.deepEqual(JSON.parse(row.rules), ['Be kind.', 'No spam.']);
  db.close();
});
