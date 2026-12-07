// Link cards: read from a small local website (private addresses allowed only in this test), and refused for
// private addresses by default.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { createLinks, youTubeId } from '../links.mjs';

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
