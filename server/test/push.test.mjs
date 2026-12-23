// iPhone push notifications (push.mjs): who gets one for a new message (DMs, group chats, @mentions, replies), what it
// says, and what stops it (their choices, muted servers, Do not disturb, signing out, a token Apple says is gone).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import http2 from 'node:http2';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { apnsSender } from '../push.mjs';
import { liveKit } from '../livekit.mjs';

const sent = []; // { token, sandbox, payload, headers }
const gone = new Set(); // tokens Apple answers 410 for
const fakeApns = {
  send: async (token, sandbox, payload, headers = {}) => {
    sent.push({ token, sandbox, payload, headers });
    return gone.has(token) ? { status: 410, reason: 'Unregistered' } : { status: 200, reason: null };
  },
};

let server, base;
const db = openDatabase(':memory:');
before(async () => {
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, apns: fakeApns }).listen(0);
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
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}
const settle = () => new Promise(resolve => setTimeout(resolve, 30));
const say = (who, channelId, text, extra = {}) =>
  api('POST', `/api/channels/${channelId}/messages`, { token: who.token, body: { text, ...extra } });
const tokenFor = n => String(n).repeat(64).slice(0, 64);

test('push notifications for DMs, group chats, mentions and replies', async () => {
  const [ana, ben, cy] = [await person('pushana'), await person('pushben'), await person('pushcy')];
  await befriend(ana, ben);
  await befriend(ana, cy);

  // A bad token is refused; Ben's and Cy's iPhones are saved.
  assert.equal((await api('POST', '/api/me/push', { token: ben.token, body: { token: 'nope' } })).status, 400);
  assert.equal((await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(1) } })).body.on, true);
  await api('POST', '/api/me/push', { token: cy.token, body: { token: tokenFor(2), sandbox: true } });

  // A DM: Ben's phone hears it, with Ana's name and the words; Ana's own message isn't sent to her.
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  await say(ana, dm.channelId, 'hey **there**');
  await settle();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, tokenFor(1));
  assert.equal(sent[0].sandbox, false);
  assert.deepEqual(sent[0].payload.aps.alert, { title: 'pushana', body: 'hey there' });
  assert.equal(sent[0].payload.aps.sound, 'default');
  assert.equal(sent[0].payload.target, `dm:${dm.id}`);
  // Who sent it, for the iPhone's picture-and-logo look (no picture yet: none to show).
  assert.equal(sent[0].payload.aps['mutable-content'], 1);
  assert.deepEqual(sent[0].payload.f, { u: ana.username, p: null });

  // With a picture: a signed link to it, which works without signing in; a changed or old one doesn't.
  const png = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fea7d6a4ad0000000049454e44ae426082', 'hex');
  assert.equal((await fetch(base + '/api/me/avatar', { method: 'PUT', headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token }, body: png })).status < 300, true);
  sent.length = 0;
  await say(ana, dm.channelId, 'pic');
  await settle();
  const link = sent[0].payload.f.p;
  assert.ok(link.startsWith(`/api/push-pictures/${encodeURIComponent(ana.username)}?until=`));
  const got = await fetch(base + link);
  assert.equal(got.status, 200);
  assert.ok((await got.arrayBuffer()).byteLength > 0);
  assert.equal((await fetch(base + link.replace('pushana', 'pushben'))).status, 404);
  assert.equal((await fetch(base + link.replace(/until=\d+/, 'until=1'))).status, 404);
  assert.match(got.headers.get('cache-control'), /max-age=3600/);
  // The next message in the same hour has the same link, so the phone needn't fetch the picture again; it's still good
  // for a day at most. Another picture: another link.
  const linkOf = async () => {
    sent.length = 0;
    await say(ana, dm.channelId, 'pic');
    await settle();
    return sent[0].payload.f.p;
  };
  const hour = () => Math.floor(Date.now() / 3600e3);
  let links, started;
  do {
    started = hour();
    links = [await linkOf(), await linkOf()];
  } while (hour() !== started);
  assert.equal(links[0], links[1]);
  const left = Number(/until=(\d+)/.exec(links[0])[1]) - Date.now();
  assert.ok(left > 22 * 3600e3 && left <= 24 * 3600e3, String(left));
  await new Promise(resolve => setTimeout(resolve, 5));
  const put = bytes => fetch(base + '/api/me/avatar', { method: 'PUT', headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token }, body: bytes });
  assert.equal((await put(png)).status, 200);
  assert.notEqual(await linkOf(), links[0]);
  // One that moves comes as its first frame: that's all iOS shows, and the notification waits for it.
  const sharp = await import('sharp').then(m => m.default, () => null);
  if (sharp) {
    const width = 64, height = 64, count = 8, data = Buffer.from(Array.from({ length: width * height * count * 3 }, (_, i) => (i * 7) % 251));
    const gif = await sharp(data, { raw: { width, height: height * count, channels: 3, pageHeight: height } })
      .gif({ delay: Array(count).fill(80) }).toBuffer();
    assert.equal((await put(gif)).status, 200);
    const moving = await fetch(base + await linkOf()), frame = Buffer.from(await moving.arrayBuffer());
    assert.deepEqual([moving.status, moving.headers.get('content-type')], [200, 'image/png']);
    const { width: w, height: h, pages = 1 } = await sharp(frame, { animated: true }).metadata();
    assert.deepEqual([w, h, pages], [64, 64, 1]);
    assert.ok(frame.length < gif.length, `${frame.length} of ${gif.length}`);
  }
  assert.equal((await fetch(base + '/api/me/avatar', { method: 'DELETE', headers: { authorization: 'Bearer ' + ana.token } })).status, 200);
  assert.equal((await fetch(base + links[0])).status, 404); // taken away: gone, also for links already out
  assert.equal(await linkOf(), null);
  sent.length = 0;
  await say(ana, dm.channelId, 'hey **there**');
  await settle();

  // A group chat: both phones, with the chat's name under the sender's.
  sent.length = 0;
  const chat = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id, cy.id] } })).body.dm;
  await say(ana, chat.channelId, 'gg');
  await settle();
  assert.deepEqual(sent.map(s => s.token).sort(), [tokenFor(1), tokenFor(2)]);
  assert.equal(sent.find(s => s.token === tokenFor(2)).sandbox, true);
  assert.equal(sent[0].payload.aps.alert.title, 'Group chat · pushana');
  assert.ok(sent[0].payload.aps.alert.subtitle);

  // Ben turned group chat notifications off, and group chat sounds off: only Cy hears; DMs still reach Ben, silently
  // when he turned DM sounds off.
  sent.length = 0;
  await api('PUT', '/api/me/settings', { token: ben.token, body: { settings: { notifications: {
    choices: { groupChat: { sound: true, notify: false }, dm: { sound: false, notify: true } }, muted: [] } } } });
  await say(ana, chat.channelId, 'again');
  await say(ana, dm.channelId, 'quiet one');
  await settle();
  assert.deepEqual(sent.map(s => s.token), [tokenFor(2), tokenFor(1)]);
  assert.equal(sent[1].payload.aps.sound, undefined);

  // A server: a plain message tells nobody; an @mention tells who it names; a reply tells who wrote the original.
  sent.length = 0;
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pushers' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  await say(ana, channelId, 'hello all');
  await settle();
  assert.equal(sent.length, 0);
  const mention = (await say(ana, channelId, 'hi @pushben')).body.message;
  await settle();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, tokenFor(1));
  assert.equal(sent[0].payload.target, `group:${group.id}`);
  assert.equal(sent[0].payload.channelId, channelId);
  assert.equal(sent[0].payload.messageId, mention.id);
  assert.equal(sent[0].payload.aps.alert.title, 'pushana tagged you in Pushers');
  assert.equal(sent[0].payload.aps.alert.subtitle, undefined);
  assert.equal(sent[0].payload.aps.alert.body, 'hi @pushben');
  sent.length = 0;
  const cyWrote = (await say(cy, channelId, 'my words')).body.message;
  await say(ana, channelId, 'answer', { replyTo: cyWrote.id });
  await settle();
  assert.deepEqual(sent.map(s => s.token), [tokenFor(2)]);
  assert.equal(sent[0].payload.aps.alert.title, 'Pushers · pushana');
  assert.equal(sent[0].payload.aps.alert.subtitle, '#general');

  // Cy turns replies off: no more for replies, @mentions still come. Then Cy mutes the server: nothing from it.
  sent.length = 0;
  await api('PUT', '/api/me/settings', { token: cy.token, body: { settings: { notifications: { choices: { reply: { sound: true, notify: false } }, muted: [] } } } });
  await say(ana, channelId, 'again', { replyTo: cyWrote.id });
  await say(ana, channelId, 'yo @pushcy');
  await settle();
  assert.deepEqual(sent.map(s => s.payload.aps.alert.body), ['yo @pushcy']);
  sent.length = 0;
  await api('PUT', '/api/me/settings', { token: cy.token, body: { settings: { notifications: { muted: [group.id] } } } });
  await say(ana, channelId, 'yo @pushcy');
  await settle();
  assert.equal(sent.length, 0);

  // Do not disturb: nothing.
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'dnd' } });
  await say(ana, dm.channelId, 'shh');
  await settle();
  assert.equal(sent.length, 0);
  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'online' } });

  // Turning push off on the phone (DELETE) stops it; so does signing out.
  await api('DELETE', '/api/me/push', { token: ben.token, body: { token: tokenFor(1) } });
  await say(ana, dm.channelId, 'there?');
  await settle();
  assert.equal(sent.length, 0);
  await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(1) } });
  await api('POST', '/api/logout', { token: ben.token });
  await say(ana, dm.channelId, 'there now?');
  await settle();
  assert.equal(sent.length, 0);

  // A token Apple says is gone is forgotten after the first try.
  gone.add(tokenFor(2));
  await say(ana, chat.channelId, 'one');
  await settle();
  await say(ana, chat.channelId, 'two');
  await settle();
  assert.equal(sent.filter(s => s.token === tokenFor(2)).length, 1);
});

