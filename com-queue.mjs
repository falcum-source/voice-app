// A search is one ticket, either a party or a solo player. A party searches by the
// highest Elo among its members in the requested mode, so a strong player can't get
// easier games by bringing a weaker friend (the owner, Dec 22, 2026). The teams are
// still balanced by everyone's own Elo.
import { randomInt } from 'node:crypto';
import { core } from './core.mjs';

export const searchLimit = 30 * 60_000;
const widenEvery = 30_000;
const openRange = 5 * 60_000;
// The longer a search takes, the faster it widens (the owner, Dec 29, 2026): ±50 Elo more after the first 30 seconds,
// then every 30 seconds add 25 more than the last (100, 150, 225, 325, 450, 600, ...), and anyone from five minutes on.
export const spread = age => {
  if (age >= openRange) return Infinity;
  const steps = Math.floor(Math.max(0, age) / widenEvery);
  return 100 + 50 * steps + 25 * steps * (steps - 1) / 2;
};

// Until the next widening, repeating a failed search on an unchanged
// queue cannot form a match. Expiry and roster changes invalidate it too.
export function nextWidening(rows, now) {
  let next = now + searchLimit;
  for (const row of rows) {
    const age = Math.max(0, now - row.started);
    if (age < openRange) next = Math.min(next, row.started + (Math.floor(age / widenEvery) + 1) * widenEvery);
  }
  return next;
}

function ticketsOf(rows) {
  const byLeader = new Map();
  for (const p of rows) {
    let party = byLeader.get(p.leader);
    if (!party) {
      party = { started: p.started, sum: 0, top: 0, players: [] };
      byLeader.set(p.leader, party);
    }
    party.players.push(p);
    party.sum += p.rating;
    party.top = Math.max(party.top, p.rating);
  }
  return byLeader;
}

export function matchTeams(rows, size, now) {
  if (rows.length < size * 2) return null;
  // One synchronous trip to Rust. Names and player IDs stay in Node.
  const tickets = [...ticketsOf(rows).values()];
  const offset = core.com_queue_buffer(tickets.length);
  const input = new Float64Array(core.memory.buffer, offset, tickets.length * 4);
  let i = 0;
  for (const t of tickets) {
    input[i++] = t.players.length;
    input[i++] = t.sum;
    input[i++] = t.top;
    input[i++] = spread(now - t.started);
  }
  const count = core.com_teams(size);
  if (!count) return null;
  // Scratch allocations in the matcher may have grown the Wasm memory.
  const teams = [[], []];
  for (const index of new Float64Array(core.memory.buffer, offset, count)) {
    teams[index < 0 ? 1 : 0].push(...tickets[Math.abs(index) - 1].players);
  }
  if (randomInt(2)) teams.reverse();
  return teams;
}

// The most seats these whole parties fill in two teams of `size`: always the ones
// in `sure`, and whichever fit of `counts` (how many parties there are of each size).
function seats(size, sure, counts) {
  const stride = size + 1;
  let ways = new Set([0]);
  const add = (n, must) => {
    const next = new Set(must ? [] : ways);
    for (const way of ways) {
      const a = Math.floor(way / stride), b = way % stride;
      if (a + n <= size) next.add(way + n * stride);
      if (b + n <= size) next.add(way + n);
    }
    ways = next;
  };
  for (const n of sure) add(n, true);
  counts.forEach((count, n) => {
    for (let i = Math.min(count, 2 * Math.floor(size / n)); i > 0; i--) add(n, false);
  });
  return Math.max(0, ...[...ways].map(way => Math.floor(way / stride) + way % stride));
}

// How many players of the fullest match each party could be in now has, by leader. A match
// is everyone within one ticket's range (`select` in core/com.rs), so the players too far
// off in Elo, or in parties that don't fit, aren't counted: a full match here is one
// matchTeams makes. The whole queue's size would promise a match that isn't coming.
export function matchFill(rows, size, now) {
  const parties = [...ticketsOf(rows)].map(([leader, t]) => ({ leader, n: t.players.length, top: t.top, range: spread(now - t.started) }))
    .sort((a, b) => a.top - b.top);
  const best = Object.fromEntries(parties.map(p => [p.leader, p.n]));
  for (const [at, anchor] of parties.entries()) {
    let from = at, to = at + 1;
    while (from > 0 && anchor.top - parties[from - 1].top <= anchor.range) from--;
    while (to < parties.length && parties[to].top - anchor.top <= anchor.range) to++;
    const near = parties.slice(from, to);
    const counts = Array(size + 1).fill(0);
    for (const p of near) counts[p.n]++;
    counts[anchor.n]--;
    const alone = seats(size, [anchor.n], counts);
    const withParty = new Map();
    for (const p of near) {
      if (p !== anchor && !withParty.has(p.n)) {
        const others = counts.with(p.n, counts[p.n] - 1);
        withParty.set(p.n, seats(size, [anchor.n, p.n], others));
      }
      best[p.leader] = Math.max(best[p.leader], p === anchor ? alone : withParty.get(p.n));
    }
  }
  return best;
}
