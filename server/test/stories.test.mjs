import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

import { execFileSync } from 'node:child_process';
import { mkdtempSync, existsSync, readFileSync, readdirSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { storyStore } from '../stories.mjs';

const root = mkdtempSync(join(tmpdir(), '.story-test-'));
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

// Another server of its own, for tests that need different settings; its address.
async function start(t, options) {
  const own = createApp({ mail: { ready: false }, liveKit: liveKit({}), attemptsPerMinute: 1000, ...options }).listen(0);
  await new Promise(resolve => own.once('listening', resolve));
  t.after(() => { own.closeAllConnections(); own.close(); });
  return `http://127.0.0.1:${own.address().port}`;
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

test('only its author can delete a story, and everything of it goes at once', async () => {
  const a = await person('deleter'), b = await person('delfriend');
  await befriend(a, b);
  const layers = Buffer.from(JSON.stringify([{ kind: 'text', text: 'Hi', x: .5, y: .5, scale: 1, angle: 0, style: 0, color: 0 }])).toString('base64url');
  const post = async () => (await (await fetch(base + '/api/stories', {
    method: 'POST', headers: { authorization: 'Bearer ' + a.token, 'content-type': 'image/gif', 'x-story-layers': layers },
    body: Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64'),
  })).json()).id;
  const id = await post(), kept = await post();
  const files = of => readdirSync(mediaDir + '-stories').filter(name => name.startsWith(of)).length;
  const feed = async user => (await api('GET', '/api/dms', user)).body.stories.filter(s => s.author === a.id).map(s => s.id);
  await api('POST', `/api/stories/${id}/view`, b);
  assert.equal(files(id), 2);
  assert.equal((await api('DELETE', '/api/stories/' + id, b)).status, 404);
  assert.equal((await api('DELETE', '/api/stories/' + id)).status, 401);
  assert.equal((await feed(b)).length, 2);
  assert.equal((await api('DELETE', '/api/stories/' + id, a)).status, 200);
  assert.deepEqual([await feed(a), await feed(b)], [[kept], [kept]]);
  assert.equal((await api('GET', '/api/stories/' + id, b)).status, 404);
  assert.deepEqual([files(id), files(kept)], [0, 2]);
  assert.equal(db.prepare('SELECT count(*) AS n FROM story_views WHERE story = ?').get(id).n, 0);
  assert.equal((await api('DELETE', '/api/stories/' + id, a)).status, 404);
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
  for (const bad of [{text:'javascript:alert(1)'},{text:'https://user@host/'},{scale:8},{kind:'other'},{x:-1},
    {label:5},{label:'x'.repeat(161)},{label:'two\nlines'},{label:'\u202emoc'}])
    assert.equal((await post([{...layer,...bad}])).status,400);
  layer.label = 'Get the app 🌙';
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

const hasFfmpeg = (() => { try { execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' }); return true; } catch { return false; } })();
const made = {};
function clip(seconds, { size = '180x320', codec = ['-c:v', 'libx264', '-preset', 'ultrafast'], ending = 'mp4' } = {}) {
  return made[[seconds, size, ending]] ??= (() => {
    const file = join(root, `clip-${seconds}-${size}.${ending}`);
    execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', `testsrc2=size=${size}:rate=10`,
      '-f', 'lavfi', '-i', 'sine', '-t', String(seconds), ...codec, '-c:a', 'aac', file]);
    return readFileSync(file);
  })();
}
const writeClip = name => {
  const file = join(root, name);
  writeFileSync(file, clip(2));
  return file;
};
const postVideo = (user, bytes, { at = base, path = '/api/stories/videos', headers } = {}) => fetch(at + path, {
  method: 'POST', headers: { authorization: 'Bearer ' + user.token, 'content-type': 'video/mp4', ...headers }, body: bytes });
const probe = file => {
  try { execFileSync('ffmpeg', ['-hide_banner', '-nostdin', '-i', file], { stdio: ['ignore', 'ignore', 'pipe'] }); } catch (error) {
    return error.stderr.toString();
  }
};

test('a video story plays for friends only, and older apps get its first frame', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  const video = clip(2);
  const a = await person('filmer'), b = await person('watcher'), c = await person('outsider');
  await befriend(a, b);
  const layers = Buffer.from(JSON.stringify([{ kind: 'text', text: 'Hi', x: .5, y: .5, scale: 1, angle: 0, style: 0, color: 0 }])).toString('base64url');
  assert.equal((await postVideo(a, video, { headers: { 'x-story-layers': 'e30' } })).status, 400);
  const posted = await postVideo(a, video, { headers: { 'x-story-layers': layers } });
  assert.equal(posted.status, 200);
  const { id } = await posted.json();
  const story = (await api('GET', '/api/dms', b)).body.stories.find(s => s.id === id);
  assert.equal(story.video, 1);
  // What apps from before video stories ask for: a picture they can show, with what's on top of it.
  const get = (user, path, headers) => fetch(base + path, { headers: { ...(user && { authorization: 'Bearer ' + user.token }), ...headers } });
  const picture = await get(b, '/api/stories/' + id);
  assert.equal(picture.headers.get('content-type'), 'image/jpeg');
  assert.equal(picture.headers.get('x-story-layers'), layers);
  assert.deepEqual([...new Uint8Array(await picture.arrayBuffer()).subarray(0, 3)], [0xff, 0xd8, 0xff]);
  // The video: whole, and in parts through a link that needs no sign-in.
  assert.deepEqual(Buffer.from(await (await get(b, `/api/stories/${id}/video`)).arrayBuffer()), video);
  const { url } = (await api('GET', `/api/stories/${id}/stream`, b)).body;
  const part = await get(null, url, { range: 'bytes=10-19' });
  assert.equal(part.status, 206);
  assert.equal(part.headers.get('content-type'), 'video/mp4');
  assert.equal(part.headers.get('content-range'), `bytes 10-19/${video.length}`);
  assert.deepEqual(Buffer.from(await part.arrayBuffer()), video.subarray(10, 20));
  // Nobody else, and no made-up links.
  for (const path of ['', '/video', '/stream']) assert.equal((await get(c, `/api/stories/${id}${path}`)).status, 404);
  assert.equal((await get(null, `/api/stories/${id}/video`)).status, 401);
  assert.equal((await get(null, url.replace(b.id, c.id))).status, 403);
  assert.equal((await get(null, url.replace('f=&', 'f=small&'))).status, 403);
  assert.equal((await get(null, url.replace('/api/stories/', '/api/media/').replace('/play', ''))).status, 403);
  assert.equal((await get(null, `/api/stories/${id}/play`)).status, 403);
  // A picture story has no video.
  const photo = await (await fetch(base + '/api/stories', { method: 'POST', headers: { authorization: 'Bearer ' + a.token },
    body: Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64') })).json();
  assert.equal((await get(b, `/api/stories/${photo.id}/stream`)).status, 404);
  assert.equal((await api('GET', '/api/dms', b)).body.stories.find(s => s.id === photo.id).video, 0);
  // Deleting one takes its poster along, and stops links made before.
  const gone = (await (await fetch(base + '/api/stories/videos', { method: 'POST',
    headers: { authorization: 'Bearer ' + a.token, 'content-type': 'video/mp4' }, body: video })).json()).id;
  const goneLink = (await api('GET', `/api/stories/${gone}/stream`, b)).body.url;
  assert.equal((await api('DELETE', '/api/stories/' + gone, a)).status, 200);
  assert.equal((await get(null, goneLink)).status, 404);
  assert.deepEqual(readdirSync(mediaDir + '-stories').filter(name => name.startsWith(gone) && !name.endsWith('.part')), []);
  // A link made before stops working once you're no longer friends, and everything goes when the day is over.
  await api('DELETE', '/api/friends/' + b.id, a);
  assert.equal((await get(null, url)).status, 404);
  const store = storyStore(db, mediaDir + '-stories');
  assert.ok(store.poster(id));
  db.prepare('UPDATE stories SET expires = 0 WHERE id = ?').run(id);
  assert.equal((await get(a, `/api/stories/${id}/video`)).status, 404);
  store.sweep();
  assert.deepEqual(readdirSync(mediaDir + '-stories').filter(name => name.startsWith(id)), []);
});

test('video stories are at most 30 seconds, and only videos that open', { skip: !hasFfmpeg && 'no ffmpeg' }, async () => {
  const a = await person('longfilm');
  const refused = async (bytes, why) => {
    const answer = await postVideo(a, bytes);
    assert.equal(answer.status, 400);
    assert.match((await answer.json()).error, why);
  };
  await refused(clip(34), /up to 30 seconds/);
  await refused(Buffer.from('not a video at all'), /MP4, MOV or WebM/);
  await refused(Buffer.concat([clip(2).subarray(0, 32), Buffer.alloc(4000, 1)]), /can’t be opened/);
  assert.equal((await postVideo(a, clip(30.5))).status, 200);
  assert.equal(db.prepare('SELECT count(*) AS n FROM stories WHERE author = ?').get(a.id).n, 1);
  assert.deepEqual(readdirSync(mediaDir), []); // nothing refused is left behind
});

test('the owner can share a video as Destinova with everyone', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const at = await start(t, { db: openDatabase(':memory:'), mediaDir: join(root, 'official'), adminEmails: ['chief@example.com'],
    mail: { ready: false, trustTestOwners: true } });
  const chief = await person('chief', at), other = await person('anyone', at);
  assert.equal((await postVideo(other, clip(2), { at, path: '/api/destinova/stories/videos' })).status, 403);
  const { id } = await (await postVideo(chief, clip(2), { at, path: '/api/destinova/stories/videos' })).json();
  const story = (await api('GET', '/api/dms', { ...other, at })).body.stories.find(s => s.id === id);
  assert.deepEqual([story.author, story.video], ['destinova', 1]);
  const { url } = (await api('GET', `/api/stories/${id}/stream`, { ...other, at })).body;
  assert.equal((await fetch(at + url)).status, 200);
});

test('the picture check looks at a story’s video', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const own = openDatabase(':memory:'), dir = join(root, 'checked');
  let looked = 0;
  const at = await start(t, { db: own, mediaDir: dir, scanner: { enabled: true, check: async () => (looked++,
    { verdict: 'block', explicit: .99, sexy: 0 }) } });
  const a = await person('checked', at);
  const answer = await postVideo(a, clip(2), { at });
  assert.equal(answer.status, 400);
  assert.match((await answer.json()).error, /video can’t be sent/);
  assert.ok(looked > 0);
  assert.equal(own.prepare('SELECT count(*) AS n FROM stories').get().n, 0);
  assert.deepEqual([...readdirSync(dir), ...readdirSync(dir + '-stories')], []);
});

test('each of the four frames of a video can stop it', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const own = openDatabase(':memory:'), dir = join(root, 'frames');
  let bad = 0, frames = [];
  const at = await start(t, { db: own, mediaDir: dir, scanner: { enabled: true, check: async bytes => (frames.push(bytes),
    { verdict: frames.length === bad ? 'block' : 'ok', explicit: frames.length === bad ? .99 : 0, sexy: 0 }) } });
  const a = await person('framed', at);
  const video = clip(2);
  const seen = [];
  for (bad = 1; bad <= 4; bad++) {
    frames = [];
    assert.equal((await postVideo(a, video, { at })).status, 400);
    assert.equal(frames.length, bad); // the others aren't needed any more
    seen.push(frames.at(-1));
    // The admins see that very frame.
    const { evidence } = own.prepare('SELECT evidence FROM reports ORDER BY rowid DESC LIMIT 1').get();
    assert.ok(frames.at(-1).equals(Buffer.from(evidence)));
  }
  assert.equal(new Set(seen.map(String)).size, 4);
  assert.deepEqual([...readdirSync(dir), ...readdirSync(dir + '-stories')], []);
  frames = [];
  assert.equal((await postVideo(a, video, { at })).status, 200);
  assert.deepEqual(frames.map(String), seen.map(String));
});

test('a reply in a DM names the story it answers, only the other person’s and only while it is up', async () => {
  const a = await person('storyann'), b = await person('storybob'), c = await person('storycat');
  await befriend(a, b);
  await befriend(b, c);
  const photo = Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64');
  const post = async user => (await (await fetch(base + '/api/stories', {
    method: 'POST', headers: { authorization: 'Bearer ' + user.token, 'content-type': 'image/gif' }, body: photo,
  })).json()).id;
  const [theirs, mine, other] = [await post(a), await post(b), await post(c)];
  const { dm } = (await api('POST', '/api/dms', { token: b.token, body: { userIds: [a.id] } })).body;
  const reply = async storyId => {
    const sent = await api('POST', `/api/channels/${dm.channelId}/messages`, { token: b.token, body: { text: 'Story reply\nhi', storyId } });
    assert.equal(sent.status, 200);
    return sent.body.message;
  };
  const sent = await reply(theirs);
  assert.equal(sent.storyId, theirs);
  const read = async () => (await api('GET', `/api/channels/${dm.channelId}/messages`, a)).body.messages.find(m => m.id === sent.id);
  assert.equal((await read()).storyId, theirs);
  for (const wrong of [mine, other, 'nothing', { id: theirs }]) assert.equal((await reply(wrong)).storyId, undefined);
  db.prepare('UPDATE stories SET expires = ? WHERE id = ?').run(Date.now() - 1, theirs);
  assert.equal((await reply(theirs)).storyId, undefined);
  // An app still shows that it answered a story once that's gone.
  assert.equal((await read()).storyId, theirs);
  assert.equal((await api('DELETE', `/api/messages/${sent.id}`, b)).status, 200);
  assert.equal((await read())?.storyId, undefined);
});

test('a story’s video gets a copy that plays everywhere, also after a restart', { skip: !hasFfmpeg && 'no ffmpeg' }, async t => {
  const own = openDatabase(':memory:'), dir = join(root, 'smaller');
  const at = await start(t, { db: own, mediaDir: dir, compressVideos: true });
  const a = await person('phone', at);
  // Big, and in a format many players can't open.
  const video = clip(3, { size: '1440x2560', codec: ['-c:v', 'mpeg4', '-q:v', '2'], ending: 'mov' });
  const { id } = await (await postVideo(a, video, { at })).json();
  const store = storyStore(own, dir + '-stories');
  const until = async (ready, ms = 60e3) => {
    for (const end = Date.now() + ms; !ready(); await new Promise(resolve => setTimeout(resolve, 100))) assert.ok(Date.now() < end, 'took too long');
  };
  await until(() => store.small(id));
  const small = store.path(id) + '.small';
  const info = probe(small);
  assert.match(info, /Video: h264.*yuv420p/);
  assert.match(info, /1080x1920/);
  assert.match(info, /Audio: aac/);
  const { url } = (await api('GET', `/api/stories/${id}/stream`, { ...a, at })).body;
  assert.match(url, /&f=small&/);
  assert.deepEqual(Buffer.from(await (await fetch(at + url)).arrayBuffer()), readFileSync(small));
  // The one sent stays a moment for whoever is watching it, then goes; the smaller one stays.
  store.sweep();
  assert.ok(existsSync(store.path(id)));
  utimesSync(small, new Date(), new Date(Date.now() - 3600e3));
  store.sweep();
  assert.ok(!existsSync(store.path(id)));
  assert.ok(existsSync(small) && store.poster(id));
  assert.deepEqual(store.unshrunk(), []);
  assert.equal((await fetch(at + url)).status, 200);
  // Sent just before the server stopped: made when it's back.
  const late = store.saveVideo(a.id, 'video/mp4', writeClip('late'), null, null);
  assert.deepEqual(store.unshrunk(), [late]);
  await start(t, { db: own, mediaDir: dir, compressVideos: true });
  await until(() => store.small(late));
  assert.deepEqual(readdirSync(dir + '-stories').filter(name => name.endsWith('.part')), []);
});
