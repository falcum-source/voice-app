// Copies of pictures at what the apps show of them: the first frame of a moving profile picture. Made here once, when
// it's first asked for, with sharp (an optional package: without it everyone gets the original, as before), and kept in
// the database beside the picture. Whether someone may see a picture is for the route that sends it to check, before
// asking here for its copy: a copy has no address of its own.
let sharpModule;
const loadSharp = () => sharpModule ??= import('sharp').then(m => m.default, () => null);

const MAX_PIXELS = 40_000_000; // of one frame: far above any picture the apps make
const SECONDS = 10; // for one copy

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

export function createCopies({ db, load = loadSharp, log = console }) {
  const q = {
    still: db.prepare('SELECT image FROM avatar_stills WHERE user_id = ? AND updated_at = ?'),
    avatarType: db.prepare('SELECT type FROM avatars WHERE user_id = ? AND updated_at = ?'),
    avatar: db.prepare('SELECT image FROM avatars WHERE user_id = ? AND updated_at = ?'),
    // Only while that picture is still theirs: it may have been changed or taken away while the copy was made.
    putStill: db.prepare(`INSERT INTO avatar_stills (user_id, updated_at, image)
      SELECT user_id, updated_at, ?3 FROM avatars WHERE user_id = ?1 AND updated_at = ?2
      ON CONFLICT(user_id) DO UPDATE SET updated_at = excluded.updated_at, image = excluded.image`),
  };
  const asBuffer = blob => Buffer.from(blob.buffer, blob.byteOffset, blob.byteLength);
  // Nobody goes without a picture because its copy can't be written down (a full disk, or a live update's other server
  // writing just then).
  const write = (statement, ...values) => {
    try { statement.run(...values); } catch (error) { log.error(`A picture's copy could not be kept: ${error.message}`); }
  };

  // One picture at a time, however many are asked for: this machine carries the calls too. The work itself is done in a
  // thread of sharp's, so other requests don't wait for it.
  let last = Promise.resolve();
  const inTurn = work => (last = last.then(work, work));
  // The same copy asked for by several people at once is made once.
  const making = new Map();
  const once = (key, work) => {
    let made = making.get(key);
    if (!made) making.set(key, made = inTurn(work).finally(() => making.delete(key)));
    return made;
  };

  // The first frame of the profile picture `userId` set at `updatedAt`, as a PNG of the same size with the same pixels, or
  // null when that picture itself is what to send (it isn't a GIF, or its still wouldn't be the same; that's remembered
  // too).
  // Whoever asks waits for it, also when it has to be made first: the original now and the still a moment later would
  // give an app that fetches in pieces some of each.
  async function avatarStill(userId, updatedAt) {
    const kept = q.still.get(userId, updatedAt);
    if (kept) return kept.image && asBuffer(kept.image);
    if (q.avatarType.get(userId, updatedAt)?.type !== 'image/gif') return null;
    const sharp = await load();
    if (!sharp) return null;
    return once(`avatar ${userId} ${updatedAt}`, async () => {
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
  }

  return { avatarStill };
}
