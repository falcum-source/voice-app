// The GIF picker: GIPHY is searched with the server's key; without one the picker says GIFs aren't set up.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { createApp } from '../app.mjs';
import { createGifs } from '../gifs.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createCopies } from '../picture-copies.mjs';

const sharp = await import('sharp').then(m => m.default, () => null);
const skip = !sharp && 'sharp isn’t installed';

async function start(gifs, links, db = openDatabase(':memory:')) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, gifs, ...(links && { links }) }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const r = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }) });
    return { status: r.status, body: await r.json() };
  };
  const token = (await api('POST', '/api/signup', { body: { email: 'g@example.com', username: 'gifer', password: 'password123' } })).body.token;
  return { server, api, token };
}

test('without a key the picker says GIFs are not set up', async () => {
  const { server, api, token } = await start(createGifs());
  try {
    const r = await api('GET', '/api/gifs?q=cat', { token });
    assert.equal(r.status, 503);
    assert.match(r.body.error, /set up/);
  } finally { server.close(); }
});

test('searches GIPHY with the key and gives small previews and links to send', async () => {
  const asked = [];
  const fetchImpl = async url => {
    asked.push(String(url));
    return { ok: true, json: async () => ({
      data: [{ id: 'abc', title: 'Cat', images: {
        downsized_medium: { url: 'https://media1.giphy.com/media/abc/giphy.gif?cid=1', width: '480', height: '270' },
        fixed_width: { url: 'https://media1.giphy.com/media/abc/200w.gif?cid=1', width: '200', height: '113' } } }],
      pagination: { total_count: 100 },
    }) };
  };
  const { server, api, token } = await start(createGifs({ apiKey: 'k3y', fetchImpl }));
  try {
    const r = await api('GET', '/api/gifs?q=cat', { token });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body.gifs[0], { id: 'abc', title: 'Cat', url: 'https://media1.giphy.com/media/abc/giphy.gif',
      preview: 'https://media1.giphy.com/media/abc/200w.gif', width: 200, height: 113 });
    assert.equal(r.body.next, 24);
    assert.match(asked[0], /\/search\?api_key=k3y/);
    assert.match(asked[0], /q=cat/);
    // The same search again comes from the cache; nothing typed asks for trending ones.
    await api('GET', '/api/gifs?q=cat', { token });
    await api('GET', '/api/gifs', { token });
    assert.equal(asked.length, 2);
    assert.match(asked[1], /\/trending\?/);
    assert.equal((await api('GET', '/api/gifs')).status, 401);
  } finally { server.close(); }
});

test('a GIF from the picker can be made into an emoji, yours or the server\'s, from GIPHY only', async () => {
  const asked = [];
  const gif = Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.alloc(100)]);
  const fetchImpl = async url => {
    asked.push(String(url));
    await new Promise(resolve => setTimeout(resolve, 50));
    return { ok: true, arrayBuffer: async () => gif };
  };
  const { server, api, token } = await start(createGifs({ apiKey: 'k3y', fetchImpl }));
  try {
    const url = 'https://media1.giphy.com/media/abc123/giphy.gif';
    const mine = await api('POST', '/api/me/custom-emojis/gif', { token, body: { url, name: 'dance' } });
    assert.equal(mine.status, 200, JSON.stringify(mine.body));
    assert.equal(asked[0], 'https://i.giphy.com/media/abc123/100.gif');
    // Anything that isn't a GIPHY link is turned down, without fetching it.
    const other = await api('POST', '/api/me/custom-emojis/gif', { token, body: { url: 'https://example.com/x.gif', name: 'nope' } });
    assert.equal(other.status, 400);
    assert.equal(asked.length, 1);
    // A server's, with Manage server (the owner here).
    const group = (await api('POST', '/api/groups', { token, body: { name: 'Gifs' } })).body;
    const groupId = group.group?.id ?? group.id;
    const theirs = await api('POST', '/api/me/custom-emojis/gif', { token, body: { url, name: 'dance', groupId } });
    assert.equal(theirs.status, 200, JSON.stringify(theirs.body));
    assert.ok(theirs.body.group.emojis.some(e => e.name === 'dance'));
    // Sent twice at once: added once, and the other says the name is taken.
    for (const where of [{}, { groupId }]) {
      const twice = await Promise.all([1, 2].map(() => api('POST', '/api/me/custom-emojis/gif', { token, body: { url, name: 'twice', ...where } })));
      assert.deepEqual(twice.map(r => r.status).sort(), [200, 400]);
      assert.match(twice.find(r => r.status === 400).body.error, /already ha(ve|s) an emoji called :twice:/);
    }
  } finally { server.close(); }
});

