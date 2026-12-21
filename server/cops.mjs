// /search in the chat: looks up a Critical Ops player through the game's public API
// (https://criticalopsgame.com/api/, v2 with a token). The token stays on the server (COPS_API_KEY), as the API's terms ask; without
// one the old token-free API is tried (switched off by Dec 2026: it answers Endpoint Not Found). A token allows 60 calls a minute, so answers are kept for 5 minutes and shared.
export function copsName(value) {
  const name = String(value ?? '').trim().replace(/^@/, '').trim();
  // Spaces are part of player names. Commas would request multiple profiles.
  return name.length <= 40 && !/[,\s]/.test(name.replaceAll(' ', '')) ? name : '';
}

const API = 'https://default.prod.copsapi.criticalforce.fi/api/public/v2';
// The old API, without a token: used only while no token is set, for as long as Critical Ops keeps it on.
const OLD_API = 'https://default.prod.copsapi.criticalforce.fi/api/public';
const CACHE_MS = 5 * 60e3;
// The API gives an account's age as the most it can be ('1y' is under a year), so it's said that way.
const AGES = { '1w': 'under a week', '1m': 'under a month', '3m': 'under 3 months', '1y': 'under a year',
  '2y': 'under 2 years', '3y': 'under 3 years', '4y': 'under 4 years', '5y+': '5+ years' };

export function createCops({ apiKey = null, fetchImpl = fetch, now = Date.now, log = console } = {}) {
  // Tokens are cops_ and 48 hex digits; say so at start if the one in the settings looks cut short or mistyped.
  if (apiKey && !/^cops_[0-9a-f]{48}$/i.test(apiKey)) log.warn('COPS_API_KEY doesn’t look like a Critical Ops token (cops_ and 48 hex digits).');
  const cache = new Map(); // lower-cased username → { at, answer }

  const stats = s => ({ kills: s?.k ?? 0, deaths: s?.d ?? 0, assists: s?.a ?? 0, wins: s?.w ?? 0, losses: s?.l ?? 0 });

  // The API's profile, as the app shows it: totals over every season, and this season's ranked.
  const shape = p => {
    const basic = p.basic_info ?? {};
    const seasons = p.stats?.seasonal_stats ?? [];
    const total = { kills: 0, deaths: 0, assists: 0, wins: 0, losses: 0 };
    for (const season of seasons) {
      for (const kind of ['ranked', 'casual', 'custom']) {
        const s = stats(season[kind]);
        for (const key of Object.keys(total)) total[key] += s[key];
      }
    }
    const ranked = p.stats?.ranked ?? {};
    const thisSeason = stats(seasons[seasons.length - 1]?.ranked);
    const clan = p.clan?.basic_info;
    return {
      id: basic.user_id,
      name: String(basic.name ?? ''),
      level: basic.player_level?.level ?? 0,
      accountAge: p.account_age == null ? null : AGES[p.account_age] ?? String(p.account_age),
      banned: p.ban ? { permanent: p.ban.type === 0, daysLeft: p.ban.days_left ?? 0 } : null,
      clan: clan ? { name: String(clan.name ?? ''), tag: String(clan.tag ?? '') } : null,
      season: seasons.length ? seasons[seasons.length - 1].season : null,
      ranked: {
        rank: ranked.rank ?? 0, highestRank: ranked.highest_rank ?? 0, mmr: ranked.mmr ?? 0,
        wins: ranked.wins ?? 0, losses: ranked.losses ?? 0, placementLeft: ranked.placement_matches_left ?? 0,
        elitePosition: ranked.global_position ?? 0,
      },
      // This season's ranked kills, deaths and assists (for its K/D).
      seasonRanked: { kills: thisSeason.kills, deaths: thisSeason.deaths, assists: thisSeason.assists },
      total,
    };
  };

  async function lookUp(username) {
    const key = username.toLowerCase();
    const kept = cache.get(key);
    if (kept && now() - kept.at < CACHE_MS) return kept.answer;
    const res = await fetchImpl(`${apiKey ? API : OLD_API}/profile?usernames=${encodeURIComponent(username)}`,
      { headers: apiKey ? { authorization: `Bearer ${apiKey}` } : {}, signal: AbortSignal.timeout(8000) });
    let answer;
    if (res.status === 404) {
      // A missing player is a JSON error (user_not_found). A plain "Endpoint Not Found." means the address itself is
      // gone (the old token-free API, once Critical Ops switches it off): that's not "no such player".
      let body = null;
      try { body = JSON.parse(await res.text()); } catch {}
      if (!body) {
        log.error(apiKey ? 'Critical Ops answered Endpoint Not Found.'
          : 'The token-free Critical Ops API is gone (Endpoint Not Found): set COPS_API_KEY in this site’s settings.');
        throw new Error('Critical Ops address gone');
      }
      answer = null;
    }
    else if (res.status === 429) throw Object.assign(new Error('Critical Ops limit'), { busy: true });
    else if (res.status === 401) {
      log.error('Critical Ops refused COPS_API_KEY (wrong, cut short or revoked): check it in this site’s settings.');
      throw new Error('Critical Ops token refused');
    } else if (!res.ok) throw new Error(`Critical Ops answered ${res.status}`);
    else answer = ((await res.json()) ?? []).map(shape)[0] ?? null;
    if (cache.size > 1000) cache.clear();
    cache.set(key, { at: now(), answer });
    return answer;
  }

  // The v2 match index describes results (1 win, 2 loss, 3 draw). Check what is actually
  // visible during play without exposing history or treating a missing result as proof of a live match.
  async function rankedCheck(username) {
    if (!apiKey) return 'unavailable';
    const player = await lookUp(username);
    if (!Number.isSafeInteger(player?.id) || player.id <= 0) return 'unavailable';
    const res = await fetchImpl(`${API}/matches/player?user_id=${player.id}`,
      { headers: { authorization: `Bearer ${apiKey}` }, signal: AbortSignal.timeout(8000) });
    if (!res.ok) {
      await res.body?.cancel();
      return 'unavailable';
    }
    const body = await res.json();
    const matches = Array.isArray(body) ? body : body?.matches;
    if (!Array.isArray(matches)) return 'unavailable';
    const ranked = matches.filter(m => m?.game_type === 1);
    if (!ranked.length) return 'none';
    return ranked.every(m => [1, 2, 3].includes(m.result)) ? 'finished' : 'unknown';
  }

  function routes(app, { auth, route, fail, limit }) {
    // A Critical Ops player by username (?name=): { player }.
    app.get('/api/cops/player', auth, limit, route(async req => {
      const name = copsName(req.query.name);
      if (!name) fail(400, 'Say a Critical Ops name: /search name');
      let player;
      try {
        player = await lookUp(name);
      } catch (error) {
        if (error.busy) fail(503, 'Lots of searches right now. Try again in a minute.');
        fail(502, 'Couldn’t reach Critical Ops right now. Try again in a moment.');
      }
      if (!player) fail(404, `There’s no Critical Ops player called ${name}.`);
      return { player };
    }));
  }

  return { routes, ready: true, lookUp, rankedCheck };
}
