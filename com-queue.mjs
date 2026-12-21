// A search is one ticket, either a party or a solo player. Its rating is
// the average of its members' Elo in the requested mode.
import { randomInt } from 'node:crypto';

export const searchLimit = 5 * 60_000;
export const spread = age => age >= 180_000 ? Infinity : 100 + 100 * Math.floor(Math.max(0, age) / 30_000);

// Require the oldest ticket in this attempt. Try its closest opponents first,
// skipping parties that can't fit. Keep only the first way to fill each pair
// of capacities (at most 36 states), independent of how many tickets are waiting.
function fill(anchor, others, size) {
  const capacity = size + 1;
  const ways = new Map([[anchor.players.length * capacity, [anchor]]]);
  for (const ticket of others) {
    for (const [key, list] of [...ways]) {
      const n = ticket.players.length;
      const left = Math.floor(key / capacity), right = key % capacity;
      for (const next of [left + n <= size ? key + n * capacity : null, right + n <= size ? key + n : null]) {
        if (next == null || ways.has(next)) continue;
        const chosen = [...list, ticket];
        if (next === capacity * capacity - 1) return chosen;
        ways.set(next, chosen);
      }
    }
  }
  return null;
}

// Once the lobby is selected, minimize the Elo gap between the two teams.
// Enumerate at most 2^10 partitions. Parties never split, including at timeout.
function balance(tickets, size) {
  let teams, gap = Infinity;
  function pick(i, left, right, score) {
    if (i === tickets.length) {
      if (Math.abs(score) < gap) {
        teams = [left, right];
        gap = Math.abs(score);
      }
      return;
    }
    const { players, sum } = tickets[i];
    if (left.length + players.length <= size) pick(i + 1, [...left, ...players], right, score + sum);
    if (right.length + players.length <= size) pick(i + 1, left, [...right, ...players], score - sum);
  }
  pick(0, [], [], 0);
  if (randomInt(2)) teams.reverse();
  return teams;
}

export function matchTeams(rows, size, now) {
  if (rows.length < size * 2) return null;
  const byLeader = new Map();
  for (const p of rows) {
    if (!byLeader.has(p.leader)) byLeader.set(p.leader, { started: p.started, sum: 0, players: [] });
    const party = byLeader.get(p.leader);
    party.players.push(p);
    party.sum += p.rating;
    party.average = party.sum / party.players.length;
  }
  const tickets = [...byLeader.values()];
  // A hard-to-place party mustn't block compatible players further down the queue.
  for (const anchor of tickets) {
    const limit = spread(now - anchor.started);
    const distance = other => Math.abs(anchor.average - other.average);
    const others = tickets.filter(t => t !== anchor && distance(t) <= limit).sort((a, b) => distance(a) - distance(b));
    const selected = fill(anchor, others, size);
    if (selected) return balance(selected, size);
  }
  return null;
}
