// Copies of pictures at what the apps show of them (picture-copies.mjs): the same picture, behind the same checks as the
// picture itself, and gone with it.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { crc32 } from 'node:zlib';
import { createApp } from '../app.mjs';
import { createCopies } from '../picture-copies.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const sharp = await import('sharp').then(m => m.default, () => null);
const skip = !sharp && 'sharp isn’t installed';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const call = (method, path, token, body, headers = {}) => fetch(base + path, { method,
  headers: { ...(token && { authorization: 'Bearer ' + token }), ...(body && { 'content-type': Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json' }), ...headers },
  ...(body && { body: Buffer.isBuffer(body) ? body : JSON.stringify(body) }) });
const bytesOf = async response => Buffer.from(await response.arrayBuffer());
const pixels = (bytes, options) => sharp(bytes, options).ensureAlpha().raw().toBuffer();
async function person(username) {
  const { token, user } = await (await call('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' })).json();
  return { token, username: user.username, id: user.id };
}
/// The bytes at `path` fetched like the app does on a network that cuts connections.
async function inPieces(path, token, step = 8000) {
  const parts = [];
  let total = Infinity, etag;
  for (let at = 0; at < total; at += step) {
    const response = await call('GET', path, token, null, { range: `bytes=${at}-${at + step - 1}` });
    assert.equal(response.status, 206);
    const size = Number(response.headers.get('content-range').split('/')[1]);
    if (at) assert.deepEqual([size, response.headers.get('etag')], [total, etag]);
    total = size;
    etag = response.headers.get('etag');
    parts.push(await bytesOf(response));
  }
  return Buffer.concat(parts);
}
/// A moving picture of `count` frames of coloured noise (`seed` makes it another one), see-through at its left edge.
async function gif(count, { width = 96, height = 64, seed = 1 } = {}) {
  const data = Buffer.alloc(width * height * count * 4);
  for (let i = 0; i < data.length; i += 4) {
    const x = (i / 4) % width;
    data.set([(i * seed) % 7 * 36, (i * 3 * seed) % 11 * 20, x, x < 8 ? 0 : 255], i);
  }
  return sharp(data, { raw: { width, height: height * count, channels: 4, pageHeight: height } })
    .gif({ delay: Array(count).fill(80), effort: 1 }).toBuffer();
}
/// What `ask` gives of copies of what `fill` put in a database another program is writing to, as in a live update.
async function whileWritten(fill, ask) {
  const folder = mkdtempSync(join(tmpdir(), 'copies-')), db = openDatabase(folder);
  const other = new DatabaseSync(join(folder, 'destinova.db'));
  try {
    db.exec('PRAGMA foreign_keys = OFF');
    fill(db);
    other.exec('BEGIN IMMEDIATE');
    return await ask(createCopies({ db, log: { error() {} } }));
  } finally {
    other.close();
    db.close();
    rmSync(folder, { recursive: true });
  }
}
const pause = () => new Promise(resolve => setTimeout(resolve, 5)); // pictures are told apart by when they were set

test('a moving profile picture comes as its first frame when only that is asked for', { skip }, async () => {
  const [ana, ben] = [await person('stillana'), await person('stillben')];
  const path = '/api/avatars/' + encodeURIComponent(ana.username);
  const moving = await gif(6);
  assert.equal((await call('PUT', '/api/me/avatar', ana.token, moving)).status, 200);
  const whole = await call('GET', path, ben.token), still = await call('GET', path + '?still=1', ben.token);
  // Apps that don't ask get what they always did.
  assert.deepEqual([whole.headers.get('content-type'), whole.headers.get('x-moving')], ['image/gif', null]);
  assert.deepEqual(await bytesOf(whole), moving);
  assert.deepEqual([still.status, still.headers.get('content-type'), still.headers.get('x-moving'), still.headers.get('cache-control')],
    [200, 'image/png', '1', 'private, no-cache']);
  // One version for both, so the apps' check of whose pictures changed covers either.
  assert.equal(still.headers.get('etag'), whole.headers.get('etag'));
  const frame = await bytesOf(still), size = await sharp(frame).metadata();
  assert.deepEqual([size.format, size.width, size.height, size.pages], ['png', 96, 64, undefined]);
  assert.deepEqual(await pixels(frame), await pixels(moving, { page: 0, pages: 1 }));
  assert.ok(frame.length < moving.length / 3);
  assert.deepEqual(await inPieces(path + '?still=1', ben.token), frame);
  assert.equal((await call('GET', path + '?still=1', ben.token, null, { 'if-none-match': still.headers.get('etag') })).status, 304);
  assert.equal((await call('GET', path + '?still=1')).status, 401);

  // Another picture: its own still, and nothing left of the one before. Anything that isn't a GIF is sent as it is.
  await pause();
  const other = await gif(5, { seed: 5 });
  assert.equal((await call('PUT', '/api/me/avatar', ana.token, other)).status, 200);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills').get().n, 0);
  assert.deepEqual(await pixels(await bytesOf(await call('GET', path + '?still=1', ben.token))), await pixels(other, { page: 0, pages: 1 }));
  await pause();
  const movingWebp = await sharp(moving, { animated: true }).webp({ lossless: true }).toBuffer();
  for (const bytes of [frame, movingWebp]) {
    assert.equal((await call('PUT', '/api/me/avatar', ana.token, bytes)).status, 200);
    const answer = await call('GET', path + '?still=1', ben.token);
    assert.equal(answer.headers.get('x-moving'), null);
    assert.deepEqual(await bytesOf(answer), bytes);
    await pause();
  }
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills').get().n, 0);
});

test('a still goes with the picture it is from: taken away, blocked, or its owner gone', { skip }, async () => {
  const [cat, dan] = [await person('stillcat'), await person('stilldan')];
  const path = '/api/avatars/' + encodeURIComponent(cat.username) + '?still=1';
  const kept = () => db.prepare('SELECT COUNT(*) AS n FROM avatar_stills WHERE user_id = ?').get(cat.id).n;
  const put = async bytes => {
    await pause();
    assert.equal((await call('PUT', '/api/me/avatar', cat.token, bytes)).status, 200);
    assert.equal((await call('GET', path, dan.token)).status, 200);
    assert.equal(kept(), 1);
  };
  const moving = await gif(4);
  await put(moving);
  assert.equal((await call('DELETE', '/api/me/avatar', cat.token)).status, 200);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);

  // A saved look put back shows its own still again.
  await put(moving);
  const { save } = await (await call('POST', '/api/me/profile-saves', cat.token)).json();
  await put(await gif(4, { seed: 9 }));
  assert.equal((await call('POST', `/api/me/profile-saves/${save.id}/use`, cat.token)).status, 200);
  assert.deepEqual(await pixels(await bytesOf(await call('GET', path, dan.token))), await pixels(moving, { page: 0, pages: 1 }));

  // As moderation.mjs takes a blocked one off the account.
  db.prepare('DELETE FROM avatars WHERE user_id = ?').run(cat.id);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);

  await put(await gif(4, { seed: 3 }));
  db.prepare('DELETE FROM users WHERE id = ?').run(cat.id);
  assert.deepEqual([(await call('GET', path, dan.token)).status, kept()], [404, 0]);
});

