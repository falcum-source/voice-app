// Bio, banner and settings that follow you; forwarded messages; pings waking the person pinged.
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

async function api(method, path, { token, body, raw } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': raw ? 'application/octet-stream' : 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }), ...(raw && { body: raw }),
  });
  const text = await response.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: response.status, body: json };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');

test('bio, banner colour and banner picture show on the card', async () => {
  const [ana, ben] = [await person('pana'), await person('pben')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  assert.equal((await api('PUT', '/api/me/profile', { token: ana.token, body: { bio: 'x'.repeat(191) } })).status, 400);
  const saved = await api('PUT', '/api/me/profile', { token: ana.token, body: { bio: '  Hi there  ', bannerColor: 0xFF336699 } });
  assert.deepEqual(saved.body.profile, { bio: 'Hi there', bannerColor: 0xFF336699 });
  const withBanner = await api('PUT', '/api/me/banner', { token: ana.token, raw: png });
  assert.equal(withBanner.status, 200);
  assert.ok(withBanner.body.profile.banner);
  const card = (await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user;
  assert.equal(card.bio, 'Hi there');
  assert.equal(card.bannerColor, 0xFF336699);
  assert.equal(card.banner, withBanner.body.profile.banner);
  assert.equal((await fetch(`${base}/api/banners/${ana.id}`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 200);
  await api('DELETE', '/api/me/banner', { token: ana.token });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.banner, undefined);
  assert.equal((await api('GET', '/api/me', { token: ana.token })).body.profile.bio, 'Hi there');

  // A moving banner goes up as it is, even when it's bigger than a profile picture can be.
  const gif = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(6 * 1024 * 1024)]);
  const moving = await api('PUT', '/api/me/banner', { token: ana.token, raw: gif });
  assert.equal(moving.status, 200);
  const fetched = await fetch(`${base}/api/banners/${ana.id}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal(fetched.headers.get('content-type'), 'image/gif');
  assert.equal((await api('PUT', '/api/me/banner', { token: ana.token, raw: Buffer.concat([gif, gif]) })).status, 413);
});

test('a profile card style shows on the card', async () => {
  const [ana, ben] = [await person('cana'), await person('cben')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  assert.equal((await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'Not One!' } })).status, 400);
  const styled = await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'neon' } });
  assert.equal(styled.body.profile.cardStyle, 'neon');
  // Saving the bio and colour leaves it be.
  await api('PUT', '/api/me/profile', { token: ana.token, body: { bio: 'Hi' } });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.cardStyle, 'neon');
  const setEffect = keepBannerEffect => api('PUT', '/api/me/card-style', {
    token: ana.token, body: { style: 'neon', keepBannerEffect },
  });
  assert.equal(styled.body.profile.keepBannerEffect, undefined);
  assert.equal((await setEffect('false')).status, 400);
  assert.equal((await setEffect(true)).body.profile.keepBannerEffect, true);
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'neon' } });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.keepBannerEffect, true);
  assert.equal((await setEffect(false)).body.profile.keepBannerEffect, undefined);
  // Your own gradient is kept by name, like any other style.
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'custom-ff5f6d-ffc371' } });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.cardStyle, 'custom-ff5f6d-ffc371');
  // So is one put together in the Customise menu: colours, frame and effect.
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'mix_ff5f6d-ffc371_candy-cane_lightning' } });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.cardStyle, 'mix_ff5f6d-ffc371_candy-cane_lightning');
  // The purple flame combination with a custom gradient exceeds the old 48-character limit.
  const style = 'mix_123456-abcdef_darkedge-purple_darkflamepurple';
  assert.equal((await api('PUT', '/api/me/card-style', { token: ana.token, body: { style } })).status, 200);
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.cardStyle, style);
  assert.equal((await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'a'.repeat(65) } })).status, 400);
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: null } });
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.cardStyle, undefined);
});

test('settings follow the account', async () => {
  const ana = await person('sana');
  assert.deepEqual((await api('GET', '/api/me', { token: ana.token })).body.settings, {});
  assert.equal((await api('PUT', '/api/me/settings', { token: ana.token, body: { settings: [] } })).status, 400);
  const shared = { pinnedDms: ['dm'] };
  const save = (settings, changed) => api('PUT', '/api/me/settings', { token: ana.token, body: { settings, changed } });
  assert.deepEqual((await save({ ...shared, appearance: { accent: 123 } })).body.settings, shared);
  assert.deepEqual((await save({ appearance: { accent: 456 } }, ['appearance'])).body.settings, shared);
  assert.deepEqual((await api('GET', '/api/me', { token: ana.token })).body.settings, shared);
});

test('saving settings wakes the account\'s other open apps', async () => {
  const [ana, ben] = [await person('wana'), await person('wben')];
  const first = (await api('GET', '/api/calls', { token: ana.token })).body;
  const benFirst = (await api('GET', '/api/calls', { token: ben.token })).body;
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: ana.token });
  await api('PUT', '/api/me/settings', { token: ana.token, body: { settings: { serverFolders: ['b', 'a'] } } });
  const woken = (await waiting).body;
  assert.notEqual(woken.settings, first.settings);
  assert.notEqual(woken.mark, first.mark);
  // Nobody else's, and not when nothing changed.
  assert.equal((await api('GET', '/api/calls', { token: ben.token })).body.settings, benFirst.settings);
  await api('PUT', '/api/me/settings', { token: ana.token, body: { settings: { serverFolders: ['b', 'a'] } } });
  assert.equal((await api('GET', '/api/calls', { token: ana.token })).body.settings, woken.settings);
});

test('forwarded messages say so, and pings wake whoever is pinged', async () => {
  const [ana, ben, cy] = [await person('fana'), await person('fben'), await person('fcy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Fwd' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const sent = await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'look', forwarded: true } });
  assert.equal(sent.body.message.forwarded, true);
  const plain = await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'mine' } });
  assert.equal(plain.body.message.forwarded, undefined);
  const before = { ben: (await api('GET', '/api/calls', { token: ben.token })).body, cy: (await api('GET', '/api/calls', { token: cy.token })).body };
  await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'hey @FBen.' } });
  const after = { ben: (await api('GET', '/api/calls', { token: ben.token })).body, cy: (await api('GET', '/api/calls', { token: cy.token })).body };
  assert.notEqual(after.ben.pings, before.ben.pings);
  assert.equal(after.cy.pings, before.cy.pings);
  assert.notEqual(after.ben.mark, before.ben.mark);
});
