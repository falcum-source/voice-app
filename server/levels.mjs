import { core } from './core.mjs';

// Levels in a server (turned on in its settings): each message earns XP_PER_MESSAGE, once a minute at most, so
// writing a lot quickly doesn't count for more. Going from level L to L + 1 takes 5L² + 50L + 100 XP: 100 for level 1,
// 155 more for level 2, and a little more each time after that.
export const XP_PER_MESSAGE = 20;
export const MAX_LEVEL = 500;

/// The XP it takes to go from [level] to the next one.
export const xpToNext = core.xp_to_next;
export const xpForLevel = core.xp_for_level;

export function levelOf(xp) {
  const total = Math.max(0, xp);
  const level = core.level_of(total, MAX_LEVEL);
  return { level, into: total - xpForLevel(level), next: xpToNext(level) };
}
