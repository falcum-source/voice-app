// Link cards: when a message has a web address, the app shows a card under it with the page's title, description and
// picture, like Discord. The server fetches the page (so people's IP addresses aren't sent to the sites, and the
// website version has no cross-site problems) and hands out the picture through itself as well.
//
// Some sites get their own card: YouTube (a big thumbnail with a play button, and the channel), Twitch, TikTok,
// Spotify, SoundCloud, Steam, GitHub, Reddit, X, Instagram, Discord and Kick (their colour and name).
//
// Safety: only http(s) on the usual ports, never addresses inside a private network (checked again after every
// redirect), short timeouts, and a size limit on everything read.
import { createHmac, randomBytes } from 'node:crypto';
import { lookup } from 'node:dns/promises';
import http from 'node:http';
import https from 'node:https';
import { isIP } from 'node:net';

const PAGE_BYTES = 768 * 1024; // enough for the <head> of nearly any page
const IMAGE_BYTES = 6 * 1024 * 1024;
// Link pictures bigger than this are made smaller ([smaller]), to this width at most.
const SHRINK_OVER = 400 * 1024;
const SHRINK_WIDTH = 720;
let sharpModule;
const TIMEOUT_MS = 7000;
const OK_TTL = 6 * 3600e3;
// A link that gave no card is tried again after a couple of minutes: it may only have been down for a moment (or
// restarting, like this server right after an update).
const FAIL_TTL = 2 * 60e3;
const MAX_CACHED = 2000;
const AGENT = 'Mozilla/5.0 (compatible; DestinovaBot/1.0; +https://destinovacall.com) facebookexternalhit/1.1';

// Sites with their own look. `video`: the picture is a video's, shown big with a play button.
const BRANDS = [
  { id: 'youtube', name: 'YouTube', color: '#FF0033', hosts: ['youtube.com', 'youtu.be', 'youtube-nocookie.com'], video: true },
  { id: 'twitch', name: 'Twitch', color: '#9146FF', hosts: ['twitch.tv'], video: true },
  { id: 'tiktok', name: 'TikTok', color: '#FE2C55', hosts: ['tiktok.com'], video: true },
  { id: 'kick', name: 'Kick', color: '#53FC18', hosts: ['kick.com'], video: true },
  { id: 'spotify', name: 'Spotify', color: '#1DB954', hosts: ['spotify.com'] },
  { id: 'soundcloud', name: 'SoundCloud', color: '#FF5500', hosts: ['soundcloud.com'] },
  { id: 'steam', name: 'Steam', color: '#66C0F4', hosts: ['steampowered.com', 'steamcommunity.com'] },
  { id: 'github', name: 'GitHub', color: '#F0F6FC', hosts: ['github.com'] },
  { id: 'reddit', name: 'Reddit', color: '#FF4500', hosts: ['reddit.com', 'redd.it'] },
  { id: 'x', name: 'X', color: '#E7E9EA', hosts: ['x.com', 'twitter.com'] },
  { id: 'instagram', name: 'Instagram', color: '#E1306C', hosts: ['instagram.com'] },
  { id: 'discord', name: 'Discord', color: '#5865F2', hosts: ['discord.gg', 'discord.com'] },
];
const SMALL = new Set(['spotify', 'soundcloud']);
const brandOf = host => BRANDS.find(b => b.hosts.some(h => host === h || host.endsWith('.' + h)));

// Sites that describe their posts better through oEmbed than through their page.
const OEMBED = {
  youtube: url => `https://www.youtube.com/oembed?format=json&url=${encodeURIComponent(url)}`,
  tiktok: url => `https://www.tiktok.com/oembed?url=${encodeURIComponent(url)}`,
  spotify: url => `https://open.spotify.com/oembed?url=${encodeURIComponent(url)}`,
  soundcloud: url => `https://soundcloud.com/oembed?format=json&url=${encodeURIComponent(url)}`,
  reddit: url => `https://www.reddit.com/oembed?url=${encodeURIComponent(url)}`,
};

