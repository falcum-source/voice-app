// The GIF picker: searches GIPHY for the app (trending when nothing is typed). The key stays on the server
// (GIPHY_API_KEY), so the apps never hold it; without one the picker says GIFs aren't set up. A picked GIF is sent as
// its link, which every app (old ones too) already shows as a picture under the message.
// GIPHY's terms (for a production key) ask for its usage pings: a GIF shown, clicked and sent. The apps tell the server
// (POST /api/gifs/events) and the server sends GIPHY's ping for it, with a GIPHY id per user (random_id), so GIPHY never
// sees the users' addresses.
const PAGE = 24;
const CACHE_MS = 10 * 60e3;
const EVENTS = { seen: 'onload', clicked: 'onclick', sent: 'onsent' };

export function createGifs({ apiKey = null, fetchImpl = fetch, now = Date.now } = {}) {
  const cache = new Map(); // query|offset → { at, answer }
  const pings = new Map(); // GIF id → GIPHY's ping links { onload, onclick, onsent }, from the searches
  const randomIds = new Map(); // user id → GIPHY's random_id for them (asked once per user while the server runs)

  // GIPHY's answer as the app needs it: a small moving preview for the grid, and the link to send.
  const shape = gif => {
    const images = gif.images ?? {};
    const send = images.downsized_medium ?? images.downsized ?? images.original;
    const small = images.fixed_width ?? images.fixed_width_downsampled ?? send;
    if (!send?.url || !small?.url) return null;
    const a = gif.analytics ?? {};
    const links = Object.fromEntries(Object.values(EVENTS).map(e => [e, a[e]?.url]).filter(([, url]) => url));
    if (Object.keys(links).length) {
      if (pings.size > 5000) pings.delete(pings.keys().next().value);
      pings.set(String(gif.id), links);
    }
    return {
      id: String(gif.id), title: String(gif.title ?? '').slice(0, 100),
      url: send.url.split('?')[0], preview: small.url.split('?')[0],
      width: Number(small.width) || 200, height: Number(small.height) || 200,
    };
  };

  async function search(query, offset) {
    const key = `${query.toLowerCase()}|${offset}`;
    const kept = cache.get(key);
    if (kept && now() - kept.at < CACHE_MS) return kept.answer;
    const params = new URLSearchParams({ api_key: apiKey, limit: String(PAGE), offset: String(offset), rating: 'pg-13' });
    if (query) params.set('q', query);
    const res = await fetchImpl(`https://api.giphy.com/v1/gifs/${query ? 'search' : 'trending'}?${params}`,
      { signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(`GIPHY answered ${res.status}`);
    const body = await res.json();
    const gifs = (body.data ?? []).map(shape).filter(Boolean);
    const total = Number(body.pagination?.total_count) || 0;
    const answer = { gifs, next: offset + PAGE < Math.min(total, 4999) && gifs.length ? offset + PAGE : null };
    if (cache.size > 500) cache.clear();
    cache.set(key, { at: now(), answer });
    return answer;
  }

  async function randomId(userId) {
    if (randomIds.has(userId)) return randomIds.get(userId);
    const asking = (async () => {
      try {
        const res = await fetchImpl(`https://api.giphy.com/v1/randomid?api_key=${encodeURIComponent(apiKey)}`,
          { signal: AbortSignal.timeout(8000) });
        const id = res.ok ? (await res.json())?.data?.random_id : null;
        if (typeof id === 'string' && id) return id;
      } catch { /* asked again next time */ }
      randomIds.delete(userId);
      return null;
    })();
    if (randomIds.size > 10000) randomIds.clear();
    randomIds.set(userId, asking);
    return asking;
  }

  // Sends GIPHY's pings for what a user did with GIFs; [ids] are GIF ids, or for "sent" also the link sent.
  async function report(userId, event, ids) {
    const kind = EVENTS[event];
    const links = ids.map(id => pings.get(gifId(id))?.[kind]).filter(Boolean);
    if (!links.length) return 0;
    const rid = await randomId(userId);
    await Promise.all(links.map(async link => {
      const url = new URL(link);
      url.searchParams.set('ts', String(now()));
      if (rid) url.searchParams.set('random_id', rid);
      try { await fetchImpl(String(url), { signal: AbortSignal.timeout(8000) }); } catch { /* a lost ping is fine */ }
    }));
    return links.length;
  }

  function routes(app, { auth, route, fail, limit }) {
    // GIFs for what's typed (?q=), or trending ones; ?offset= for the next page.
    app.get('/api/gifs', auth, limit, route(async req => {
      if (!apiKey) fail(503, 'GIFs aren’t set up on this server yet.');
      const query = String(req.query.q ?? '').trim().slice(0, 50);
      const offset = Math.min(Math.max(Math.floor(Number(req.query.offset) || 0), 0), 4900);
      try {
        return await search(query, offset);
      } catch {
        fail(502, 'Couldn’t load GIFs right now. Try again in a moment.');
      }
    }));

    // What the user did with GIFs from the picker, for GIPHY's pings: { event: 'seen' | 'clicked' | 'sent', ids }.
    // Answers at once; the pings go out after.
    app.post('/api/gifs/events', auth, limit, route(async req => {
      const event = String(req.body?.event ?? '');
      if (!EVENTS[event]) fail(400, 'Unknown GIF event.');
      const ids = (Array.isArray(req.body?.ids) ? req.body.ids : []).slice(0, 100).map(String);
      if (apiKey && ids.length) report(req.user.id, event, ids).catch(() => {});
      return { ok: true };
    }));
  }

  // A GIF's id, from its id or from the link sent for it.
  const gifId = idOrLink => /\/media\/(?:v1\.[A-Za-z0-9_.=-]+\/)?([A-Za-z0-9]+)\//.exec(idOrLink)?.[1] ?? idOrLink;

  // A GIPHY GIF (its link, as sent from the picker) as an emoji: GIPHY's small version of it (100 px tall), which is
  // light enough for an emoji. Only GIPHY's own links, so the server fetches nothing else.
  const MAX_EMOJI = 1024 * 1024;
  async function emojiPicture(link) {
    const id = /^https:\/\/(?:media\d*|i)\.giphy\.com\/media\/(?:v1\.[A-Za-z0-9_.=-]+\/)?([A-Za-z0-9]+)\/[A-Za-z0-9_]+\.(?:gif|webp)$/
      .exec(String(link ?? '').trim())?.[1];
    if (!id) return null;
    for (const size of ['100.gif', '100w.gif', '200.gif']) {
      let res;
      try {
        res = await fetchImpl(`https://i.giphy.com/media/${id}/${size}`, { signal: AbortSignal.timeout(8000) });
      } catch {
        continue;
      }
      if (!res.ok) continue;
      const bytes = Buffer.from(await res.arrayBuffer());
      if (bytes.length && bytes.length <= MAX_EMOJI && bytes.subarray(0, 4).toString('latin1') === 'GIF8') return bytes;
    }
    throw new Error('GIPHY had no small enough version');
  }

  return { routes, emojiPicture, report, ready: Boolean(apiKey) };
}
