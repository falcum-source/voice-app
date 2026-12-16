// A server's banner: put up by whoever may change its settings, seen by its members, on invites (in the app and on
// the card a shared invite link shows in other apps).
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { canDrawCards } from '../invite-card.mjs';

const webDir = mkdtempSync(join(tmpdir(), 'destinova-web-'));
writeFileSync(join(webDir, 'index.html'), `<html><head>
  <meta property="og:title" content="Destinova">
  <meta property="og:description" content="Voice chat">
  <meta property="og:image" content="https://destinovacall.com/icons/Icon-512.png">
  <meta property="og:image:width" content="512">
  <meta property="og:image:height" content="512">
  <meta name="twitter:card" content="summary">
</head></html>`);
const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), webDir, attemptsPerMinute: 1000 }).listen(0);
await new Promise(resolve => server.once('listening', resolve));
const base = `http://127.0.0.1:${server.address().port}`;
after(() => { server.closeAllConnections(); server.close(); rmSync(webDir, { recursive: true, force: true }); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const signup = name => api('POST', '/api/signup', { body: { email: name + '@example.com', username: name, password: 'password123' } })
  .then(r => r.body);
const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
const putBanner = (groupId, token, body = png) => fetch(`${base}/api/groups/${groupId}/banner`,
  { method: 'PUT', body, headers: { 'content-type': 'image/png', authorization: 'Bearer ' + token } });

test('an invite title displays dollar signs literally and escapes HTML in server names', async () => {
  const owner = await signup('dollarowner');
  const name = '$1 & $& "Friends"';
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name } })).body;
  const page = await (await fetch(`${base}/invite/${group.inviteCode}`)).text();
  assert.ok(page.includes('og:title" content="You’re invited to $1 &amp; $&amp; &quot;Friends&quot;"'));
  assert.equal(page.match(/og:title/g).length, 1);
});

test('servers can have a banner, shown on invites too', async () => {
  const owner = await signup('bannerowner');
  const member = await signup('bannermember');
  const outsider = await signup('banneroutsider');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Banners' } })).body;
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });

  // No banner at first: the invite card shows the site's own picture.
  assert.equal((await api('GET', `/api/invites/${group.inviteCode}`, { token: outsider.token })).body.invite.banner, undefined);
  let page = await (await fetch(`${base}/invite/${group.inviteCode}`)).text();
  if (!canDrawCards()) { // with sharp, the card is drawn without a banner (see below)
    assert.match(page, /Icon-512\.png/);
    assert.match(page, /twitter:card" content="summary"/);
  }

  assert.equal((await putBanner(group.id, member.token)).status, 403, 'needs Manage server');
  assert.equal((await putBanner(group.id, owner.token, Buffer.from('nope'))).status, 400, 'only pictures');
  const res = await putBanner(group.id, owner.token);
  assert.equal(res.status, 200);
  const version = (await res.json()).group.banner;
  assert.ok(version);

  // Members see it.
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: member.token })).body.group.banner, version);
  const got = await fetch(`${base}/api/groups/${group.id}/banner`, { headers: { authorization: 'Bearer ' + member.token } });
  assert.deepEqual(Buffer.from(await got.arrayBuffer()), png);

  // Someone with the invite sees it before joining, in the app and on the shared link's card (without signing in).
  assert.equal((await api('GET', `/api/invites/${group.inviteCode}`, { token: outsider.token })).body.invite.banner, version);
  page = await (await fetch(`${base}/invite/${group.inviteCode}`)).text();
  // The app's invite card as a picture where the server can draw it (sharp), else the banner alone.
  if (canDrawCards()) assert.match(page, new RegExp(`og:image" content="https://[^"]+/invite/${group.inviteCode}/card\\?v=[\\w-]+"`));
  else assert.match(page, new RegExp(`og:image" content="https://[^"]+/invite/${group.inviteCode}/banner\\?v=${version}"`));
  assert.doesNotMatch(page, /og:image:width/);
  assert.match(page, /twitter:card" content="summary_large_image"/);
  const open = await fetch(`${base}/invite/${group.inviteCode}/banner`);
  assert.equal(open.status, 200);
  assert.equal(open.headers.get('content-type'), 'image/png');
  assert.equal((await fetch(`${base}/invite/NOTACODE/banner`)).status, 404);

  // A new invite code: the old one no longer shows it.
  const oldCode = group.inviteCode;
  await api('POST', `/api/groups/${group.id}/invite`, { token: owner.token });
  assert.equal((await fetch(`${base}/invite/${oldCode}/banner`)).status, 404);

  // Removed.
  assert.equal((await api('DELETE', `/api/groups/${group.id}/banner`, { token: member.token })).status, 403);
  const g = (await api('DELETE', `/api/groups/${group.id}/banner`, { token: owner.token })).body.group;
  assert.equal(g.banner, undefined);
  assert.equal((await fetch(`${base}/api/groups/${group.id}/banner`, { headers: { authorization: 'Bearer ' + member.token } })).status, 404);
});

test('a shared invite link shows the app’s invite card as its picture', { skip: !canDrawCards() && 'sharp isn’t installed' }, async () => {
  const owner = await signup('cardowner');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Card server' } })).body;
  const page = await (await fetch(`${base}/invite/${group.inviteCode}`)).text();
  const url = /og:image" content="https:\/\/[^/]+([^"]+)"/.exec(page)[1].replaceAll('&amp;', '&');
  assert.match(url, /\/card\?v=/);
  assert.match(page, /og:title" content="You’re invited to Card server"/);
  assert.match(page, /twitter:card" content="summary_large_image"/);
  const card = await fetch(base + url);
  assert.equal(card.status, 200);
  assert.equal(card.headers.get('content-type'), 'image/png');
  const bytes = Buffer.from(await card.arrayBuffer());
  assert.equal(bytes.readUInt32BE(16), 1200, '400 wide, drawn three times as big');
  assert.equal((await fetch(`${base}/invite/NOTACODE/card`)).status, 404);
});

test('a moving banner makes a moving card', { skip: !canDrawCards() && 'sharp isn’t installed' }, async () => {
  const sharp = (await import('sharp')).default;
  const frame = background => sharp({ create: { width: 60, height: 20, channels: 3, background } }).png().toBuffer();
  const gif = await sharp([await frame('#ff0000'), await frame('#0000ff')], { join: { animated: true } }).gif({ delay: 200 }).toBuffer();
  const owner = await signup('gifcardowner');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Moving' } })).body;
  assert.equal((await putBanner(group.id, owner.token, gif)).status, 200);
  const page = await (await fetch(`${base}/invite/${group.inviteCode}`)).text();
  const url = /og:image" content="https:\/\/[^/]+([^"]+)"/.exec(page)[1].replaceAll('&amp;', '&');
  const card = await fetch(base + url);
  assert.equal(card.headers.get('content-type'), 'image/gif');
  const meta = await sharp(Buffer.from(await card.arrayBuffer())).metadata();
  assert.equal(meta.pages, 2);
  assert.equal(meta.width, 600);
});
