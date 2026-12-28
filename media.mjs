// Videos sent in chats are kept as files beside the database (DATA_DIR/media), not in it: uploads stream straight to
// disk (no 250 MB in memory), the daily database backups stay small, and players can fetch any part of a video
// (HTTP ranges), so it starts playing at once and loads as it's watched.
//
// Unencrypted videos are made smaller with ffmpeg in steps (H.264, AAC sound, with the index at the start so it
// streams): once they're uploaded, still sharp (at most 1080p (1920 on the long side) and 60 fps), then smaller as
// they get older and are watched less (720p after a week, 480p at 30 fps after a month), so new clips look
// good and old ones take little room. Each smaller copy takes the one before's place when it's done (only if it's
// clearly smaller), and the one before is kept a while for players that are part way through it. Encrypted ones
// can't be opened by the server, so they stay as they were sent. Without ffmpeg on the machine they're all kept as
// sent.
//
// Each unencrypted video's first frame is kept as its poster (a small JPEG), so the chat shows what it is before
// it's played.
//
// Players can't always send the sign-in header (a browser's <video>, Windows' player), so the app asks for a link
// (signed, for one person, for a few hours) and plays that.
import { spawn } from 'node:child_process';
import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { closeSync, createReadStream, createWriteStream, mkdirSync, openSync, readdirSync, readSync, renameSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

const LINK_MS = 6 * 3600e3;
const FILE_NAME = /^[0-9a-f-]{36}-[0-9a-f]{8}$/;
const DAY = 24 * 3600e3;
// How a video is made smaller, step by step: 1 once it's sent (sharp, still small enough to stream on a phone), then
// smaller once it's `after` old. Steps that come later run in the background (a slower, better preset).
const STEPS = [
  null,
  { long: 1920, fps: 60, crf: 20, maxrate: '16M', preset: 'faster', audio: '160k' },
  { after: 7 * DAY, long: 1280, fps: 60, crf: 24, maxrate: '5M', preset: 'medium', audio: '128k' },
  { after: 30 * DAY, long: 854, fps: 30, crf: 27, maxrate: '1500k', preset: 'medium', audio: '96k' },
];
// How often a video's first step is started when it's cut off each time (the server stopped, or ran out of memory).
const TRIES = 3;
// A story's video: watched once or twice for a day, mostly on phones, so it has to start at once on mobile data.
const STORY = { long: 1920, fps: 30, crf: 23, maxrate: '6M', preset: 'faster', audio: '128k' };

/**
 * Whether two fingerprints (createMedia's fingerprint) are of the same clip: about as long (within a second), and their
 * frames alike (of 64 bits, 12 or fewer differ on average; different clips differ in about 28, the same clip re-encoded
 * in under 7). Frames that are one flat colour (a fade, a black screen) say nothing and are left out.
 */
export function sameClip(a, b) {
  const parse = value => {
    const [length, hashes] = String(value ?? '').split(':');
    return { length: Number(length), hashes: (hashes ?? '').split(',').filter(x => /^[0-9a-f]{16}$/.test(x)).map(x => BigInt('0x' + x)) };
  };
  const [x, y] = [parse(a), parse(b)];
  if (!x.hashes.length || x.hashes.length !== y.hashes.length || !(Math.abs(x.length - y.length) <= 1)) return false;
  const ones = n => { let count = 0; for (; n; n >>= 1n) count += Number(n & 1n); return count; };
  const flat = n => ones(n) < 4 || ones(n) > 60;
  let compared = 0, differing = 0;
  x.hashes.forEach((hash, i) => {
    if (flat(hash) || flat(y.hashes[i])) return;
    compared++;
    differing += ones(hash ^ y.hashes[i]);
  });
  return compared >= 3 && differing / compared <= 12;
}

export function createMedia({ db, dir, fail, now = Date.now, compress = false, ffmpeg = 'ffmpeg', log = console }) {
  dir = resolve(dir);
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  let key = db.prepare("SELECT value FROM server_keys WHERE name = 'media'").get()?.value;
  if (!key) {
    key = randomBytes(32).toString('base64url');
    db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('media', ?)").run(key);
  }
  const q = {
    row: db.prepare('SELECT id, file, type, enc, video, step, length(image) AS stored FROM pictures WHERE id = ?'),
    swap: db.prepare('UPDATE pictures SET file = ?, size = ?, type = ?, step = ? WHERE id = ? AND file = ?'),
    stepped: db.prepare('UPDATE pictures SET step = ? WHERE id = ? AND file = ?'),
    // Before its first step a video counts how often that was started, below 0 (servers from before this take it as none).
    tried: db.prepare('UPDATE pictures SET step = coalesce(step, 0) - 1 WHERE id = ? AND file = ? AND coalesce(step, 0) < 1'),
    // Sent since `?`, and never made smaller.
    lost: db.prepare(`SELECT id FROM pictures WHERE video = 1 AND attached = 1 AND file IS NOT NULL AND enc IS NULL
      AND coalesce(step, 0) BETWEEN ${1 - TRIES} AND 0 AND created_at > ? ORDER BY created_at`),
    // Videos old enough for step `?` that haven't had it (a few at a time; the oldest first).
    due: db.prepare(`SELECT id FROM pictures WHERE video = 1 AND file IS NOT NULL AND enc IS NULL AND created_at < ?
      AND coalesce(step, 1) < ? ORDER BY created_at LIMIT 50`),
    files: db.prepare('SELECT file FROM pictures WHERE file IS NOT NULL'),
    oldVideos: db.prepare("SELECT id FROM pictures WHERE video = 1 AND file IS NULL AND length(image) > 0 LIMIT 20"),
    oldVideo: db.prepare('SELECT image, enc FROM pictures WHERE id = ? AND file IS NULL'),
    moveOut: db.prepare("UPDATE pictures SET file = ?, size = ?, image = X'' WHERE id = ? AND file IS NULL"),
    setPoster: db.prepare('UPDATE pictures SET poster = ? WHERE id = ?'),
    // Videos sent before they had a first frame (those ffmpeg couldn't read get an empty one, so they aren't tried again).
    noPoster: db.prepare(`SELECT id FROM pictures WHERE video = 1 AND file IS NOT NULL AND enc IS NULL AND poster IS NULL
      ORDER BY created_at DESC LIMIT 20`),
  };
  const newName = id => `${id}-${randomBytes(4).toString('hex')}`;
  const pathOf = name => join(dir, name);
  const remove = name => {
    if (name) rmSync(pathOf(name), { force: true });
  };
  // Files replaced by a smaller copy: kept until the links to them run out (name → when they can go).
  const retired = new Map();

  // Writes a request's body to a new file, up to `limit` bytes; { name, size, head, hash } (head: its first bytes, to
  // tell what it is; hash: its sha256, hex, the fingerprint an appeal against the picture check goes by; not there for one
  // that came in pieces: see hashOf). Too big: the error from `tooBig` (straight away when the request says its length).
  function receive(req, id, limit, tooBig) {
    return new Promise((resolve, reject) => {
      if (Number(req.get('content-length')) > limit) {
        if (!req.uploaded) req.resume();
        return reject(tooBig());
      }
      const moved = req.uploaded && moveIn(req.uploaded, id);
      if (moved) return resolve(moved);
      const name = newName(id);
      const part = pathOf(name + '.part');
      const out = createWriteStream(part);
      let size = 0, done = false;
      const sha = createHash('sha256');
      // Keep just the signature, even when the first network chunk is large.
      const head = Buffer.alloc(64);
      let headSize = 0;
      const fail = error => {
        if (done) return;
        done = true;
        req.unpipe(out);
        out.destroy();
        rmSync(part, { force: true });
        req.resume();
        reject(error);
      };
      req.on('data', chunk => {
        if (done) return;
        size += chunk.length;
        if (size > limit) return fail(tooBig());
        sha.update(chunk);
        if (headSize < head.length) headSize += chunk.copy(head, headSize, 0, head.length - headSize);
      });
      req.on('aborted', () => fail(new Error('The upload stopped.')));
      req.on('error', fail);
      out.on('error', fail);
      out.on('finish', () => {
        if (done) return;
        done = true;
        try {
          renameSync(part, pathOf(name));
        } catch (error) {
          rmSync(part, { force: true });
          return reject(error);
        }
        resolve({ name, size, head: head.subarray(0, headSize), hash: sha.digest('hex') });
      });
      req.pipe(out);
    });
  }

  // A body that came in pieces is in a file already (see replay in pieces.mjs): that file becomes the video, without
  // reading and writing it all again. undefined when it's on another disk than the videos (then it's copied after all).
  function moveIn({ path, size }, id) {
    const name = newName(id), to = pathOf(name);
    try {
      renameSync(path, to);
    } catch (error) {
      if (error.code === 'EXDEV') return undefined;
      throw error;
    }
    try {
      // Its last piece may have come a while ago, and sweep takes old files that aren't any message's.
      const at = new Date();
      utimesSync(to, at, at);
      const head = Buffer.alloc(64), fd = openSync(to, 'r');
      try {
        return { name, size, head: head.subarray(0, readSync(fd, head, 0, head.length, 0)) };
      } finally { closeSync(fd); }
    } catch (error) {
      remove(name);
      throw error;
    }
  }
  // The sha256 (hex) of a file here, the same as receive's, for one that came in pieces.
  async function hashOf(name) {
    const sha = createHash('sha256');
    for await (const chunk of createReadStream(pathOf(name), { highWaterMark: 512 * 1024 })) sha.update(chunk);
    return sha.digest('hex');
  }

  // ---------- Signed links ----------
  const sign = (id, userId, file, expires) =>
    createHmac('sha256', key).update(`${id}\n${userId}\n${file}\n${expires}`).digest('base64url');
  // The same link for the whole hour, so whoever plays a video again gets it from their browser's or player's cache. Rounded
  // down (a link lasts 5 to 6 hours): it may not outlive a file that a smaller copy took the place of (see retired).
  const signed = (id, userId, file) => {
    const expires = Math.floor((now() + LINK_MS) / 3600e3) * 3600e3;
    return `u=${encodeURIComponent(userId)}&f=${file}&e=${expires}&k=${sign(id, userId, file, expires)}`;
  };
  // A link that plays picture/video `id` for `userId` (who may see it: checked by the caller) without signing in.
  const link = (id, userId) => `/api/media/${encodeURIComponent(id)}?${signed(id, userId, q.row.get(id)?.file ?? '')}`;
  // The file a link names ('' for one kept in the database), or undefined when it isn't valid (or has run out).
  function opened(id, query, names = FILE_NAME) {
    const userId = String(query.u ?? ''), file = String(query.f ?? ''), expires = Number(query.e);
    if (!Number.isFinite(expires) || expires < now() || (file && !names.test(file))) return undefined;
    const given = Buffer.from(String(query.k ?? ''));
    const right = Buffer.from(sign(id, userId, file, expires));
    return given.length === right.length && timingSafeEqual(given, right) ? file : undefined;
  }

  // Sends a picture or video: from its file, or its bytes from the database, in parts when a player asks for a range.
  function send(req, res, next, { file, image, type }) {
    res.set({ 'content-type': type, 'accept-ranges': 'bytes' });
    if (file) {
      // dotfiles: the data folder itself may be a hidden one (~/.destinova, the default).
      return res.sendFile(pathOf(file), { cacheControl: false, lastModified: false, dotfiles: 'allow' }, error => {
        if (!error || res.headersSent) return;
        res.set('cache-control', 'no-store'); // the same link is asked for again within the hour: an error mustn't be kept with it
        if (error.code !== 'ENOENT' && error.status !== 404) return next(error);
        try {
          fail(404, 'That video is gone.');
        } catch (gone) {
          next(gone);
        }
      });
    }
    const bytes = Buffer.from(image.buffer, image.byteOffset, image.byteLength);
    const ranges = req.headers.range ? req.range(bytes.length, { combine: true }) : undefined;
    if (ranges === -1) return res.status(416).set('content-range', `bytes */${bytes.length}`).end();
    if (Array.isArray(ranges) && ranges.type === 'bytes' && ranges.length === 1) {
      const { start, end } = ranges[0];
      return res.status(206).set('content-range', `bytes ${start}-${end}/${bytes.length}`).end(bytes.subarray(start, end + 1));
    }
    res.end(bytes);
  }

  // ---------- Making videos smaller ----------
  let ffmpegHere = null;
  // Starts ffmpeg for something nobody's request waits for: it gives way to the site's own work.
  const inBackground = (args, stdio) => process.platform === 'linux'
    ? spawn('nice', ['-n', '15', ffmpeg, ...args], { stdio }) : spawn(ffmpeg, args, { stdio });
  // `cut`: stopped from outside (it says 255 when it's asked to stop); `refused`: it ended by itself, as it couldn't do it.
  const run = (args, timeoutMs) => new Promise(resolve => {
    let child;
    try {
      child = inBackground(args, ['ignore', 'ignore', 'pipe']);
    } catch {
      return resolve({ ok: false, error: 'ffmpeg could not start' });
    }
    let error = '';
    child.stderr.on('data', chunk => { error = (error + chunk).slice(-2000); });
    let late = false;
    const timer = setTimeout(() => { late = true; child.kill('SIGKILL'); }, timeoutMs);
    child.on('error', e => { clearTimeout(timer); resolve({ ok: false, error: e.message, missing: e.code === 'ENOENT' }); });
    child.on('close', (code, signal) => {
      clearTimeout(timer);
      const cut = !late && (signal != null || code === 255);
      resolve({ ok: code === 0, error, cut, refused: code > 0 && !cut && !/No space left/.test(error) });
    });
  });
  const hasFfmpeg = async () => {
    ffmpegHere ??= run(['-hide_banner', '-version'], 20e3).then(r => {
      if (!r.ok) log.error('ffmpeg not found: videos are kept as they were sent (apt install ffmpeg).');
      return r.ok;
    });
    return ffmpegHere;
  };
  const smaller = (input, output, { long, fps, crf, maxrate, preset, audio }) => {
    const side = `trunc(min(${long},max(iw,ih))/2)*2`;
    return [
      '-hide_banner', '-loglevel', 'error', '-nostdin', '-y', '-i', input,
      '-map', '0:v:0', '-map', '0:a:0?', '-sn', '-dn', '-map_metadata', '-1',
      '-vf', `scale=w='if(gte(iw,ih),${side},-2)':h='if(gte(iw,ih),-2,${side})':flags=lanczos`,
      '-fpsmax', String(fps), '-c:v', 'libx264', '-preset', preset, '-crf', String(crf), '-maxrate', maxrate,
      '-bufsize', maxrate.replace(/\d+/, n => String(Number(n) * 2)),
      '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', audio, '-ac', '2', '-movflags', '+faststart', '-threads', '2',
      '-f', 'mp4', output,
    ];
  };
  // The same video with its index moved to the start (so it streams), for one that didn't get smaller.
  const indexFirst = (input, output) => [
    '-hide_banner', '-loglevel', 'error', '-nostdin', '-y', '-i', input, '-map', '0', '-c', 'copy',
    '-movflags', '+faststart', '-f', 'mp4', output,
  ];

  // A queue of [id, step] (or [work]: a function): one video at a time (the machine also carries voice and streams).
  const queue = [];
  let busy = false;
  function compressLater(id, step = 1) {
    if (!compress) return;
    const queued = queue.find(item => item[0] === id && !item[2]);
    if (queued) queued[1] = Math.max(queued[1], step);
    else queue.push([id, step]);
    void next();
  }
  // Puts videos that are old enough for a smaller step in the queue (the furthest step each one is due).
  function age() {
    if (!compress) return;
    for (let step = STEPS.length - 1; step >= 2; step--) {
      for (const { id } of q.due.all(now() - STEPS[step].after, step)) compressLater(id, step);
    }
  }
  // Videos whose first step was waiting or running when the server stopped (the queue is only in memory).
  function pickUp() {
    if (!compress) return;
    for (const { id } of q.lost.all(now() - STEPS[2].after)) compressLater(id);
  }
  // Whether another copy of the server is making video `id` smaller now: during an update two run side by side for a while.
  const madeElsewhere = id => readdirSync(dir).some(name => name.startsWith(id + '-') && name.endsWith('.part')
    && Date.now() - (statSync(pathOf(name), { throwIfNoEntry: false })?.mtimeMs ?? 0) < 3 * 60e3);
  async function next() {
    if (busy || !queue.length) return;
    busy = true;
    const [id, step, done] = queue.shift();
    try {
      if (typeof id === 'function') await id();
      else if (done) done(await hideOne(id).catch(error => {
        log.error(`Video ${id}'s kill feed couldn't be taken out:`, error.message);
        return 'failed';
      }));
      else if (await hasFfmpeg()) await compressOne(id, step);
    } catch (error) {
      log.error('Making a video smaller failed:', error.message);
    } finally {
      busy = false;
      void next();
    }
  }
  async function compressOne(id, step) {
    const row = q.row.get(id);
    if (!row?.file || row.enc || !row.video || (row.step ?? 0) >= step) return;
    if (madeElsewhere(id)) return void setTimeout(() => compressLater(id, step), 3 * 60e3).unref();
    const input = pathOf(row.file);
    let before;
    try {
      before = statSync(input).size;
    } catch {
      return;
    }
    const name = newName(id);
    const out = pathOf(name + '.part');
    const minutes = Math.max(10, Math.ceil(before / (10 * 1024 * 1024)) * 2);
    if (step === 1) q.tried.run(id, row.file);
    const args = smaller(input, out, STEPS[step]);
    // Over this size it's thrown away (see below), so ffmpeg may as well stop there.
    args.splice(-3, 0, '-fs', String(Math.floor(before * 0.9) + 1));
    let made = await run(args, minutes * 60e3);
    // Cut off, there's nothing wrong with the video: it isn't done with its first step then (see pickUp).
    const done = step === 1 && made.cut ? (row.step ?? 0) - 1 : step;
    let type = 'video/mp4';
    let size = made.ok ? statSync(out).size : 0;
    if ((!made.ok || size > before * 0.9) && step > 1) {
      // Already small enough (or it can't be read): kept, and not tried again for this step.
      rmSync(out, { force: true });
      if (!made.ok) log.error(`Video ${id} couldn't be made smaller: ${made.error.trim().split('\n').pop()}`);
      q.stepped.run(step, id, row.file);
      return;
    }
    if (!made.ok || size > before * 0.9) {
      // Not worth it: the original, its index first when it's an MP4 or MOV (a WebM streams as it is).
      rmSync(out, { force: true });
      if (!made.ok) log.error(`Video ${id} couldn't be made smaller: ${made.error.trim().split('\n').pop()}`);
      if (row.type === 'video/webm' || row.type === 'application/octet-stream') return q.stepped.run(done, id, row.file);
      made = await run(indexFirst(input, out), minutes * 60e3);
      if (!made.ok) {
        rmSync(out, { force: true });
        if (made.refused) q.stepped.run(done, id, row.file); // it can't be read: not tried again
        return;
      }
      size = statSync(out).size;
      type = row.type;
    }
    renameSync(out, pathOf(name));
    if (q.swap.run(name, size, type, done, id, row.file).changes === 0) return remove(name); // deleted (or changed) meanwhile
    retired.set(row.file, now() + LINK_MS);
    setTimeout(() => {
      if (retired.delete(row.file)) remove(row.file);
    }, LINK_MS).unref?.();
  }

  /**
   * Makes a story's video (`input`, a path: stories.mjs keeps those files itself) play everywhere and stream well, as
   * `output`, at most `seconds` long. Before the older videos in the queue: friends are waiting to watch it. Whether it
   * was made; false when the server doesn't make videos smaller, or can't read this one.
   */
  function shrinkStory(input, output, seconds) {
    if (!compress) return Promise.resolve(false);
    return new Promise(resolve => {
      queue.unshift([async () => {
        try {
          if (!(await hasFfmpeg())) return resolve(false);
          const args = smaller(input, output, STORY);
          args.splice(-3, 0, '-t', String(seconds));
          const made = await run(args, 10 * 60e3);
          if (!made.ok) log.error(`A story's video couldn't be made smaller: ${made.error.trim().split('\n').pop()}`);
          resolve(made.ok);
        } catch (error) {
          resolve(false);
          throw error;
        }
      }]);
      void next();
    });
  }

  // ---------- Hiding the kill feed (guess-the-rank clips) ----------
  // Critical Ops lists kills at the top right ("[clan] Name  weapon  [clan] Name"), up to five lines under each
  // other, and the names would give the player (and so the rank) away. While lines are on screen that corner is
  // filled in from around it; the rest of the clip is left as it is. Found by its white text and weapon icons. All on this machine.
  // Critical Ops scales its HUD with screen width. Convert the 16:9 reference bounds
  // (78% of frame height wide, ending 34% down) to width units for every aspect ratio.
  function feedBounds({ w: width, h: height }) {
    // Keep an inset for delogo's border samples and align the crop to YUV420 pixels.
    const even = n => Math.max(2, Math.floor(n / 2) * 2);
    const right = even(width - 2);
    const x = even(right - 0.78 * width * 9 / 16);
    const bottom = even(Math.min(height - 2, 0.34 * width * 9 / 16));
    const y = even(Math.min(bottom - 2, 0.085 * width));
    return { x, y, w: right - x, h: bottom - y };
  }
  const FEED_FPS = 6, FEED_W = 208, FEED_H = 48;
  /** When the kill feed shows, as [from, to] seconds (padded, close ones joined); null when the video can't be read. */
  function feedTimes(input, timeoutMs, { x, y, w, h }) {
    return new Promise(resolve => {
      let child;
      try {
        child = inBackground(['-hide_banner', '-loglevel', 'error', '-nostdin', '-i', input, '-an', '-vf',
          `fps=${FEED_FPS},crop=${w}:${h}:${x}:${y},scale=${FEED_W}:${FEED_H}`, '-f', 'rawvideo', '-pix_fmt', 'rgb24', 'pipe:1'],
        ['ignore', 'pipe', 'ignore']);
      } catch {
        return resolve(null);
      }
      const size = FEED_W * FEED_H * 3;
      const shown = [];
      let rest = Buffer.alloc(0);
      child.stdout.on('data', chunk => {
        rest = rest.length ? Buffer.concat([rest, chunk]) : chunk;
        while (rest.length >= size) {
          let white = 0;
          for (let p = 0; p < size; p += 3) {
            const r = rest[p], g = rest[p + 1], b = rest[p + 2];
            if (r > 190 && g > 190 && b > 190 && Math.max(r, g, b) - Math.min(r, g, b) < 45) white++;
          }
          shown.push(white / (FEED_W * FEED_H) > 0.004);
          rest = rest.subarray(size);
        }
      });
      const timer = setTimeout(() => child.kill('SIGKILL'), timeoutMs);
      child.on('error', () => { clearTimeout(timer); resolve(null); });
      child.on('close', code => {
        clearTimeout(timer);
        if (code !== 0) return resolve(null);
        const spans = [];
        shown.forEach((on, i) => {
          if (!on) return;
          const from = Math.max(0, i / FEED_FPS - 0.4), to = (i + 1) / FEED_FPS + 0.6;
          const last = spans.at(-1);
          if (last && from <= last[1] + 0.5) last[1] = to;
          else spans.push([from, to]);
        });
        resolve(spans);
      });
    });
  }
  // The video's size as it's shown (turned for a phone video that says so); null when it can't be read.
  async function sizeOf(input) {
    const { error } = await output(['-hide_banner', '-nostdin', '-i', input], 20e3);
    const [, w, h] = error.match(/Video:.*?\b(\d{2,5})x(\d{2,5})\b/) ?? [];
    if (!w) return null;
    const turned = /rotat\w* of -?(90|270)/.test(error) || /rotate\s*:\s*-?(90|270)/.test(error);
    return turned ? { w: Number(h), h: Number(w) } : { w: Number(w), h: Number(h) };
  }
  // The clip, made as step 1 would make it, with the kill feed taken out in those spans: filled in from what's around
  // it (ffmpeg's delogo), softened a little so the fill doesn't show. In the result's own colours from the start: some
  // recorders write full-range ones, and the filled-in part would come out lighter than the rest.
  const withoutFeed = (input, output, spans, { x, y, w, h }) => {
    const { long, fps, crf, maxrate, preset, audio } = STEPS[1];
    const side = `trunc(min(${long},max(iw,ih))/2)*2`;
    const when = spans.map(([a, b]) => `between(t,${a.toFixed(2)},${b.toFixed(2)})`).join('+');
    const radius = Math.max(1, Math.min(12, Math.floor(h / 8)));
    return [
      '-hide_banner', '-loglevel', 'error', '-nostdin', '-y', '-i', input, '-sn', '-dn', '-map_metadata', '-1',
      '-filter_complex', `[0:v:0]format=yuv420p,split[a][b];[b]delogo=x=${x}:y=${y}:w=${w}:h=${h},crop=${w}:${h}:${x}:${y},` +
        `boxblur=luma_radius=${radius}:luma_power=2:chroma_radius=${Math.max(1, radius >> 1)}:chroma_power=2[c];` +
        `[a][c]overlay=x=${x}:y=${y}:enable='${when}',` +
        `scale=w='if(gte(iw,ih),${side},-2)':h='if(gte(iw,ih),-2,${side})':flags=lanczos[v]`,
      '-map', '[v]', '-map', '0:a:0?',
      '-fpsmax', String(fps), '-c:v', 'libx264', '-preset', preset, '-crf', String(crf), '-maxrate', maxrate,
      '-bufsize', maxrate.replace(/\d+/, n => String(Number(n) * 2)),
      '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', audio, '-ac', '2', '-movflags', '+faststart', '-threads', '2',
      '-f', 'mp4', output,
    ];
  };
  /**
   * Takes video `id`'s kill feed out where it shows (in the queue with the other videos, before them). 'hidden', 'clean'
   * (nothing to hide), 'skipped' (no ffmpeg here, or an encrypted video) or 'failed' (it couldn't be read or made).
   */
  function hideKillFeed(id) {
    if (!compress) return Promise.resolve('skipped');
    return new Promise(resolve => {
      queue.unshift([id, 0, resolve]);
      void next();
    });
  }
  async function hideOne(id) {
    if (!(await hasFfmpeg())) return 'skipped';
    for (let tries = 0; tries < 3; tries++) {
      const row = q.row.get(id);
      if (!row?.file) return 'failed';
      if (row.enc || !row.video) return 'skipped';
      const input = pathOf(row.file);
      let before;
      try {
        before = statSync(input).size;
      } catch {
        return 'failed';
      }
      const minutes = Math.max(10, Math.ceil(before / (10 * 1024 * 1024)) * 2);
      const size = await sizeOf(input);
      if (!size || size.w < 64 || size.h < 64) return 'failed';
      const bounds = feedBounds(size);
      const spans = await feedTimes(input, minutes * 60e3, bounds);
      if (!spans) return 'failed';
      if (!spans.length) return 'clean';
      const name = newName(id);
      const out = pathOf(name + '.part');
      const made = await run(withoutFeed(input, out, spans, bounds), minutes * 60e3);
      if (!made.ok) {
        rmSync(out, { force: true });
        log.error(`Video ${id}'s kill feed couldn't be taken out: ${made.error.trim().split('\n').pop()}`);
        return 'failed';
      }
      renameSync(out, pathOf(name));
      // Changed meanwhile (made smaller): done again on the new file.
      if (q.swap.run(name, statSync(pathOf(name)).size, 'video/mp4', Math.max(1, row.step ?? 0), id, row.file).changes === 0) {
        remove(name);
        continue;
      }
      // Nobody may play the one with names any more: gone at once, not kept for players part way through.
      remove(row.file);
      await makePoster(id).catch(() => {});
      return 'hidden';
    }
    return 'failed';
  }

  // ---------- Frames, for the picture check ----------
  // Runs ffmpeg and gives what it wrote out (null when it failed). Someone waits for it, unless it's in the `background`.
  const output = (args, timeoutMs, background = false) => new Promise(resolve => {
    const stdio = ['ignore', 'pipe', 'pipe'];
    let child;
    try {
      child = background ? inBackground(args, stdio) : spawn(ffmpeg, args, { stdio });
    } catch {
      return resolve({ out: null, error: '' });
    }
    const out = [];
    let error = '';
    child.stdout.on('data', chunk => out.push(chunk));
    child.stderr.on('data', chunk => { error = (error + chunk).slice(-4000); });
    const timer = setTimeout(() => child.kill('SIGKILL'), timeoutMs);
    child.on('error', () => { clearTimeout(timer); resolve({ out: null, error }); });
    child.on('close', code => { clearTimeout(timer); resolve({ out: code === 0 ? Buffer.concat(out) : null, error }); });
  });
  // How long a video file is, in seconds (0 when it doesn't say): ffmpeg with no output says so (and fails, as it was
  // given nothing to do).
  async function lengthOf(input, background) {
    const probe = await output(['-hide_banner', '-nostdin', '-i', input], 20e3, background);
    const [, h, m, sec] = probe.error.match(/Duration: (\d+):(\d+):([\d.]+)/) ?? [];
    return h == null ? 0 : Number(h) * 3600 + Number(m) * 60 + Number(sec);
  }
  /**
   * Up to `count` frames spread through a video file (JPEGs, 480 on the long side), for the picture check, one by one:
   * the next is taken while the check looks at the one before. None when ffmpeg isn't here or can't read it. `length`:
   * how long it is, when that's known already (see look).
   */
  async function* frames(name, { count = 4, length } = {}) {
    if (!(await hasFfmpeg())) return;
    const input = pathOf(name);
    length ??= await lengthOf(input);
    const times = length > 0.5 ? Array.from({ length: count }, (_, i) => length * (i + 0.5) / count) : [0];
    const take = at => output(['-hide_banner', '-loglevel', 'error', '-nostdin', '-ss', at.toFixed(2), '-i', input,
      '-frames:v', '1', '-vf', "scale='if(gte(iw,ih),480,-2)':'if(gte(iw,ih),-2,480)'", '-f', 'image2pipe', '-c:v', 'mjpeg',
      '-q:v', '4', 'pipe:1'], 20e3);
    let next = take(times.shift());
    try {
      while (next) {
        const { out } = await next;
        next = times.length ? take(times.shift()) : null;
        if (out?.length) yield out;
      }
    } finally {
      await next; // the check saw enough: the file may only go once ffmpeg is done with it
    }
  }

  // ---------- Fingerprints, for spotting the same clip sent twice ----------
  /**
   * Video `id`'s fingerprint: how long it is and what five frames spread through it look like (each as 64 bits: which of
   * its neighbouring patches is the brighter, in a 9×8 grey miniature). The same clip made smaller, re-encoded or with
   * its kill feed taken out gives nearly the same one (see sameClip). null when ffmpeg isn't here or can't read it.
   * `background`: nobody waits for it.
   */
  async function fingerprint(id, { count = 5, background = false } = {}) {
    const row = q.row.get(id);
    if (!row?.file || row.enc || !row.video || !(await hasFfmpeg())) return null;
    const input = pathOf(row.file);
    const length = await lengthOf(input, background);
    if (!(length > 0.5)) return null;
    const hashes = [];
    for (let i = 0; i < count; i++) {
      const { out } = await output(['-hide_banner', '-loglevel', 'error', '-nostdin', '-ss', (length * (i + 0.5) / count).toFixed(2),
        '-i', input, '-frames:v', '1', '-vf', 'scale=9:8:flags=area,format=gray', '-f', 'rawvideo', 'pipe:1'], 20e3, background);
      if (out?.length !== 72) return null;
      let bits = 0n;
      for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) bits = (bits << 1n) | (out[r * 9 + c] > out[r * 9 + c + 1] ? 1n : 0n);
      hashes.push(bits.toString(16).padStart(16, '0'));
    }
    return `${length.toFixed(2)}:${hashes.join(',')}`;
  }

  // ---------- First frames ----------
  // A video file's first frame, a JPEG at most `side` on its long side; null when it can't be read.
  async function firstFrame(input, side) {
    const { out } = await output(['-hide_banner', '-loglevel', 'error', '-nostdin', '-i', input,
      '-frames:v', '1', '-vf', `scale='if(gte(iw,ih),min(${side},iw),-2)':'if(gte(iw,ih),-2,min(${side},ih))'`,
      '-f', 'image2pipe', '-c:v', 'mjpeg', '-q:v', '5', 'pipe:1'], 30e3);
    return out?.length ? out : null;
  }
  /**
   * What a video just received (`name`, see receive) is, for a story: { length (seconds, 0 when it doesn't say),
   * poster (its first frame; null when it can't be read) }. null without ffmpeg here.
   */
  async function look(name) {
    if (!(await hasFfmpeg())) return null;
    const [length, poster] = await Promise.all([lengthOf(pathOf(name)), firstFrame(pathOf(name), 1280)]);
    return { length, poster };
  }
  /**
   * Keeps video `id`'s first frame (a JPEG, 640 on the long side) as its poster, shown in the chat before it plays.
   * Whether it was made; one that can't be read gets an empty poster (none shown, and not tried again).
   */
  async function makePoster(id) {
    const row = q.row.get(id);
    if (!row?.file || row.enc || !row.video || !(await hasFfmpeg())) return false;
    const out = await firstFrame(pathOf(row.file), 640);
    q.setPoster.run(out?.length ? out : Buffer.alloc(0), id);
    return Boolean(out?.length);
  }
  // Videos sent before posters: given one a few at a time, the newest first.
  async function postersForOld() {
    if (!(await hasFfmpeg())) return;
    for (;;) {
      const ids = q.noPoster.all().map(r => r.id);
      if (!ids.length) return;
      for (const id of ids) {
        await makePoster(id).catch(error => {
          log.error(`Video ${id} got no poster:`, error.message);
          q.setPoster.run(Buffer.alloc(0), id);
        });
        await new Promise(resolve => setTimeout(resolve, 200));
      }
    }
  }

  // ---------- Housekeeping ----------
  // Files no picture names any more (their message or channel was deleted, or they were never sent): removed once
  // they're an hour old (so one just uploaded isn't), and unfinished uploads after a day.
  function sweep() {
    try {
      const used = new Set(q.files.all().map(r => r.file));
      for (const name of readdirSync(dir)) {
        if (used.has(name) || (retired.get(name) ?? 0) > now()) continue;
        const path = pathOf(name);
        let age;
        try {
          age = now() - statSync(path).mtimeMs;
        } catch {
          continue;
        }
        if (age > (name.endsWith('.part') ? 24 * 3600e3 : 3600e3)) rmSync(path, { force: true });
      }
    } catch (error) {
      log.error('Media sweep failed:', error.message);
    }
  }
  // Videos sent before they were kept as files: moved out of the database a few at a time (and made smaller).
  async function moveOldVideos() {
    for (;;) {
      const ids = q.oldVideos.all().map(r => r.id);
      if (!ids.length) return;
      for (const id of ids) {
        const old = q.oldVideo.get(id);
        if (!old) continue;
        const name = newName(id);
        writeFileSync(pathOf(name), old.image);
        if (q.moveOut.run(name, old.image.byteLength, id).changes === 0) remove(name);
        else if (!old.enc) {
          compressLater(id);
          await makePoster(id).catch(() => {});
        }
        await new Promise(resolve => setTimeout(resolve, 200));
      }
    }
  }
  // Started by the server (not in tests).
  function start() {
    setTimeout(sweep, 5 * 60e3).unref();
    setInterval(sweep, 3600e3).unref();
    setTimeout(() => moveOldVideos().catch(error => log.error('Moving old videos failed:', error.message)), 2 * 60e3).unref();
    // Not at once: an update runs a copy of the server for a few minutes, which would start on them too and be stopped.
    setTimeout(pickUp, 5 * 60e3).unref();
    setTimeout(age, 10 * 60e3).unref();
    setTimeout(() => postersForOld().catch(error => log.error('Video posters failed:', error.message)), 3 * 60e3).unref();
    setInterval(age, 6 * 3600e3).unref();
  }

  return { receive, hashOf, link, signed, opened, send, frames, look, shrinkStory, pathOf, fingerprint, makePoster, hideKillFeed, hidesKillFeed: compress, postersForOld, compressLater, pickUp, age, sweep, start, remove, moveOldVideos, idle: () => !busy && !queue.length, dir };
}
