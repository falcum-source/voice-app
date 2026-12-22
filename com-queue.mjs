// A search is one ticket, either a party or a solo player. A party searches by the
// highest Elo among its members in the requested mode, so a strong player can't get
// easier games by bringing a weaker friend (the owner, Dec 22, 2026). The teams are
// still balanced by everyone's own Elo.
import { randomInt } from 'node:crypto';
import { core } from './core.mjs';

export const searchLimit = 30 * 60_000;
const widenEvery = 60_000;
const openRange = 15 * 60_000;
export const spread = age => age >= openRange ? Infinity : 100 + 50 * Math.floor(Math.max(0, age) / widenEvery);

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

export function matchTeams(rows, size, now) {
  if (rows.length < size * 2) return null;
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
  // One synchronous trip to Rust. Names and player IDs stay in Node.
  const tickets = [...byLeader.values()];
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
