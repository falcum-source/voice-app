// Files and voice messages in chats: sent like pictures, shown as `file` and `voice` (with words for apps from before
// them), downloaded only as files, and scrambled in encrypted DMs.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { audioType, fileName } from '../chat.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', 'x-e2ee': '1', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const upload = (who, path, bytes) => fetch(base + path, {
  method: 'POST', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'application/octet-stream', 'x-e2ee': '1' }, body: bytes,
});
const m4a = (size = 2048) => Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypM4A '), Buffer.alloc(size)]);

test('file names are made safe to show and save', () => {
  assert.equal(fileName('report.pdf'), 'report.pdf');
  assert.equal(fileName('C:\\Users\\ana\\Desktop\\notes.txt'), 'notes.txt');
  assert.equal(fileName('../../etc/passwd'), 'passwd');
  assert.equal(fileName('bad<>:"|?*name.zip'), 'badname.zip');
  assert.equal(fileName('evil\u202Egnp.exe'), 'evilgnp.exe');
  assert.equal(fileName('  ...  '), 'file');
  assert.equal(fileName(undefined), 'file');
  const long = fileName(`${'a'.repeat(300)}.docx`);
  assert.equal(long.length, 120);
  assert.ok(long.endsWith('.docx'));
});

test('recordings are told apart by their first bytes', () => {
  assert.equal(audioType(m4a()), 'audio/mp4');
  assert.equal(audioType(Buffer.concat([Buffer.from('OggS'), Buffer.alloc(20)])), 'audio/ogg');
  assert.equal(audioType(Buffer.concat([Buffer.from('RIFF'), Buffer.alloc(4), Buffer.from('WAVE'), Buffer.alloc(20)])), 'audio/wav');
  assert.equal(audioType(Buffer.concat([Buffer.from('ID3'), Buffer.alloc(20)])), 'audio/mpeg');
  assert.equal(audioType(Buffer.from('just some words here')), undefined);
});

test('files: documents are kept with their name and type, only ever downloaded', async () => {
  const ana = await person('fileana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Docs' } })).body.group;
  const general = group.channels[0].id;
  const path = `/api/channels/${general}/files?name=${encodeURIComponent('../Q3 report.pdf')}&type=application/pdf`;

  assert.equal((await upload(ana, path, Buffer.alloc(0))).status, 400);
  const bytes = Buffer.concat([Buffer.from('%PDF-1.7\n'), randomBytes(3000)]);
  assert.equal((await upload(ana, path.replace('.pdf', '.EXE'), bytes)).status, 400);
  assert.equal((await upload(ana, path, Buffer.from('MZ'))).status, 400);
  assert.equal((await upload(ana, path, Buffer.alloc(25 * 1024 * 1024 + 1))).status, 413);
  const uploaded = await upload(ana, path, bytes);
  assert.equal(uploaded.status, 200);
  const { file } = await uploaded.json();
  assert.deepEqual([file.name, file.type, file.size], ['Q3 report.pdf', 'application/pdf', bytes.length]);

  // Sent without words: newer apps get `file`; the words are for apps from before files (and marked as such).
  const sent = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '', pictureId: file.id } })).body.message;
  assert.equal(sent.file.id, file.id);
  assert.equal(sent.picture, undefined);
  assert.equal(sent.video, undefined);
  assert.equal(sent.textIsFallback, true);
  assert.match(sent.text, /Q3 report\.pdf \(3 KB\)\. Update Destinova to download it\./);

  // With words, the words are kept as they are.
  const second = await (await upload(ana, `/api/channels/${general}/files?name=a.txt&type=<script>`, Buffer.from('hello'))).json();
  assert.equal(second.file.type, 'application/octet-stream');
  const withWords = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: 'notes', pictureId: second.file.id } })).body.message;
  assert.deepEqual([withWords.text, withWords.textIsFallback, withWords.file.name], ['notes', undefined, 'a.txt']);

  // Downloaded as a file, never shown as a page from the site.
  const got = await fetch(`${base}/api/pictures/${file.id}`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(got.headers.get('content-type'), 'application/octet-stream');
  assert.equal(got.headers.get('x-content-type-options'), 'nosniff');
  assert.match(got.headers.get('content-disposition'), /^attachment; filename="Q3 report.pdf"; filename\*=UTF-8''Q3%20report\.pdf$/);
  assert.ok(Buffer.from(await got.arrayBuffer()).equals(bytes));

  // Up to 25 MB.
  assert.equal((await upload(ana, path, Buffer.alloc(26 * 1024 * 1024))).status, 413);
});