test('a picture changed or taken away while its still is made is not sent any more', { skip }, async () => {
  const eve = await person('stilleve');
  const path = '/api/avatars/' + encodeURIComponent(eve.username) + '?still=1';
  const [first, second] = [await gif(3), await gif(3, { seed: 11 })];
  assert.equal((await call('PUT', '/api/me/avatar', eve.token, first)).status, 200);
  await pause();
  // A copier of its own, held up at the moment it starts.
  let go;
  const held = new Promise(resolve => { go = resolve; });
  const copies = createCopies({ db, load: () => held.then(() => sharp) });
  const at = () => db.prepare('SELECT updated_at FROM avatars WHERE user_id = ?').get(eve.id)?.updated_at;
  const before = at(), made = copies.avatarStill(eve.id, before);
  assert.equal((await call('PUT', '/api/me/avatar', eve.token, second)).status, 200);
  go();
  assert.equal(await made, null);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM avatar_stills WHERE user_id = ?').get(eve.id).n, 0);
  const now = await copies.avatarStill(eve.id, at());
  assert.deepEqual(await pixels(now), await pixels(second, { page: 0, pages: 1 }));
  assert.deepEqual(await bytesOf(await call('GET', path, eve.token)), now);
});

test('a moving picture whose first frame leaves some of it empty is sent itself', { skip }, async () => {
  const gus = await person('stillgus');
  const wider = await gif(4);
  wider.writeUInt16LE(120, 6); // the apps leave the rest see-through, a still would have it black
  assert.equal((await call('PUT', '/api/me/avatar', gus.token, wider)).status, 200);
  const answer = await call('GET', '/api/avatars/' + encodeURIComponent(gus.username) + '?still=1', gus.token);
  assert.deepEqual([answer.headers.get('content-type'), answer.headers.get('x-moving')], ['image/gif', null]);
  assert.deepEqual(await bytesOf(answer), wider);
});