test('GIFs shown, clicked and sent are pinged to GIPHY', async () => {
  const asked = [];
  const fetchImpl = async url => {
    asked.push(String(url));
    if (String(url).includes('pingback')) return { ok: true };
    return { ok: true, json: async () => ({
      data: [{ id: 'abc', title: 'Cat', images: {
        downsized_medium: { url: 'https://media1.giphy.com/media/abc/giphy.gif', width: '480', height: '270' },
        fixed_width: { url: 'https://media1.giphy.com/media/abc/200w.gif', width: '200', height: '113' } },
        analytics: { onload: { url: 'https://giphy-analytics.giphy.com/v2/pingback_simple?analytics_response_payload=x&action_type=SEEN' },
          onclick: { url: 'https://giphy-analytics.giphy.com/v2/pingback_simple?analytics_response_payload=x&action_type=CLICK' },
          onsent: { url: 'https://giphy-analytics.giphy.com/v2/pingback_simple?analytics_response_payload=x&action_type=SENT' } } }],
      pagination: { total_count: 1 },
    }) };
  };
  const gifs = createGifs({ apiKey: 'k3y', fetchImpl, now: () => 1234 });
  const { server, api, token } = await start(gifs);
  try {
    await api('GET', '/api/gifs?q=cat', { token });
    assert.equal((await api('POST', '/api/gifs/events', { token, body: { event: 'seen', ids: ['abc', 'unknown'] } })).status, 200);
    assert.equal((await api('POST', '/api/gifs/events', { token, body: { event: 'nope', ids: ['abc'] } })).status, 400);
    // "sent" may name the link sent instead of the id.
    assert.equal(await gifs.report('sent', ['https://media1.giphy.com/media/abc/giphy.gif']), 1);
    await new Promise(resolve => setTimeout(resolve, 20));
    const pinged = asked.filter(u => u.includes('pingback'));
    assert.equal(pinged.length, 2);
    assert.match(pinged[0], /action_type=SEEN.*ts=1234/);
    assert.match(pinged[1], /action_type=SENT/);
    assert.equal(asked.length, 3); // one search, two pings
  } finally { server.close(); }
});

test('when GIPHY\'s hourly limit is reached the picker says to try again later', async () => {
  const fetchImpl = async () => ({ ok: false, status: 429 });
  const { server, api, token } = await start(createGifs({ apiKey: 'k3y', fetchImpl }));
  try {
    const r = await api('GET', '/api/gifs?q=cat', { token });
    assert.equal(r.status, 503);
    assert.match(r.body.error, /little while/);
  } finally { server.close(); }
});

