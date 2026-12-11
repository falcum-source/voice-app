// Whether a Twitch or YouTube channel is live (live-channels.mjs): read from the sites' public pages, with pages
// shaped like the real ones, and asked from Twitch's own API when its keys are set.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createLiveChannels, twitchChannel, youtubeChannel } from '../live-channels.mjs';

const page = (body, status = 200) => new Response(body, { status, headers: { 'content-type': 'text/html' } });
const withPages = pages => createLiveChannels({ fetchImpl: async url => {
  const answer = pages[String(url)];
  if (answer === undefined) throw new Error('unreachable: ' + url);
  return typeof answer === 'function' ? answer() : answer;
} });

test('channels as people type them', () => {
  assert.equal(twitchChannel('https://www.twitch.tv/KaiCenat?tt_medium=x'), 'kaicenat');
  assert.equal(twitchChannel(' @Some_Name '), 'some_name');
  assert.equal(twitchChannel(''), null);
  assert.equal(twitchChannel('no spaces allowed'), undefined);
  assert.equal(twitchChannel('https://evil.example/kaicenat'), undefined);
  assert.equal(youtubeChannel('@NASA'), '@NASA');
  assert.equal(youtubeChannel('nasa'), '@nasa');
  assert.equal(youtubeChannel('https://www.youtube.com/@SkyNews/streams'), '@SkyNews');
  assert.equal(youtubeChannel('youtube.com/channel/UCoMdktPbSTixAyNGwb-UYkQ/live'), 'channel/UCoMdktPbSTixAyNGwb-UYkQ');
  assert.equal(youtubeChannel('https://youtube.com/c/OldName'), 'c/OldName');
  assert.equal(youtubeChannel(null), null);
  assert.equal(youtubeChannel('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), undefined);
  assert.equal(youtubeChannel('https://evil.example/@NASA'), undefined);
});

test('Twitch: live while the preview picture is there, with the title and start from the page', async () => {
  const preview = 'https://static-cdn.jtvnw.net/previews-ttv/live_user_cool-320x180.jpg';
  const started = new Date(Date.now() - 3600e3).toISOString().replace(/\.\d+Z$/, 'Z');
  const html = `<html><head><script type="application/ld+json">${JSON.stringify({ '@context': 'http://schema.org', '@graph': [
    { '@type': 'VideoObject', name: 'Cool - Twitch', description: 'Ranked   grind "today"',
      publication: { '@type': 'BroadcastEvent', startDate: started, isLiveBroadcast: true } }] })}</script></head></html>`;
  const live = withPages({ [preview]: page('jpeg'), 'https://www.twitch.tv/cool': page(html) });
  assert.deepEqual(await live.check('twitch', 'cool'),
    { live: true, url: 'https://www.twitch.tv/cool', title: 'Ranked grind "today"', since: Date.parse(started) });
  // The page can't be read: live all the same, without a title.
  assert.deepEqual(await withPages({ [preview]: page('jpeg') }).check('twitch', 'cool'), { live: true, url: 'https://www.twitch.tv/cool' });
  // Offline: the preview redirects to a placeholder. Anything else: can't tell.
  const gone = new Response(null, { status: 302, headers: { location: 'https://static-cdn.jtvnw.net/ttv-static/404_preview-320x180.jpg' } });
  assert.deepEqual(await withPages({ [preview]: gone }).check('twitch', 'cool'), { live: false });
  assert.equal(await withPages({ [preview]: page('', 503) }).check('twitch', 'cool'), null);
  assert.equal(await withPages({}).check('twitch', 'cool'), null);
});

test('YouTube: live only when the channel’s live page is a stream that has started', async () => {
  const url = 'https://www.youtube.com/@cool/live?hl=en';
  const watch = (count, date, extra = '') => `<html><script>var ytInitialData = {"contents":{"twoColumnWatchNextResults":{"results":{"results":
    {"contents":[{"videoPrimaryInfoRenderer":{"title":{"runs":[{"text":"Speedrun \\"any%\\" night"}]},"viewCount":{"videoViewCountRenderer":
    {"viewCount":{"runs":[{"text":"98"},{"text":"${count}"}]},"isLive":true}},"dateText":{"simpleText":"${date}"}}}]}}}},
    "currentVideoEndpoint":{"clickTrackingParams":"x","commandMetadata":{"webCommandMetadata":{"url":"/watch?v=zY-ep8L9KGQ"}},
    "watchEndpoint":{"videoId":"zY-ep8L9KGQ"}}${extra}};</script></html>`;
  assert.deepEqual(await withPages({ [url]: page(watch(' watching now', 'Started streaming on Dec 7, 2026')) }).check('youtube', '@cool'),
    { live: true, url: 'https://www.youtube.com/watch?v=zY-ep8L9KGQ', title: 'Speedrun "any%" night' });
  // Scheduled, not started.
  assert.deepEqual(await withPages({ [url]: page(watch(' waiting', 'Scheduled for Dec 12, 2026')) }).check('youtube', '@cool'), { live: false });
  assert.deepEqual(await withPages({ [url]: page(watch(' watching now', 'x', ',"videoDetails":{"isUpcoming":true}')) }).check('youtube', '@cool'), { live: false });
  // The channel's own page: nothing live. No such channel: nothing live. A page that's neither: can't tell.
  const channel = '<html><link rel="canonical" href="https://www.youtube.com/channel/UCBR8-60-B28hp2BmDPdntcQ"></html>';
  assert.deepEqual(await withPages({ [url]: page(channel) }).check('youtube', '@cool'), { live: false });
  assert.deepEqual(await withPages({ [url]: page('', 404) }).check('youtube', '@cool'), { live: false });
  assert.equal(await withPages({ [url]: page('<html>Before you continue to YouTube</html>') }).check('youtube', '@cool'), null);
  assert.equal(await withPages({ [url]: page('', 429) }).check('youtube', '@cool'), null);
});

test('Twitch with its API keys: many channels in one question, with the title, the game and the start', async () => {
  const started = new Date(Date.now() - 1800e3).toISOString().replace(/\.\d+Z$/, 'Z');
  const calls = [];
  let tokens = 0, refuseOnce = false, down = false;
  const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
  const fetchImpl = async (url, options = {}) => {
    const u = new URL(url);
    calls.push(u.host + u.pathname);
    if (u.host === 'id.twitch.tv') {
      assert.equal(options.method, 'POST');
      const sent = new URLSearchParams(options.body);
      assert.deepEqual([sent.get('client_id'), sent.get('client_secret'), sent.get('grant_type')], ['the-id', 'the-secret', 'client_credentials']);
      return json({ access_token: 'token-' + ++tokens, expires_in: 5000000, token_type: 'bearer' });
    }
    if (u.host === 'api.twitch.tv') {
      if (down) return json({ error: 'Service Unavailable', status: 503, message: 'down' }, 503);
      assert.equal(options.headers['client-id'], 'the-id');
      if (refuseOnce) { refuseOnce = false; return json({ error: 'Unauthorized', status: 401, message: 'Invalid OAuth token' }, 401); }
      assert.equal(options.headers.authorization, 'Bearer token-' + tokens);
      if (u.pathname === '/helix/users') return json({ data: u.searchParams.get('login') === 'cool' ? [{ id: '1', login: 'cool' }] : [] });
      assert.equal(u.pathname, '/helix/streams');
      return json({ data: u.searchParams.getAll('user_login').filter(n => n === 'cool').map(() => (
        { id: '9', user_id: '1', user_login: 'cool', user_name: 'Cool', game_name: 'Critical Ops', type: 'live', title: ' Ranked  grind ', started_at: started })) });
    }
    if (u.host === 'static-cdn.jtvnw.net') return new Response(u.pathname.includes('live_user_cool-') ? 'jpeg' : null, { status: u.pathname.includes('live_user_cool-') ? 200 : 302 });
    throw new Error('unreachable: ' + url);
  };
  const said = [];
  const live = createLiveChannels({ fetchImpl, twitchClientId: 'the-id', twitchClientSecret: 'the-secret', batchMs: 5, log: (...words) => said.push(words.join(' ')) });
  assert.equal(live.twitchApi, true);
  const cool = { live: true, url: 'https://www.twitch.tv/cool', title: 'Ranked grind', game: 'Critical Ops', since: Date.parse(started) };
  // Three channels asked together: one token, one question.
  assert.deepEqual(await Promise.all(['cool', 'quiet', 'nobody'].map(name => live.check('twitch', name))), [cool, { live: false }, { live: false }]);
  assert.deepEqual(calls, ['id.twitch.tv/oauth2/token', 'api.twitch.tv/helix/streams']);
  // The token is kept; one Twitch no longer takes is replaced and the question asked again.
  refuseOnce = true;
  assert.deepEqual(await live.check('twitch', 'cool'), cool);
  assert.deepEqual(calls.slice(2), ['api.twitch.tv/helix/streams', 'id.twitch.tv/oauth2/token', 'api.twitch.tv/helix/streams']);
  // Whether a channel exists, for a mistyped name.
  assert.equal(await live.exists('twitch', 'cool'), true);
  assert.equal(await live.exists('twitch', 'nobody'), false);
  assert.equal(await live.exists('youtube', '@cool'), null);
  // The API doesn't answer: the pages are read instead (the preview picture), and it's said once.
  down = true;
  assert.deepEqual(await Promise.all(['cool', 'quiet'].map(name => live.check('twitch', name))), [{ live: true, url: 'https://www.twitch.tv/cool' }, { live: false }]);
  assert.equal(await live.exists('twitch', 'cool'), null);
  assert.equal(said.length, 1);
  assert.match(said[0], /Twitch API/);
  // Without keys nothing is asked from the API.
  const without = createLiveChannels({ fetchImpl });
  assert.equal(without.twitchApi, false);
  assert.equal(await without.exists('twitch', 'cool'), null);
});