test('the Apple sender signs its token with the key', async () => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const requests = [];
  const fakeSession = {
    on() {}, unref() {},
    request(headers) {
      const handlers = {};
      const req = {
        setTimeout() {}, on(event, fn) { handlers[event] = fn; return req; },
        end(body) {
          requests.push({ headers, body });
          handlers.response?.({ ':status': 200 });
          handlers.end?.();
        },
      };
      return req;
    },
  };
  const hosts = [];
  const sender = apnsSender({ keyId: 'KEY123', teamId: 'TEAM45', key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    connect: host => { hosts.push(host); return fakeSession; } });
  assert.deepEqual(await sender.send('ab'.repeat(32), false, { aps: { alert: 'hi' } }), { status: 200, reason: null });
  await sender.send('cd'.repeat(32), true, { aps: { alert: 'hi' } });
  assert.deepEqual(hosts, ['https://api.push.apple.com', 'https://api.sandbox.push.apple.com']);
  const { headers, body } = requests[0];
  assert.equal(headers[':path'], `/3/device/${'ab'.repeat(32)}`);
  assert.equal(headers['apns-topic'], 'com.destinovacall.app');
  assert.deepEqual(JSON.parse(body), { aps: { alert: 'hi' } });
  const [head, claims, signature] = headers.authorization.replace('bearer ', '').split('.');
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'ES256', kid: 'KEY123' });
  assert.equal(JSON.parse(Buffer.from(claims, 'base64url')).iss, 'TEAM45');
  assert.ok(verify('sha256', Buffer.from(`${head}.${claims}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')));
  assert.equal(apnsSender({ keyId: 'x' }), null);
});

test('a connection to Apple that stops answering is replaced for the next push', async t => {
  const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const connections = [];
  const apple = http2.createServer();
  apple.on('session', s => { connections.push(s); s.on('error', () => {}); });
  apple.on('stream', stream => {
    stream.on('error', () => {});
    if (stream.session === connections[0]) return; // died without a word: nothing comes back on it any more
    stream.respond({ ':status': 200 });
    stream.end();
  });
  await new Promise(resolve => apple.listen(0, '127.0.0.1', resolve));
  const open = [];
  t.after(() => { for (const s of open) s.destroy(); apple.close(); });
  const sender = apnsSender({ keyId: 'KEY123', teamId: 'TEAM45', key: privateKey.export({ type: 'pkcs8', format: 'pem' }), timeoutMs: 100,
    connect: () => { open.push(http2.connect(`http://127.0.0.1:${apple.address().port}`)); return open.at(-1); } });
  // Without an answer it gives up after timeoutMs; 500 ms is plenty.
  const push = () => Promise.race([sender.send('ab'.repeat(32), false, { aps: {} }), new Promise(resolve => setTimeout(resolve, 500, 'waiting'))]);
  assert.equal((await push()).status, 0);
  assert.equal((await push()).status, 200);
  assert.equal(connections.length, 2);
});

test('silent pushes while in voice (an iPhone sound fix)', async () => {
  const [ana, ben] = [await person('quietana'), await person('quietben')];
  await befriend(ana, ben);
  await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(7) } });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;

  // Ben's iPhone asks for quiet: the push still comes, without a sound.
  assert.equal((await api('POST', '/api/me/push/quiet', { token: ben.token, body: { seconds: 120 } })).status, 200);
  sent.length = 0;
  await say(ana, dm.channelId, 'you there?');
  await settle();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].payload.aps.sound, undefined);

  // Left voice: sounds again.
  await api('POST', '/api/me/push/quiet', { token: ben.token, body: { seconds: 0 } });
  sent.length = 0;
  await say(ana, dm.channelId, 'now?');
  await settle();
  assert.equal(sent[0].payload.aps.sound, 'default');
});

