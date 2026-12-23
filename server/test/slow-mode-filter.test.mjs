// Slow mode (a wait between someone's messages in a channel) and a server's word filter.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { hasBlockedWord, hasProfanity, tidyBlockedWords } from '../word-filter.mjs';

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
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function server3(name) {
  const [owner, member, mod] = [await person(`${name}o`), await person(`${name}m`), await person(`${name}d`)];
  let group = (await api('POST', '/api/groups', { token: owner.token, body: { name } })).body.group;
  for (const who of [member, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Mods', permissions: ['manage_messages'] } })).body.group;
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: owner.token, body: { roleIds: [group.roles.find(r => r.name === 'Mods').id] } });
  return { owner, member, mod, group, general: group.channels[0].id };
}
const detail = async (group, who) => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group;
const say = (who, channel, text) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } });

test('slow mode: set by channel managers, makes others wait, moderators exempt', async () => {
  const { owner, member, mod, group, general } = await server3('slow');
  // Only someone who can manage channels sets it, and only to one of the offered waits.
  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: member.token, body: { slowMode: 30 } })).status, 403);
  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 7 } })).status, 400);
  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 30 } })).status, 200);

  const forMember = (await detail(group, member)).channels.find(c => c.id === general);
  assert.equal(forMember.slowMode, 30);
  assert.equal(forMember.slowModeExempt, undefined);
  assert.equal((await detail(group, mod)).channels.find(c => c.id === general).slowModeExempt, true);

  assert.equal((await say(member, general, 'one')).status, 200);
  const refused = await say(member, general, 'two');
  assert.equal(refused.status, 429);
  assert.match(refused.body.error, /^Slow mode: you can send another message in (30|29) seconds\.$/);
  // The channel's page says how long is left, so the app can count down after a restart.
  const page = (await api('GET', `/api/channels/${general}/messages`, { token: member.token })).body.channel;
  assert.equal(page.slowMode, 30);
  assert.ok(page.slowModeLeft > 28000 && page.slowModeLeft <= 30000);

  // Deleting the message doesn't start the wait again.
  const last = db.prepare("SELECT id FROM messages WHERE text = 'one'").get();
  await api('DELETE', `/api/messages/${last.id}`, { token: member.token });
  assert.equal((await say(member, general, 'two')).status, 429);

  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: mod.token })).body.channel.slowModeExempt, true);
  // Moderators (and the owner) aren't held back.
  for (const who of [mod, mod, owner, owner]) assert.equal((await say(who, general, 'calm down')).status, 200);

  // Once the wait has passed, they can write again.
  db.prepare('UPDATE messages SET created_at = created_at - 31000 WHERE id = ?').run(last.id);
  assert.equal((await say(member, general, 'two')).status, 200);

  // Turned off: no wait, and the channel no longer has it.
  await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 0 } });
  assert.equal((await say(member, general, 'three')).status, 200);
  assert.equal((await detail(group, member)).channels.find(c => c.id === general).slowMode, undefined);
});

test('slow mode: a role with "Ignore slow mode" doesn\u2019t wait', async () => {
  const { owner, member, group, general } = await server3('bypass');
  await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 60 } });
  const made = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Regulars', permissions: ['bypass_slow_mode'] } })).body.group;
  const regulars = made.roles.find(r => r.name === 'Regulars');
  assert.deepEqual(regulars.permissions, ['bypass_slow_mode']);
  assert.equal((await say(member, general, 'one')).status, 200);
  assert.equal((await say(member, general, 'two')).status, 429);
  await api('PUT', `/api/groups/${group.id}/members/${member.id}/roles`, { token: owner.token, body: { roleIds: [regulars.id] } });
  assert.equal((await detail(group, member)).channels.find(c => c.id === general).slowModeExempt, true);
  for (const text of ['two', 'three', 'four']) assert.equal((await say(member, general, text)).status, 200);
});

