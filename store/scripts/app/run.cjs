const { chromium } = require('playwright');
const http = require('http'), fs = require('fs');
const { u } = require('./seed-out.json'); const ids = require('./ids.json');
const BASE = 'http://127.0.0.1:8090';
const W = 1440, H = 810, DSF = 3840 / 1440;
const api = (n, method, path, body) => fetch(BASE + path, { method, headers: { authorization: 'Bearer ' + u[n].tok, 'content-type': 'application/json' }, body: body && JSON.stringify(body) }).then(r => r.json());
const srv = http.createServer((q, s) => { const f = q.url.slice(1).split('?')[0] || 'bot.html'; s.end(fs.readFileSync(f)); }).listen(8099);
(async () => {
  const b = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  // Bots in voice
  for (const [n, room] of [['Sam', ids.lobby], ['Jade', ids.lobby], ['Kai', ids.lobby], ['Nova', ids.ranked]]) {
    const t = await api(n, 'POST', `/api/rooms/${room}/token`, {});
    const pg = await (await b.newContext({ permissions: ['microphone'] })).newPage();
    await pg.goto('http://127.0.0.1:8099/bot.html');
    await pg.evaluate(async ([url, token]) => { const r = new LivekitClient.Room(); await r.connect(url, token); await r.localParticipant.setMicrophoneEnabled(true); window.r = r; }, [t.url, t.token]);
  }
  // Presence: statuses and what they're playing; keep everyone "seen".
  const acts = { Sam: 'Skyline Rush', Jade: 'Skyline Rush', Kai: 'Skyline Rush', Max: 'Hollow Front', Nova: 'Skyline Rush' };
  const keep = async () => { for (const n of ['Sam', 'Jade', 'Max', 'Nova', 'Kai']) { await api(n, 'GET', '/api/groups'); if (acts[n]) await api(n, 'PUT', '/api/me/activity', { name: acts[n], since: Date.now() - (20 + n.length * 7) * 60e3 }); } };
  await api('Max', 'PUT', '/api/me/status', { status: 'dnd' });
  await keep(); const iv = setInterval(keep, 20000);
  const ctx = await b.newContext({ viewport: { width: W, height: H }, deviceScaleFactor: DSF, permissions: ['microphone'] });
  const p = await ctx.newPage();
  await p.goto(BASE + '/app');
  await p.waitForFunction(() => document.querySelector('flt-semantics-placeholder'), null, { timeout: 60000 });
  await p.evaluate(() => document.querySelector('flt-semantics-placeholder').click());
  await p.waitForTimeout(1500);
  const f = l => p.locator(`input[aria-label="${l}"]`);
  await f('Email or name#number').click(); await p.waitForTimeout(400); await p.keyboard.type('alex@example.com', { delay: 40 });
  await f('Password').click(); await p.waitForTimeout(400); await p.keyboard.type('password123', { delay: 40 });
  await p.keyboard.press('Enter');
  await p.waitForTimeout(5000);
  await p.mouse.click(1420, 22); // closes the browser-only download bar
  await p.mouse.move(W - 5, H / 2);
  await p.waitForTimeout(4000);
  await p.screenshot({ path: 'shot-chat.png' });
  await p.mouse.click(138, 309);
  await p.waitForTimeout(1500); await p.mouse.click(853, 471);
  await p.waitForTimeout(8000);
  await p.mouse.move(W - 5, H / 2);
  await p.screenshot({ path: 'shot-call.png' });
  fs.writeFileSync('labels.txt', (await p.locator('[aria-label]').evaluateAll(es => es.map(e => e.getAttribute('aria-label')))).join(' | '));
  clearInterval(iv); srv.close(); await b.close();
})();
