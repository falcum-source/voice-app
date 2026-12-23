// Public messages only. The broadcast extension gets a temporary read ticket, never the app login.
import { randomBytes } from 'node:crypto';

const clean = value => String(value ?? '').replace(/[\p{Cc}\u202a-\u202e\u2066-\u2069]/gu, ' ').trim();

export class ChatLines {
  rows = [];

  add(source, id, user, name, text, color) {
    name = clean(name).slice(0, 40);
    text = clean(text).slice(0, 400);
    if (!name || !text || this.rows.some(r => r.source === source && r.id === id)) return;
    // Keep names legible against a moving picture.
    const rgb = /^#[0-9a-f]{6}$/i.test(color) ? parseInt(color.slice(1), 16) : source === 'YT' ? 0xff7373 : 0xba91ff;
    const bright = [16, 8, 0].reduce((n, shift) => n + (Math.max(105, (rgb >> shift) & 255) << shift), 0);
    this.rows.push({ source, id, user, name, text, color: bright, time: Date.now() });
    if (this.rows.length > 40) this.rows.shift();
  }

  twitch(line) {
    const [, tags, login, command, body] = /^(?:@(\S+) )?:(\S+) (PRIVMSG|CLEARMSG|CLEARCHAT) #\w+(?: :(.*))?$/.exec(line) ?? [];
    if (!command) return;
    const fields = Object.fromEntries((tags ?? '').split(';').map(t => t.split('=')));
    const user = (body ?? '').toLowerCase();
    if (command === 'CLEARCHAT') this.rows = this.rows.filter(r => r.source !== 'TW' || (user && r.user !== user));
    else if (command === 'CLEARMSG') this.rows = this.rows.filter(r => r.source !== 'TW' || r.id !== fields['target-msg-id']);
    else {
      const sender = login.split('!')[0];
      // Twitch sends "/me waves" as \x01ACTION waves\x01.
      const words = body?.replace(/^\x01ACTION (.*?)\x01?$/, '$1');
      this.add('TW', fields.id || randomBytes(8).toString('hex'), sender, fields['display-name'] || sender, words, fields.color);
    }
  }

  youtube(actions) {
    for (const action of actions ?? []) {
      const item = action.addChatItemAction?.item;
      const row = item?.liveChatTextMessageRenderer ?? item?.liveChatPaidMessageRenderer;
      if (row?.id) {
        const text = row.message?.runs?.map(r => r.text ?? r.emoji?.shortcuts?.[0] ?? r.emoji?.emojiId ?? '').join('');
        this.add('YT', row.id, row.authorExternalChannelId, row.authorName?.simpleText, text);
      }
      const id = (action.markChatItemAsDeletedAction ?? action.removeChatItemAction)?.targetItemId;
      const user = action.markChatItemsByAuthorAsDeletedAction?.externalChannelId;
      if (id || user) this.rows = this.rows.filter(r => r.source !== 'YT' || !(id && r.id === id || user && r.user === user));
    }
  }

  visible({ count, seconds, commands }, now = Date.now()) {
    return this.rows.filter(r => (!seconds || now - r.time < seconds * 1000) && (commands || !r.text.startsWith('!')))
      .slice(-count).map(({ source, name, text, color }) => ({ source, name, text, color }));
  }
}

// Like live-channels.mjs, use YouTube's public live page. No browser scripts are executed.
export function liveContinuation(html) {
  const match = /var ytInitialData\s*=\s*(\{.*?\});\s*<\/script>/s.exec(html);
  if (!match) return null;
  const chat = JSON.parse(match[1]).contents?.twoColumnWatchNextResults?.conversationBar?.liveChatRenderer;
  if (!chat || chat.isReplay) return null;
  return chat.continuations?.[0]?.reloadContinuationData?.continuation;
}