test('slow mode: an app waiting on the channel hears of it, and someone removed meanwhile gets nothing', async () => {
  const { owner, member, mod, group, general } = await server3('slowwait');
  const page = (who, mark) => api('GET', `/api/channels/${general}/messages${mark ? `?mark=${mark}` : ''}`, { token: who.token });
  const { mark } = (await page(member)).body;
  const waiting = [page(member, mark), page(mod, mark)];
  await new Promise(resolve => setTimeout(resolve, 100));
  await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 30 } });
  const [forMember, forMod] = (await Promise.all(waiting)).map(answer => answer.body);
  assert.equal(forMember.channel.slowMode, 30);
  assert.equal(forMod.channel.slowModeExempt, true);

  const last = page(member, forMember.mark);
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${member.id}`, { token: owner.token })).status, 200);
  await say(owner, general, 'not for them');
  assert.equal((await last).status, 404);
});

test('slow mode: longer waits read in minutes; only server channels have it', async () => {
  const { owner, member, general } = await server3('slow2');
  await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { slowMode: 900 } });
  await say(member, general, 'hi');
  assert.equal((await say(member, general, 'hi again')).body.error, 'Slow mode: you can send another message in 15 minutes.');

  const friend = await person('slow2f');
  await api('POST', '/api/friends', { token: member.token, body: { username: friend.username } });
  await api('POST', `/api/friends/${member.id}/accept`, { token: friend.token });
  const dm = (await api('POST', '/api/dms', { token: member.token, body: { userIds: [friend.id] } })).body.dm;
  assert.notEqual((await api('PATCH', `/api/channels/${dm.channelId}`, { token: member.token, body: { slowMode: 5 } })).status, 200);
});

test('word filter: matching whole words and phrases, any case', () => {
  const list = tidyBlockedWords(['  Darn ', 'darn', 'big   meanie', 'heck*', '*', ''], () => assert.fail('no error expected'));
  assert.deepEqual(list, ['Darn', 'big meanie', 'heck*']);
  assert.equal(hasBlockedWord('oh DARN it', list), true);
  assert.equal(hasBlockedWord('darn!', list), true);
  assert.equal(hasBlockedWord('darned', list), false);
  assert.equal(hasBlockedWord('undarn', list), false);
  assert.equal(hasBlockedWord('you big\n meanie', list), true);
  assert.equal(hasBlockedWord('big meanies', list), false);
  assert.equal(hasBlockedWord('heckin good', list), true);
  assert.equal(hasBlockedWord('oh heck', list), true);
  assert.equal(hasBlockedWord('check this', list), false);
  assert.equal(hasBlockedWord('fine words', list), false);
  assert.equal(hasBlockedWord('a.b (c)', ['a.b']), true);
  assert.equal(hasBlockedWord('axb', ['a.b']), false);
  // Words saved in other letters that read the same: an accent as its own character (as macOS writes them), or full-width.
  assert.equal(hasBlockedWord('no caf\u00e9 here', ['cafe\u0301']), true);
  assert.equal(hasBlockedWord('no cafe\u0301 here', ['cafe\u0301']), true);
  assert.equal(hasBlockedWord('oh darn', ['\uff44\uff41\uff52\uff4e']), true);
  assert.throws(() => tidyBlockedWords(['x'.repeat(61)], (status, message) => { throw new Error(message); }), /up to 60/);
});

test('word filter: set in server settings, stops new and edited messages from everyone', async () => {
  const { owner, member, mod, group, general } = await server3('filter');
  assert.deepEqual((await detail(group, owner)).settings.blockedWords, []);
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: member.token, body: { blockedWords: ['darn'] } })).status, 403);
  const saved = await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { blockedWords: ['Darn', 'big meanie'] } });
  assert.equal(saved.status, 200);
  assert.deepEqual(saved.body.group.settings.blockedWords, ['Darn', 'big meanie']);
  // Saving other settings keeps the list.
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { levelsOn: true } });
  assert.deepEqual((await detail(group, owner)).settings.blockedWords, ['Darn', 'big meanie']);

  const refused = await say(member, general, 'oh darn');
  assert.equal(refused.status, 400);
  assert.equal(refused.body.error, 'That message has a word this server doesn’t allow.');
  for (const who of [mod, owner]) assert.equal((await say(who, general, 'you BIG meanie')).status, 400);
  assert.equal((await say(member, general, 'darned socks')).status, 200);

  const sent = (await say(member, general, 'all fine')).body.message;
  const edit = await api('PATCH', `/api/messages/${sent.id}`, { token: member.token, body: { text: 'all darn fine' } });
  assert.equal(edit.status, 400);
  assert.equal(edit.body.error, 'That message has a word this server doesn’t allow.');
  assert.equal((await api('PATCH', `/api/messages/${sent.id}`, { token: member.token, body: { text: 'all good' } })).status, 200);

  // The audit log says it changed, not what's in it.
  const audit = (await api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { blockedWords: [] } });
  const lines = (await api('GET', `/api/channels/${audit}/messages`, { token: owner.token })).body.messages.map(m => m.text);
  assert.ok(lines.some(line => line.includes('turned the word filter off')));
  assert.ok(lines.every(line => !/darn/i.test(line)));
  assert.equal((await say(member, general, 'oh darn')).status, 200);
});

test('profanity filter: catches swearing and its usual disguises, not ordinary words or numbers', () => {
  for (const text of ['fuck this', 'FUCKING hell', 'sh1t', '$hit', 'oh @ss', 'fuuuuck', 'f.u.c.k', 'sh*t', 'you bitches',
    'what a dumbass!', 'wtf', 'motherfucker']) assert.equal(hasProfanity(text), true, text);
  for (const text of ['assist', 'Scunthorpe', 'class', 'kung fu', 'cum laude', 'fire retardant', 'cocktail', 'Dickens',
    'passport', 'bass', 'raccoon', 'titanic', 'assassin', 'it costs 455', '$55 total', 'spice', 'Mississippi', 'glass',
    'pass it', 'the therapist', 'analysis', '']) assert.equal(hasProfanity(text), false, text);
});

test('profanity filter: catches Turkish swearing, with or without Turkish letters, not ordinary words', () => {
  for (const text of ['amk', 'AMK ya', 'siktir git', 'SİKTİR', 'S1KT1R', 'orospu çocuğu', 'orospucocugu', 'piç',
    'PİÇ', 'göt', 'yarrak', 'yarağım', 'amcık', 'amına koyayım', 'aminakoyim', 'ibne', 'yavşak', 'şerefsiz', 's1kt1r',
    'pezevenk', 'puşt', 'oç']) assert.equal(hasProfanity(text), true, text);
  for (const text of ['I got it', 'nice pic', 'Amina', 'merhaba', 'teşekkürler', 'oc', 'pustule', 'sikh', 'am I late',
    'kaşar peyniri', 'Got it', 'sıkıldım', 'sık sık', 'sıkıştı', 'şık', 'çok güzel', 'öğretmen']) assert.equal(hasProfanity(text), false, text);
});

test('profanity filter: each text is read on its own, whatever the one before it was', () => {
  // The pattern is kept between texts: where it stopped in one must not decide where it starts in the next.
  for (let i = 0; i < 3; i++) {
    assert.equal(hasProfanity('a long text that has it right at the end: fuck'), true);
    assert.equal(hasProfanity('fuck'), true);
    assert.equal(hasProfanity('455 then 455 and wtf'), true); // a number first, which isn't a word
    assert.equal(hasProfanity('all fine here'), false);
  }
});

test('profanity filter: its pattern stays ready, however long nobody needed it', () => {
  // In a process of its own, whose memory can be cleaned up at will. The processor time of the checks after a few clean-ups
  // against the very first ones, which have to compile the pattern: a busy machine changes both alike.
  const script = `
    const { hasProfanity } = await import(${JSON.stringify(new URL('../word-filter.mjs', import.meta.url).href)});
    const spent = check => { const from = process.cpuUsage(); check(); const { user, system } = process.cpuUsage(from); return user + system; };
    const checks = n => { for (const text of ['Hello there ', 'Hello again ', 'Merhaba şu 🎵 ']) hasProfanity(text + n); };
    const first = spent(() => checks(0));
    const later = [1, 2, 3].map(n => { for (let i = 0; i < 4; i++) gc(); return spent(() => checks(n)); });
    console.log(JSON.stringify({ first, later: Math.min(...later) }));`;
  const { first, later } = JSON.parse(execFileSync(process.execPath, ['--expose-gc', '--input-type=module', '-e', script], { encoding: 'utf8' }));
  assert.ok(later < first / 10, `${later} µs after a clean-up, against ${first} µs the first time`);
});

test('profanity filter: a switch in server settings, blocks swearing for everyone when on', async () => {
  const { owner, member, mod, group, general } = await server3('swear');
  assert.equal((await detail(group, owner)).settings.profanityFilter, false);
  assert.equal((await say(member, general, 'oh shit')).status, 200);
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: member.token, body: { profanityFilter: true } })).status, 403);
  const saved = await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { profanityFilter: true } });
  assert.equal(saved.status, 200);
  assert.equal(saved.body.group.settings.profanityFilter, true);
  // Saving the word list keeps it on, and the two work together.
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { blockedWords: ['darn'] } });
  assert.equal((await detail(group, owner)).settings.profanityFilter, true);

  const refused = await say(member, general, 'oh sh1t');
  assert.equal(refused.status, 400);
  assert.equal(refused.body.error, 'That message has a word this server doesn’t allow.');
  for (const who of [mod, owner]) assert.equal((await say(who, general, 'FUCK')).status, 400);
  assert.equal((await say(member, general, 'oh darn')).status, 400);
  assert.equal((await say(member, general, 'a class assignment')).status, 200);
  const sent = (await say(member, general, 'all fine')).body.message;
  assert.equal((await api('PATCH', `/api/messages/${sent.id}`, { token: member.token, body: { text: 'all bullshit' } })).status, 400);

  const audit = (await api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { profanityFilter: false } });
  const lines = (await api('GET', `/api/channels/${audit}/messages`, { token: owner.token })).body.messages.map(m => m.text);
  assert.ok(lines.some(line => line.includes('turned the profanity filter off')));
  assert.equal((await say(member, general, 'oh shit')).status, 200);
});

test('word filter punishment: warnings, then longer mutes, then a kick; owner and moderators exempt', async () => {
  const { owner, member, mod, group, general } = await server3('punish');
  assert.equal((await detail(group, owner)).settings.filterPunish.mute, false);
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { profanityFilter: true } });
  // Off by default: only refused, nothing else.
  for (let i = 0; i < 3; i++) assert.equal((await say(member, general, 'shit')).body.error, 'That message has a word this server doesn’t allow.');
  assert.equal((await say(member, general, 'fine')).status, 200);

  const bad = await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { filterPunish: { muteMinutes: 0 } } });
  assert.equal(bad.status, 400);
  const saved = await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token,
    body: { filterPunish: { mute: true, warnings: 2, muteMinutes: 5, growth: 'add', stepMinutes: 10, kickAfter: 2 } } });
  assert.equal(saved.status, 200);
  assert.deepEqual(saved.body.group.settings.filterPunish,
    { mute: true, warnings: 2, muteMinutes: 5, growth: 'add', stepMinutes: 10, kickAfter: 2, removal: 'kick', resetDays: 7 });

  // Moderators and the owner: refused, never punished.
  for (const who of [mod, owner]) for (let i = 0; i < 4; i++) assert.equal((await say(who, general, 'shit')).body.error, 'That message has a word this server doesn’t allow.');

  const unmute = () => api('DELETE', `/api/groups/${group.id}/members/${member.id}/mute`, { token: owner.token });
  assert.match((await say(member, general, 'shit')).body.error, /Warning 1 of 2\.$/);
  assert.match((await say(member, general, 'shit')).body.error, /Last warning: next time you’ll be muted for 5 minutes\.$/);
  assert.match((await say(member, general, 'shit')).body.error, /You’ve been muted for 5 minutes\.$/);
  assert.equal((await say(member, general, 'hello')).status, 403);
  await unmute();
  assert.match((await say(member, general, 'shit')).body.error, /muted for 15 minutes\. Next time you’ll be removed\.$/);
  await unmute();
  assert.match((await say(member, general, 'shit')).body.error, /You’ve been removed from this server\.$/);
  assert.ok(!(await detail(group, owner)).members.some(m => m.id === member.id));

  // Back again: a fresh start (the strikes went with the kick).
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
  assert.match((await say(member, general, 'shit')).body.error, /Warning 1 of 2\.$/);
});

test('word filter punishment: doubling, ban, and forgetting old offences', async () => {
  const { muteMinutesFor, DEFAULT_PUNISHMENT } = await import('../word-filter.mjs');
  const p = { ...DEFAULT_PUNISHMENT, muteMinutes: 10, growth: 'double' };
  assert.deepEqual([1, 2, 3, 4].map(n => muteMinutesFor(p, n)), [10, 20, 40, 80]);
  assert.equal(muteMinutesFor({ ...p, growth: 'same' }, 5), 10);
  assert.equal(muteMinutesFor(p, 30), 28 * 24 * 60);

  const { owner, member, group, general } = await server3('punish2');
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token,
    body: { profanityFilter: true, filterPunish: { mute: true, warnings: 0, muteMinutes: 1, kickAfter: 1, removal: 'ban', resetDays: 1 } } });
  assert.match((await say(member, general, 'shit')).body.error, /muted for 1 minute\. Next time you’ll be banned\.$/);
  await api('DELETE', `/api/groups/${group.id}/members/${member.id}/mute`, { token: owner.token });
  // Two days on, it's forgotten: muted again rather than banned.
  db.prepare('UPDATE filter_strikes SET last_at = last_at - 2 * 864e5').run();
  assert.match((await say(member, general, 'shit')).body.error, /muted for 1 minute\./);
  await api('DELETE', `/api/groups/${group.id}/members/${member.id}/mute`, { token: owner.token });
  assert.match((await say(member, general, 'shit')).body.error, /You’ve been banned from this server\.$/);
  assert.equal((await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } })).status, 403);
});
