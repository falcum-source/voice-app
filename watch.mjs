import { execFile } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { promisify } from 'node:util';
import { randomBytes } from 'node:crypto';
import { watchPage } from './watch-page.mjs';

// Releases include a prebuilt archive. A source checkout can build the same
// download locally without exposing the extension directory as static files.
async function extensionArchive() {
  try {
    return await readFile(new URL('./Follow-Host.zip', import.meta.url));
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    const files = ['manifest.json', 'bridge.js', 'source.js', 'worker.js', 'README.md'];
    const { stdout } = await promisify(execFile)('zip', ['-q', '-', ...files], {
      cwd: new URL('../follow-host/', import.meta.url), encoding: 'buffer',
    });
    return stdout;
  }
}

// A fragment carries only a short-lived seat in one call, never the app login.
// Keep one stream per seat and one playback clock per LiveKit room.
export function watchTogether(app, { route, limiter, liveKit, fail }) {
  const tickets = new Map(), rooms = new Map();
  function send(room, seat) {
    if (!seat.stream) return;
    const { host, video, playing, position, at, rate } = room;
    const state = host ? {
      host: host.name, mine: host === seat, video, playing, rate,
      position: position + (playing ? (Date.now() - at) * rate / 1000 : 0),
    } : {};
    if (!seat.stream.write('data: ' + JSON.stringify(state) + '\n\n')) seat.stream.destroy();
  }
  function broadcast(room) {
    for (const seat of room.seats) send(room, seat);
  }
  function remove(seat) {
    const { room } = seat;
    tickets.delete(seat.key);
    room.seats.delete(seat);
    seat.stream?.end();
    if (room.host === seat) {
      room.host = null;
      broadcast(room);
    }
    if (!room.seats.size) rooms.delete(room.id);
  }
  // Check membership once per room, including when a browser is backgrounded.
  async function check(room) {
    if (room.checking) return;
    room.checking = true;
    try {
      const seats = [...room.seats];
      const ids = await liveKit.participants(room.id);
      for (const seat of seats) {
        if (!ids.includes(seat.id) || Date.now() >= seat.expires) remove(seat);
        else if (seat.stream) seat.stream.write(': keepalive\n\n');
      }
    } finally {
      room.checking = false;
    }
  }
  setInterval(() => {
    for (const room of rooms.values()) void check(room).catch(() => {});
  }, 10000).unref();

  let archive;
  app.get('/watch/Follow-Host.zip', async (_, res) => {
    archive ??= extensionArchive().catch(error => {
      archive = null;
      throw error;
    });
    const data = await archive;
    res.set('cache-control', 'no-cache').attachment('Follow-Host.zip').send(data);
  });

  app.get('/watch', (_, res) => res.set({
    'cache-control': 'no-store', 'referrer-policy': 'strict-origin-when-cross-origin',
  }).type('html').send(watchPage));

  function getSeat(req) {
    const seat = tickets.get(req.body.ticket);
    if (!seat || Date.now() >= seat.expires) fail(403, 'Reopen Watch together from your call.');
    return seat;
  }
  app.post('/api/watch/events', limiter(120, 60000), (req, res) => {
    const seat = getSeat(req);
    seat.stream?.end();
    seat.stream = res;
    seat.expires = Infinity;
    res.on('close', () => {
      if (seat.stream !== res) return;
      seat.stream = null;
      const { room } = seat;
      if (room.host === seat && room.playing) {
        room.position += (Date.now() - room.at) * room.rate / 1000;
        room.playing = false;
        broadcast(room);
      }
      seat.expires = Date.now() + 15000;
    });
    res.set({ 'content-type': 'text/event-stream', 'cache-control': 'no-store, no-transform',
      'x-accel-buffering': 'no' });
    send(seat.room, seat);
  });
  app.post('/api/watch/control', limiter(180, 60000, req => tickets.get(req.body.ticket)?.id ?? req.ip), route(req => {
    const seat = getSeat(req), { room } = seat;
    const { action, video, position, playing, rate } = req.body;
    if (!seat.stream || (room.host && room.host !== seat)) fail(403, 'Only the host can control playback.');
    const validVideo = typeof video === 'string' && /^[\w-]{11}$/.test(video);
    if (action === 'idle' && room.host === seat) {
      if (!room.playing) return;
      room.position += (Date.now() - room.at) * room.rate / 1000;
      room.playing = false;
    } else if (action === 'start' && !room.host && validVideo) {
      Object.assign(room, { host: seat, video, position: 0, playing: false, rate: 1, at: Date.now() });
    } else if (action === 'end' && room.host) {
      room.host = null;
    } else if (((action === 'sync' && room.host) || (action === 'follow' && validVideo)) &&
        Number.isFinite(position) && position >= 0 &&
        position < 1e9 && typeof playing === 'boolean' && Number.isFinite(rate) && rate > 0 && rate <= 4) {
      if (action === 'follow') Object.assign(room, { host: seat, video });
      Object.assign(room, { position, playing, rate, at: Date.now() });
    } else fail(400, 'Invalid playback update.');
    broadcast(room);
  }));

  return async (id, user) => {
    if (!(await liveKit.participants(id)).includes(user.id)) fail(403, 'Join the call first.');
    const room = rooms.get(id) ?? { id, seats: new Set() };
    rooms.set(id, room);
    const key = randomBytes(32).toString('base64url');
    const seat = { room, key, id: user.id, name: user.username, expires: Date.now() + 120000 };
    tickets.set(key, seat);
    room.seats.add(seat);
    return { ticket: key };
  };
}
