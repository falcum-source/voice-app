// The page Twitch sends the phone back to after signing in: it hands the sign-in to the app.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

test('the Twitch sign-in page hands the sign-in to the app', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}) }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  servers.push(server);
  const res = await fetch(`http://127.0.0.1:${server.address().port}/twitch-auth`);
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /html/);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.match(await res.text(), /destinova-twitch:\/\/auth\?/);
});

async function start(options) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), ...options }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  servers.push(server);
  return `http://127.0.0.1:${server.address().port}`;
}

test('Streamlabs sign-in without the secret set up says so to the app', async () => {
  const base = await start({});
  const page = await (await fetch(`${base}/streamlabs-auth?code=abc&state=s1`)).text();
  assert.match(page, /destinova-streamlabs:\/\/auth\?error=not_set_up&state=s1/);
});

test('Streamlabs sign-in swaps the code for the socket token and hands it to the app', async () => {
  const calls = [];
  const fakeFetch = async (url, init = {}) => {
    calls.push({ url, init });
    if (!url.includes('/socket/')) return new Response(JSON.stringify({ access_token: 'acc' }), { status: 200 });
    return new Response(JSON.stringify({ socket_token: 'sock<en' }), { status: 200 });
  };
  const base = await start({ streamlabs: { secret: 'shh', fetch: fakeFetch } });
  const page = await (await fetch(`${base}/streamlabs-auth?code=abc&state=s2`)).text();
  assert.match(page, /socket_token=sock%3Cen&state=s2/);
  assert.doesNotMatch(page, /shh|acc/);
  const body = JSON.parse(calls[0].init.body);
  assert.equal(body.client_secret, 'shh');
  assert.equal(body.code, 'abc');
  assert.equal(calls[1].init.headers.authorization, 'Bearer acc');
});

test('Streamlabs sign-in passes on a refusal', async () => {
  const base = await start({ streamlabs: { secret: 'shh', fetch: async () => new Response('{}', { status: 400 }) } });
  const page = await (await fetch(`${base}/streamlabs-auth?code=abc&state=s3`)).text();
  assert.match(page, /error=token&state=s3/);
});
