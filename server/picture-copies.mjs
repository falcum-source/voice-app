// Copies of pictures at what the apps show of them: the first frame of a moving profile picture, a picture in a chat as
// wide as its preview there, a still banner as wide as its card, and a big favourite GIF for its tile in the GIF picker.
// Made here once, when it's first asked for, with sharp (an optional package: without it everyone gets the original, as
// before), and kept in the database beside the picture. Whether someone may see a picture is for the route that sends it
// to check, before asking here for its copy: a copy has no address of its own.
let sharpModule;
const loadSharp = () => sharpModule ??= import('sharp').then(m => m.default, () => null);

const MAX_PIXELS = 40_000_000; // of one frame: far above any picture the apps make
const SECONDS = 10; // for one copy

// How wide copies are: steps of 32 pixels, as the app's previews (previewProvider in chat_preview.dart, bannerPixels),
// so one is never made smaller a second time on the device. 0 for anything else that's asked for.
const [NARROWEST, WIDEST, STEP] = [192, 1600, 32];
export const copyWidth = asked => {
  const w = /^\d{3,4}$/.test(asked ?? '') ? Number(asked) : 0;
  return w >= NARROWEST && w <= WIDEST && w % STEP === 0 ? w : 0;
};
const TALLEST = 1600; // as the previews too
const LARGE = 200 * 1024; // smaller files are quick enough themselves, and then open at once
const LARGE_BANNER = 64 * 1024; // (several show at once)
const WIDTHS = 6; // of one picture; it's sent itself at any more
const DAY = 24 * 3600e3;
const UNUSED = 30 * DAY; // one nobody asked for this long goes,
const KEEP_BYTES = 256 * 1024 ** 2; // and the ones longest unused past this in all (each of the 14 daily backups has them too)
const WAITING = 60; // copies waiting to be made; more pictures at once are sent themselves

// Favourite GIFs: a copy this wide of one that's at least WIDE_GIF wide, or HARDLY_WIDER and heavy. A moving WebP of nearly
// the same size takes more to play than the GIF does, so the rest are left as they are.
export const TILE = 480;
const [WIDE_GIF, HARDLY_WIDER] = [830, 600];
const [HEAVY_GIF, LIGHT_GIF] = [4 * 1024 * 1024, 1024 * 1024];

// Whether a GIF's first frame covers all of it, as nearly every one does. Where it doesn't, the apps leave the rest
// see-through and sharp makes it black.
function firstFrameFills(gif) {
  let at = 13 + (gif[10] & 0x80 ? 3 << ((gif[10] & 7) + 1) : 0);
  while (gif[at] === 0x21) { // an extension: its blocks, up to an empty one
    for (at += 2; gif[at]; at += gif[at] + 1);
    at++;
  }
  if (gif[at] !== 0x2c || at + 9 > gif.length) return false;
  return !gif.readUInt32LE(at + 1) && gif.readUInt16LE(at + 5) >= gif.readUInt16LE(6) && gif.readUInt16LE(at + 7) >= gif.readUInt16LE(8);
}

// A PNG that says more about itself than a copy would: it moves, or its colours are its own (without the usual sRGB mark
// or a profile, which copies keep).
function oddPng(bytes) {
  const has = new Set();
  for (let at = 8; at + 8 <= bytes.length; at += bytes.readUInt32BE(at) + 12) {
    const chunk = bytes.toString('latin1', at + 4, at + 8);
    if (chunk === 'IDAT') break;
    has.add(chunk);
  }
  return has.has('acTL') || has.has('cICP') || (has.has('gAMA') || has.has('cHRM')) && !has.has('sRGB') && !has.has('iCCP');
}