/** The YouTube video a link points at (watch, youtu.be, shorts, live, embed), or null. */
/// A GIF site's page for one GIF: { giphy: id } for GIPHY's (giphy.com/gifs/name-id), 'page' for Tenor's
/// (tenor.com/view/...), whose og:image is the GIF. null for anything else.
export function gifPage(raw) {
  let u;
  try { u = new URL(raw); } catch { return null; }
  const host = u.hostname.toLowerCase().replace(/^www\./, '');
  if (host === 'giphy.com') {
    const id = /^\/(?:gifs|stickers)\/(?:[^/]*-)?([A-Za-z0-9]{6,})\/?$/.exec(u.pathname)?.[1];
    return id ? { giphy: id } : null;
  }
  // GIPHY's own GIF files (media2.giphy.com/media/v1.xyz/ID/giphy.gif?cid=..., i.giphy.com/ID.gif): they answer a
  // browser with a web page, so the card would be that page's; go straight to the GIF instead.
  if (/^(?:media\d*|i)\.giphy\.com$/.test(host)) {
    const parts = u.pathname.split('/').filter(Boolean);
    if (parts[0] === 'media') parts.shift();
    while (parts[0]?.startsWith('v1.')) parts.shift();
    const id = /^([A-Za-z0-9]{6,})(?:\.(?:gif|webp))?$/.exec(parts[0] ?? '')?.[1];
    return id ? { giphy: id } : null;
  }
  if (host === 'tenor.com' && /^\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?view\/[^/]+$/i.test(u.pathname)) return 'page';
  return null;
}

