// End-to-end check of the browser version: two people sign up, one creates a group, the other joins with the
// invite code, both join the same voice room, and each must actually receive the other's audio.
// Needs: the server on BASE (default http://127.0.0.1:8090) with the web build, and LiveKit reachable from the browser.
// Run: node tests/voice-e2e.cjs
const { chromium } = require('playwright');
const BASE = process.env.BASE || 'http://127.0.0.1:8090';
const SHOTS = process.env.SHOTS || '';
// When the server writes its emails to a file (MAIL_OUTBOX_FILE), the test reads the sign-up codes from it.
const OUTBOX = process.env.MAIL_OUTBOX_FILE || '';
const stamp = Date.now().toString(36);

// Keep every WebRTC connection the page makes, so the test can read how much audio arrived.
const trackPeers = () => {
  const Original = window.RTCPeerConnection;
  window.__peers = [];
  window.RTCPeerConnection = function (...args) { const pc = new Original(...args); window.__peers.push(pc); return pc; };
  window.RTCPeerConnection.prototype = Original.prototype;
  Object.setPrototypeOf(window.RTCPeerConnection, Original);
};
const audioReceived = page => page.evaluate(async () => {
  let bytes = 0;
  for (const pc of window.__peers) for (const s of (await pc.getStats()).values()) if (s.type === 'inbound-rtp' && s.kind === 'audio') bytes += s.bytesReceived || 0;
  return bytes;
});

async function open(browser, wide) {
  const context = await browser.newContext({ viewport: wide ? { width: 1280, height: 800 } : { width: 400, height: 860 }, permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(trackPeers);
  page.on('pageerror', e => console.log('page error:', e.message));
  await page.goto(BASE);
  await page.waitForFunction(() => document.querySelector('flt-semantics-placeholder'), null, { timeout: 30000 });
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder').click());
  await page.waitForTimeout(500);
  return page;
}
const field = (page, label) => page.locator(`input[aria-label="${label}"]`);
// Flutter puts some labels in aria-label and some in text; look in both.
const find = (page, text) => page.locator(`[aria-label*="${text}"]`).or(page.getByText(text, { exact: false })).first();
const button = (page, name) => page.getByRole('button', { name, exact: false }).first();
async function type(page, label, value) {
  await field(page, label).click();
  await page.waitForTimeout(250);
  await page.keyboard.type(value, { delay: 25 });
}

async function signUp(page, name) {
  await button(page, 'New here? Create an account').click();
  await type(page, 'Email', `${name}@example.com`);
  await type(page, 'Username', name);
  await type(page, 'Password', 'password123');
  await page.getByRole('checkbox').first().click();
  await button(page, 'Create account').click();
  if (OUTBOX) {
    await find(page, 'Check your email').waitFor({ timeout: 15000 });
    const mails = require('fs').readFileSync(OUTBOX, 'utf8').trim().split('\n').map(line => JSON.parse(line));
    const code = mails.findLast(m => m.to === `${name}@example.com`).text.match(/Your code: (\d{6})/)[1];
    await page.waitForTimeout(400);
    await page.keyboard.type(code, { delay: 40 }); // the code box has focus already
    await button(page, 'Finish').click();
  }
  await find(page, 'No groups yet').waitFor({ timeout: 15000 }).catch(async e => { await page.screenshot({ path: (SHOTS || '/tmp') + '/signup-fail.png' }); console.log(await page.evaluate(() => document.querySelector('flt-semantics-host')?.innerText)); throw e; });
}
const token = page => page.evaluate(() => JSON.parse(localStorage.getItem('flutter.token')));

(async () => {
  const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  const failures = [];
  let a, b;
  const check = (ok, what) => { console.log((ok ? 'PASS ' : 'FAIL ') + what); if (!ok) failures.push(what); };
  try {
    a = await open(browser, true);
    b = await open(browser, false);
    const nameA = 'pc_' + stamp, nameB = 'phone_' + stamp;
    await signUp(a, nameA);
    await signUp(b, nameB);
    check(true, 'both people signed up in the browser');

    // A creates a group.
    await button(a, 'Create or join a group').click();
    await button(a, 'Create a new group').click();
    await type(a, 'Group name', 'Squad ' + stamp);
    await button(a, 'Create').click();
    await find(a, 'Lobby').waitFor();
    const groups = await (await fetch(BASE + '/api/groups', { headers: { authorization: 'Bearer ' + await token(a) } })).json();
    const group = await (await fetch(BASE + '/api/groups/' + groups.groups[0].id, { headers: { authorization: 'Bearer ' + await token(a) } })).json();
    const code = group.group.inviteCode;
    check(/^[A-Z0-9]{8}$/.test(code), 'group created with invite code ' + code);

    // B joins it with the code, from the phone-sized layout.
    await button(b, 'Create or join a group').click();
    await button(b, 'Join with an invite code').click();
    await type(b, 'Invite code', code);
    await button(b, 'Join').click();
    await find(b, 'Lobby').waitFor();
    check(true, 'second person joined with the invite code');

    // Both hop into the Lobby.
    await find(a, 'Lobby').click();
    await find(b, 'Lobby').click();
    await find(a, 'Voice connected').waitFor({ timeout: 20000 });
    await find(b, 'Voice connected').waitFor({ timeout: 20000 });
    check(true, 'both connected to voice');
    await a.waitForTimeout(6000);
    const [inA, inB] = [await audioReceived(a), await audioReceived(b)];
    check(inA > 2000, `PC browser received ${inA} bytes of the other person's audio`);
    check(inB > 2000, `phone browser received ${inB} bytes of the other person's audio`);
    check(await a.locator(`[aria-label*="${nameB}"]`).or(a.getByText(nameB)).count() > 0, 'PC sees the other person in the room');
    if (SHOTS) {
      await a.screenshot({ path: SHOTS + '/pc-in-voice.png' });
      await find(b, 'Voice connected').click();
      await b.waitForTimeout(800);
      await b.screenshot({ path: SHOTS + '/phone-in-voice.png' });
      await b.goBack().catch(() => {});
    }

    // Deafen on A: audio to A stops arriving.
    await button(a, 'Deafen').click();
    await a.waitForTimeout(2500);
    const before = await audioReceived(a);
    await a.waitForTimeout(3000);
    const after = await audioReceived(a);
    check(after - before < 1500, `deafened: only ${after - before} more bytes arrived in 3 s`);
    await button(a, 'Undeafen').click();

    // Leave: A disappears from B's room.
    await button(a, 'Leave voice').click();
    await b.waitForFunction(n => !document.body.innerText.includes(n) && !document.querySelector(`[aria-label*="${n}"]`), nameA, { timeout: 15000 }).then(() => check(true, 'leaving removes you from the room'), () => check(false, 'leaving removes you from the room'));
  } catch (error) {
    failures.push(String(error));
    console.log('ERROR', error.message.split('\n')[0]);
    if (SHOTS) for (const [n, p] of [['a', a], ['b', b]]) if (p) await p.screenshot({ path: `${SHOTS}/fail-${n}.png` }).catch(() => {});
  } finally {
    for (const p of [a, b]) {
      const t = p && await token(p).catch(() => null);
      if (t) await fetch(BASE + '/api/me', { method: 'DELETE', headers: { authorization: 'Bearer ' + t, 'content-type': 'application/json' }, body: JSON.stringify({ password: 'password123' }) }).catch(() => {});
    }
    await browser.close();
  }
  console.log(failures.length ? `\n${failures.length} check(s) failed` : '\nAll checks passed');
  process.exit(failures.length ? 1 : 0);
})();
