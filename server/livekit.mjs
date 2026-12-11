// LiveKit carries the live audio. This server only hands out short-lived access tokens (signed with the LiveKit
// API secret) and asks LiveKit who is in each room. Works the same with LiveKit Cloud or a self-hosted server:
// only LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET change.
import { createHmac } from 'node:crypto';

const b64 = value => Buffer.from(typeof value === 'string' ? value : JSON.stringify(value)).toString('base64url');

export function signToken({ apiKey, apiSecret }, { identity, name, metadata, grants, ttlSeconds = 6 * 3600 }) {
  const now = Math.floor(Date.now() / 1000);
  const body = { iss: apiKey, nbf: now - 10, exp: now + ttlSeconds, ...(identity && { sub: identity, jti: identity + ':' + now }), ...(name && { name }),
    ...(metadata && { metadata }), video: grants };
  const unsigned = b64({ alg: 'HS256', typ: 'JWT' }) + '.' + b64(body);
  return unsigned + '.' + createHmac('sha256', apiSecret).update(unsigned).digest('base64url');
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
    if (response.status === 404) return null; // room not running
    if (!response.ok) throw new Error(`LiveKit ${method} answered ${response.status}`);
    return response.json();
  }

  let checked = { at: 0, result: null };
  const occupantCache = new Map();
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
    joinToken: (room, identity, name, device, { canPublish = true } = {}) => signToken(config, {
      identity, name, ttlSeconds: 15 * 60, ...(device && { metadata: JSON.stringify({ device }) }),
      grants: { room, roomJoin: true, canPublish, canSubscribe: true, canPublishData: true },
    }),
    // Lets someone already in a room talk, or stops them (LiveKit takes their microphone and screen off at once).
    // Nothing happens if they aren't in it.
    async setCanPublish(room, identity, canPublish) {
      if (!ready) return;
      await call('UpdateParticipant', { room, identity, permission: { canSubscribe: true, canPublish, canPublishData: true } },
        { room, roomAdmin: true }).catch(() => {});
    },
    // Who is in each of these rooms: a map from room to identities (our user ids). One request finds which rooms are
    // running (most aren't), and only those are asked who's in them. Answers are reused for two seconds, since
    // everyone with the group open asks every few seconds.
    // Every running room is asked, whatever its num_participants says: a self-hosted LiveKit can list a room with
    // people in it as 0, and then everyone not in it saw it empty (only LiveKit Cloud's count could be trusted).
    // [wait] (ms): answer by then even if LiveKit hasn't yet, with what was known before (empty rooms if nothing);
    // its answer still comes into the cache for the next ask. Lists that only show who's in voice (the DM list, the
    // server list) use it: a new message's notification waits for those lists, and a slow LiveKit held it back.
    async occupants(rooms, { wait = Infinity } = {}) {
      const out = new Map(rooms.map(room => [room, []]));
      if (!ready || !rooms.length) return out;
      const fresh = Date.now() - 2000;
      const needed = rooms.filter(room => !(occupantCache.get(room)?.at > fresh));
      if (needed.length) {
        const asking = (async () => {
          try {
            const listed = await call('ListRooms', { names: needed }, { roomList: true });
            const busy = new Set((listed?.rooms ?? []).map(r => r.name));
            await Promise.all(needed.map(async room => {
              const people = busy.has(room) ? await this.people(room) : [];
              occupantCache.set(room, { at: Date.now(), ids: people.map(p => p.identity), people: new Map(people.map(p => [p.identity, p])) });
            }));
          } catch {
            // LiveKit didn't answer: show the rooms as empty rather than not at all.
          }
        })();
        if (wait === Infinity) await asking;
        else {
          let timer;
          await Promise.race([asking, new Promise(resolve => { timer = setTimeout(resolve, wait); })]);
          clearTimeout(timer);
        }
      }
      for (const room of rooms) out.set(room, occupantCache.get(room)?.ids ?? []);
      if (occupantCache.size > 5000) occupantCache.clear();
      return out;
    },
    // How many people are in voice right now, and in how many rooms and calls (null when LiveKit doesn't answer).
    async inVoice() {
      if (!ready) return { people: 0, rooms: 0 };
      try {
        const listed = await call('ListRooms', {}, { roomList: true });
        const busy = (listed?.rooms ?? []).map(r => r.num_participants ?? r.numParticipants ?? 0).filter(n => n > 0);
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
    forget(room) { occupantCache.delete(room); },
    // Who is in a room right now: identities (our user ids) only.
    async participants(room) {
      return (await this.people(room)).map(p => p.identity);
    },
    // Everyone in a room as LiveKit describes them (identity, tracks, attributes, permission).
    async people(room) {
      if (!ready) return [];
      try {
        const result = await call('ListParticipants', { room }, { room, roomAdmin: true });
        return result?.participants ?? [];
      } catch { return []; }
    },
    // Each person in [room] as LiveKit described them in the last occupants() answer: id → participant.
    described(room) {
      return occupantCache.get(room)?.people ?? new Map();
    },
    // Ends a room for everyone in it (room or group deleted).
    async removeAll(room) {
      if (!ready) return;
      occupantCache.delete(room);
      await call('DeleteRoom', { room }, { room, roomCreate: true }).catch(() => {});
    },
    // Removes you from a room if you're there from this device: an app that was closed or crashed can leave a copy
    // of you behind for a while, and the app clears it when it opens again.
    // [before] (ms): only a connection made before then (apps switching rooms said "left" while already joining
    // the next one, and were taken out of it).
    async removeDevice(room, identity, device, before = Infinity) {
      if (!ready) return;
      occupantCache.delete(room);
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
      if (!ready) return;
      occupantCache.delete(room);
      await call('RemoveParticipant', { room, identity }, { room, roomAdmin: true }).catch(() => {});
    },
  };
}
