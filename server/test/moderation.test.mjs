// Reporting messages, the admins' decisions (removing, suspending, banning), what reporters and suspended people are
// told, and the picture check (with a stand-in for the classifier).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { verdictOf, verdictOfNsfw } from '../scanner.mjs';

const PNG = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fea7d6a4b40000000049454e44ae426082', 'hex');
const verdicts = new Map(); // a picture's last byte → what the stand-in classifier says
const scanner = { check: async bytes => verdicts.get(bytes.at(-1)) ?? { explicit: 0, sexy: 0, verdict: 'ok' } };
const picture = last => Buffer.concat([PNG, Buffer.from([last])]);

let server, base;
// Kept under a hidden folder, as the default one (~/.destinova) is.
const data = mkdtempSync(join(tmpdir(), '.moderation-test-'));
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, accountGraceMs: 0,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['mod@example.com'], legal: { email: 'safety@example.com' }, scanner,
    mediaDir: join(data, 'media') }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); rmSync(data, { recursive: true, force: true }); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', 'x-e2ee': '1', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const upload = (path, token, bytes) => fetch(base + path, {
  method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'image/png' }, body: bytes,
}).then(async r => ({ status: r.status, body: await r.json() }));

test('the classifier’s scores become a verdict', () => {
  assert.equal(verdictOf({ Neutral: 0.9, Porn: 0.05 }).verdict, 'ok');
  assert.equal(verdictOf({ Porn: 0.5, Hentai: 0.1 }).verdict, 'review');
  assert.equal(verdictOf({ Sexy: 0.9 }).verdict, 'review');
  assert.equal(verdictOf({ Porn: 0.6, Hentai: 0.3 }).verdict, 'block');
  assert.equal(verdictOfNsfw(0.57).verdict, 'ok');
  assert.equal(verdictOfNsfw(0.75).verdict, 'review');
  assert.equal(verdictOfNsfw(0.9).verdict, 'block');
});

test('reports, decisions and suspensions', async () => {
  const [mod, ana, troll] = [await person('mod'), await person('ana'), await person('troll')];
  assert.equal((await api('GET', '/api/me', { token: mod.token })).body.admin, true);
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: troll.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const bad = (await api('POST', `/api/channels/${channel}/messages`, { token: troll.token, body: { text: 'something awful' } })).body.message;

  // Reporting a message keeps a copy of it, even once it's deleted.
  const made = await api('POST', '/api/reports', { token: ana.token, body: { messageId: bad.id, reason: 'Threatening people' } });
  assert.equal(made.status, 200);
  assert.equal((await api('POST', '/api/reports', { token: troll.token, body: { messageId: bad.id, reason: 'me me' } })).status, 400);
  const outsider = await person('outsider');
  assert.equal((await api('POST', '/api/reports', { token: outsider.token, body: { messageId: bad.id, reason: 'nosy' } })).status, 404);
  let queue = (await api('GET', '/api/admin/reports', { token: mod.token })).body.reports;
  assert.equal(queue.length, 1);
  assert.equal(queue[0].content, 'something awful');
  assert.equal(shownName(queue[0].target.username), 'troll');
  assert.equal(queue[0].where.name, 'Squad');
  assert.equal(queue[0].messageThere, true);
  assert.equal((await api('GET', '/api/admin/reports', { token: ana.token })).status, 403);
  assert.equal((await api('GET', '/api/me/reports', { token: ana.token })).body.reports[0].outcome, 'We’re looking at it.');

  // The admin removes it and suspends the account for 7 days.
  await api('POST', `/api/admin/reports/${queue[0].id}/resolve`, { token: mod.token, body: { removeMessage: true, suspendDays: 7, note: 'threats' } });
  const page = (await api('GET', `/api/channels/${channel}/messages`, { token: ana.token })).body.messages;
  assert.ok(!page.some(m => m.id === bad.id)); // deleted messages are gone from the chat
  assert.equal((await api('GET', '/api/admin/reports', { token: mod.token })).body.reports.length, 0);
  const done = (await api('GET', '/api/admin/reports?all=1', { token: mod.token })).body.reports[0];
  assert.match(done.action, /removed the message, suspended the account for 7 days/);
  assert.equal((await api('GET', '/api/me/reports', { token: ana.token })).body.reports[0].outcome, 'We took action. Thanks for reporting.');

  // Suspended: signed out everywhere, and told why, until when, and how to appeal.
  assert.equal((await api('GET', '/api/me', { token: troll.token })).status, 401);
  const login = await api('POST', '/api/login', { body: { login: 'troll', password: 'password123' } });
  assert.equal(login.status, 403);
  assert.match(login.body.error, /suspended until .*: threats\. If you think this is a mistake, email safety@example\.com\./);
  await api('POST', `/api/admin/users/${troll.id}/unsuspend`, { token: mod.token });
  assert.equal((await api('POST', '/api/login', { body: { login: 'troll', password: 'password123' } })).status, 200);

  // A dismissed report tells the reporter no rule was broken; a ban is for good.
  const second = (await api('POST', '/api/reports', { token: ana.token, body: { userId: troll.id, reason: 'Annoying' } })).body.report;
  await api('POST', `/api/admin/reports/${second.id}/resolve`, { token: mod.token, body: {} });
  assert.match((await api('GET', '/api/me/reports', { token: ana.token })).body.reports[0].outcome, /didn’t find a rule broken/);
  const log = async () => (await api('GET', `/api/admin/users/${troll.id}/log`, { token: mod.token }))
    .body.reports.find(r => r.id === second.id);
  const decision = await log();
  assert.equal(decision.resolvedBy, mod.username);
  assert.equal(decision.canRevert, true);
  const revert = token => api('POST', `/api/admin/reports/${second.id}/revert`, { token, body: { resolvedAt: decision.resolvedAt } });
  assert.equal((await revert(ana.token)).status, 403);
  assert.equal((await revert(mod.token)).status, 200);
  assert.equal((await revert(mod.token)).status, 409);
  const reopened = (await api('GET', '/api/admin/reports', { token: mod.token })).body.reports.find(r => r.id === second.id);
  assert.equal(reopened.resolvedAt, null);
  assert.equal(reopened.resolvedBy, null);
  assert.equal(reopened.action, null);
  assert.equal(reopened.history[0].resolvedBy, mod.username);
  assert.equal(reopened.history[0].revertedBy, mod.username);
  assert.equal(reopened.history[0].action, 'dismissed');
  const pending = (await api('GET', '/api/me/reports', { token: ana.token })).body.reports[0];
  assert.equal(pending.resolvedAt, null);
  assert.ok(!('history' in pending) && !('resolvedBy' in pending));
  await api('POST', `/api/admin/reports/${second.id}/resolve`, { token: mod.token, body: { note: 'Checked again' } });
  assert.equal((await revert(mod.token)).status, 409);
  assert.equal((await log()).note, 'Checked again');
  const third = (await api('POST', '/api/reports', { token: ana.token, body: { userId: troll.id, reason: 'Again threats' } })).body.report;
  await api('POST', `/api/admin/reports/${third.id}/resolve`, { token: mod.token, body: { suspendDays: -1 } });
  assert.match((await api('POST', '/api/login', { body: { login: 'troll', password: 'password123' } })).body.error, /suspended permanently/);
});

