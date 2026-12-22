import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

import { mkdtempSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { storyStore } from '../stories.mjs';

const root = mkdtempSync(join(tmpdir(), 'story-test-'));
const mediaDir = join(root, 'media');
let db, server, base;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, mediaDir, adminEmails: ['boss@example.com'], mail: { ready: false, trustTestOwners: true }, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); db.close(); rmSync(root, { recursive: true, force: true }); });

async function api(method, path, { token, body, at = base } = {}) {
  const response = await fetch(at + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username, at = base) {
  const { body } = await api('POST', '/api/signup', { at, body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}

test('stories are friends-only, viewed independently, replayable until expiry', async () => {
  const a = await person('alex'), b = await person('beth'), c = await person('cara');
  await befriend(a, b);
  const feed = async user => (await api('GET', '/api/dms', user)).body.stories;
  const photo = Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64');
  const post = () => fetch(base + '/api/stories', {
    method: 'POST', headers: { authorization: 'Bearer ' + a.token, 'content-type': 'image/gif' }, body: photo,
  });
  const { id } = await (await post()).json();
  await post();
  const path = '/api/stories/' + id;
  const read = user => fetch(base + path, { headers: { authorization: 'Bearer ' + user.token } });
  assert.equal((await feed(a)).length, 2);
  assert.deepEqual(await feed(c), []);
  assert.equal((await read(c)).status, 404);
  assert.equal((await api('POST', path + '/view', c)).status, 404);
  const viewers = user => api('GET', path + '/viewers', user);
  assert.equal((await viewers(c)).status, 404);
  assert.equal((await api('POST', path + '/view', a)).status, 200);
  assert.deepEqual((await viewers(a)).body.viewers, []);
  await befriend(a, c);
  assert.deepEqual((await feed(b)).map(s => s.seen), [0, 0]);
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(Buffer.from(await (await read(b)).arrayBuffer()), photo);
    assert.equal((await api('POST', path + '/view', b)).status, 200);
  }
  assert.deepEqual((await feed(b)).filter(s => s.seen).map(s => s.id), [id]);
  assert.deepEqual((await feed(c)).map(s => s.seen), [0, 0]);
  assert.equal((await viewers(b)).status, 404);
  assert.deepEqual((await viewers(a)).body.viewers, [b.username]);
  assert.equal((await api('POST', path + '/view', c)).status, 200);
  assert.deepEqual((await viewers(a)).body.viewers, [b.username, c.username]);
  const other = (await feed(a)).find(s => s.id !== id);
  assert.deepEqual((await api('GET', '/api/stories/' + other.id + '/viewers', a)).body.viewers, []);
  await api('DELETE', '/api/friends/' + a.id, c);
  assert.equal((await read(c)).status, 404);
  const expires = (await feed(b)).find(s => s.id === id).expires;
  assert.ok(Math.abs(expires - Date.now() - 86400000) < 10000);
  db.prepare('UPDATE stories SET expires = ? WHERE id = ?').run(Date.now(), id);
  assert.equal((await feed(b)).length, 1);
  assert.equal((await read(b)).status, 404);
  assert.equal((await read(a)).status, 404);
  assert.equal((await viewers(a)).status, 404);
  const store = storyStore(db, mediaDir + '-stories');
  assert.ok(existsSync(store.path(id)));
  store.sweep();
  assert.ok(!existsSync(store.path(id)));
  assert.equal(db.prepare('SELECT count(*) AS n FROM story_views').get().n, 0);
  assert.equal(db.prepare('SELECT count(*) AS n FROM stories').get().n, 1);
  assert.ok(existsSync(store.path((await feed(b))[0].id)));
});

test('story uploads accept exactly 10 MB and reject one byte more', async () => {
  const author = await person('storysize');
  const limit = 10 * 1024 * 1024;
  const photo = Buffer.alloc(limit + 1);
  Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64').copy(photo);
  const post = body => fetch(base + '/api/stories', {
    method: 'POST', headers: { authorization: 'Bearer ' + author.token, 'content-type': 'image/gif' }, body,
  });
  const accepted = await post(photo.subarray(0, limit));
  assert.equal(accepted.status, 200);
  assert.ok((await accepted.json()).id);
  const rejected = await post(photo);
  assert.equal(rejected.status, 413);
  assert.equal((await rejected.json()).error, 'Stories can be up to 10 MB.');
  assert.equal(db.prepare('SELECT count(*) AS n FROM stories WHERE author = ?').get(author.id).n, 1);
});

test('only friends see validated story layers and expiration removes the sidecar', async () => {
  const a = await person('linkauthor'), b = await person('linkfriend'), c = await person('stranger');
  await befriend(a,b);
  const layer = {kind:'link',text:'https://example.org/a',x:.4,y:.3,scale:1.2,angle:-.5,style:0,color:0};
  const encode = layers => Buffer.from(JSON.stringify(layers)).toString('base64url');
  const post = layers => fetch(base+'/api/stories',{method:'POST',headers:{authorization:'Bearer '+a.token,
    'content-type':'image/gif','x-story-layers':encode(layers)},body:Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==','base64')});
  for (const bad of [{text:'javascript:alert(1)'},{text:'https://user@host/'},{scale:8},{kind:'other'},{x:-1}])
    assert.equal((await post([{...layer,...bad}])).status,400);
  const {id} = await (await post([layer])).json();
  const read = u => fetch(base+'/api/stories/'+id,{headers:{authorization:'Bearer '+u.token}});
  assert.equal((await read(c)).headers.get('x-story-layers'),null);
  assert.equal((await read(b)).headers.get('x-story-layers'),encode([layer]));
  db.prepare('UPDATE stories SET expires=0 WHERE id=?').run(id);
  const store = storyStore(db,mediaDir+'-stories');
  store.sweep();
  assert.equal(store.layers(id),null);
});

test('only the owner can share as Destinova with everyone, independently of personal stories', async () => {
  const boss = await person('boss'), admin = await person('helper'), stranger = await person('reader');
  db.prepare('UPDATE users SET site_admin = 1 WHERE id = ?').run(admin.id);
  const photo = Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64');
  const post = (user, path = '/api/destinova/stories') => fetch(base + path, {
    method: 'POST', headers: { authorization: 'Bearer ' + user.token, 'content-type': 'image/gif' }, body: photo,
  });
  const feed = async user => (await api('GET', '/api/dms', user)).body.stories;
  assert.equal((await post(stranger)).status, 403);
  assert.equal((await post(admin)).status, 403);
  assert.equal((await post(boss, '/api/stories')).status, 200);
  assert.deepEqual(await feed(stranger), []);
  const { id } = await (await post(boss)).json();
  const path = '/api/stories/' + id;
  for (const user of [boss, admin, stranger, await person('newreader')]) {
    const story = (await feed(user)).find(s => s.id === id);
    assert.equal(story.author, 'destinova');
    assert.equal(story.username, 'Destinova');
    assert.equal(story.mine, Number(user === boss));
    assert.equal(story.seen, 0);
  }
  const read = () => fetch(base + path, { headers: { authorization: 'Bearer ' + stranger.token } });
  assert.deepEqual(Buffer.from(await (await read()).arrayBuffer()), photo);
  assert.equal((await api('POST', path + '/view', stranger)).status, 200);
  assert.equal((await feed(stranger))[0].seen, 1);
  assert.equal((await feed(admin))[0].seen, 0);
  assert.equal((await api('GET', path + '/viewers', admin)).status, 404);
  assert.deepEqual((await api('GET', path + '/viewers', boss)).body.viewers, [stranger.username]);
  db.prepare('UPDATE stories SET expires = 0 WHERE id = ?').run(id);
  assert.deepEqual(await feed(stranger), []);
  assert.equal((await read()).status, 404);
  assert.equal((await api('POST', path + '/view', stranger)).status, 404);
});
