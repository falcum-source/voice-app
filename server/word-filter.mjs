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

// ---------- The profanity filter (Server settings → Word filter → Profanity filter) ----------
// A built-in list of common English swearing and slurs, so a server can block them with one switch instead of typing
// them all. Same rules as the server's own list: whole words, and a * at the end also stops longer words ("fuck*"
// stops "fucking"). On top of that, each letter matches the usual stand-ins (sh1t, @ss, $hit), repeats (fuuuck) and a
// dot, dash or underscore between letters (f.u.c.k), so the easy ways round it don't work. Kept to words that are
// almost never innocent, so ordinary messages ("assist", "Scunthorpe", "class", "kung fu") get through, and so do numbers ("455").
export const PROFANITY = [
  'fuck*', 'fck', 'fcking', 'fuk', 'fuking', 'fuq', 'motherfuck*', 'mfer', 'stfu', 'gtfo', 'wtf',
  'shit*', 'bullshit*', 'horseshit', 'shite', 'sh*t',
  'cunt*', 'twat*', 'bitch*', 'biatch', 'bastard*', 'whore*', 'slut*', 'skank*',
  'ass', 'asses', 'arse', 'arses', 'asshole*', 'arsehole*', 'dumbass*', 'jackass*', 'smartass*', 'badass',
  'dick', 'dicks', 'dickhead*', 'cock', 'cocks', 'cocksucker*', 'prick', 'pricks', 'pussy', 'pussies',
  'wank*', 'jerkoff', 'tits', 'titty', 'titties', 'boobs', 'dildo*', 'porn*',
  'piss', 'pissed', 'pissing', 'bollocks', 'bugger', 'damn', 'damned', 'goddamn*', 'dammit', 'douche*',
  'retard', 'retards', 'retarded', 'nigger*', 'nigga*', 'faggot*', 'fag', 'fags', 'dyke', 'dykes', 'tranny',
  'trannies', 'spic', 'spics', 'kike*', 'wetback*', 'coon', 'coons', 'gook*', 'raghead*', 'towelhead*', 'beaner*',
  'paki', 'pakis',
];

// What each letter may also be written as.
const STAND_INS = { a: 'a4@', e: 'e3', i: 'i1!', l: 'l1', o: 'o0', s: 's5$', t: 't7', g: 'g9', b: 'b8' };
const letter = ch => {
  const set = STAND_INS[ch];
  return set ? `[${set.replace(/[\]\\^-]/g, '\\$&')}]+` : `${escape(ch)}+`;
};
let profanityPattern;
function profanity() {
  if (profanityPattern) return profanityPattern;
  const gap = '[._\\-]?';
  const parts = PROFANITY.map(word => {
    const end = word.endsWith('*');
    // An inner * (sh*t) stands for one letter someone starred out.
    const core = [...word.replace(/\*+$/, '')].map(ch => (ch === '*' ? '[*]' : letter(ch))).join(gap);
    return `(?<![\\p{L}\\p{N}_])${core}${end ? '' : '(?![\\p{L}\\p{N}_])'}`;
  });
  return (profanityPattern = new RegExp(parts.join('|'), 'giu'));
}

/// Whether [text] has any swearing or slurs from [PROFANITY] in it.
export function hasProfanity(text) {
  if (!text) return false;
  const pattern = profanity();
  pattern.lastIndex = 0;
  // Only stand-ins and no real letter ("455", "$55") is a number or a price, not a word.
  for (const [match] of String(text).normalize('NFKC').matchAll(pattern)) if (/\p{L}/u.test(match)) return true;
  return false;
}
