// Translating a message: Google's free endpoint first, MyMemory when Google refuses, answers kept and shared.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { createTranslate } from '../translate.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(translator) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, translator }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const r = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }) });
    return { status: r.status, body: await r.json() };
  };
  const token = (await api('POST', '/api/signup', { body: { email: 't@example.com', username: 'translator', password: 'password123' } })).body.token;
  return { server, api, token };
}

const googleAnswer = (parts, from) => ({ ok: true, json: async () => [parts.map(p => [p, 'x']), null, from] });

test('translates with Google, keeps the answer, and says when it was already in that language', async () => {
  const asked = [];
  const fetchImpl = async (url, options) => {
    asked.push({ url: String(url), body: options?.body });
    return String(options?.body).includes('Hello')
      ? googleAnswer(['Hello'], 'en')
      : googleAnswer(['Hello friends, ', 'let\'s play.'], 'es');
  };
  const { server, api, token } = await start(createTranslate({ fetchImpl }));
  try {
    const r = await api('POST', '/api/translate', { token, body: { text: 'Hola amigos, vamos a jugar.', to: 'en' } });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body, { text: 'Hello friends, let\'s play.', from: 'es', to: 'en', same: false });
    assert.match(asked[0].url, /translate\.googleapis\.com.*client=gtx.*tl=en/);
    assert.match(asked[0].body, /q=Hola/);
    await api('POST', '/api/translate', { token, body: { text: 'Hola amigos, vamos a jugar.', to: 'en' } });
    assert.equal(asked.length, 1);
    const same = await api('POST', '/api/translate', { token, body: { text: 'Hello', to: 'en-GB' } });
    assert.equal(same.body.same, true);
    assert.equal((await api('POST', '/api/translate', { body: { text: 'Hola', to: 'en' } })).status, 401);
  } finally { server.close(); }
});

test('falls back to MyMemory, and says so plainly when both refuse', async () => {
  let myMemoryOut = false;
  const fetchImpl = async url => {
    if (String(url).includes('googleapis')) return { ok: false, status: 429, json: async () => ({}) };
    return { ok: true, json: async () => myMemoryOut
      ? { responseStatus: 429, responseData: { translatedText: 'MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS' } }
      : { responseStatus: 200, responseData: { translatedText: 'Good morning', detectedLanguage: 'de-DE' } } };
  };
  const { server, api, token } = await start(createTranslate({ fetchImpl }));
  try {
    const r = await api('POST', '/api/translate', { token, body: { text: 'Guten Morgen', to: 'en' } });
    assert.deepEqual(r.body, { text: 'Good morning', from: 'de', to: 'en', same: false });
    myMemoryOut = true;
    const out = await api('POST', '/api/translate', { token, body: { text: 'Gute Nacht', to: 'en' } });
    assert.equal(out.status, 502);
    assert.match(out.body.error, /translate/);
  } finally { server.close(); }
});

test('refuses empty text, a bad language, and very long text', async () => {
  const { server, api, token } = await start(createTranslate({ fetchImpl: async () => { throw new Error('not called'); } }));
  try {
    assert.equal((await api('POST', '/api/translate', { token, body: { text: ' ', to: 'en' } })).status, 400);
    assert.equal((await api('POST', '/api/translate', { token, body: { text: 'Hola', to: '../x' } })).status, 400);
    assert.equal((await api('POST', '/api/translate', { token, body: { text: 'a'.repeat(2001), to: 'en' } })).status, 400);
  } finally { server.close(); }
});