test('files: a picture sent as a file keeps its width and height, so the chat can show it', async () => {
  const ana = await person('pngana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Shots' } })).body.group;
  const general = group.channels[0].id;
  const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), randomBytes(200)]);
  const send = async (query, bytes) =>
    (await (await upload(ana, `/api/channels/${general}/files?${query}`, bytes)).json()).file;

  const file = await send('name=fps%20umele.png&type=image/png&width=1920&height=1080', png);
  assert.deepEqual([file.name, file.type, file.width, file.height], ['fps umele.png', 'image/png', 1920, 1080]);
  const sent = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '', pictureId: file.id } })).body.message;
  assert.deepEqual([sent.file.width, sent.file.height, sent.picture], [1920, 1080, undefined]);

  // Not said by an older app, or not a picture at all: left out.
  const older = await send('name=a.png&type=image/png', png);
  assert.deepEqual([older.width, older.height], [undefined, undefined]);
  const words = await send('name=a.png&type=image/png&width=1920&height=1080', Buffer.from('not a picture'));
  assert.deepEqual([words.width, words.height], [undefined, undefined]);
});

test('voice messages: a recording with its length and loudness, played in the chat', async () => {
  const ana = await person('voiceana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Talk' } })).body.group;
  const general = group.channels[0].id;
  const path = query => `/api/channels/${general}/voice?${query}`;

  assert.equal((await upload(ana, path('duration=3000'), Buffer.from('not a recording at all'))).status, 400);
  assert.equal((await upload(ana, path('duration=1000000'), m4a())).status, 400);
  assert.equal((await upload(ana, path('duration=3000&wave=abc'), m4a())).status, 400);
  const uploaded = await upload(ana, path('duration=65400&wave=0123456789'), m4a());
  assert.equal(uploaded.status, 200);
  const { voice } = await uploaded.json();
  assert.deepEqual([voice.duration, voice.wave], [65400, '0123456789']);

  const sent = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '', pictureId: voice.id } })).body.message;
  assert.equal(sent.voice.id, voice.id);
  assert.equal(sent.picture, undefined);
  assert.equal(sent.text, '🎤 Voice message (1:05). Update Destinova to play it.');
  assert.equal(sent.textIsFallback, true);
  const got = await fetch(`${base}/api/pictures/${voice.id}`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(got.headers.get('content-type'), 'audio/mp4');

  // A reply quotes it as "Voice message".
  const reply = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: 'nice', replyTo: sent.id } })).body.message;
  assert.equal(reply.replyTo.text, '🎤 Voice message');
  assert.equal((await upload(ana, path('duration=1000'), Buffer.alloc(33 * 1024 * 1024))).status, 413);
});

