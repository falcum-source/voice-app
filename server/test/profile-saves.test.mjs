// Saved profile looks: a profile picture and banner kept aside to switch back to.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, lookCycleTickMs: 20 }).listen(0);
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

test('saved looks keep a profile picture and banner to switch back to', async () => {
  const [ana, ben] = [await person('sana'), await person('sben')];
  assert.equal((await api('POST', '/api/me/profile-saves', { token: ana.token })).status, 400); // nothing to save yet
  const gif = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(32)]);
  await api('PUT', '/api/me/avatar', { token: ana.token, raw: png });
  await api('PUT', '/api/me/banner', { token: ana.token, raw: gif });
  const first = (await api('POST', '/api/me/profile-saves', { token: ana.token })).body.save;
  assert.deepEqual({ avatar: first.avatar, banner: first.banner }, { avatar: true, banner: true });
  const kept = await fetch(`${base}/api/me/profile-saves/${first.id}/banner`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(kept.headers.get('content-type'), 'image/gif');
  assert.deepEqual(Buffer.from(await kept.arrayBuffer()), gif);
  // Someone else can't see or use it.
  assert.equal((await fetch(`${base}/api/me/profile-saves/${first.id}/avatar`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);
  assert.equal((await api('POST', `/api/me/profile-saves/${first.id}/use`, { token: ben.token })).status, 404);

  // A new look without a banner, saved too; then back to the first.
  await api('DELETE', '/api/me/banner', { token: ana.token });
  await api('PUT', '/api/me/avatar', { token: ana.token, raw: gif });
  const second = (await api('POST', '/api/me/profile-saves', { token: ana.token })).body.save;
  assert.equal(second.banner, false);
  const list = (await api('GET', '/api/me/profile-saves', { token: ana.token })).body;
  assert.deepEqual(list.saves.map(s => s.id).sort(), [first.id, second.id].sort());
  const used = await api('POST', `/api/me/profile-saves/${first.id}/use`, { token: ana.token });
  assert.ok(used.body.profile.banner);
  const avatar = await fetch(`${base}/api/avatars/${encodeURIComponent(ana.username)}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal(avatar.headers.get('content-type'), 'image/png');
  // The second one takes the banner off again.
  assert.equal((await api('POST', `/api/me/profile-saves/${second.id}/use`, { token: ana.token })).body.profile.banner, undefined);

  await api('DELETE', `/api/me/profile-saves/${first.id}`, { token: ana.token });
  assert.deepEqual((await api('GET', '/api/me/profile-saves', { token: ana.token })).body.saves.map(s => s.id), [second.id]);
});

test('saved looks keep the card style, and can switch by themselves', async () => {
  const ana = await person('cana');
  // A card style alone is enough to save.
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'sunset' } });
  const sunset = (await api('POST', '/api/me/profile-saves', { token: ana.token })).body.save;
  assert.equal(sunset.cardStyle, 'sunset');
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: null } });
  await api('PUT', '/api/me/avatar', { token: ana.token, raw: png });
  const plain = (await api('POST', '/api/me/profile-saves', { token: ana.token })).body.save;
  assert.equal(plain.cardStyle, 'plain');
  assert.equal((await api('POST', `/api/me/profile-saves/${sunset.id}/use`, { token: ana.token })).body.profile.cardStyle, 'sunset');
  assert.equal((await api('POST', `/api/me/profile-saves/${plain.id}/use`, { token: ana.token })).body.profile.cardStyle, undefined);
  // A look saved before card styles were kept leaves the card style alone.
  db.prepare('UPDATE profile_saves SET card_style = NULL WHERE id = ?').run(sunset.id);
  await api('PUT', '/api/me/card-style', { token: ana.token, body: { style: 'ocean' } });
  assert.equal((await api('POST', `/api/me/profile-saves/${sunset.id}/use`, { token: ana.token })).body.profile.cardStyle, 'ocean');
  db.prepare("UPDATE profile_saves SET card_style = 'sunset' WHERE id = ?").run(sunset.id);

  // Switching by itself.
  assert.equal((await api('PUT', '/api/me/profile-saves/cycle', { token: ana.token, body: { every: 5 } })).status, 400);
  const on = (await api('PUT', '/api/me/profile-saves/cycle', { token: ana.token, body: { every: 60 } })).body.cycle;
  assert.equal(on.every, 60);
  assert.equal((await api('GET', '/api/me/profile-saves', { token: ana.token })).body.cycle.every, 60);
  // Last used: the sunset one, so the plain one is next, then the sunset one again.
  const due = () => db.prepare('UPDATE users SET look_cycle_next = 0 WHERE id = ?').run(ana.id);
  const styleNow = async () => (await api('GET', '/api/me', { token: ana.token })).body.profile.cardStyle;
  due();
  for (let i = 0; i < 100 && await styleNow() !== undefined; i++) await new Promise(r => setTimeout(r, 20));
  assert.equal(await styleNow(), undefined);
  due();
  for (let i = 0; i < 100 && await styleNow() !== 'sunset'; i++) await new Promise(r => setTimeout(r, 20));
  assert.equal(await styleNow(), 'sunset');
  assert.ok(db.prepare('SELECT look_cycle_next AS n FROM users WHERE id = ?').get(ana.id).n > Date.now() + 50 * 60e3);
  // Off again.
  assert.equal((await api('PUT', '/api/me/profile-saves/cycle', { token: ana.token, body: { every: null } })).body.cycle, null);
});

test('switching looks leaves a picture they share alone, and gives each other one the same version every time', async () => {
  const [ana, ben] = [await person('lana'), await person('lben')];
  const later = () => new Promise(resolve => setTimeout(resolve, 3)); // the next version has another time
  const banners = [Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(64, 1)]), Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(64, 2)])];
  const look = async path => {
    const answer = await fetch(base + path, { headers: { authorization: 'Bearer ' + ben.token } });
    return { version: answer.headers.get('etag'), bytes: Buffer.from(await answer.arrayBuffer()) };
  };
  const avatar = () => look(`/api/avatars/${encodeURIComponent(ana.username)}`);
  const banner = () => look(`/api/banners/${ana.id}`);

  await api('PUT', '/api/me/avatar', { token: ana.token, raw: png });
  const picture = await avatar();
  const saves = [];
  let uploaded;
  for (const raw of banners) {
    await later();
    await api('PUT', '/api/me/banner', { token: ana.token, raw });
    uploaded = (await banner()).version;
    await later();
    saves.push((await api('POST', '/api/me/profile-saves', { token: ana.token })).body.save.id);
  }
  const use = id => api('POST', `/api/me/profile-saves/${id}/use`, { token: ana.token });
  const versions = [];
  for (let i = 0; i < 6; i++) {
    await later();
    const used = await use(saves[i % 2]);
    assert.equal(used.status, 200);
    assert.deepEqual(await avatar(), picture); // the picture both have: nobody loads it again
    const { version, bytes } = await banner();
    assert.deepEqual(bytes, banners[i % 2]);
    assert.equal(`"${used.body.profile.banner}"`, version);
    versions.push(version);
  }
  assert.notEqual(versions[0], versions[1]);
  assert.deepEqual(versions, [versions[0], versions[1], versions[0], versions[1], versions[0], versions[1]]);
  // Using the one that's up already changes nothing.
  await use(saves[1]);
  assert.equal((await banner()).version, versions[1]);
  // The apps ask for the version they heard of and keep what they get as that one for good. A look that went up in between
  // isn't it: they'd show that one's banner from then on, each time the first look is back.
  const asked = version => fetch(`${base}/api/banners/${ana.id}?v=${version.slice(1, -1)}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal((await asked(versions[0])).status, 404);
  for (const version of [versions[1], uploaded]) { // (one that never comes back gets what's up now, as always)
    const answer = await asked(version);
    assert.equal(answer.status, 200);
    assert.deepEqual(Buffer.from(await answer.arrayBuffer()), banners[1]);
  }

  // A new picture is a new version, also one of the same size, and a look brings its own back.
  await later();
  const other = Buffer.from(png);
  other[other.length - 1] ^= 1;
  await api('PUT', '/api/me/avatar', { token: ana.token, raw: other });
  const replaced = await avatar();
  assert.notEqual(replaced.version, picture.version);
  assert.deepEqual(replaced.bytes, other);
  await later();
  await use(saves[0]);
  assert.deepEqual((await avatar()).bytes, png);
  assert.notEqual((await avatar()).version, replaced.version);
  // Another picture that happens to have that look's time still gets a version of its own.
  db.prepare('UPDATE banners SET image = ? WHERE user_id = ?').run(banners[1], ana.id);
  await use(saves[0]);
  assert.deepEqual((await banner()).bytes, banners[0]);
  assert.notEqual((await banner()).version, versions[0]);

  // One an admin blocked still can't come back this way.
  db.prepare('INSERT INTO blocked_pictures (hash, blocked_at, blocked_by) VALUES (?, 0, NULL)')
    .run(createHash('sha256').update(banners[1]).digest('hex'));
  assert.equal((await use(saves[1])).status, 400);
  assert.deepEqual((await banner()).bytes, banners[0]);
});