test('a still that can’t be written down is sent all the same', { skip }, async () => {
  const moving = await gif(4);
  const still = await whileWritten(db => db.prepare("INSERT INTO avatars VALUES ('ana', ?, 'image/gif', 1)").run(moving), copies => copies.avatarStill('ana', 1));
  assert.deepEqual(await pixels(still), await pixels(moving, { page: 0, pages: 1 }));
});

test('without sharp, or with a picture it can’t read, the picture itself is sent', async () => {
  const fay = await person('stillfay');
  const path = '/api/avatars/' + encodeURIComponent(fay.username) + '?still=1';
  const odd = Buffer.concat([Buffer.from('GIF89a', 'latin1'), Buffer.alloc(9000, 7)]);
  assert.equal((await call('PUT', '/api/me/avatar', fay.token, odd)).status, 200);
  const at = db.prepare('SELECT updated_at FROM avatars WHERE user_id = ?').get(fay.id).updated_at;
  let loaded = 0;
  const without = createCopies({ db, load: async () => { loaded++; return null; } });
  assert.equal(await without.avatarStill(fay.id, at), null);
  assert.equal(loaded, 1);
  for (let i = 0; i < 2; i++) {
    const answer = await call('GET', path, fay.token);
    assert.deepEqual([answer.status, answer.headers.get('content-type'), answer.headers.get('x-moving')], [200, 'image/gif', null]);
    assert.deepEqual(await bytesOf(answer), odd);
  }
  assert.deepEqual(await inPieces(path, fay.token), odd);
  // Tried once, not at every request.
  if (sharp) assert.equal(db.prepare('SELECT image FROM avatar_stills WHERE user_id = ?').get(fay.id).image, null);
});

// ---------- Pictures in chats, as wide as they're shown ----------

const BIG = 500_000; // bytes a piece: the apps' are smaller, but these pictures are big

/// A picture with detail everywhere (a photo or a screenshot of `seed`), `alpha`: see-through at its left edge.
function detailed(width, height, { seed = 1, alpha = false } = {}) {
  const channels = alpha ? 4 : 3, data = Buffer.alloc(width * height * channels);
  let noise = seed;
  for (let y = 0, i = 0; y < height; y++) {
    for (let x = 0; x < width; x++, i += channels) {
      noise = Math.imul(noise, 1103515245) + 12345 & 0x7fffffff;
      data.set([x * 255 / width, y * 255 / height, noise >> 16 & 31, ...alpha ? [x < 9 ? 0 : 255] : []], i);
    }
  }
  return sharp(data, { raw: { width, height, channels } });
}
async function chatOf(...people) {
  const [owner, ...others] = people;
  const { group } = await (await call('POST', '/api/groups', owner.token, { name: 'Pictures' })).json();
  for (const who of others) await call('POST', '/api/groups/join', who.token, { code: group.inviteCode });
  return { id: group.id, channel: (await (await call('GET', `/api/groups/${group.id}`, owner.token)).json()).group.channels[0].id };
}
async function send(who, channel, bytes, what = 'pictures?width=1&height=1') {
  const upload = await call('POST', `/api/channels/${channel}/${what}`, who.token, bytes);
  assert.equal(upload.status, 200);
  const { picture, file } = await upload.json();
  const message = await call('POST', `/api/channels/${channel}/messages`, who.token, { text: '', pictureId: (picture ?? file).id });
  assert.equal(message.status, 200);
  return { id: (picture ?? file).id, message: (await message.json()).message };
}
const sizes = id => db.prepare('SELECT w, type, size FROM picture_sizes WHERE picture_id = ? ORDER BY w').all(id).map(row => ({ ...row }));
/// The picture at `w`, asked for until it's a copy (the first one to ask may get the picture itself).
async function copyOf(id, w, token) {
  for (let i = 0; ; i++) {
    const answer = await call('GET', `/api/pictures/${id}?w=${w}`, token);
    assert.equal(answer.status, 200);
    if (answer.headers.get('x-sized') || i === 200) return { answer, bytes: await bytesOf(answer) };
    await answer.arrayBuffer();
    await new Promise(resolve => setTimeout(resolve, 50));
  }
}
function psnr(a, b) {
  assert.equal(a.length, b.length);
  let sum = 0;
  for (let i = 0; i < a.length; i++) sum += (a[i] - b[i]) ** 2;
  return 10 * Math.log10(65025 / (sum / a.length));
}

