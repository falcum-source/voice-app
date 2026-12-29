// "Streaming now" for streams outside Destinova: whether someone's Twitch or YouTube channel is live right now, with
// the stream's title and link.
// - Twitch, with a Twitch app's keys (TWITCH_CLIENT_ID and TWITCH_CLIENT_SECRET, made at dev.twitch.tv): Twitch's own
//   API, which answers for up to 100 channels at once with the title, the game and the start.
// Without keys, or when that API doesn't answer, and for YouTube, the sites' public pages are read:
// - Twitch: a channel's preview picture only exists while it's live (it redirects to a placeholder otherwise); the
//   channel's page then gives the title and when the stream started.
// - YouTube: a channel's /live address is the live stream's page while there is one. A scheduled stream that hasn't
//   started shows there too, and is told apart ("waiting", "Scheduled for", read in English).
// The pages aren't a promised API: when a page can't be read or doesn't look as expected, the answer is null ("can't tell")
// rather than "not live", and the caller keeps what it knew.
const AGENT = 'Mozilla/5.0 (compatible; Destinova link preview; +https://destinovacall.com)';
const MAX_PAGE_BYTES = 3e6;

/// A Twitch channel as someone typed it (its name, @name or its twitch.tv link): its name in lower case. Null when
/// it's empty; undefined when it isn't one.
export function twitchChannel(input) {
  const text = String(input ?? '').trim();
  if (!text) return null;
  const name = text.replace(/^(?:https?:\/\/)?(?:www\.|m\.)?twitch\.tv\//i, '').replace(/^@/, '').replace(/[/?#].*$/, '');
  return /^[A-Za-z0-9][A-Za-z0-9_]{2,24}$/.test(name) ? name.toLowerCase() : undefined;
}

/// A YouTube channel as someone typed it (@handle, or its youtube.com link): '@handle', 'channel/UC…', or an older
/// link's 'c/Name' or 'user/Name'. Null when it's empty; undefined when it isn't one.
export function youtubeChannel(input) {
  const text = String(input ?? '').trim();
  if (!text) return null;
  if (/[?=&]/.test(text.replace(/[?#].*$/, '')) || /^[^@]*\b(?:watch|playlist|results|shorts|feed)\b/i.test(text)) return undefined;
  const path = text.replace(/^(?:https?:\/\/)?(?:www\.|m\.)?youtube\.com\//i, '').replace(/[?#].*$/, '');
  const id = /^channel\/(UC[A-Za-z0-9_-]{22})(?:\/.*)?$/.exec(path);
  if (id) return 'channel/' + id[1];
  // Older links: youtube.com/c/Name and youtube.com/user/Name.
  const old = /^(c|user)\/([A-Za-z0-9][A-Za-z0-9._-]{0,59})(?:\/.*)?$/.exec(path);
  if (old) return `${old[1]}/${old[2]}`;
  const handle = /^@?([A-Za-z0-9][A-Za-z0-9._-]{2,29})(?:\/.*)?$/.exec(path);
  return handle && (path.startsWith('@') || !path.includes('/')) ? '@' + handle[1] : undefined;
}

const tidy = text => String(text ?? '').replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/gu, ' ').trim();
const shortTitle = text => { const t = [...tidy(text)]; return t.length > 120 ? t.slice(0, 119).join('') + '…' : t.join(''); };

/// A linked channel's own page.
export const channelUrl = (on, channel) => on === 'twitch' ? `https://www.twitch.tv/${channel}` : `https://www.youtube.com/${channel}`;

// YouTube separates uploads on its Videos and Shorts tabs. Read only the selected tab's
// newest grid, never recommendations, the Home page or a duration-based guess.
function youtubeUploads(html, kind) {
  const json = /(?:var\s+ytInitialData|window\["ytInitialData"\])\s*=\s*(\{[^]*?\})\s*;?\s*<\/script>/.exec(html)?.[1];
  if (!json) return null;
  const data = JSON.parse(json);
  const tabs = data.contents?.twoColumnBrowseResultsRenderer?.tabs?.map(t => t.tabRenderer).filter(Boolean);
  if (!tabs?.length) return null;
  const tab = tabs.find(t => t.tabIdentifier === kind || t.title?.toLowerCase() === kind
    || t.endpoint?.commandMetadata?.webCommandMetadata?.url?.split('?')[0].endsWith('/' + kind));
  // A channel with no Shorts or videos yet can redirect to its Home tab.
  if (!tab) return data.metadata?.channelMetadataRenderer && tabs.some(t => t.selected) ? [] : null;
  const rows = tab.selected && tab.content?.richGridRenderer?.contents;
  if (!Array.isArray(rows)) return null;
  const found = new Map();
  let recognized = false;
  for (const row of rows) {
    const item = row.richItemRenderer?.content;
    if (!item) continue;
    const video = item.videoRenderer ?? item.reelItemRenderer;
    const short = item.shortsLockupViewModel;
    const lockup = item.lockupViewModel;
    const command = short?.onTap?.innertubeCommand;
    const id = video?.videoId ?? command?.reelWatchEndpoint?.videoId
      ?? command?.commandMetadata?.webCommandMetadata?.url?.match(/^\/shorts\/([A-Za-z0-9_-]{11})\b/)?.[1]
      ?? short?.entityId?.match(/^shorts-shelf-item-([A-Za-z0-9_-]{11})$/)?.[1] ?? lockup?.contentId;
    if (!/^[A-Za-z0-9_-]{11}$/.test(id ?? '')) continue;
    recognized = true;
    if (video?.upcomingEventData || video?.badges?.some(b => /LIVE_NOW|UPCOMING/.test(b.metadataBadgeRenderer?.style))
      || video?.thumbnailOverlays?.some(o => /LIVE|UPCOMING/.test(o.thumbnailOverlayTimeStatusRenderer?.style))
      || lockup && /"badgeStyle":"[^"]*(?:LIVE|UPCOMING)|"upcomingEventData":/.test(JSON.stringify(lockup))) continue;
    const title = video?.title ?? video?.headline;
    const words = title?.runs?.map(r => r.text).join('') ?? title?.simpleText ?? short?.overlayMetadata?.primaryText?.content
      ?? lockup?.metadata?.lockupMetadataViewModel?.title?.content;
    const url = 'https://www.youtube.com/' + (kind === 'shorts' ? 'shorts/' : 'watch?v=') + id;
    found.set(id, { id, title: shortTitle(words), url });
  }
  return recognized || !rows.length ? [...found.values()] : null;
}

export function createLiveChannels({ fetchImpl = fetch, timeoutMs = 12e3, twitchClientId = null, twitchClientSecret = null,
  batchMs = 30, log = console.error } = {}) {
  const get = (url, options = {}) => fetchImpl(url, {
    ...options, headers: { 'user-agent': AGENT, 'accept-language': 'en-US,en;q=0.8', ...options.headers },
    signal: AbortSignal.timeout(timeoutMs),
  });
  // A page's text, up to MAX_PAGE_BYTES (the rest isn't needed and isn't waited for).
  async function page(response) {
    const reader = response.body?.getReader();
    if (!reader) return response.text();
    const parts = [];
    let size = 0;
    while (size < MAX_PAGE_BYTES) {
      const { done, value } = await reader.read();
      if (done) break;
      parts.push(value);
      size += value.length;
    }
    await reader.cancel().catch(() => {});
    return Buffer.concat(parts).toString('utf8');
  }

  async function twitchPage(name) {
    const url = channelUrl('twitch', name);
    const preview = await get(`https://static-cdn.jtvnw.net/previews-ttv/live_user_${name}-320x180.jpg`, { redirect: 'manual' });
    await preview.body?.cancel().catch(() => {});
    if (preview.status >= 300 && preview.status < 400) return { live: false };
    if (preview.status !== 200) return null;
    // Live: the title and the start, from the channel's page (the stream still shows without them).
    let title, since;
    try {
      const response = await get(url);
      const html = response.ok ? await page(response) : '';
      // The page describes the stream for search engines (JSON-LD): a VideoObject whose broadcast is live.
      for (const [, json] of html.matchAll(/<script type="application\/ld\+json">([^]*?)<\/script>/g)) {
        let data;
        try { data = JSON.parse(json); } catch { continue; }
        const things = [data, data?.['@graph']].flat().filter(t => t && typeof t === 'object');
        const video = things.find(t => t['@type'] === 'VideoObject' && t.publication?.isLiveBroadcast === true);
        if (!video) continue;
        if (typeof video.description === 'string') title = shortTitle(video.description);
        const started = Date.parse(video.publication.startDate ?? '');
        if (Number.isFinite(started) && started <= Date.now() && started > Date.now() - 7 * 864e5) since = started;
        break;
      }
    } catch { /* the page couldn't be read: live all the same */ }
    return { live: true, url, ...(title && { title }), ...(since && { since }) };
  }

  // ---------- Twitch's own API (Helix) ----------
  const twitchApi = Boolean(twitchClientId && twitchClientSecret);
  let token = null; // { value, until }
  let saidAt = 0;
  const say = error => { // at most every 10 minutes: a wrong key would otherwise fill the log
    if (Date.now() - saidAt < 600e3) return;
    saidAt = Date.now();
    log('Twitch API (the channels’ pages are read instead):', error?.message ?? error);
  };
  async function twitchToken() {
    if (token && token.until > Date.now()) return token.value;
    const response = await get('https://id.twitch.tv/oauth2/token', {
      method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ client_id: twitchClientId, client_secret: twitchClientSecret, grant_type: 'client_credentials' }).toString(),
    });
    const said = await response.json().catch(() => null);
    if (!response.ok || typeof said?.access_token !== 'string') throw new Error(`no token (${response.status}${said?.message ? ': ' + said.message : ''})`);
    const lasts = Number.isFinite(said.expires_in) ? said.expires_in * 1e3 : 3600e3;
    token = { value: said.access_token, until: Date.now() + Math.max(60e3, lasts - 300e3) };
    return token.value;
  }
  // Twitch's answer to [path] (its `data`); a token Twitch no longer takes is replaced once.
  async function helix(path) {
    for (let attempt = 0; ; attempt++) {
      const response = await get('https://api.twitch.tv/helix/' + path,
        { headers: { 'client-id': twitchClientId, authorization: 'Bearer ' + await twitchToken() } });
      if (response.status === 401 && attempt === 0) {
        await response.body?.cancel().catch(() => {});
        token = null;
        continue;
      }
      const said = await response.json().catch(() => null);
      if (!response.ok || !Array.isArray(said?.data)) throw new Error(`${path.split('?')[0]} answered ${response.status}${said?.message ? ': ' + said.message : ''}`);
      return said.data;
    }
  }
  // Channels asked about within a moment of each other go to Twitch as one question (up to 100 each).
  let waiting = new Map(); // name → [resolve, …]
  let flush = null;
  const twitchLive = name => new Promise(resolve => {
    waiting.set(name, [...(waiting.get(name) ?? []), resolve]);
    flush ??= setTimeout(async () => {
      const asked = waiting;
      waiting = new Map();
      flush = null;
      const names = [...asked.keys()];
      for (let i = 0; i < names.length; i += 100) {
        const part = names.slice(i, i + 100);
        const answer = found => { for (const name of part) for (const done of asked.get(name)) done(found(name)); };
        try {
          const streams = await helix('streams?first=100&' + part.map(n => 'user_login=' + encodeURIComponent(n)).join('&'));
          const live = new Map(streams.filter(s => s?.type === 'live' && typeof s.user_login === 'string').map(s => [s.user_login.toLowerCase(), s]));
          answer(name => {
            const stream = live.get(name);
            if (!stream) return { live: false };
            const title = shortTitle(stream.title), game = shortTitle(stream.game_name), started = Date.parse(stream.started_at ?? '');
            return { live: true, url: channelUrl('twitch', name), ...(title && { title }), ...(game && { game }),
              ...(Number.isFinite(started) && started <= Date.now() + 60e3 && { since: Math.min(started, Date.now()) }) };
          });
        } catch (error) {
          say(error);
          // The pages instead, a few at a time.
          const found = new Map();
          for (let j = 0; j < part.length; j += 4) {
            await Promise.all(part.slice(j, j + 4).map(async name => found.set(name, await twitchPage(name).catch(() => null))));
          }
          answer(name => found.get(name) ?? null);
        }
      }
    }, batchMs);
  });
  const twitch = name => twitchApi ? twitchLive(name) : twitchPage(name);

  async function youtube(channel) {
    // SOCS: without it, YouTube answers from Europe with its cookie question instead of the page.
    const response = await get(`https://www.youtube.com/${channel}/live?hl=en`, { headers: { cookie: 'SOCS=CAI' } });
    if (!response.ok) return response.status === 404 ? { live: false } : null;
    const html = await page(response);
    const at = html.indexOf('"currentVideoEndpoint"');
    const id = at < 0 ? null : /"videoId":"([A-Za-z0-9_-]{11})"/.exec(html.slice(at, at + 800))?.[1];
    if (!id) {
      // The channel's own page: nothing live. Anything else (a cookie or "are you a robot" page): can't tell.
      return /"channelMetadataRenderer"|<link rel="canonical" href="https:\/\/www\.youtube\.com\/(?:channel\/|@)/.test(html)
        ? { live: false } : null;
    }
    const scheduled = /"isUpcoming":true|"dateText":\{"simpleText":"Scheduled|\{"text":" waiting"\}/.test(html);
    if (scheduled || !/"isLive":true/.test(html)) return { live: false };
    let title;
    const said = /"videoPrimaryInfoRenderer":\{"title":\{"runs":\[\{"text":("(?:[^"\\]|\\.)*")/.exec(html)?.[1];
    try { if (said) title = shortTitle(JSON.parse(said)); } catch { /* no title */ }
    return { live: true, url: `https://www.youtube.com/watch?v=${id}`, ...(title && { title }) };
  }

  return {
    // Newest first. A failed or unrecognized page must not reset the last good list.
    async uploads(channel, kind) {
      try {
        const response = await get(channelUrl('youtube', channel) + '/' + kind + '?hl=en', { headers: { cookie: 'SOCS=CAI' } });
        if (response.ok) return youtubeUploads(await page(response), kind);
        await response.body?.cancel();
      } catch { /* try again on the next check */ }
      return null;
    },
    /// Whether Twitch is asked through its own API (many channels at once), not by reading its pages.
    twitchApi,
    /// Whether there is a channel called [channel] on [on]: only known for Twitch with its API (true or false);
    /// null otherwise, or when it couldn't be told.
    async exists(on, channel) {
      if (on !== 'twitch' || !twitchApi) return null;
      try {
        return (await helix('users?login=' + encodeURIComponent(channel))).length > 0;
      } catch (error) {
        say(error);
        return null;
      }
    },
    /// Whether [channel] (as twitchChannel or youtubeChannel gave it) on [on] ('twitch' or 'youtube') is live now:
    /// { live: false }, { live: true, url, title, game, since } (title, game and since when the site says), or null
    /// when it couldn't be told.
    async check(on, channel) {
      try {
        return await (on === 'twitch' ? twitch(channel) : youtube(channel));
      } catch {
        return null;
      }
    },
  };
}
