// LiveKit carries the live audio. This server only hands out short-lived access tokens (signed with the LiveKit
// API secret) and asks LiveKit who is in each room. Works the same with LiveKit Cloud or a self-hosted server:
// only LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET change.
import { createHash, createHmac, timingSafeEqual } from 'node:crypto';

const b64 = value => Buffer.from(typeof value === 'string' ? value : JSON.stringify(value)).toString('base64url');

export function signToken({ apiKey, apiSecret }, { identity, name, metadata, grants, ttlSeconds = 6 * 3600 }) {
  const now = Math.floor(Date.now() / 1000);
  const body = { iss: apiKey, nbf: now - 10, exp: now + ttlSeconds, ...(identity && { sub: identity, jti: identity + ':' + now }), ...(name && { name }),
    ...(metadata && { metadata }), video: grants };
  const unsigned = b64({ alg: 'HS256', typ: 'JWT' }) + '.' + b64(body);
  return unsigned + '.' + createHmac('sha256', apiSecret).update(unsigned).digest('base64url');
}

// A message LiveKit posted to our webhook address (its `webhook` setting: it says the moment someone joins or leaves
// a room, or starts or stops sharing). Returns the event, or null when it isn't LiveKit's: the Authorization header
// is a token signed with our API secret (as the ones we make), valid for a few minutes, that holds the SHA-256 of
// the body exactly as sent.
export function readWebhook({ apiKey, apiSecret }, authorization, body, now = Date.now()) {
  if (!apiSecret || !Buffer.isBuffer(body)) return null;
  const [head, claims, signature, ...more] = String(authorization ?? '').replace(/^Bearer\s+/i, '').split('.');
  if (!head || !claims || !signature || more.length) return null;
  try {
    if (JSON.parse(Buffer.from(head, 'base64url').toString()).alg !== 'HS256') return null;
    const expected = createHmac('sha256', apiSecret).update(head + '.' + claims).digest();
    const given = Buffer.from(signature, 'base64url');
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) return null;
    const said = JSON.parse(Buffer.from(claims, 'base64url').toString());
    const seconds = now / 1000;
    if (said.iss !== apiKey || !(said.exp > seconds - 60) || said.nbf > seconds + 60) return null;
    if (said.sha256 !== createHash('sha256').update(body).digest('base64')) return null;
    const event = JSON.parse(body.toString('utf8'));
    return event && typeof event === 'object' ? event : null;
  } catch {
    return null;
  }
}

// How someone in a voice room is doing, for the people who aren't in it: their microphone off, deafened, sharing their
// screen. [said] is what their app told the server (POST /api/rooms/:id/state: push to talk only silences the
// microphone between presses, and deafened isn't visible to LiveKit); without it, as from older apps, the microphone
// track tells. A moderator's mute (no publishing) is off too. LiveKit's JSON may give enums as names or numbers
// (TrackSource: MICROPHONE 2, SCREEN_SHARE 3).
export function voiceState(p, said = null) {
  if (!p && !said) return {}; // LiveKit didn't say: nothing rather than everyone muted
  const tracks = Array.isArray(p?.tracks) ? p.tracks : [];
  const is = (t, name, n) => t?.source === name || t?.source === n;
  const deafened = said?.deafened === true;
  const cantTalk = (p?.permission?.canPublish ?? p?.permission?.can_publish) === false;
  const micOff = said ? said.micOff === true : !tracks.some(t => is(t, 'MICROPHONE', 2) && !t.muted);
  return { muted: Boolean(micOff || deafened || cantTalk), deafened, sharing: tracks.some(t => is(t, 'SCREEN_SHARE', 3)) };
}