test('a picture in a chat comes as wide as it is asked for, a photo as a JPEG and the rest without any loss', { skip }, async () => {
  const [ann, bob] = [await person('sizeann'), await person('sizebob')];
  const { channel } = await chatOf(ann, bob);
  const photo = await detailed(1800, 1200).jpeg({ quality: 95 }).toBuffer();
  const shot = await detailed(1000, 1500, { alpha: true }).png().toBuffer();
  const turned = await detailed(1200, 1800).withExif({}).jpeg({ quality: 95 }).withMetadata({ orientation: 6 }).toBuffer();
  const p3 = await detailed(1500, 900).withIccProfile('p3').png().toBuffer();
  for (const [bytes, w, format, size] of [
    [photo, 416, 'jpeg', [416, 278]], [photo, 1216, 'jpeg', [1216, 811]], [shot, 352, 'webp', [352, 528]],
    [turned, 608, 'jpeg', [608, 406]], [p3, 416, 'webp', [416, 250]],
  ]) {
    const { id } = await send(ann, channel, bytes);
    const { answer, bytes: copy } = await copyOf(id, w, bob.token);
    assert.deepEqual([answer.headers.get('x-sized'), answer.headers.get('content-type'), answer.headers.get('cache-control')],
      [String(w), 'image/' + format, 'private, max-age=31536000, immutable']);
    const about = await sharp(copy).metadata();
    assert.deepEqual([about.format, about.width, about.height, about.orientation], [format, ...size, undefined]);
    if (format === 'jpeg') assert.equal(about.chromaSubsampling, '4:4:4');
    assert.ok(copy.length < bytes.length * .75, `${copy.length} of ${bytes.length}`);
    // Beside a plain resize of it, with the same colours (and the same profile for them).
    // (Whatever is under see-through parts doesn't show.)
    const seen = picture => picture.toColourspace('srgb').png().toBuffer().then(png => sharp(png).flatten({ background: '#777' }).raw().toBuffer());
    const near = psnr(await seen(sharp(copy, { ignoreIcc: true })),
      await seen(sharp(bytes, { ignoreIcc: true }).autoOrient().resize(...size, { fit: 'fill' })));
    assert.ok(format === 'webp' ? near === Infinity : near > 33, String(near));
    assert.deepEqual(about.icc, (await sharp(bytes).metadata()).icc);
    // In pieces it's the same one, and the picture itself is what it was.
    assert.deepEqual(await inPieces(`/api/pictures/${id}?w=${w}`, bob.token, BIG), copy);
    assert.deepEqual(await bytesOf(await call('GET', '/api/pictures/' + id, bob.token)), bytes);
  }
  // No higher than the apps draw one either, or it would be made smaller twice.
  const tall = await send(ann, channel, await detailed(700, 3000).jpeg({ quality: 95 }).toBuffer());
  const { width, height } = await sharp((await copyOf(tall.id, 608, bob.token)).bytes).metadata();
  assert.deepEqual([width, height], [374, 1600]);
});

