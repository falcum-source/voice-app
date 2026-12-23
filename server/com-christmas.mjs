// The Christmas banners for the COM profile: whoever opens COM gets one a day, until they have all of them. It starts
// the first day a site runs this and goes on for five whole days after it, so someone who comes late on that first day,
// or misses one, can still get them all. What someone collected stays theirs. A day is UTC, like the daily missions'.
import { christmasBanners } from './com-banners.mjs';

const dayLength = 86400_000;
const wholeDays = 5;

export function createChristmas({ db, now }) {
  db.exec(`CREATE TABLE IF NOT EXISTS com_christmas (
      singleton INTEGER PRIMARY KEY CHECK(singleton = 1), first_day INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_collected_banners (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, banner TEXT NOT NULL, day INTEGER NOT NULL,
      PRIMARY KEY (user_id, banner), UNIQUE (user_id, day)
    )`);
  const today = () => Math.floor(now() / dayLength);
  db.prepare('INSERT OR IGNORE INTO com_christmas VALUES (1,?)').run(today());
  const until = (db.prepare('SELECT first_day FROM com_christmas').get().first_day + wholeDays + 1) * dayLength;
  const collected = db.prepare('SELECT banner, day FROM com_collected_banners WHERE user_id=? ORDER BY day');
  const holds = db.prepare('SELECT 1 FROM com_collected_banners WHERE user_id=? AND banner=?');
  const add = db.prepare('INSERT OR IGNORE INTO com_collected_banners VALUES (?,?,?)');

  /** They opened COM: today's banner, if there's one left for them. */
  function open(id) {
    const day = today();
    if (now() >= until) return;
    const rows = collected.all(id);
    if (rows.some(row => row.day === day)) return;
    const next = christmasBanners.find(banner => !rows.some(row => row.banner === banner));
    if (next) add.run(id, next, day);
  }
  /** What they have, and `today`'s; while it lasts also how many there are and until when. Null with nothing to say. */
  function status(id) {
    const rows = collected.all(id), running = now() < until, day = today();
    if (!rows.length && !running) return null;
    const got = rows.find(row => row.day === day)?.banner;
    return { banners: rows.map(row => row.banner), ...(got && { today: got }),
      ...(running && { total: christmasBanners.length, until }) };
  }
  return { open, status, has: (id, banner) => Boolean(holds.get(id, banner)) };
}
