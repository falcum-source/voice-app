// Translating a chat message (the "Translate" action in the apps). Free: Google Translate's public endpoint (the one
// its own web widget uses, no key), with MyMemory's free API when Google refuses. Neither is an official paid API, so
// either can slow down or stop: answers are kept for a day and shared by everyone, and each user has a limit.
// The apps only offer it in server channels and in DMs that aren't end-to-end encrypted: the text comes to this
// server and goes on to Google, which an encrypted chat promises it never does.
const MAX_TEXT = 2000;
const CACHE_MS = 24 * 60 * 60e3;
const CACHE_SIZE = 2000;

// A language code as the apps send it ("en", "pt-BR", "zh-CN"); anything else is refused.
export const languageCode = value => {
  const code = String(value ?? '').trim();
  return /^[a-z]{2,3}(-[A-Za-z]{2,4})?$/.test(code) ? code : null;
};

export function createTranslate({ fetchImpl = fetch, now = Date.now } = {}) {
  const cache = new Map(); // to|text → { at, answer }

  async function google(text, to) {
    const params = new URLSearchParams({ client: 'gtx', sl: 'auto', tl: to, dt: 't' });
    const res = await fetchImpl(`https://translate.googleapis.com/translate_a/single?${params}`, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded;charset=UTF-8' },
      body: new URLSearchParams({ q: text }).toString(),
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) throw new Error(`Google answered ${res.status}`);
    const body = await res.json();
    const parts = Array.isArray(body?.[0]) ? body[0] : [];
    const translated = parts.map(p => (Array.isArray(p) && typeof p[0] === 'string' ? p[0] : '')).join('');
    if (!translated.trim()) throw new Error('Google gave no translation');
    return { text: translated, from: typeof body[2] === 'string' ? body[2] : null };
  }

  // MyMemory takes at most 500 bytes a request, and says when its free quota is used up (responseStatus 429).
  async function myMemory(text, to) {
    if (Buffer.byteLength(text) > 500) throw new Error('Too long for MyMemory');
    const params = new URLSearchParams({ q: text, langpair: `autodetect|${to}` });
    const res = await fetchImpl(`https://api.mymemory.translated.net/get?${params}`, { signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(`MyMemory answered ${res.status}`);
    const body = await res.json();
    const translated = body?.responseData?.translatedText;
    if (Number(body?.responseStatus) !== 200 || typeof translated !== 'string' || !translated.trim() ||
        /^MYMEMORY WARNING/i.test(translated)) throw new Error('MyMemory gave no translation');
    const detected = body?.responseData?.detectedLanguage;
    return { text: translated, from: typeof detected === 'string' ? detected.split('-')[0].toLowerCase() : null };
  }

  async function translate(text, to) {
    const key = `${to}|${text}`;
    const kept = cache.get(key);
    if (kept && now() - kept.at < CACHE_MS) return kept.answer;
    let answer;
    try {
      answer = await google(text, to);
    } catch {
      answer = await myMemory(text, to);
    }
    answer = { ...answer, to, same: !!answer.from && answer.from.toLowerCase() === to.split('-')[0].toLowerCase() };
    if (cache.size >= CACHE_SIZE) cache.delete(cache.keys().next().value);
    cache.set(key, { at: now(), answer });
    return answer;
  }

  function routes(app, { auth, route, fail, limit }) {
    // { text, to } → { text, from, to, same } (same: it was already in that language).
    app.post('/api/translate', auth, limit, route(async req => {
      const text = String(req.body?.text ?? '').trim();
      const to = languageCode(req.body?.to);
      if (!text) fail(400, 'Nothing to translate.');
      if (!to) fail(400, 'Pick a language to translate to.');
      if (text.length > MAX_TEXT) fail(400, 'That message is too long to translate.');
      try {
        return await translate(text, to);
      } catch {
        fail(502, 'Couldn’t translate that right now. Try again in a moment.');
      }
    }));
  }

  return { translate, routes };
}
