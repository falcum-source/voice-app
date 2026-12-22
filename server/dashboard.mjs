// A server's dashboard (Server settings → Dashboard): who joined and left and how, its members over time, messages,
// voice, its busiest hours, channels, rooms and people, and what its moderators did. Only for the server owner and admins.
//
// What can't be worked out afterwards is recorded from now on:
// - server_events: every join, leave, kick, ban, unban, mute and unmute (delta +1 for someone joining, -1 for someone
//   who left the server, 0 otherwise), with how they came (an invite code, added by a friend, put in automatically)
//   and who did it. The first time this runs, every server's current members get a join at their joined_at, so joins
//   and the member count go back to the start; leaves and moderation only from then on (recordedSince).
// - server_voice: time in each voice room, per person and hour, from the server's look at voice once a minute (see
//   together.mjs); server_voice_peak: the most in the server's voice at once in each hour.
// Messages come from the messages themselves, so they go back to the start.
// Everything is kept KEEP_DAYS, then dropped. Times are put in the viewer's days and hours (they send their offset).

const HOUR = 3600e3;
const DAY = 24 * HOUR;
const KEEP_DAYS = 400;

export const DASHBOARD_RANGES = {
  '24h': { label: 'last 24 hours', length: DAY, step: HOUR },
  '7d': { label: 'last 7 days', length: 7 * DAY, step: DAY },
  '30d': { label: 'last 30 days', length: 30 * DAY, step: DAY },
  '90d': { label: 'last 90 days', length: 90 * DAY, step: DAY },
  '365d': { label: 'last year', length: 364 * DAY, step: 7 * DAY },
};

// Kinds an event can be, and which the member log's filters show.
export const EVENT_KINDS = ['join', 'leave', 'kick', 'ban', 'unban', 'mute', 'unmute'];
const FILTERS = {
  all: EVENT_KINDS,
  joins: ['join'],
  leaves: ['leave', 'kick', 'ban'],
  moderation: ['kick', 'ban', 'unban', 'mute', 'unmute'],
};