test('favourite GIFs follow your account, in folders you name', async () => {
  const { server, api, token } = await start(createGifs());
  try {
    const cat = 'https://media1.giphy.com/media/abc/giphy.gif';
    const dog = 'https://media2.giphy.com/media/v1.Y2lk/def/giphy.gif';
    assert.deepEqual((await api('GET', '/api/me/gif-favourites', { token })).body, { folders: [], gifs: [] });
    assert.equal((await api('POST', '/api/me/gif-favourites', { token, body: { url: 'not a link' } })).status, 400);
    let r = await api('POST', '/api/me/gif-favourites', { token, body: { url: cat, preview: 'https://media1.giphy.com/media/abc/200w.gif', title: 'Cat' } });
    assert.deepEqual(r.body.gifs, [{ url: cat, preview: 'https://media1.giphy.com/media/abc/200w.gif', title: 'Cat', folder: null }]);

    r = await api('POST', '/api/me/gif-folders', { token, body: { name: '  Funny  ones ' } });
    assert.equal(r.status, 200);
    const funny = r.body.created;
    assert.deepEqual(r.body.folders, [{ id: funny, name: 'Funny ones' }]);
    assert.equal((await api('POST', '/api/me/gif-folders', { token, body: { name: 'funny ones' } })).status, 400);
    assert.equal((await api('POST', '/api/me/gif-folders', { token, body: { name: ' ' } })).status, 400);

    // A new one straight into a folder (its own link as the preview); one you have moved into it.
    r = await api('POST', '/api/me/gif-favourites', { token, body: { url: dog, folder: funny } });
    assert.deepEqual(r.body.gifs[0], { url: dog, preview: dog, title: '', folder: funny });
    r = await api('POST', '/api/me/gif-favourites', { token, body: { url: cat, folder: funny } });
    assert.ok(r.body.gifs.every(g => g.folder === funny));
    assert.equal(r.body.gifs.length, 2);

    r = await api('PATCH', `/api/me/gif-folders/${funny}`, { token, body: { name: 'Reactions' } });
    assert.equal(r.body.folders[0].name, 'Reactions');

    // Someone else can't see or use your folders.
    const other = (await api('POST', '/api/signup', { body: { email: 'h@example.com', username: 'other', password: 'password123' } })).body.token;
    assert.deepEqual((await api('GET', '/api/me/gif-favourites', { token: other })).body, { folders: [], gifs: [] });
    assert.equal((await api('POST', '/api/me/gif-favourites', { token: other, body: { url: cat, folder: funny } })).status, 404);
    assert.equal((await api('DELETE', `/api/me/gif-folders/${funny}`, { token: other })).status, 404);

    // Deleting the folder keeps its GIFs as favourites; removing one takes it out.
    r = await api('DELETE', `/api/me/gif-folders/${funny}`, { token });
    assert.deepEqual(r.body.folders, []);
    assert.ok(r.body.gifs.every(g => g.folder === null));
    r = await api('POST', '/api/me/gif-favourites/remove', { token, body: { url: cat } });
    assert.deepEqual(r.body.gifs.map(g => g.url), [dog]);
  } finally { server.close(); }
});

test('any GIF link sent in a chat can be a favourite, its picture through the server', async () => {
  // Link cards as the chat shows them: a .gif link is its own picture; a Tenor page's is its GIF; a web page has none.
  const cards = {
    'https://example.com/a.gif': { imageOnly: true, image: 'https://example.com/a.gif' },
    'https://tenor.com/view/cat-123': { imageOnly: true, image: 'https://media.tenor.com/x/cat.gif' },
    'https://example.com/page': { imageOnly: false, image: 'https://example.com/og.png' },
  };
  const links = { routes() {}, preview: async url => cards[url] ?? null, proxied: url => `/api/links/image?u=${encodeURIComponent(url)}&s=sig` };
  const { server, api, token } = await start(createGifs(), links);
  try {
    let r = await api('POST', '/api/me/gif-favourites', { token, body: { url: 'https://example.com/a.gif' } });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body.gifs, [{ url: 'https://example.com/a.gif', preview: '/api/links/image?u=https%3A%2F%2Fexample.com%2Fa.gif&s=sig', title: '', folder: null }]);
    r = await api('POST', '/api/me/gif-favourites', { token, body: { url: 'https://tenor.com/view/cat-123', preview: 'https://evil.example/x.gif' } });
    assert.equal(r.body.gifs[0].preview, '/api/links/image?u=https%3A%2F%2Fmedia.tenor.com%2Fx%2Fcat.gif&s=sig');
    assert.equal((await api('POST', '/api/me/gif-favourites', { token, body: { url: 'https://example.com/page' } })).status, 400);
    assert.equal((await api('POST', '/api/me/gif-favourites', { token, body: { url: 'https://example.com/gone.gif' } })).status, 400);
    r = await api('POST', '/api/me/gif-favourites/remove', { token, body: { url: 'https://example.com/a.gif' } });
    assert.deepEqual(r.body.gifs.map(g => g.url), ['https://tenor.com/view/cat-123']);
  } finally { server.close(); }
});

