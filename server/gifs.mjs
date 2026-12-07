// The GIF picker: searches GIPHY for the app (trending when nothing is typed). The key stays on the server
// (GIPHY_API_KEY), so the apps never hold it; without one the picker says GIFs aren't set up. A picked GIF is sent as
// its link, which every app (old ones too) already shows as a picture under the message.
const PAGE = 24;
const CACHE_MS = 10 * 60e3;

export function createGifs({ apiKey = null, fetchImpl = fetch, now = Date.now } = {}) {
  const cache = new Map(); // query|offset → { at, answer }

  // GIPHY's answer as the app needs it: a small moving preview for the grid, and the link to send.
  const shape = gif => {
    const images = gif.images ?? {};
    const send = images.downsized_medium ?? images.downsized ?? images.original;
    const small = images.fixed_width ?? images.fixed_width_downsampled ?? send;
    if (!send?.url || !small?.url) return null;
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
  }

  return { routes, ready: Boolean(apiKey) };
}
