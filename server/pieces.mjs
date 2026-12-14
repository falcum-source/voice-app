// Pictures, videos and files in small pieces, for networks that cut a connection after its first few kilobytes
// (Russia has done this to many foreign servers since 2025: small requests work, pictures and uploads hang).
// On such a network the app (see api.dart) gets everything in pieces of a few KB, each over a new connection:
//  - downloads: any GET answered with bytes is answered in part when the request has a Range header;
//  - uploads: the bytes go up in pieces (POST /api/uploads, then PUT /api/uploads/:id?at=…), then the app makes its
//    usual upload request with `x-upload: <id>` and no body, and it is handled as if the bytes had come with it,
//    through the same route, limits and checks.
import { IncomingMessage } from 'node:http';
import { createReadStream, mkdirSync, openSync, closeSync, ftruncateSync, writeSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { randomBytes } from 'node:crypto';
import express from 'express';

const MAX_UPLOAD_BYTES = 300 * 1024 * 1024; // above every upload limit; each route still applies its own
const MAX_PIECE_BYTES = 64 * 1024;
const UPLOAD_MS = 3600e3; // an upload not finished within an hour is dropped
const OPEN_PER_SIGN_IN = 8;

export function createPieces({ dir = join(tmpdir(), 'destinova-uploads'), now = Date.now } = {}) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const uploads = new Map(); // id → { path, size, got: Set of offsets, bytes, authorization, at }

  const drop = id => {
    const upload = uploads.get(id);
    if (!upload) return;
    uploads.delete(id);
    rmSync(upload.path, { force: true });
  };
  const timer = setInterval(() => {
    for (const [id, upload] of uploads) if (now() - upload.at > UPLOAD_MS) drop(id);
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
  function routes(app, { auth, route, fail }) {
    app.get('/api/probe', (_req, res) => res.set('content-type', 'application/octet-stream').end(probe));

    // Starts an upload of `size` bytes; the pieces go to PUT /api/uploads/:id?at=<offset>.
    app.post('/api/uploads', auth, route(req => {
      const size = Number(req.body?.size);
      if (!Number.isInteger(size) || size < 1 || size > MAX_UPLOAD_BYTES) fail(413, 'That’s too big to send.');
      const authorization = req.get('authorization');
      if ([...uploads.values()].filter(u => u.authorization === authorization).length >= OPEN_PER_SIGN_IN) {
        fail(429, 'Too many uploads at once. Wait for one to finish.');
      }
      const id = randomBytes(16).toString('base64url');
      const path = join(dir, id);
      const fd = openSync(path, 'wx', 0o600);
      try { ftruncateSync(fd, size); } finally { closeSync(fd); }
      uploads.set(id, { path, size, got: new Set(), bytes: 0, authorization, at: now() });
      return { id, piece: MAX_PIECE_BYTES };
    }));

    const pieceBody = express.raw({ type: () => true, limit: MAX_PIECE_BYTES });
    app.put('/api/uploads/:id', auth, pieceBody, route(req => {
      const upload = uploads.get(req.params.id);
      if (!upload || upload.authorization !== req.get('authorization')) fail(404, 'That upload is gone. Try again.');
      const at = Number(req.query.at);
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      if (!Number.isInteger(at) || at < 0 || !bytes.length || at + bytes.length > upload.size) fail(400, 'Bad piece.');
      const fd = openSync(upload.path, 'r+');
      try { writeSync(fd, bytes, 0, bytes.length, at); } finally { closeSync(fd); }
      if (!upload.got.has(at)) {
        upload.got.add(at);
        upload.bytes += bytes.length;
      }
      upload.at = now();
      return {};
    }));
  }

  // An upload request with `x-upload`: handled again by `app` as if the uploaded bytes were its body.
  function replay(app) {
    return (req, res, next) => {
      const id = req.get('x-upload');
      if (!id) return next();
      const upload = uploads.get(id);
      if (!upload || upload.authorization !== req.get('authorization') || upload.bytes !== upload.size) {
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
      const file = createReadStream(upload.path);
      file.on('data', chunk => { if (!whole.push(chunk)) file.pause(); });
      file.on('end', () => { whole.complete = true; whole.push(null); });
      file.on('error', error => whole.destroy(error));
      file.on('close', () => rmSync(upload.path, { force: true }));
      whole._read = () => file.resume();
      res.on('close', () => { file.destroy(); rmSync(upload.path, { force: true }); });
      // Express points res.req at `whole`; Node 24's server checks on finish that it is the request it parsed, and
      // otherwise never answers (the request hangs). Put the real one back first.
      res.prependListener('finish', () => { res.req = req; });
      app.handle(whole, res, error => (error ? next(error) : res.headersSent || res.status(404).end()));
    };
  }

  return { ranges, routes, replay, close: () => clearInterval(timer) };
}
