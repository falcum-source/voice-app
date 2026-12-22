// The GIF picker: GIPHY is searched with the server's key; without one the picker says GIFs aren't set up.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { createGifs } from '../gifs.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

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