/// Whether [text] is only a GIF's link (the GIF picker's, an address ending in .gif, or a GIPHY or Tenor page): the
/// apps show it as the GIF, so a role that can't send links can still send GIFs.
export function isLoneGifLink(text) {
  const t = String(text ?? '').trim();
  return /^https:\/\/media\d*\.giphy\.com\/media\/[A-Za-z0-9]+\/[A-Za-z0-9_]+\.(?:gif|webp)$/.test(t)
    || /^https?:\/\/(?:[^\s/]+\/[^\s?#]*\.gif(?:[?#]\S*)?|(?:www\.)?giphy\.com\/(?:gifs|stickers)\/\S+|(?:media\d*|i)\.giphy\.com\/\S+|(?:www\.)?tenor\.com\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?view\/\S+)$/i.test(t);
}

// Bare addresses (example.com, discord.gg/abc) count as links too, for the usual endings: not every word with a dot
// ("e.g.", "v1.2", "file.txt") is a web address.
const LINK_ENDINGS = 'com|net|org|io|gg|co|me|tv|app|dev|xyz|info|biz|ly|to|be|us|uk|de|fr|nl|ru|ca|au|eu|es|it|pl|br|in|' +
  'site|online|store|shop|live|link|club|fun|top|art|ai|so|sh|cc|ws|vip|pro|page|blog|news|zip|mov';
const LINK_RE = new RegExp(`https?://\\S|\\bwww\\.[a-z0-9-]+\\.[a-z]|(?<![\\w@.-])(?:[a-z0-9-]+\\.)+(?:${LINK_ENDINGS})(?![\\w-])`, 'i');
/// Whether [text] has a web address in it (a lone GIF link doesn't count: see [isLoneGifLink]).
export function hasLink(text) {
  const t = String(text ?? '');
  return !isLoneGifLink(t) && LINK_RE.test(t);
}

export function youTubeId(url) {
  const u = new URL(url);
  const host = u.hostname.replace(/^(www|m|music)\./, '');
  let id = null;
  if (host === 'youtu.be') id = u.pathname.slice(1).split('/')[0];
  else if (host.endsWith('youtube.com') || host.endsWith('youtube-nocookie.com')) {
    id = u.searchParams.get('v') ?? /^\/(?:shorts|live|embed|v)\/([^/?#]+)/.exec(u.pathname)?.[1] ?? null;
  }
  return id && /^[\w-]{6,20}$/.test(id) ? id : null;
}

// ---------- Not reaching into private networks ----------
function privateAddress(ip) {
  if (isIP(ip) === 4) {
    const [a, b] = ip.split('.').map(Number);
    return a === 0 || a === 10 || a === 127 || (a === 100 && b >= 64 && b <= 127) || (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 192 && b === 0) || (a === 198 && (b === 18 || b === 19)) || a >= 224;
  }
  if (isIP(ip) !== 6) return true;
  // Written out in full (8 groups of 16 bits), as an address can be spelled several ways: web addresses write an IPv4
  // one inside IPv6 in hex ([::ffff:127.0.0.1] becomes [::ffff:7f00:1]).
  let v6 = ip.toLowerCase().replace(/%.*$/, '');
  const dotted = /(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(v6);
  if (dotted) v6 = v6.slice(0, dotted.index) + ((dotted[1] << 8) | dotted[2]).toString(16) + ':' + ((dotted[3] << 8) | dotted[4]).toString(16);
  const [head, tail] = v6.split('::');
  const part = s => (s ? s.split(':').map(g => parseInt(g, 16)) : []);
  const g = tail === undefined ? part(head) : [...part(head), ...Array(8 - part(head).length - part(tail).length).fill(0), ...part(tail)];
  const v4 = (hi, lo) => `${hi >> 8}.${hi & 255}.${lo >> 8}.${lo & 255}`;
  // ::ffff:a.b.c.d (mapped) and ::ffff:0:a.b.c.d (translated) reach IPv4 addresses.
  if (g.slice(0, 5).every(x => x === 0) && g[5] === 0xffff) return privateAddress(v4(g[6], g[7]));
  if (g.slice(0, 4).every(x => x === 0) && g[4] === 0xffff && g[5] === 0) return privateAddress(v4(g[6], g[7]));
  // ::, ::1 and the old IPv4-compatible ::a.b.c.d; fc00::/7 (private), fe80::/10 and fec0::/10 (local), ff00::/8
  // (multicast), 64:ff9b::/96 and 64:ff9b:1::/48 (NAT64).
  return g.slice(0, 6).every(x => x === 0) || (g[0] & 0xfe00) === 0xfc00 || (g[0] & 0xffc0) === 0xfe80 ||
    (g[0] & 0xffc0) === 0xfec0 || (g[0] & 0xff00) === 0xff00 || (g[0] === 0x64 && g[1] === 0xff9b);
}

export function createLinks({ allowPrivate = false, resolve = lookup } = {}) {
  // Signs the pictures' addresses. The server gives the one it keeps (see app.mjs): apps hold on to the cards they have
  // been given, so with a new one at each start every GIF and link picture in an open app was gone after an update.
  let secret = randomBytes(32);
  const setSecret = value => { secret = value; };
  const cache = new Map(); // url → { at, ttl, value: Promise }
  const images = new Map(); // url → { type, bytes } (small, recent)
  let imageBytes = 0;

  async function checkUrl(raw) {
    let u;
    try { u = new URL(raw); } catch { throw new Error('bad url'); }
    if (u.protocol !== 'https:' && u.protocol !== 'http:') throw new Error('not http');
    if (u.username || u.password) throw new Error('credentials');
    if (u.port && !allowPrivate && !['80', '443', '8080', '8443'].includes(u.port)) throw new Error('port');
    const host = u.hostname.replace(/^\[|\]$/g, '');
    if (!allowPrivate) {
      if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local') || host.endsWith('.internal')) throw new Error('private');
      const addresses = isIP(host) ? [{ address: host }] : await resolve(host, { all: true });
      if (!addresses.length || addresses.some(a => privateAddress(a.address))) throw new Error('private');
    }
    return u;
  }

  // The addresses a name stands for, checked like checkUrl does, for the connection itself: a name that pointed at a
  // public address for checkUrl can't point at a private one by the time the request connects (DNS rebinding).
  function pinnedLookup(hostname, options, callback) {
    resolve(hostname, { all: true }).then(found => {
      const family = options?.family === 4 || options?.family === 6 ? options.family : 0;
      const list = found.map(a => ({ address: a.address, family: a.family ?? isIP(a.address) })).filter(a => !family || a.family === family);
      if (!list.length) throw Object.assign(new Error(`no address for ${hostname}`), { code: 'ENOTFOUND' });
      if (!allowPrivate && list.some(a => privateAddress(a.address))) throw new Error('private');
      if (options?.all) callback(null, list);
      else callback(null, list[0].address, list[0].family);
    }).catch(error => callback(error));
  }

  // One GET (no redirects followed), connecting only to checked addresses. Gives what's used of a fetch() Response.
  function get(u, accept) {
    return new Promise((done, failed) => {
      const req = (u.protocol === 'https:' ? https : http).request(u, {
        lookup: pinnedLookup,
        signal: AbortSignal.timeout(TIMEOUT_MS),
        headers: { 'user-agent': AGENT, accept, 'accept-language': 'en-US,en;q=0.8' },
      }, res => {
        res.on('error', () => {}); // a body nobody reads any more (timed out or cut off) mustn't crash the server
        done({
          status: res.statusCode,
          ok: res.statusCode >= 200 && res.statusCode < 300,
          headers: { get: name => { const v = res.headers[name.toLowerCase()]; return v == null ? null : [v].flat().join(', '); } },
          body: { [Symbol.asyncIterator]: () => res[Symbol.asyncIterator](), cancel: async () => { res.destroy(); } },
        });
      });
      req.on('error', failed);
      req.end();
    });
  }

  // GET with redirects followed by hand, each one checked. Returns the final response.
  async function safeFetch(raw, accept) {
    let url = raw;
    for (let hop = 0; hop < 5; hop++) {
      const u = await checkUrl(url);
      const res = await get(u, accept);
      if (res.status >= 300 && res.status < 400 && res.headers.get('location')) {
        await res.body?.cancel();
        url = new URL(res.headers.get('location'), u).href;
        continue;
      }
      return { res, url: u.href };
    }
    throw new Error('too many redirects');
  }

  async function readUpTo(res, limit) {
    const chunks = [];
    let size = 0;
    for await (const chunk of res.body ?? []) {
      chunks.push(chunk);
      size += chunk.length;
      if (size >= limit) break;
    }
    await res.body?.cancel().catch(() => {});
    return Buffer.concat(chunks).subarray(0, limit);
  }

  async function json(url) {
    try {
      const { res } = await safeFetch(url, 'application/json');
      if (!res.ok) return null;
      return JSON.parse((await readUpTo(res, 256 * 1024)).toString('utf8'));
    } catch {
      return null;
    }
  }

  // ---------- Reading a page's card ----------
  const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
  // A number past the last character there is (&#99999999;) would throw and lose the whole card: it's left as it is.
  const character = (n, all) => (n <= 0x10ffff ? String.fromCodePoint(n) : all);
  const decode = s => s.replace(/&(#x[\da-f]+|#\d+|[a-z]+);/gi, (all, e) =>
    e[0] === '#' ? character(e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : Number(e.slice(1)), all) : entities[e.toLowerCase()] ?? all);
  const tidy = (s, max) => {
    if (!s) return null;
    const t = decode(String(s)).replace(/\s+/g, ' ').trim();
    return t ? (t.length > max ? t.slice(0, max - 1).trimEnd() + '…' : t) : null;
  };

  // Every <name …> tag in a page's head, found by walking it once: a page made to be slow to read (thousands of
  // "<meta" with no ">") would keep a pattern like /<meta\b[^>]*>/ busy for minutes, with the whole server waiting.
  function tagsOf(head, lower, name) {
    const tags = [];
    const open = '<' + name;
    let from = 0;
    while (tags.length < 400) {
      const at = lower.indexOf(open, from);
      if (at === -1) break;
      from = at + open.length;
      if (/\w/.test(lower[from] ?? '')) continue; // <metadata>, <linker>
      const end = lower.indexOf('>', at);
      if (end === -1) break;
      if (end - at <= 4000) tags.push(head.slice(at, end + 1));
      from = end + 1; // the next tag may start right here (a page with no line breaks)
    }
    return tags;
  }
  function titleOf(head, lower) {
    const at = lower.indexOf('<title');
    const start = at === -1 ? -1 : lower.indexOf('>', at);
    const end = start === -1 ? -1 : lower.indexOf('<', start);
    if (end === -1 || !lower.startsWith('</title', end)) return undefined;
    return head.slice(start + 1, Math.min(end, start + 1 + 2000));
  }
  function readPage(html, base) {
    const head = html.slice(0, (html.search(/<body[\s>]/i) + 1 || html.length + 1) - 1 + 2000);
    // Only A-Z: lower-casing everything changes the length of some letters (İ), and the places found in one
    // would no longer be the same places in the other.
    const lower = head.replace(/[A-Z]+/g, c => c.toLowerCase());
    const meta = {};
    const links = tagsOf(head, lower, 'link');
    for (const tag of tagsOf(head, lower, 'meta')) {
      const attr = name => new RegExp(`\\b${name}\\s*=\\s*("([^"]*)"|'([^']*)'|([^\\s>]+))`, 'i').exec(tag);
      const key = (attr('property') ?? attr('name') ?? attr('itemprop'));
      const value = attr('content');
      if (!key || !value) continue;
      const k = (key[2] ?? key[3] ?? key[4]).toLowerCase();
      if (!(k in meta)) meta[k] = value[2] ?? value[3] ?? value[4];
    }
    const link = rel => {
      for (const tag of links) {
        // The attribute read once, then looked through: one pattern for both is slow on a tag made of "rel=rel=rel=".
        const given = /(?<![-\w])rel\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(tag);
        if (!given || !(given[2] ?? given[3] ?? given[4].replace(/\/$/, '')).toLowerCase().split(/\s+/).includes(rel)) continue;
        const href = /\bhref\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(tag);
        if (href) return decode(href[2] ?? href[3] ?? href[4]);
      }
      return null;
    };
    const absolute = s => { try { return s ? new URL(decode(s), base).href : null; } catch { return null; } };
    const title = meta['og:title'] ?? meta['twitter:title'] ?? titleOf(head, lower);
    return {
      title: tidy(title, 200),
      description: tidy(meta['og:description'] ?? meta['twitter:description'] ?? meta.description, 350),
      site: tidy(meta['og:site_name'] ?? meta['application-name'], 80),
      image: absolute(meta['og:image:secure_url'] ?? meta['og:image'] ?? meta['og:image:url'] ?? meta['twitter:image'] ?? meta['twitter:image:src']),
      imageWidth: Number(meta['og:image:width']) || null,
      // A page that asks for a small card ("summary"), or whose picture is square (a logo or icon), gets its picture
      // small beside the words, like Discord.
      small: meta['twitter:card'] === 'summary' ||
        (Number(meta['og:image:width']) > 0 && Number(meta['og:image:width']) === Number(meta['og:image:height'])),
      large: meta['twitter:card'] === 'summary_large_image' || Boolean(meta['og:video'] || meta['og:video:url']),
      color: /^#[\da-f]{6}$/i.test(meta['theme-color'] ?? '') ? meta['theme-color'] : null,
      icon: absolute(link('icon') ?? link('apple-touch-icon') ?? link('apple-touch-icon-precomposed')) ?? absolute('/favicon.ico'),
    };
  }

  // This server's own pictures (a favourite GIF's copy, see app.mjs): read straight from it, not over the network.
  // (`ownTile`: the small copy of one for the GIF picker, asked for with &w=.)
  let ownImage = () => null, ownTile = async () => null;
  const setOwnImages = (fn, tile) => { ownImage = fn; ownTile = tile ?? ownTile; };

  async function build(raw) {
    if (ownImage(String(raw))) {
      return { url: String(raw), site: null, brand: null, color: null, title: null, author: null, description: null,
        image: String(raw), large: true, video: false, imageOnly: true, icon: null };
    }
    // A GIPHY page: its GIF, without reading the page (or looking its address up: nothing is fetched from it here).
    const gif = gifPage(raw);
    if (gif?.giphy) {
      return { url: new URL(raw).href, site: 'GIPHY', brand: null, color: null, title: null, author: null, description: null,
        image: `https://i.giphy.com/media/${gif.giphy}/giphy.gif`, large: true, video: false, imageOnly: true, icon: null };
    }
    const url = (await checkUrl(raw)).href;
    const host = new URL(url).hostname.replace(/^www\./, '');
    const brand = brandOf(host);
    const ytId = brand?.id === 'youtube' ? youTubeId(url) : null;
    const [page, embed] = await Promise.all([
      (async () => {
        try {
          const { res, url: final } = await safeFetch(url, 'text/html,application/xhtml+xml;q=0.9,image/*;q=0.8,*/*;q=0.5');
          if (!res.ok) { await res.body?.cancel(); return null; }
          const type = res.headers.get('content-type') ?? '';
          // A link straight to a picture: the card is the picture.
          if (/^image\/(png|jpe?g|gif|webp)/i.test(type)) { await res.body?.cancel(); return { image: final, large: true, title: null, imageOnly: true }; }
          if (!/html|xml/i.test(type)) { await res.body?.cancel(); return null; }
          const read = readPage((await readUpTo(res, PAGE_BYTES)).toString('utf8'), final);
          // A GIF site's page (Tenor): the card is the GIF itself, like a link straight to it.
          if (gif === 'page' && read.image && /\.(gif|webp)$/i.test(new URL(read.image).pathname)) {
            return { image: read.image, large: true, title: null, imageOnly: true };
          }
          return read;
        } catch {
          return null;
        }
      })(),
      brand && OEMBED[brand.id] ? json(OEMBED[brand.id](url)) : null,
    ]);
    // A well-known site that wouldn't describe the page: still its own card, named after the address.
    if (!page && !embed && !ytId) {
      if (!brand) return null;
      const pathname = new URL(url).pathname;
      let path;
      try { path = decodeURIComponent(pathname); } catch { path = pathname; } // e.g. a cut-off %E2%82
      path = path.replace(/\/+$/, '').replace(/^\//, '');
      return { url, site: brand.name, brand: brand.id, color: brand.color, title: path ? tidy(path, 120) : brand.name, author: null,
        description: null, image: null, large: false, video: false, imageOnly: false, icon: null };
    }
    const card = {
      url,
      site: brand?.name ?? page?.site ?? host,
      brand: brand?.id ?? null,
      color: brand?.color ?? page?.color ?? null,
      title: tidy(embed?.title, 200) ?? page?.title ?? null,
      author: tidy(embed?.author_name, 100),
      description: page?.description ?? null,
      image: (ytId ? `https://i.ytimg.com/vi/${ytId}/maxresdefault.jpg` : null) ?? page?.image ?? embed?.thumbnail_url ?? null,
      // Big for videos and pages that ask for a big picture; small beside the words for covers, profile pictures and
      // logos (music, people on X, GitHub's own picture).
      large: !SMALL.has(brand?.id) && !/profile_images|avatars\./.test(page?.image ?? '') &&
        !(page?.small && !ytId && !brand?.video) &&
        Boolean(page?.large || brand?.video || ytId || page?.imageOnly || (page?.imageWidth ?? 0) >= 500),
      video: Boolean(brand?.video && (ytId || page?.large || embed)),
      imageOnly: Boolean(page?.imageOnly),
      icon: page?.icon ?? null,
    };
    // YouTube's description is mostly links and hashtags: one line of it is enough, like Discord.
    if (brand?.id === 'youtube' && card.description) card.description = tidy(card.description, 140);
    if (!card.title && !card.image && !card.description) return null;
    return card;
  }

  // The card, with its pictures turned into addresses on this server.
  const sign = url => createHmac('sha256', secret).update(url).digest('base64url').slice(0, 22);
  const proxied = url => url ? `/api/links/image?u=${encodeURIComponent(url)}&s=${sign(url)}` : null;

  async function preview(raw) {
    const key = String(raw);
    const hit = cache.get(key);
    if (hit && Date.now() - hit.at < hit.ttl) return hit.value;
    const value = build(key).catch(() => null);
    const entry = { at: Date.now(), ttl: OK_TTL, value };
    cache.set(key, entry);
    if (cache.size > MAX_CACHED) cache.delete(cache.keys().next().value);
    value.then(card => { if (!card) entry.ttl = FAIL_TTL; });
    return value;
  }

  // One picture being fetched (and made smaller) once, however many ask for it at the same time.
  const fetching = new Map();
  const failed = new Map(); // url → until when it isn't tried again
  async function image(url) {
    const own = ownImage(url);
    if (own) return own;
    const cached = images.get(url);
    if (cached) return cached;
    // One that just failed (gone, too big, not a picture) isn't fetched again for a couple of minutes; one whose site
    // didn't answer, or was too busy to, for a few seconds.
    if (failed.get(url) > Date.now()) return null;
    let pending = fetching.get(url);
    if (!pending) {
      const fail = ms => {
        if (failed.size >= 2000) failed.clear();
        failed.set(url, Date.now() + ms);
        return null;
      };
      pending = fetchImage(url).then(picture => picture ?? fail(120e3), () => fail(5e3)).finally(() => fetching.delete(url));
      fetching.set(url, pending);
    }
    return pending;
  }

  async function fetchImage(url) {
    // The full animation can exceed IMAGE_BYTES. Cache a smaller rendition under
    // the same signed URL so subsequent views don't download the original again.
    const giphy = /^https:\/\/i\.giphy\.com\/media\/([A-Za-z0-9]+)\/giphy\.gif$/.exec(url);
    const result = giphy
      ? await downloadImage(url).catch(() => null) ?? await downloadImage(`https://media.giphy.com/media/${giphy[1]}/200w.gif`)
      : await downloadImage(url);
    if (!result) return null;
    images.set(url, result);
    imageBytes += result.bytes.length;
    while (imageBytes > 40 * 1024 * 1024 && images.size) {
      const [oldest, old] = images.entries().next().value;
      images.delete(oldest);
      imageBytes -= old.bytes.length;
    }
    return result;
  }

  async function downloadImage(url) {
    let { res } = await safeFetch(url, 'image/avif,image/webp,image/png,image/jpeg,image/gif,*/*;q=0.5');
    // Not every YouTube video has the full-size thumbnail; the smaller one always exists.
    // (A live stream's, `_live`, see livePicture in app.mjs: its smaller one is the same shape.)
    if (res.status === 404 && /^https:\/\/i\.ytimg\.com\/vi\/[\w-]+\/maxresdefault(?:\.jpg|_live\.jpg\?t=\d+)$/.test(url)) {
      await res.body?.cancel();
      ({ res } = await safeFetch(url.replace('maxresdefault_live', 'mqdefault_live').replace('maxresdefault', 'hqdefault'), 'image/*'));
    }
    const type = (res.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
    if (res.status === 429 || res.status >= 500) {
      await res.body?.cancel();
      throw new Error(`busy (${res.status})`); // worth another try soon
    }
    if (!res.ok || !/^image\/(png|jpeg|jpg|gif|webp|x-icon|vnd\.microsoft\.icon)$/.test(type)) {
      await res.body?.cancel();
      return null;
    }
    const bytes = await readUpTo(res, IMAGE_BYTES + 1);
    if (bytes.length > IMAGE_BYTES) return null;
    return await smaller(type, bytes).catch(() => null) ?? { type, bytes };
  }

  // A big link picture (a GIF of several MB) made smaller once here: the apps show it at most 420 points across, but
  // downloaded and decoded every frame at full size it took a processor core while scrolling a chat full of them.
  // Moving ones become a moving WebP (much smaller than a GIF); kept as it was when that isn't smaller.
  async function smaller(type, bytes) {
    if (bytes.length <= SHRINK_OVER || !/^image\/(png|jpeg|jpg|gif|webp)$/.test(type)) return null;
    sharpModule ??= import('sharp').then(m => m.default, () => null);
    const sharp = await sharpModule;
    if (!sharp) return null;
    const options = { animated: true, limitInputPixels: 80_000_000 };
    const meta = await sharp(bytes, options).metadata();
    const moving = (meta.pages ?? 1) > 1;
    if (!meta.width || (meta.width <= SHRINK_WIDTH && !moving)) return null;
    let picture = sharp(bytes, options).timeout({ seconds: 20 })
      .resize({ width: SHRINK_WIDTH, withoutEnlargement: true });
    picture = moving || type !== 'image/jpeg' && type !== 'image/jpg'
      ? picture.webp({ quality: 80, effort: 2 })
      : picture.jpeg({ quality: 85, mozjpeg: true });
    const out = await picture.toBuffer();
    if (out.length >= bytes.length) return null;
    return { type: moving || type !== 'image/jpeg' && type !== 'image/jpg' ? 'image/webp' : 'image/jpeg', bytes: out };
  }

  function routes(app, { auth, route, fail, limit, imageLimit = (_req, _res, next) => next() }) {
    app.get('/api/links/preview', auth, limit, route(async req => {
      const url = String(req.query.url ?? '');
      if (!/^https?:\/\//i.test(url) || url.length > 2000) fail(400, 'That isn’t a web address.');
      const card = await preview(url);
      return { preview: card && { ...card, image: proxied(card.image), icon: proxied(card.icon) } };
    }));

    app.get('/api/links/image', auth, imageLimit, async (req, res, next) => {
      try {
        const url = String(req.query.u ?? '');
        // This server's own GIFs are public (/gif/<id>.gif), so they need no signature.
        const own = url ? req.query.w && await ownTile(url, req.query.w) || ownImage(url) : null;
        if (!own && (!url || String(req.query.s ?? '') !== sign(url))) fail(404, 'That picture is gone.');
        const picture = own ?? await image(url).catch(() => null);
        if (!picture) fail(404, 'That picture is gone.');
        res.set({ 'content-type': picture.type, 'cache-control': 'private, max-age=86400', 'x-content-type-options': 'nosniff' })
          .end(picture.bytes);
      } catch (error) {
        next(error);
      }
    });
  }

  return { routes, preview, checkUrl, proxied, setOwnImages, setSecret };
}