test('revert lifts only the suspension or ban still owned by that report', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const target = await person('suspensiontarget');
  const login = () => api('POST', '/api/login', { body: { login: 'suspensiontarget', password: 'password123' } });
  const suspend = async days => {
    const { id } = (await api('POST', '/api/reports', { token: mod, body: { userId: target.id, reason: 'Abuse' } })).body.report;
    await api('POST', `/api/admin/reports/${id}/resolve`, { token: mod, body: { suspendDays: days } });
    const report = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === id);
    assert.equal(report.suspensionHere, true);
    return report;
  };
  const revert = r => api('POST', `/api/admin/reports/${r.id}/revert`, { token: mod, body: { resolvedAt: r.resolvedAt } });
  const first = await suspend(7);
  const second = await suspend(-1);
  assert.equal((await revert(first)).status, 200);
  assert.match((await login()).body.error, /suspended permanently/);
  assert.equal((await revert(second)).status, 200);
  assert.equal((await login()).status, 200);
  const third = await suspend(2);
  assert.equal((await revert({ ...third, resolvedAt: 0 })).status, 409);
  assert.equal((await login()).status, 403);
  assert.equal((await revert(third)).status, 200);
  assert.equal((await login()).status, 200);
});

test('pictures: in servers sexual ones are removed (appealable); elsewhere clearly sexual ones refused, borderline ones reported; encrypted messages reported with what the app showed', async () => {
  const [ben, cy] = [await person('ben'), await person('cy')];
  const group = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'Pics' } })).body.group;
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.channels[0].id;
  verdicts.set(1, { explicit: 0.95, sexy: 0.02, verdict: 'block' });
  verdicts.set(2, { explicit: 0.5, sexy: 0.1, verdict: 'review' });
  assert.equal((await upload(`/api/channels/${channel}/pictures?width=1&height=1`, ben.token, picture(0))).status, 200);
  // In a server, clearly sexual and borderline ones alike are removed, and can be appealed.
  for (const n of [1, 2]) {
    const removed = await upload(`/api/channels/${channel}/pictures?width=1&height=1`, ben.token, picture(n));
    assert.equal(removed.status, 400);
    assert.match(removed.body.error, /removed: it looks like sexual content.*appeal/);
    assert.ok(removed.body.appeal);
  }
  // In a DM (not encrypted yet), clearly sexual ones are refused and borderline ones go through, reported.
  await api('POST', '/api/friends', { token: ben.token, body: { username: cy.username } });
  await api('POST', `/api/friends/${ben.id}/accept`, { token: cy.token });
  const dm = (await api('POST', '/api/dms', { token: ben.token, body: { userIds: [cy.id] } })).body.dm;
  const refused = await upload(`/api/channels/${dm.channelId}/pictures?width=1&height=1`, ben.token, picture(1));
  assert.equal(refused.status, 400);
  assert.match(refused.body.error, /can’t be sent: it looks like sexual content/);
  assert.equal(refused.body.appeal, undefined);
  assert.equal((await upload(`/api/channels/${dm.channelId}/pictures?width=1&height=1`, ben.token, picture(2))).status, 200);
  const avatar = await fetch(base + '/api/me/avatar', { method: 'PUT', headers: { authorization: 'Bearer ' + cy.token, 'content-type': 'image/png' }, body: picture(1) });
  assert.equal(avatar.status, 400);

  const admin = await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } });
  const queue = (await api('GET', '/api/admin/reports', { token: admin.body.token })).body.reports.filter(r => r.source === 'auto');
  // Refused ones are kept too until handled, so the admins can check them.
  assert.deepEqual(queue.map(r => [shownName(r.target.username), r.hasPicture]).sort(), [['ben', true], ['ben', true], ['cy', true]]);
  assert.deepEqual(queue.map(r => r.refusedProfilePicture).sort(), [false, false, true]);
  const kept = queue.find(r => /might be sexual/.test(r.reason));
  const evidence = await fetch(`${base}/api/admin/reports/${kept.id}/picture`, { headers: { authorization: 'Bearer ' + admin.body.token } });
  assert.ok(Buffer.from(await evidence.arrayBuffer()).equals(picture(2)));

  // The removed ones are handled already (only an appeal brings them to the admins), but kept.
  const removed = (await api('GET', '/api/admin/reports?all=1', { token: admin.body.token })).body.reports
    .filter(r => r.source === 'auto' && r.action === 'removed automatically');
  assert.equal(removed.length, 2);
  assert.equal(removed[0].canRevert, false);
  assert.equal((await api('POST', `/api/admin/reports/${removed[0].id}/revert`, {
    token: admin.body.token, body: { resolvedAt: removed[0].resolvedAt },
  })).status, 409);
  assert.ok(removed.every(r => r.hasPicture && shownName(r.target.username) === 'ben'));

  // An encrypted DM: the server can't read it, so the report carries what the reporter's app showed.
  const b64 = n => Buffer.alloc(n, 3).toString('base64');
  for (const who of [ben, cy]) await api('PUT', '/api/me/keys', { token: who.token, body: { publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 } });
  const state = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ben.token })).body;
  await api('POST', `/api/dms/${dm.id}/keys`, { token: ben.token, body: { version: 1, keys: state.members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: b64(92) })) } });
  const scrambled = await fetch(`${base}/api/channels/${dm.channelId}/pictures?width=1&height=1&enc=1`, {
    method: 'POST', headers: { authorization: 'Bearer ' + ben.token, 'content-type': 'application/octet-stream' }, body: Buffer.alloc(64, 9) });
  const pic = (await scrambled.json()).picture;
  const msg = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { cipher: b64(40), enc: 1, pictureId: pic.id } })).body.message;
  const report = (await api('POST', '/api/reports', { token: cy.token, body: { messageId: msg.id, reason: 'Sent me something gross', content: 'what it said' } })).body.report;
  assert.equal(report.picture, true);
  assert.equal((await upload(`/api/reports/${report.id}/picture`, cy.token, picture(7))).status, 200);
  const dmReport = (await api('GET', '/api/admin/reports', { token: admin.body.token })).body.reports.find(r => r.id === report.id);
  assert.equal(dmReport.content, 'what it said');
  assert.equal(dmReport.hasPicture, true);
  assert.equal(dmReport.where.kind, 'dm');
});