test('encrypted messages go along scrambled, for the iPhone to open itself', async () => {
  const [ana, ben] = [await person('sealana'), await person('sealben')];
  await befriend(ana, ben);
  await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(8) } });
  const b64 = n => Buffer.alloc(n, 7).toString('base64');
  for (const who of [ana, ben]) {
    await api('PUT', '/api/me/keys', { token: who.token, body: { publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 } });
  }
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const members = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body.members;
  const lockedFor = id => Buffer.alloc(92, id === ben.id ? 2 : 1).toString('base64');
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1,
    keys: members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: lockedFor(m.id) })) } })).status, 200);

  // The server can't read it: "New message", with the scrambled words and Ben's copy of the key for his iPhone.
  sent.length = 0;
  const cipher = b64(60);
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher, enc: 1, previewCipher: b64(40) } });
  await settle();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].payload.aps.alert.body, 'New message');
  assert.equal(sent[0].payload.aps['mutable-content'], 1);
  assert.deepEqual(sent[0].payload.e, { c: dm.id, v: 1, m: cipher, k: lockedFor(ben.id) });

  // The actual payload still fits even beyond the old 3000 character cutoff.
  sent.length = 0;
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: b64(2400), enc: 1 } });
  await settle();
  assert.equal(sent[0].payload.e.m, b64(2400));
  assert.ok(Buffer.byteLength(JSON.stringify(sent[0].payload)) <= 4096);

  for (const previewCipher of [b64(1200), undefined, 'invalid']) {
    sent.length = 0;
    const result = await api('POST', `/api/channels/${dm.channelId}/messages`,
      { token: ana.token, body: { cipher: b64(6000), enc: 1, previewCipher } });
    assert.equal(result.status, 200);
    await settle();
    const payload = sent[0].payload;
    assert.equal(payload.aps.alert.body, 'New message');
    assert.ok(Buffer.byteLength(JSON.stringify(payload)) <= 4096);
    if (previewCipher === b64(1200)) {
      assert.deepEqual(payload.e, { c: dm.id, v: 1, m: previewCipher, k: lockedFor(ben.id) });
    } else assert.equal(payload.e, undefined);
  }

  // Unencrypted words are in the push as they are.
  sent.length = 0;
  await say(ana, dm.channelId, 'plain');
  await settle();
  assert.equal(sent[0].payload.aps.alert.body, 'plain');
  assert.equal(sent[0].payload.e, undefined);
});