test('a GIF sent as a picture can be favourited: a copy at its own public link, which shows as a GIF link card', async () => {
  const { server, api, token } = await start(createGifs());
  const base = `http://127.0.0.1:${server.address().port}`;
  const gif = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(40, 7)]);
  const upload = (bytes, t = token) => fetch(base + '/api/me/gif-favourites/file', { method: 'POST',
    headers: { 'content-type': 'application/octet-stream', authorization: 'Bearer ' + t }, body: bytes })
    .then(async r => ({ status: r.status, body: await r.json() }));
  try {
    assert.equal((await upload(Buffer.from('\x89PNG\r\n\x1a\n0000'))).status, 400);
    const r = await upload(gif);
    assert.equal(r.status, 200);
    assert.match(r.body.added, /^http:\/\/127\.0\.0\.1:\d+\/gif\/[A-Za-z0-9_-]{22}\.gif$/);
    assert.equal(r.body.gifs.length, 1);
    assert.equal(r.body.gifs[0].url, r.body.added);
    // The same GIF again is the same favourite.
    const again = await upload(gif);
    assert.equal(again.body.added, r.body.added);
    assert.equal(again.body.gifs.length, 1);
    // Anyone can open the link (it's sent like any GIF link).
    const file = await fetch(r.body.added);
    assert.equal(file.headers.get('content-type'), 'image/gif');
    assert.deepEqual(Buffer.from(await file.arrayBuffer()), gif);
    assert.equal((await fetch(base + '/gif/AAAAAAAAAAAAAAAAAAAAAA.gif')).status, 404);
    // Its link card is the GIF, read from this server, and its picture loads through the card's address.
    const card = await api('GET', `/api/links/preview?url=${encodeURIComponent(r.body.added)}`, { token });
    assert.equal(card.body.preview.imageOnly, true);
    const picture = await fetch(base + card.body.preview.image, { headers: { authorization: 'Bearer ' + token } });
    assert.equal(picture.status, 200);
    assert.deepEqual(Buffer.from(await picture.arrayBuffer()), gif);
    // The favourites list's preview loads the same way.
    const preview = await fetch(base + r.body.gifs[0].preview, { headers: { authorization: 'Bearer ' + token } });
    assert.equal(preview.status, 200);
    // Up to 25 MB: a big one is kept whole, a bigger one is refused.
    const big = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(24 * 1024 * 1024, 3)]);
    const kept = await upload(big);
    assert.equal(kept.status, 200);
    assert.equal(kept.body.gifs.length, 2);
    assert.equal((await fetch(kept.body.added)).headers.get('content-length'), String(big.length));
    const tooBig = await upload(Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(25 * 1024 * 1024, 3)]));
    assert.equal(tooBig.status, 413);
    assert.equal(tooBig.body.error, 'GIFs can be up to 25 MB to favourite.');
  } finally { server.close(); }
});

test('a GIF an open app already has the card of still loads after the server restarts', async () => {
  const db = openDatabase(':memory:');
  const gif = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(40, 7)]);
  const before = await start(createGifs(), undefined, db);
  let own, path, other;
  try {
    const base = `http://127.0.0.1:${before.server.address().port}`;
    own = (await (await fetch(base + '/api/me/gif-favourites/file', { method: 'POST',
      headers: { 'content-type': 'application/octet-stream', authorization: 'Bearer ' + before.token }, body: gif })).json()).added;
    path = (await before.api('GET', `/api/links/preview?url=${encodeURIComponent(own)}`, { token: before.token })).body.preview.image;
    other = (await before.api('GET', `/api/links/preview?url=${encodeURIComponent('https://giphy.com/gifs/cat-JIX9t2j0ZTN9S')}`,
      { token: before.token })).body.preview.image;
  } finally { before.server.close(); }
  // The same database, a new server: what a release does.
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, gifs: createGifs() }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const get = p => fetch(base + p, { headers: { authorization: 'Bearer ' + before.token } });
  try {
    const picture = await get(path);
    assert.equal(picture.status, 200);
    assert.deepEqual(Buffer.from(await picture.arrayBuffer()), gif);
    // Any other link's picture keeps its address too.
    const card = await (await get(`/api/links/preview?url=${encodeURIComponent('https://giphy.com/gifs/cat-JIX9t2j0ZTN9S')}`)).json();
    assert.equal(card.preview.image, other);
    // This server's own GIFs are public, so an address signed by an older server (another key) works as well; anything
    // else still needs this server's signature.
    assert.equal((await get(path.replace(/&s=.*/, '&s=' + 'A'.repeat(22)))).status, 200);
    assert.equal((await get(other.replace(/&s=.*/, '&s=' + 'A'.repeat(22)))).status, 404);
  } finally { server.close(); }
});