test('a flagged profile picture can be removed and blocked', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [fay, gus] = [await person('pfpfay'), await person('pfpgus')];
  verdicts.set(4, { explicit: 0.5, sexy: 0.1, verdict: 'review' });
  const put = (who, bytes) => fetch(base + '/api/me/avatar', { method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'image/png' }, body: bytes });
  assert.equal((await put(fay, picture(4))).status, 200);
  assert.equal((await put(gus, picture(4))).status, 200);
  const report = (await api('GET', '/api/admin/reports', { token: mod })).body.reports.find(r => r.target.id === fay.id);
  assert.equal(report.profilePicture, true);
  await api('POST', `/api/admin/reports/${report.id}/resolve`, { token: mod, body: { removePicture: true } });
  assert.equal((await fetch(`${base}/api/avatars/${encodeURIComponent(fay.username)}`, { headers: { authorization: 'Bearer ' + gus.token } })).status, 404);
  const done = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === report.id);
  assert.equal(done.action, 'removed the profile picture, blocked the picture');
  // The same picture is refused from then on, for anyone and anywhere.
  for (const who of [fay, gus]) {
    const again = await put(who, picture(4));
    assert.equal(again.status, 400);
    assert.match((await again.json()).error, /removed by Destinova’s moderators/);
  }
  assert.equal((await put(fay, picture(0))).status, 200);
  const other = (await api('GET', '/api/admin/reports', { token: mod })).body.reports.find(r => r.target.id === gus.id);
  await api('POST', `/api/admin/reports/${other.id}/resolve`, { token: mod, body: { removePicture: true, suspendDays: 2 } });
  const both = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === other.id);
  assert.ok(both.suspensionHere && both.blockHere);
  const revert = r => api('POST', `/api/admin/reports/${r.id}/revert`, { token: mod, body: { resolvedAt: r.resolvedAt } });
  assert.equal((await revert(done)).status, 200);
  assert.equal((await put(fay, picture(4))).status, 400);
  assert.equal((await revert(both)).status, 200);
  assert.equal((await put(fay, picture(4))).status, 200);
  assert.equal((await api('POST', '/api/login', { body: { login: 'pfpgus', password: 'password123' } })).status, 200);
});

