// "Streaming now" for streams outside Destinova: whether someone's Twitch or YouTube channel is live right now, with
// the stream's title and link. Read from the sites' public pages, so no keys are needed:
// - Twitch: a channel's preview picture only exists while it's live (it redirects to a placeholder otherwise); the
//   channel's page then gives the title and when the stream started.
// - YouTube: a channel's /live address is the live stream's page while there is one. A scheduled stream that hasn't
//   started shows there too, and is told apart ("waiting", "Scheduled for", read in English).
// Neither is a promised API: when a page can't be read or doesn't look as expected, the answer is null ("can't tell")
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

export function createLiveChannels({ fetchImpl = fetch, timeoutMs = 12e3 } = {}) {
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

  async function twitch(name) {
    const url = `https://www.twitch.tv/${name}`;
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
    /// Whether [channel] (as twitchChannel or youtubeChannel gave it) on [on] ('twitch' or 'youtube') is live now:
    /// { live: false }, { live: true, url, title, since } (title and since when the page says), or null when it
    /// couldn't be told.
    async check(on, channel) {
      try {
        return await (on === 'twitch' ? twitch(channel) : youtube(channel));
      } catch {
        return null;
      }
    },
  };
}