test('pictures that are fine as they are, or would not be the same, are sent themselves', { skip }, async () => {
  const cas = await person('sizecas');
  const { channel } = await chatOf(cas);
  const big = await detailed(1400, 900).png().toBuffer();
  const withChunk = (png, type, data) => {
    const chunk = Buffer.alloc(12 + data.length);
    chunk.writeUInt32BE(data.length);
    chunk.write(type, 4, 'latin1');
    data.copy(chunk, 8);
    chunk.writeUInt32BE(crc32(chunk.subarray(4, 8 + data.length)), 8 + data.length);
    return Buffer.concat([png.subarray(0, 33), chunk, png.subarray(33)]); // right after its header
  };
  const frames = Buffer.concat(await Promise.all([1, 2].map(seed => detailed(500, 400, { seed }).raw().toBuffer())));
  const moving = kind => sharp(frames, { raw: { width: 500, height: 800, channels: 3, pageHeight: 400 } })[kind]({ delay: [80, 80], ...(kind === 'webp' && { lossless: true }) }).toBuffer();
  const cases = {
    gif: await moving('gif'), movingWebp: await moving('webp'),
    movingPng: withChunk(big, 'acTL', Buffer.from([0, 0, 0, 1, 0, 0, 0, 0])), ownGamma: withChunk(big, 'gAMA', Buffer.from([0, 0, 177, 143])),
    small: await detailed(700, 500).jpeg({ quality: 60 }).toBuffer(), narrow: await detailed(400, 900).png().toBuffer(),
    broken: Buffer.concat([big.subarray(0, 40), Buffer.alloc(300_000, 7)]),
  };
  for (const [name, bytes] of Object.entries(cases)) {
    const { id } = await send(cas, channel, bytes), path = `/api/pictures/${id}?w=416`;
    // (In pieces it's waited for: whatever is decided is decided by then.)
    assert.deepEqual(await inPieces(path, cas.token, BIG), bytes, name);
    const answer = await call('GET', path, cas.token);
    assert.deepEqual([answer.headers.get('x-sized'), answer.headers.get('etag')], [null, null], name);
    assert.deepEqual(await bytesOf(answer), bytes, name);
    // Decided once: remembered, or known without opening it.
    assert.deepEqual(sizes(id), ['gif', 'small'].includes(name) ? [] : [{ w: 416, type: null, size: 0 }], name);
  }
  // Sent as a file it's only downloaded, whole.
  const file = await send(cas, channel, big, 'files?name=shot.png&type=image/png&width=1400&height=900');
  assert.deepEqual(await inPieces(`/api/pictures/${file.id}?w=416`, cas.token, BIG), big);
  // Widths the app never asks for make nothing.
  const { id } = await send(cas, channel, big);
  for (const w of ['33', '160', '200', '415', '1632', '99999', '-416', '416.5', '4e2', '', '416&w=608', 'x']) {
    const answer = await call('GET', `/api/pictures/${id}?w=${w}`, cas.token);
    assert.equal(answer.headers.get('x-sized'), null, w);
    assert.deepEqual(await bytesOf(answer), big, w);
  }
  assert.deepEqual(sizes(id), []);
  // At most six widths of one picture are kept: at any other it's sent itself.
  for (let w = 352; w < 352 + 6 * 32; w += 32) assert.equal((await copyOf(id, w, cas.token)).answer.headers.get('x-sized'), String(w));
  assert.deepEqual(await inPieces(`/api/pictures/${id}?w=640`, cas.token, BIG), big);
  assert.equal(sizes(id).length, 6);
});

test('a copy is behind the same checks as the picture, at every request, and goes with it', { skip }, async () => {
  const [dee, eli, fin] = [await person('sizedee'), await person('sizeeli'), await person('sizefin')];
  const { id: group, channel } = await chatOf(dee, eli);
  const photo = await detailed(1400, 900).png().toBuffer();
  const path = id => `/api/pictures/${id}?w=416`;
  // Not sent yet: only for who uploaded it.
  const { picture } = await (await call('POST', `/api/channels/${channel}/pictures?width=1400&height=900`, dee.token, photo)).json();
  await copyOf(picture.id, 416, dee.token);
  assert.equal((await call('GET', path(picture.id), eli.token)).status, 404);
  const { message } = await (await call('POST', `/api/channels/${channel}/messages`, dee.token, { text: '', pictureId: picture.id })).json();
  assert.equal((await copyOf(picture.id, 416, eli.token)).answer.status, 200);
  assert.equal((await call('GET', path(picture.id))).status, 401);
  for (const range of [undefined, { range: 'bytes=0-7999' }]) {
    const [copy, itself] = [await call('GET', path(picture.id), fin.token, null, range), await call('GET', '/api/pictures/' + picture.id, fin.token, null, range)];
    assert.ok(copy.status >= 403, String(copy.status));
    assert.deepEqual([copy.status, await copy.text()], [itself.status, await itself.text()]);
  }
  // Taken out of the server: no longer, whatever they had.
  assert.equal((await call('POST', `/api/groups/${group}/leave`, eli.token)).status, 200);
  assert.ok((await call('GET', path(picture.id), eli.token)).status >= 403);
  // Deleted: gone, copy and all.
  assert.equal(sizes(picture.id).length, 1);
  assert.equal((await call('DELETE', '/api/messages/' + message.id, dee.token)).status, 200);
  assert.deepEqual([(await call('GET', path(picture.id), dee.token)).status, sizes(picture.id)], [404, []]);
  // So are those of a deleted server.
  const other = await send(dee, channel, photo);
  await copyOf(other.id, 416, dee.token);
  db.prepare('DELETE FROM groups WHERE id = ?').run(group);
  assert.deepEqual([(await call('GET', path(other.id), dee.token)).status, sizes(other.id)], [404, []]);
});