test('reports say why from a list, carry the reporter’s screenshots, and admins see the person’s log', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [dee, eve] = [await person('deeclips'), await person('eve')];
  const group = (await api('POST', '/api/groups', { token: dee.token, body: { name: 'Hangout' } })).body.group;
  await api('POST', '/api/groups/join', { token: eve.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: dee.token })).body.group.channels[0].id;
  for (const text of ['hi all', 'you are all idiots']) {
    await api('POST', `/api/channels/${channel}/messages`, { token: eve.token, body: { text } });
  }

  // A reason from the list, with or without more words; "other" needs them; an unknown one is refused.
  const bad = (await api('POST', '/api/reports', { token: dee.token, body: { userId: eve.id, category: 'nonsense' } }));
  assert.equal(bad.status, 400);
  assert.equal((await api('POST', '/api/reports', { token: dee.token, body: { userId: eve.id, category: 'other' } })).status, 400);
  const made = (await api('POST', '/api/reports', { token: dee.token,
    body: { userId: eve.id, groupId: group.id, category: 'harassment', details: 'Insults everyone' } })).body.report;
  assert.equal(made.screenshots, 5);
  const plain = (await api('POST', '/api/reports', { token: dee.token, body: { userId: eve.id, category: 'spam' } })).body.report;
  await api('POST', '/api/reports', { token: dee.token, body: { userId: eve.id, category: 'other', details: 'Weird stuff' } });

  // Screenshots: only the reporter adds them, pictures only, five at most.
  assert.equal((await upload(`/api/reports/${made.id}/screenshots`, eve.token, picture(5))).status, 404);
  assert.equal((await upload(`/api/reports/${made.id}/screenshots`, dee.token, Buffer.from('not a picture'))).status, 400);
  for (let i = 0; i < 5; i++) assert.equal((await upload(`/api/reports/${made.id}/screenshots`, dee.token, picture(10 + i))).body.n, i);
  assert.equal((await upload(`/api/reports/${made.id}/screenshots`, dee.token, picture(20))).status, 400);

  const queue = (await api('GET', '/api/admin/reports', { token: mod })).body.reports;
  const shown = queue.find(r => r.id === made.id);
  assert.equal(shown.category, 'harassment');
  assert.equal(shown.reason, 'Harassment or bullying: Insults everyone');
  assert.equal(shown.screenshots, 5);
  assert.equal(queue.find(r => r.id === plain.id).reason, 'Spam or scams');
  const shot = await fetch(`${base}/api/admin/reports/${made.id}/screenshots/3`, { headers: { authorization: 'Bearer ' + mod } });
  assert.ok(Buffer.from(await shot.arrayBuffer()).equals(picture(13)));
  assert.equal((await fetch(`${base}/api/admin/reports/${made.id}/screenshots/3`, { headers: { authorization: 'Bearer ' + dee.token } })).status, 403);

  // The person's log: their account, the reports about them, their servers and recent messages there.
  assert.equal((await api('GET', `/api/admin/users/${eve.id}/log`, { token: dee.token })).status, 403);
  const log = (await api('GET', `/api/admin/users/${eve.id}/log`, { token: mod })).body;
  assert.equal(shownName(log.user.username), 'eve');
  assert.equal(log.reports.length, 3);
  assert.deepEqual(log.servers.map(s => s.name), ['Hangout']);
  assert.deepEqual(log.messages.map(m => m.text), ['you are all idiots', 'hi all']);
  assert.equal(log.messages[0].where.name, 'Hangout');
  assert.equal(log.encryptedMessages, 0);

  // Older apps still send just a reason.
  assert.equal((await api('POST', '/api/reports', { token: dee.token, body: { userId: eve.id, reason: 'Being rude' } })).status, 200);
});

test('admins see how many people signed up and are online', async () => {
  const admin = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const someone = await person('newcomer');
  await api('GET', '/api/me', { token: someone.token });
  const stats = await api('GET', '/api/admin/stats', { token: admin });
  assert.equal(stats.status, 200);
  const total = stats.body.users.total;
  assert.ok(total >= 7 && stats.body.users.today === total);
  assert.ok(stats.body.online >= 2);
  assert.ok(stats.body.active.day >= 2);
  assert.deepEqual(stats.body.voice, { people: 0, rooms: 0 });
  assert.equal(stats.body.signupsPerDay.length, 30);
  assert.equal(stats.body.signupsPerDay.at(-1).count, total);
  assert.equal(shownName(stats.body.newest[0].username), 'newcomer');
  assert.equal((await api('GET', '/api/admin/stats', { token: someone.token })).status, 403);
});