test('a picture, video or GIF without words says what was sent', async () => {
  const [ana, ben] = [await person('mediaana'), await person('mediaben')];
  await befriend(ana, ben);
  await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(9) } });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const upload = async bytes => (await (await fetch(`${base}/api/channels/${dm.channelId}/pictures?width=64&height=64`, {
    method: 'POST', headers: { 'content-type': 'application/octet-stream', authorization: 'Bearer ' + ana.token }, body: bytes,
  })).json()).picture;
  const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 7)]);
  const gif = Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.alloc(64, 7)]);
  const bodyOf = async body => {
    sent.length = 0;
    assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body })).status, 200);
    await settle();
    return sent[0].payload.aps.alert.body;
  };
  assert.equal(await bodyOf({ pictureId: (await upload(png)).id }), '📷 Sent an image');
  assert.equal(await bodyOf({ pictureId: (await upload(gif)).id }), '📷 Sent a GIF');
  assert.equal(await bodyOf({ pictureId: (await upload(png)).id, morePictureIds: [(await upload(png)).id] }), '📷 Sent 2 images');
  assert.equal(await bodyOf({ text: 'https://media2.giphy.com/media/abc123/giphy.gif' }), '📷 Sent a GIF');
  // With words, the words show.
  assert.equal(await bodyOf({ text: 'look', pictureId: (await upload(png)).id }), 'look');
});

