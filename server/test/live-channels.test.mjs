// Reading whether a Twitch or YouTube channel is live from the sites' public pages (live-channels.mjs), with pages
// shaped like the real ones.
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