test('pictures sent as files and videos are checked too (videos from a few frames)', async () => {
  const dee = (await api('POST', '/api/login', { body: { login: 'newcomer', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: dee.token, body: { name: 'Clips' } })).body.group;
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: dee.token })).body.group.channels[0].id;
  verdicts.set(1, { explicit: 0.95, sexy: 0.02, verdict: 'block' });
  const file = await upload(`/api/channels/${channel}/files?name=a.png&type=image/png`, dee.token, picture(1));
  assert.equal(file.status, 400);
  assert.match(file.body.error, /sexual content/);
  assert.equal((await upload(`/api/channels/${channel}/files?name=a.png&type=image/png`, dee.token, picture(0))).status, 200);

  const { spawnSync } = await import('node:child_process');
  const { mkdtempSync, readFileSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  if (spawnSync('ffmpeg', ['-version']).status !== 0) return; // no ffmpeg here: videos go through unchecked
  const out = `${mkdtempSync(`${tmpdir()}/clip-`)}/clip.mp4`;
  spawnSync('ffmpeg', ['-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=blue:s=64x64:d=2', '-pix_fmt', 'yuv420p', out]);
  const video = readFileSync(out);
  const send = () => fetch(`${base}/api/channels/${channel}/videos?width=64&height=64`, {
    method: 'POST', headers: { authorization: 'Bearer ' + dee.token, 'content-type': 'video/mp4' }, body: video,
  }).then(async r => ({ status: r.status, body: await r.json() }));
  // The stand-in classifier reads a frame's last byte: a JPEG ends in 0xD9.
  verdicts.set(0xd9, { explicit: 0.95, sexy: 0, verdict: 'block' });
  const refused = await send();
  assert.equal(refused.status, 400);
  assert.match(refused.body.error, /video was removed/);
  verdicts.set(0xd9, { explicit: 0.5, sexy: 0, verdict: 'review' });
  assert.equal((await send()).status, 400);
  verdicts.delete(0xd9);
  assert.equal((await send()).status, 200);

  const admin = await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } });
  const mine = (await api('GET', '/api/admin/reports?all=1', { token: admin.body.token })).body.reports
    .filter(r => r.source === 'auto' && shownName(r.target.username) === 'newcomer');
  assert.deepEqual(mine.map(r => r.reason.slice(0, 7)).sort(), ['A pictu', 'A video', 'A video']);
  assert.ok(mine.every(r => r.hasPicture && r.action === 'removed automatically'));
});

test('a child at risk: the message is hidden at once, its pictures kept as evidence, and it can be passed to the police', async () => {
  const [mod, gil, ivo] = [(await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body,
    await person('gil'), await person('ivo')];
  const group = (await api('POST', '/api/groups', { token: gil.token, body: { name: 'Kids' } })).body.group;
  await api('POST', '/api/groups/join', { token: ivo.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: gil.token })).body.group.channels[0].id;
  const ids = [];
  for (const n of [30, 31]) ids.push((await upload(`/api/channels/${channel}/pictures?width=1&height=1`, ivo.token, picture(n))).body.picture.id);
  const bad = (await api('POST', `/api/channels/${channel}/messages`, { token: ivo.token, body: { text: 'look', pictureId: ids[0], morePictureIds: [ids[1]] } })).body.message;
  const words = (await api('POST', `/api/channels/${channel}/messages`, { token: ivo.token, body: { text: 'how old are you' } })).body.message;

  const made = (await api('POST', '/api/reports', { token: gil.token, body: { messageId: bad.id, category: 'child' } })).body.report;
  assert.equal(made.hidden, true);
  // Words alone wait for an admin.
  assert.equal((await api('POST', '/api/reports', { token: gil.token, body: { messageId: words.id, category: 'child' } })).body.report.hidden, false);
  const shown = (await api('GET', `/api/channels/${channel}/messages`, { token: gil.token })).body.messages;
  assert.ok(!shown.some(m => m.id === bad.id && !m.deleted && m.text === 'look'));
  assert.ok(shown.some(m => m.id === words.id && m.text === 'how old are you'));

  // The reported person deletes their account: the evidence and who they were stay with the report.
  assert.equal((await api('DELETE', '/api/me', { token: ivo.token, body: { password: 'password123' } })).status, 200);
  const report = (await api('GET', '/api/admin/reports', { token: mod.token })).body.reports.find(r => r.id === made.id);
  assert.equal(report.childSafety.hidden, true);
  assert.equal(report.childSafety.email, 'ivo@example.com');
  assert.match(report.childSafety.help, /Child Focus/);
  assert.deepEqual(report.childSafety.media.map(m => m.n), [0, 1]);
  for (const [n, last] of [[0, 30], [1, 31]]) {
    const kept = await fetch(`${base}/api/admin/reports/${made.id}/media/${n}`, { headers: { authorization: 'Bearer ' + mod.token } });
    assert.ok(Buffer.from(await kept.arrayBuffer()).equals(picture(last)));
  }
  assert.equal((await fetch(`${base}/api/admin/reports/${made.id}/media/0`, { headers: { authorization: 'Bearer ' + gil.token } })).status, 403);

  // A video (kept as a file) is copied too.
  const clip = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(2048, 5)]);
  const gilVideo = await fetch(`${base}/api/channels/${channel}/videos?width=64&height=64`, {
    method: 'POST', headers: { authorization: 'Bearer ' + gil.token, 'content-type': 'application/octet-stream' }, body: clip });
  const video = (await gilVideo.json()).video;
  const sent = (await api('POST', `/api/channels/${channel}/messages`, { token: gil.token, body: { pictureId: video.id } })).body.message;
  const jo = await person('jo');
  await api('POST', '/api/groups/join', { token: jo.token, body: { code: group.inviteCode } });
  const videoReport = (await api('POST', '/api/reports', { token: jo.token, body: { messageId: sent.id, category: 'child' } })).body.report;
  assert.equal(videoReport.hidden, true);
  const queued = (await api('GET', '/api/admin/reports', { token: mod.token })).body.reports.find(r => r.id === videoReport.id);
  assert.deepEqual(queued.childSafety.media.map(m => m.video), [true]);
  const keptVideo = await fetch(`${base}/api/admin/reports/${videoReport.id}/media/0`, { headers: { authorization: 'Bearer ' + mod.token } });
  assert.ok(Buffer.from(await keptVideo.arrayBuffer()).equals(clip));

  await api('POST', `/api/admin/reports/${made.id}/resolve`, { token: mod.token, body: { police: true } });
  const done = (await api('GET', '/api/admin/reports?all=1', { token: mod.token })).body.reports.find(r => r.id === made.id);
  assert.match(done.action, /passed to the police/);
});

