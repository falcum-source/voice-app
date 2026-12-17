// "Listening on Spotify": people link their Spotify account (Settings → Privacy & Security → Activity), and while they're
// online the server asks Spotify what they're playing, so it shows on their profile card and under their name.
// It needs a Spotify app's keys (SPOTIFY_CLIENT_ID and SPOTIFY_CLIENT_SECRET, made at developer.spotify.com/dashboard),
// with each site's https://<site>/spotify-auth added there as a redirect URI. Without them, linking says it isn't set up.
//
// Linking is Spotify's usual sign-in (the "authorization code" flow): the browser goes to Spotify, Spotify sends it
// back to /spotify-auth with a one-time code, and the server swaps that for a refresh token, the only thing kept (in
// the database, encrypted with a key made from the app's secret: a new secret makes the old links unreadable, and
// those people link again). Only the "currently playing" permission is asked for: nothing can be changed in their
// Spotify, and their playlists, library and email aren't read.
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';

const ACCOUNTS = 'https://accounts.spotify.com';
const API = 'https://api.spotify.com/v1';
export const SPOTIFY_SCOPES = 'user-read-currently-playing user-read-playback-state';

const tidy = text => String(text ?? '').replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/gu, ' ').trim();
const short = (text, max = 120) => { const t = [...tidy(text)]; return t.length > max ? t.slice(0, max - 1).join('') + '…' : t.join(''); };