test('someone taken out of a server while a copy is made for them doesn’t get it', { skip }, async () => {
  const [jim, kim] = [await person('sizejim'), await person('sizekim')];
  const { id: group, channel } = await chatOf(jim, kim);
  const photo = await detailed(1400, 900).png().toBuffer();
  const ids = [];
  for (let i = 0; i < 5; i++) ids.push((await send(jim, channel, photo)).id);
  // Theirs is the last of a few to be made; the ones before it are asked for (in pieces, so they're waited for) first.
  const range = { range: 'bytes=0-99' }, get = (id, who) => call('GET', `/api/pictures/${id}?w=416`, who.token, null, range);
  const before = ids.slice(0, 4).map(id => get(id, jim)), theirs = get(ids[4], kim);
  assert.equal((await call('POST', `/api/groups/${group}/leave`, kim.token)).status, 200);
  assert.ok((await theirs).status >= 403);
  for (const answer of await Promise.all(before)) assert.equal(answer.status, 206);
});

test('a scrambled picture never gets a copy', { skip }, async () => {
  const gil = await person('sizegil');
  const { channel } = await chatOf(gil);
  // As one of an encrypted chat is kept; even one that happens to look like a picture.
  const photo = await detailed(1400, 900).png().toBuffer();
  db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, attached, enc)
    VALUES ('scrambled', ?, ?, ?, 'image/png', 1400, 900, ?, 1, 1)`).run(channel, gil.id, photo, Date.now());
  const answer = await call('GET', '/api/pictures/scrambled?w=416', gil.token);
  assert.equal(answer.headers.get('x-sized'), null);
  assert.deepEqual(await bytesOf(answer), photo);
  assert.deepEqual(await inPieces('/api/pictures/scrambled?w=416', gil.token, BIG), photo);
  assert.deepEqual(sizes('scrambled'), []);
});

test('nobody waits long for a copy, except in pieces, and nothing is kept of a picture deleted meanwhile', { skip }, async () => {
  const hal = await person('sizehal');
  const { channel } = await chatOf(hal);
  const photo = await detailed(1400, 900).png().toBuffer();
  const [one, two, three] = [await send(hal, channel, photo), await send(hal, channel, photo), await send(hal, channel, photo)];
  let go;
  const held = new Promise(resolve => { go = resolve; });
  // sharp, held up when it's given a picture.
  const slow = (...args) => { const real = sharp(...args), { metadata } = real; real.metadata = () => held.then(() => metadata.call(real)); return real; };
  const copies = createCopies({ db, load: async () => slow });
  assert.equal(await copies.chatPicture(one.id, 416), null);
  assert.deepEqual(sizes(one.id), []);
  let came = 0;
  const pieces = [copies.chatPicture(one.id, 416, { patient: true }), copies.chatPicture(one.id, 416, { patient: true }), copies.chatPicture(two.id, 416, { patient: true })];
  for (const piece of pieces) piece.then(() => { came++; });
  assert.equal(await copies.chatPicture(three.id, 416), null); // (its turn is still to come)
  assert.equal(came, 0);
  assert.equal((await call('DELETE', '/api/messages/' + two.message.id, hal.token)).status, 200);
  go();
  const [first, again, gone] = await Promise.all(pieces);
  assert.equal(first.type, 'image/webp');
  assert.equal(again, first);
  assert.equal(gone, null);
  assert.deepEqual(sizes(two.id), []);
  // Made all the same for who asks next.
  assert.equal((await copies.chatPicture(three.id, 416, { patient: true })).type, 'image/webp');
  assert.deepEqual([one, three].map(({ id }) => sizes(id).length), [1, 1]);
  assert.deepEqual((await copies.chatPicture(one.id, 416)).image, first.image);
  // Without sharp the picture itself, and nothing is remembered.
  assert.equal(await createCopies({ db, load: async () => null }).chatPicture(one.id, 608), null);
  assert.equal(sizes(one.id).length, 1);
});

test('copies nobody asks for go after a month, and the longest unused ones when there are too many', { skip }, async () => {
  const ida = await person('sizeida');
  const { channel } = await chatOf(ida);
  db.exec('DELETE FROM picture_sizes');
  const DAY = 24 * 3600e3, photo = await detailed(1400, 900).png().toBuffer();
  const pictures = [];
  for (let i = 0; i < 4; i++) pictures.push((await send(ida, channel, photo)).id);
  let time = Date.now();
  const copies = createCopies({ db, now: () => time }), get = (id, w = 416) => copies.chatPicture(id, w, { patient: true });
  const kept = () => pictures.map(id => sizes(id).length);
  await get(pictures[0]);
  await get(pictures[1]);
  time += 20 * DAY;
  await get(pictures[1]); // still looked at
  time += 20 * DAY;
  await get(pictures[2]);
  assert.deepEqual(kept(), [0, 1, 1, 0]);
  const { size } = sizes(pictures[2])[0];
  const few = createCopies({ db, now: () => time += 1000, keepBytes: size * 2.5 });
  await few.chatPicture(pictures[3], 416, { patient: true });
  assert.deepEqual(kept(), [0, 0, 1, 1]);
  await few.chatPicture(pictures[0], 416, { patient: true });
  assert.deepEqual(kept(), [1, 0, 0, 1]);
});

test('a picture asked for at many widths at once has no more copies than one asked for in turn', { skip }, async () => {
  const jan = await person('sizejan');
  const { channel } = await chatOf(jan);
  const { id } = await send(jan, channel, await detailed(1400, 900).png().toBuffer());
  const copies = createCopies({ db });
  const got = await Promise.all(Array.from({ length: 12 }, (_, i) => copies.chatPicture(id, 352 + 32 * i, { patient: true })));
  assert.deepEqual(got.map(Boolean), Array.from({ length: 12 }, (_, i) => i < 6));
  assert.equal(sizes(id).length, 6);
});

test('a copy that can’t be written down is sent all the same', { skip }, async () => {
  const photo = await detailed(1400, 900).png().toBuffer();
  const fill = db => {
    db.prepare("INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at) VALUES ('new', 'c', 'u', ?, 'image/png', 1400, 900, 1)").run(photo);
    // One asked for before, long ago.
    db.exec(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at) SELECT 'old', 'c', 'u', image, type, width, height, 1 FROM pictures;
      INSERT INTO picture_sizes (picture_id, w, used_at, size, type, image) VALUES ('old', 416, 1, 2, 'image/webp', x'0102')`);
  };
  const got = await whileWritten(fill, async copies => [await copies.chatPicture('new', 416, { patient: true }), await copies.chatPicture('old', 416)]);
  assert.deepEqual([got[0].type, got[1].image], ['image/webp', Buffer.from([1, 2])]);
});