test('a picture the check removed from a server can be appealed: let through, or kept removed', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [fay, gus] = [await person('fay'), await person('gus')];
  const group = (await api('POST', '/api/groups', { token: fay.token, body: { name: 'Art' } })).body.group;
  await api('POST', '/api/groups/join', { token: gus.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: fay.token })).body.group.channels[0].id;
  const send = (who, n) => upload(`/api/channels/${channel}/pictures?width=1&height=1`, who.token, picture(n));
  verdicts.set(40, { explicit: 0.9, sexy: 0, verdict: 'block' });
  verdicts.set(41, { explicit: 0.5, sexy: 0, verdict: 'review' });

  const first = (await send(fay, 40)).body.appeal;
  let mine = (await api('GET', '/api/me/reports', { token: fay.token })).body.removed;
  assert.equal(mine.length, 1);
  assert.deepEqual([mine[0].id, mine[0].canAppeal, mine[0].what], [first, true, 'A picture you sent in Art']);

  // Only the sender appeals, once.
  assert.equal((await api('POST', `/api/appeals/${first}`, { token: gus.token, body: {} })).status, 404);
  assert.equal((await api('POST', `/api/appeals/${first}`, { token: fay.token, body: { reason: 'It is a painting' } })).status, 200);
  assert.equal((await api('POST', `/api/appeals/${first}`, { token: fay.token, body: {} })).status, 400);
  mine = (await api('GET', '/api/me/reports', { token: fay.token })).body.removed;
  assert.equal(mine[0].canAppeal, false);
  assert.match(mine[0].outcome, /appealed/);

  // The admins see it in the queue with the appeal, and let it through: fay can send that picture now (not gus).
  const open = (await api('GET', '/api/admin/reports', { token: mod })).body.reports.find(r => r.id === first);
  assert.deepEqual(open.appeal.text, 'It is a painting');
  assert.equal(open.hasPicture, true);
  await api('POST', `/api/admin/reports/${first}/resolve`, { token: mod, body: { allow: true } });
  assert.equal((await send(fay, 40)).status, 200);
  assert.equal((await send(gus, 40)).status, 400);
  assert.match((await api('GET', '/api/me/reports', { token: fay.token })).body.removed[0].outcome, /accepted/);

  const accepted = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === first);
  assert.equal((await api('POST', `/api/admin/reports/${first}/revert`, {
    token: mod, body: { resolvedAt: accepted.resolvedAt },
  })).status, 200);
  assert.equal((await send(fay, 40)).status, 400);

  // Turned down: it stays removed.
  const second = (await send(fay, 41)).body.appeal;
  await api('POST', `/api/appeals/${second}`, { token: fay.token, body: {} });
  await api('POST', `/api/admin/reports/${second}/resolve`, { token: mod, body: { note: 'Not a painting' } });
  const handled = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === second);
  assert.equal(handled.action, 'kept it removed');
  // Both removals can have the same timestamp. Check the appeal we just resolved.
  mine = (await api('GET', '/api/me/reports', { token: fay.token })).body.removed;
  assert.match(mine.find(r => r.id === second)?.outcome, /turned down.*Not a painting/);
  assert.equal((await send(fay, 41)).status, 400);
});

test('a refused profile picture is kept for the admins, who block it or let them keep it', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [hal, ivy] = [await person('pfphal'), await person('pfpivy')];
  verdicts.set(5, { explicit: 0.82, sexy: 0, verdict: 'block' });
  const put = (who, bytes) => fetch(base + '/api/me/avatar', { method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'image/png' }, body: bytes });
  const avatarOf = who => fetch(`${base}/api/avatars/${encodeURIComponent(who.username)}`, { headers: { authorization: 'Bearer ' + mod } });
  const refusedFor = async who => (await api('GET', '/api/admin/reports', { token: mod })).body.reports.find(r => r.target.id === who.id);
  for (const who of [hal, ivy]) assert.equal((await put(who, picture(5))).status, 400);

  // Let through: it becomes their profile picture, and they can put it up again.
  const halReport = await refusedFor(hal);
  assert.equal(halReport.refusedProfilePicture, true);
  const shown = await fetch(`${base}/api/admin/reports/${halReport.id}/picture`, { headers: { authorization: 'Bearer ' + mod } });
  assert.ok(Buffer.from(await shown.arrayBuffer()).equals(picture(5)));
  await api('POST', `/api/admin/reports/${halReport.id}/resolve`, { token: mod, body: { keepPicture: true } });
  const avatar = await avatarOf(hal);
  assert.equal(avatar.status, 200);
  assert.ok(Buffer.from(await avatar.arrayBuffer()).equals(picture(5)));
  assert.equal((await put(hal, picture(5))).status, 200);
  // Handled: the kept copy is gone from the report.
  const halDone = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === halReport.id);
  assert.equal(halDone.action, 'let them keep the profile picture');
  assert.equal(halDone.hasPicture, false);
  assert.equal(halDone.refusedProfilePicture, false);

  // Removed: blocked (but hal was let through it, so blocking it for ivy blocks it for everyone, hal included).
  const ivyReport = await refusedFor(ivy);
  await api('POST', `/api/admin/reports/${ivyReport.id}/resolve`, { token: mod, body: { removePicture: true } });
  assert.equal((await avatarOf(ivy)).status, 404);
  const again = await put(ivy, picture(5));
  assert.equal(again.status, 400);
  assert.match((await again.json()).error, /removed by Destinova’s moderators/);
  const blocked = (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports.find(r => r.id === ivyReport.id);
  assert.ok(!blocked.hasPicture && blocked.blockHere);
  assert.equal((await api('POST', `/api/admin/reports/${blocked.id}/revert`, {
    token: mod, body: { resolvedAt: blocked.resolvedAt },
  })).status, 200);
  assert.equal((await put(hal, picture(5))).status, 200);
});

