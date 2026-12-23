// A moving invite card: each picture in it shows the right frame for the right time, whatever reads and draws them.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { canDrawCards, inviteCard, timeline } from '../invite-card.mjs';

const sharp = await import('sharp').then(m => m.default, () => null);
const skip = !(sharp && canDrawCards()) && 'sharp isn’t installed';

// A moving picture of plain colours, one for each frame, and the right half of it see-through if asked for.
const COLOURS = [[230, 30, 30], [30, 200, 30], [30, 30, 230], [230, 230, 30], [30, 220, 220], [220, 30, 220], [240, 240, 240]];
const colour = i => COLOURS[i % COLOURS.length];
async function moving(count, delay, { width = 120, height = 60, clear = false, format = 'gif' } = {}) {
  const data = Buffer.alloc(width * height * 4 * count);
  for (let at = 0; at < data.length; at += 4) {
    const pixel = at / 4, seen = !clear || pixel % width < width / 2;
    data.set([...colour(Math.floor(pixel / (width * height))), seen ? 255 : 0], at);
  }
  const delays = Array(count).fill(delay);
  const picture = sharp(data, { raw: { width, height: height * count, channels: 4, pageHeight: height } });
  return (format === 'gif' ? picture.gif({ delay: delays }) : picture.webp({ delay: delays, lossless: true })).toBuffer();
}
async function pixels(bytes) {
  const { data, info } = await sharp(bytes, { animated: true }).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  const { delay, pages = 1, format } = await sharp(bytes).metadata();
  const height = info.height / pages;
  return { width: info.width, height, pages, delay, format,
    at: (frame, x, y) => [...data.subarray(((frame * height + y) * info.width + x) * 4, ((frame * height + y) * info.width + x) * 4 + 4)],
    // Everything under the banner and right of the server's picture: the name, the counts and the button.
    still: frame => Buffer.concat(Array.from({ length: height - 190 }, (_, y) =>
      data.subarray(((frame * height + 190 + y) * info.width + 105) * 4, (frame * height + 191 + y) * info.width * 4))) };
}
const near = (seen, wanted, what) => assert.ok(seen.slice(0, 3).every((c, i) => Math.abs(c - wanted[i]) <= 40), `${what}: ${seen} for ${wanted}`);
const card = options => inviteCard({ name: 'Movers', members: 6, online: 3, button: { effect: 'glow' }, ...options });
const BACK = [0x19, 0x1B, 0x20];

for (const format of ['gif', 'webp']) {
  test(`a moving banner and server picture (${format}) each keep their own frames and speed`, { skip }, async () => {
    // 37 frames: read in more than one go.
    const { bytes, type } = await card({ banner: await moving(37, 50, { format }), icon: await moving(5, 130, { width: 80, height: 80, clear: true, format }) });
    assert.equal(type, 'image/gif');
    const drawn = await pixels(bytes);
    const track = (count, delay) => ({ pictures: Array(count).fill(0), delays: Array(count).fill(delay) });
    const times = timeline(track(37, 50), track(5, 130));
    assert.deepEqual(drawn.delay, times.delays);
    assert.deepEqual([drawn.width, drawn.pages, drawn.format], [600, times.delays.length, 'gif']);
    for (let frame = 0; frame < drawn.pages; frame++) {
      near(drawn.at(frame, 300, 100), colour(times.bannerAt[frame]), `banner in frame ${frame}`);
      near(drawn.at(frame, 40, 240), colour(times.iconAt[frame]), `picture in frame ${frame}`);
      near(drawn.at(frame, 80, 240), BACK, `see-through half of the picture in frame ${frame}`);
      near(drawn.at(frame, 22, 22), BACK, `the banner’s round corner in frame ${frame}`);
    }
    // What stands still does.
    for (const frame of [1, drawn.pages >> 1, drawn.pages - 1]) assert.ok(drawn.still(frame).equals(drawn.still(0)), `frame ${frame}`);
  });
}

test('a card too long to put together unpacked is the same', { skip }, async () => {
  const pictures = { banner: await moving(20, 40), icon: await moving(3, 70, { width: 60 }) };
  const whole = await card(pictures), packed = await card({ ...pictures, unpacked: 0 });
  assert.equal(whole.type, 'image/gif');
  assert.ok(whole.bytes.equals(packed.bytes));
});

test('a picture that can’t be read is left out, and still ones make a still card', { skip }, async () => {
  const still = await card({ banner: await moving(1, 0), icon: Buffer.from('GIF89a no picture') });
  assert.equal(still.type, 'image/png');
  const drawn = await pixels(still.bytes);
  assert.deepEqual([drawn.width, drawn.pages], [1200, 1]);
  near(drawn.at(0, 600, 200), colour(0), 'banner');
  // Next to a moving banner too: the server's letters show instead.
  const { type, bytes } = await card({ banner: await moving(2, 100), icon: Buffer.from('GIF89a no picture') });
  assert.equal(type, 'image/gif');
  assert.deepEqual((await pixels(bytes)).delay, [100, 100]);
});

test('kept cards take up to so much memory: past it the oldest go, except ones drawn just now', { skip }, async t => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.UTC(2026, 11, 1, 12) });
  const db = openDatabase(':memory:'), prepare = db.prepare.bind(db);
  let draws = 0; // drawing a card reads its server's banner
  db.prepare = sql => {
    const statement = prepare(sql);
    if (/SELECT image.*FROM group_banners/.test(sql)) {
      const get = statement.get.bind(statement);
      statement.get = (...args) => { draws++; return get(...args); };
    }
    return statement;
  };
  const banner = await moving(2, 100);
  const one = (await card({ name: 'Squad 1', members: 1, online: 1, banner, button: {} })).bytes.length;
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, cardBytes: one * 2.5 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const base = `http://127.0.0.1:${server.address().port}`;
  let token;
  const ask = async (method, path, body, type = 'application/json') => {
    const response = await fetch(base + path, { method, headers: { 'content-type': type, ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: Buffer.isBuffer(body) ? body : JSON.stringify(body) }) });
    assert.equal(response.status, 200, path);
    return response.json();
  };
  ({ token } = await ask('POST', '/api/signup', { email: 'a@example.com', username: 'ana', password: 'password123' }));
  const look = async code => {
    const before = draws, response = await fetch(`${base}/invite/${code}/card`);
    assert.equal(response.headers.get('content-type'), 'image/gif');
    await response.arrayBuffer();
    return draws > before ? 'drawn' : 'kept';
  };
  const codes = [];
  for (let i = 1; i <= 4; i++) {
    const { group } = await ask('POST', '/api/groups', { name: `Squad ${i}` });
    await ask('PUT', `/api/groups/${group.id}/banner`, banner, 'image/gif');
    codes.push(group.inviteCode);
  }
  const [a, b, c, d] = codes;
  for (const code of [a, b, c]) assert.equal(await look(code), 'drawn');
  // All three are over the limit, but too new to go.
  for (const code of [a, b, c]) assert.equal(await look(code), 'kept');
  t.mock.timers.tick(11 * 60e3);
  await ask('GET', '/api/me'); // still online, so the cards still say the same
  for (const code of [a, b, c]) assert.equal(await look(code), 'kept');
  assert.equal(await look(d), 'drawn');
  assert.equal(await look(c), 'kept'); // the newest two fit
  assert.equal(await look(d), 'kept');
  assert.equal(await look(a), 'drawn');
  assert.equal(await look(b), 'drawn');
});