// ---------- Still banners, as wide as they're shown ----------

test('a still banner comes as wide as it is asked for, and its copies go with it', { skip }, async () => {
  const [hal, ivy] = [await person('bannerhal'), await person('bannerivy')];
  const { id: group } = await chatOf(hal, ivy);
  const picture = await detailed(1920, 1080).jpeg({ quality: 88 }).toBuffer();
  const next = await detailed(1920, 1080, { seed: 9 }).jpeg({ quality: 88 }).toBuffer();
  for (const [table, owner, id, path, put, version] of [
    ['banners', 'user_id', hal.id, `/api/banners/${hal.id}`, '/api/me/banner', body => body.profile.banner],
    ['group_banners', 'group_id', group, `/api/groups/${group}/banner`, `/api/groups/${group}/banner`, body => body.group.banner],
  ]) {
    const kept = () => db.prepare(`SELECT w, type FROM ${table}_sizes WHERE ${owner} = ? ORDER BY w`).all(id).map(row => ({ ...row }));
    const save = async bytes => {
      const answer = await call('PUT', put, hal.token, bytes);
      assert.equal(answer.status, 200);
      await pause();
      return version(await answer.json());
    };
    const at = await save(picture);
    const copy = async (v, w, itself = picture) => {
      for (let i = 0; ; i++) {
        const answer = await call('GET', `${path}?v=${v}&w=${w}`, ivy.token), bytes = await bytesOf(answer);
        if (answer.headers.get('x-sized') || i === 200) return { answer, bytes };
        assert.deepEqual(bytes, itself); // (until its copy is there)
        await new Promise(resolve => setTimeout(resolve, 50));
      }
    };
    const { answer, bytes } = await copy(at, 352);
    assert.deepEqual([answer.headers.get('x-sized'), answer.headers.get('content-type'), answer.headers.get('etag')], ['352', 'image/jpeg', `"${at}-352"`]);
    const about = await sharp(bytes).metadata();
    assert.deepEqual([about.format, about.width, about.height, about.chromaSubsampling], ['jpeg', 352, 198, '4:4:4']);
    assert.ok(psnr(await sharp(bytes).raw().toBuffer(), await sharp(picture).resize(352, 198).raw().toBuffer()) > 33);
    assert.deepEqual(await inPieces(`${path}?v=${at}&w=352`, ivy.token), bytes);
    assert.equal((await call('GET', `${path}?v=${at}&w=352`, ivy.token, null, { 'if-none-match': `"${at}-352"` })).status, 304);
    // Apps that ask for no width get what they always did, and so does whoever asks for one they never use.
    const whole = await call('GET', `${path}?v=${at}`, ivy.token);
    assert.deepEqual([whole.headers.get('x-sized'), whole.headers.get('etag')], [null, `"${at}"`]);
    assert.deepEqual(await bytesOf(whole), picture);
    assert.deepEqual(await inPieces(`${path}?v=${at}&w=353`, ivy.token, BIG), picture);
    assert.equal((await call('GET', `${path}?v=${at}&w=352`)).status, 401);
    // The last six widths are kept.
    for (let w = 384; w < 384 + 6 * 32; w += 32) await copy(at, w);
    assert.deepEqual(kept(), [384, 416, 448, 480, 512, 544].map(w => ({ w, type: 'image/jpeg' })));
    // Another banner: none of the one before is left.
    const now = await save(next);
    assert.deepEqual(kept(), []);
    const { bytes: newer } = await copy(now, 352, next);
    assert.ok(psnr(await sharp(newer).raw().toBuffer(), await sharp(next).resize(352, 198).raw().toBuffer()) > 33);
    // Moving ones, and small ones, are sent themselves.
    for (const other of [await gif(20, { width: 320, height: 180 }), await detailed(640, 360).jpeg({ quality: 50 }).toBuffer()]) {
      const v = await save(other);
      assert.deepEqual(await inPieces(`${path}?v=${v}&w=192`, ivy.token, BIG), other);
      assert.deepEqual(await inPieces(`${path}?v=${v}&w=352`, ivy.token, BIG), other);
    }
    // Taken off, or its owner gone.
    await copy(await save(picture), 352);
    assert.equal((await call('DELETE', put, hal.token)).status, 200);
    assert.deepEqual([(await call('GET', `${path}?w=352`, ivy.token)).status, kept()], [404, []]);
  }
  await call('PUT', '/api/me/banner', hal.token, picture);
  await inPieces(`/api/banners/${hal.id}?w=352`, ivy.token);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM banners_sizes').get().n, 1);
  db.prepare('DELETE FROM users WHERE id = ?').run(hal.id);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM banners_sizes').get().n, 0);
});