test('a refused banner goes back up when the admins let them keep it', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [lea, max] = [await person('banlea'), await person('banmax')];
  verdicts.set(8, { explicit: 0.9, sexy: 0, verdict: 'block' });
  verdicts.set(9, { explicit: 0.75, sexy: 0, verdict: 'review' });
  const put = (who, bytes) => fetch(base + '/api/me/banner', { method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'image/png' }, body: bytes });
  const bannerOf = who => fetch(`${base}/api/banners/${who.id}`, { headers: { authorization: 'Bearer ' + mod } });
  const reports = async () => (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports;
  const open = async who => (await reports()).find(r => r.target.id === who.id && !r.resolvedAt);

  // Refused, then let through: it becomes their banner, and they can put it up again.
  assert.equal((await put(lea, picture(8))).status, 400);
  const leaReport = await open(lea);
  assert.equal(leaReport.refusedBanner, true);
  assert.equal(leaReport.refusedProfilePicture, false);
  await api('POST', `/api/admin/reports/${leaReport.id}/resolve`, { token: mod, body: { keepPicture: true } });
  const banner = await bannerOf(lea);
  assert.equal(banner.status, 200);
  assert.ok(Buffer.from(await banner.arrayBuffer()).equals(picture(8)));
  assert.equal((await reports()).find(r => r.id === leaReport.id).action, 'let them keep the banner');
  assert.equal((await put(lea, picture(8))).status, 200);
  assert.equal(await open(lea), undefined);

  // Flagged and let through: the admins can take it off their profile and block it.
  assert.equal((await put(max, picture(9))).status, 200);
  const maxReport = await open(max);
  assert.equal(maxReport.banner, true);
  await api('POST', `/api/admin/reports/${maxReport.id}/resolve`, { token: mod, body: { removePicture: true } });
  assert.equal((await bannerOf(max)).status, 404);
  assert.equal((await put(max, picture(9))).status, 400);
  // Unblocked again: back up as their banner.
  await api('POST', `/api/admin/reports/${maxReport.id}/resolve`, { token: mod, body: { keepPicture: true } });
  assert.equal((await bannerOf(max)).status, 200);
  assert.match((await reports()).find(r => r.id === maxReport.id).action, /removed the banner.*later unblocked the picture, let them keep the banner$/);
});

test('a report says whether its picture is still up', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [ida, noa] = [await person('stillida'), await person('stillnoa')];
  verdicts.set(41, { explicit: 0.55, sexy: 0.1, verdict: 'review' });
  for (const [who, kind, flag] of [[ida, 'avatar', 'profilePicture'], [noa, 'banner', 'banner']]) {
    const put = async bytes => assert.equal((await fetch(`${base}/api/me/${kind}`,
      { method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'image/png' }, body: bytes })).status, 200);
    await put(picture(41));
    const { id } = (await api('GET', '/api/admin/reports', { token: mod })).body.reports.find(r => r.target.id === who.id);
    // In the queue and in the person's log.
    const flags = async () => {
      const lists = [(await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports,
        (await api('GET', `/api/admin/users/${who.id}/log`, { token: mod })).body.reports];
      return lists.map(reports => { const r = reports.find(x => x.id === id); return [r.profilePicture, r.banner]; });
    };
    const shown = flag === 'banner' ? [false, true] : [true, false];
    assert.deepEqual(await flags(), [shown, shown]);
    await put(picture(42)); // another one, just as big
    assert.deepEqual(await flags(), [[false, false], [false, false]]);
    await put(Buffer.concat([picture(41), picture(41)])); // a bigger one that starts the same
    assert.deepEqual(await flags(), [[false, false], [false, false]]);
    await put(picture(41));
    assert.deepEqual(await flags(), [shown, shown]);
    await api('DELETE', `/api/me/${kind}`, { token: who.token });
    assert.deepEqual(await flags(), [[false, false], [false, false]]);
  }
});