// A still picture at most `w` wide (and TALLEST high): { type, image }, or null when it's better sent itself. A photo stays a
// JPEG, with its colours at full size; anything else (screenshots, see-through pictures) loses nothing, or its small text
// would look worse.
async function sized(sharp, bytes, w) {
  const options = { limitInputPixels: MAX_PIXELS, ignoreIcc: true }; // its colours as they are, with its own profile
  const about = await sharp(bytes, options).metadata();
  const jpeg = about.format === 'jpeg';
  if (!jpeg && about.format !== 'png' && about.format !== 'webp') return null;
  if ((about.pages ?? 1) > 1 || about.depth !== 'uchar' || about.space === 'cmyk') return null;
  if (!jpeg && (about.orientation ?? 1) !== 1 || about.format === 'png' && oddPng(bytes)) return null;
  const { width, height } = about.autoOrient;
  if (width <= w && height <= TALLEST) return null;
  // Never less high than its shape says: the apps would make a pixel less of it, and draw that a little bigger again.
  const scale = Math.min(w / width, TALLEST / height);
  const up = pixels => Math.ceil(pixels * scale - 1e-6);
  const size = { width: Math.min(w, up(width)), height: Math.min(TALLEST, up(height)), fit: 'fill' };
  const photo = jpeg || bytes.toString('latin1', 12, 16) === 'VP8 '; // (a WebP that isn't lossless, or see-through)
  const small = (jpeg ? sharp(bytes, options).rotate() : sharp(bytes, options))
    .resize(size).keepIccProfile().timeout({ seconds: SECONDS });
  const image = await (photo ? small.jpeg({ quality: 90, chromaSubsampling: '4:4:4' }) : small.webp({ lossless: true, quality: 1, effort: 0 }))
    .toBuffer();
  // It has to be worth keeping twice.
  return image.length <= bytes.length * .75 ? { type: photo ? 'image/jpeg' : 'image/webp', image } : null;
}

