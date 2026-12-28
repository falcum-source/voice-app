// A boost COM's staff turn on for everyone, for as long as they choose: extra Elo for every win, more XP for every
// mission claimed, or both. One at a time: a new one takes the place of the one that's on.
export const boostChoices = { elo: [0, 5, 10, 15], xp: [1, 2, 3], minutes: 30 * 1440 };

export function createComBoost({ db, now, fail }) {
  db.exec(`CREATE TABLE IF NOT EXISTS com_boost (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1), elo INTEGER NOT NULL, xp INTEGER NOT NULL, until INTEGER NOT NULL
  )`);
  const current = db.prepare('SELECT elo,xp,until FROM com_boost WHERE until>?');
  const set = db.prepare('INSERT OR REPLACE INTO com_boost VALUES (1,?,?,?)');
  const clear = db.prepare('DELETE FROM com_boost');
  /** The boost that's on, or null. */
  const running = () => current.get(now()) ?? null;
  function start({ elo, xp, minutes }) {
    if (!boostChoices.elo.includes(elo) || !boostChoices.xp.includes(xp) || (!elo && xp === 1)
      || !Number.isInteger(minutes) || minutes < 1 || minutes > boostChoices.minutes) fail(400, 'Choose a valid COM action.');
    set.run(elo, xp, now() + minutes * 60_000);
  }
  /** Whether there was one to stop. */
  function stop() {
    const on = Boolean(running());
    clear.run();
    return on;
  }
  return { running, start, stop };
}