test('encrypted DMs: files and voice messages go scrambled, names and loudness too', async () => {
  const [ana, ben] = [await person('encfana'), await person('encfben')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
  const b64 = n => randomBytes(n).toString('base64');
  const keyPair = () => ({ publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 });
  for (const who of [ana, ben]) await api('PUT', '/api/me/keys', { token: who.token, body: keyPair() });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const state = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body;
  const keys = state.members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: b64(92) }));
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys } })).status, 200);

  const name = b64(40);
  assert.equal((await upload(ana, `/api/channels/${dm.channelId}/files?enc=1&name=plain.txt`, randomBytes(100))).status, 400);
  const file = (await (await upload(ana, `/api/channels/${dm.channelId}/files?enc=1&name=${encodeURIComponent(name)}`, randomBytes(100))).json()).file;
  assert.deepEqual([file.name, file.enc, file.type], [name, 1, undefined]);
  const sent = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: b64(40), enc: 1, pictureId: file.id } })).body.message;
  assert.equal(sent.file.name, name);
  assert.equal(sent.textIsFallback, undefined);
  // The download doesn't give the scrambled name away as a file name.
  const got = await fetch(`${base}/api/pictures/${file.id}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.match(got.headers.get('content-disposition'), /filename="file"/);

  const wave = b64(40);
  const voice = (await (await upload(ana, `/api/channels/${dm.channelId}/voice?enc=1&duration=2000&wave=${encodeURIComponent(wave)}`, randomBytes(100))).json()).voice;
  assert.deepEqual([voice.wave, voice.enc, voice.duration], [wave, 1, 2000]);
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: b64(40), enc: 1, pictureId: voice.id } });
  const last = (await api('GET', '/api/dms', { token: ben.token })).body.dms[0].last;
  assert.equal(last.hasVoice, true);
});

test('encrypted videos: the app sends the first frame (scrambled), once and before sending', async () => {
  const [ana, ben] = [await person('encvana'), await person('encvben')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
  const b64 = n => randomBytes(n).toString('base64');
  const keyPair = () => ({ publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 });
  for (const who of [ana, ben]) await api('PUT', '/api/me/keys', { token: who.token, body: keyPair() });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  const state = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body;
  const keys = state.members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: b64(92) }));
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys } })).status, 200);

  const video = (await (await upload(ana, `/api/channels/${dm.channelId}/videos?enc=1&width=640&height=360`, randomBytes(4000))).json()).video;
  assert.equal(video.poster, undefined);
  const putPoster = (who, bytes) => fetch(`${base}/api/pictures/${video.id}/poster`, {
    method: 'PUT', headers: { authorization: 'Bearer ' + who.token, 'content-type': 'application/octet-stream' }, body: bytes,
  });
  const frame = randomBytes(500);
  assert.equal((await putPoster(ben, frame)).status, 404); // not theirs
  assert.equal((await putPoster(ana, randomBytes(10))).status, 400);
  const put = await putPoster(ana, frame);
  assert.equal(put.status, 200);
  assert.equal((await put.json()).video.poster, true);
  assert.equal((await putPoster(ana, frame)).status, 409); // only once

  const sent = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: b64(40), enc: 1, pictureId: video.id } })).body.message;
  assert.equal(sent.video.poster, true);
  const got = await fetch(`${base}/api/pictures/${video.id}/poster`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.equal(got.status, 200);
  assert.equal(got.headers.get('content-type'), 'application/octet-stream');
  assert.deepEqual(Buffer.from(await got.arrayBuffer()), frame);

  // An unencrypted video's first frame comes from the server, not the app.
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Clips' } })).body.group;
  const mp4 = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(2000)]);
  const plain = (await (await upload(ana, `/api/channels/${group.channels[0].id}/videos?width=640&height=360`, mp4)).json()).video;
  const plainPut = await fetch(`${base}/api/pictures/${plain.id}/poster`, {
    method: 'PUT', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'image/jpeg' }, body: frame,
  });
  assert.equal(plainPut.status, 400);
});

test('file names preserve Unicode boundaries and leave room for collision suffixes', () => {
  for (const name of ['a'.repeat(115) + '😀.pdf', '文'.repeat(110) + '.pdf']) {
    const saved = fileName(name);
    assert.ok(saved.isWellFormed());
    assert.ok(saved.endsWith('.pdf'));
    assert.ok(Buffer.byteLength(saved) <= 240);
  }
});