test('reading a chat on another device takes its pushes off the iPhone', async () => {
  const [ana, ben] = [await person('readana'), await person('readben')];
  await befriend(ana, ben);
  // Ben's iPhone, his iPad (another sign-in) and his PC (a third, without a push token).
  const signIn = async () => (await api('POST', '/api/login', { body: { login: 'readben@example.com', password: 'password123' } })).body.token;
  const [pad, pc] = [{ ...ben, token: await signIn() }, { ...ben, token: await signIn() }];
  await api('POST', '/api/me/push', { token: ben.token, body: { token: tokenFor(5) } });
  await api('POST', '/api/me/push', { token: pad.token, body: { token: tokenFor(6) } });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const reads = () => sent.filter(s => s.payload.read);
  const read = who => api('POST', `/api/channels/${dm.channelId}/read`, { token: who.token, body: {} });

  // Nothing was pushed yet: reading tells the phones nothing.
  sent.length = 0;
  await read(pc);
  await settle();
  assert.equal(sent.length, 0);

  // A DM is pushed to both; read on the PC, both are told, with a push iOS doesn't show.
  await say(ana, dm.channelId, 'one');
  await settle();
  assert.equal(sent.length, 2);
  sent.length = 0;
  await read(pc);
  await settle();
  assert.deepEqual(sent.map(s => s.token).sort(), [tokenFor(5), tokenFor(6)]);
  assert.deepEqual(sent[0].payload, { aps: { 'content-available': 1 }, read: [`dm:${dm.id}`] });
  assert.deepEqual(sent[0].headers, { 'apns-push-type': 'background', 'apns-priority': '5' });
  // Only once: reading again sends nothing more.
  sent.length = 0;
  await read(pc);
  await settle();
  assert.equal(sent.length, 0);

  // Read on the iPhone: only the iPad is told (the iPhone takes its own away).
  await say(ana, dm.channelId, 'two');
  await settle();
  sent.length = 0;
  await read(ben);
  await settle();
  assert.deepEqual(sent.map(s => [s.token, s.payload.read]), [[tokenFor(6), [`dm:${dm.id}`]]]);

  // Answering from the PC is reading it too.
  await say(ana, dm.channelId, 'three');
  await settle();
  sent.length = 0;
  await say(pc, dm.channelId, 'answer');
  await settle();
  assert.deepEqual(reads().map(s => s.token).sort(), [tokenFor(5), tokenFor(6)]);

  // A server: its pushes go once no mention of you is left unread, not when another channel is read.
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Readers' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const general = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const other = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'other' } })).body.channel.id;
  await say(ana, general, 'hi @readben');
  await say(ana, other, 'not for anyone');
  await settle();
  sent.length = 0;
  await api('POST', `/api/channels/${other}/read`, { token: pc.token, body: {} });
  await settle();
  assert.equal(sent.length, 0);
  await api('POST', `/api/channels/${general}/read`, { token: pc.token, body: {} });
  await settle();
  assert.deepEqual(sent.map(s => s.payload.read), [[`group:${group.id}`], [`group:${group.id}`]]);

  // "Mark all read" on the PC: everything pushed and unread goes in one push per device.
  await say(ana, dm.channelId, 'four');
  await say(ana, general, 'again @readben');
  await settle();
  sent.length = 0;
  await api('POST', '/api/read-all', { token: pc.token, body: {} });
  await settle();
  assert.equal(sent.length, 2);
  assert.deepEqual([...sent[0].payload.read].sort(), [`dm:${dm.id}`, `group:${group.id}`]);

  // A phone signed out gets none.
  await say(ana, dm.channelId, 'five');
  await settle();
  await api('POST', '/api/logout', { token: pad.token });
  sent.length = 0;
  await read(pc);
  await settle();
  assert.deepEqual(sent.map(s => s.token), [tokenFor(5)]);
});