/// What Spotify's "currently playing" answer says, kept small: null when nothing is playing (paused, nothing on, or
/// something that isn't a song or a podcast episode, like an ad). `started`: when the song would have started had it
/// played straight through (now minus how far in it is), so the apps can count on without asking again.
export function nowPlayingFrom(json, at = Date.now()) {
  if (!json || json.is_playing !== true) return null;
  const item = json.item;
  if (!item || typeof item !== 'object') return null;
  const episode = json.currently_playing_type === 'episode' || item.type === 'episode';
  if (!episode && (json.currently_playing_type ?? 'track') !== 'track') return null;
  const title = short(item.name);
  if (!title) return null;
  const by = episode
    ? short(item.show?.name ?? item.show?.publisher)
    : short((Array.isArray(item.artists) ? item.artists : []).map(a => tidy(a?.name)).filter(Boolean).join(', '));
  const album = episode ? '' : short(item.album?.name);
  const images = (episode ? item.images ?? item.show?.images : item.album?.images) ?? [];
  // The smallest picture that's still at least 128 pixels (Spotify gives 640, 300 and 64), from Spotify's own server.
  const picture = [...(Array.isArray(images) ? images : [])]
    .filter(i => typeof i?.url === 'string' && /^https:\/\/i\.scdn\.co\//.test(i.url))
    .sort((a, b) => (a.width ?? 0) - (b.width ?? 0))
    .find((i, _, all) => (i.width ?? 0) >= 128 || i === all.at(-1));
  const link = item.external_urls?.spotify;
  const duration = Number(item.duration_ms), progress = Number(json.progress_ms);
  return {
    kind: episode ? 'episode' : 'track',
    id: typeof item.id === 'string' ? item.id : title,
    title,
    ...(by && { artist: by }),
    ...(album && { album }),
    ...(picture && { image: picture.url }),
    ...(typeof link === 'string' && /^https:\/\/open\.spotify\.com\//.test(link) && { url: link }),
    ...(Number.isFinite(duration) && duration > 0 && { duration: Math.round(duration) }),
    ...(Number.isFinite(progress) && progress >= 0 && { started: Math.round(at - progress) }),
  };
}

/// Spotify's sign-in and API. [clientId] and [clientSecret]: the Spotify app's keys (without them, [ready] is false).
export function createSpotify({ clientId = null, clientSecret = null, fetchImpl = fetch, timeoutMs = 12e3 } = {}) {
  const ready = Boolean(clientId && clientSecret);
  const key = ready ? createHash('sha256').update(`destinova spotify ${clientSecret}`).digest() : null;
  const call = (url, options = {}) => fetchImpl(url, { ...options, signal: AbortSignal.timeout(timeoutMs) });
  const basic = () => 'Basic ' + Buffer.from(`${clientId}:${clientSecret}`).toString('base64');

  // A failed answer as an error with its status (and, for 429, how long Spotify wants us to wait).
  async function failed(answer, what) {
    const body = await answer.json().catch(() => ({}));
    const error = new Error(`Spotify ${what}: ${answer.status} ${body?.error_description ?? body?.error?.message ?? body?.error ?? ''}`.trim());
    error.status = answer.status;
    error.code = typeof body?.error === 'string' ? body.error : undefined;
    const wait = Number(answer.headers?.get?.('retry-after'));
    if (Number.isFinite(wait)) error.retryAfterMs = wait * 1000;
    return error;
  }

  async function token(params, what) {
    const answer = await call(`${ACCOUNTS}/api/token`, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded', authorization: basic() },
      body: new URLSearchParams(params).toString(),
    });
    if (!answer.ok) throw await failed(answer, what);
    const json = await answer.json();
    if (typeof json?.access_token !== 'string') throw new Error(`Spotify ${what}: no token`);
    return { access: json.access_token, refresh: typeof json.refresh_token === 'string' ? json.refresh_token : null,
      expiresAt: Date.now() + (Number(json.expires_in) || 3600) * 1000 - 60e3 };
  }

  return {
    ready,
    /// Where to send the browser to link an account; Spotify sends it back to [redirectUri] with [state].
    authorizeUrl: (state, redirectUri) => `${ACCOUNTS}/authorize?${new URLSearchParams({
      client_id: clientId, response_type: 'code', redirect_uri: redirectUri, scope: SPOTIFY_SCOPES, state, show_dialog: 'true',
    })}`,
    /// Swaps the one-time code for tokens: { access, refresh, expiresAt }.
    exchange: (code, redirectUri) => token({ grant_type: 'authorization_code', code, redirect_uri: redirectUri }, 'sign-in'),
    /// A new access token from the kept refresh token (Spotify may hand back a new refresh token too).
    refresh: refreshToken => token({ grant_type: 'refresh_token', refresh_token: refreshToken }, 'refresh'),
    /// The account's name as Spotify shows it: { id, name }.
    async profile(access) {
      const answer = await call(`${API}/me`, { headers: { authorization: `Bearer ${access}` } });
      if (!answer.ok) throw await failed(answer, 'profile');
      const json = await answer.json();
      return { id: String(json?.id ?? ''), name: short(json?.display_name || json?.id || '', 64) };
    },
    /// What's playing now (see nowPlayingFrom), or null.
    async nowPlaying(access) {
      const answer = await call(`${API}/me/player/currently-playing?additional_types=episode`, { headers: { authorization: `Bearer ${access}` } });
      if (answer.status === 204) return null; // nothing on
      if (!answer.ok) throw await failed(answer, 'now playing');
      return nowPlayingFrom(await answer.json().catch(() => null));
    },
    /// The refresh token as it's kept in the database, and back (null when it can't be read: a new app secret).
    seal(text) {
      const iv = randomBytes(12);
      const cipher = createCipheriv('aes-256-gcm', key, iv);
      const sealed = Buffer.concat([cipher.update(text, 'utf8'), cipher.final()]);
      return [iv, cipher.getAuthTag(), sealed].map(b => b.toString('base64url')).join('.');
    },
    open(kept) {
      if (!key || typeof kept !== 'string') return null;
      try {
        const [iv, tag, sealed] = kept.split('.').map(p => Buffer.from(p, 'base64url'));
        const decipher = createDecipheriv('aes-256-gcm', key, iv);
        decipher.setAuthTag(tag);
        return Buffer.concat([decipher.update(sealed), decipher.final()]).toString('utf8');
      } catch {
        return null;
      }
    },
  };
}
