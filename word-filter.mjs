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

// The list as plain lower-case phrases, made once per list (the list only changes when someone saves the settings).
// Each is then looked for as it is written, with a check of the letters on either side: one pattern for the whole list
// (a|b|c…) took a second or two on a long message when the list was 200 phrases that each nearly matched, with the
// whole server waiting.
const cache = new Map();
function entriesFor(words) {
  const key = words.join('\n');
  let entries = cache.get(key);
  if (entries === undefined) {
    // Written the same way as the message they're looked for in (hasBlockedWord): one saved with an accent apart matches too.
    entries = words.map(word => word.normalize('NFKC')).map(word => ({
      start: word.startsWith('*'), end: word.endsWith('*'),
      core: word.replace(/^\*+|\*+$/g, '').trim().split(' ').filter(Boolean).join(' ').toLowerCase(),
    })).filter(entry => entry.core);
    if (cache.size > 500) cache.clear();
    cache.set(key, entries);
  }
  return entries;
}
// Letters, digits and _ of any language count as part of a word.
const wordChar = /[\p{L}\p{N}\p{M}_]/u;
const charBefore = (text, at) => {
  if (at <= 0) return '';
  const low = text.charCodeAt(at - 1);
  return low >= 0xdc00 && low <= 0xdfff && at >= 2 ? text.slice(at - 2, at) : text[at - 1];
};
const charAt = (text, at) => (at >= text.length ? '' : String.fromCodePoint(text.codePointAt(at)));
// A message whose letters grow this much when written out plainly (some single characters stand for a whole phrase)
// isn't read for words: it's refused where a server has a filter.
const MAX_CHECKED = 8000;

/// Whether [text] has any of [words] in it.
export function hasBlockedWord(text, words) {
  if (!words?.length || !text) return false;
  const plain = String(text).normalize('NFKC');
  if (plain.length > MAX_CHECKED) return true;
  // Any run of spaces or line breaks counts as one space, as in the entries.
  const lower = plain.toLowerCase().replace(/\s+/g, ' ');
  for (const { core, start, end } of entriesFor(words)) {
    for (let at = lower.indexOf(core); at !== -1; at = lower.indexOf(core, at + 1)) {
      if ((start || !wordChar.test(charBefore(lower, at))) && (end || !wordChar.test(charAt(lower, at + core.length)))) return true;
    }
  }
  return false;
}

// ---------- What happens to someone who uses a blocked word (Server settings → Word filter) ----------
// Off by default: the message is only refused. With `mute` on: the first `warnings` offences are only warned about,
// then each one mutes them, for `muteMinutes` the first time and then the same, `stepMinutes` longer each time
// (growth 'add') or twice as long (growth 'double'). With `kickAfter` (0: never), once they've been muted that many
// times the next offence kicks them (or bans them, `removal` 'ban'). Offences are forgotten `resetDays` after the last
// one (0: never).
export const MAX_FILTER_MUTE_MINUTES = 28 * 24 * 60;
export const DEFAULT_PUNISHMENT = Object.freeze({
  mute: false, warnings: 1, muteMinutes: 10, growth: 'add', stepMinutes: 10, kickAfter: 0, removal: 'kick', resetDays: 7,
});

/// The settings as saved (JSON, or '' for none), with anything missing or out of range back to its default.
export function punishmentOf(json) {
  let saved = {};
  try {
    saved = json ? JSON.parse(json) : {};
  } catch {}
  return tidyPunishment(saved, DEFAULT_PUNISHMENT);
}

/// [value] from the app merged over [current]; throws through [fail] (when given) for a value out of range.
export function tidyPunishment(value, current, fail = null) {
  if (value == null || typeof value !== 'object' || Array.isArray(value)) {
    if (fail) fail(400, 'Bad request.');
    return { ...current };
  }
  const out = { ...current };
  const whole = (key, min, max, words) => {
    if (!(key in value)) return;
    const n = Number(value[key]);
    if (Number.isInteger(n) && n >= min && n <= max) out[key] = n;
    else if (fail) fail(400, words);
  };
  if ('mute' in value) out.mute = value.mute === true;
  whole('warnings', 0, 10, 'Give up to 10 warnings.');
  whole('muteMinutes', 1, MAX_FILTER_MUTE_MINUTES, 'A mute can be from 1 minute to 28 days.');
  whole('stepMinutes', 1, MAX_FILTER_MUTE_MINUTES, 'Each later mute can be from 1 minute to 28 days longer.');
  whole('kickAfter', 0, 20, 'Remove someone after up to 20 mutes.');
  whole('resetDays', 0, 365, 'Offences can be forgotten after up to 365 days.');
  if ('growth' in value) {
    if (['same', 'add', 'double'].includes(value.growth)) out.growth = value.growth;
    else if (fail) fail(400, 'Bad request.');
  }
  if ('removal' in value) {
    if (['kick', 'ban'].includes(value.removal)) out.removal = value.removal;
    else if (fail) fail(400, 'Bad request.');
  }
  return out;
}