export function createCopies({ db, load = loadSharp, log = console, now = Date.now, keepBytes = KEEP_BYTES }) {
  const q = {
    still: db.prepare('SELECT image FROM avatar_stills WHERE user_id = ? AND updated_at = ?'),
    avatarType: db.prepare('SELECT type FROM avatars WHERE user_id = ? AND updated_at = ?'),
    avatar: db.prepare('SELECT image FROM avatars WHERE user_id = ? AND updated_at = ?'),
    // Only while that picture is still theirs: it may have been changed or taken away while the copy was made.
    putStill: db.prepare(`INSERT INTO avatar_stills (user_id, updated_at, image)
      SELECT user_id, updated_at, ?3 FROM avatars WHERE user_id = ?1 AND updated_at = ?2
      ON CONFLICT(user_id) DO UPDATE SET updated_at = excluded.updated_at, image = excluded.image`),
    size: db.prepare('SELECT type, image, used_at FROM picture_sizes WHERE picture_id = ? AND w = ?'),
    widths: db.prepare('SELECT COUNT(*) AS n FROM picture_sizes WHERE picture_id = ?'),
    about: db.prepare(`SELECT type, length(image) AS size FROM pictures
      WHERE id = ? AND enc IS NULL AND video = 0 AND kind IS NULL AND file IS NULL`),
    picture: db.prepare('SELECT image FROM pictures WHERE id = ? AND enc IS NULL'),
    putSize: db.prepare(`INSERT OR REPLACE INTO picture_sizes (picture_id, w, used_at, size, type, image)
      SELECT id, ?2, ?3, ?4, ?5, ?6 FROM pictures WHERE id = ?1`),
    useSize: db.prepare('UPDATE picture_sizes SET used_at = ? WHERE picture_id = ? AND w = ?'),
    sizes: db.prepare('SELECT COALESCE(SUM(size), 0) AS bytes FROM picture_sizes'),
    oldest: db.prepare('SELECT rowid AS id, used_at, size FROM picture_sizes ORDER BY used_at, size LIMIT 4'),
    dropSize: db.prepare('DELETE FROM picture_sizes WHERE rowid = ?'),
  };
  const banners = Object.fromEntries([['banners', 'user_id'], ['group_banners', 'group_id']].map(([table, owner]) => [table, {
    about: db.prepare(`SELECT updated_at, type, length(image) AS size FROM ${table} WHERE ${owner} = ?`),
    picture: db.prepare(`SELECT image FROM ${table} WHERE ${owner} = ? AND updated_at = ?`),
    size: db.prepare(`SELECT type, image FROM ${table}_sizes WHERE ${owner} = ? AND w = ? AND updated_at = ?`),
    putSize: db.prepare(`INSERT OR REPLACE INTO ${table}_sizes (${owner}, w, updated_at, type, image)
      SELECT ${owner}, ?3, updated_at, ?4, ?5 FROM ${table} WHERE ${owner} = ?1 AND updated_at = ?2`),
    dropOld: db.prepare(`DELETE FROM ${table}_sizes WHERE rowid IN
      (SELECT rowid FROM ${table}_sizes WHERE ${owner} = ? ORDER BY rowid DESC LIMIT -1 OFFSET ${WIDTHS})`),
  }]));
  const asBuffer = blob => Buffer.from(blob.buffer, blob.byteOffset, blob.byteLength);
  // Nobody goes without a picture because its copy can't be written down (a full disk, or a live update's other server
  // writing just then).
  const write = (statement, ...values) => {
    try { statement.run(...values); } catch (error) { log.error(`A picture's copy could not be kept: ${error.message}`); }
  };

  // One picture at a time, however many are asked for: this machine carries the calls too. The work itself is done in a
  // thread of sharp's, so other requests don't wait for it. Profile pictures go before chats' (`soon`): they're small, and
  // whoever asked has nothing else to show. Favourite GIFs go last: one takes a second or two, and nobody waits for it.
  const soon = [], later = [], last = [];
  let busy = false, onGif = false, typical = 100; // (how long one of a chat takes, in ms)
  async function next() {
    if (busy) return;
    busy = true;
    for (let work; (work = soon.shift() ?? later.shift() ?? last.shift());) await work();
    busy = false;
  }
  const inTurn = (list, work) => new Promise((resolve, reject) => {
    list.push(() => work().then(resolve, reject));
    next();
  });
  // The same copy asked for by several people at once is made once.
  const making = new Map();
  const once = (key, list, work) => {
    let made = making.get(key);
    if (!made) making.set(key, made = inTurn(list, work).finally(() => making.delete(key)));
    return made;
  };

  // The first frame of the profile picture `userId` set at `updatedAt`, as a PNG of the same size with the same pixels, or
  // null when that picture itself is what to send (it isn't a GIF, or its still wouldn't be the same; that's remembered
  // too).
  // Whoever asks waits for it, also when it has to be made first: the original now and the still a moment later would
  // give an app that fetches in pieces some of each. Only behind a favourite GIF, which takes seconds, do the ones who
  // aren't `patient` (they don't fetch in pieces) get the original.
  async function avatarStill(userId, updatedAt, { patient = false } = {}) {
    const kept = q.still.get(userId, updatedAt);
    if (kept) return kept.image && asBuffer(kept.image);
    if (q.avatarType.get(userId, updatedAt)?.type !== 'image/gif') return null;
    const sharp = await load();
    if (!sharp) return null;
    const made = once(`avatar ${userId} ${updatedAt}`, soon, async () => {
      const avatar = q.avatar.get(userId, updatedAt);
      if (!avatar) return null;
      const moving = asBuffer(avatar.image);
      const still = firstFrameFills(moving) && await sharp(moving, { page: 0, pages: 1, limitInputPixels: MAX_PIXELS })
        .timeout({ seconds: SECONDS }).png().toBuffer()
        .catch(error => { log.error(`A profile picture has no still: ${error.message}`); return null; });
      const smaller = still && still.length < moving.length ? still : null;
      write(q.putStill, userId, updatedAt, smaller);
      return smaller;
    });
    if (!onGif || patient) return made;
    made.catch(() => {}); // (nobody waits for it)
    return null;
  }

  let kept = 0, counted = 0; // the bytes of all sizes, counted again every hour (some go with their picture)
  function keepSize(id, w, copy) {
    write(q.putSize, id, w, now(), copy?.image.length ?? 0, copy?.type ?? null, copy?.image ?? null);
    if (now() - counted > 3600e3) [kept, counted] = [q.sizes.get().bytes, now()];
    else kept += copy?.image.length ?? 0;
    // A few at a time: as many come as go.
    for (const old of q.oldest.all()) {
      if (old.used_at > now() - UNUSED && kept <= keepBytes) break;
      write(q.dropSize, old.id);
      kept -= old.size;
    }
  }

  // What `make` gives (a copy, or null for none) of a picture of `size` bytes, in its turn.
  // `patient`: it's asked for in pieces, which must all be of the same one, so whoever asks waits for it. Otherwise only
  // about as long as the picture itself takes to download on a good connection; the next one to ask then gets the copy.
  async function inTime(key, size, patient, make) {
    if (!patient && !making.has(key) && later.length >= WAITING) return null;
    const ahead = later.length + 1;
    const made = once(key, later, async () => {
      const since = performance.now();
      const copy = await make();
      typical += (performance.now() - since - typical) / 8;
      return copy;
    });
    made.catch(() => {}); // (nobody may be waiting for it any more)
    if (patient) return made;
    const wait = Math.min(Math.max(size / 6250, 150), 1000); // ms at 50 Mbit/s
    if (onGif || ahead * typical > wait) return null;
    let timer;
    const enough = new Promise(resolve => { timer = setTimeout(resolve, wait, null); });
    return Promise.race([made, enough]).finally(() => clearTimeout(timer));
  }
  const still = type => ['image/jpeg', 'image/png', 'image/webp'].includes(type); // (or a WebP that moves: see sized)
  const smaller = (sharp, image, w) => sized(sharp, asBuffer(image), w)
    .catch(error => { log.error(`A picture could not be made smaller: ${error.message}`); return null; });

  // The picture `id` of a chat at most `w` (see copyWidth) wide: { type, image }, or null when the picture itself is what to
  // send: it's scrambled, moves, isn't much bigger, or can't be read (that's remembered too), or its copy isn't there in time.
  async function chatPicture(id, w, { patient = false } = {}) {
    const had = q.size.get(id, w);
    if (had) {
      // (Written down once a week: that writes the whole copy again.)
      if (had.used_at < now() - 7 * DAY) write(q.useSize, now(), id, w);
      return had.image && { type: had.type, image: asBuffer(had.image) };
    }
    const about = q.about.get(id);
    if (!about || about.size < LARGE || !still(about.type)) return null;
    if (q.widths.get(id).n >= WIDTHS) return null;
    const sharp = await load();
    if (!sharp) return null;
    return inTime(`picture ${id} ${w}`, about.size, patient, async () => {
      const picture = q.picture.get(id);
      if (!picture || q.widths.get(id).n >= WIDTHS) return null; // (many can be asked for at once)
      const copy = await smaller(sharp, picture.image, w);
      keepSize(id, w, copy);
      return copy;
    });
  }

  // Likewise the banner of `owner` (a person's in `banners`, a server's in `group_banners`), with which one it's a copy of:
  // { at, type, image }. Of the widths the last ones asked for the first time are kept.
  async function banner(table, owner, w, { patient = false } = {}) {
    const q = banners[table], about = q.about.get(owner);
    if (!about || about.size < LARGE_BANNER || !still(about.type)) return null;
    const at = about.updated_at, had = q.size.get(owner, w, at);
    if (had) return had.image && { at, type: had.type, image: asBuffer(had.image) };
    const sharp = await load();
    if (!sharp) return null;
    return inTime(`${table} ${owner} ${at} ${w}`, about.size, patient, async () => {
      const picture = q.picture.get(owner, at);
      if (!picture) return null;
      const copy = await smaller(sharp, picture.image, w);
      write(q.putSize, owner, at, w, copy?.type ?? null, copy?.image ?? null);
      write(q.dropOld, owner);
      return copy && { at, ...copy };
    });
  }

  const gifs = {
    about: db.prepare(`SELECT length(g.image) AS size, t.used_at, t.width, t.height FROM gif_files g
      LEFT JOIN gif_tiles t ON t.gif_id = g.id WHERE g.id = ? AND g.host = ?`),
    picture: db.prepare('SELECT image FROM gif_files WHERE id = ?'),
    tile: db.prepare('SELECT image, used_at FROM gif_tiles WHERE gif_id = ?'),
    put: db.prepare(`INSERT OR REPLACE INTO gif_tiles (gif_id, used_at, width, height, image)
      SELECT id, ?2, ?3, ?4, ?5 FROM gif_files WHERE id = ?1`),
    use: db.prepare('UPDATE gif_tiles SET used_at = ? WHERE gif_id = ?'),
    dropOld: db.prepare('DELETE FROM gif_tiles WHERE used_at < ?'),
  };
  async function smallGif(sharp, bytes) {
    const [width, height] = [bytes.readUInt16LE(6), bytes.readUInt16LE(8)];
    if (width < (bytes.length > HEAVY_GIF ? HARDLY_WIDER : WIDE_GIF) || !firstFrameFills(bytes)) return null;
    const options = { animated: true, limitInputPixels: 2 * MAX_PIXELS }; // (of all its frames)
    if (((await sharp(bytes, options).metadata()).pages ?? 1) < 2) return null;
    const image = await sharp(bytes, options).timeout({ seconds: 2 * SECONDS }).resize({ width: TILE })
      .webp({ quality: 90, smartSubsample: true, effort: 2 }).toBuffer();
    return image.length < bytes.length / 2 ? { width, height, image } : null;
  }
  async function makeTile(id) {
    const sharp = await load();
    return sharp && once(`gif ${id}`, last, async () => {
      onGif = true;
      try {
        const gif = gifs.picture.get(id);
        if (!gif) return null;
        const tile = await smallGif(sharp, asBuffer(gif.image))
          .catch(error => { log.error(`A favourite GIF could not be made smaller: ${error.message}`); return null; });
        write(gifs.dropOld, now() - UNUSED);
        write(gifs.put, id, now(), tile?.width ?? null, tile?.height ?? null, tile?.image ?? null);
        return tile;
      } finally {
        onGif = false;
      }
    });
  }

  const wanted = new Set(); // those being made for a list of favourites, or waiting for that
  // Whether there's a small copy, TILE wide, of the favourite GIF `id` of this server's own (/gif/<id>.gif at `host`): the
  // GIF's own size, or null. One that may need it gets it for the next time, a few at a time.
  function gifTile(id, host) {
    const about = gifs.about.get(id, host);
    if (!about) return null;
    if (about.used_at != null) return about.width && { width: about.width, height: about.height };
    if (about.size > LIGHT_GIF && !wanted.has(id) && wanted.size < 4) {
      wanted.add(id);
      makeTile(id).catch(error => log.error(error)).finally(() => wanted.delete(id));
    }
    return null;
  }
  // That copy: { type, bytes }, or null for the GIF itself. Made again if it went because nobody asked for it.
  async function gifTilePicture(id) {
    const had = gifs.tile.get(id);
    if (had && had.used_at < now() - 7 * DAY) write(gifs.use, now(), id);
    const image = (had ?? await makeTile(id))?.image;
    return image ? { type: 'image/webp', bytes: asBuffer(image) } : null;
  }

  return { avatarStill, chatPicture, banner, gifTile, gifTilePicture };
}