export function liveKit(config) {
  const ready = Boolean(config.url && config.apiKey && config.apiSecret);
  // The server API lives on the same host as the client address, over http(s) instead of ws(s).
  const apiBase = ready ? config.url.replace(/^ws(s?):\/\//, 'http$1://').replace(/\/$/, '') : '';

  async function call(method, body, grants) {
    const token = signToken(config, { grants, ttlSeconds: 60 });
    const response = await fetch(`${apiBase}/twirp/livekit.RoomService/${method}`, {
      method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' }, body: JSON.stringify(body),
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) {
      await response.body?.cancel();
      if (response.status === 404) return null; // room not running
      throw new Error(`LiveKit ${method} answered ${response.status}`);
    }
    return response.json();
  }

  let checked = { at: 0, result: null };
  const occupantCache = new Map();
  // The asks to LiveKit that are under way, by room: everyone who wants to know meanwhile waits for the same one
  // (after a change, everyone with the group open asks at the same moment).
  const asks = new Map();
  // When LiveKit last told us of a change itself (see webhook below): for ten minutes from then it's trusted to, and
  // answers are kept longer. (Not for good: if its messages stop coming, it's asked as often as before again.)
  let pushedAt = 0;
  const pushing = () => Date.now() - pushedAt < 10 * 60e3;
  const keepMs = () => pushing() ? 15000 : 2000;
  const forget = room => { occupantCache.delete(room); asks.delete(room); };
  // Everyone in a room as LiveKit describes them (identity, tracks, attributes, permission).
  async function listPeople(room) {
    const result = await call('ListParticipants', { room }, { room, roomAdmin: true });
    return result?.participants ?? [];
  }
  async function people(room) {
    if (!ready) return [];
    try {
      return await listPeople(room);
    } catch { return []; }
  }
  // One room needs only ListParticipants. For a list, share discovery across
  // all readers, then give only the running rooms individual promises. A reader
  // interested in just one room never waits for a different participant list.
  function askRooms(rooms) {
    const batch = { people: new Map(), failed: new Set() };
    for (const room of rooms) asks.set(room, batch);
    function save(room, found) {
      if (asks.get(room) !== batch) return; // forgotten while listing people
      occupantCache.delete(room); // put the newest answers last for eviction
      occupantCache.set(room, { at: Date.now(), ids: found.map(p => p.identity),
        people: found.length ? new Map(found.map(p => [p.identity, p])) : null });
      asks.delete(room);
    }
    function failed(room) {
      if (asks.get(room) !== batch) return;
      asks.delete(room);
      batch.failed.add(room);
    }
    function read(room) {
      batch.people.set(room, listPeople(room).then(found => save(room, found)).catch(() => failed(room)));
    }
    if (rooms.length === 1) return read(rooms[0]);
    batch.listed = call('ListRooms', { names: rooms }, { roomList: true }).then(list => {
      const busy = new Set((list?.rooms ?? []).map(r => r.name));
      for (const room of rooms) {
        if (asks.get(room) !== batch) continue; // forgotten during discovery
        if (busy.has(room)) read(room);
        else save(room, []);
      }
    }).catch(() => {
      for (const room of rooms) failed(room);
    });
  }
  // Retry invalidated reads. A failed room stays unknown until the next request.
  async function refresh(rooms) {
    for (let round = 0; round < 3; round++) {
      const fresh = Date.now() - keepMs();
      const needed = rooms.filter(room => !(occupantCache.get(room)?.at > fresh));
      if (!needed.length) return;
      const unasked = needed.filter(room => !asks.has(room));
      if (unasked.length) askRooms(unasked);
      const batches = needed.map(room => asks.get(room));
      const active = new Set(batches);
      await Promise.all([...active].map(batch => batch.listed));
      const pending = [];
      for (let i = 0; i < needed.length; i++) {
        const people = batches[i].people.get(needed[i]);
        if (people) pending.push(people);
      }
      await Promise.all(pending);
      for (const batch of active) {
        if (batch.failed.size) rooms = rooms.filter(room => !batch.failed.has(room));
      }
    }
  }
  return {
    ready,
    // Whether LiveKit accepts our keys (checked at most once a minute): 'ok', 'not set up' or 'keys rejected'.
    async status() {
      if (!ready) return 'not set up';
      if (Date.now() - checked.at < 60e3) return checked.result;
      let result;
      try {
        const token = signToken(config, { grants: { roomList: true }, ttlSeconds: 60 });
        const response = await fetch(`${apiBase}/twirp/livekit.RoomService/ListRooms`, {
          method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' }, body: '{}', signal: AbortSignal.timeout(5000),
        });
        result = response.ok ? 'ok' : response.status === 401 ? 'keys rejected' : `LiveKit answered ${response.status}`;
      } catch { result = 'LiveKit unreachable'; }
      checked = { at: Date.now(), result };
      return result;
    },
    url: config.url,
    // Only needed to get in: LiveKit refreshes it while connected, so it can be short-lived. A removed member's
    // old pass stops working within minutes.
    // The device id goes in the participant's metadata, so a copy of you left behind by a closed app can be found.
    // With canPublish false (someone muted) they can listen but not talk or share their screen.
    // There's deliberately no canPublishSources list: microphone, camera and screen share are all allowed, and a
    // moderator's mute (canPublish false) blocks all three, the camera included.
    // [moved]: a moderator moved them into a room they can't join themselves (kept in the metadata too).
    joinToken: (room, identity, name, device, { canPublish = true, moved = false } = {}) => signToken(config, {
      identity, name, ttlSeconds: 15 * 60,
      ...((device || moved) && { metadata: JSON.stringify({ device, ...(moved && { moved }) }) }),
      grants: { room, roomJoin: true, canPublish, canSubscribe: true, canPublishData: true },
    }),
    // Lets someone already in a room talk, or stops them (LiveKit takes their microphone and screen off at once).
    // Nothing happens if they aren't in it. False when LiveKit didn't take it.
    async setCanPublish(room, identity, canPublish) {
      if (!ready) return;
      try {
        await call('UpdateParticipant', { room, identity, permission: { canSubscribe: true, canPublish, canPublishData: true } },
          { room, roomAdmin: true });
        return true;
      } catch {
        return false;
      } finally {
        forget(room);
      }
    },
    // A message posted to our webhook address: the event if it's really LiveKit's (see readWebhook), else null.
    webhook(authorization, body) {
      const event = ready ? readWebhook(config, authorization, body) : null;
      if (event) pushedAt = Date.now();
      return event;
    },
    // Whether LiveKit tells us of changes itself (it has, in the last ten minutes).
    get pushing() { return pushing(); },
    // Who is in each of these rooms: a map from room to identities (our user ids). One request finds which rooms are
    // running (most aren't), and only those are asked who's in them. A single room is asked directly.
    // Answers are reused for two seconds, since
    // everyone with the group open asks every few seconds; for fifteen once LiveKit tells us of changes itself (the
    // room is then forgotten the moment anything happens in it).
    // Every running room is asked, whatever its num_participants says: a self-hosted LiveKit can list a room with
    // people in it as 0, and then everyone not in it saw it empty (only LiveKit Cloud's count could be trusted).
    // [wait] (ms): answer by then even if LiveKit hasn't yet, with what was known before (empty rooms if nothing);
    // its answer still comes into the cache for the next ask. Lists that only show who's in voice (the DM list, the
    // server list) use it: a new message's notification waits for those lists, and a slow LiveKit held it back.
    async occupants(rooms, { wait = Infinity } = {}) {
      const fresh = Date.now() - keepMs();
      if (ready && rooms.some(room => !(occupantCache.get(room)?.at > fresh))) {
        const asking = refresh([...new Set(rooms)]);
        if (wait === Infinity) await asking;
        else {
          let timer;
          try {
            await Promise.race([asking, new Promise(resolve => { timer = setTimeout(resolve, wait); })]);
          } finally {
            clearTimeout(timer);
          }
        }
      }
      const out = new Map();
      for (const room of rooms) out.set(room, occupantCache.get(room)?.ids ?? []);
      if (occupantCache.size > 5000) {
        const oldest = occupantCache.keys();
        while (occupantCache.size > 5000) occupantCache.delete(oldest.next().value);
      }
      return out;
    },
    // How many people are in voice right now, and in how many rooms and calls (null when LiveKit doesn't answer).
    // How many people are in voice, in how many rooms. [ours]: whether a room (by name) is this site's, as the live
    // and test sites share one LiveKit and would otherwise count each other's rooms.
    async inVoice(ours = () => true) {
      if (!ready) return { people: 0, rooms: 0 };
      try {
        const listed = await call('ListRooms', {}, { roomList: true });
        // Some self-hosted servers omit counts or report zero even in occupied rooms.
        const counts = await Promise.all((listed?.rooms ?? []).filter(r => ours(r.name ?? '')).map(async room => {
          const count = Number(room.num_participants ?? room.numParticipants);
          return count > 0 ? count : (await listPeople(room.name)).length;
        }));
        const busy = counts.filter(n => n > 0);
        return { people: busy.reduce((a, b) => a + b, 0), rooms: busy.length };
      } catch {
        return null;
      }
    },
    // The names of the rooms running right now (some may be empty).
    async rooms() {
      if (!ready) return [];
      const listed = await call('ListRooms', {}, { roomList: true });
      return (listed?.rooms ?? []).map(r => r.name);
    },
    // Drops what's remembered about a room, so the next look asks LiveKit again.
    forget,
    // Whether LiveKit's answer about a room is at hand (not when it didn't answer, or isn't set up).
    known: room => occupantCache.get(room)?.at > Date.now() - keepMs(),
    // Who is in a room right now: identities (our user ids) only.
    async participants(room) {
      return (await people(room)).map(p => p.identity);
    },
    people,
    // Each person in [room] as LiveKit described them in the last occupants() answer: id → participant.
    described(room) {
      return occupantCache.get(room)?.people ?? new Map();
    },
    // Ends a room for everyone in it (room or group deleted).
    async removeAll(room) {
      if (!ready) return;
      forget(room);
      await call('DeleteRoom', { room }, { room, roomCreate: true }).catch(() => {});
    },
    // Removes you from a room if you're there from this device: an app that was closed or crashed can leave a copy
    // of you behind for a while, and the app clears it when it opens again.
    // [before] (ms): only a connection made before then (apps switching rooms said "left" while already joining
    // the next one, and were taken out of it).
    async removeDevice(room, identity, device, before = Infinity) {
      if (!ready) return;
      forget(room);
      try {
        const result = await call('ListParticipants', { room }, { room, roomAdmin: true });
        const stale = (result?.participants ?? []).filter(p => {
          if (p.identity !== identity) return false;
          const ms = Number(p.joined_at_ms ?? p.joinedAtMs ?? NaN);
          const joined = Number.isFinite(ms) && ms > 0 ? ms : Number(p.joined_at ?? p.joinedAt ?? NaN) * 1000;
          // Seconds only: a join in the same second counts as after.
          if (Number.isFinite(joined) && joined > 0 && joined >= (ms > 0 ? before : before - 1000)) return false;
          try { return JSON.parse(p.metadata || '{}').device === device; } catch { return false; }
        });
        if (stale.length) await this.removeParticipant(room, identity);
      } catch {}
    },
    async removeParticipant(room, identity) {
      if (!ready) return false;
      forget(room);
      try {
        await call('RemoveParticipant', { room, identity }, { room, roomAdmin: true });
        return true;
      } catch {
        return false;
      } finally {
        // A read during removal may have cached the previous occupants.
        forget(room);
      }
    },
  };
}
