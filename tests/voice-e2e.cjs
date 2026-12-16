// Run against a local test server with the web build, LiveKit, and sign-up
// enabled. Set MAIL_OUTBOX_FILE if the server requires email verification.
// BASE=http://127.0.0.1:8090 node tests/voice-e2e.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { chromium } = require('playwright');
const BASE = new URL(process.env.BASE || 'http://127.0.0.1:8090').origin;
const SHOTS = process.env.SHOTS;
const OUTBOX = process.env.MAIL_OUTBOX_FILE;
const stamp = Date.now().toString(36);
const password = 'Browser-check-' + stamp;
const errors = [];
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const pass = message => console.log('PASS', message);

async function until(description, check, timeout = 20000) {
  const end = Date.now() + timeout;
  do {
    const value = await check();
    if (value) return value;
    await delay(250);
  } while (Date.now() < end);
  throw new Error('Timed out waiting for ' + description);
}

// Keep the real peer connections so we can measure actual incoming audio.
function trackPeers() {
  const Original = window.RTCPeerConnection;
  window.__peers = [];
  window.RTCPeerConnection = class extends Original {
    constructor(...args) {
      super(...args);
      window.__peers.push(this);
    }
  };
}
const audioReceived = page => page.evaluate(async () => {
  let bytes = 0;
  for (const pc of window.__peers) {
    for (const s of (await pc.getStats()).values()) {
      if (s.type === 'inbound-rtp' && s.kind === 'audio') bytes += s.bytesReceived || 0;
    }
  }
  return bytes;
});

async function open(browser, wide) {
  const context = await browser.newContext({
    viewport: wide ? { width: 1280, height: 800 } : { width: 390, height: 844 },
    permissions: ['microphone'],
  });
  const page = await context.newPage();
  page.setDefaultTimeout(15000);
  await page.addInitScript(trackPeers);
  page.on('pageerror', e => errors.push(e.message));
  await page.goto(BASE + '/app');
  await page.waitForFunction(() => document.querySelector('flt-semantics-placeholder'), null, { timeout: 45000 });
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder').click());
  return page;
}

const button = (page, name) => page.getByRole('button', { name, exact: true }).first();
const field = (page, name) => page.getByRole('textbox', { name }).first();
const label = (page, name) => page.getByText(name, { exact: true }).or(page.locator('[aria-label="' + name + '"]')).first();
// Use the session issued to each synthetic account by the test server.
// The app keeps its own copy encrypted and outside of localStorage.
const sessions = new WeakMap();
async function press(page, name) {
  await button(page, name).click();
  await page.waitForTimeout(300); // allow the Flutter route or dialog to settle
}
async function type(page, name, value) {
  await field(page, name).click();
  // Flutter creates the editing element after focus, and reuses it between fields.
  await page.waitForTimeout(350);
  await page.keyboard.press('Control+a');
  await page.keyboard.type(value, { delay: 25 });
}

async function signUp(page, name) {
  await page.bringToFront();
  const email = name + '@example.com';
  await press(page, 'New here? Create an account');
  await type(page, 'Email', email);
  await type(page, 'Name', name);
  await type(page, 'Password', password);
  await page.getByRole('checkbox').first().click();
  const response = page.waitForResponse(r => r.url() === BASE + '/api/signup');
  await press(page, 'Create account');
  let account = await (await response).json();
  assert.ok(!account.error, account.error);
  if (account.verify) {
    assert.ok(OUTBOX, 'Set MAIL_OUTBOX_FILE to the local test mail file');
    const mails = fs.readFileSync(OUTBOX, 'utf8').trim().split('\n').map(line => JSON.parse(line));
    const code = mails.findLast(m => m.to === email)?.text.match(/Your code: (\d{6})/)?.[1];
    assert.ok(code, 'No verification email received for this account');
    await type(page, '6-digit code', code);
    const verified = page.waitForResponse(r => r.url() === BASE + '/api/signup/verify');
    await press(page, 'Finish');
    account = await (await verified).json();
  }
  assert.ok(account.token, 'Sign-up did not issue a test session');
  sessions.set(page, account.token);
  await press(page, 'Skip');
  await page.getByRole('checkbox', { name: /follow these guidelines/ }).click();
  await press(page, 'Let’s go');
  await button(page, 'Create or join a server').waitFor();
  assert.equal(await page.evaluate(() => localStorage.getItem('flutter.token') == null), true);
}

