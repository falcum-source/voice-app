// Levels in a server (turned on in its settings): each message earns XP_PER_MESSAGE, once a minute at most, so
// writing a lot quickly doesn't count for more. Going from level L to L + 1 takes 5L² + 50L + 100 XP: 100 for level 1,
// 155 more for level 2, and a little more each time after that.
export const XP_PER_MESSAGE = 20;
export const MAX_LEVEL = 500;

/// The XP it takes to go from [level] to the next one.
export const xpToNext = level => 5 * level * level + 50 * level + 100;

/// The total XP someone has when they reach [level].
export function xpForLevel(level) {
  let total = 0;
  for (let l = 0; l < level; l++) total += xpToNext(l);
  return total;
}

/// Someone's level with [xp], with how far they are into it ({ level, into, next }: `into` of `next` XP to go up).
export function levelOf(xp) {
  let level = 0;
  let left = Math.max(0, xp);
  while (level < MAX_LEVEL && left >= xpToNext(level)) left -= xpToNext(level++);
  return { level, into: left, next: xpToNext(level) };
}