test('one mention reaches both devices, excludes similar handles and current nonmembers', async () => {
  const [owner, target, similar, outsider] = [
    await person('pushowner'), await person('push_one'), await person('push_one.more'), await person('pushout'),
  ];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Push' } })).body.group;
  for (const p of [target, similar]) await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
  for (const [user, n] of [[target, 41], [target, 42], [similar, 43], [outsider, 44]]) {
    await api('POST', '/api/me/push', { token: user.token, body: { token: tokenFor(n) } });
  }
  sent.length = 0;
  await say(owner, group.channels[0].id, '@PUSH_one. @push_one @pushout');
  await settle();
  assert.deepEqual(sent.map(s => s.token).sort(), [tokenFor(41), tokenFor(42)]);
});

test('replying to someone who left the server doesn\u2019t send them the reply', async () => {
  const [owner, gone] = [await person('pushstay'), await person('pushgone')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Push' } })).body.group;
  await api('POST', '/api/groups/join', { token: gone.token, body: { code: group.inviteCode } });
  await api('POST', '/api/me/push', { token: gone.token, body: { token: tokenFor(45) } });
  const channelId = group.channels[0].id;
  const old = (await say(gone, channelId, 'bye soon')).body.message;
  sent.length = 0;
  await say(owner, channelId, 'still here?', { replyTo: old.id });
  await settle();
  assert.deepEqual(sent.map(s => s.token), [tokenFor(45)]);
  assert.equal((await api('POST', `/api/groups/${group.id}/leave`, { token: gone.token })).status, 200);
  sent.length = 0;
  await say(owner, channelId, 'only for members', { replyTo: old.id });
  await settle();
  assert.equal(sent.length, 0);
});

test('someone whose name ends in a dot is told of a mention, and so is who the name before it is', async () => {
  const [owner, dotted, plain] = [await person('pushdots'), await person('dotty.'), await person('dotty')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Push' } })).body.group;
  for (const [p, n] of [[dotted, 46], [plain, 47]]) {
    await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
    await api('POST', '/api/me/push', { token: p.token, body: { token: tokenFor(n) } });
  }
  const told = async words => {
    sent.length = 0;
    await say(owner, group.channels[0].id, words);
    await settle();
    return sent.map(s => s.token).sort();
  };
  assert.deepEqual(await told('hi @dotty. and all'), [tokenFor(46), tokenFor(47)].sort());
  assert.deepEqual(await told('hi @dotty and all'), [tokenFor(47)]);
});

test('expired sign-ins stop receiving notifications before the next login cleanup', async () => {
  const [a, b] = [await person('notifyfrom'), await person('notifyexpired')];
  await befriend(a, b);
  await api('POST', '/api/me/push', { token: b.token, body: { token: tokenFor(73) } });
  const dm = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.id] } })).body.dm;
  db.prepare('UPDATE sessions SET used_at = 0 WHERE user_id = ?').run(b.id);
  sent.length = 0;
  assert.equal((await say(a, dm.channelId, 'After expiry')).status, 200);
  await settle();
  assert.equal(sent.length, 0);
});