async function api(page, path, init = {}) {
  const response = await fetch(BASE + '/api/' + path, {
    ...init,
    headers: { authorization: 'Bearer ' + sessions.get(page), 'content-type': 'application/json' },
    signal: AbortSignal.timeout(10000),
  });
  assert.ok(response.ok, path + ' failed with HTTP ' + response.status);
  return response.json();
}

async function joinVoice(page) {
  // A room managed by its owner has a nested settings button, so Flutter
  // represents the tile as a group rather than a single button.
  await label(page, 'Lobby').click({ force: true });
  await press(page, 'Join');
  await button(page, 'Leave voice').waitFor();
  await until('connected WebRTC transport', () =>
    page.evaluate(() => window.__peers.some(pc => pc.connectionState === 'connected')), 55000);
}

(async () => {
  if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
  const browser = await chromium.launch({
    executablePath: process.env.CHROME_EXECUTABLE || undefined,
    args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'],
  });
  let a, b;
  try {
    a = await open(browser, true);
    b = await open(browser, false);
    await signUp(a, 'pc_' + stamp);
    await signUp(b, 'phone_' + stamp);
    pass('Signed up and completed onboarding in both layouts');

    await press(a, 'Create or join a server');
    await press(a, /^Create my own\b/);
    await type(a, 'Server name', 'Squad ' + stamp);
    await press(a, 'Create');
    await label(a, 'Lobby').waitFor();
    const id = (await api(a, 'groups')).groups[0].id;
    const group = async page => (await api(page, 'groups/' + id)).group;
    const membersInVoice = async page => (await group(page)).rooms.find(room => room.name === 'Lobby').inVoice;
    const code = (await group(a)).inviteCode;
    assert.match(code, /^[A-Z0-9]{8}$/);
    pass('Created a server with an invite code');

    await press(b, 'Create or join a server');
    await press(b, /^Join a server\b/);
    await type(b, 'Invite link or code', code);
    await press(b, 'Join');
    await label(b, 'Lobby').waitFor();
    assert.equal((await group(b)).members.length, 2);
    pass('Joined from the phone layout');

    await Promise.all([joinVoice(a), joinVoice(b)]);
    await until('two people in Lobby', async () => (await membersInVoice(a)).length === 2);
    pass('Both people connected to the room');
    const audio = async page => until('incoming audio', async () => {
      const bytes = await audioReceived(page);
      return bytes > 2000 && bytes;
    });
    const [inA, inB] = await Promise.all([audio(a), audio(b)]);
    pass('Received audio in both directions (' + inA + ' and ' + inB + ' bytes)');
    if (SHOTS) {
      await a.screenshot({ path: SHOTS + '/pc-in-voice.png' });
      await b.screenshot({ path: SHOTS + '/phone-in-voice.png' });
    }

    await press(a, 'Deafen');
    await button(a, 'Undeafen').waitFor();
    await delay(2000); // allow in-flight packets and buffered audio to drain
    const before = await audioReceived(a);
    await delay(3000);
    const after = await audioReceived(a);
    assert.ok(after - before < 1500, 'Audio kept arriving while deafened');
    await press(a, 'Undeafen');
    await until('audio after undeafening', async () => await audioReceived(a) > after + 2000);
    pass('Deafening stopped audio and undeafening resumed it');

    await press(a, 'Leave voice');
    const remaining = (await api(b, 'me')).user.id;
    await until('only the phone still in voice', async () => {
      const people = await membersInVoice(b);
      return people.length === 1 && people[0].id === remaining;
    });
    await press(b, 'Leave voice');
    await until('an empty Lobby', async () => (await membersInVoice(b)).length === 0);
    pass('Both departures were reflected in the room');
    assert.deepEqual(errors, [], 'Uncaught browser errors: ' + errors.join(', '));
  } catch (error) {
    if (SHOTS) {
      for (const [name, page] of [['a', a], ['b', b]]) {
        if (page) await page.screenshot({ path: SHOTS + '/fail-' + name + '.png' }).catch(() => {});
      }
    }
    throw error;
  } finally {
    for (const page of [b, a]) {
      if (!page || !sessions.has(page)) continue;
      await api(page, 'me', { method: 'DELETE', body: JSON.stringify({ password }) }).catch(error => {
        console.error('Test account cleanup failed:', error.message);
        process.exitCode = 1;
      });
    }
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