test('a banner changed while a copy of it is made never comes as the new one', { skip }, async () => {
  const leo = await person('bannerleo');
  const first = await detailed(1920, 1080).jpeg({ quality: 88 }).toBuffer();
  const second = await detailed(1920, 1080).negate().jpeg({ quality: 88 }).toBuffer();
  assert.equal((await call('PUT', '/api/me/banner', leo.token, first)).status, 200);
  await pause();
  const early = [352, 384, 416, 448, 480].map(w => call('GET', `/api/banners/${leo.id}?w=${w}`, leo.token, null, { range: 'bytes=0-' }));
  const { profile } = await (await call('PUT', '/api/me/banner', leo.token, second)).json();
  for (const answer of await Promise.all(early)) {
    assert.equal(answer.status, 206);
    const version = /^"(\w+)/.exec(answer.headers.get('etag'))[1], bytes = await bytesOf(answer);
    const { width, height } = await sharp(bytes).metadata();
    const same = sharp(version === profile.banner ? second : first).resize(width, height);
    assert.ok(psnr(await sharp(bytes).raw().toBuffer(), await same.raw().toBuffer()) > 30);
  }
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM banners_sizes s JOIN banners b USING (user_id) WHERE b.user_id = ? AND s.updated_at <> b.updated_at').get(leo.id).n, 0);
});

test('a banner’s copy that can’t be written down is sent all the same', { skip }, async () => {
  const picture = await detailed(1920, 1080).jpeg({ quality: 88 }).toBuffer();
  const copy = await whileWritten(db => db.prepare("INSERT INTO banners VALUES ('ana', ?, 'image/jpeg', 1)").run(picture),
    copies => copies.banner('banners', 'ana', 352, { patient: true }));
  assert.deepEqual([copy.at, copy.type], [1, 'image/jpeg']);
});
