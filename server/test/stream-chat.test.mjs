import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ChatLines, createStreamChat, liveContinuation } from '../stream-chat.mjs';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const tw = (id, body) => `@color=#000000;display-name=Ada;id=${id} :ada!ada@ada.tmi.twitch.tv PRIVMSG #channel :${body}`;
const yt = { addChatItemAction: { item: { liveChatTextMessageRenderer: {
  id: 'm', authorExternalChannelId: '123', authorName: { simpleText: 'Kai' },
  message: { runs: [{ text: 'Hi ' }, { emoji: { emojiId: '👋' } }] },
} } } };
const options = { count: 6, seconds: 0, commands: false };

test('combined chat, command filter, deduplication, count and expiry', () => {
  const chat = new ChatLines();
  chat.twitch(tw('1', 'Hello'));
  chat.youtube([yt, yt]);
  chat.twitch(tw('2', '!uptime'));
  assert.deepEqual(chat.visible(options), [
    { source: 'TW', name: 'Ada', text: 'Hello', color: 0x696969 },
    { source: 'YT', name: 'Kai', text: 'Hi 👋', color: 0xff7373 },
  ]);
  assert.equal(chat.visible({ ...options, count: 1 })[0].name, 'Kai');
  assert.equal(chat.visible({ ...options, commands: true }).length, 3);
  assert.deepEqual(chat.visible({ ...options, seconds: 10 }, Date.now() + 11000), []);
  // Twitch's /me comes wrapped in a command of its own.
  chat.twitch(tw('3', '\x01ACTION waves at you\x01'));
  assert.equal(chat.visible({ ...options, count: 1 })[0].text, 'waves at you');
});

test('deletions, channel clears and bans are reflected in the next snapshot', () => {
  const chat = new ChatLines();
  chat.twitch(tw('1', 'one'));
  chat.twitch(tw('2', 'two'));
  chat.youtube([yt]);
  chat.twitch('@target-msg-id=1 :tmi.twitch.tv CLEARMSG #channel :one');
  assert.deepEqual(chat.visible(options).map(r => r.text), ['two', 'Hi 👋']);
  chat.twitch(':tmi.twitch.tv CLEARCHAT #channel :ada');
  assert.equal(chat.visible(options).length, 1);
  chat.youtube([{ markChatItemAsDeletedAction: { targetItemId: 'm' } }]);
  assert.deepEqual(chat.visible(options), []);
  chat.youtube([yt, { markChatItemsByAuthorAsDeletedAction: { externalChannelId: '123' } }]);
  assert.deepEqual(chat.visible(options), []);
});

test('only active YouTube chat continuations are used', () => {
  const html = isReplay => '<script>var ytInitialData = ' + JSON.stringify({
    contents: { twoColumnWatchNextResults: { conversationBar: { liveChatRenderer: {
      isReplay, continuations: [{ reloadContinuationData: { continuation: 'start' } }],
    } } } },
  }) + ';</script>';
  assert.equal(liveContinuation(html(false)), 'start');
  assert.equal(liveContinuation(html(true)), null);
  assert.equal(liveContinuation('offline'), null);
});

test('only signed-in users can open chat, tickets rotate and allow only reading', async t => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}) }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const base = `http://127.0.0.1:${server.address().port}/api/`;
  const post = (path, body, token) => fetch(base + path, { method: 'POST', body: JSON.stringify(body),
    headers: { 'content-type': 'application/json', authorization: 'Bearer ' + token } });
  const { token } = await (await post('signup', { username: 'streamer', email: 'stream@example.com', password: 'password123' })).json();
  const open = (key, twitch = 'demo') => post('me/stream-chat', { ...options, twitch }, key);
  assert.equal((await open('')).status, 401);
  assert.equal((await open(token, 'bad name')).status, 400);
  const old = (await (await open(token)).json()).ticket;
  const { ticket } = await (await open(token)).json();
  assert.ok(ticket && old && old !== ticket);
  const read = key => fetch(base + 'stream-chat', { headers: { 'x-stream-chat': key } });
  assert.equal((await read(old)).status, 404);
  assert.equal((await open(ticket)).status, 401);
  const sockets = [];
  class Socket {
    constructor(url) { this.url = url; this.sent = []; sockets.push(this); }
    send(text) { this.sent.push(text); }
    close() { this.onclose(); }
  }
  t.mock.property(globalThis, 'WebSocket', Socket);
  assert.deepEqual(await (await read(ticket)).json(), { rows: [] });
  const socket = sockets[0];
  socket.onopen();
  assert.ok(socket.sent.includes('JOIN #demo\r\n'));
  socket.onmessage({ data: tw('1', 'hello') + '\r\nPING :host\r\n' });
  assert.ok(socket.sent.includes('PONG :host\r\n'));
  assert.equal((await (await read(ticket)).json()).rows[0].text, 'hello');
  await open(token);
});

test('YouTube resolves a handle and uses its live continuation to fetch chat', async t => {
  const calls = [];
  const initial = { contents: { twoColumnWatchNextResults: { conversationBar: { liveChatRenderer: {
    continuations: [{ reloadContinuationData: { continuation: 'start' } }],
  } } } } };
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    calls.push([url, init]);
    if (calls.length === 1) return new Response(`"INNERTUBE_CLIENT_VERSION":"2.1"<script>var ytInitialData = ${JSON.stringify(initial)};</script>`);
    return Response.json({ continuationContents: { liveChatContinuation: {
      actions: [yt], continuations: [{ timedContinuationData: { continuation: 'next', timeoutMs: 3000 } }],
    } } });
  });
  const chat = createStreamChat();
  const ticket = chat.open('user', { ...options, youtube: '@demo' });
  assert.deepEqual(chat.read(ticket), []);
  await new Promise(resolve => setImmediate(resolve));
  chat.read(ticket);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(calls[0][0], 'https://www.youtube.com/@demo/live');
  assert.equal(JSON.parse(calls[1][1].body).continuation, 'start');
  assert.equal(chat.read(ticket)[0].text, 'Hi 👋');
  assert.equal(calls.length, 2);
});
