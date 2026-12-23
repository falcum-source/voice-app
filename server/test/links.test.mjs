import https from 'node:https';
import { Readable } from 'node:stream';
// Link cards: read from a small local website (private addresses allowed only in this test), and refused for
// private addresses by default.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { createLinks, gifPage, youTubeId } from '../links.mjs';

const PNG = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000' + '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082', 'hex');
let site, siteUrl, open, strict, token, strictToken;

async function start(app) {
  const server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  return { server, base: `http://127.0.0.1:${server.address().port}` };
}
async function login(base) {
  const r = await fetch(base + '/api/signup', { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: 'l@example.com', username: 'linker', password: 'password123' }) });
  return (await r.json()).token;
}
const get = (base, path, t) => fetch(base + path, { headers: { authorization: 'Bearer ' + t } });

before(async () => {
  site = createServer((req, res) => {
    if (req.url === '/page') {
      res.setHeader('content-type', 'text/html; charset=utf-8');
      return res.end(`<html><head><title>Fallback</title>
        <meta property="og:title" content="Game night &amp; more">
        <meta property="og:description" content="Join   us
          tonight">
        <meta name="twitter:card" content="summary_large_image">
        <meta property="og:image" content="/pic.png"><link rel="icon" href="/pic.png"></head><body>hi</body></html>`);
    }
    if (req.url === '/logo') {
      res.setHeader('content-type', 'text/html; charset=utf-8');
      return res.end(`<html><head><meta property="og:title" content="An app">
        <meta property="og:image" content="/pic.png"><meta property="og:image:width" content="512">
        <meta property="og:image:height" content="512"><meta name="twitter:card" content="summary"></head></html>`);
    }
    if (req.url === '/view/cat-gif-123') {
      res.setHeader('content-type', 'text/html; charset=utf-8');
      return res.end(`<html><head><meta property="og:title" content="Cat GIF"><meta property="og:image" content="/cat.gif"></head></html>`);
    }
    if (req.url === '/moved') { res.statusCode = 302; res.setHeader('location', '/page'); return res.end(); }
    if (req.url === '/pic.png') { res.setHeader('content-type', 'image/png'); return res.end(PNG); }
    res.statusCode = 404; res.end();
  });
  site.listen(0);
  await new Promise(resolve => site.once('listening', resolve));
  siteUrl = `http://127.0.0.1:${site.address().port}`;
  const links = createLinks({ allowPrivate: true });
  open = await start(createApp({ db: openDatabase(':memory:'), liveKit: null, links, attemptsPerMinute: 1000 }));
  strict = await start(createApp({ db: openDatabase(':memory:'), liveKit: null, attemptsPerMinute: 1000 }));
  token = await login(open.base);
  strictToken = await login(strict.base);
});
after(() => { site.close(); open.server.close(); strict.server.close(); });

test('a link gets a card with its title, description and picture, through redirects', async () => {
  const r = await get(open.base, '/api/links/preview?url=' + encodeURIComponent(siteUrl + '/moved'), token);
  const { preview } = await r.json();
  assert.equal(preview.title, 'Game night & more');
  assert.equal(preview.description, 'Join us tonight');
  assert.equal(preview.large, true);
  assert.equal(preview.brand, null);
  assert.match(preview.image, /^\/api\/links\/image\?u=/);
  // The picture comes through the server.
  const picture = await get(open.base, preview.image, token);
  assert.equal(picture.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await picture.arrayBuffer()), PNG);
  // Real cards only fetch the usual web ports.
  await assert.rejects(createLinks().checkUrl('https://example.com:22/'), /port/);
});

test('YouTube addresses of every kind find the video', () => {
  for (const url of ['https://youtu.be/vt4P-5d0vzo', 'https://www.youtube.com/watch?v=vt4P-5d0vzo&t=10',
    'https://youtube.com/shorts/vt4P-5d0vzo', 'https://m.youtube.com/watch?v=vt4P-5d0vzo', 'https://www.youtube.com/live/vt4P-5d0vzo']) {
    assert.equal(youTubeId(url), 'vt4P-5d0vzo', url);
  }
  assert.equal(youTubeId('https://www.youtube.com/@mcfeetish'), null);
});

test('cards are only for signed-in people, and never for addresses inside a private network', async () => {
  assert.equal((await fetch(strict.base + '/api/links/preview?url=' + encodeURIComponent('https://example.com'))).status, 401);
  for (const url of ['http://127.0.0.1/', 'http://localhost:8080/', 'http://169.254.169.254/latest/meta-data/', 'http://10.0.0.1/',
    'http://[::1]/', 'http://192.168.1.1/', 'file:///etc/passwd']) {
    const r = await get(strict.base, '/api/links/preview?url=' + encodeURIComponent(url), strictToken);
    const body = await r.json();
    assert.ok(r.status === 400 || body.preview === null, url);
  }
  // A picture address has to be one the server handed out.
  const r = await get(strict.base, '/api/links/image?u=' + encodeURIComponent('http://127.0.0.1/x.png') + '&s=forged', strictToken);
  assert.equal(r.status, 404);
});

test('a page asking for a small card, with a square logo, gets its picture small beside the words', async () => {
  const r = await get(open.base, '/api/links/preview?url=' + encodeURIComponent(siteUrl + '/logo'), token);
  const { preview } = await r.json();
  assert.equal(preview.title, 'An app');
  assert.ok(preview.image);
  assert.equal(preview.large, false);
});

