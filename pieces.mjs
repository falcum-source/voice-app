// Pictures, videos and files in small pieces, for networks that cut a connection after its first few kilobytes
// (Russia has done this to many foreign servers since 2025: small requests work, pictures and uploads hang).
// On such a network the app (see api.dart) gets everything in pieces of a few KB, each over a new connection:
//  - downloads: any GET answered with bytes is answered in part when the request has a Range header;
//  - uploads: the bytes go up in pieces (POST /api/uploads, then PUT /api/uploads/:id?at=…), then the app makes its
//    usual upload request with `x-upload: <id>` and no body, and it is handled as if the bytes had come with it,
//    through the same route, limits and checks.
import { IncomingMessage } from 'node:http';
import { createReadStream, readdirSync, statSync, mkdirSync, openSync, closeSync, ftruncateSync, writeSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createHash, randomBytes } from 'node:crypto';
import express from 'express';

const MAX_UPLOAD_BYTES = 300 * 1024 * 1024; // above every upload limit; each route still applies its own
const MAX_PIECE_BYTES = 64 * 1024;
const LARGE_PIECE_BYTES = 512 * 1024;
const UPLOAD_MS = 3600e3; // an upload not finished within an hour is dropped
const UPLOAD_LIFE_MS = 6 * 3600e3; // nor one still going this long after it started, however it's kept alive
const OPEN_BYTES_EVERYONE = 12 * 1024 * 1024 * 1024; // all open uploads together, what has really arrived: the disk isn't endless
const OPEN_PER_SIGN_IN = 8;
// And for one account over all its sign-ins (signing in again and again doesn't give more room).
const OPEN_PER_ACCOUNT = 16;
const OPEN_BYTES_PER_ACCOUNT = 1024 * 1024 * 1024;