export function createDashboard({ db, now = Date.now }) {
  const fresh = !db.prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'server_events'").get();
  db.exec(`
    CREATE TABLE IF NOT EXISTS server_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      at INTEGER NOT NULL,
      kind TEXT NOT NULL,
      delta INTEGER NOT NULL DEFAULT 0,
      user_id TEXT NOT NULL,
      actor_id TEXT,
      via TEXT,
      detail TEXT
    );
    CREATE INDEX IF NOT EXISTS server_events_by_group ON server_events(group_id, at);
    CREATE INDEX IF NOT EXISTS server_events_by_time ON server_events(at);
    CREATE TABLE IF NOT EXISTS server_voice (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      hour INTEGER NOT NULL,
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      ms INTEGER NOT NULL,
      PRIMARY KEY (group_id, hour, room_id, user_id)
    );
    CREATE INDEX IF NOT EXISTS server_voice_by_hour ON server_voice(hour);
    CREATE TABLE IF NOT EXISTS server_voice_peak (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      hour INTEGER NOT NULL,
      peak INTEGER NOT NULL,
      PRIMARY KEY (group_id, hour)
    );
    CREATE TABLE IF NOT EXISTS dashboard_started (id INTEGER PRIMARY KEY CHECK (id = 1), at INTEGER NOT NULL);
  `);
  if (fresh) {
    db.exec('BEGIN');
    try {
      db.prepare(`INSERT INTO server_events (group_id, at, kind, delta, user_id, via)
        SELECT m.group_id, m.joined_at, 'join', 1, m.user_id, 'before' FROM members m JOIN groups g ON g.id = m.group_id
        WHERE g.kind = 'server' ORDER BY m.joined_at`).run();
      db.prepare('INSERT OR IGNORE INTO dashboard_started (id, at) VALUES (1, ?)').run(now());
      db.exec('COMMIT');
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
  }
  db.prepare('INSERT OR IGNORE INTO dashboard_started (id, at) VALUES (1, ?)').run(now());

  const q = {
    started: db.prepare('SELECT at FROM dashboard_started WHERE id = 1'),
    add: db.prepare(`INSERT INTO server_events (group_id, at, kind, delta, user_id, actor_id, via, detail)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)`),
    addVoice: db.prepare(`INSERT INTO server_voice (group_id, hour, room_id, user_id, ms) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT (group_id, hour, room_id, user_id) DO UPDATE SET ms = ms + excluded.ms`),
    peak: db.prepare(`INSERT INTO server_voice_peak (group_id, hour, peak) VALUES (?, ?, ?)
      ON CONFLICT (group_id, hour) DO UPDATE SET peak = MAX(peak, excluded.peak)`),
    eventsSince: db.prepare('SELECT at, kind, delta, user_id, via FROM server_events WHERE group_id = ? AND at >= ? ORDER BY at'),
    deltaAfter: db.prepare('SELECT COALESCE(SUM(delta), 0) AS n FROM server_events WHERE group_id = ? AND at >= ?'),
    memberCount: db.prepare('SELECT COUNT(*) AS n FROM members WHERE group_id = ?'),
    stillHere: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
    // Messages by seq, which grows with time: the first message sent at or after a time, found by its time index.
    firstSeq: db.prepare('SELECT seq FROM messages WHERE created_at >= ? ORDER BY created_at LIMIT 1'),
    channels: db.prepare('SELECT id, name FROM channels WHERE group_id = ?'),
    rooms: db.prepare('SELECT id, name FROM rooms WHERE group_id = ?'),
    voiceSince: db.prepare('SELECT hour, room_id, user_id, ms FROM server_voice WHERE group_id = ? AND hour >= ?'),
    peaksSince: db.prepare('SELECT hour, peak FROM server_voice_peak WHERE group_id = ? AND hour >= ?'),
    userInfo: db.prepare('SELECT id, username, display_name, created_at FROM users WHERE id = ?'),
    nickname: db.prepare('SELECT nickname FROM members WHERE group_id = ? AND user_id = ?'),
    prune: db.prepare('DELETE FROM server_events WHERE at < ? AND via IS NOT \'before\''),
    pruneVoice: db.prepare('DELETE FROM server_voice WHERE hour < ?'),
    prunePeaks: db.prepare('DELETE FROM server_voice_peak WHERE hour < ?'),
  };

  /// Something happened to [userId] in the server [groupId]. [kind] is one of EVENT_KINDS; [removed] when it took them
  /// out of the server. [via]: how they came in ('invite:CODE', 'added', 'auto', 'created'); [detail]: a few words
  /// more (how long a mute is, "by the word filter").
  function record(groupId, kind, userId, { actorId = null, via = null, detail = null, removed = false } = {}) {
    if (!EVENT_KINDS.includes(kind) || !userId) return;
    const delta = kind === 'join' ? 1 : removed ? -1 : 0;
    try {
      q.add.run(groupId, now(), kind, delta, userId, actorId, via, detail);
    } catch { /* the server was deleted meanwhile */ }
  }

  /// [step] ms in a server's voice room [roomId] for each of [userIds] (from the look at voice once a minute).
  function voiceStep(groupId, roomId, userIds, step) {
    const hour = Math.floor(now() / HOUR);
    try {
      for (const id of userIds) q.addVoice.run(groupId, hour, roomId, id, step);
    } catch { /* deleted meanwhile */ }
  }
  /// How many were in a server's voice at once just now (all its rooms together).
  function voicePeak(groupId, people) {
    try {
      if (people > 0) q.peak.run(groupId, Math.floor(now() / HOUR), people);
    } catch { /* deleted meanwhile */ }
  }

  let prunedAt = 0;
  function prune() {
    if (now() - prunedAt < HOUR) return;
    prunedAt = now();
    const cut = now() - KEEP_DAYS * DAY;
    // Seeded joins stay: they're the member count's starting point.
    q.prune.run(cut);
    q.pruneVoice.run(Math.floor(cut / HOUR));
    q.prunePeaks.run(Math.floor(cut / HOUR));
  }

  function person(groupId, userId, names) {
    if (names.has(userId)) return names.get(userId);
    const u = q.userInfo.get(userId);
    const nick = u && q.nickname.get(groupId, userId)?.nickname;
    const found = u
      ? { id: u.id, name: nick || u.display_name || String(u.username).replace(/#\d{4}$/, ''), username: u.username, createdAt: u.created_at }
      : { id: userId, name: 'Deleted account', username: null, createdAt: null };
    names.set(userId, found);
    return found;
  }

  /// The buckets of [range] ending now, in the viewer's time ([offsetMs] ahead of UTC): hours, days or weeks, the last
  /// one ending at the end of the current hour or day.
  function bucketsOf(range, offsetMs) {
    const { length, step } = DASHBOARD_RANGES[range];
    const t = now();
    const unit = step === HOUR ? HOUR : DAY;
    const end = Math.floor((t + offsetMs) / unit) * unit - offsetMs + unit;
    const count = Math.round(length / step);
    const out = [];
    for (let i = count; i > 0; i--) out.push({ from: end - i * step, to: end - (i - 1) * step });
    return out;
  }
  const indexOf = (buckets, at) => {
    const first = buckets[0].from, step = buckets[0].to - buckets[0].from;
    const i = Math.floor((at - first) / step);
    return i >= 0 && i < buckets.length ? i : -1;
  };

  /// Messages in [groupId] from [from] up to [to] (or now): per bucket, per hour of the viewer's day, per person, per channel.
  function messagesSince(groupId, from, buckets, offsetMs, to = Number.MAX_SAFE_INTEGER) {
    const channels = q.channels.all(groupId);
    const result = { total: 0, perBucket: buckets.map(() => 0), perHour: Array(24).fill(0), perDay: Array(7).fill(0),
      byUser: new Map(), byChannel: new Map() };
    if (!channels.length) return result;
    const seq = q.firstSeq.get(from)?.seq;
    if (seq == null) return result;
    const ids = JSON.stringify(channels.map(c => c.id));
    const step = buckets[0].to - buckets[0].from, first = buckets[0].from;
    const rows = db.prepare(`SELECT channel_id, user_id, created_at FROM messages
      WHERE channel_id IN (SELECT value FROM json_each(?)) AND seq >= ? AND created_at >= ? AND created_at < ? AND kind IS NULL AND deleted = 0`);
    for (const m of rows.iterate(ids, seq, from, to)) {
      result.total++;
      const i = Math.floor((m.created_at - first) / step);
      if (i >= 0 && i < buckets.length) result.perBucket[i]++;
      const local = m.created_at + offsetMs;
      result.perHour[Math.floor(local / HOUR) % 24]++;
      result.perDay[(Math.floor(local / DAY) + 3) % 7]++; // Jan 1 1970 was a Thursday: 0 is Monday
      result.byUser.set(m.user_id, (result.byUser.get(m.user_id) ?? 0) + 1);
      result.byChannel.set(m.channel_id, (result.byChannel.get(m.channel_id) ?? 0) + 1);
    }
    return result;
  }

  function voiceSince(groupId, from, buckets, offsetMs, to = Infinity) {
    const out = { ms: 0, perBucket: buckets.map(() => 0), peakPerBucket: buckets.map(() => null), perHour: Array(24).fill(0),
      byUser: new Map(), byRoom: new Map(), people: new Set(), peak: 0, usersPerBucket: buckets.map(() => new Set()) };
    const fromHour = Math.floor(from / HOUR);
    for (const v of q.voiceSince.iterate(groupId, fromHour)) {
      const at = v.hour * HOUR;
      // An hour cut in two by [to] (time zones with half hours) belongs to the stretch after it.
      if (at + HOUR <= from || at + HOUR > to) continue;
      out.ms += v.ms;
      const i = indexOf(buckets, at);
      if (i >= 0) {
        out.perBucket[i] += v.ms;
        out.usersPerBucket[i].add(v.user_id);
      }
      out.perHour[Math.floor((at + offsetMs) / HOUR) % 24] += v.ms;
      out.byUser.set(v.user_id, (out.byUser.get(v.user_id) ?? 0) + v.ms);
      out.byRoom.set(v.room_id, (out.byRoom.get(v.room_id) ?? 0) + v.ms);
      out.people.add(v.user_id);
    }
    for (const p of q.peaksSince.iterate(groupId, fromHour)) {
      if ((p.hour + 1) * HOUR <= from || (p.hour + 1) * HOUR > to) continue;
      out.peak = Math.max(out.peak, p.peak);
      const i = indexOf(buckets, p.hour * HOUR);
      if (i >= 0) out.peakPerBucket[i] = Math.max(out.peakPerBucket[i] ?? 0, p.peak);
    }
    return out;
  }

  const hours = ms => Math.round(ms / HOUR * 10) / 10;
  const top = (map, n = 10) => [...map].sort((a, b) => b[1] - a[1]).slice(0, n);

  /// Everything the dashboard shows for [groupId] over [range]. [live]: what's true right now (members online, in voice)
  /// from the caller.
  function overview(groupId, range, { offsetMs = 0, live = {} } = {}) {
    if (!DASHBOARD_RANGES[range]) range = '7d';
    prune();
    const buckets = bucketsOf(range, offsetMs);
    const from = buckets[0].from;
    const before = from - (buckets.at(-1).to - from);
    const names = new Map();
    const members = q.memberCount.get(groupId).n;

    // Joins, leaves and moderation, this stretch and the one before.
    const events = q.eventsSince.all(groupId, before);
    const tally = () => ({ joins: 0, leaves: 0, kicks: 0, bans: 0, unbans: 0, mutes: 0, unmutes: 0, newAccounts: 0 });
    const now_ = tally(), prior = tally();
    const points = buckets.map(b => ({ from: b.from, to: b.to, joins: 0, leaves: 0, messages: 0, voiceHours: 0, voicePeak: null, voiceUsers: 0 }));
    const sources = new Map();
    const joinedNow = [];
    for (const e of events) {
      const into = e.at >= from ? now_ : prior;
      if (e.kind === 'join') {
        into.joins++;
        if (e.via !== 'before') {
          const u = person(groupId, e.user_id, names);
          if (u.createdAt != null && e.at - u.createdAt < 7 * DAY) into.newAccounts++;
        }
      } else if (e.delta < 0) into.leaves++;
      if (e.kind === 'kick') into.kicks++;
      if (e.kind === 'ban') into.bans++;
      if (e.kind === 'unban') into.unbans++;
      if (e.kind === 'mute') into.mutes++;
      if (e.kind === 'unmute') into.unmutes++;
      if (e.at < from) continue;
      const i = indexOf(buckets, e.at);
      if (i >= 0) {
        if (e.kind === 'join') points[i].joins++;
        else if (e.delta < 0) points[i].leaves++;
      }
      if (e.kind === 'join') {
        joinedNow.push(e.user_id);
        const source = e.via?.startsWith('invite:') ? e.via : e.via === 'before' ? null : e.via ?? 'other';
        if (source) sources.set(source, (sources.get(source) ?? 0) + 1);
      }
    }
    // Members at the end of each bucket: today's count, less who joined after it, plus who left after it.
    let after = 0;
    const deltas = points.map(() => 0);
    for (const e of events) {
      const i = indexOf(buckets, e.at);
      if (i >= 0) deltas[i] += e.delta;
    }
    for (let i = points.length - 1; i >= 0; i--) {
      points[i].members = Math.max(0, members - after);
      after += deltas[i];
    }
    const membersAtStart = Math.max(0, members - q.deltaAfter.get(groupId, from).n);
    // Of those who joined in this stretch, how many are still here.
    const joinedPeople = [...new Set(joinedNow)];
    const stayed = joinedPeople.filter(id => q.stillHere.get(groupId, id)).length;

    const messages = messagesSince(groupId, from, buckets, offsetMs);
    const messagesBefore = messagesSince(groupId, before, [{ from: before, to: from }], offsetMs, from);
    const voice = voiceSince(groupId, from, buckets, offsetMs);
    const voiceBefore = voiceSince(groupId, before, [{ from: before, to: from }], offsetMs, from);
    points.forEach((p, i) => {
      p.messages = messages.perBucket[i];
      p.voiceHours = hours(voice.perBucket[i]);
      p.voicePeak = voice.peakPerBucket[i];
      p.voiceUsers = voice.usersPerBucket[i].size;
    });

    const channelName = new Map(q.channels.all(groupId).map(c => [c.id, c.name]));
    const roomName = new Map(q.rooms.all(groupId).map(r => [r.id, r.name]));
    const who = id => {
      const p = person(groupId, id, names);
      return { id: p.id, name: p.name, ...(p.username && { username: p.username }), member: Boolean(q.stillHere.get(groupId, id)) };
    };
    const started = q.started.get().at;

    return {
      range,
      label: DASHBOARD_RANGES[range].label,
      recordedSince: started,
      now: { members, online: live.online ?? null, inVoice: live.inVoice ?? null, roomsInUse: live.roomsInUse ?? null },
      summary: {
        now: { ...now_, net: now_.joins - now_.leaves, messages: messages.total, chatters: messages.byUser.size,
          voiceHours: hours(voice.ms), voiceUsers: voice.people.size, voicePeak: voice.peak, membersAtStart },
        before: { ...prior, net: prior.joins - prior.leaves, messages: messagesBefore.total, chatters: messagesBefore.byUser.size,
          voiceHours: hours(voiceBefore.ms), voiceUsers: voiceBefore.people.size, voicePeak: voiceBefore.peak },
      },
      retention: { joined: joinedPeople.length, stayed },
      points,
      busiestHours: { messages: messages.perHour, voiceHours: voice.perHour.map(hours) },
      busiestDays: messages.perDay,
      topChatters: top(messages.byUser).map(([id, n]) => ({ ...who(id), messages: n })),
      topVoice: top(voice.byUser).map(([id, ms]) => ({ ...who(id), voiceHours: hours(ms) })),
      channels: top(messages.byChannel).map(([id, n]) => ({ id, name: channelName.get(id) ?? 'deleted channel', messages: n })),
      rooms: top(voice.byRoom).map(([id, ms]) => ({ id, name: roomName.get(id) ?? 'deleted room', voiceHours: hours(ms) })),
      joinSources: top(sources, 8).map(([via, n]) => ({ via, joins: n })),
    };
  }

  /// The member log, newest first: [filter] one of FILTERS, older than the event [beforeId] (for the next page), and
  /// with [search], only events whose person (or who did it) has it in their name. `next`: where the next page starts.
  function log(groupId, { filter = 'all', beforeId = null, limit = 50, search = '' } = {}) {
    const kinds = JSON.stringify(FILTERS[filter] ?? FILTERS.all);
    const names = new Map();
    const rows = db.prepare(`SELECT id, at, kind, delta, user_id, actor_id, via, detail FROM server_events
      WHERE group_id = ? AND kind IN (SELECT value FROM json_each(?)) AND id < ? ORDER BY id DESC LIMIT ?`);
    const wanted = String(search ?? '').trim().toLowerCase();
    const page = wanted ? 500 : limit;
    const out = [];
    let cursor = beforeId ?? Number.MAX_SAFE_INTEGER;
    let more = false;
    // With a search, look further back until enough are found (up to a point).
    for (let pages = 0; pages < (wanted ? 20 : 1); pages++) {
      const batch = rows.all(groupId, kinds, cursor, page);
      for (const e of batch) {
        cursor = e.id;
        const user = person(groupId, e.user_id, names);
        const actor = e.actor_id && e.actor_id !== e.user_id ? person(groupId, e.actor_id, names) : null;
        if (wanted && !`${user.name} ${user.username ?? ''} ${actor?.name ?? ''}`.toLowerCase().includes(wanted)) continue;
        out.push({
          id: e.id, at: e.at, kind: e.kind, ...(e.delta < 0 && { left: true }),
          user: { id: user.id, name: user.name, ...(user.username && { username: user.username }),
            member: Boolean(q.stillHere.get(groupId, user.id)),
            ...(user.createdAt != null && { accountAge: Math.max(0, e.at - user.createdAt) }) },
          ...(actor && { by: { id: actor.id, name: actor.name } }),
          ...(e.via && { via: e.via }), ...(e.detail && { detail: e.detail }),
        });
        if (out.length >= limit) break;
      }
      more = batch.length === page || out.length >= limit;
      if (out.length >= limit || batch.length < page) break;
    }
    return { events: out, ...(more && { next: cursor }) };
  }

  return { record, voiceStep, voicePeak, overview, log, prune };
}