test('GIF links show as the GIF: GIPHY and Tenor pages too', async () => {
  assert.deepEqual(gifPage('https://giphy.com/gifs/cat-funny-JIX9t2j0ZTN9S'), { giphy: 'JIX9t2j0ZTN9S' });
  assert.deepEqual(gifPage('https://giphy.com/gifs/JIX9t2j0ZTN9S'), { giphy: 'JIX9t2j0ZTN9S' });
  assert.equal(gifPage('https://tenor.com/view/cat-gif-25674345'), 'page');
  assert.equal(gifPage('https://tenor.com/en-GB/view/cat-gif-25674345'), 'page');
  assert.deepEqual(gifPage('https://media2.giphy.com/media/v1.Y2lkPTc5MGI3NjEx/JIX9t2j0ZTN9S/giphy.gif?cid=abc&rid=giphy.gif&ct=g'), { giphy: 'JIX9t2j0ZTN9S' });
  assert.deepEqual(gifPage('https://media.giphy.com/media/JIX9t2j0ZTN9S/giphy.webp'), { giphy: 'JIX9t2j0ZTN9S' });
  assert.deepEqual(gifPage('https://i.giphy.com/JIX9t2j0ZTN9S.gif'), { giphy: 'JIX9t2j0ZTN9S' });
  assert.equal(gifPage('https://tenor.com/search/cat'), null);
  assert.equal(gifPage('https://example.com/view/cat'), null);
  const links = createLinks({ allowPrivate: true });
  const giphy = await links.preview('https://giphy.com/gifs/cat-JIX9t2j0ZTN9S');
  assert.equal(giphy.imageOnly, true);
  assert.equal(giphy.image, 'https://i.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif');
  // A page that isn't Tenor's keeps its card, even with a GIF for its picture.
  const page = await links.preview(siteUrl + '/view/cat-gif-123');
  assert.equal(page.imageOnly, false);
  assert.equal(page.title, 'Cat GIF');
});

test('oversized GIPHY originals fall back to a cached smaller animation', async t => {
  const requests = [];
  const small = Buffer.from('GIF89a');
  t.mock.method(https, 'request', (url, options, done) => {
    requests.push(url.href);
    const res = Readable.from([requests.length === 1 ? Buffer.alloc(6 * 1024 * 1024 + 1) : small]);
    res.statusCode = 200;
    res.headers = { 'content-type': 'image/gif' };
    return { on() {}, end() { done(res); } };
  });
  const r = await get(open.base, '/api/links/preview?url=https://giphy.com/gifs/cat-JIX9t2j0ZTN9S', token);
  const { preview } = await r.json();
  for (let i = 0; i < 2; i++) {
    const image = await get(open.base, preview.image, token);
    assert.deepEqual(Buffer.from(await image.arrayBuffer()), small);
  }
  assert.deepEqual(requests, [
    'https://i.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif',
    'https://media.giphy.com/media/JIX9t2j0ZTN9S/200w.gif',
  ]);
});

test('a GIF in pieces counts as one picture, not one for every piece', async () => {
  // What the app asks for on a network that cuts connections (see pieces.mjs): 700 pieces are far past the 600
  // pictures a minute.
  const { preview } = await (await get(open.base, '/api/links/preview?url=' + encodeURIComponent(siteUrl + '/pic.png'), token)).json();
  const piece = range => fetch(open.base + preview.image, { headers: { authorization: 'Bearer ' + token, range } });
  const first = await piece('bytes=0-9');
  assert.equal(first.status, 206);
  assert.equal(first.headers.get('content-range'), `bytes 0-9/${PNG.length}`);
  const seen = new Set();
  for (let i = 0; i < 700; i += 50) {
    for (const r of await Promise.all(Array.from({ length: 50 }, () => piece('bytes=10-19')))) {
      seen.add(r.status);
      await r.arrayBuffer();
    }
  }
  assert.deepEqual([...seen], [206]);
});

test('a GIF whose site didn’t answer is fetched again seconds later, one that is gone minutes later', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  let status = 503, requests = 0;
  t.mock.method(https, 'request', (url, options, done) => {
    requests++;
    const res = Readable.from([Buffer.from('GIF89a')]);
    res.statusCode = status;
    res.headers = { 'content-type': 'image/gif' };
    return { on() {}, end() { done(res); } };
  });
  const app = await start(createApp({ db: openDatabase(':memory:'), liveKit: null, attemptsPerMinute: 1000,
    links: createLinks({ resolve: async () => [{ address: '151.101.1.1', family: 4 }] }) }));
  try {
    const signedIn = await login(app.base);
    const picture = async id => {
      const { preview } = await (await get(app.base, `/api/links/preview?url=https://giphy.com/gifs/cat-${id}`, signedIn)).json();
      const r = await get(app.base, preview.image, signedIn);
      await r.arrayBuffer();
      return r.status;
    };
    assert.equal(await picture('JIX9t2j0ZTN9S'), 404);
    status = 200;
    const asked = requests;
    assert.equal(await picture('JIX9t2j0ZTN9S'), 404); // not at once
    assert.equal(requests, asked);
    t.mock.timers.tick(6e3);
    assert.equal(await picture('JIX9t2j0ZTN9S'), 200);
    status = 404;
    assert.equal(await picture('3o7aD2saalBwwftBIY'), 404);
    status = 200;
    t.mock.timers.tick(6e3);
    assert.equal(await picture('3o7aD2saalBwwftBIY'), 404);
    t.mock.timers.tick(120e3);
    assert.equal(await picture('3o7aD2saalBwwftBIY'), 200);
  } finally { app.server.close(); }
});

test('a GIPHY link gets its card without looking anything up', async () => {
  const links = createLinks({ resolve: async () => { throw new Error('no DNS'); } });
  assert.equal((await links.preview('https://media4.giphy.com/media/v1.Y2lkPTc5MGI3NjEx/JIX9t2j0ZTN9S/giphy.gif')).imageOnly, true);
  assert.equal(await links.preview('https://example.com/'), null);
});