export function createPieces({ dir = join(tmpdir(), 'destinova-uploads'), now = Date.now } = {}) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  // The sessions live in memory. After a server restart, clean up only
  // expired temporary files from this uploader, never other directory entries.
  const leftovers = new Set(readdirSync(dir).filter(name => /^upload-[A-Za-z0-9_-]{22}\.part$/.test(name)));
  function sweep() {
    for (const name of leftovers) {
      const path = join(dir, name);
      try {
        const file = statSync(path, { throwIfNoEntry: false });
        if (file && Date.now() - file.mtimeMs <= UPLOAD_MS) continue;
        if (file?.isFile()) rmSync(path, { force: true });
        leftovers.delete(name);
      } catch {
        // Retry busy files on the next cleanup.
      }
    }
  }
  sweep();
  const uploads = new Map();
  // Only a matching live sign-in can discover or continue an upload. Store
  // a digest of the credential, never retain a bearer token in the queue.
  const owner = req => createHash('sha256').update(req.get('authorization') ?? '').digest('hex');
  function owned(req, id) {
    const upload = uploads.get(id);
    if (!upload || upload.authorization !== owner(req)) return;
    if (old(upload)) {
      drop(id);
      return;
    }
    return upload;
  }

  const old = upload => now() - upload.at > UPLOAD_MS || now() - (upload.started ?? upload.at) > UPLOAD_LIFE_MS;
  const drop = id => {
    const upload = uploads.get(id);
    if (!upload) return;
    uploads.delete(id);
    rmSync(upload.path, { force: true });
  };
  const timer = setInterval(() => {
    sweep();
    for (const [id, upload] of uploads) if (old(upload)) drop(id);
  }, 600e3);
  timer.unref?.();

  // Any bytes answered to a GET with a Range header: only the part asked for. (Files sent with res.sendFile already
  // do this themselves, and so do answers that are already partial.)
  function ranges(req, res, next) {
    if (req.method !== 'GET' || !req.headers.range) return next();
    const end = res.end;
    res.end = function (chunk, ...rest) {
      if (res.statusCode === 200 && !res.headersSent && chunk instanceof Uint8Array) {
        const ranges = req.range(chunk.length, { combine: true });
        if (ranges === -1) {
          res.status(416).set('content-range', `bytes */${chunk.length}`).removeHeader('content-length');
          return end.call(res);
        }
        if (Array.isArray(ranges) && ranges.type === 'bytes' && ranges.length === 1) {
          const { start, end: last } = ranges[0];
          res.status(206).set({
            'content-range': `bytes ${start}-${last}/${chunk.length}`,
            'content-length': String(last - start + 1),
            'accept-ranges': 'bytes',
          });
          return end.call(res, chunk.subarray(start, last + 1), ...rest.filter(r => typeof r === 'function'));
        }
      }
      return end.call(res, chunk, ...rest);
    };
    next();
  }

  // A test download for the app: bigger than such networks let through on one connection, so when it stalls while
  // small requests work, the app switches to pieces.
  const probe = randomBytes(48 * 1024);
  function routes(app, { auth, route, fail, limiter }) {
    app.get('/api/probe', (_req, res) => res.set('content-type', 'application/octet-stream').end(probe));

    // Starts an upload of `size` bytes; the pieces go to PUT /api/uploads/:id?at=<offset>.
    app.post('/api/uploads', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      const size = req.body?.size;
      if (!Number.isInteger(size) || size < 1 || size > MAX_UPLOAD_BYTES) fail(413, 'That’s too big to send.');
      const authorization = owner(req);
      // A digest of the actual wire bytes. For DMs this is randomized
      // ciphertext, so the server learns no plaintext fingerprint.
      const resume = req.body?.resume;
      const piece = resume == null ? null : Number(req.body?.piece);
      if (resume != null && (typeof resume !== 'string' || !/^[0-9a-f]{64}$/.test(resume)
          || ![8000, LARGE_PIECE_BYTES].includes(piece))) fail(400, 'Bad upload.');
      let open = 0;
      for (const [id, u] of uploads) {
        if (u.authorization !== authorization) continue;
        if (old(u)) {
          drop(id);
          continue;
        }
        if (resume && u.resume === resume && u.size === size && u.piece === piece) {
          // A resume key is only a hint based on the ends of the file.
          // Verify every accepted block in the prefix on the client. Rotate
          // the id so a stale connection cannot modify the restored upload.
          const proof = createHash('sha256');
          for (let at = 0; at < u.offset; at += piece) proof.update(u.got.get(at).hash, 'hex');
          for (const at of u.got.keys()) if (at >= u.offset) u.got.delete(at);
          u.received = u.offset;
          const fresh = randomBytes(16).toString('base64url');
          uploads.delete(id);
          uploads.set(fresh, u);
          return { id: fresh, piece, offset: u.offset, proof: proof.digest('hex') };
        }
        open++;
      }
      if (open >= OPEN_PER_SIGN_IN) fail(429, 'Too many uploads at once. Wait for one to finish.');
      let mine = 0, bytes = size, everyone = 0;
      for (const u of uploads.values()) {
        everyone += u.received ?? 0; // only what's really here: asking for room without sending anything fills nothing
        if (u.user === req.user.id) { mine++; bytes += u.size; }
      }
      if (mine >= OPEN_PER_ACCOUNT || bytes > OPEN_BYTES_PER_ACCOUNT) fail(429, 'Too many uploads at once. Wait for one to finish.');
      if (everyone > OPEN_BYTES_EVERYONE) fail(503, 'Lots of uploads right now. Try again in a minute.');
      const id = randomBytes(16).toString('base64url');
      const path = join(dir, `upload-${id}.part`);
      const fd = openSync(path, 'wx', 0o600);
      try { ftruncateSync(fd, size); } finally { closeSync(fd); }
      uploads.set(id, { path, size, piece, resume, offset: 0, got: new Map(), authorization, user: req.user.id, at: now(), started: now() });
      return resume ? { id, piece, offset: 0 } : { id, piece: MAX_PIECE_BYTES };
    }));

    const pieceBody = express.raw({ type: () => true, limit: LARGE_PIECE_BYTES });
    app.put('/api/uploads/:id', auth, pieceBody, route(req => {
      const upload = owned(req, req.params.id);
      if (!upload) fail(404, 'That upload is gone. Try again.');
      const at = Number(req.query.at);
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      if (!Number.isInteger(at) || at < 0 || !bytes.length || at + bytes.length > upload.size) fail(400, 'Bad piece.');
      if (upload.piece) {
        if (at % upload.piece || bytes.length !== Math.min(upload.piece, upload.size - at)) fail(400, 'Bad piece.');
      } else if (bytes.length > MAX_PIECE_BYTES) fail(413, 'Bad piece.');
      const hash = createHash('sha256').update(bytes).digest('hex');
      const seen = upload.got.get(at);
      if (seen) {
        if (seen.hash !== hash) fail(409, 'That piece changed. Try again.');
        return { offset: upload.offset };
      }
      if (!upload.piece) {
        // Legacy clients can pick arbitrary chunk sizes. Reject partial
        // overlaps, including writes across a previously accepted range.
        if (at < upload.offset) fail(409, 'Overlapping piece.');
        for (const [pos, part] of upload.pending ?? []) {
          if (at < part && pos < at + bytes.length) fail(409, 'Overlapping piece.');
        }
      }
      if (upload.got.size >= 65536) fail(413, 'Too many pieces.');
      let everyone = bytes.length;
      for (const u of uploads.values()) everyone += u.received ?? 0;
      if (everyone > OPEN_BYTES_EVERYONE) fail(503, 'Lots of uploads right now. Try again in a minute.');
      const fd = openSync(upload.path, 'r+');
      try {
        let written = 0;
        while (written < bytes.length) {
          const n = writeSync(fd, bytes, written, bytes.length - written, at + written);
          if (!n) throw new Error('Unable to write upload piece');
          written += n;
        }
      } finally { closeSync(fd); }
      upload.got.set(at, { hash, end: at + bytes.length });
      upload.received = (upload.received ?? 0) + bytes.length;
      // Only a contiguous chain of received ranges can finish the upload.
      // Counting bytes allows overlaps to mask an unwritten hole.
      if (!upload.piece && at > upload.offset) (upload.pending ??= new Map()).set(at, at + bytes.length);
      while (upload.got.has(upload.offset)) {
        upload.pending?.delete(upload.offset);
        upload.offset = upload.got.get(upload.offset).end;
      }
      upload.at = now();
      return { offset: upload.offset };
    }));
  }

  // An upload request with `x-upload`: handled again by `app` as if the uploaded bytes were its body.
  function replay(app) {
    return (req, res, next) => {
      const id = req.get('x-upload');
      if (!id) return next();
      const upload = owned(req, id);
      if (!upload || upload.offset !== upload.size) {
        return res.status(400).json({ error: 'That upload didn’t finish. Try again.' });
      }
      uploads.delete(id);
      const whole = new IncomingMessage(req.socket);
      whole.method = req.method;
      whole.url = req.originalUrl ?? req.url;
      whole.httpVersion = req.httpVersion;
      whole.httpVersionMajor = req.httpVersionMajor;
      whole.httpVersionMinor = req.httpVersionMinor;
      const headers = { ...req.headers, 'content-length': String(upload.size) };
      delete headers['x-upload'];
      delete headers['transfer-encoding'];
      whole.headers = headers;
      whole.rawHeaders = Object.entries(headers).flatMap(([k, v]) => [k, String(v)]);
      // The file is only opened once something reads the bytes: a video's is moved to its place instead, as it is (see
      // receive in media.mjs).
      whole.uploaded = { path: upload.path, size: upload.size };
      let file, closed = false;
      const open = () => {
        file = createReadStream(upload.path);
        file.on('data', chunk => { if (!whole.push(chunk)) file.pause(); });
        file.on('end', () => { whole.complete = true; whole.push(null); });
        file.on('error', error => whole.destroy(error));
        file.on('close', () => rmSync(upload.path, { force: true }));
      };
      whole._read = () => {
        if (file) file.resume();
        else if (!closed) open();
      };
      res.on('close', () => {
        closed = true;
        file?.destroy();
        rmSync(upload.path, { force: true });
        // The app went away: whatever is still reading the bytes hears so, as with an ordinary request, instead of
        // waiting for the rest for good (and leaving its half-written file open).
        if (!res.writableFinished) whole.destroy();
      });
      // Express points res.req at `whole`; Node 24's server checks on finish that it is the request it parsed, and
      // otherwise never answers (the request hangs). Put the real one back first.
      res.prependListener('finish', () => { res.req = req; });
      app.handle(whole, res, error => (error ? next(error) : res.headersSent || res.status(404).end()));
    };
  }

  function discard(req) {
    const authorization = owner(req);
    for (const [id, u] of uploads) if (u.authorization === authorization) drop(id);
  }

  return { ranges, routes, replay, discard, close: () => clearInterval(timer) };
}