// A GIF of `count` frames of soft colours with some grain, so it's as heavy as a film; frames stay a different time each.
async function movingGif(count, { width, height = 480, seed = 1 }) {
  const data = Buffer.alloc(width * height * count * 3);
  let n = seed;
  for (let i = 0, p = 0; i < data.length; i += 3, p++) {
    n = Math.imul(n, 1103515245) + 12345 & 0x7fffffff;
    const x = p % width, y = p / width | 0, grain = n >> 16 & 63;
    data[i] = (x >> 3) % 192 + grain;
    data[i + 1] = (y >> 3) % 192 + grain;
    data[i + 2] = 96 + (y / height | 0) * 20 % 96 + grain;
  }
  return sharp(data, { raw: { width, height: height * count, channels: 3, pageHeight: height } })
    .gif({ delay: Array.from({ length: count }, (_, i) => 50 + i * 10), effort: 1, dither: 0 }).toBuffer();
}
async function until(what, ready) {
  for (const last = Date.now() + 60_000; ;) {
    const value = await ready();
    if (value) return value;
    if (Date.now() > last) assert.fail(`${what}: not in time`);
    await new Promise(resolve => setTimeout(resolve, 20));
  }
}

test('a big favourite GIF has a small moving copy for the picker, and stays itself everywhere else', { skip }, async () => {
  const db = openDatabase(':memory:');
  const { server, api, token } = await start(createGifs(), undefined, db);
  const base = `http://127.0.0.1:${server.address().port}`, as = { authorization: 'Bearer ' + token };
  const upload = async bytes => (await fetch(base + '/api/me/gif-favourites/file', { method: 'POST',
    headers: { 'content-type': 'application/octet-stream', ...as }, body: bytes })).json();
  const get = (path, headers) => fetch(base + path, { headers: { ...as, ...headers } });
  const bytesOf = async response => Buffer.from(await response.arrayBuffer());
  const listed = async url => (await api('GET', '/api/me/gif-favourites', { token })).body.gifs.find(g => g.url === url);
  const inPieces = async path => {
    const parts = [];
    for (let at = 0, total = 1; at < total; at += 200_000) {
      const response = await get(path, { range: `bytes=${at}-${at + 199_999}` });
      assert.equal(response.status, 206);
      const size = Number(response.headers.get('content-range').split('/')[1]);
      if (at) assert.equal(size, total);
      total = size;
      parts.push(await bytesOf(response));
    }
    return Buffer.concat(parts);
  };
  try {
    const big = await movingGif(5, { width: 960 }), url = (await upload(big)).added;
    // Starring it is enough for its copy to be made.
    const gif = await until('its copy', async () => { const g = await listed(url); return g.tile && g; });
    assert.deepEqual([gif.tile.width, gif.tile.height], [960, 480]);
    const small = await get(gif.tile.path);
    assert.deepEqual([small.status, small.headers.get('content-type'), small.headers.get('cache-control')], [200, 'image/webp', 'private, max-age=86400']);
    const tile = await bytesOf(small);
    assert.ok(tile.length < big.length / 2, `${tile.length} of ${big.length}`);
    // It moves the same: every frame, for as long, over and over.
    const [was, is] = await Promise.all([big, tile].map(bytes => sharp(bytes, { animated: true }).metadata()));
    assert.deepEqual([is.width, is.pageHeight, is.pages, is.loop], [480, 240, was.pages, was.loop]);
    assert.deepEqual(is.delay, was.delay);
    assert.deepEqual(await inPieces(gif.tile.path), tile);
    // The address every app has had until now, its card's picture and its own link give the GIF itself.
    assert.equal(gif.preview.includes('&w='), false);
    for (const path of [gif.preview, `/gif/${url.split('/gif/')[1]}`, gif.preview + '&w=479', gif.preview + '&w=1000000', gif.preview + '&w=480&w=480']) {
      const response = await get(path);
      assert.equal(response.headers.get('content-type'), 'image/gif', path);
      assert.deepEqual(await bytesOf(response), big, path);
    }
    const card = (await api('GET', `/api/links/preview?url=${encodeURIComponent(url)}`, { token })).body.preview;
    assert.equal(card.image, gif.preview);
    assert.equal((await fetch(base + gif.tile.path)).status, 401);

    // One that isn't wide, or can't be read, is shown itself; asked for all the same, that's also what comes, in pieces too.
    const narrow = await movingGif(12, { width: 640, seed: 5 }), broken = Buffer.concat([big.subarray(0, 800), Buffer.alloc(5_000_000, 0x99)]);
    for (const other of [narrow, broken]) {
      const url = (await upload(other)).added, { preview, ...shown } = await listed(url);
      assert.equal(shown.tile, undefined);
      assert.deepEqual(await inPieces(preview + '&w=480'), other);
      assert.deepEqual(await bytesOf(await get(preview + '&w=480')), other);
      assert.equal((await listed(url)).tile, undefined);
    }
    // No other server's name, and no other picture, gets one this way.
    assert.equal((await get(gif.tile.path.replace(encodeURIComponent('127.0.0.1'), 'elsewhere.example'))).status, 404);
    assert.equal((await get('/api/links/image?u=' + encodeURIComponent('https://example.com/a.gif') + '&s=x&w=480')).status, 404);

    // Gone with the GIF.
    const id = /([\w-]{22})\.gif$/.exec(url)[1], kept = db.prepare('SELECT COUNT(*) AS n FROM gif_tiles WHERE gif_id = ?');
    assert.equal(kept.get(id).n, 1);
    db.prepare('DELETE FROM gif_files WHERE id = ?').run(id);
    assert.equal(kept.get(id).n, 0);
    assert.equal((await get(gif.tile.path)).status, 404);
  } finally { server.close(); }
});