test('a flagged profile picture can be kept, and a blocked one unblocked', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const [jon, kai] = [await person('pfpjon'), await person('pfpkai')];
  verdicts.set(6, { explicit: 0.58, sexy: 0.11, verdict: 'review' });
  verdicts.set(7, { explicit: 0.6, sexy: 0, verdict: 'review' });
  const put = (who, bytes) => fetch(base + '/api/me/avatar', { method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'image/png' }, body: bytes });
  const avatarOf = who => fetch(`${base}/api/avatars/${encodeURIComponent(who.username)}`, { headers: { authorization: 'Bearer ' + mod } });
  const reports = async () => (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports;
  const open = async who => (await reports()).find(r => r.target.id === who.id && !r.resolvedAt);

  // Kept: it stays up, and putting it up again isn't flagged again.
  assert.equal((await put(jon, picture(6))).status, 200);
  const jonReport = await open(jon);
  assert.equal(jonReport.profilePicture, true);
  await api('POST', `/api/admin/reports/${jonReport.id}/resolve`, { token: mod, body: { keepPicture: true } });
  assert.equal((await reports()).find(r => r.id === jonReport.id).action, 'let them keep the profile picture');
  assert.equal((await avatarOf(jon)).status, 200);
  assert.equal((await put(jon, picture(6))).status, 200);
  assert.equal(await open(jon), undefined);

  // Blocked by mistake, then unblocked: put back up, and allowed again.
  assert.equal((await put(kai, picture(7))).status, 200);
  const kaiReport = await open(kai);
  await api('POST', `/api/admin/reports/${kaiReport.id}/resolve`, { token: mod, body: { removePicture: true } });
  assert.equal((await avatarOf(kai)).status, 404);
  assert.equal((await reports()).find(r => r.id === kaiReport.id).pictureBlocked, true);
  await api('POST', `/api/admin/reports/${kaiReport.id}/resolve`, { token: mod, body: { keepPicture: true } });
  const after = (await reports()).find(r => r.id === kaiReport.id);
  assert.equal(after.pictureBlocked, false);
  assert.equal(after.history[0].resolvedBy, after.resolvedBy);
  assert.equal(after.history[0].action, 'removed the profile picture, blocked the picture');
  assert.match(after.action, /^removed the profile picture, blocked the picture; later unblocked the picture, let them keep the profile picture$/);
  assert.equal((await avatarOf(kai)).status, 200);
  assert.equal((await put(kai, picture(7))).status, 200);
  assert.equal(await open(kai), undefined);
});

test('open safety reports precede newer routine reports and leave priority when handled', async () => {
  const mod = (await api('POST', '/api/login', { body: { login: 'mod', password: 'password123' } })).body.token;
  const reporter = await person('safetyqueue');
  const target = await person('queuetarget');
  const ids = [];
  for (const category of ['child', 'threats', 'selfharm', 'spam']) {
    const result = await api('POST', '/api/reports', { token: reporter.token, body: { userId: target.id, category } });
    ids.push(result.body.report.id);
  }
  const queue = async () => (await api('GET', '/api/admin/reports?all=1', { token: mod })).body.reports
    .filter(r => ids.includes(r.id)).map(r => r.category);
  const open = await queue();
  assert.deepEqual(open.slice(0, 3).sort(), ['child', 'selfharm', 'threats']);
  assert.equal(open[3], 'spam');
  await api('POST', `/api/admin/reports/${ids[1]}/resolve`, { token: mod, body: {} });
  const updated = await queue();
  assert.deepEqual(updated.slice(0, 2).sort(), ['child', 'selfharm']);
  assert.deepEqual(updated.slice(2), ['spam', 'threats']);
});

test('upgrade preserves picture blocks and links only unambiguous active suspensions', t => {
  const dir = mkdtempSync(join(tmpdir(), 'moderation-upgrade-'));
  let db = openDatabase(dir);
  t.after(() => { db.close(); rmSync(dir, { recursive: true, force: true }); });
  db.exec(`ALTER TABLE users DROP COLUMN suspension_report_id;
    DROP TABLE blocked_pictures;
    CREATE TABLE blocked_pictures (hash TEXT PRIMARY KEY, blocked_at INTEGER NOT NULL, blocked_by TEXT, report_id TEXT);
    INSERT INTO blocked_pictures VALUES ('hash', 1, 'mod', 'temporary')`);
  const now = Date.now();
  const addUser = db.prepare(`INSERT INTO users (id, username, email, password, created_at, suspended_until, suspended_reason)
    VALUES (?, ?, ?, 'unused', 1, ?, 'reason')`);
  const addReport = db.prepare(`INSERT INTO reports (id, target_id, target_name, reason, created_at, resolved_at, action, note, resolved_by)
    VALUES (?, ?, 'name', 'abuse', 1, ?, ?, 'reason', 'mod')`);
  for (const id of ['temporary', 'permanent', 'ambiguous']) {
    addUser.run(id, id + '#1234', id + '@example.com', id === 'temporary' ? now + 864e5 : 8.64e15);
    addReport.run(id, id, now, id === 'temporary' ? 'suspended the account for 1 day' : 'banned the account');
  }
  addReport.run('other', 'ambiguous', now - 1000, 'banned the account');
  db.close();
  db = openDatabase(dir);
  const source = id => db.prepare('SELECT suspension_report_id AS id FROM users WHERE id = ?').get(id).id;
  assert.equal(source('temporary'), 'temporary');
  assert.equal(source('permanent'), 'permanent');
  assert.equal(source('ambiguous'), null);
  assert.equal(db.prepare('SELECT report_id FROM blocked_pictures WHERE hash = ?').get('hash').report_id, 'temporary');
  db.exec("INSERT INTO blocked_pictures VALUES ('hash', 2, 'mod', 'other')");
});