async function youtubePage(channel, continuation) {
  // SOCS: as in live-channels.mjs, else YouTube answers from Europe with its cookie question.
  const headers = { 'user-agent': 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36',
    'accept-language': 'en-US,en;q=0.8', cookie: 'SOCS=CAI' };
  const path = continuation ? 'youtubei/v1/live_chat/get_live_chat?prettyPrint=false' : channel + '/live';
  const response = await fetch('https://www.youtube.com/' + path, {
    signal: AbortSignal.timeout(10000), headers: { ...headers, 'content-type': 'application/json' },
    ...(continuation && { method: 'POST', body: JSON.stringify({ continuation: continuation.token,
      context: { client: { clientName: 'WEB', clientVersion: continuation.version, hl: 'en' } },
    }) }),
  });
  if (!response.ok) throw Error('YouTube unavailable');
  if (!continuation) {
    const html = await response.text();
    const token = liveContinuation(html);
    const version = /"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"/.exec(html)?.[1];
    if (!token || !version) throw Error('No live chat');
    return { next: { token, version }, delay: 0 };
  }
  const chat = (await response.json()).continuationContents?.liveChatContinuation;
  const data = chat?.continuations?.[0];
  const next = data?.timedContinuationData ?? data?.invalidationContinuationData ?? data?.reloadContinuationData;
  return { actions: chat?.actions, next: next?.continuation && { token: next.continuation, version: continuation.version },
    delay: Math.max(1500, Math.min(10000, next?.timeoutMs || 3000)) };
}

class Feed {
  lines = new ChatLines();
  retry = 0;
  nextPoll = 0;

  constructor(options) {
    this.options = options;
  }

  read() {
    const now = Date.now();
    const { twitch, youtube } = this.options;
    if (twitch && !this.socket && now >= this.retry) {
      this.retry = now + 10000;
      const ws = this.socket = new WebSocket('wss://irc-ws.chat.twitch.tv:443');
      this.last = now;
      ws.onopen = () => {
        ws.send('CAP REQ :twitch.tv/tags twitch.tv/commands\r\n');
        ws.send('NICK justinfan' + randomBytes(3).readUIntBE(0, 3) + '\r\n');
        ws.send('JOIN #' + twitch + '\r\n');
      };
      ws.onmessage = event => {
        this.last = Date.now();
        for (const line of event.data.split('\r\n')) {
          if (line.startsWith('PING ')) ws.send('PONG ' + line.slice(5) + '\r\n');
          else if (line.endsWith(' RECONNECT')) ws.close();
          else this.lines.twitch(line);
        }
      };
      ws.onclose = ws.onerror = () => { if (this.socket === ws) this.socket = null; };
    }
    if (this.socket && now - this.last > 360000) this.socket.close();
    if (youtube && now >= this.nextPoll) {
      this.nextPoll = Infinity;
      youtubePage(youtube, this.continuation).then(page => {
        this.lines.youtube(page.actions);
        this.continuation = page.next;
        this.nextPoll = Date.now() + (page.next ? page.delay : 30000);
      }).catch(() => {
        this.continuation = null;
        this.nextPoll = Date.now() + 30000;
      });
    }
    return this.lines.visible(this.options);
  }
}

export function createStreamChat() {
  const feeds = new Map();
  function remove(key) {
    const feed = feeds.get(key);
    clearTimeout(feed.timer);
    feed.socket?.close();
    feeds.delete(key);
  }
  function expire(key, feed, ms) {
    clearTimeout(feed.timer);
    feed.timer = setTimeout(() => remove(key), ms).unref();
  }
  return {
    open(user, options) {
      for (const [key, feed] of feeds) if (feed.user === user) remove(key);
      if (feeds.size >= 300) return null;
      const key = randomBytes(24).toString('hex');
      const feed = new Feed(options);
      feed.user = user;
      feeds.set(key, feed);
      expire(key, feed, 180000);
      return key;
    },
    read(key) {
      const feed = feeds.get(key);
      if (!feed) return null;
      expire(key, feed, 90000);
      return feed.read();
    },
  };
}