test('small copies of favourite GIFs nobody looks at go after a month, and come back when they are looked at', { skip }, async () => {
  const db = openDatabase(':memory:'), day = 24 * 3600e3;
  let time = 1000 * day;
  db.exec('PRAGMA foreign_keys = OFF');
  const put = db.prepare("INSERT INTO gif_files (id, user_id, hash, host, image, created_at) VALUES (?, 'me', ?, 'here', ?, 1)");
  for (const [i, id] of ['one', 'two', 'three'].entries()) put.run(id, id, await movingGif(4, { width: 960, seed: i + 1 }));
  const copies = createCopies({ db, now: () => time });
  const kept = () => db.prepare('SELECT gif_id FROM gif_tiles ORDER BY gif_id').all().map(row => row.gif_id);
  assert.equal(copies.gifTile('one', 'elsewhere'), null);
  assert.equal(copies.gifTile('one', 'here'), null); // not made yet: made now
  await until('its copy', () => copies.gifTile('one', 'here'));
  const one = await copies.gifTilePicture('one');
  assert.ok(await copies.gifTilePicture('two')); // or by whoever asks for it
  time += 20 * day;
  assert.ok(await copies.gifTilePicture('two'));
  time += 15 * day;
  assert.ok(await copies.gifTilePicture('three'));
  assert.deepEqual(kept(), ['three', 'two']);
  assert.deepEqual(await copies.gifTilePicture('one'), one);
  // Without sharp, or after a GIF is gone, there's none.
  db.prepare('DELETE FROM gif_tiles').run();
  assert.equal(await createCopies({ db, load: async () => null }).gifTilePicture('one'), null);
  db.prepare("DELETE FROM gif_files WHERE id = 'one'").run();
  assert.equal(await copies.gifTilePicture('one'), null);
  assert.deepEqual(kept(), []);
});

