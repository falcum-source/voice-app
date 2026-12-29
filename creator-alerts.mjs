// Server owners opt in separately for each destination and creator. The subscription
// belongs to that owner, even if another member can manage the destination channel.
import { randomUUID } from 'node:crypto';
import { twitchChannel, youtubeChannel } from './live-channels.mjs';
import { hasLink, isLoneGifLink } from './links.mjs';

const kinds = platform => platform === 'youtube' ? ['live', 'videos', 'shorts'] : ['live'];
const token = /\{(channel|platform|title|url)\}/g;
const expand = (message, fields) => message.replace(token, (_, name) => fields[name]).trim();

function sourceOf(platform, value) {
  if (typeof value !== 'string' || value.length > 512) return;
  const input = value.trim();
  if (platform === 'twitch') {
    const name = twitchChannel(input);
    if (!name || /^(videos|directory|downloads|settings|search|clips|subscriptions)$/.test(name)) return;
    if (input.includes('/') && !/^(?:https?:\/\/)?(?:(?:www|m)\.)?twitch\.tv\//i.test(input)) return;
    return name;
  }
  if (platform !== 'youtube') return;
  const path = input.replace(/^(?:https?:\/\/)?(?:(?:www|m)\.)?youtube\.com\//i, '').split(/[?#]/)[0]
    .replace(/\/(?:shorts|videos|streams|live)\/?$/, '').replace(/\/$/, '');
  if (/^UC[A-Za-z0-9_-]{22}$/.test(path)) return 'channel/' + path;
  // Shared links can contain a percent-encoded handle, including non-Latin names.
  if (path.startsWith('@') && /[%\u0080-\uFFFF]/.test(path)) {
    let handle;
    try { handle = decodeURIComponent(path).normalize('NFC'); } catch { return; }
    if (/^@[\p{L}\p{N}][\p{L}\p{M}\p{N}_.-]{0,29}$/u.test(handle)) return handle;
  }
  return youtubeChannel(path);
}

function render(row, kind, event) {
  // A creator's title must not be able to ping people or advertise other links as the owner.
  const title = event.title?.replace(/@/g, '＠') ?? '';
  const fields = {
    channel: row.source.replace(/^@|^(?:channel|c|user)\//, ''),
    platform: row.platform === 'twitch' ? 'Twitch' : 'YouTube',
    title: hasLink(title) || isLoneGifLink(title) ? '' : title,
    url: event.url,
  };
  return expand(row.events[kind].message, fields) || event.url;
}

// The first reliable observation is a baseline. A title change or an intermittent
// offline response mustn't announce the same stream twice. Twitch's page sometimes
// supplies no start time, so use the offline → live transition in that case.
function observeLive(previous, current, send) {
  if (!current.live) return { active: false, key: previous?.key };
  const key = current.since ?? (current.url.includes('youtube.com/') ? current.url : null);
  const started = previous && (key && previous.key ? key !== previous.key : !previous.active);
  if (started && !send(current)) return previous;
  return { active: true, key: key ?? (previous?.active ? previous.key : null) };
}

function observeUploads(previous, current, send) {
  const ids = current.map(v => v.id);
  if (!previous) return ids;
  // Only the new end of the grid. Removing an upload can reveal an older item at
  // the bottom. Keep recently hidden IDs too, in case the site serves a stale page.
  const lastSeen = ids.findLastIndex(id => previous.includes(id));
  const fresh = current.slice(0, lastSeen < 0 ? current.length : lastSeen).filter(v => !previous.includes(v.id));
  const sent = [];
  for (const item of fresh.reverse()) {
    if (!send(item)) return [...sent, ...previous].slice(0, 100);
    sent.unshift(item.id);
  }
  return [...new Set([...ids, ...previous])].slice(0, 100);
}

export function creatorAlerts({ app, auth, route, db, chat, now, transaction, fail, ownerFor, liveChannels, liveTickMs, liveCheckMs }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS creator_alerts (
      id TEXT PRIMARY KEY,
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      platform TEXT NOT NULL, source TEXT NOT NULL, events TEXT NOT NULL,
      state TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 0, due INTEGER, problem TEXT
    );
    CREATE INDEX IF NOT EXISTS creator_alert_channel ON creator_alerts(channel_id);
    CREATE INDEX IF NOT EXISTS creator_alert_due ON creator_alerts(due) WHERE due IS NOT NULL;
  `);
  const list = db.prepare('SELECT * FROM creator_alerts WHERE channel_id = ? AND owner_id = ? ORDER BY rowid');
  const count = db.prepare(`SELECT count(*) AS n FROM creator_alerts a JOIN channels c ON c.id = a.channel_id
    WHERE c.group_id = ? AND a.owner_id = ?`);
  const insert = db.prepare(`INSERT INTO creator_alerts (id, channel_id, owner_id, platform, source, events, state, due)
    VALUES (?, ?, ?, ?, ?, ?, '{}', ?)`);
  const edit = db.prepare(`UPDATE creator_alerts SET platform=?, source=?, events=?, state=?, due=?, problem=NULL,
    revision=revision+1 WHERE id=?`);
  const remove = db.prepare('DELETE FROM creator_alerts WHERE channel_id=? AND owner_id=? AND id=?');
  const due = db.prepare(`SELECT a.* FROM creator_alerts a JOIN channels c ON c.id=a.channel_id
    JOIN groups g ON g.id=c.group_id AND g.owner_id=a.owner_id WHERE a.due <= ? ORDER BY a.due`);
  const claim = db.prepare('UPDATE creator_alerts SET revision=revision+1, due=? WHERE id=? AND revision=?');
  const finish = db.prepare('UPDATE creator_alerts SET state=?, problem=? WHERE id=?');

  function destination(req) {
    const { channel, group } = chat.channelFor(req);
    if (group.kind !== 'server' || group.owner_id !== req.user.id || !ownerFor(req.user.id)) {
      fail(403, 'Only the server owner can set up creator alerts.');
    }
    if (!['text', 'announcement'].includes(channel.kind ?? 'text')) fail(400, 'Choose a text or announcement channel.');
    return { channel, group };
  }
  function settings(req) {
    return { alerts: list.all(req.params.channelId, req.user.id).map(({ id, platform, source, events, problem }) =>
      ({ id, platform, source, events: JSON.parse(events), problem })) };
  }
  const path = '/api/channels/:channelId/creator-alerts';
  app.get(path, auth, route(req => {
    destination(req);
    return settings(req);
  }));
  function save(req) {
    const { channel, group } = destination(req);
    const { platform, source: input, events: inputEvents } = req.body ?? {};
    const source = sourceOf(platform, input);
    if (!source) fail(400, 'Enter a YouTube channel or Twitch streamer.');
    const events = {};
    for (const kind of kinds(platform)) {
      const field = inputEvents?.[kind];
      const message = typeof field?.message === 'string' ? field.message.replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '').trim() : '';
      if (typeof field?.enabled !== 'boolean' || (field.enabled && !message) || message.length > 1000
        || expand(message, { channel: source, platform: 'YouTube', title: 'x'.repeat(240), url: 'x'.repeat(64) }).length > 2000) {
        fail(422, 'Check the alert messages and their lengths.');
      }
      events[kind] = { enabled: field.enabled, message };
    }
    if (Object.keys(inputEvents).some(k => !Object.hasOwn(events, k))) fail(422, 'Check the alert types.');
    const rows = list.all(channel.id, req.user.id);
    const id = req.params.alertId;
    const before = rows.find(row => row.id === id);
    if (id && !before) fail(404, 'That alert is gone.');
    const same = row => row.platform === platform && (source.startsWith('channel/') ? row.source === source
      : row.source.toLowerCase() === source.toLowerCase());
    if (rows.some(row => row.id !== id && same(row))) fail(409, 'This creator is already set up in this channel.');
    const next = Object.values(events).some(e => e.enabled) ? now() : null;
    if (before) {
      const state = same(before) ? JSON.parse(before.state) : {};
      for (const k of Object.keys(state)) if (!events[k]?.enabled) delete state[k];
      edit.run(platform, source, JSON.stringify(events), JSON.stringify(state), next, id);
    } else {
      if (count.get(group.id, req.user.id).n >= 20) fail(413, 'A server can have up to 20 creator alerts.');
      insert.run(randomUUID(), channel.id, req.user.id, platform, source, JSON.stringify(events), next);
    }
    return settings(req);
  }
  app.post(path, auth, route(save));
  app.put(path + '/:alertId', auth, route(save));
  app.delete(path + '/:alertId', auth, route(req => {
    destination(req);
    remove.run(req.params.channelId, req.user.id, req.params.alertId);
    return settings(req);
  }));

  function deliver(row, results) {
    const notify = [];
    transaction(() => {
      // The settings may have changed during a fetch, or another server may
      // already have published this observation during a rolling update.
      if (!claim.run(now() + liveCheckMs, row.id, row.revision).changes) return;
      const owner = ownerFor(row.owner_id);
      if (!owner) return finish.run('{}', null, row.id);
      const state = JSON.parse(row.state);
      let problem = null;
      for (const [kind, field] of Object.entries(row.events)) {
        if (!field.enabled) continue;
        const result = results[kind];
        if (!result) { problem ??= 'unavailable'; continue; }
        const observe = kind === 'live' ? observeLive : observeUploads;
        state[kind] = observe(state[kind], result, event => {
          try {
            notify.push(chat.postCreatorAlert(row.channel_id, owner, render(row, kind, event)));
            return true;
          } catch (error) {
            if (![400, 403, 404, 429].includes(error.status)) throw error;
            problem = 'blocked';
            return error.status !== 429; // leave a rate-limited event for the next check
          }
        });
      }
      finish.run(JSON.stringify(state), problem, row.id);
    });
    for (const wake of notify) wake();
  }

  let busy = false;
  const timer = setInterval(async () => {
    if (busy) return;
    if (db.isOpen === false) return clearInterval(timer);
    busy = true;
    try {
      // Share site reads across destinations. Only ask about enabled event types.
      const checks = new Map();
      for (const row of due.all(now())) {
        if (!ownerFor(row.owner_id)) { deliver(row, {}); continue; }
        row.events = JSON.parse(row.events);
        const key = row.platform + ':' + row.source;
        if (!checks.has(key)) checks.set(key, { rows: [], kinds: new Set() });
        const check = checks.get(key);
        check.rows.push(row);
        for (const [kind, field] of Object.entries(row.events)) if (field.enabled) check.kinds.add(kind);
      }
      async function read({ rows, kinds }) {
        const { platform, source } = rows[0];
        const results = {};
        for (const kind of kinds) {
          try {
            results[kind] = kind === 'live' ? await liveChannels.check(platform, source) : await liveChannels.uploads(source, kind);
          } catch { results[kind] = null; }
        }
        if (db.isOpen !== false) for (const row of rows) deliver(row, results);
      }
      const batch = [], pages = [];
      for (const check of checks.values()) {
        (check.rows[0].platform === 'twitch' && liveChannels.twitchApi ? batch : pages).push(check);
      }
      await Promise.all(batch.map(read));
      for (let i = 0; i < pages.length; i += 4) await Promise.all(pages.slice(i, i + 4).map(read));
    } catch (error) {
      console.error('Creator alerts:', error);
    } finally { busy = false; }
  }, liveTickMs).unref();
}
