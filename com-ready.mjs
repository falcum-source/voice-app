import { randomInt } from 'node:crypto';

// Critical Ops public API v2 MapIds and GameModeIds. Clients vote by name;
// only this server chooses the IDs sent to the game.
const maps = { Bureau: 619, Canals: 613, Castello: 15391, Grounded: 618, Legacy: 617,
  Plaza: 615, Port: 6677, Raid: 1360, Soar: 8427, Village: 13410, Impasse: 14066, Overhaul: 15028, Warehouse: 6655 };
const modes = {
  5: { id: 15847, name: 'Tournament', pool: ['Bureau','Canals','Castello','Grounded','Legacy','Plaza','Port','Raid','Soar','Village'] },
  2: { id: 18850, name: 'Wingman', pool: ['Bureau','Canals','Castello','Legacy','Plaza','Raid','Village'] },
  1: { id: 15775, name: 'Elimination', pool: ['Impasse','Overhaul','Warehouse'] },
};
export function hostSettings(size, map) {
  const mode = modes[size];
  if (!mode?.pool.includes(map)) throw new Error('Invalid COM map');
  return { map_id: maps[map], game_mode_id: mode.id };
}

function draw(size) {
  const pool = [...modes[size].pool];
  return Array.from({length: 3}, () => pool.splice(randomInt(pool.length), 1)[0]);
}

// A match reserves its original Elo-balanced teams until they accept. No voice
// rooms, chat or auto-host jobs exist until the map is locked. All transitions
// run in the same SQLite transaction as the queue or timeout that triggered them.
export function createReady({ db, now, fail, activate, discard }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_ready (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      deadline INTEGER NOT NULL, options TEXT, chosen TEXT
    );
    CREATE INDEX IF NOT EXISTS com_ready_due ON com_ready(deadline) WHERE chosen IS NULL;
    CREATE TABLE IF NOT EXISTS com_ballots (
      match_id TEXT REFERENCES com_ready(match_id) ON DELETE CASCADE,
      user_id TEXT REFERENCES users(id) ON DELETE CASCADE, choice TEXT,
      PRIMARY KEY(match_id, user_id)
    );
  `);
  const begin = db.prepare('INSERT INTO com_ready(match_id, deadline) VALUES (?,?)');
  const get = db.prepare('SELECT * FROM com_ready WHERE match_id=?');
  const due = db.prepare(`SELECT m.* FROM com_matches m JOIN com_ready r ON r.match_id=m.id
    WHERE chosen IS NULL AND (deadline<=? OR (SELECT COUNT(*) FROM com_players WHERE match_id=m.id)!=2*m.size)`);
  const count = db.prepare('SELECT count(*) n FROM com_players WHERE match_id=?');
  const accept = db.prepare('INSERT OR IGNORE INTO com_ballots(match_id,user_id) VALUES (?,?)');
  const list = db.prepare('SELECT user_id, choice FROM com_ballots WHERE match_id=?');
  const pick = db.prepare('UPDATE com_ballots SET choice=? WHERE match_id=? AND user_id=?');
  const voting = db.prepare('UPDATE com_ready SET deadline=?, options=? WHERE match_id=?');
  const lock = db.prepare('UPDATE com_ready SET chosen=? WHERE match_id=? AND chosen IS NULL');

  function choices(row, ballots) {
    return JSON.parse(row.options).map(name => ({ name, votes: ballots.filter(b => b.choice === name).length }));
  }
  function finish(game, row) {
    // Never open an unattended room (and start a no-show clock) after a long outage.
    const left = count.get(game.id).n !== game.size * 2;
    if (!row.options || now() - row.deadline >= 300_000 || left) {
      discard(game.id, left ? 'left' : 'expired');
      return false;
    }
    const options = choices(row, list.all(game.id));
    const max = Math.max(...options.map(m => m.votes));
    const tied = options.filter(m => m.votes === max);
    const chosen = tied[randomInt(tied.length)].name;
    if (!lock.run(chosen, game.id).changes) return false;
    return activate(game);
  }
  function act(game, id, action, vote) {
    const row = get.get(game.id);
    if (!row || row.chosen || row.deadline <= now()) fail(409, 'This match has ended.');
    if (!row.options && action === 'declineMatch') {
      discard(game.id, 'declined', id);
      return false;
    }
    if (!row.options && action === 'acceptMatch') {
      accept.run(game.id, id);
      if (list.all(game.id).length === 2 * game.size) {
        voting.run(now() + 15_000, JSON.stringify(draw(game.size)), game.id);
      }
      return false;
    }
    if (row.options && action === 'pickMap' && JSON.parse(row.options).includes(vote)) {
      pick.run(vote, game.id, id);
      if (list.all(game.id).every(b => b.choice != null)) return finish(game, row);
      return false;
    }
    fail(409, 'This match has ended.');
  }
  function status(game, id) {
    const row = get.get(game.id);
    // Matches that were already playing when the server updated have no ballot.
    if (!row) return {};
    const mode = modes[game.size].name;
    if (row.chosen) return { map: row.chosen, mode };
    const ballots = list.all(game.id);
    const me = ballots.find(b => b.user_id === id);
    return { offer: { id: game.id, size: game.size, mode, accepted: ballots.length, ready: Boolean(me),
      seconds: Math.max(0, Math.ceil((row.deadline-now())/1000)), picked: me?.choice ?? null,
      maps: row.options ? choices(row, ballots) : [] } };
  }
  return {
    begin: id => begin.run(id, now() + 20_000),
    pending: id => get.get(id)?.chosen === null,
    cancelPending() {
      const pending = db.prepare('SELECT match_id FROM com_ready WHERE chosen IS NULL').all();
      for (const row of pending) discard(row.match_id, 'paused');
    },
    overdue: () => due.all(now()),
    expire: game => finish(game, get.get(game.id)),
    act, status, ballots: id => list.all(id),
  };
}
