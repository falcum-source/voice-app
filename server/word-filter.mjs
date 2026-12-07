// A server's word filter (Server settings → Word filter): words and phrases its messages may not contain.
// Each entry matches whole words, whatever the case: "cat" stops "Cat!" but not "category". A * at either end lets it
// match inside longer words too ("cat*" also stops "category", "*cat" stops "bobcat"). A phrase may have spaces; any
// run of spaces or line breaks in a message matches them, so doubling a space doesn't get around it.

export const MAX_BLOCKED_WORDS = 200;
export const MAX_BLOCKED_WORD_LENGTH = 60;
export const BLOCKED_TEXT = 'That message has a word this server doesn’t allow.';

const escape = value => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/// Tidies a list of blocked words from the app (an array of strings, or one string with an entry on each line): trimmed,
/// inner spaces squashed, no blanks or repeats (ignoring case). Throws through [fail] when there are too many or one is
/// too long.
export function tidyBlockedWords(value, fail) {
  const list = Array.isArray(value) ? value : String(value ?? '').split('\n');
  const seen = new Set();
  const words = [];
  for (const entry of list) {
    const word = String(entry ?? '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
    // Only stars, or nothing: it would stop every message (or none), so it's left out.
    if (!word.replace(/\*/g, '').trim()) continue;
    if (word.length > MAX_BLOCKED_WORD_LENGTH) fail(400, `Each blocked word or phrase can be up to ${MAX_BLOCKED_WORD_LENGTH} characters.`);
    const key = word.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    words.push(word);
  }
  if (words.length > MAX_BLOCKED_WORDS) fail(400, `A server can block up to ${MAX_BLOCKED_WORDS} words and phrases.`);
  return words;
}

// One pattern for the whole list, made once per list (the list only changes when someone saves the settings).
const cache = new Map();
function patternFor(words) {
  const key = words.join('\n');
  let pattern = cache.get(key);
  if (pattern === undefined) {
    const parts = words.map(word => {
      const start = word.startsWith('*'), end = word.endsWith('*');
      const core = word.replace(/^\*+|\*+$/g, '').trim().split(' ').map(escape).join('\\s+');
      // Letters, digits and _ of any language count as part of a word.
      return `${start ? '' : '(?<![\\p{L}\\p{N}_])'}${core}${end ? '' : '(?![\\p{L}\\p{N}_])'}`;
    });
    pattern = parts.length ? new RegExp(parts.join('|'), 'iu') : null;
    if (cache.size > 500) cache.clear();
    cache.set(key, pattern);
  }
  return pattern;
}

/// Whether [text] has any of [words] in it.
export function hasBlockedWord(text, words) {
  if (!words?.length || !text) return false;
  return patternFor(words)?.test(String(text).normalize('NFKC')) ?? false;
}