test('offline logout revokes only the old session and stops its pushes, even on retry', async () => {
  const { createHash } = await import('node:crypto');
  const a = await person('pendingalice'), b = await person('pendingbob');
  await befriend(a, b);
  const dm = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.id] } })).body.dm;
  const device = tokenFor(7);
  await api('POST', '/api/me/push', { token: b.token, body: { token: device } });
  const digest = createHash('sha256').update(b.token).digest('hex');
  assert.equal((await api('GET', '/api/me', { token: digest })).status, 401);
  for (let i = 0; i < 2; i++) {
    assert.equal((await api('POST', '/api/logout-pending', { body: { digest } })).status, 204);
  }
  assert.equal((await api('GET', '/api/me', { token: b.token })).status, 401);
  assert.equal((await api('GET', '/api/me', { token: a.token })).status, 200);
  sent.length = 0;
  await say(a, dm.channelId, 'after logout');
  await settle();
  assert.equal(sent.some(d => d.token === device), false);
});

test('Android background delivery follows session, mute, read and opt-out without transmitting message text', async t => {
  const deliveries = [];
  const local = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    fcm: async (token, data) => { deliveries.push({ token, data }); return 'sent'; } }).listen(0, '127.0.0.1');
  await new Promise(resolve => local.once('listening', resolve));
  const previous = base;
  base = 'http://127.0.0.1:' + local.address().port;
  t.after(() => { base = previous; local.closeAllConnections(); local.close(); });
  const a = await person('androidalice'), b = await person('androidbob');
  await befriend(a, b);
  const dm = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.id] } })).body.dm;
  const token = b.token, body = { token: 'android:fake_token_123456', binding: 'b'.repeat(64) };
  const register = () => api('POST', '/api/me/push/android', { token, body });
  assert.equal((await register()).body.on, true);
  await say(a, dm.channelId, 'private');
  assert.deepEqual(deliveries.pop(), { token: body.token, data: { binding: body.binding, kind: 'dm', sound: 'true', target: 'dm:' + dm.id } });
  const login = await api('POST', '/api/login', { body: { login: 'androidbob@example.com', password: 'password123' } });
  await api('POST', '/api/channels/' + dm.channelId + '/read', { token: login.body.token, body: {} });
  assert.deepEqual(JSON.parse(deliveries.pop().data.read), ['dm:' + dm.id]);
  await api('POST', '/api/dms/' + dm.id + '/call/joined', { token: a.token });
  await api('POST', '/api/dms/' + dm.id + '/call/decline', { token });
  assert.equal(deliveries.pop().data.call, '1');
  const group = (await api('POST', '/api/groups', { token: a.token, body: { name: 'Android' } })).body.group;
  await api('POST', '/api/groups/join', { token, body: { code: group.inviteCode } });
  const channelId = group.channels[0].id;
  const message = (await say(a, channelId, 'hi @androidbob')).body.message;
  assert.deepEqual(deliveries.pop().data, { target: 'group:' + group.id, kind: 'mention',
    channelId, messageId: message.id, sound: 'true', binding: body.binding });
  const mute = muted => api('PUT', '/api/me/settings', { token, body: { settings: { notifications: { muted } } } });
  await mute([dm.id]);
  await say(a, dm.channelId, 'muted');
  await mute([]);
  await api('DELETE', '/api/me/push/android', { token, body });
  await say(a, dm.channelId, 'off');
  await register();
  await api('POST', '/api/logout', { token });
  await say(a, dm.channelId, 'logged out');
  assert.deepEqual(deliveries, []);
});

test('previews keep whole graphemes and only add an ellipsis when cut',async()=>{
  const {notificationPreview}=await import('../notification-preview.mjs');
  const limit='👩🏽‍💻'.repeat(120);
  assert.equal(notificationPreview(limit),limit);
  assert.equal(notificationPreview(limit+'!'),limit+'…');
});