test('a long list of favourites only has a few of its GIFs made smaller at a time', { skip }, async () => {
  const db = openDatabase(':memory:'), big = await movingGif(4, { width: 960 });
  db.exec('PRAGMA foreign_keys = OFF');
  const ids = Array.from({ length: 10 }, (_, i) => `gif${i}`);
  for (const id of ids) db.prepare("INSERT INTO gif_files (id, user_id, hash, host, image, created_at) VALUES (?, 'me', ?, 'here', ?, 1)").run(id, id, big);
  const copies = createCopies({ db }), made = () => db.prepare('SELECT COUNT(*) AS n FROM gif_tiles').get().n;
  for (let i = 0; i < 2; i++) for (const id of ids) assert.equal(copies.gifTile(id, 'here'), null);
  // One asked for now goes after all that wait.
  await copies.gifTilePicture(ids.at(-1));
  assert.equal(made(), 5);
  // The next time the list is asked for, the next few.
  await until('the others', () => ids.filter(id => copies.gifTile(id, 'here')).length === 10);
});

test('while a GIF is made smaller, a profile picture’s still is only waited for by who fetches in pieces', { skip }, async () => {
  const db = openDatabase(':memory:'), big = await movingGif(4, { width: 960 }), avatar = await movingGif(4, { width: 96, height: 96 });
  db.exec('PRAGMA foreign_keys = OFF');
  db.prepare("INSERT INTO gif_files (id, user_id, hash, host, image, created_at) VALUES ('one', 'me', 'one', 'here', ?, 1)").run(big);
  for (const id of ['ana', 'ben']) db.prepare("INSERT INTO avatars VALUES (?, ?, 'image/gif', 1)").run(id, avatar);
  let go, begun;
  const held = new Promise(resolve => { go = resolve; }), began = new Promise(resolve => { begun = resolve; });
  // sharp, held up at the favourite.
  const slow = (...args) => {
    const real = sharp(...args), { metadata } = real;
    real.metadata = () => { begun(); return held.then(() => metadata.call(real)); };
    return real;
  };
  const copies = createCopies({ db, load: async () => slow }), kept = () => db.prepare('SELECT COUNT(*) AS n FROM avatar_stills').get().n;
  const tile = copies.gifTilePicture('one');
  await began;
  assert.equal(await copies.avatarStill('ana', 1), null);
  const patient = copies.avatarStill('ben', 1, { patient: true });
  assert.equal(kept(), 0);
  go();
  assert.ok(await patient);
  assert.ok(await tile);
  // Made all the same for who asks next.
  assert.equal(kept(), 2);
  assert.ok(await copies.avatarStill('ana', 1));
});

test('a favourite GIF’s small copy that can’t be written down is sent all the same', { skip }, async () => {
  const folder = mkdtempSync(join(tmpdir(), 'gifs-')), db = openDatabase(folder), other = new DatabaseSync(join(folder, 'destinova.db'));
  try {
    db.exec('PRAGMA foreign_keys = OFF');
    const put = db.prepare("INSERT INTO gif_files (id, user_id, hash, host, image, created_at) VALUES (?, 'me', ?, 'here', ?, 1)");
    for (const id of ['new', 'old']) put.run(id, id, await movingGif(4, { width: 960 }));
    db.exec("INSERT INTO gif_tiles (gif_id, used_at, width, height, image) VALUES ('old', 1, 960, 480, x'0102')");
    other.exec('BEGIN IMMEDIATE');
    const copies = createCopies({ db, log: { error() {} } });
    assert.equal((await copies.gifTilePicture('new')).type, 'image/webp');
    assert.deepEqual((await copies.gifTilePicture('old')).bytes, Buffer.from([1, 2]));
  } finally {
    other.close();
    db.close();
    rmSync(folder, { recursive: true });
  }
});
