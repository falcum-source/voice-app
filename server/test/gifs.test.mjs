// The GIF picker: GIPHY is searched with the server's key; without one the picker says GIFs aren't set up.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { createGifs } from '../gifs.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(gifs) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, gifs }).listen(0);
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