/// How long the [nth] mute (1 for the first) lasts, in minutes.
export function muteMinutesFor(p, nth) {
  const extra = nth - 1;
  const minutes = p.growth === 'double' ? p.muteMinutes * 2 ** Math.min(extra, 20)
    : p.growth === 'add' ? p.muteMinutes + p.stepMinutes * extra : p.muteMinutes;
  return Math.min(minutes, MAX_FILTER_MUTE_MINUTES);
}

// ---------- The profanity filter (Server settings → Word filter → Profanity filter) ----------
// A built-in list of common English and Turkish swearing and slurs, so a server can block them with one switch instead of typing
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
  // Turkish. Each plain letter also matches its Turkish one (an s matches ş, a c ç, a g ğ, an o ö, a u ü, an i İ), as
  // people type both ways; an ı in the list matches i too (amcık: amcik), but a plain i doesn't match ı, so "sık" and
  // "sıkıştı" get through. A word that would be an ordinary English word without its Turkish letters keeps them, and
  // only matches with them (göt, not "got"; piç, not "pic"; oç). Left out: words that are also everyday ones (am, meme,
  // kaşar, mk).
  'amk', 'amq', 'amına koy*', 'amınakoy*', 'amına kod*', 'amınakod*', 'amcık*',
  'sik', 'sikt*', 'siker*', 'sikey*', 'sikim*', 'sikik*', 'sikis*', 'siksin', 'sikko',
  'orospu*', 'orosbu*', 'oç', 'piç', 'piçler*', 'piçlik*',
  'yarak*', 'yarag*', 'yarram*', 'dalyarak*', 'tasak*', 'göt', 'götü', 'götün', 'götveren*', 'gotveren*', 'götlek*',
  'ibne*', 'pezevenk*', 'kahpe*', 'kaltak*', 'yavsak*', 'pust', 'gavat*', 'serefsiz*',
];

// What each letter may also be written as (Turkish letters too: an s also matches ş, and so on).
const STAND_INS = {
  a: 'a4@', e: 'e3', i: 'i1!İ', ı: 'ıi1!İ', l: 'l1', o: 'o0ö', s: 's5$ş', t: 't7', g: 'g9ğ', b: 'b8', c: 'cç', u: 'uü',
};
const letter = ch => {
  const set = STAND_INS[ch];
  // Up to 20 of each (not "+"): hasProfanity squeezes longer repeats of one character first, and without a bound a
  // long run of stand-ins ("s5s5s5…") made the pattern try every way to split it.
  return set ? `[${set.replace(/[\]\\^-]/g, '\\$&')}]{1,20}` : `${escape(ch)}{1,20}`;
};
let profanityPattern;
function profanity() {
  if (profanityPattern) return profanityPattern;
  const gap = '[._\\-]?';
  const parts = PROFANITY.map(word => {
    const end = word.endsWith('*');
    // An inner * (sh*t) stands for one letter someone starred out.
    const core = [...word.replace(/\*+$/, '')].map(ch => (ch === '*' ? '[*]' : letter(ch))).join(gap);
    return `${core}${end ? '' : '(?![\\p{L}\\p{N}_])'}`;
  });
  // Where a word may start is asked once, in front of the whole list, not again for each word in it.
  return (profanityPattern = new RegExp(`(?<![\\p{L}\\p{N}_])(?:${parts.join('|')})`, 'giu'));
}

/// Whether [text] has any swearing or slurs from [PROFANITY] in it.
export function hasProfanity(text) {
  if (!text) return false;
  const pattern = profanity();
  pattern.lastIndex = 0; // it still says where the last text's word ended
  // Only stand-ins and no real letter ("455", "$55") is a number or a price, not a word.
  const plain = String(text).normalize('NFKC');
  if (plain.length > MAX_CHECKED) return true;
  // "fuuuuuuck" reads as "fuuck": the same word to the pattern, without the long run.
  const squeezed = plain.replace(/(.)\1{2,}/gsu, '$1$1');
  // Always with exec on the kept pattern itself: matchAll (and split) make a copy of it each time, which is compiled
  // all over again once the engine has dropped it, a few tenths of a second in which the whole server waits.
  for (let match; (match = pattern.exec(squeezed));) if (/\p{L}/u.test(match[0])) return true;
  return false;
}
