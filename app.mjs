import { notificationPreview } from './notification-preview.mjs';
import { watchTogether } from './watch.mjs';
// The app's API: accounts, servers with invite codes, DMs and group chats, friends, profile cards, voice rooms and
// text channels, voice access tokens, blocking and reporting. (Servers, DMs and group chats are all rows of the
// groups table, told apart by their kind.)
// Every phone, PC and web client talks to this; the live audio itself goes to LiveKit.
import { storyStore, validLayers, STORY_SECONDS } from './stories.mjs';
import { videoType } from './core.mjs';
import express from 'express';
import { reportCipher, reportKeyFor } from './ticket-secrets.mjs';
import { createHash, createHmac, randomBytes, randomInt, randomUUID, scrypt as scryptCb, timingSafeEqual } from 'node:crypto';
import { installerRoute } from './installer.mjs';
import { createStreamChat } from './stream-chat.mjs';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { extname, join, resolve, sep } from 'node:path';
import { promisify } from 'node:util';
import { gunzip, gzip } from 'node:zlib';
import { authenticators } from './security.mjs';
import { codeEmail } from './mail.mjs';
import { createMedia } from './media.mjs';
import { createPieces } from './pieces.mjs';
import { createChat, isEmoji, isLoneGifLink, MAX_VIDEO_BYTES, readsEncrypted, viewer, viewerBuild, viewerPlatform } from './chat.mjs';
import { hasProfanity, muteMinutesFor, punishmentOf, tidyBlockedWords, tidyPunishment } from './word-filter.mjs';
import { createLinks } from './links.mjs';
import { copyWidth, createCopies, TILE } from './picture-copies.mjs';
import { createGifs } from './gifs.mjs';
import { createTranslate } from './translate.mjs';
import { createCom, comRoom } from './com.mjs';
import { createCops } from './cops.mjs';
import { channelUrl, createLiveChannels, twitchChannel, youtubeChannel } from './live-channels.mjs';
import { creatorAlerts } from './creator-alerts.mjs';
import { createSpotify } from './spotify.mjs';
import { fetchRoleIcon, fetchTemplate, planImport, templateCode } from './discord-import.mjs';
import { shopPage } from './shop-page.mjs';
import { legalRoutes } from './legal.mjs';
import { appLinkRoutes, isShortInvite, RESERVED_PATHS } from './app-links.mjs';
import { canDrawCards, inviteCard } from './invite-card.mjs';
import { createOutboundGuard } from './outbound.mjs';
import { createModeration, userByName } from './moderation.mjs';
import { handleFor, shownName } from './db.mjs';
import { chatWaits, copyWrites, liveEntries, writeMark } from './live.mjs';
import { createRoomSounds } from './room-sounds.mjs';
import { audioLength, soundName, soundType, MAX_SOUNDS, MAX_SOUND_BYTES, MAX_SOUND_MS, SOUND_COOLDOWN_MS } from './soundboard.mjs';
import { voiceState } from './livekit.mjs';
import { levelOf, XP_PER_MESSAGE } from './levels.mjs';
import { dayKey, dmTalked, shown as shownStreak } from './streaks.mjs';
import { createPush } from './push.mjs';
import { createSizeAlerts } from './size-alerts.mjs';
import { aloneWatch } from './alone.mjs';
import { togetherWatch } from './together.mjs';
import { createShop, createShopLaunch, BETA_FEATURE } from './shop.mjs';
import { COM_FEATURE, CREATOR_ALERTS, createFeatures, FEATURES, SERVER_STORIES, STRIPE_CHECKOUT, SUPPORTER_SUBSCRIPTION } from './features.mjs';
import { createReleases } from './releases.mjs';
import { presenceNote } from './presence.mjs';
import { createGrowth } from './growth.mjs';
import { createGameActivity } from './game-activity.mjs';
import { createDashboard, DASHBOARD_RANGES } from './dashboard.mjs';

const scrypt = promisify(scryptCb);
const now = () => Date.now();
const hashToken = token => createHash('sha256').update(token).digest('hex');
// A picture or sound from the database, to send as it is (Buffer.from(blob) by itself makes another copy first).
const asBuffer = blob => Buffer.from(blob.buffer, blob.byteOffset, blob.byteLength);
// Puts a saved look's picture back (avatars or banners): run with who, the picture, its type, when the look was saved and
// now. The apps know a picture by when it was set, so one that's up already is left as it is, and any other gets the
// time that goes with its look: then nobody loads a picture again that they had before.
const putBack = (db, table) => db.prepare(`INSERT INTO ${table} AS had (user_id, image, type, updated_at) VALUES (?1, ?2, ?3, ?4)
  ON CONFLICT(user_id) DO UPDATE SET image = excluded.image, type = excluded.type,
    updated_at = CASE WHEN had.updated_at = excluded.updated_at THEN ?5 ELSE excluded.updated_at END
  -- CASE, as with AND both pictures are read even when their sizes differ.
  WHERE CASE WHEN length(had.image) = length(excluded.image) THEN had.image != excluded.image OR had.type != excluded.type ELSE 1 END`);
const sessionCutoff = () => now() - 90 * 864e5; // 90 days since last use
const MAX_GROUPS_OWNED = 25;
const MAX_GROUP_CHAT = 30; // people in a group chat, you included
const MAX_ROOMS = 20;
// The fonts people can pick for their name (the apps carry them: app/lib/ui/font_choices.dart, same ids).
export const NAME_FONTS = ['bangers', 'bebas', 'caveat', 'cinzel', 'comfortaa', 'creepster', 'fredoka', 'lobster', 'monoton',
  'orbitron', 'pacifico', 'marker', 'pixel', 'righteous', 'spacemono'];
const CODE_MINUTES = 15;
const CODE_ATTEMPTS = 5;
const newCode = () => String(randomInt(0, 1e6)).padStart(6, '0');

class ApiError extends Error {
  constructor(status, message, extra) { super(message); this.status = status; this.extra = extra; }
}
// `extra`: more fields for the app beside the error's words (e.g. { appeal } for a picture the check removed).
const fail = (status, message, extra) => { throw new ApiError(status, message, extra); };

// scrypt cost as log2(N). New hashes use 2^15 (double Node's 2^14 default); the cost is recorded in the hash so old
// 3-part hashes (made at the default 2^14) still verify and can be upgraded on the next correct sign-in. maxmem must
// clear 128*N*r bytes; the factor below leaves ~2x headroom.
const SCRYPT_COST = 15;
const scryptParams = cost => ({ N: 2 ** cost, r: 8, p: 1, maxmem: 2 ** cost * 2048 });
async function hashPassword(password, cost = SCRYPT_COST) {
  const salt = randomBytes(16);
  const key = await scrypt(password, salt, 64, scryptParams(cost));
  return `scrypt$${cost}$${salt.toString('base64url')}$${key.toString('base64url')}`;
}
async function checkPassword(password, stored) {
  const parts = String(stored).split('$');
  // Legacy 3-part "scrypt$salt$key" ran at Node's default cost (2^14); 4-part "scrypt$cost$salt$key" records log2(N).
  const [cost, salt, key] = parts.length === 4 ? [Number(parts[1]), parts[2], parts[3]] : [14, parts[1], parts[2]];
  if (!salt || !key || !Number.isInteger(cost) || cost < 14 || cost > 20) return false; // also: an account no one can sign in to (see "Deleted user" in db.mjs)
  const expected = Buffer.from(key, 'base64url');
  const actual = await scrypt(password, Buffer.from(salt, 'base64url'), expected.length, scryptParams(cost));
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}
// A stored hash made below the current cost (or in the legacy 3-part format): re-hash it after a correct sign-in.
const hashBelowCost = stored => { const p = String(stored).split('$'); return p.length !== 4 || Number(p[1]) < SCRYPT_COST; };

// Invite codes people can read out loud: no 0/O or 1/I/L.
const codeLetters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const inviteCode = (length = 8) => Array.from(randomBytes(length), byte => codeLetters[byte % codeLetters.length]).join('');
// The code in an invite or friend link, or a code typed on its own: "https://destinovacall.com/ABCD2345",
// "destinovacall.com/invite/ABCD2345", "destinovacall.com/add/…" or "abcd-2345".
const codeOf = (value, kind = 'invite') => {
  const raw = String(value ?? '').trim();
  let fromLink = new RegExp(`/${kind}/([A-Za-z0-9-]+)`).exec(raw)?.[1];
  if (!fromLink && kind === 'invite') {
    const short = /^(?:https?:\/\/)?[^/\s?#]+\.[^/\s?#]+\/([A-Za-z0-9]+)\/?(?:[?#].*)?$/i.exec(raw)?.[1];
    if (short && isShortInvite(short)) fromLink = short;
  }
  return (fromLink ?? raw).toUpperCase().replace(/[^A-Z0-9]/g, '');
};

// The code a server's invite link shows: its custom one in small letters, else the random one in capitals. Both are
// kept in capitals, and any case works.
const shownInvite = group => group.custom_code?.toLowerCase() ?? group.invite_code;

const text = (value, { min = 1, max, name }) => {
  const clean = String(value ?? '').trim().replace(/\s+/g, ' ');
  if (clean.length < min || clean.length > max) fail(400, `${name} must be ${min}–${max} characters.`);
  return clean;
};

// Whose address a request comes from, for the limits per address: an IPv6 one counts by its network (the first half,
// a /64), as one connection has that whole range of addresses to itself.
export function addressKey(ip) {
  const address = String(ip ?? '');
  const v4 = /(?:^|:)(\d{1,3}(?:\.\d{1,3}){3})$/.exec(address);
  if (v4) return v4[1];
  if (!address.includes(':')) return address;
  const [head, tail = ''] = address.split('%')[0].toLowerCase().split('::');
  const first = head.split(':').filter(Boolean);
  const last = tail.split(':').filter(Boolean);
  const groups = address.includes('::') ? [...first, ...Array(Math.max(0, 8 - first.length - last.length)).fill('0'), ...last] : first;
  return groups.slice(0, 4).map(g => g.replace(/^0+(?=.)/, '')).join(':') + '::/64';
}

// A few attempts a minute per address for sign-in and sign-up, so passwords can't be guessed quickly.
function limiter(limit, windowMs, keyOf = req => addressKey(req.ip)) {
  const hits = new Map();
  return (req, _res, next) => {
    const key = keyOf(req);
    const t = now();
    // Most requests expire nothing. Reuse the timestamp array instead of copying it on every hit.
    const recent = hits.get(key) ?? [];
    let expired = 0;
    while (expired < recent.length && t - recent[expired] >= windowMs) expired++;
    if (expired) recent.splice(0, expired);
    if (recent.length >= limit) {
      // How long until the oldest one counted no longer does.
      const wait = Math.max(1, Math.ceil((windowMs - (t - recent[0])) / 1000));
      _res?.set?.('retry-after', String(wait));
      const minutes = Math.ceil(wait / 60);
      return next(new ApiError(429, minutes <= 1 ? 'Too many attempts. Wait a minute and try again.'
        : `Too many attempts. Try again in ${minutes >= 50 ? 'an hour' : `${minutes} minutes`}.`));
    }
    recent.push(t);
    // Newest last, so when there are too many keys the ones longest unused go first: never everyone's at once
    // (which would hand anyone past their limit a fresh start).
    hits.delete(key);
    hits.set(key, recent);
    if (hits.size > 200000) {
      for (const [old, times] of hits) {
        if (hits.size <= 150000 && t - times[times.length - 1] < windowMs) break;
        hits.delete(old);
      }
    }
    next();
  };
}

// Destinova's Streamlabs app (its Client ID isn't secret; its secret is the server's STREAMLABS_CLIENT_SECRET).
const STREAMLABS_CLIENT_ID = '01a26ee6-5f48-73a1-a4f0-f5e54538bcba';

export function createApp({ db, liveKit, comOwnerEmailHash = null, securityKey = randomBytes(32), securityAlert = () => {}, requireAdminFactor = false,
  mail = { ready: false }, links = createLinks(), gifs = createGifs(), translator = createTranslate(), cops = createCops(), webDir, adminEmails = [], legal = {}, scanner = null, trustProxy = false, accountsFrom = null, updateNotes = null, updateNotesEveryMs = 60e3, autoJoinInvite = null, reviewAccount = null, discordTemplate = fetchTemplate, discordRoleIcon = fetchRoleIcon, attemptsPerMinute = 10, messagesPer10s, onlineMs = 60e3, moveGraceMs = 10e3, passRetryMs = 3e3, ticketsKey = null, reportEncryptionKey = null, previousReportKey = null, levelCooldownMs = 60e3, machine = null, mediaDir = null, compressVideos = false, apns = null, fcm = null, guests = false, androidCerts = [], appleTeamId = null, testersBefore = null, aloneMs = 5 * 60e3, aloneCheckMs = 60e3, togetherCheckMs = 60e3, streamMs = 5 * 60e3, liveChannels = createLiveChannels(), liveCheckMs = 2 * 60e3, liveTickMs = 20e3, lookCycleTickMs = 60e3, growthTickMs = 60e3, shop: shopOptions = {}, streamlabs = null, spotify = createSpotify(), spotifyCheckMs = 15e3, spotifyTickMs = 5e3, sizeAlerts = false, accountGraceMs = 7 * 24 * 3600e3, deletionCheckMs = 3600e3, features: featureList = FEATURES, heldApps = () => null, cardBytes = 32 * 1024 * 1024 }) {
  // The app review accounts (see review-account.mjs): one, or a list (Apple's, Microsoft's and Google's).
  const stores = [reviewAccount].flat().filter(Boolean);
  const reviewAccounts = stores.filter(a => a.password);
  // The runtime supplies a persistent key. Isolated in-memory tests use a random key.
  const factors = authenticators({ db, key: securityKey, fail, alert: securityAlert });
  const codeHash = (email, purpose, code) => createHmac('sha256', securityKey)
    .update(JSON.stringify([purpose, email, code])).digest('hex');
  const codeMatches = (email, purpose, code, hash) => typeof code === 'string' && /^[0-9 ]{6,12}$/.test(code)
    && timingSafeEqual(Buffer.from(codeHash(email, purpose, code.replaceAll(' ', ''))), Buffer.from(hash));
  const app = express();
  // When the live updater said a server update is starting (see serverUpdating below), and until when answers close
  // their connection.
  let updateNoticeAt = -Infinity, closeUntil = -Infinity;
  if (trustProxy) app.set('trust proxy', 1);
  app.disable('x-powered-by');
  // Apply these before body parsing and upload replay, including on early errors.
  app.use((req, res, next) => {
    res.set({
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
      'x-frame-options': 'SAMEORIGIN',
      'content-security-policy': "frame-ancestors 'self'; base-uri 'self'; object-src 'none'",
      // Report-only script policy on the HTML pages: it surfaces (never blocks) inline/third-party script a future
      // enforced CSP would stop. Not enforced because the Flutter web bootstrap uses inline scripts (app/web/index.html)
      // — tighten to an enforced script-src only after checking the web app still loads on the test site.
      'content-security-policy-report-only': "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'self'",
    });
    if (/^\/api(?:\/|$)/i.test(req.path)) res.set({
      'cache-control': 'no-store',
      'x-frame-options': 'DENY',
      'content-security-policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'",
    });
    // Over https (always, on the real sites): browsers keep to https from then on.
    if (req.secure) res.set('strict-transport-security', 'max-age=31536000');
    // An update is starting: the proxy opens a new connection for the next request, which reaches the new copy.
    if (now() < closeUntil) res.set('connection', 'close');
    next();
  });
  // How much room tests get in the limits below (they ask far more than a person does, all from one address).
  const loose = Math.max(1, attemptsPerMinute / 10, (messagesPer10s ?? 0) / 6);
  // Everything one address asks for, signed in or not: far above a house or school full of people using the app, far
  // below what it takes to slow the server down for everyone else.
  // Pictures asked for a few KB at a time (see pieces.mjs) are hundreds of requests each: counted on their own.
  const perAddress = limiter(12000 * loose, 60e3), piecesPerAddress = limiter(60000 * loose, 60e3);
  app.use((req, res, next) => ((req.method === 'GET' || req.method === 'HEAD') && req.headers.range ? piecesPerAddress
    : perAddress)(req, res, next));
  // Pictures and uploads in small pieces, for networks that cut connections after a few KB (see pieces.mjs).
  const pieces = createPieces(mediaDir ? { dir: join(mediaDir, '..', 'uploads') } : {});
  app.use(pieces.replay(app));
  app.use(pieces.ranges);
  // Every request counted by its route, for the busy times in Statistics (see machine.mjs).
  if (machine?.countRequest) {
    app.use((req, res, next) => {
      res.once('finish', () => {
        const route = req.route?.path;
        machine.countRequest(`${req.method} ${typeof route === 'string' ? (req.baseUrl ?? '') + route : req.path.startsWith('/api/') ? 'api (no route)' : 'files'}`);
      });
      next();
    });
  }
  // `toString` and `valueOf` are left out of what's sent: an object carrying its own would make every String(...) of
  // it throw (a 500 and a stack trace in the log for each request).
  // Nothing the apps send is more than a few levels deep: lists inside lists by the thousand are refused.
  const withoutOdd = (value, depth = 0) => {
    if (!value || typeof value !== 'object') return;
    if (depth > 32) throw new ApiError(400, 'The request was not valid JSON.');
    for (const key of Object.keys(value)) {
      if (key === 'toString' || key === 'valueOf') delete value[key]; else withoutOdd(value[key], depth + 1);
    }
  };
  app.use('/api/admin', limiter(240 * loose, 60e3));
  app.post('/api/shop/paypal/webhook', express.json({ limit: '256kb' }));
  app.post('/api/shop/stripe', express.json({ limit: '256kb', verify(req, _res, raw) { req.stripeRaw = raw; } }));
  app.use(express.json({ limit: '32kb' }));
  app.use((req, _res, next) => {
    if (Array.isArray(req.body)) return next(new ApiError(400, 'Send a JSON object.'));
    try { withoutOdd(req.body); } catch (error) { return next(error); }
    next();
  });
  // Express 5 leaves req.body undefined when a request has no JSON body; the routes read fields from it, so a request
  // without one gets their usual 400 instead of crashing into a 500. (Picture uploads still get their raw bytes.)
  app.use((req, _res, next) => { req.body ??= {}; next(); });
  // Which app is asking, for the rest of the request (update posts for other platforms' builds are left out).
  app.use((req, _res, next) => viewer.run({ platform: viewerPlatform(req), build: viewerBuild(req) }, next));
  // Everyone named in an answer (any object with a username) comes with the display name they chose, if they chose one,
  // and the font their name is in (nameFont), so the apps show them wherever they show that person. Apps from before
  // ignore them.
  app.use((_req, res, next) => {
    const json = res.json.bind(res);
    res.json = body => json(displayNames.size || nameFonts.size ? withDisplayNames(body) : body);
    next();
  });

  const q = {
    userById: db.prepare('SELECT id, email, username, created_at, status, suspended_until, suspended_reason, site_admin, app_tester, delete_at FROM users WHERE id = ?'),
    // Accounts their owner deleted: closed until delete_at, then deleted for good (see DELETE /api/me).
    closeAccount: db.prepare('UPDATE users SET delete_at = ? WHERE id = ?'),
    cancelDeletion: db.prepare('UPDATE users SET delete_at = NULL WHERE id = ? AND delete_at IS NOT NULL'),
    dueForDeletion: db.prepare('SELECT id FROM users WHERE delete_at IS NOT NULL AND delete_at <= ? LIMIT 20'),
    setStatus: db.prepare('UPDATE users SET status = ? WHERE id = ?'),
    setCustomStatus: db.prepare('UPDATE users SET custom_status = ?, custom_status_emoji = ?, custom_status_until = ? WHERE id = ?'),
    userByLogin: db.prepare('SELECT * FROM users WHERE email = ? OR username = ?'),
    insertUser: db.prepare('INSERT INTO users (id, email, username, password, created_at, terms_at, signup_platform) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    deleteUser: db.prepare('DELETE FROM users WHERE id = ?'),
    // crash_reports has no foreign key (its user_id is a bare column), so account deletion doesn't cascade to it:
    // clear it explicitly, or a deleted account's device/trace rows would linger.
    clearCrashReports: db.prepare('DELETE FROM crash_reports WHERE user_id = ?'),
    // A deleted account's messages and pictures stay in the chats, as from "Deleted user" (see db.mjs).
    keepMessages: db.prepare("UPDATE messages SET user_id = 'deleted' WHERE user_id = ?"),
    keepPictures: db.prepare("UPDATE pictures SET user_id = 'deleted' WHERE user_id = ?"),
    passwordOf: db.prepare('SELECT password FROM users WHERE id = ?'),
    insertSession: db.prepare('INSERT INTO sessions (token_hash, user_id, created_at, used_at) VALUES (?, ?, ?, ?)'),
    session: db.prepare('SELECT user_id, used_at FROM sessions WHERE token_hash = ? AND used_at >= ?'),
    touchSession: db.prepare('UPDATE sessions SET used_at = ? WHERE token_hash = ?'),
    deleteSession: db.prepare('DELETE FROM sessions WHERE token_hash = ?'),
    deleteOldSessions: db.prepare('DELETE FROM sessions WHERE used_at < ?'),
    trimSessions: db.prepare(`DELETE FROM sessions WHERE user_id = ? AND token_hash NOT IN
      (SELECT token_hash FROM sessions WHERE user_id = ? ORDER BY used_at DESC LIMIT 49)`),
    groupsOf: db.prepare(`SELECT g.id, g.name, g.owner_id, i.updated_at AS icon_at FROM groups g
      JOIN members m ON m.group_id = g.id LEFT JOIN group_icons i ON i.group_id = g.id WHERE m.user_id = ? AND g.kind = 'server' ORDER BY m.joined_at`),
    // Presence fan-out only needs IDs. Include the viewer in their own DMs as before.
    presenceServers: db.prepare(`SELECT m.group_id AS id FROM members m JOIN groups g ON g.id = m.group_id
      WHERE m.user_id = ? AND g.kind = 'server'`),
    friendIds: db.prepare('SELECT friend_id AS id FROM friends WHERE user_id = ?'),
    presencePeople: db.prepare(`SELECT friend_id AS id FROM friends WHERE user_id = @me
      UNION SELECT peer.user_id FROM members mine JOIN groups g ON g.id = mine.group_id
      JOIN members peer ON peer.group_id = mine.group_id WHERE mine.user_id = @me AND g.kind != 'server'`),
    group: db.prepare('SELECT * FROM groups WHERE id = ?'),
    groupByCode: db.prepare("SELECT * FROM groups WHERE (invite_code = ?1 OR custom_code = ?1) AND kind = 'server'"),
    codeTaken: db.prepare('SELECT id FROM groups WHERE invite_code = ?1 OR custom_code = ?1'),
    pendingInvite: db.prepare('SELECT code FROM invite_requests WHERE group_id = ?'),
    clearInviteRequest: db.prepare('DELETE FROM invite_requests WHERE group_id = ?'),
    setCustomInvite: db.prepare('UPDATE groups SET custom_code = ? WHERE id = ?'),
    ownedCount: db.prepare("SELECT COUNT(*) AS n FROM groups WHERE owner_id = ? AND kind = 'server'"),
    insertGroup: db.prepare("INSERT INTO groups (id, name, owner_id, invite_code, created_at, kind) VALUES (?, ?, ?, ?, ?, 'server')"),
    insertChat: db.prepare('INSERT INTO groups (id, name, owner_id, invite_code, created_at, kind) VALUES (?, ?, ?, ?, ?, ?)'),
    // A group chat whose owner deletes their account goes to whoever has been in it longest.
    handOverChats: db.prepare(`UPDATE groups SET owner_id = (SELECT m.user_id FROM members m WHERE m.group_id = groups.id
      AND m.user_id != groups.owner_id ORDER BY m.joined_at LIMIT 1) WHERE kind = 'group' AND owner_id = ?
      AND EXISTS (SELECT 1 FROM members m WHERE m.group_id = groups.id AND m.user_id != groups.owner_id)`),
    directWith: db.prepare(`SELECT g.* FROM groups g WHERE g.kind = 'dm'
      AND EXISTS (SELECT 1 FROM members a WHERE a.group_id = g.id AND a.user_id = ?)
      AND EXISTS (SELECT 1 FROM members b WHERE b.group_id = g.id AND b.user_id = ?)`),
    // On startup the app clears old calls left by this device. Only the ids are needed.
    voicePlaces: db.prepare(`SELECT m.group_id, g.kind, r.id AS room_id
      FROM members m JOIN groups g ON g.id = m.group_id
      LEFT JOIN rooms r ON g.kind = 'server' AND r.group_id = m.group_id WHERE m.user_id = ?`),
    chatsOf: db.prepare(`SELECT g.* FROM groups g JOIN members m ON m.group_id = g.id WHERE m.user_id = ? AND g.kind != 'server'`),
    memberCount: db.prepare('SELECT COUNT(*) AS n FROM members WHERE group_id = ?'),
    setOwner: db.prepare('UPDATE groups SET owner_id = ? WHERE id = ?'),
    handOverTo: db.prepare('SELECT user_id FROM members WHERE group_id = ? ORDER BY joined_at LIMIT 1'),
    mutualServers: db.prepare(`SELECT g.id, g.name, i.updated_at AS icon_at FROM groups g JOIN members a ON a.group_id = g.id AND a.user_id = ?
      JOIN members b ON b.group_id = g.id AND b.user_id = ? LEFT JOIN group_icons i ON i.group_id = g.id WHERE g.kind = 'server' ORDER BY g.name COLLATE NOCASE`),
    mutualFriends: db.prepare(`SELECT u.id, u.username FROM friends a JOIN friends b ON b.friend_id = a.friend_id AND b.user_id = ?
      JOIN users u ON u.id = a.friend_id WHERE a.user_id = ? ORDER BY u.username COLLATE NOCASE`),
    sharesAny: db.prepare(`SELECT 1 FROM members a JOIN members b ON b.group_id = a.group_id AND b.user_id = ? WHERE a.user_id = ? LIMIT 1`),
    renameGroup: db.prepare('UPDATE groups SET name = ? WHERE id = ?'),
    setInvite: db.prepare('UPDATE groups SET invite_code = ? WHERE id = ?'),
    deleteGroup: db.prepare('DELETE FROM groups WHERE id = ?'),
    member: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
    memberSince: db.prepare(`SELECT m.joined_at FROM members m JOIN groups g ON g.id = m.group_id
      WHERE m.group_id = ? AND m.user_id = ? AND g.kind = 'server'`),
    members: db.prepare(`SELECT u.id, u.username, u.status FROM members m JOIN users u ON u.id = m.user_id
      WHERE m.group_id = ? ORDER BY u.username COLLATE NOCASE`),
    inboxMembers: db.prepare(`SELECT m.group_id, u.id, u.username, u.status FROM json_each(?) g
      CROSS JOIN members m ON m.group_id = g.value JOIN users u ON u.id = m.user_id
      ORDER BY m.group_id, u.username COLLATE NOCASE`),
    insertMember: db.prepare('INSERT OR IGNORE INTO members (group_id, user_id, joined_at) VALUES (?, ?, ?)'),
    deleteMember: db.prepare('DELETE FROM members WHERE group_id = ? AND user_id = ?'),
    nicknames: db.prepare('SELECT user_id, nickname FROM members WHERE group_id = ? AND nickname IS NOT NULL'),
    nicknameOf: db.prepare('SELECT nickname FROM members WHERE group_id = ? AND user_id = ?'),
    setNickname: db.prepare('UPDATE members SET nickname = ? WHERE group_id = ? AND user_id = ?'),
    banned: db.prepare('SELECT 1 FROM bans WHERE group_id = ? AND user_id = ?'),
    insertBan: db.prepare('INSERT OR IGNORE INTO bans (group_id, user_id) VALUES (?, ?)'),
    rooms: db.prepare('SELECT id, name, category_id, position, user_limit, view_roles, join_roles FROM rooms WHERE group_id = ? ORDER BY position IS NULL, position, created_at, id'),
    // Keep the same per-server room order as q.rooms for the voice preview.
    listRooms: db.prepare(`SELECT r.group_id, r.id, r.category_id, r.view_roles, cat.view_roles AS category_roles
      FROM json_each(?) g CROSS JOIN rooms r ON r.group_id = g.value
      LEFT JOIN categories cat ON cat.id = r.category_id
      ORDER BY r.group_id, r.position IS NULL, r.position, r.created_at, r.id`),
    voiceNames: db.prepare('SELECT id, username FROM users WHERE id IN (SELECT value FROM json_each(?))'),
    listRoles: db.prepare(`SELECT m.group_id, m.role_id, r.permissions FROM json_each(?) g
      CROSS JOIN member_roles m ON m.group_id = g.value AND m.user_id = ?
      LEFT JOIN roles r ON r.id = m.role_id`),
    categories: db.prepare('SELECT id, name, view_roles FROM categories WHERE group_id = ? ORDER BY position, created_at, id'),
    category: db.prepare('SELECT * FROM categories WHERE id = ?'),
    categoryCount: db.prepare('SELECT COUNT(*) AS n, COALESCE(MAX(position), -1) AS top FROM categories WHERE group_id = ?'),
    insertCategory: db.prepare('INSERT INTO categories (id, group_id, name, position, created_at) VALUES (?, ?, ?, ?, ?)'),
    renameCategory: db.prepare('UPDATE categories SET name = ? WHERE id = ?'),
    setCategoryAccess: db.prepare('UPDATE categories SET view_roles = ? WHERE id = ?'),
    setRoomAccess: db.prepare('UPDATE rooms SET view_roles = ? WHERE id = ?'),
    setRoomJoin: db.prepare('UPDATE rooms SET join_roles = ? WHERE id = ?'),
    setCategoryPosition: db.prepare('UPDATE categories SET position = ? WHERE id = ? AND group_id = ?'),
    deleteCategory: db.prepare('DELETE FROM categories WHERE id = ?'),
    unfileChannels: db.prepare('UPDATE channels SET category_id = NULL WHERE category_id = ?'),
    unfileRooms: db.prepare('UPDATE rooms SET category_id = NULL WHERE category_id = ?'),
    placeChannel: db.prepare('UPDATE channels SET category_id = ?, position = ? WHERE id = ? AND group_id = ?'),
    placeRoom: db.prepare('UPDATE rooms SET category_id = ?, position = ? WHERE id = ? AND group_id = ?'),
    roomCategory: db.prepare('UPDATE rooms SET category_id = ? WHERE id = ?'),
    setRoomPosition: db.prepare('UPDATE rooms SET position = ? WHERE id = ? AND group_id = ?'),
    room: db.prepare('SELECT * FROM rooms WHERE id = ?'),
    // COM's party rooms (com-party.mjs) come and go with the parties: they never use up a server's rooms.
    roomCount: db.prepare("SELECT COUNT(*) AS n FROM rooms WHERE group_id = ? AND id NOT LIKE 'com-party-%'"),
    // A new room goes at the end (after the channels too: channels and rooms share one order in a category).
    insertRoom: db.prepare(`INSERT INTO rooms (id, group_id, name, created_at, position)
      VALUES (?1, ?2, ?3, ?4, (SELECT COALESCE(MAX(p), -1) + 1 FROM (SELECT position AS p FROM rooms WHERE group_id = ?5
        UNION ALL SELECT position FROM channels WHERE group_id = ?5)))`),
    renameRoom: db.prepare('UPDATE rooms SET name = ? WHERE id = ?'),
    setRoomLimit: db.prepare('UPDATE rooms SET user_limit = ? WHERE id = ?'),
    deleteRoom: db.prepare('DELETE FROM rooms WHERE id = ?'),
    roomsOwnedBy: db.prepare('SELECT r.id FROM rooms r JOIN groups g ON g.id = r.group_id WHERE g.owner_id = ?'),
    blocks: db.prepare(`SELECT u.id, u.username FROM blocks b JOIN users u ON u.id = b.blocked_id WHERE b.user_id = ?
      ORDER BY u.username COLLATE NOCASE`),
    insertBlock: db.prepare('INSERT OR IGNORE INTO blocks (user_id, blocked_id) VALUES (?, ?)'),
    deleteBlock: db.prepare('DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?'),
    restricts: db.prepare(`SELECT u.id, u.username FROM restricts r JOIN users u ON u.id = r.restricted_id WHERE r.user_id = ?
      ORDER BY u.username COLLATE NOCASE`),
    insertRestrict: db.prepare('INSERT OR IGNORE INTO restricts (user_id, restricted_id, created_at) VALUES (?, ?, ?)'),
    deleteRestrict: db.prepare('DELETE FROM restricts WHERE user_id = ? AND restricted_id = ?'),
    userByEmail: db.prepare('SELECT * FROM users WHERE email = ?'),
    userByName: db.prepare('SELECT 1 FROM users WHERE username = ?'),
    usernameTaken: db.prepare('SELECT 1 FROM users WHERE username = ? AND id != ?'),
    // Everyone with this name, whatever their #tag (for signing in with only the name).
    usersNamed: db.prepare("SELECT * FROM users WHERE username LIKE ? ESCAPE '\\' LIMIT 2"),
    rename: db.prepare('UPDATE users SET username = ? WHERE id = ?'),
    setDisplayName: db.prepare('UPDATE users SET display_name = ? WHERE id = ?'),
    setNameFont: db.prepare('UPDATE users SET name_font = ? WHERE id = ?'),
    putPending: db.prepare(`INSERT INTO pending_signups (email, username, password, code_hash, expires_at, attempts, terms_at) VALUES (?, ?, ?, ?, ?, 0, ?)
      ON CONFLICT(email) DO UPDATE SET username = excluded.username, password = excluded.password, code_hash = excluded.code_hash,
      expires_at = excluded.expires_at, attempts = 0, terms_at = excluded.terms_at`),
    pending: db.prepare('SELECT * FROM pending_signups WHERE email = ?'),
    pendingTry: db.prepare('UPDATE pending_signups SET attempts = attempts + 1 WHERE email = ?'),
    dropPending: db.prepare('DELETE FROM pending_signups WHERE email = ? OR expires_at < ?'),
    putReset: db.prepare(`INSERT INTO password_resets (user_id, code_hash, expires_at, attempts) VALUES (?, ?, ?, 0)
      ON CONFLICT(user_id) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0`),
    reset: db.prepare('SELECT * FROM password_resets WHERE user_id = ?'),
    resetTry: db.prepare('UPDATE password_resets SET attempts = attempts + 1 WHERE user_id = ?'),
    dropReset: db.prepare('DELETE FROM password_resets WHERE user_id = ?'),
    setPassword: db.prepare('UPDATE users SET password = ? WHERE id = ?'),
    deleteSessionsOf: db.prepare('DELETE FROM sessions WHERE user_id = ?'),
    userByUsername: db.prepare("SELECT id, username FROM users WHERE username = ? AND id != 'deleted'"),
    userByFriendCode: db.prepare('SELECT id, username FROM users WHERE friend_code = ?'),
    setFriendCode: db.prepare('UPDATE users SET friend_code = ? WHERE id = ?'),
    friendCode: db.prepare('SELECT friend_code FROM users WHERE id = ?'),
    friendsOf: db.prepare(`SELECT u.id, u.username, u.status FROM friends f JOIN users u ON u.id = f.friend_id WHERE f.user_id = ?
      ORDER BY u.username COLLATE NOCASE`),
    incoming: db.prepare(`SELECT u.id, u.username FROM friend_requests r JOIN users u ON u.id = r.from_id WHERE r.to_id = ?
      ORDER BY r.created_at DESC`),
    outgoing: db.prepare(`SELECT u.id, u.username FROM friend_requests r JOIN users u ON u.id = r.to_id WHERE r.from_id = ?
      ORDER BY r.created_at DESC`),
    outgoingCount: db.prepare('SELECT COUNT(*) AS n FROM friend_requests WHERE from_id = ?'),
    isFriend: db.prepare('SELECT 1 FROM friends WHERE user_id = ? AND friend_id = ?'),
    dmsFriendsOnly: db.prepare('SELECT dms_friends_only AS on_ FROM users WHERE id = ?'),
    setDmsFriendsOnly: db.prepare('UPDATE users SET dms_friends_only = ? WHERE id = ?'),
    requestState: db.prepare('SELECT state FROM dm_requests WHERE group_id = ? AND user_id = ?'),
    setRequestState: db.prepare(`INSERT INTO dm_requests (group_id, user_id, state) VALUES (?, ?, ?)
      ON CONFLICT (group_id, user_id) DO UPDATE SET state = excluded.state`),
    closedAt: db.prepare('SELECT closed_at FROM dm_closed WHERE group_id = ? AND user_id = ?'),
    closedOf: db.prepare('SELECT group_id, closed_at FROM dm_closed WHERE user_id = ?'),
    closeChat: db.prepare(`INSERT INTO dm_closed (group_id, user_id, closed_at) VALUES (?, ?, ?)
      ON CONFLICT (group_id, user_id) DO UPDATE SET closed_at = excluded.closed_at`),
    reopenChat: db.prepare('DELETE FROM dm_closed WHERE group_id = ? AND user_id = ?'),
    // Deleting a conversation for yourself: every message in it is deleted for you only (as one message can be).
    hideAllIn: db.prepare(`INSERT OR IGNORE INTO hidden_messages (user_id, message_id)
      SELECT ?, m.id FROM messages m JOIN channels c ON c.id = m.channel_id WHERE c.group_id = ?`),
    // Switching to message requests keeps the DMs you already have as they are (accepted).
    acceptAllDms: db.prepare(`INSERT OR IGNORE INTO dm_requests (group_id, user_id, state)
      SELECT g.id, m.user_id, 'accepted' FROM groups g JOIN members m ON m.group_id = g.id WHERE m.user_id = ? AND g.kind = 'dm'`),
    request: db.prepare('SELECT 1 FROM friend_requests WHERE from_id = ? AND to_id = ?'),
    insertRequest: db.prepare('INSERT OR IGNORE INTO friend_requests (from_id, to_id, created_at) VALUES (?, ?, ?)'),
    dropRequests: db.prepare('DELETE FROM friend_requests WHERE (from_id = ? AND to_id = ?) OR (from_id = ? AND to_id = ?)'),
    insertFriend: db.prepare('INSERT OR IGNORE INTO friends (user_id, friend_id, created_at) VALUES (?, ?, ?)'),
    dropFriends: db.prepare('DELETE FROM friends WHERE (user_id = ? AND friend_id = ?) OR (user_id = ? AND friend_id = ?)'),
    avatar: db.prepare('SELECT a.image, a.type, a.updated_at FROM avatars a JOIN users u ON u.id = a.user_id WHERE u.username = ?'),
    avatarAt: db.prepare('SELECT a.user_id, a.updated_at FROM avatars a JOIN users u ON u.id = a.user_id WHERE u.username = ?'),
    putAvatar: db.prepare(`INSERT INTO avatars (user_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    dropAvatar: db.prepare('DELETE FROM avatars WHERE user_id = ?'),
    banner: db.prepare('SELECT image, type, updated_at FROM banners WHERE user_id = ?'),
    bannerAt: db.prepare('SELECT updated_at FROM banners WHERE user_id = ?'),
    putBanner: db.prepare(`INSERT INTO banners (user_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    dropBanner: db.prepare('DELETE FROM banners WHERE user_id = ?'),
    profileSaves: db.prepare(`SELECT id, created_at, avatar IS NOT NULL AS has_avatar, banner IS NOT NULL AS has_banner, card_style
      FROM profile_saves WHERE user_id = ? ORDER BY created_at DESC`),
    profileSave: db.prepare('SELECT * FROM profile_saves WHERE id = ? AND user_id = ?'),
    // One picture of a saved look, without reading the other.
    profileSaveAvatar: db.prepare('SELECT avatar AS image, avatar_type AS type FROM profile_saves WHERE id = ? AND user_id = ?'),
    profileSaveBanner: db.prepare('SELECT banner AS image, banner_type AS type FROM profile_saves WHERE id = ? AND user_id = ?'),
    profileSaveCount: db.prepare('SELECT COUNT(*) AS n FROM profile_saves WHERE user_id = ?'),
    addProfileSave: db.prepare(`INSERT INTO profile_saves (id, user_id, avatar, avatar_type, banner, banner_type, card_style, created_at)
      SELECT ?, u.id, a.image, a.type, b.image, b.type, COALESCE(u.card_style, 'plain'), ? FROM users u
      LEFT JOIN avatars a ON a.user_id = u.id LEFT JOIN banners b ON b.user_id = u.id WHERE u.id = ?`),
    lookAt: db.prepare('SELECT 1 AS yes FROM profile_saves WHERE user_id = ? AND created_at = ?'),
    putBackAvatar: putBack(db, 'avatars'),
    putBackBanner: putBack(db, 'banners'),
    dropProfileSave: db.prepare('DELETE FROM profile_saves WHERE id = ? AND user_id = ?'),
    lookCycle: db.prepare('SELECT look_cycle_minutes, look_cycle_next, look_cycle_last FROM users WHERE id = ?'),
    setLookCycle: db.prepare('UPDATE users SET look_cycle_minutes = ?, look_cycle_next = ? WHERE id = ?'),
    setLookCycleNext: db.prepare('UPDATE users SET look_cycle_next = ? WHERE id = ?'),
    setLookCycleLast: db.prepare('UPDATE users SET look_cycle_last = ? WHERE id = ?'),
    lookCyclesDue: db.prepare('SELECT id FROM users WHERE look_cycle_minutes IS NOT NULL AND look_cycle_next <= ? LIMIT 200'),
    profileSavesOldestFirst: db.prepare('SELECT id FROM profile_saves WHERE user_id = ? ORDER BY created_at, id'),
    hasOwnAvatar: db.prepare('SELECT 1 AS yes FROM avatars WHERE user_id = ?'),
    profileOf: db.prepare('SELECT id, bio, banner_color, card_style, keep_banner_effect, email, site_admin, app_tester, supporter, developer, badges, created_at FROM users WHERE id = ?'),
    setBadges: db.prepare('UPDATE users SET badges = ? WHERE id = ?'),
    setCardStyle: db.prepare('UPDATE users SET card_style = ?, keep_banner_effect = COALESCE(?, keep_banner_effect) WHERE id = ?'),
    setProfile: db.prepare('UPDATE users SET bio = ?, banner_color = ? WHERE id = ?'),
    setChannels: db.prepare('UPDATE users SET twitch_channel = ?, youtube_channel = ?, show_channels = ? WHERE id = ?'),
    showsChannels: db.prepare('SELECT show_channels AS on_ FROM users WHERE id = ?'),
    setSpotify: db.prepare('UPDATE users SET spotify_token = ?, spotify_name = ? WHERE id = ?'),
    setSpotifyToken: db.prepare('UPDATE users SET spotify_token = ? WHERE id = ?'),
    setShowSpotify: db.prepare('UPDATE users SET show_spotify = ? WHERE id = ?'),
    showsSpotify: db.prepare('SELECT show_spotify AS on_ FROM users WHERE id = ?'),
    settingsOf: db.prepare('SELECT settings FROM users WHERE id = ?'),
    setSettings: db.prepare('UPDATE users SET settings = ? WHERE id = ?'),
    blockedEither: db.prepare('SELECT 1 FROM blocks WHERE (user_id = ? AND blocked_id = ?) OR (user_id = ? AND blocked_id = ?)'),
  };
  const transaction = work => { db.exec('BEGIN'); try { const out = work(); db.exec('COMMIT'); return out; } catch (e) { db.exec('ROLLBACK'); throw e; } };
  const voiceRoom = roomId => 'room_' + roomId;
  const callRoom = chatId => 'call_' + chatId; // a DM's or group chat's call
  // Whether a LiveKit room is this site's: the live and test sites share one LiveKit, so its list has both sites' rooms.
  const ourRoom = name => name.startsWith('room_') ? !!q.room.get(name.slice(5))
    : name.startsWith('call_') ? !!q.group.get(name.slice(5)) : false;
  // Populate once at startup and replace only the changed handle after each successful write.
  // Name fonts the same way: the font each person's name shows in (only people who chose one; see NAME_FONTS).
  const displayNames = new Map();
  const nameFonts = new Map();
  function forgetName(username) {
    displayNames.delete(username);
    nameFonts.delete(username);
  }
  function rememberName(u) {
    if (u.display_name != null) displayNames.set(u.username, u.display_name);
    if (u.name_font != null && NAME_FONTS.includes(u.name_font)) nameFonts.set(u.username, u.name_font);
  }
  for (const u of db.prepare('SELECT username, display_name, name_font FROM users WHERE display_name IS NOT NULL OR name_font IS NOT NULL').iterate()) {
    rememberName(u);
  }
  const nameOfUser = db.prepare('SELECT username, display_name, name_font FROM users WHERE id = ?');
  function refreshName(previous) {
    forgetName(previous.username);
    rememberName(nameOfUser.get(previous.id));
    presenceChanged(previous.id, { renamed: true });
  }
  // Large room updates include the whole directory. Copy only the paths where
  // a name or font changes, without editing data shared by multiple responses.
  const withDisplayNames = value => {
    if (!value || typeof value !== 'object') return value;
    let out;
    if (Array.isArray(value)) {
      for (let i = 0; i < value.length; i++) {
        const item = withDisplayNames(value[i]);
        if (item !== value[i]) (out ??= value.slice())[i] = item;
      }
      return out ?? value;
    }
    const proto = Object.getPrototypeOf(value);
    if (proto !== Object.prototype && proto !== null) return value;
    for (const key of Object.keys(value)) {
      // Only the server's current choices may supply these fields.
      if (key === 'displayName' || key === 'nameFont') {
        out ??= { ...value };
        delete out[key];
      } else if (value[key] && typeof value[key] === 'object') {
        const item = withDisplayNames(value[key]);
        if (item !== value[key]) (out ??= { ...value })[key] = item;
      }
    }
    if (typeof value.username === 'string') {
      const shown = displayNames.get(value.username), font = nameFonts.get(value.username);
      if (shown) (out ??= { ...value }).displayName = shown;
      if (font) (out ??= { ...value }).nameFont = font;
    }
    return out ?? value;
  };
  // A display name (or a server nickname, [what]): any letters, emoji and spaces (not invisible or control
  // characters), up to 32 characters. Empty: none (the name part of the username shows).
  const validDisplayName = (value, what = 'Display names') => {
    const shown = String(value ?? '').replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, c => (c === '\u200d' ? c : ' '))
      .replace(/\s+/gu, ' ').trim();
    if (!shown) return null;
    if ([...shown].length > 32) fail(400, `${what} can be up to 32 characters.`);
    return shown;
  };
  // The name people see in words the server writes (DM titles, welcomes, friend messages): their display name, else
  // the name part of their username.
  const seenName = username => displayNames.get(username) ?? shownName(username);
  // (Only ever given to the person themself, so what they're doing is as they see it.)
  const publicUser = user => ({ id: user.id, username: user.username, ...(user.email && { email: user.email }),
    ...(user.status && { status: user.status }), ...withCustomStatus(user.id), ...withActivity(user.id, user.status, user.id) });

  // ---------- Status ----------
  // Someone is online while their app keeps asking the server for things (it always has a wait open, renewed at least
  // every 25 seconds); a minute without a word and they show as offline. Within that, they show the status they chose:
  // online, idle, do not disturb, or offline (they look offline to everyone else). Apps from before idle only know
  // online, dnd and offline, and show any other status as online.
  const STATUSES = ['online', 'idle', 'dnd', 'offline'];
  const ONLINE_MS = onlineMs;
  const lastSeen = new Map(); // user id → when they last asked for anything
  // People whose app says they've stepped away (no mouse or keyboard for a while, or the app in the background). They
  // show as idle while their chosen status is online; do not disturb and offline stay as they are. Kept in memory
  // (and passed on when the server is updated, see `handover`): it ends when they come back, change their status, or
  // their app goes quiet.
  const away = new Set();
  // Who each person blocked and restricted (user id → Set of user ids), read at the start and kept up to date by
  // the routes below, so member and friend lists can leave out your status for them without another query.
  const blockedSets = new Map(), restrictedSets = new Map();
  const addPair = (map, a, b) => { if (!map.has(a)) map.set(a, new Set()); map.get(a).add(b); };
  // Read again when another copy of the server wrote something: one that takes over in a live update started while people
  // could still block someone at the one before, and would go on showing them as online to whoever they blocked.
  const elsewhere = db.prepare('PRAGMA data_version');
  let settingsAsOf = elsewhere.get().data_version; // the custom statuses, channels and Spotify accounts below: see settingsUpToDate
  let blocksAsOf;
  function blocksUpToDate() {
    const version = elsewhere.get().data_version;
    if (version === blocksAsOf) return;
    const blocks = db.prepare('SELECT user_id, blocked_id FROM blocks').all();
    const restricts = db.prepare('SELECT user_id, restricted_id FROM restricts').all();
    blockedSets.clear();
    restrictedSets.clear();
    for (const r of blocks) addPair(blockedSets, r.user_id, r.blocked_id);
    for (const r of restricts) addPair(restrictedSets, r.user_id, r.restricted_id);
    blocksAsOf = version;
  }
  blocksUpToDate();
  // [userId] restricted [otherId].
  const restricted = (userId, otherId) => restrictedSets.get(userId)?.has(otherId) ?? false;
  // [userId] blocked or restricted [viewerId]: the viewer sees them as offline, with no custom status or activity, and
  // doesn't see them typing or reading in a DM or group chat.
  const hidesFrom = (userId, viewerId) => Boolean(viewerId) && userId !== viewerId
    && (restricted(userId, viewerId) || (blockedSets.get(userId)?.has(viewerId) ?? false));
  const statusOf = (userId, chosen) => {
    if (now() - (lastSeen.get(userId) ?? 0) > ONLINE_MS || chosen === 'offline') return 'offline';
    if (!STATUSES.includes(chosen) || chosen === 'online') return away.has(userId) ? 'idle' : 'online';
    return chosen;
  };
  // Custom statuses by user id (only people who set one), read once at the start and kept up to date as they change,
  // so member and friend lists don't need another query. One past its time reads as none (and is cleared below).
  const customStatuses = new Map();
  // One custom emoji (yours or a server's), written <:name:id>: what a status's emoji may be besides an ordinary one.
  const CUSTOM_EMOJI_TOKEN = /^<:[A-Za-z0-9_]{2,32}:[A-Za-z0-9-]{8,64}>$/;
  for (const u of db.prepare(`SELECT id, custom_status, custom_status_emoji, custom_status_until FROM users
    WHERE custom_status IS NOT NULL OR custom_status_emoji IS NOT NULL`).all()) {
    // One set before the filter (below) with swearing or a slur in it loses its text (the emoji stays).
    let text = u.custom_status;
    if (text && hasProfanity(text)) {
      text = null;
      db.prepare('UPDATE users SET custom_status = NULL WHERE id = ?').run(u.id);
      if (!u.custom_status_emoji) continue;
    }
    customStatuses.set(u.id, { text, emoji: u.custom_status_emoji, until: u.custom_status_until });
  }
  const customStatusOf = userId => {
    const set = customStatuses.get(userId);
    if (!set || (set.until != null && set.until <= now())) return null;
    // A custom emoji (<:name:id>) goes as `customEmoji`, so apps from before show just the text, not the code.
    const custom = set.emoji && CUSTOM_EMOJI_TOKEN.test(set.emoji);
    return { ...(set.text && { text: set.text }), ...(set.emoji && (custom ? { customEmoji: set.emoji } : { emoji: set.emoji })),
      ...(set.until != null && { until: set.until }) };
  };
  // `customStatus` is only there when someone has one; apps from before custom statuses ignore it.
  const withCustomStatus = userId => {
    const custom = customStatusOf(userId);
    return custom ? { customStatus: custom } : {};
  };
  const activities = createGameActivity({ db, now, onlineMs, transaction, changed: id => activityChanged(id) });
  function gameHistory(user, viewer) {
    const own = user.id === viewer;
    if (!own && (user.delete_at != null || user.status === 'offline' || hidesFrom(user.id, viewer) || hidesFrom(viewer, user.id))) return {};
    const games = activities.history(user.id);
    return own || games ? { gameHistory: games } : {};
  }
  const activityOf = (userId, chosen) => {
    const playing = activities.get(userId);
    if (!playing || statusOf(userId, chosen) === 'offline') return null;
    return { kind: playing.kind, name: playing.name, since: playing.since, ...(playing.iconId && { icon: playing.iconId }) };
  };
  // Who's sharing their screen in a call right now ("Streaming now" on their card and under their name in a DM), by
  // user id: their app says so when they start and stop, and again every couple of minutes while it lasts (PUT
  // /api/me/streaming). Kept only in memory, like `activities`; one the app stopped saying (it closed mid-stream
  // while another of their devices keeps them online) lapses after STREAM_MS.
  const streams = new Map();
  const STREAM_MS = streamMs;
  // Where [live] is, for [viewerId] to go and watch: only a call the viewer can get into (a server's voice room
  // they see, a DM or group chat they're in). Null for anyone else: they aren't told about it at all.
  const streamPlace = (live, viewerId) => {
    if (!live || !viewerId) return null;
    if (live.chatId) return q.member.get(live.chatId, viewerId) ? { call: live.chatId } : null;
    const room = q.room.get(live.roomId);
    const group = room && q.group.get(room.group_id);
    const snapshot = {};
    if (!group || !q.member.get(group.id, viewerId) || !seesRoom(room, group, viewerId, snapshot)) return null;
    return { server: group.id, serverName: group.name, room: room.id, roomName: room.name,
      ...(!chat.joinsRoom(room, group, viewerId, snapshot) && { canJoin: false }) };
  };
  const streamingOf = (userId, chosen, viewerId) => {
    const live = streams.get(userId);
    if (!live || now() - live.at > STREAM_MS || statusOf(userId, chosen) === 'offline') return null;
    const place = streamPlace(live, viewerId);
    return place && { since: live.since, ...place };
  };
  // Streams outside Destinova: the Twitch and YouTube channels people linked (PUT /api/me/channels), and which are
  // live now, read from those sites every LIVE_CHECK_MS while the person is online (see live-channels.mjs). Unlike
  // a screen shared here, anyone who sees them sees these: the streams are public. What's live is kept only in memory.
  const STREAM_SITES = ['twitch', 'youtube'];
  const LIVE_CHECK_MS = liveCheckMs;
  // `show`: whether the channels are also on their profile card all the time (their choice, on unless turned off).
  const linked = new Map(); // user id → { twitch, youtube, show } (only people who linked one)
  for (const u of db.prepare(`SELECT id, twitch_channel, youtube_channel, show_channels FROM users
    WHERE twitch_channel IS NOT NULL OR youtube_channel IS NOT NULL`).all()) {
    linked.set(u.id, { twitch: u.twitch_channel, youtube: u.youtube_channel, show: u.show_channels !== 0 });
  }
  // The channels on someone's profile card: [{ on, channel, url }], none when they chose not to show them.
  const shownChannels = userId => {
    const channels = linked.get(userId);
    return channels?.show ? STREAM_SITES.flatMap(on => channels[on] ? [{ on, channel: channels[on], url: channelUrl(on, channels[on]) }] : []) : [];
  };
  const liveState = new Map(); // `${userId}:${platform}` → { at: last checked, fails: in a row, live: null | { url, title, since } }
  const liveOf = (userId, chosen) => {
    const channels = linked.get(userId);
    if (!channels || statusOf(userId, chosen) === 'offline') return [];
    return STREAM_SITES.flatMap(on => {
      const live = channels[on] && liveState.get(`${userId}:${on}`)?.live;
      const picture = live && links.proxied?.(livePicture(on, channels[on], live.url));
      return live ? [{ on, channel: channels[on], ...live, ...(picture && { picture }) }] : [];
    });
  };
  // The stream's picture as the site shows it now (its thumbnail), to fetch through this server like a link card's.
  // The address changes every five minutes, so the copy kept here doesn't stay on an old moment of the stream.
  const livePicture = (on, channel, url) => {
    const moment = Math.floor(now() / 300e3);
    if (on === 'twitch') return `https://static-cdn.jtvnw.net/previews-ttv/live_user_${encodeURIComponent(channel.toLowerCase())}-440x248.jpg?t=${moment}`;
    const id = /[?&]v=([A-Za-z0-9_-]{11})$/.exec(url)?.[1];
    return id ? `https://i.ytimg.com/vi/${id}/maxresdefault_live.jpg?t=${moment}` : null;
  };
  async function checkLive(userId, on) {
    const channel = linked.get(userId)?.[on];
    if (!channel) return;
    const key = `${userId}:${on}`;
    const state = liveState.get(key) ?? { at: 0, fails: 0, live: null };
    state.at = now();
    liveState.set(key, state);
    const found = await liveChannels.check(on, channel).catch(() => null);
    if (linked.get(userId)?.[on] !== channel || liveState.get(key) !== state) return; // unlinked or changed meanwhile
    const before = JSON.stringify(state.live);
    if (!found) {
      if (++state.fails >= 3) state.live = null; // couldn't tell: what was known stays for a few tries
    } else {
      state.fails = 0;
      const clean = text => typeof text === 'string' && text && !hasProfanity(text) ? text : null;
      const title = clean(found.title), game = clean(found.game);
      state.live = found.live && typeof found.url === 'string'
        ? { url: found.url, ...(title && { title }), ...(game && { game }), ...(Number.isFinite(found.since) && { since: found.since }) } : null;
    }
    if (JSON.stringify(state.live) !== before) activityChanged(userId);
  }
  let checkingLive = false;
  setInterval(async () => {
    if (checkingLive) return;
    checkingLive = true;
    try {
      const due = [];
      for (const [userId, channels] of linked) {
        if (now() - (lastSeen.get(userId) ?? 0) > ONLINE_MS || q.userById.get(userId)?.status === 'offline') continue;
        for (const on of STREAM_SITES) {
          if (channels[on] && now() - (liveState.get(`${userId}:${on}`)?.at ?? 0) >= LIVE_CHECK_MS) due.push([userId, on]);
        }
      }
      // Twitch's API answers for all of them in one go; pages are read a few at a time, so a full list doesn't
      // hammer the sites.
      const atOnce = due.filter(([, on]) => on === 'twitch' && liveChannels.twitchApi), pages = due.filter(d => !atOnce.includes(d));
      await Promise.all(atOnce.map(([userId, on]) => checkLive(userId, on)));
      for (let i = 0; i < pages.length; i += 4) await Promise.all(pages.slice(i, i + 4).map(([userId, on]) => checkLive(userId, on)));
    } catch (error) {
      console.error('Live channels:', error);
    } finally {
      checkingLive = false;
    }
  }, liveTickMs).unref();
  // ---------- Listening on Spotify (see spotify.mjs) ----------
  // People who linked their Spotify account, by user id: { refresh, name, show, access, expiresAt, at: last asked,
  // fails, notBefore, playing: what's on (see nowPlayingFrom) or null }. Asked every SPOTIFY_CHECK_MS while they're
  // online and showing it. What's playing is kept only in memory, like `activities`; only the refresh token is kept.
  const SPOTIFY_CHECK_MS = spotifyCheckMs;
  const spotifyLinked = new Map();
  for (const u of db.prepare('SELECT id, spotify_token, spotify_name, show_spotify FROM users WHERE spotify_token IS NOT NULL').all()) {
    const refresh = spotify.open(u.spotify_token);
    if (refresh) spotifyLinked.set(u.id, { refresh, name: u.spotify_name, show: u.show_spotify !== 0, at: 0, fails: 0, notBefore: 0, playing: null });
  }
  // What the Spotify app on someone's computer is playing, as their Windows app read it from its window ("Artist -
  // Song"; PUT /api/me/listening): no keys or Premium needed, but no cover or progress. By user id: { title, artist,
  // started, at }; kept only in memory, and over when the app stops saying it (LISTEN_MS).
  const desktopListening = new Map();
  const LISTEN_MS = 3 * 60e3;
  // Whether [userId] shows what they listen to (their choice, on unless turned off).
  const showsSpotifyFor = userId => spotifyLinked.get(userId)?.show ?? q.showsSpotify.get(userId)?.on_ !== 0;
  // What [userId] is listening to, for others: { title, artist, album, image, url, started, duration, kind }: their
  // linked account's (see below) when it says, else their Spotify app's. A title, artist or album with swearing or
  // slurs in it is left out (the rest still shows).
  const listeningOf = (userId, chosen) => {
    const linkedSpotify = spotifyLinked.get(userId);
    let playing = linkedSpotify?.show && linkedSpotify.playing;
    const fromApp = desktopListening.get(userId);
    if (!playing && fromApp && now() - fromApp.at <= LISTEN_MS) {
      playing = { kind: 'track', title: fromApp.title, ...(fromApp.artist && { artist: fromApp.artist }), started: fromApp.started,
        url: `https://open.spotify.com/search/${encodeURIComponent([fromApp.title, fromApp.artist].filter(Boolean).join(' '))}` };
    }
    if (!playing || statusOf(userId, chosen) === 'offline') return null;
    const { id: _id, ...shown } = playing;
    for (const field of ['title', 'artist', 'album']) {
      if (shown[field] && hasProfanity(shown[field])) {
        delete shown[field];
        if (shown.url?.startsWith('https://open.spotify.com/search/')) delete shown.url; // it has the words in it
      }
    }
    return { on: 'spotify', ...shown };
  };
  // Unlinks [userId]'s Spotify (they asked, or Spotify no longer lets us in: they took the permission back).
  const dropSpotify = userId => {
    const had = spotifyLinked.get(userId);
    spotifyLinked.delete(userId);
    q.setSpotify.run(null, null, userId);
    if (had?.playing && had.show) activityChanged(userId);
  };
  async function checkSpotify(userId) {
    const linkedSpotify = spotifyLinked.get(userId);
    if (!linkedSpotify) return;
    linkedSpotify.at = now();
    const before = linkedSpotify.playing;
    try {
      if (!linkedSpotify.access || now() >= linkedSpotify.expiresAt) {
        const got = await spotify.refresh(linkedSpotify.refresh);
        settingsUpToDate();
        if (spotifyLinked.get(userId) !== linkedSpotify) return; // unlinked meanwhile
        Object.assign(linkedSpotify, { access: got.access, expiresAt: got.expiresAt });
        if (got.refresh && got.refresh !== linkedSpotify.refresh) {
          linkedSpotify.refresh = got.refresh;
          q.setSpotifyToken.run(spotify.seal(got.refresh), userId);
        }
      }
      const playing = await spotify.nowPlaying(linkedSpotify.access);
      if (spotifyLinked.get(userId) !== linkedSpotify) return;
      linkedSpotify.fails = 0;
      // A song carries on (or was moved along a bit): only told again when another starts, or it's paused or played.
      if (playing && before && playing.id === before.id && Math.abs(playing.started - before.started) < 5e3) return;
      linkedSpotify.playing = playing;
    } catch (error) {
      settingsUpToDate(); // linked again at another copy: what Spotify says of the link before doesn't undo that
      if (spotifyLinked.get(userId) !== linkedSpotify) return;
      // The permission was taken back (or the account isn't allowed to use the app any more): unlinked.
      if (error.code === 'invalid_grant') return dropSpotify(userId);
      if (error.status === 401) linkedSpotify.access = null; // a new access token next time
      if (error.status === 429) linkedSpotify.notBefore = now() + Math.min(error.retryAfterMs ?? 60e3, 10 * 60e3);
      if (++linkedSpotify.fails >= 3) linkedSpotify.playing = null; // couldn't tell: what was known stays for a few tries
      if (linkedSpotify.fails === 3) console.error('Spotify:', error.message);
    }
    // Only another song (or play and pause) is told to everyone at once; a jump within a song shows at their next look.
    const after = linkedSpotify.playing;
    if (linkedSpotify.show && (before?.id !== after?.id || Boolean(before) !== Boolean(after))) activityChanged(userId);
  }
  let checkingSpotify = false;
  setInterval(async () => {
    if (checkingSpotify || !spotify.ready) return;
    checkingSpotify = true;
    try {
      const due = [];
      for (const [userId, linkedSpotify] of spotifyLinked) {
        if (!linkedSpotify.show || now() < linkedSpotify.notBefore) continue;
        if (now() - (lastSeen.get(userId) ?? 0) > ONLINE_MS || q.userById.get(userId)?.status === 'offline') {
          if (linkedSpotify.playing) { linkedSpotify.playing = null; activityChanged(userId); }
          continue;
        }
        if (now() - linkedSpotify.at >= SPOTIFY_CHECK_MS) due.push(userId);
      }
      for (let i = 0; i < due.length; i += 8) await Promise.all(due.slice(i, i + 8).map(checkSpotify));
    } catch (error) {
      console.error('Spotify:', error);
    } finally {
      checkingSpotify = false;
    }
  }, spotifyTickMs).unref();
  // `activity` is only there while someone is playing, `streaming` while they share their screen in a call [viewerId]
  // can get into, `live` while a channel they linked is live, `listening` while their Spotify plays; apps from
  // before ignore them. [chosen]: their chosen status, when the caller has it (otherwise read).
  const withActivity = (userId, chosen, viewerId) => {
    if (!activities.get(userId) && !streams.has(userId) && !linked.has(userId) && !spotifyLinked.get(userId)?.playing
      && !desktopListening.has(userId)) return {};
    const status = chosen === undefined ? q.userById.get(userId)?.status : chosen;
    const playing = activityOf(userId, status), streaming = streamingOf(userId, status, viewerId), live = liveOf(userId, status);
    const listening = listeningOf(userId, status);
    return { ...(playing && { activity: playing }), ...(streaming && { streaming }), ...(live.length && { live }),
      ...(listening && { listening }) };
  };
  // ---------- DM streaks ----------
  // Days in a row both people in a DM talked there (wrote or joined its call; see streaks.mjs), read once at the start
  // and kept up to date here. Only the two of them see it, on that DM.
  const dmStreaks = new Map();
  for (const r of db.prepare('SELECT * FROM dm_streaks').all()) {
    dmStreaks.set(r.group_id, { days: r.days, last: r.last, waiting: r.waiting, waitingDay: r.waiting_day });
  }
  const saveDmStreak = db.prepare(`INSERT INTO dm_streaks (group_id, days, last, waiting, waiting_day) VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(group_id) DO UPDATE SET days = excluded.days, last = excluded.last, waiting = excluded.waiting,
    waiting_day = excluded.waiting_day`);
  const dmTalkedToday = (group, userId) => {
    if (group.kind !== 'dm') return;
    const before = dmStreaks.get(group.id) ?? { days: 0, last: null };
    const after = dmTalked(before, userId, dayKey(now()));
    if (after.last === before.last && after.waiting === before.waiting && after.waitingDay === before.waitingDay) return;
    dmStreaks.set(group.id, after);
    saveDmStreak.run(group.id, after.days, after.last, after.waiting, after.waitingDay);
  };
  // `streak` on a DM, only while it shows (3 days or more in a row).
  const withDmStreak = group => {
    const days = group.kind === 'dm' && dmStreaks.has(group.id) ? shownStreak(dmStreaks.get(group.id), dayKey(now())) : 0;
    return days ? { streak: days } : {};
  };
  // [viewerId]: who it's for (see withActivity).
  const withStatus = ({ status, ...member }, viewerId) => hidesFrom(member.id, viewerId) ? { ...member, status: 'offline' }
    : { ...member, status: statusOf(member.id, status), ...withCustomStatus(member.id), ...withActivity(member.id, status, viewerId) };
  // Live bubbles above DMs come from the friends list, which isn't polled outside the Friends page.
  // Remember only the visible sources so songs, games and stream heartbeats don't reload that list.
  const announcedLive = new Map();
  function markLiveFriends(userId) {
    const before = announcedLive.get(userId);
    if (!before && !streams.has(userId) && !linked.has(userId)) return;
    const visible = statusOf(userId, q.userById.get(userId)?.status) !== 'offline';
    const share = visible ? streams.get(userId) : null;
    const sites = visible ? STREAM_SITES.filter(on => linked.get(userId)?.[on] && liveState.get(`${userId}:${on}`)?.live).join(' ') : '';
    const sitesChanged = sites !== (before?.sites ?? '');
    if (!sitesChanged && share?.roomId === before?.share?.roomId && share?.chatId === before?.share?.chatId) return;
    if (share || sites) announcedLive.set(userId, { share, sites });
    else announcedLive.delete(userId);

    // Advance the friends mark before waking the same people for the DM change. A private
    // share starting, moving or ending only affects friends who can see either location.
    for (const { id } of q.friendIds.iterate(userId)) {
      if (hidesFrom(userId, id)) continue;
      if (sitesChanged || streamPlace(share, id) || streamPlace(before?.share, id)) userLives.entry(id).friends = userLives.next();
    }
  }
  // [renamed]: they also have another place in the member lists.
  const presenceChanged = (userId, { renamed = false } = {}) => {
    for (const g of q.presenceServers.all(userId)) groupChanged(g.id, { person: renamed ? null : userId });
    markLiveFriends(userId);
    for (const { id } of q.presencePeople.all({ me: userId })) dmsChanged(null, id);
  };
  // The same for what only shows while they do: their app coming and going, and what they play, listen to and stream.
  // Nobody sees any of it from someone who chose to appear offline, so then nobody is told: the others would load
  // everything again to find it all the same (and it would give away that they're there).
  const activityChanged = userId => {
    if (q.userById.get(userId)?.status !== 'offline') presenceChanged(userId);
  };
  // The custom statuses, channels and Spotify accounts read at the start are read again when another copy of the server
  // wrote something, like the blocks (see `elsewhere`): people can still change them at the one before while the new
  // one is already there. Only who changed something is touched, and what's known just here stays: what's playing, and
  // which channels are live. What's no longer linked or shown is gone at once, and the others are told.
  const settingsNow = db.prepare(`SELECT id, custom_status, custom_status_emoji, custom_status_until, twitch_channel, youtube_channel,
    show_channels, spotify_token, spotify_name, show_spotify FROM users WHERE custom_status IS NOT NULL OR custom_status_emoji IS NOT NULL
    OR twitch_channel IS NOT NULL OR youtube_channel IS NOT NULL OR spotify_token IS NOT NULL`);
  function settingsUpToDate() {
    const version = elsewhere.get().data_version;
    if (version === settingsAsOf) return;
    const people = new Map(settingsNow.all().map(u => [u.id, u]));
    settingsAsOf = version;
    for (const id of new Set([...people.keys(), ...customStatuses.keys(), ...linked.keys(), ...spotifyLinked.keys(), ...desktopListening.keys()])) {
      const u = people.get(id);
      const status = statusChangedTo(id, u), channels = channelsChangedTo(id, u), music = spotifyChangedTo(id, u);
      if (status) presenceChanged(id);
      else if (channels || music) activityChanged(id);
    }
  }
  // Each takes over what [u], someone's row (none: they have nothing set any more), says. Whether that's a change.
  function statusChangedTo(id, u) {
    const had = customStatuses.get(id);
    const emoji = u?.custom_status_emoji ?? null, until = u?.custom_status_until ?? null;
    const same = text => text || emoji ? had && had.text === text && had.emoji === emoji && had.until === until : !had;
    let text = u?.custom_status ?? null;
    if (same(text)) return false;
    if (text && hasProfanity(text)) text = null; // as at the start
    if (same(text)) return false;
    if (text || emoji) customStatuses.set(id, { text, emoji, until });
    else customStatuses.delete(id);
    return true;
  }
  function channelsChangedTo(id, u) {
    const had = linked.get(id);
    const has = u?.twitch_channel || u?.youtube_channel
      ? { twitch: u.twitch_channel, youtube: u.youtube_channel, show: u.show_channels !== 0 } : undefined;
    if (JSON.stringify(has) === JSON.stringify(had)) return false;
    for (const on of STREAM_SITES) if (has?.[on] !== had?.[on]) liveState.delete(`${id}:${on}`); // looked at soon
    if (has) linked.set(id, has);
    else linked.delete(id);
    return true;
  }
  function spotifyChangedTo(id, u) {
    const had = spotifyLinked.get(id), refresh = u?.spotify_token ? spotify.open(u.spotify_token) : null;
    const name = u?.spotify_name ?? null, show = u?.show_spotify !== 0;
    let changed = false;
    if (!refresh) changed = spotifyLinked.delete(id);
    else if (had?.refresh !== refresh) {
      // Another account, or the same one with a new token: then what's playing is still right.
      const playing = show && had?.name === name ? had.playing : null;
      spotifyLinked.set(id, { refresh, name, show, at: 0, fails: 0, notBefore: 0, playing });
      changed = true;
    } else if (had.show !== show) {
      Object.assign(had, { show, at: 0, ...(!show && { playing: null }) });
      changed = true;
    }
    if (desktopListening.has(id) && !showsSpotifyFor(id)) changed = desktopListening.delete(id);
    return changed;
  }
  // Sign-outs can affect one device, all devices, or all except the current one.
  function clearSignedOutActivity(id) {
    const revoked = item => item && !q.session.get(item.session, sessionCutoff());
    const stream = revoked(streams.get(id)) && streams.delete(id);
    const music = revoked(desktopListening.get(id)) && desktopListening.delete(id);
    if (revoked(activities.get(id))) activities.stop(id);
    else if (stream || music) activityChanged(id);
  }
  // Who's online, for the copy of the server that takes over from this one, and from the one before (see presence.mjs).
  const handover = presenceNote({ db, now, onlineMs: ONLINE_MS, lastSeen, away });
  // Someone whose app stopped asking (closed, lost connection) shows as offline after a minute: tell the others then.
  const wentAway = new Set();
  setInterval(() => {
    activities.sweep();
    for (const [userId, at] of lastSeen) {
      if (now() - at <= ONLINE_MS) wentAway.delete(userId);
      else if (!wentAway.has(userId)) {
        wentAway.add(userId); away.delete(userId); streams.delete(userId); desktopListening.delete(userId);
        for (const on of STREAM_SITES) liveState.delete(`${userId}:${on}`); // looked at afresh when they're back
        // (One from a note who chose to appear offline before ever coming here is still shown to the others as online.)
        if (handover.changedSince(userId, q.userById.get(userId)?.status)) presenceChanged(userId);
        else activityChanged(userId);
        handover.forget(userId);
      }
      // Away for long and already told: forgotten (no entry reads the same, as offline), so the map doesn't grow forever.
      else if (now() - at > 10 * ONLINE_MS) { lastSeen.delete(userId); wentAway.delete(userId); }
    }
    // Songs their app stopped saying: over too.
    for (const [userId, music] of desktopListening) {
      if (now() - music.at > LISTEN_MS) { desktopListening.delete(userId); activityChanged(userId); }
    }
    // Streams their app stopped saying: over, and the people who see them told.
    for (const [userId, live] of streams) {
      if (now() - live.at > STREAM_MS) { streams.delete(userId); activityChanged(userId); }
    }
    // Custom statuses whose time is up: cleared, and the people who see them told. (Not one replaced at another copy.)
    settingsUpToDate();
    for (const [userId, set] of customStatuses) {
      if (set.until != null && set.until <= now()) {
        customStatuses.delete(userId);
        q.setCustomStatus.run(null, null, null, userId);
        presenceChanged(userId);
      }
    }
    for (const userId of handover.awayOver()) activityChanged(userId);
    handover.save();
  }, 15e3).unref();
  // Online and voice over time, and who uses Destinova each day, for the growth charts in Statistics (see growth.mjs).
  const growth = createGrowth({ db, now, tickMs: growthTickMs,
    online: () => { let n = 0; for (const at of lastSeen.values()) if (now() - at <= ONLINE_MS) n++; return n; },
    inVoice: async () => await liveKit?.inVoice?.(ourRoom) ?? null });
  // Each server's own dashboard: joins and leaves, moderation, messages and voice (see dashboard.mjs).
  const dashboard = createDashboard({ db, now });
  // Someone ([chosen]: the status they chose) asked for something.
  function seen(userId, chosen) {
    growth.seen(userId);
    blocksUpToDate();
    settingsUpToDate();
    if (!lastSeen.has(userId)) for (const id of handover.read()) activityChanged(id);
    const was = lastSeen.get(userId);
    lastSeen.set(userId, now());
    if (handover.changedSince(userId, chosen)) presenceChanged(userId);
    else if (was === undefined || now() - was > ONLINE_MS) activityChanged(userId);
  }

  function startSession(userId) {
    const token = randomBytes(32).toString('base64url');
    q.insertSession.run(hashToken(token), userId, now(), now());
    return token;
  }

  const route = handler => async (req, res, next) => {
    try { res.json(await handler(req, res) ?? { ok: true }); } catch (error) { next(error); }
  };

  // ---------- How much one account can ask ----------
  // The apps stay far below all of these; a script calling the API as fast as it can runs into them. First everything
  // an account asks (and everything that changes something), then a limit of its own for each route that writes for
  // others to see or makes the server work: each call there wakes everyone looking at that server or chat, writes a
  // line in the audit log, or asks LiveKit something. Routes with a limiter of their own (sending, uploads, sign-in)
  // keep it as well. Checked right after the sign-in, before any upload is read.
  const mine = req => req.user.id;
  const each = (limit, windowMs) => limiter(Math.round(limit * loose), windowMs, mine);
  const everything = each(3000, 60e3);
  const changes = each(240, 60e3);
  const pieceBudget = each(30000, 60e3);
  const manage = each(300, 600e3); // setting a server up: channels, rooms, roles, settings (one budget for all of them)
  const moderate = each(40, 60e3); // kick, ban, mute, move, disconnect
  const voiceMoves = each(40, 60e3);
  const callMoves = each(20, 60e3);
  const membership = each(30, 3600e3);
  const friendMoves = each(120, 3600e3);
  const edits = each(40, 60e3);
  const searches = each(20, 10e3);
  const budgets = new Map(Object.entries({
    'PATCH /api/groups/:groupId': manage, 'POST /api/groups/:groupId/invite': manage, 'PATCH /api/groups/:groupId/settings': manage,
    'PUT /api/groups/:groupId/onboarding': manage, 'PUT /api/groups/:groupId/platform-roles': manage,
    'POST /api/groups/:groupId/channels': manage, 'PUT /api/groups/:groupId/channels/order': manage,
    'PATCH /api/channels/:channelId': manage, 'DELETE /api/channels/:channelId': manage,
    'POST /api/groups/:groupId/rooms': manage, 'PUT /api/groups/:groupId/rooms/order': manage,
    'PATCH /api/rooms/:roomId': manage, 'DELETE /api/rooms/:roomId': manage,
    'POST /api/groups/:groupId/categories': manage, 'PATCH /api/categories/:categoryId': manage,
    'DELETE /api/categories/:categoryId': manage, 'PUT /api/groups/:groupId/layout': manage,
    'POST /api/groups/:groupId/roles': manage, 'PATCH /api/roles/:roleId': manage, 'DELETE /api/roles/:roleId': manage,
    'DELETE /api/roles/:roleId/icon': manage, 'PUT /api/groups/:groupId/roles/order': manage,
    'PUT /api/groups/:groupId/members/:userId/roles': manage, 'PUT /api/roles/:roleId/members': manage,
    'PATCH /api/emojis/:emojiId': manage, 'DELETE /api/emojis/:emojiId': manage,
    'DELETE /api/groups/:groupId/icon': manage, 'DELETE /api/groups/:groupId/banner': manage,
    'DELETE /api/groups/:groupId/levels': manage, 'PATCH /api/sounds/:soundId': manage, 'DELETE /api/sounds/:soundId': manage,
    'PUT /api/channels/:channelId/ticket-settings': manage, 'PUT /api/channels/:channelId/guess-settings': manage,
    'POST /api/channels/:channelId/creator-alerts': manage, 'PUT /api/channels/:channelId/creator-alerts/:alertId': manage,
    'DELETE /api/channels/:channelId/creator-alerts/:alertId': manage,
    'DELETE /api/groups/:groupId/bans/:userId': manage, 'PATCH /api/dms/:chatId': manage,
    'DELETE /api/groups/:groupId/members/:userId': moderate, 'POST /api/groups/:groupId/members/:userId/mute': moderate,
    'DELETE /api/groups/:groupId/members/:userId/mute': moderate, 'POST /api/groups/:groupId/members/:userId/disconnect': moderate,
    'POST /api/groups/:groupId/members/:userId/move': moderate, 'POST /api/dms/:chatId/members/:userId/disconnect': moderate,
    'POST /api/dms/:chatId/members': moderate, 'DELETE /api/dms/:chatId/members/:userId': moderate,
    'POST /api/channels/:channelId/clear': each(10, 60e3),
    'POST /api/groups': each(10, 3600e3), 'DELETE /api/groups/:groupId': each(10, 3600e3),
    'POST /api/groups/:groupId/members': membership, 'POST /api/groups/:groupId/leave': membership,
    'POST /api/groups/:groupId/onboarding': membership,
    'POST /api/friends/:userId/accept': friendMoves, 'DELETE /api/friends/:userId': friendMoves, 'POST /api/me/friend-link': each(20, 3600e3),
    'POST /api/dms/:chatId/close': friendMoves, 'POST /api/dms/:chatId/reopen': friendMoves, 'POST /api/dms/:chatId/delete': friendMoves,
    'POST /api/dms/:chatId/request': friendMoves,
    'POST /api/rooms/:roomId/token': voiceMoves, 'POST /api/voice/leave': voiceMoves, 'POST /api/rooms/:roomId/left': voiceMoves,
    'POST /api/rooms/:roomId/joined': voiceMoves, 'POST /api/rooms/:roomId/stay': each(120, 60e3),
    'POST /api/rooms/:roomId/soundboard': each(30, 60e3),
    'POST /api/dms/:chatId/call/token': callMoves, 'POST /api/dms/:chatId/call/joined': callMoves,
    'POST /api/dms/:chatId/call/left': callMoves, 'POST /api/dms/:chatId/call/decline': callMoves,
    'POST /api/phone-link': each(300, 60e3), 'POST /api/phone-link/left': each(30, 60e3),
    'POST /api/messages/:messageId/pin': each(10, 60e3), 'POST /api/messages/:messageId/react': each(30, 10e3),
    'POST /api/channels/:channelId/typing': each(20, 10e3), 'POST /api/channels/:channelId/read': each(120, 60e3),
    'POST /api/channels/:channelId/unread': each(30, 60e3),
    'POST /api/read-all': each(12, 60e3), 'PUT /api/channels/:channelId/follow': each(30, 60e3),
    'PATCH /api/messages/:messageId': edits, 'DELETE /api/messages/:messageId': each(60, 60e3),
    'PUT /api/messages/:messageId/vote': edits, 'POST /api/messages/:messageId/poll/end': edits,
    'POST /api/channels/:channelId/tickets': each(10, 600e3), 'POST /api/tickets/:ticketId/replies': each(30, 60e3),
    'PATCH /api/tickets/:ticketId': edits, 'DELETE /api/tickets/:ticketId': edits, 'DELETE /api/guess-clips/:clipId': edits,
    'GET /api/channels/:channelId/search': searches, 'GET /api/groups/:groupId/search': searches,
    'POST /api/uploads': each(60, 60e3),
    'POST /api/reports/:reportId/picture': each(10, 3600e3),
    'DELETE /api/me/spotify': each(30, 600e3), 'DELETE /api/me/avatar': each(30, 600e3), 'DELETE /api/me/banner': each(30, 600e3),
    'DELETE /api/me/profile-saves/:id': each(60, 600e3), 'POST /api/me/export': each(10, 3600e3),
  }));
  // Requests that wait for something to change (every one has a `mark`, or is /api/live): how many one account holds open at once.
  // An app holds a handful; without a cap, one account could hold thousands of connections open.
  const MAX_WAITS = Math.round(40 * loose);
  const waits = new Map(); // user id → how many are open
  function overBudget(req, res) {
    const check = limit => { let refused; limit(req, res, error => { refused = error; }); return refused; };
    const path = typeof req.route?.path === 'string' ? req.route.path : null;
    // Pictures and uploads in pieces of a few KB (see pieces.mjs) are many small requests: a budget of their own.
    // HEAD runs the GET handler, so it counts as one.
    const method = req.method === 'HEAD' ? 'GET' : req.method;
    const piece = (method === 'GET' && Boolean(req.headers.range)) || path === '/api/uploads/:id';
    let refused = check(piece ? pieceBudget : everything);
    // (Away and back has its own limit: apps out there say it again at every key press once it's been refused, and
    // that mustn't use up what's left for sending messages. Asking whose pictures changed changes nothing, and has a
    // limit of its own too.)
    if (!refused && !piece && method !== 'GET' && path !== '/api/me/away' && path !== '/api/avatars/versions') refused = check(changes);
    const own = !refused && path && budgets.get(`${method} ${path}`);
    if (own) refused = check(own);
    if (!refused && method === 'GET' && (req.query?.mark != null || path === '/api/live')) {
      const id = req.user.id;
      const open = waits.get(id) ?? 0;
      if (open >= MAX_WAITS) return new ApiError(429, 'Too many attempts. Wait a minute and try again.');
      waits.set(id, open + 1);
      res.once('close', () => {
        const left = (waits.get(id) ?? 1) - 1;
        if (left > 0) waits.set(id, left); else waits.delete(id);
      });
    }
    return refused;
  }

  // Build 2255 sends its build on JSON requests only. Allow its media
  // subrequests to inherit it briefly from the same authenticated session.
  const comMediaSessions = new Map();
  function auth(req, res, next) {
    // Keep private media cache hits within one sign-in on shared browsers.
    res.vary('Authorization');
    const token = /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1];
    const tokenHash = token && hashToken(token);
    const session = tokenHash && q.session.get(tokenHash, sessionCutoff());
    if (!session) return next(new ApiError(401, 'Please sign in again.'));
    const user = q.userById.get(session.user_id);
    // A closed account (deleted, within its 7 days) has no sign-ins; one made just before it was closed doesn't work.
    if (!user || user.delete_at != null) return next(new ApiError(401, 'Please sign in again.'));
    const suspended = moderation.suspension(user);
    if (suspended) return next(new ApiError(401, suspended));
    if (now() - session.used_at > 3600e3) q.touchSession.run(now(), tokenHash);
    if (requireAdminFactor && moderation.isAdmin(user) && !factors.enabled(user.id)
        && !/^\/api\/(?:me(?:\/(?:2fa(?:\/(?:start|confirm))?|keys|chat-keys))?|logout)\/?$/i.test(req.path)) {
      return next(new ApiError(403, 'Set up two-factor authentication in Settings → Privacy & Security to continue as an admin.'));
    }
    req.user = user;
    req.tokenHash = tokenHash;
    // Held update posts (releases.mjs) are shown to the owners, admins and people listed for their platform.
    const asking = viewer.getStore();
    if (asking) {
      asking.insider = platform => releases.insider(user, platform);
      asking.userId = user.id;
      if (com && asking.build === 2255) {
        comMediaSessions.set(tokenHash, now() + 120_000);
        if (comMediaSessions.size > 4096) comMediaSessions.delete(comMediaSessions.keys().next().value);
      } else if (com && !req.get('x-app-build') && comMediaSessions.get(tokenHash) > now()
          && /^\/api\/(pictures\/[^/]+(?:\/poster)?|channels\/[^/]+\/(pictures|videos|files|voice))$/.test(req.path)) {
        asking.build = 2255;
      } else if (com && req.get('x-app-build')) comMediaSessions.delete(tokenHash);
    }
    const over = overBudget(req, res);
    if (over) return next(over);
    req.activityRun = req.get('x-activity-run')?.slice(0, 12); // absent on older desktops
    activities.seen(user.id, tokenHash, req.activityRun);
    seen(user.id, user.status);
    notePlatform(user.id, platformOf(req), appBuildOf(req));
    next();
  }

  pieces.routes(app, { auth, route, fail, limiter });
  // iPhone push notifications (see push.mjs); `apns` sends them to Apple (off without the APNS_ settings).
  const push = createPush({ db, now, sessionCutoff, sender: apns, fcm, fail });
  push.routes(app, { auth, route, limiter });

  // ---------- Which apps people use (platform roles) ----------
  // Each app says which it is (x-platform). Older Windows and Android apps don't; a browser is known by its user agent.
  // A site admin can turn on platform roles in a server: Windows, Android, iOS and Browser, each given automatically
  // to everyone there who has used that app, and only a site admin's @Android (etc.) pings them.
  const PLATFORMS = [['windows', 'Windows', 0x3b82f6], ['android', 'Android', 0x22c55e], ['ios', 'iOS', 0x8b5cf6],
    ['browser', 'Browser', 0xf59e0b]];
  const platformOf = req => {
    const said = String(req.get('x-platform') ?? '').toLowerCase();
    if (said === 'windows' || said === 'android' || said === 'ios') return said;
    if (said === 'web' || said === 'browser' || /^Mozilla\//.test(req.get('user-agent') ?? '')) return 'browser';
    return null;
  };
  const pq = {
    has: db.prepare('SELECT 1 FROM user_platforms WHERE user_id = ? AND platform = ?'),
    note: db.prepare(`INSERT INTO user_platforms (user_id, platform, last_at, build, version, store) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(user_id, platform) DO UPDATE SET last_at = excluded.last_at,
        build = coalesce(excluded.build, build), version = coalesce(excluded.version, version),
        store = coalesce(excluded.store, store)`),
    apps: db.prepare('SELECT platform, last_at, build, version FROM user_platforms WHERE user_id = ? ORDER BY last_at DESC'),
    // A new platform affects one member only. A new role still needs a full backfill.
    grantPlatform: db.prepare(`INSERT OR IGNORE INTO member_roles (role_id, group_id, user_id)
      SELECT r.id, r.group_id, m.user_id FROM members m JOIN roles r ON r.group_id = m.group_id
      WHERE m.user_id = ? AND r.platform = ? RETURNING group_id`),
    grantMember: db.prepare(`INSERT OR IGNORE INTO member_roles (role_id, group_id, user_id)
      SELECT r.id, r.group_id, p.user_id FROM roles r JOIN user_platforms p ON p.platform = r.platform
      WHERE r.group_id = ? AND p.user_id = ?`),
    roles: db.prepare('SELECT * FROM roles WHERE group_id = ? AND platform IS NOT NULL'),
    fill: db.prepare(`INSERT OR IGNORE INTO member_roles (role_id, group_id, user_id) SELECT ?, m.group_id, m.user_id
      FROM members m JOIN user_platforms p ON p.user_id = m.user_id AND p.platform = ? WHERE m.group_id = ?`),
    inRole: db.prepare('SELECT user_id FROM member_roles WHERE role_id = ?'),
    setPlatform: db.prepare('UPDATE roles SET platform = ? WHERE id = ?'),
    counts: db.prepare(`SELECT platform, COUNT(*) AS n FROM user_platforms WHERE user_id != 'deleted' GROUP BY platform`),
    // Per app and where it came from: everyone, and who used it since a time.
    byStore: db.prepare(`SELECT platform, store, COUNT(*) AS n, SUM(last_at >= ?) AS recent FROM user_platforms
      WHERE user_id != 'deleted' GROUP BY platform, store`),
    people: db.prepare(`SELECT u.username, p.platform, p.last_at FROM user_platforms p JOIN users u ON u.id = p.user_id
      ORDER BY u.username COLLATE NOCASE, p.platform`),
  };
  // Apps before 0.1.1 don't say which they are, so people still on one aren't known yet. What the server already knows
  // counts too: Android crash reports, and the platform a ticket was opened from.
  {
    const known = db.prepare(`INSERT OR IGNORE INTO user_platforms (user_id, platform, last_at)
      SELECT user_id, 'android', MAX(created_at) FROM crash_reports WHERE platform = 'android' AND user_id IS NOT NULL GROUP BY user_id
      UNION ALL
      SELECT user_id, lower(platform), MAX(created_at) FROM tickets WHERE lower(platform) IN ('android', 'windows', 'ios') GROUP BY user_id, lower(platform)`)
      .run().changes;
    if (known) for (const { group_id } of db.prepare('SELECT DISTINCT group_id FROM roles WHERE platform IS NOT NULL').all()) syncPlatformRoles(group_id);
  }
  // The app's build (x-app-build, the run number; 0 or missing for a build made by hand) and version name
  // (x-app-version, e.g. 0.1.16 or 0.1.17-test.640; only newer apps send it), for the admins' look at who is on what.
  const appBuildOf = req => {
    const build = Number.parseInt(String(req.get('x-app-build') ?? ''), 10);
    const version = String(req.get('x-app-version') ?? '').trim().slice(0, 40);
    const store = String(req.get('x-app-store') ?? '').toLowerCase();
    return { build: build > 0 ? build : null, version: /^[\w.+-]+$/.test(version) ? version : null,
      store: ['microsoft', 'google', 'apple', 'none'].includes(store) ? store : null };
  };
  const platformWritten = new Map(); // `user:platform` → { at, build, version, store } last written (once an hour, or on a new build)
  function notePlatform(userId, platform, { build = null, version = null, store = null } = {}) {
    if (!platform) return;
    const key = `${userId}:${platform}`;
    const at = now();
    const last = platformWritten.get(key);
    if (last && at - last.at < 3600e3 && last.build === build && last.version === version && last.store === store) return;
    // Keep write order so we only visit expired entries and the first fresh one.
    for (const [id, entry] of platformWritten) {
      if (at - entry.at < 3600e3) break;
      platformWritten.delete(id);
    }
    platformWritten.delete(key);
    platformWritten.set(key, { at, build, version, store });
    const first = !pq.has.get(userId, platform);
    pq.note.run(userId, platform, now(), build, version, store);
    if (!first) return;
    for (const { group_id } of pq.grantPlatform.all(userId, platform)) groupChanged(group_id);
  }
  /// Gives each platform role of the server to everyone in it who uses that app (it's never taken away).
  function syncPlatformRoles(groupId) {
    for (const role of pq.roles.all(groupId)) pq.fill.run(role.id, role.platform, groupId);
  }
  // ---------- Role, @everyone and @here mentions ----------
  // @RoleName pings everyone in that role, if the role lets anyone mention it (mentionable, on by default). @everyone
  // pings everyone in the server and @here everyone in it who's online (not offline): both, and roles that don't let
  // anyone mention them, only for those with the mention_everyone permission (the owner, admins, and roles given it),
  // or everyone when the server allows it for all (Server settings, everyoneMentions, off by default). Platform roles
  // are still pinged only by a site admin. Who can't see the channel isn't pinged (see chat.mjs).
  const mentionQ = {
    everyone: db.prepare('SELECT user_id AS id FROM members WHERE group_id = ?'),
    here: db.prepare('SELECT u.id, u.status FROM members m JOIN users u ON u.id = m.user_id WHERE m.group_id = ?'),
    roles: db.prepare('SELECT id, name, platform, mentionable FROM roles WHERE group_id = ?'),
    everyoneOn: db.prepare('SELECT everyone_mentions FROM server_settings WHERE group_id = ?'),
  };
  const escapeRegExp = value => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const mentioned = (words, name) => new RegExp(`(?<![\\w@])@${escapeRegExp(name)}(?![\\w])`, 'i').test(words);
  /// Whether someone may use @everyone and @here, and mention roles that don't let just anyone.
  function canMentionEveryone(group, userId) {
    return powers(group, userId).perms.has('mention_everyone') || Boolean(mentionQ.everyoneOn.get(group.id)?.everyone_mentions);
  }
  /// Who a message pings through the roles it @mentions and @everyone / @here.
  function rolePings(group, sender, words) {
    words = String(words ?? '');
    if (group.kind !== 'server' || !words.includes('@')) return [];
    const all = canMentionEveryone(group, sender.id);
    const ids = new Set();
    if (all && (mentioned(words, 'everyone') || mentioned(words, 'here'))) {
      const here = !mentioned(words, 'everyone');
      for (const m of (here ? mentionQ.here : mentionQ.everyone).all(group.id)) if (!here || statusOf(m.id, m.status) !== 'offline') ids.add(m.id);
      return [...ids];
    }
    const admin = moderation.isAdmin(sender);
    // Longest names first, so @Mods Team isn't also read as @Mods (when both are roles).
    const roles = mentionQ.roles.all(group.id).sort((a, b) => b.name.length - a.name.length);
    let rest = words;
    for (const role of roles) {
      if (!mentioned(rest, role.name)) continue;
      rest = rest.replace(new RegExp(`(?<![\\w@])@${escapeRegExp(role.name)}(?![\\w])`, 'gi'), ' ');
      if (role.platform ? !admin : !(all || role.mentionable !== 0)) continue;
      for (const { user_id } of pq.inRole.all(role.id)) ids.add(user_id);
    }
    return [...ids];
  }

  // The text channels of servers, DMs and group chats: any of them you're in.
  // Videos sent in chats, kept as files (see media.mjs).
  const media = createMedia({ db, fail, now, compress: compressVideos,
    dir: mediaDir ?? `${tmpdir()}/destinova-media-${randomBytes(6).toString('hex')}` });
  // Clearing out files no message uses, and moving videos from before out of the database (not in tests).
  if (mediaDir) media.start();
  const outbound = createOutboundGuard({
    db, now, transaction, fail, guests,
    active: (id, hash) => q.session.get(hash, sessionCutoff())?.user_id === id,
    revoke: id => {
      q.deleteSessionsOf.run(id);
      clearSignedOutActivity(id);
    },
    report: data => moderation.addReport(data),
  });
  // A build belongs to this request, not the account or other recipients
  // whose permissions we happen to evaluate during the same request.
  let com = null;
  function comLimited(groupId, userId) {
    if (!com) return false;
    const asking = viewer.getStore();
    if (asking?.userId !== userId) return false;
    if (com.limited(groupId, asking.build)) return true;
    // Live: the COM server is behind its feature switch; its owner always has it. Test has no switch.
    if (accountsFrom || groupId !== com.groupId()) return false;
    if (q.group.get(groupId)?.owner_id === userId) return false;
    const user = q.userById.get(userId);
    return !user || !features.on(user).includes(COM_FEATURE);
  }
  const copies = createCopies({ db, now });
  const chat = createChat({ copies, comLimited, outbound, db, fail, text, now, transaction, messagesPer10s, memberGroup: (...a) => memberOfAny(...a),
    activeUser: id => { const user = q.userById.get(id); return Boolean(user) && !moderation.suspension(user); },
    canJoinTeam: (room, id) => com?.canJoin(room, id) ?? false,
    comStaff: id => com?.isStaff(id) ?? false,
    copsPlayer: cops.lookUp ? name => cops.lookUp(name) : null,
    allowedGroup: (...a) => allowedGroup(...a), can: (group, userId, permission) => powers(group, userId).perms.has(permission),
    listGrants,
    titleOf: (...a) => chatTitle(...a), onDmActivity: (...a) => dmsChanged(...a), onRead: (group, userId, session) => pushRead([group], userId, session), onPing: ids => pinged(ids), groupChanged: id => groupChanged(id),
    keyVersion: (groupId, version) => Boolean(kq.version.get(groupId, version)),
    checkPicture: (...a) => moderation.checkPicture(...a),
    checkVideo: (...a) => moderation.checkVideo(...a),
    mutedUntil: (...a) => mutedUntil(...a),
    onBlockedWord: (...a) => wordFilterStrike(...a),
    updateNotes,
    updateHeld: notes => releases.notesHeld(notes),
    isAdmin: user => moderation.isAdmin(user),
    isOwner: user => moderation.isOwner(user),
    customEmoji: (...a) => usableEmoji(...a),
    rolePings: (...a) => rolePings(...a),
    linkLimits: (...a) => linkLimits(...a),
    onServerMessage: (...a) => earnXp(...a), onTalk: (userId, group) => dmTalkedToday(group, userId), media,
    onMessage: info => pushMessage(info), hiddenFrom: (...a) => hidesFrom(...a) });

  // Reports, the admins' moderation queue, suspensions and the picture check (see moderation.mjs).
  // A child-safety report's videos are kept beside the media folder (DATA_DIR/media-evidence), out of its clean-up.
  const shopLaunch = createShopLaunch({ db, now: shopOptions.now ?? now,
    envEveryone: shopOptions.everyone === true && shopOptions.enabled === true });
  const moderation = createModeration({ db, now, fail, text, mail, adminEmails, contactEmail: legal.email ?? '', scanner,
    // Normal enrollment is independent of the shop. Retain the legacy cutoff for explicitly configured servers.
    testersBefore: () => testersBefore == null ? features.testersBefore()
      : Math.min(testersBefore, shopLaunch.at() ?? Number.MAX_SAFE_INTEGER),
    mediaDir: media.dir, evidenceDir: `${media.dir}-evidence`, canSee: (...a) => chat.canView(...a),
    // Out of every call at once, and their open apps ask again now (and are signed out): the pass for a call would
    // otherwise keep them talking in it until then, or for hours with an app that doesn't ask.
    suspended: userId => {
      clearSignedOutActivity(userId);
      settingsChanged(userId);
      void Promise.all([...q.groupsOf.all(userId).flatMap(g => q.rooms.all(g.id)).map(room => voiceRoom(room.id)),
        ...q.chatsOf.all(userId).map(c => callRoom(c.id))].map(name => liveKit.removeParticipant(name, userId))).catch(() => {});
    } });

  // The owners hear when the disk or this month's traffic is getting full (see size-alerts.mjs): on the live site.
  if (sizeAlerts && machine?.snapshot) {
    createSizeAlerts({
      db, machine,
      ownerIds: () => adminEmails.map(email => db.prepare('SELECT id FROM users WHERE email = ? COLLATE NOCASE').get(email)?.id).filter(Boolean),
      push: (userIds, alert) => push.tell(userIds.map(userId => ({ userId, kind: 'alert', title: alert.title, body: alert.body, target: 'admin:size' }))),
      email: alert => {
        if (!mail.ready || !adminEmails.length) return;
        mail.send({ to: adminEmails.join(', '), subject: `Destinova: ${alert.title}`, text: `${alert.body}\n\nThe numbers are in Destinova → Statistics.` })
          .catch(error => console.error('Size alert email failed:', error.message));
      },
    });
  }

  // The app review accounts (Apple, Google, Microsoft; see review-account.mjs).
  const isReviewer = user => /@review\.invalid$/i.test(String(user?.email ?? ''));
  // The shop (see shop.mjs): hidden from all but Destinova's admins until it's launched; never for the app review accounts.
  const shop = createShop({ db, now, fail, isAdmin: moderation.isAdmin, isOwner: moderation.isOwner, isTester: moderation.isTester,
    isReviewer, ...shopOptions, launch: shopLaunch, countTesters: moderation.countTesters,
    // The beta testers' free cards (see shop.mjs) are behind a feature switch (`features`, made just below).
    stripeOn: user => features.on(user).includes(STRIPE_CHECKOUT),
    supporterOn: user => features.on(user).includes(SUPPORTER_SUBSCRIPTION),
    betaOn: user => features.on(user).includes(BETA_FEATURE) });
  shop.routes(app, { auth, route, limiter, transaction });

  // Feature switches (see features.mjs): new features for the owners, admins and chosen people until an owner turns
  // them on for everyone. The app review accounts only get the ones on for everyone.
  const features = createFeatures({ db, now, fail, isAdmin: moderation.isAdmin, isOwner: moderation.isOwner,
    isReviewer, userByName: input => userByName(db, fail, input), features: featureList, transaction,
    releaseReady: user => {
      // Require a public release record, never a test build. The owner confirms external store availability.
      const platforms = releases.state(user).platforms;
      const published = version => Number(/^0\.1\.(\d+)$/.exec(version)?.[1]) >= 41;
      return !platforms.some(p => p.build?.name === '0.1.41' || (p.notes?.held && p.notes.version === '0.1.41'))
        && platforms.some(p => published(p.released?.name) || (!p.notes?.held && published(p.notes?.version)));
    } });
  features.routes(app, { auth, route, limiter });

  // Held releases (see releases.mjs): a live release's app updates and update posts reach only the owners, admins and
  // chosen people until an owner greenlights it. latest.json on disk is what everyone had before (read again when the
  // file changes); held-apps.json (next to the server) the newest live builds.
  let diskManifest = { at: -1, json: null };
  const latestFile = webDir ? join(webDir, 'downloads', 'latest.json') : null;
  const staticManifest = () => {
    if (!latestFile) return null;
    let at;
    try { at = statSync(latestFile).mtimeMs; } catch { return null; }
    if (at !== diskManifest.at) {
      let json = null;
      try { json = JSON.parse(readFileSync(latestFile, 'utf8')); } catch {}
      diskManifest = { at, json };
    }
    return diskManifest.json;
  };
  const releases = createReleases({ db, now, fail, isAdmin: moderation.isAdmin, isOwner: moderation.isOwner, isReviewer,
    userByName: input => userByName(db, fail, input), heldApps, updateNotes: () => (typeof updateNotes === 'function' ? updateNotes() : updateNotes),
    staticManifest, onGreenlight: platform => chat.releaseHeldUpdates(platform) });
  releases.routes(app, { auth, route, limiter });
  // Who is asking, if they send a sign-in (the apps' update check, see app/lib/updater.dart); null otherwise or if it
  // isn't a valid one. Never fails: the answer is then what everyone gets.
  function signedInOrNull(req) {
    const token = /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1];
    const session = token && q.session.get(hashToken(token), sessionCutoff());
    const user = session && q.userById.get(session.user_id);
    return user && user.delete_at == null && !moderation.suspension(user) ? user : null;
  }

  function memberOfAny(req, groupId) {
    const group = q.group.get(groupId);
    if (!group || !q.member.get(group.id, req.user.id)) fail(404, 'That conversation was not found.');
    return group;
  }
  // A server you're in. The one who created it is its owner; roles can let others manage parts of it (see Permissions).
  function memberGroup(req, groupId = req.params.groupId) {
    const group = q.group.get(groupId);
    if (!group || group.kind !== 'server' || !q.member.get(group.id, req.user.id)) fail(404, 'That server was not found.');
    return group;
  }
  function ownedGroup(req, groupId) {
    const group = memberGroup(req, groupId);
    if (group.owner_id !== req.user.id) fail(403, 'Only the server’s owner can do that.');
    return group;
  }

  // ---------- Permissions ----------
  // A role can let its members do some of what the owner can. Admin is all of them. Someone's place is their highest
  // role (the owner is above everyone): you can only kick, ban, disconnect or manage the roles of people below you, and
  // only make and edit roles below your own, with permissions you have yourself. Deleting the server stays the owner's.
  const PERMISSIONS = ['admin', 'manage_server', 'manage_roles', 'manage_channels', 'manage_messages', 'kick', 'ban',
    'disconnect', 'mute', 'move', 'manage_nicknames', 'mention_everyone', 'bypass_slow_mode'];
  // The permissions apps from before 'mute' know about. A role saved by one of them keeps the others as they were,
  // rather than losing them (newer apps say which they know, as knownPermissions).
  const OLD_APP_PERMISSIONS = ['admin', 'manage_server', 'manage_roles', 'manage_channels', 'manage_messages', 'kick', 'ban', 'disconnect'];
  const NOT_ALLOWED = {
    manage_server: 'You aren’t allowed to change this server’s settings.',
    manage_roles: 'You aren’t allowed to manage roles here.',
    manage_channels: 'You aren’t allowed to manage channels here.',
    manage_messages: 'You aren’t allowed to delete other people’s messages here.',
    kick: 'You aren’t allowed to kick people here.',
    ban: 'You aren’t allowed to ban people here.',
    disconnect: 'You aren’t allowed to disconnect people from voice here.',
    mute: 'You aren’t allowed to mute people here.',
    move: 'You aren’t allowed to move people between voice rooms here.',
    manage_nicknames: 'You aren’t allowed to change other people’s nicknames here.',
    mention_everyone: 'You aren’t allowed to use @everyone, @here or mention every role here.',
  };
  const permsOf = role => (role.permissions ?? '').split(',').filter(p => PERMISSIONS.includes(p));
  // Only for a single synchronous list. An await can change membership.
  function listGrants(encodedIds, userId) {
    const grants = new Map();
    for (const row of q.listRoles.iterate(encodedIds, userId)) {
      if (!grants.has(row.group_id)) grants.set(row.group_id, { roles: new Set(), perms: new Set() });
      const { roles, perms } = grants.get(row.group_id);
      roles.add(row.role_id);
      for (const permission of permsOf(row)) perms.add(permission);
    }
    return grants;
  }
  const cleanPerms = value => [...new Set((Array.isArray(value) ? value : []).map(String).filter(p => PERMISSIONS.includes(p)))];
  const powersOf = db.prepare(`SELECT r.position, r.permissions FROM roles r JOIN member_roles m ON m.role_id = r.id
    WHERE m.group_id = ? AND m.user_id = ?`);
  /// What someone can do in a server, and their place: 0 for the owner, else their highest role's position (lower is higher).
  function powers(group, userId) {
    if (group.owner_id === userId) return { owner: true, perms: new Set(PERMISSIONS), rank: 0 };
    const roles = powersOf.all(group.id, userId);
    const perms = new Set(roles.flatMap(permsOf));
    if (perms.has('admin')) for (const p of PERMISSIONS) perms.add(p);
    return { owner: false, perms, rank: Math.min(Infinity, ...roles.map(r => r.position)) };
  }
  /// What a role holds back about links for someone in a server: { noLinks, noEmbeds }. The owner, admins and those
  /// who can manage messages are never held back.
  function linkLimits(group, userId) {
    if (group.kind !== 'server') return { noLinks: false, noEmbeds: false };
    const mine = powers(group, userId);
    if (mine.owner || mine.perms.has('manage_messages')) return { noLinks: false, noEmbeds: false };
    const r = db.prepare(`SELECT MAX(r.no_links) AS no_links, MAX(r.no_embeds) AS no_embeds FROM roles r
      JOIN member_roles m ON m.role_id = r.id WHERE m.group_id = ? AND m.user_id = ?`).get(group.id, userId);
    return { noLinks: r?.no_links === 1, noEmbeds: r?.no_embeds === 1 };
  }
  function allowedGroup(req, permission, groupId = req.params.groupId) {
    const group = memberGroup(req, groupId);
    if (!powers(group, req.user.id).perms.has(permission)) fail(403, NOT_ALLOWED[permission] ?? 'You aren’t allowed to do that.');
    return group;
  }
  /// Whether you're above someone in this server (the owner is above everyone; nobody is above the owner).
  function outranks(group, actorId, targetId) {
    if (targetId === group.owner_id) return false;
    const actor = powers(group, actorId);
    return actor.owner || actor.rank < powers(group, targetId).rank;
  }
  function mustOutrank(group, req, targetId, doing) {
    if (!outranks(group, req.user.id, targetId)) fail(403, `You can only ${doing} people below you in the server’s roles.`);
  }
  /// For managing a role: it has to be below your highest role.
  function mustBeBelow(group, req, role) {
    const me = powers(group, req.user.id);
    if (!me.owner && role.position <= me.rank) fail(403, 'You can only manage roles below your highest role.');
  }
  /// For giving a role permissions: only ones you have yourself.
  function mustHavePerms(group, req, perms) {
    const me = powers(group, req.user.id);
    if (perms.some(p => !me.perms.has(p))) fail(403, 'You can only give a role permissions you have yourself.');
  }

  // ---------- Live group marks ----------
  // Apps with a group open ask for it with the mark they last saw; the answer waits until something in the group
  // changes (someone joins or leaves voice, rooms or members change) or GROUP_WAIT_MS pass. So everyone sees a change
  // straight away, without asking every few seconds.
  const GROUP_WAIT_MS = 25000;
  // How long the DM and server lists wait for LiveKit to say who's in voice before answering without it (see occupants).
  const LIST_VOICE_WAIT_MS = 400;
  const groupBoot = randomBytes(4).toString('hex');
  // group id → { version, waiters, content, people: Map(user id → version) }: `version` goes up with every change,
  // `people` are the members only something about themself changed for since `content` (see groupChangesSince). Ones
  // nobody follows are dropped now and then.
  const groupLives = liveEntries(now, { fresh: () => ({ people: new Map() }) });
  const groupMark = id => `${groupBoot}.${groupLives.value(id)}`;
  const MAX_CHANGED = 200;
  // Something in the group changed, or only how one [person] in it shows in the member list (online, playing, their
  // status), or only who's in its [voice] rooms.
  function groupChanged(id, { person = null, voice = false } = {}) {
    const entry = groupLives.entry(id);
    entry.version = groupLives.next();
    if (person && (entry.people.size < MAX_CHANGED || entry.people.has(person))) entry.people.set(person, entry.version);
    else if (person || !voice) {
      entry.content = entry.version;
      entry.people.clear();
    }
    const batch = entry.waiters.size > 1 ? {} : null;
    for (const wake of entry.waiters) wake(batch);
    entry.waiters.clear();
  }
  // The members (ids) that changed since the mark an app's copy of the group came with, when the rest of its member list
  // still holds. Null when it needs all of them.
  const copyWrote = copyWrites(db, groupLives);
  function groupChangesSince(id, mark) {
    const [, boot, version] = /^([0-9a-f]+)\.(\d+)$/.exec(String(mark ?? '')) ?? [];
    const since = Number(version);
    if (boot !== groupBoot || since < Math.max(groupLives.value(id, 'content'), copyWrote())) return null;
    return new Set([...(groupLives.map.get(id)?.people ?? [])].filter(([, at]) => at > since).map(([person]) => person));
  }
  function waitForGroup(id, mark, req) {
    if (!mark || mark !== groupMark(id)) return Promise.resolve();
    return new Promise(resolve => {
      const entry = groupLives.entry(id);
      const done = batch => { clearTimeout(timer); entry.waiters.delete(done); req.off('close', done); resolve(batch); };
      const timer = setTimeout(done, GROUP_WAIT_MS);
      entry.waiters.add(done);
      req.once('close', done);
    });
  }

  // People in [groupId]'s voice rooms moved to another one a moment ago whose app hasn't joined it yet (by id). Past
  // the grace time (and a little more for the app to connect), where LiveKit has them is where they are.
  function pendingMoves(groupId, inRooms) {
    const pending = new Map();
    for (const [id, entry] of userLives.map) {
      const move = entry.move;
      if (!move || move.groupId !== groupId || now() - move.at > moveGraceMs + 5e3) continue;
      if (!inRooms.get(voiceRoom(move.roomId))?.includes(id)) pending.set(id, move);
    }
    return pending;
  }

  // The people of a server and what goes with each (roles, levels, nicknames). Every app with the server open asks
  // for them after each change in it, one after the other, and in a big server reading them again is most of the work:
  // the rows are kept (read only) until anything is written to the database, for the last few servers and at most a
  // minute after they were last asked for.
  const KEPT_ROWS = 8;
  const memberRows = new Map(); // server id → { mark, used, … }, the one asked for longest ago first
  const written = writeMark(db);
  function rowsOf(id) {
    const mark = written();
    let kept = memberRows.get(id);
    memberRows.delete(id);
    if (kept?.mark !== mark) {
      const members = q.members.all(id);
      const roleIdsOf = new Map();
      for (const r of rq.memberRoles.all(id)) {
        if (!roleIdsOf.has(r.user_id)) roleIdsOf.set(r.user_id, []);
        roleIdsOf.get(r.user_id).push(r.role_id);
      }
      const settings = rq.settings.get(id);
      const levelsOn = Boolean(settings?.levels_on);
      kept = { mark, members, names: new Map(members.map(m => [m.id, m.username])), roleIdsOf, settings, levelsOn,
        levelOfMember: levelsOn ? new Map(lq.levels.all(id).map(r => [r.user_id, r.level])) : null,
        nicknameOf: new Map(q.nicknames.all(id).map(r => [r.user_id, r.nickname])) };
      if (memberRows.size >= KEPT_ROWS) memberRows.delete(memberRows.keys().next().value);
    }
    kept.used = now();
    memberRows.set(id, kept);
    return kept;
  }
  setInterval(() => {
    for (const [id, kept] of memberRows) if (now() - kept.used > 60e3) memberRows.delete(id);
  }, 30e3).unref();

  // When one change wakes many viewers, share how people look only among those
  // responses ready together. Drop them before another I/O turn (e.g. a slower
  // LiveKit lookup). Presence, permissions and stream visibility stay per viewer.
  function groupDirectory(id, batch) {
    if (batch?.directory) return batch.directory;
    const { members, names, roleIdsOf, settings, levelsOn, levelOfMember, nicknameOf } = rowsOf(id);
    const mutes = new Map(mq.active.all(id, now()).map(m => [m.user_id, m.until]));
    function memberFor(m, viewerId) {
      const until = mutes.get(m.id);
      return { ...withStatus(m, viewerId), roleIds: roleIdsOf.get(m.id) ?? [], ...(until != null && { mutedUntil: until }),
        ...(levelsOn && { level: levelOfMember.get(m.id) ?? 0 }),
        ...(nicknameOf.has(m.id) && { nickname: nicknameOf.get(m.id) }) };
    }
    // Never share a viewer's rendering. For people with no privacy exceptions
    // or screen share, the public fields are identical for the whole batch.
    const common = batch && [];
    const membersFor = viewerId => members.map((m, i) => {
      if (!common || blockedSets.has(m.id) || restrictedSets.has(m.id) || streams.has(m.id)) return memberFor(m, viewerId);
      return common[i] ??= memberFor(m, null);
    });
    const someFor = (viewerId, ids) => members.filter(m => ids.has(m.id)).map(m => memberFor(m, viewerId));
    const directory = { membersFor, someFor, names, settings, levelsOn };
    if (batch) {
      batch.directory = directory;
      queueMicrotask(() => { batch.directory = null; });
    }
    return directory;
  }

  // [found]: for the app's own look at the group (GET): `voiceMoved` is set on it when voice isn't as everyone was
  // last told (see voiceShown). [changed]: only these members (ids), for an app that has the others already. [cap]: how
  // far to count what's unread in each channel.
  async function groupDetail(group, viewerId, found = null, batch = null, changed = null, cap) {
    // Private rooms and categories (and the rooms in them) only for those who can see them, with who's in them.
    const roomRows = visibleRooms(group, viewerId);
    const inRooms = await liveKit.occupants(roomRows.map(room => voiceRoom(room.id)));
    const { membersFor, someFor, names, settings, levelsOn } = groupDirectory(group.id, batch);
    if (found && voiceSeen(group, roomRows, inRooms)) found.voiceMoved = true;
    // Someone just moved to another room shows there at once, before their app has left the old one and joined it.
    for (const [id, move] of pendingMoves(group.id, inRooms)) {
      if (!roomRows.some(room => room.id === move.roomId)) continue;
      for (const room of roomRows) {
        const ids = inRooms.get(voiceRoom(room.id)) ?? [];
        const others = ids.filter(other => other !== id);
        inRooms.set(voiceRoom(room.id), room.id === move.roomId ? [...others, id] : others);
      }
    }
    // Re-read permissions after awaiting LiveKit. Only share a snapshot inside this synchronous response.
    const mine = powers(group, viewerId);
    const managing = group.kind === 'server' && mine.perms.has('manage_channels');
    const snapshot = { manager: managing };
    const rooms = roomRows.map(room => ({
      id: room.id, name: room.name, position: room.position ?? 0, ...(room.category_id && { categoryId: room.category_id }),
      // At most this many people in it at once (only when it has a limit; apps from before ignore it).
      ...(room.user_limit > 0 && { userLimit: room.user_limit }),
      // For those who can manage channels: the roles it's private to (null: everyone).
      ...(managing && { viewRoles: chat.viewRolesOf(room, group.id), joinRoles: chat.viewRolesOf(room, group.id, 'join_roles') }),
      // Seen but not for you to join (it's only for some roles): apps show it locked and don't try.
      ...(!chat.joinsRoom(room, group, viewerId, snapshot) && { canJoin: false }),
      // With how each is doing (microphone off, deafened, sharing their screen), for those who aren't in the room.
      inVoice: inRooms.get(voiceRoom(room.id)).filter(id => names.has(id)).map(id => ({
        id, username: names.get(id),
        ...voiceState(liveKit.described?.(voiceRoom(room.id)).get(id), voiceStates.get(`${room.id}:${id}`)),
      })),
    }));
    const isOwner = group.owner_id === viewerId;
    const iconAt = eq.iconAt.get(group.id)?.updated_at;
    const bannerAt = eq.bannerAt.get(group.id)?.updated_at;
    return { id: group.id, name: group.name, ownerId: group.owner_id, isOwner, inviteCode: shownInvite(group), rooms,
      permissions: [...mine.perms],
      // Whether you can use @everyone and @here, and mention roles that don't let just anyone.
      ...((mine.perms.has('mention_everyone') || Boolean(settings?.everyone_mentions)) && { canMentionEveryone: true }),
      ...(changed ? { changedMembers: someFor(viewerId, changed), memberCount: names.size } : { members: membersFor(viewerId) }),
      ...(levelsOn && { levels: true }),
      roles: rq.roles.all(group.id).map(roleJson),
      channels: chat.channelsFor(group.id, viewerId, cap),
      ...(managing && chat.combosEnabled(group.id) && { canCreateCombos: true }),
      categories: q.categories.all(group.id).filter(c => chat.seesPlace(c, group, viewerId, snapshot) || roomRows.some(room => room.category_id === c.id))
        .map(c => ({ id: c.id, name: c.name, ...(managing && { viewRoles: chat.viewRolesOf(c, group.id) }) })),
      ...(mine.perms.has('manage_server') && { settings: settingsJson(group.id),
        pendingInvite: q.pendingInvite.get(group.id)?.code.toLowerCase() }),
      // The server's onboarding (apps from before ignore it).
      ...onboardingOf(group, viewerId, mine.perms),
      emojis: eq.list.all(group.id).map(e => ({ id: e.id, name: e.name })),
      ...soundboardOf(group.id),
      ...(iconAt && { icon: iconAt.toString(36) }), ...(bannerAt && { banner: bannerAt.toString(36) }) };
  }

  // ---------- Roles and join/leave messages ----------
  // The owner makes roles (a name and a colour), gives them to members, and can mark some as automatic: everyone
  // who joins gets those. A server can also post a message in a text channel when someone joins or leaves.
  const MAX_ROLES = 50;
  const rq = {
    roles: db.prepare(`SELECT r.*, i.updated_at AS icon_at FROM roles r LEFT JOIN role_icons i ON i.role_id = r.id
      WHERE r.group_id = ? ORDER BY r.position, r.created_at`),
    setIcon: db.prepare('UPDATE roles SET icon = ? WHERE id = ?'),
    roleIcon: db.prepare('SELECT image, type, updated_at FROM role_icons WHERE role_id = ?'),
    roleIconAt: db.prepare('SELECT updated_at FROM role_icons WHERE role_id = ?'),
    putRoleIcon: db.prepare(`INSERT INTO role_icons (role_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(role_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    dropRoleIcon: db.prepare('DELETE FROM role_icons WHERE role_id = ?'),
    role: db.prepare('SELECT * FROM roles WHERE id = ?'),
    roleCount: db.prepare('SELECT COUNT(*) AS n, COALESCE(MAX(position), 0) AS top FROM roles WHERE group_id = ?'),
    insertRole: db.prepare(`INSERT INTO roles (id, group_id, name, color, position, auto, created_at, permissions, color2, animated,
      hidden, plain, mentionable) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    setLinkLimits: db.prepare('UPDATE roles SET no_links = ?, no_embeds = ? WHERE id = ?'),
    updateRole: db.prepare(`UPDATE roles SET name = ?, color = ?, auto = ?, permissions = ?, color2 = ?, animated = ?, hidden = ?,
      plain = ?, mentionable = ? WHERE id = ?`),
    saveEveryoneMentions: db.prepare(`INSERT INTO server_settings (group_id, everyone_mentions) VALUES (?, ?)
      ON CONFLICT(group_id) DO UPDATE SET everyone_mentions = excluded.everyone_mentions`),
    take: db.prepare('DELETE FROM member_roles WHERE role_id = ? AND user_id = ?'),
    bans: db.prepare('SELECT u.id, u.username FROM bans b JOIN users u ON u.id = b.user_id WHERE b.group_id = ? ORDER BY u.username COLLATE NOCASE'),
    unban: db.prepare('DELETE FROM bans WHERE group_id = ? AND user_id = ?'),
    moveRole: db.prepare('UPDATE roles SET position = ? WHERE id = ?'),
    deleteRole: db.prepare('DELETE FROM roles WHERE id = ?'),
    autoRoles: db.prepare('SELECT id FROM roles WHERE group_id = ? AND auto = 1'),
    memberRoles: db.prepare('SELECT user_id, role_id FROM member_roles WHERE group_id = ?'),
    give: db.prepare('INSERT OR IGNORE INTO member_roles (role_id, group_id, user_id) VALUES (?, ?, ?)'),
    takeAll: db.prepare('DELETE FROM member_roles WHERE group_id = ? AND user_id = ?'),
    settings: db.prepare('SELECT * FROM server_settings WHERE group_id = ?'),
    saveSettings: db.prepare(`INSERT INTO server_settings (group_id, welcome_channel_id, welcome_text, goodbye_channel_id, goodbye_text)
      VALUES (?, ?, ?, ?, ?) ON CONFLICT(group_id) DO UPDATE SET welcome_channel_id = excluded.welcome_channel_id,
      welcome_text = excluded.welcome_text, goodbye_channel_id = excluded.goodbye_channel_id, goodbye_text = excluded.goodbye_text`),
    channelOf: db.prepare("SELECT id, name FROM channels WHERE id = ? AND group_id = ? AND kind IS NOT 'combos'"),
    saveBlockedWords: db.prepare(`INSERT INTO server_settings (group_id, blocked_words) VALUES (?, ?)
      ON CONFLICT(group_id) DO UPDATE SET blocked_words = excluded.blocked_words`),
    saveFilterPunish: db.prepare(`INSERT INTO server_settings (group_id, filter_punish) VALUES (?, ?)
      ON CONFLICT(group_id) DO UPDATE SET filter_punish = excluded.filter_punish`),
    saveProfanityFilter: db.prepare(`INSERT INTO server_settings (group_id, profanity_filter) VALUES (?, ?)
      ON CONFLICT(group_id) DO UPDATE SET profanity_filter = excluded.profanity_filter`),
    saveInviteChannel: db.prepare(`INSERT INTO server_settings (group_id, invite_channel_id) VALUES (?, ?)
      ON CONFLICT(group_id) DO UPDATE SET invite_channel_id = excluded.invite_channel_id`),
    saveInviteButton: db.prepare(`INSERT INTO server_settings (group_id, invite_button_color, invite_button_effect) VALUES (?, ?, ?)
      ON CONFLICT(group_id) DO UPDATE SET invite_button_color = excluded.invite_button_color,
      invite_button_effect = excluded.invite_button_effect`),
  };
  // ---------- Levels ----------
  // A server can turn levels on (Server settings → Levels): each message in its channels earns XP (see levels.mjs),
  // and reaching a new level can be announced and can give roles (rewards). Everyone in it can see the leaderboard.
  const lq = {
    levels: db.prepare(`SELECT l.user_id, l.level FROM member_levels l JOIN members m ON m.group_id = l.group_id AND m.user_id = l.user_id
      WHERE l.group_id = ?`),
    of: db.prepare('SELECT * FROM member_levels WHERE group_id = ? AND user_id = ?'),
    save: db.prepare(`INSERT INTO member_levels (group_id, user_id, xp, level, earned_at) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT (group_id, user_id) DO UPDATE SET xp = excluded.xp, level = excluded.level, earned_at = excluded.earned_at`),
    board: db.prepare(`SELECT l.user_id, l.xp, l.level, u.username FROM member_levels l JOIN users u ON u.id = l.user_id
      JOIN members m ON m.group_id = l.group_id AND m.user_id = l.user_id WHERE l.group_id = ? AND l.xp > 0
      ORDER BY l.xp DESC, u.username COLLATE NOCASE LIMIT ?`),
    above: db.prepare(`SELECT COUNT(*) AS n FROM member_levels l JOIN members m ON m.group_id = l.group_id AND m.user_id = l.user_id
      WHERE l.group_id = ? AND l.xp > ?`),
    reset: db.prepare('DELETE FROM member_levels WHERE group_id = ?'),
    rewards: db.prepare(`SELECT lr.level, lr.role_id FROM level_roles lr JOIN roles r ON r.id = lr.role_id
      WHERE lr.group_id = ? ORDER BY lr.level, r.position`),
    rewardsUpTo: db.prepare('SELECT role_id FROM level_roles WHERE group_id = ? AND level <= ?'),
    clearRewards: db.prepare('DELETE FROM level_roles WHERE group_id = ?'),
    addReward: db.prepare('INSERT OR REPLACE INTO level_roles (group_id, level, role_id) VALUES (?, ?, ?)'),
    reachedBy: db.prepare(`SELECT l.user_id FROM member_levels l JOIN members m ON m.group_id = l.group_id AND m.user_id = l.user_id
      WHERE l.group_id = ? AND l.level >= ?`),
    saveSettings: db.prepare(`INSERT INTO server_settings (group_id, levels_on, level_channel_id, level_text, level_announce)
      VALUES (?, ?, ?, ?, ?) ON CONFLICT(group_id) DO UPDATE SET levels_on = excluded.levels_on,
      level_channel_id = excluded.level_channel_id, level_text = excluded.level_text, level_announce = excluded.level_announce`),
  };
  const MAX_LEVEL_ROLES = 25;
  /// Gives [userId] the reward roles for the levels up to [level] they don't have yet. Whether any was given.
  function giveLevelRoles(groupId, userId, level) {
    let given = false;
    for (const { role_id } of lq.rewardsUpTo.all(groupId, level)) given = rq.give.run(role_id, groupId, userId).changes > 0 || given;
    return given;
  }
  /// After someone wrote in [channel]: XP for it (once a minute at most), and on a new level the announcement and the
  /// reward roles. Never stops the message going through.
  function earnXp(group, channel, user) {
    try {
      const s = rq.settings.get(group.id);
      if (!s?.levels_on) return;
      const row = lq.of.get(group.id, user.id);
      const t = now();
      if (row && t - row.earned_at < levelCooldownMs) return;
      const xp = (row?.xp ?? 0) + XP_PER_MESSAGE;
      const { level } = levelOf(xp);
      lq.save.run(group.id, user.id, xp, level, t);
      if (level <= (row?.level ?? 0)) return;
      giveLevelRoles(group.id, user.id, level);
      // In the level-up channel if one is chosen, else where they wrote, but only in an ordinary chat channel (not
      // announcements, updates, rules and the like).
      const chosen = s.level_channel_id && rq.channelOf.get(s.level_channel_id, group.id) ? s.level_channel_id : null;
      const where = chosen ?? ((channel.kind ?? 'text') === 'text' ? channel.id : null);
      if (s.level_announce && where) {
        chat.postNotice(where, user.id, 'level', fill(s.level_text || defaultLevelUp, user, group).replaceAll('{level}', String(level)));
      }
      groupChanged(group.id);
    } catch (error) {
      console.error('Levels:', error.message);
    }
  }
  const levelEntry = (r, rank) => ({ userId: r.user_id, username: r.username, xp: r.xp, rank, ...levelOf(r.xp) });
  const roleJson = r => ({ id: r.id, name: r.name, color: r.color, auto: r.auto === 1, permissions: permsOf(r),
    ...(r.platform && { platform: r.platform }),
    // Only there when anyone can't @mention it (then only those who can mention everyone can).
    ...(r.mentionable === 0 && { mentionable: false }),
    ...(r.color2 != null && { color2: r.color2, animated: r.animated === 1 }),
    // hidden: not shown on profiles; plain: doesn't colour names.
    ...(r.hidden === 1 && { hidden: true }),
    ...(r.plain === 1 && { plain: true }),
    // noLinks: its members can't send links; noEmbeds: their links show no card. Neither holds back the owner, admins
    // or those who can manage messages.
    ...(r.no_links === 1 && { noLinks: true }),
    ...(r.no_embeds === 1 && { noEmbeds: true }),
    ...(r.icon && { icon: r.icon }),
    // The picture's version: it changes when a new one is put up, so apps know to fetch it again.
    ...(r.icon_at && { iconPicture: r.icon_at.toString(36) }) });
  // A gradient's second colour: null (or leaving it out) for one colour.
  const secondColor = value => value == null ? null : roleColor(value);
  const defaultWelcome = 'Welcome {user} to {server}!';
  const defaultGoodbye = '{user} left the server.';
  const defaultLevelUp = '{user} reached level {level}!';
  function settingsJson(groupId) {
    const s = rq.settings.get(groupId);
    return {
      welcomeChannelId: s?.welcome_channel_id ?? null, welcomeText: s?.welcome_text || defaultWelcome,
      goodbyeChannelId: s?.goodbye_channel_id ?? null, goodbyeText: s?.goodbye_text || defaultGoodbye,
      levelsOn: Boolean(s?.levels_on), levelAnnounce: s ? Boolean(s.level_announce) : true,
      levelChannelId: s?.level_channel_id ?? null, levelText: s?.level_text || defaultLevelUp,
      levelRoles: lq.rewards.all(groupId).map(r => ({ level: r.level, roleId: r.role_id })),
      // The word filter: words and phrases messages here may not have (see word-filter.mjs).
      blockedWords: String(s?.blocked_words ?? '').split('\n').filter(Boolean),
      // The profanity filter: common swearing and slurs blocked too, from a built-in list.
      profanityFilter: Boolean(s?.profanity_filter),
      // What happens to someone who uses a blocked word (see word-filter.mjs).
      filterPunish: punishmentOf(s?.filter_punish),
      // Whether everyone here can use @everyone, @here and mention every role (off: only roles with that permission).
      everyoneMentions: Boolean(s?.everyone_mentions),
      // How the button on this server's invite cards looks: its colour (null: the app's accent) and effect.
      inviteButton: inviteButtonOf(s),
      // The channel people joining with the invite open in (null: the usual one); only while it's public.
      inviteChannelId: inviteChannelOf(groupId, s),
    };
  }
  const inviteChannelOf = (groupId, s = rq.settings.get(groupId)) =>
    (s?.invite_channel_id && chat.isPublic(s.invite_channel_id, groupId) ? s.invite_channel_id : null);
  const INVITE_EFFECTS = ['', 'shine', 'pulse', 'glow', 'rainbow'];
  const inviteButtonOf = s => ({ color: s?.invite_button_color ?? null,
    effect: INVITE_EFFECTS.includes(s?.invite_button_effect) ? s.invite_button_effect : '' });
  const fill = (template, user, group) => template.replaceAll('{user}', seenName(user.username)).replaceAll('{server}', group.name);

  // [via]: how they came in, for the dashboard ('invite:CODE', 'added', 'auto'); [actorId]: who brought them.
  function memberJoined(group, user, { via = null, actorId = null } = {}) {
    dashboard.record(group.id, 'join', user.id, { via, actorId });
    chat.markGroupRead(group.id, user.id);
    for (const r of rq.autoRoles.all(group.id)) rq.give.run(r.id, group.id, user.id);
    // Back after leaving: the reward roles for the level they had.
    const level = lq.of.get(group.id, user.id)?.level ?? 0;
    if (level > 0 && rq.settings.get(group.id)?.levels_on) giveLevelRoles(group.id, user.id, level);
    pq.grantMember.run(group.id, user.id);
    // With onboarding on, they read the welcome, accept the rules and answer its questions before they can write.
    if (oq.get.get(group.id)?.enabled) oq.start.run(group.id, user.id);
    const s = settingsJson(group.id);
    if (s.welcomeChannelId) chat.postNotice(s.welcomeChannelId, user.id, 'join', fill(s.welcomeText, user, group));
  }
  // [kind]: 'leave' (they left), 'kick' or 'ban', by [actorId] (none: the word filter, with [detail]).
  function memberLeft(group, user, { kind = 'leave', actorId = null, detail = null } = {}) {
    dashboard.record(group.id, kind, user.id, { actorId, detail, removed: true });
    rq.takeAll.run(group.id, user.id);
    oq.forget.run(group.id, user.id);
    const s = settingsJson(group.id);
    if (s.goodbyeChannelId) chat.postNotice(s.goodbyeChannelId, user.id, 'leave', fill(s.goodbyeText, user, group));
  }

  // ---------- Onboarding ----------
  // What someone joining a server sees first (Server settings → Onboarding): a welcome (title, text, colour, the
  // button's words), the rules to accept, and questions whose answers give roles (and so open the channels those roles
  // see). While it's on, whoever joined and hasn't finished it can read but not write (see access in chat.mjs). They
  // can go through it again later to change their answers.
  const oq = {
    get: db.prepare('SELECT * FROM onboarding WHERE group_id = ?'),
    save: db.prepare(`INSERT INTO onboarding (group_id, enabled, title, text, color, button, rules, questions, channels, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(group_id) DO UPDATE SET enabled = excluded.enabled, title = excluded.title,
      text = excluded.text, color = excluded.color, button = excluded.button, rules = excluded.rules,
      questions = excluded.questions, channels = excluded.channels, updated_at = excluded.updated_at`),
    member: db.prepare('SELECT * FROM onboarding_members WHERE group_id = ? AND user_id = ?'),
    start: db.prepare(`INSERT INTO onboarding_members (group_id, user_id, done, answers) VALUES (?, ?, 0, '{}')
      ON CONFLICT(group_id, user_id) DO UPDATE SET done = 0`),
    finish: db.prepare(`INSERT INTO onboarding_members (group_id, user_id, done, answers) VALUES (?, ?, 1, ?)
      ON CONFLICT(group_id, user_id) DO UPDATE SET done = 1, answers = excluded.answers`),
    forget: db.prepare('DELETE FROM onboarding_members WHERE group_id = ? AND user_id = ?'),
  };
  const ONBOARDING = { rules: 20, questions: 10, options: 12, optionRoles: 5, channels: 3 };
  const jsonList = value => { try { const list = JSON.parse(value); return Array.isArray(list) ? list : []; } catch { return []; } };
  const onboardingId = value => (/^[A-Za-z0-9_-]{1,40}$/.test(String(value ?? '')) ? String(value) : randomUUID().slice(0, 8));
  /// A server's onboarding as apps get it ({server} in the title and text is the server's name; the app fills it in).
  /// Only roles that still exist.
  function onboardingJson(groupId) {
    const o = oq.get.get(groupId);
    const roles = new Set(rq.roles.all(groupId).map(r => r.id));
    return {
      enabled: Boolean(o?.enabled), title: o?.title ?? '', text: o?.text ?? '', color: o?.color ?? null, button: o?.button ?? '',
      rules: jsonList(o?.rules ?? '[]'),
      // "Start here": up to three public channels offered at the end, to open one.
      channels: jsonList(o?.channels ?? '[]').filter(id => chat.isPublic(id, groupId)),
      questions: jsonList(o?.questions ?? '[]').map(qn => ({ ...qn,
        options: qn.options.map(opt => ({ ...opt, roleIds: opt.roleIds.filter(id => roles.has(id)) })) })),
    };
  }
  /// What groupDetail adds: the onboarding for its members while it's on (and always for those who can change it),
  /// whether you still have to go through it, and your answers.
  function onboardingOf(group, viewerId, perms) {
    const o = oq.get.get(group.id);
    if (!o?.enabled && !perms.has('manage_server')) return {};
    const mine = o?.enabled ? oq.member.get(group.id, viewerId) : null;
    return { onboarding: onboardingJson(group.id), ...(mine && mine.done === 0 && { onboardingPending: true }),
      ...(mine?.done === 1 && { onboardingAnswers: JSON.parse(mine.answers || '{}') }) };
  }
  // Changing it (Manage server). Roles in answers also take Manage roles, have to be below your highest role, and
  // can't carry permissions: anyone joining can pick them.
  app.put('/api/groups/:groupId/onboarding', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const body = req.body ?? {};
    const before = onboardingJson(group.id);
    const words = (value, max, name, min = 0) => {
      const clean = String(value ?? '').trim().replace(/\s+/g, ' ');
      if (clean.length < min) fail(400, `${name} can’t be empty.`);
      if (clean.length > max) fail(400, `${name} can be up to ${max} characters.`);
      return clean;
    };
    const long = (value, max, name) => {
      const clean = String(value ?? '').replace(/\r\n/g, '\n').trim();
      if (clean.length > max) fail(400, `${name} can be up to ${max} characters.`);
      return clean;
    };
    const color = body.color == null ? null : roleColor(body.color);
    const rules = (Array.isArray(body.rules) ? body.rules : []).map(r => long(r, 300, 'A rule')).filter(Boolean);
    if (rules.length > ONBOARDING.rules) fail(400, `Onboarding can have up to ${ONBOARDING.rules} rules.`);
    const rawQuestions = Array.isArray(body.questions) ? body.questions : [];
    if (rawQuestions.length > ONBOARDING.questions) fail(400, `Onboarding can have up to ${ONBOARDING.questions} questions.`);
    const beforeRoles = new Set(before.questions.flatMap(qn => qn.options.flatMap(o => o.roleIds)));
    const checked = new Set();
    const me = powers(group, req.user.id);
    const questions = rawQuestions.map(qn => {
      const options = Array.isArray(qn?.options) ? qn.options : [];
      if (!options.length) fail(400, 'Each question needs at least one answer.');
      if (options.length > ONBOARDING.options) fail(400, `A question can have up to ${ONBOARDING.options} answers.`);
      return {
        id: onboardingId(qn.id), title: words(qn.title, 100, 'A question', 1), description: words(qn.description, 200, 'A question’s description'),
        multiple: qn.multiple === true, required: qn.required === true,
        options: options.map(opt => {
          if (!opt || typeof opt !== 'object') fail(400, 'Each answer needs words.');
          const roleIds = [...new Set((Array.isArray(opt?.roleIds) ? opt.roleIds : []).map(String))];
          if (roleIds.length > ONBOARDING.optionRoles) fail(400, `An answer can give up to ${ONBOARDING.optionRoles} roles.`);
          for (const id of roleIds) {
            if (checked.has(id)) continue;
            const role = rq.role.get(id);
            if (!role || role.group_id !== group.id || role.platform) fail(404, 'That role was not found.');
            if (!beforeRoles.has(id)) {
              if (!me.perms.has('manage_roles')) fail(403, NOT_ALLOWED.manage_roles);
              mustBeBelow(group, req, role);
              if (permsOf(role).length) fail(400, `${role.name} has permissions, so it can’t be given by an answer anyone can pick.`);
            }
            checked.add(id);
          }
          return { id: onboardingId(opt.id), label: words(opt.label, 60, 'An answer', 1), description: words(opt.description, 120, 'An answer’s description'),
            ...(opt.emoji && { emoji: words(opt.emoji, 16, 'An emoji') }), roleIds };
        }),
      };
    });
    const channels = [...new Set((Array.isArray(body.channels) ? body.channels : []).map(String))];
    if (channels.length > ONBOARDING.channels) fail(400, `Pick up to ${ONBOARDING.channels} channels to start in.`);
    if (channels.some(id => !chat.isPublic(id, group.id))) fail(400, 'Only channels everyone can see can be a place to start.');
    const ids = questions.flatMap(qn => [qn.id, ...qn.options.map(o => `${qn.id}/${o.id}`)]);
    if (new Set(ids).size !== ids.length) fail(400, 'Two questions or answers have the same id.');
    const enabled = body.enabled === true;
    oq.save.run(group.id, enabled ? 1 : 0, words(body.title, 100, 'The title'), long(body.text, 2000, 'The welcome text'), color,
      words(body.button, 40, 'The button'), JSON.stringify(rules), JSON.stringify(questions), JSON.stringify(channels), now());
    if (enabled !== before.enabled) audit(group, req, `turned onboarding ${enabled ? 'on' : 'off'}`);
    else audit(group, req, 'changed the onboarding');
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // Going through it: { rulesAccepted: true, answers: { questionId: [optionId, ...] } }. Gives the roles of the answers
  // picked and takes those of the onboarding's other answers (so changing answers later works), except automatic roles.
  app.post('/api/groups/:groupId/onboarding', auth, route(async req => {
    const group = memberGroup(req);
    const o = onboardingJson(group.id);
    if (!o.enabled) fail(400, 'This server has no onboarding.');
    if (o.rules.length && req.body?.rulesAccepted !== true) fail(400, 'Accept the rules to go on.');
    const given = req.body?.answers && typeof req.body.answers === 'object' ? req.body.answers : {};
    const answers = {};
    for (const qn of o.questions) {
      const picked = [...new Set((Array.isArray(given[qn.id]) ? given[qn.id] : []).map(String))].filter(id => qn.options.some(opt => opt.id === id));
      if (qn.required && !picked.length) fail(400, `Answer “${qn.title}” to go on.`);
      if (!qn.multiple && picked.length > 1) fail(400, `Pick one answer for “${qn.title}”.`);
      if (picked.length) answers[qn.id] = picked;
    }
    const wanted = new Set(o.questions.flatMap(qn => qn.options.filter(opt => answers[qn.id]?.includes(opt.id)).flatMap(opt => opt.roleIds)));
    const all = new Set(o.questions.flatMap(qn => qn.options.flatMap(opt => opt.roleIds)));
    const auto = new Set(rq.autoRoles.all(group.id).map(r => r.id));
    transaction(() => {
      for (const id of all) if (!wanted.has(id) && !auto.has(id)) rq.take.run(id, req.user.id);
      for (const id of wanted) rq.give.run(id, group.id, req.user.id);
      oq.finish.run(group.id, req.user.id, JSON.stringify(answers));
    });
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  const roleColor = value => {
    const n = Number(value);
    return Number.isInteger(n) && n >= 0 && n <= 0xffffff ? n : 0x99aab5;
  };
  /// A role you may manage: you have Manage roles, and it's below your highest role.
  function managedRole(req) {
    const role = rq.role.get(req.params.roleId);
    if (!role) fail(404, 'That role was not found.');
    const group = allowedGroup(req, 'manage_roles', role.group_id);
    mustBeBelow(group, req, role);
    return { role, group };
  }

  // ---------- Accounts ----------
  const signLimit = limiter(attemptsPerMinute, 60e3);
  const factorLimit = limiter(8, 5 * 60e3, req => req.user.id);
  // Looking up what an invite or friend link leads to (each card in a chat asks once).
  const lookupLimit = limiter(120, 60e3, req => req.user.id);

  // Sign-up. With email set up, this only sends a 6-digit code; the account is made when the code comes back
  // (/api/signup/verify). Sending sign-up again sends a new code.
  const sendLimit = limiter(Math.max(5, Math.floor(attemptsPerMinute / 2)), 10 * 60e3);
  // Codes sent to, and guessed for, one email address, whoever asks and from wherever: the limits per address above
  // don't stop someone with many addresses from guessing a 6-digit code, or from filling a stranger's inbox.
  const emailKey = req => 'email:' + String(req.body?.email ?? '').trim().toLowerCase().slice(0, 254);
  const perEmail = perHour => limiter(Math.round(perHour * Math.max(1, attemptsPerMinute / 10)), 3600e3, emailKey);
  // Each kind on its own, so someone asking for sign-up codes for your email doesn't use up your password resets.
  const signupSendLimit = perEmail(6), forgotSendLimit = perEmail(6);
  const signupGuessLimit = perEmail(15), resetGuessLimit = perEmail(15);
  // Codes asked for from one wider network (an IPv6 /48: one customer usually gets that many addresses, and
  // `sendLimit` only looks at the /64), and by everyone together: each one is an email this server sends.
  const networkKey = ip => { const key = addressKey(ip); return key.includes(':') ? key.split(':').slice(0, 3).join(':') : key; };
  const networkSendLimit = limiter(Math.max(20, attemptsPerMinute * 2), 10 * 60e3, req => networkKey(req.ip));
  // Counted only for emails really sent (after everything else is checked), so requests that send nothing can't
  // use it up for everyone.
  // Sign-ups and password resets each have their own, so a flood of one doesn't stop the other.
  const mailed = { signup: [], reset: [] };
  const mayMail = kind => {
    const sent = mailed[kind];
    while (sent.length && now() - sent[0] >= 3600e3) sent.shift();
    if (sent.length >= 1000 * loose) return false;
    sent.push(now());
    return true;
  };
  const codeSends = [networkSendLimit];
  // Where each sign-up code was asked from. When two different networks ask for the same email while a code is out,
  // only the one that asked last can finish: someone who knows your email can't sign up over yours while you're
  // typing the code and leave you with an account under their password. One person alone can change network (Wi-Fi
  // to mobile data, IPv6 to IPv4) between asking and typing the code.
  const signupFrom = new Map();
  const validEmail = value => {
    if (typeof value !== 'string') fail(400, 'Enter a valid email address.');
    const email = text(value, { min: 3, max: 254, name: 'Email' }).toLowerCase();
    if (!/^[^\s@,;<>"]+@[^\s@,;<>"]+\.[^\s@,;<>"]+$/.test(email) || /@(review\.invalid|guest\.test)$/.test(email)) fail(400, 'Enter a valid email address.');
    return email;
  };
  // A name: what people see (2–24 letters, numbers, dots and underscores; the same name can belong to several people).
  const validName = value => {
    if (typeof value !== 'string') fail(400, 'Enter a valid name.');
    const name = text(value, { min: 2, max: 24, name: 'Name' });
    if (!/^[A-Za-z0-9_.]+$/.test(name)) fail(400, 'Names can use letters, numbers, dots and underscores.');
    return name;
  };
  // The username for a new name: name#tag (4 random digits). `keepTag` is kept when it's free with that name.
  const newHandle = (name, keepTag = null, selfId = '') =>
    handleFor(db, name, keepTag, selfId) ?? fail(409, 'Too many people have that name. Try another one.');
  const likeName = name => name.replace(/[\\%_]/g, '\\$&') + '#____';
  const validPassword = value => {
    const password = typeof value === 'string' ? value : '';
    if (password.length < 8 || password.length > 200) fail(400, 'Use 8 to 200 characters for your password.');
    return password;
  };

  app.post('/api/signup', signLimit, sendLimit, codeSends, signupSendLimit, route(async req => {
    const email = validEmail(req.body.email);
    const username = validName(req.body.username);
    const password = validPassword(req.body.password);
    // Apps since the terms of use say so when they were accepted; older apps showed only the community rules.
    const termsAt = req.body.acceptedTerms === true ? now() : null;
    const existing = q.userByEmail.get(email);
    if (!mail.ready) {
      // No mailer (local/test only): the account is made right away, so a taken email is revealed here. Harmless off
      // the real sites, which always have mail and take the constant-response path below.
      if (existing) fail(409, 'There is already an account with that email. Sign in, or reset your password.');
      // Owners are identified by email. Only verified addresses can claim those accounts.
      if (adminEmails.includes(email) && !(mail.trustTestOwners === true &&
          db.prepare('PRAGMA database_list').get().file === '')) fail(403, 'Email verification is required for this address.');
      const hashed = await hashPassword(password);
      // Checked again: the same email may have signed up while the password was being hashed (a double tap).
      if (q.userByEmail.get(email)) fail(409, 'That email was just taken.');
      const id = randomUUID();
      q.insertUser.run(id, email, newHandle(username), hashed, now(), termsAt, platformOf(req));
      joinEveryoneServer(id, { welcome: true });
      return { token: startSession(id), user: publicUser(q.userById.get(id)) };
    }
    if (!mayMail('signup')) fail(429, 'Lots of people are signing up right now. Try again in a little while.');
    // The response must never reveal whether the email already has an account (it would be an enumeration oracle;
    // password/forgot is careful the same way). If it does, tell the real owner by email and answer exactly as a
    // fresh sign-up would — no code is set, so there is nothing to verify.
    if (existing) {
      void mail.send({ to: email, subject: 'You already have a Destinova account',
        text: 'Someone just tried to sign up for Destinova with this email address, but it already has an account. '
          + 'If that was you, sign in instead — or reset your password if you’ve forgotten it. '
          + 'If it wasn’t you, you can safely ignore this email; no new account was made.' })
        .catch(error => console.error('Could not send the "already have an account" email:', error.message));
      return { verify: true, email };
    }
    const code = newCode();
    const hashed = await hashPassword(password);
    // Raced with another sign-up that just took this email: answer as success would, never revealing it now exists.
    if (q.userByEmail.get(email)) return { verify: true, email };
    try {
      await mail.send(codeEmail({
        to: email, subject: `${code} is your Destinova code`, heading: `Welcome to Destinova, ${username}! Enter this code to finish making your account.`,
        code, note: `The code works for ${CODE_MINUTES} minutes. If you didn’t try to sign up, you can ignore this email.`,
      }));
    } catch (error) {
      console.error('Sign-up email failed:', error.code);
      fail(502, 'We couldn’t send the email. Check the address and try again.');
    }
    // A failed resend mustn't invalidate the code already in the person's inbox.
    if (q.userByEmail.get(email)) return { verify: true, email };
    q.putPending.run(email, username, hashed, codeHash(email, 'signup', code), now() + CODE_MINUTES * 60e3, termsAt);
    for (const [key, from] of signupFrom) { if (from.until > now()) break; signupFrom.delete(key); }
    const before = signupFrom.get(email);
    const from = addressKey(req.ip);
    signupFrom.delete(email);
    // Remembered for a day, not only while the code works: someone still on the code screen from an hour ago
    // mustn't finish with a code a stranger asked for since.
    signupFrom.set(email, { from, mixed: Boolean(before && (before.mixed || before.from !== from)), until: now() + 864e5 });
    return { verify: true, email };
  }));

  app.post('/api/signup/verify', signLimit, signupGuessLimit, route(async req => {
    const email = validEmail(req.body.email);
    const pending = q.pending.get(email);
    const from = signupFrom.get(email);
    if (!pending || pending.expires_at < now() || pending.attempts >= CODE_ATTEMPTS || (from?.mixed && from.from !== addressKey(req.ip))) {
      fail(400, 'That code has expired. Ask for a new one.');
    }
    if (!codeMatches(email, 'signup', req.body.code, pending.code_hash)) {
      q.pendingTry.run(email);
      fail(400, 'That code isn’t right.');
    }
    if (q.userByEmail.get(email)) fail(409, 'That email was just taken.');
    const id = randomUUID();
    transaction(() => {
      q.insertUser.run(id, email, newHandle(shownName(pending.username)), pending.password, now(), pending.terms_at, platformOf(req));
      q.dropPending.run(email, now());
    });
    signupFrom.delete(email);
    joinEveryoneServer(id, { welcome: true });
    return { token: startSession(id), user: publicUser(q.userById.get(id)) };
  }));

  // Forgotten password: a code by email, then a new password. Always answers the same, so it can't be used to
  // find out who has an account.
  app.post('/api/password/forgot', signLimit, sendLimit, codeSends, forgotSendLimit, route(async req => {
    if (!mail.ready) fail(503, 'Password reset isn’t available yet.');
    const email = validEmail(req.body.email);
    const user = q.userByEmail.get(email);
    // (Over what the server sends in an hour: the same answer, no email, and the code they may have stays good.)
    if (user && mayMail('reset')) {
      const code = newCode();
      // SMTP latency should not reveal whether the address has an account.
      void mail.send(codeEmail({
        to: email, subject: `${code} is your Destinova reset code`, heading: `Hi ${seenName(user.username)}, here’s the code to choose a new password.`,
        code, note: `The code works for ${CODE_MINUTES} minutes. If you didn’t ask for this, you can ignore this email: your password stays the same.`,
      })).then(() => {
        // Keep the last delivered code after a failed resend. Ignore a late response if the password changed.
        if (q.passwordOf.get(user.id)?.password === user.password) {
          q.putReset.run(user.id, codeHash(email, 'reset', code), now() + CODE_MINUTES * 60e3);
        }
      }).catch(error => console.error('Reset email failed:', error.code));
    }
    return { sent: true };
  }));

  app.post('/api/password/reset', signLimit, resetGuessLimit, route(async req => {
    const email = validEmail(req.body.email);
    const user = email && q.userByEmail.get(email);
    const reset = user && q.reset.get(user.id);
    if (!reset || reset.expires_at < now() || reset.attempts >= CODE_ATTEMPTS) fail(400, 'That code has expired. Ask for a new one.');
    if (!codeMatches(email, 'reset', req.body.code, reset.code_hash)) {
      q.resetTry.run(user.id);
      fail(400, 'That code isn’t right.');
    }
    const password = validPassword(req.body.password);
    if (factors.enabled(user.id) && !req.body.factor) fail(428, 'Enter your authenticator code or recovery code.');
    const hashed = await hashPassword(password);
    transaction(() => {
      // Hashing yielded to other requests. Only consume the original, still-valid code once.
      const current = q.reset.get(user.id);
      if (!current || current.code_hash !== reset.code_hash || current.expires_at !== reset.expires_at ||
          current.expires_at < now() || current.attempts >= CODE_ATTEMPTS) {
        fail(400, 'That code has expired. Ask for a new one.');
      }
      factors.verify(user.id, req.body.factor);
      q.setPassword.run(hashed, user.id);
      q.dropReset.run(user.id);
      // The encryption key was locked with the old password, so it can't be opened anymore: the app makes a new one,
      // and messages encrypted before can't be read on this account from now on.
      kq.dropUserKey.run(user.id);
      outbound.recover(user.id);
      q.deleteSessionsOf.run(user.id); // signs out everywhere else
    });
    clearSignedOutActivity(user.id);
    securityAlert('password_reset', user.id);
    const deletionCancelled = cancelDeletion(user.id);
    return { token: startSession(user.id), user: publicUser(user), ...(deletionCancelled && { deletionCancelled }) };
  }));

  // The test site (accountsFrom = the live site's address): the admins (ADMIN_EMAILS) can sign in with their live
  // account without making one here. The live site checks the name and password; if they're right, the same account
  // (name, email and password) is made here. Nobody else's account comes over, and nothing else does: servers,
  // friends and messages stay separate.
  async function accountFromLive(login, password, factor) {
    let answer;
    try {
      const source = new URL(accountsFrom);
      if (source.protocol !== 'https:' && !(source.protocol === 'http:' &&
          ['127.0.0.1', '[::1]', 'localhost'].includes(source.hostname))) return null;
      const response = await fetch(`${accountsFrom.replace(/\/$/, '')}/api/login`, {
        method: 'POST', redirect: 'error', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ login, password, factor, keepClosed: true }),
        signal: AbortSignal.timeout(8000),
      });
      if (response.status === 428) fail(428, 'Enter your live account’s authenticator code.');
      if (!response.ok) return null;
      answer = await response.json();
    } catch (error) {
      if (error instanceof ApiError) throw error;
      return null;
    }
    // The sign-in the live site just made isn't needed.
    if (typeof answer?.token === 'string') {
      fetch(`${accountsFrom.replace(/\/$/, '')}/api/logout`, { method: 'POST', redirect: 'error', headers: { authorization: 'Bearer ' + answer.token } })
        .catch(() => {});
    }
    const { username, email } = answer?.user ?? {};
    if (typeof username !== 'string' || typeof email !== 'string') return null;
    if (!adminEmails.includes(email.toLowerCase())) {
      fail(403, 'Only the admin’s live account works on this test site. Make a new account here instead.');
    }
    const hashed = await hashPassword(password);
    if (q.userByEmail.get(email.toLowerCase())) {
      fail(409, 'This test site already has an account with that email. Sign in with that one.');
    }
    // The same name#tag as on the live site when it's free here.
    const [name, tag] = [shownName(username), /#(\d{4})$/.exec(username)?.[1] ?? null];
    if (!/^[A-Za-z0-9_.]{2,24}$/.test(name)) return null;
    const id = randomUUID();
    q.insertUser.run(id, email.toLowerCase(), newHandle(name, tag), hashed, now(), now(), null);
    return q.userByLogin.get(email.toLowerCase(), email.toLowerCase());
  }

  const noAccountPassword = hashPassword(randomBytes(16).toString('hex'));
  // Guesses at one account's password, from however many addresses: 30 in ten minutes.
  const loginLimit = limiter(Math.round(30 * Math.max(1, attemptsPerMinute / 10)), 600e3,
    req => loginKey(req) + '|' + addressKey(req.ip));
  // By account where there is one, so its email and its name#tag don't each get their own guesses.
  const loginKey = req => {
    const login = String(req.body?.login ?? '').trim();
    let user = login && q.userByLogin.get(login.toLowerCase(), login);
    // (The name alone signs in too while one person has it: the same account, the same guesses.)
    if (!user && /^[A-Za-z0-9_.]{2,24}$/.test(login)) {
      const named = q.usersNamed.all(likeName(login));
      if (named.length === 1) user = named[0];
    }
    return 'login:' + (user ? user.id : login.toLowerCase().slice(0, 254));
  };
  // From everywhere together it's much roomier: a stranger guessing at your name from a few addresses mustn't be
  // able to keep you from signing in.
  const loginLimitAll = limiter(Math.round(300 * Math.max(1, attemptsPerMinute / 10)), 600e3, loginKey);
  app.post('/api/login', signLimit, loginLimit, loginLimitAll, route(async req => {
    const { password, factor } = req.body;
    const login = typeof req.body.login === 'string' ? req.body.login.trim() : '';
    if (!login || login.length > 254 || typeof password !== 'string' || !password || password.length > 200) {
      fail(401, 'Wrong email/username or password.');
    }
    let user = login && q.userByLogin.get(login.toLowerCase(), login);
    // Only the name (without #tag) works too, while only one person has it.
    if (!user && /^[A-Za-z0-9_.]{2,24}$/.test(login)) {
      const named = q.usersNamed.all(likeName(login));
      if (named.length === 1) user = named[0];
      else if (named.length > 1) fail(401, `More than one person is called ${login}. Sign in with your email, or your name with its # number (like ${login}#1234).`);
    }
    if (!user && accountsFrom) user = await accountFromLive(login, password, factor);
    // The same work whether or not there is such an account, so the time it takes doesn't say which.
    if (!user) await checkPassword(password, await noAccountPassword);
    const ok = user && await checkPassword(password, user.password);
    // A reset or suspension can finish while scrypt is running.
    const current = ok && q.userById.get(user.id);
    if (!current || q.passwordOf.get(user.id).password !== user.password) fail(401, 'Wrong email/username or password.');
    user = current;
    const suspended = moderation.suspension(user);
    if (suspended) fail(403, suspended);
    transaction(() => {
      factors.verify(user.id, factor);
      outbound.recover(user.id);
    });
    q.deleteOldSessions.run(sessionCutoff());
    // At most 50 sign-ins an account: the ones longest unused go (nobody has that many devices; a script might).
    q.trimSessions.run(user.id, user.id);
    if (reviewAccounts.some(a => user.email === a.email)) noteReviewLogin(req);
    // Signing in to an account closed for deletion (within its 7 days) brings it back as it was. The test site checking
    // a live password (keepClosed) mustn't do that.
    if (user.delete_at != null && req.body.keepClosed === true) fail(401, 'Wrong email/username or password.');
    // Now that the plaintext is in hand, quietly re-hash any password stored below the current scrypt cost. Review
    // accounts are left alone: their hash is managed from the environment (review-account.mjs) and reseeded on restart.
    const storedHash = q.passwordOf.get(user.id)?.password;
    if (storedHash && hashBelowCost(storedHash) && !reviewAccounts.some(a => user.email === a.email)) {
      const upgraded = await hashPassword(password);
      // Re-check nothing changed the password while we were hashing, so we never clobber a concurrent reset.
      if (q.passwordOf.get(user.id)?.password === storedHash) q.setPassword.run(upgraded, user.id);
    }
    const deletionCancelled = cancelDeletion(user.id);
    return { token: startSession(user.id), user: publicUser(user), ...(deletionCancelled && { deletionCancelled }) };
  }));

  const clearOtherSessions = db.prepare('DELETE FROM sessions WHERE user_id = ? AND token_hash != ?');
  async function reauthenticate(req) {
    const id = req.user.id;
    const stored = q.passwordOf.get(id)?.password;
    if (!stored || typeof req.body.password !== 'string' || req.body.password.length > 200
        || !await checkPassword(req.body.password, stored) || q.passwordOf.get(id)?.password !== stored
        || q.session.get(req.tokenHash, sessionCutoff())?.user_id !== id) fail(403, 'Check your password and try again.');
  }
  app.get('/api/me/2fa', auth, route(req => ({ enabled: factors.enabled(req.user.id) })));
  app.post('/api/me/2fa/start', auth, signLimit, factorLimit, route(async req => {
    if (/@(review\.invalid|guest\.test)$/i.test(req.user.email)) fail(403, 'Use a personal account for two-factor sign-in.');
    await reauthenticate(req);
    return factors.begin(req.user.id, req.tokenHash);
  }));
  app.post('/api/me/2fa/confirm', auth, signLimit, factorLimit, route(req => {
    transaction(() => {
      factors.confirm(req.user.id, req.tokenHash, req.body.factor);
      clearOtherSessions.run(req.user.id, req.tokenHash);
    });
    clearSignedOutActivity(req.user.id);
    securityAlert('factor_enabled', req.user.id);
    return { enabled: true };
  }));
  app.post('/api/me/2fa/disable', auth, signLimit, factorLimit, route(async req => {
    await reauthenticate(req);
    transaction(() => {
      if (!factors.enabled(req.user.id)) fail(409, 'Two-factor sign-in is already off.');
      factors.verify(req.user.id, req.body.factor, req.tokenHash);
      factors.disable(req.user.id);
      clearOtherSessions.run(req.user.id, req.tokenHash);
    });
    clearSignedOutActivity(req.user.id);
    securityAlert('factor_disabled', req.user.id);
    return { enabled: false };
  }));

  // Join as a guest (the test site only, `guests`): no email and no code, only a name. The app makes up the password
  // and keeps the sign-in; signing out loses the account. The email is a placeholder that can't get mail (.test).
  app.post('/api/guest', signLimit, sendLimit, route(async req => {
    if (!guests) fail(404, 'Not found.');
    const username = validName(req.body.username);
    const password = validPassword(req.body.password);
    const id = randomUUID();
    const stored = await hashPassword(password);
    q.insertUser.run(id, `guest-${id}@guest.test`, newHandle(username), stored, now(), now(), platformOf(req));
    joinEveryoneServer(id, { welcome: true });
    return { token: startSession(id), user: publicUser(q.userById.get(id)) };
  }));

  // Revoke even a copied current token without destroying encrypted history.
  app.post('/api/logout-all', auth, signLimit, route(async req => {
    const stored = q.passwordOf.get(req.user.id).password;
    if (!await checkPassword(String(req.body.password ?? ''), stored)) fail(403, 'That password is not right.');
    if (!q.session.get(req.tokenHash, sessionCutoff()) || q.passwordOf.get(req.user.id)?.password !== stored) fail(401, 'Please sign in again.');
    q.deleteSessionsOf.run(req.user.id);
    clearSignedOutActivity(req.user.id);
    pieces.discard(req);
  }));

  // A phone can finish an offline logout without retaining a bearer token.
  // This digest only revokes the exact session. Never reveal whether it existed.
  app.post('/api/logout-pending', limiter(60, 600e3), (req, res) => {
    const digest = req.body?.digest;
    if (typeof digest !== 'string' || !/^[a-f0-9]{64}$/.test(digest)) return res.sendStatus(400);
    const session = q.session.get(digest, sessionCutoff());
    q.deleteSession.run(digest);
    if (session) clearSignedOutActivity(session.user_id);
    res.sendStatus(204);
  });
  app.post('/api/logout', auth, route(req => {
    q.deleteSession.run(req.tokenHash);
    clearSignedOutActivity(req.user.id);
    pieces.discard(req);
  }));
  // `settings`: the app's settings that follow you to every device (see PUT /api/me/settings).
  const settingsOf = userId => {
    try {
      const settings = JSON.parse(q.settingsOf.get(userId)?.settings ?? '{}') ?? {};
      delete settings.appearance; // Older accounts may still have a saved look.
      return settings;
    } catch { return {}; }
  };
  app.get('/api/me', auth, route(req => ({ user: publicUser(req.user), admin: moderation.isAdmin(req.user),
    owner: moderation.isOwner(req.user), features: features.on(req.user),
    settings: settingsOf(req.user.id), profile: profileShape(req.user.id), badges: badgesOf(req.user.id) })));
  // Legacy clients replace all settings. New clients name only the sections they changed.
  app.put('/api/me/settings', auth, limiter(120, 600e3, req => req.user.id), route(req => {
    let settings = req.body?.settings;
    if (!settings || typeof settings !== 'object' || Array.isArray(settings)) fail(400, 'Bad request.');
    const changed = req.body?.changed;
    if (changed !== undefined) {
      if (!Array.isArray(changed) || changed.some(k => typeof k !== 'string' || !Object.hasOwn(settings, k))) {
        fail(400, 'Invalid settings sections.');
      }
      settings = { ...settingsOf(req.user.id), ...Object.fromEntries(changed.map(k => [k, settings[k]])) };
    }
    delete settings.appearance; // Older clients still send device preferences.
    const json = JSON.stringify(settings);
    if (json.length > 32768) fail(413, 'Those settings are too big.');
    const before = q.settingsOf.get(req.user.id)?.settings;
    q.setSettings.run(json, req.user.id);
    if (json !== before) settingsChanged(req.user.id); // your other open apps take them on at once
    return { settings };
  }));

  // Privacy: who can message you (in DMs, and call you there). `dms`: 'open' (anyone you share a server with),
  // 'requests' (people who aren't friends land in your message requests until you accept) or 'friends' (only friends).
  // Apps from before requests send and read `dmsFriendsOnly`.
  const DM_MODES = ['open', 'friends', 'requests'];
  const privacyOf = userId => {
    const dms = DM_MODES[q.dmsFriendsOnly.get(userId)?.on_ ?? 0] ?? 'open';
    return { dms, dmsFriendsOnly: dms === 'friends' };
  };
  app.get('/api/me/privacy', auth, route(req => privacyOf(req.user.id)));
  app.put('/api/me/privacy', auth, limiter(60, 600e3, req => req.user.id), route(req => {
    const wanted = DM_MODES.includes(req.body?.dms) ? req.body.dms
      : typeof req.body?.dmsFriendsOnly === 'boolean' ? (req.body.dmsFriendsOnly ? 'friends' : 'open') : null;
    if (wanted && wanted !== privacyOf(req.user.id).dms) {
      transaction(() => {
        if (wanted === 'requests') q.acceptAllDms.run(req.user.id);
        q.setDmsFriendsOnly.run(DM_MODES.indexOf(wanted), req.user.id);
      });
      dmsChanged(null, req.user.id);
    }
    return privacyOf(req.user.id);
  }));

  // Deleting an account closes it at once: signed out everywhere, no notifications, out of every call, shown as away.
  // Its servers and chats stay as they are, and signing in within accountGraceMs (7 days) brings it all back. After
  // that, deleteAccountNow removes the person, their sign-ins, memberships, blocks and the servers they own. Their
  // messages in other servers and chats stay, shown as from "Deleted user".
  app.delete('/api/me', auth, signLimit, route(async req => {
    const stored = q.passwordOf.get(req.user.id).password;
    if (!await checkPassword(String(req.body.password ?? ''), stored)) fail(401, 'That password is not right.');
    if (!q.session.get(req.tokenHash, sessionCutoff()) || q.passwordOf.get(req.user.id)?.password !== stored) fail(401, 'Please sign in again.');
    factors.verify(req.user.id, req.body.factor);
    if (accountGraceMs <= 0) {
      await deleteAccountNow(req.user.id);
      return { restoreEmail: legal.email ?? null };
    }
    const deleteAt = now() + accountGraceMs;
    const servers = q.groupsOf.all(req.user.id);
    const joinedRooms = servers.flatMap(g => q.rooms.all(g.id));
    const chats = q.chatsOf.all(req.user.id);
    transaction(() => {
      q.closeAccount.run(deleteAt, req.user.id);
      q.deleteSessionsOf.run(req.user.id);
      db.prepare('DELETE FROM push_devices WHERE user_id = ?').run(req.user.id); // made by push.mjs, after q
    });
    lastSeen.delete(req.user.id);
    wentAway.delete(req.user.id);
    handover.forget(req.user.id);
    activities.stop(req.user.id);
    streams.delete(req.user.id);
    desktopListening.delete(req.user.id);
    presenceChanged(req.user.id);
    await Promise.all([...joinedRooms.map(room => liveKit.removeParticipant(voiceRoom(room.id), req.user.id)),
      ...chats.map(c => liveKit.removeParticipant(callRoom(c.id), req.user.id))]);
    return { deleteAt, restoreEmail: legal.email ?? null };
  }));

  /** Whether [userId]'s account was closed for deletion, and is now back (signing in within the 7 days). */
  function cancelDeletion(userId) {
    return q.cancelDeletion.run(userId).changes > 0;
  }

  // Accounts whose 7 days are over are deleted for good, a few at a time, every hour (and a minute after starting).
  async function deleteDueAccounts() {
    if (db.isOpen === false) return clearInterval(deletionTimer);
    try {
      for (const { id } of q.dueForDeletion.all(now())) await deleteAccountNow(id);
    } catch (error) {
      console.error('Deleting a closed account failed:', error.message);
    }
  }
  setTimeout(() => { if (db.isOpen !== false) void deleteDueAccounts(); }, Math.min(60e3, deletionCheckMs)).unref();
  const deletionTimer = setInterval(deleteDueAccounts, deletionCheckMs).unref();

  async function deleteAccountNow(userId) {
    const req = { user: { id: userId } };
    const currentName = nameOfUser.get(req.user.id)?.username;
    const ownedRooms = q.roomsOwnedBy.all(req.user.id);
    const servers = q.groupsOf.all(req.user.id);
    const joinedRooms = servers.flatMap(g => q.rooms.all(g.id));
    const chats = q.chatsOf.all(req.user.id).map(g => ({ id: g.id, people: q.members.all(g.id).map(m => m.id) }));
    transaction(() => {
      q.handOverChats.run(req.user.id);
      q.keepMessages.run(req.user.id);
      q.keepPictures.run(req.user.id);
      q.clearCrashReports.run(req.user.id);
      q.deleteUser.run(req.user.id);
      spotifyLinked.delete(req.user.id);
      desktopListening.delete(req.user.id);
    });
    forgetName(currentName);
    growth.removed(req.user.id);
    // Out of the servers that stay: without it their dashboards' member counts would be off from here on.
    for (const g of servers) dashboard.record(g.id, 'leave', req.user.id, { removed: true });
    // Everyone following their servers (deleted with them, or one member fewer) and chats hears at once, as when a
    // server is deleted, instead of waiting out their 25-second wait into a "not found".
    for (const g of [...servers, ...chats]) groupChanged(g.id);
    for (const c of chats) for (const id of c.people) if (id !== req.user.id) dmsChanged(null, id);
    lastSeen.delete(req.user.id);
    wentAway.delete(req.user.id);
    handover.forget(req.user.id);
    activities.stop(req.user.id);
    streams.delete(req.user.id);
    announcedLive.delete(req.user.id);
    linked.delete(req.user.id);
    await Promise.all([...ownedRooms.map(room => liveKit.removeAll(voiceRoom(room.id))),
      ...joinedRooms.map(room => liveKit.removeParticipant(voiceRoom(room.id), req.user.id)),
      // And out of any call they were in: the pass for it would otherwise work for hours yet.
      ...chats.map(c => liveKit.removeParticipant(callRoom(c.id), req.user.id))]);
  }

  // ---------- Profile pictures ----------
  // The app makes a still picture small and square before sending it, as the raw image bytes (PNG, JPEG or WebP).
  // GIFs are sent as they are, so they stay animated. Up to 5 MB either way.
  const MAX_AVATAR_BYTES = 5 * 1024 * 1024;
  const MAX_BANNER_BYTES = 10 * 1024 * 1024;
  const avatarBody = express.raw({ type: () => true, limit: MAX_AVATAR_BYTES });
  const readAvatar = (req, res, next) => avatarBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Profile pictures can be up to 5 MB.') : error));
  const imageType = bytes => {
    if (/^GIF8[79]a$/.test(bytes.subarray(0, 6).toString('latin1'))) return 'image/gif';
    if (bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
    if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return 'image/jpeg';
    if (bytes.subarray(0, 4).toString('latin1') === 'RIFF' && bytes.subarray(8, 12).toString('latin1') === 'WEBP') return 'image/webp';
  };
  // The uploader stays on record. A server has its own identity, even when the uploader is
  // a friend. Membership is checked again for every read, including signed video links.
  const serverAudience = `FROM server_stories s JOIN groups g ON g.id = s.group_id
    JOIN members m ON m.group_id = s.group_id AND m.user_id = @me`;
  const serverMine = '(s.author = @me OR g.owner_id = @me)';
  const activeStories = db.prepare(`SELECT s.id AS id, NULL AS serverId,
    CASE WHEN s.official THEN 'destinova' ELSE s.author END AS author,
    CASE WHEN s.official THEN 'Destinova' ELSE u.username END AS username, s.author = @me AS mine, s.expires, v.story IS NOT NULL AS seen,
    s.type LIKE 'video/%' AS video
    FROM stories s JOIN users u ON u.id = s.author
    LEFT JOIN story_views v ON v.story = s.id AND v.viewer = @me
    WHERE s.expires > @at AND (s.official = 1 OR s.author IN (SELECT friend_id FROM friends WHERE user_id = @me UNION SELECT @me))
    UNION ALL
    SELECT s.id, g.id, 'server:' || g.id, g.name, ${serverMine}, s.expires, v.story IS NOT NULL, s.type LIKE 'video/%'
    ${serverAudience}
    LEFT JOIN server_story_views v ON v.story = s.id AND v.viewer = @me
    WHERE s.expires > @at
    ORDER BY expires, id`);
  const visibleStory = db.prepare(`SELECT type, author, author = @me AS mine, NULL AS serverId FROM stories
    WHERE id = @id AND expires > @at
    AND (official = 1 OR author = @me OR EXISTS (SELECT 1 FROM friends WHERE user_id = @me AND friend_id = author))
    UNION ALL
    SELECT s.type, s.author, ${serverMine}, s.group_id ${serverAudience}
    WHERE s.id = @id AND s.expires > @at`);
  const personalStories = storyStore(db, media.dir + '-stories');
  const serverStories = storyStore(db, media.dir + '-server-stories', { server: true });
  const storyStores = [personalStories, serverStories];
  function storyFor(id, me) {
    const story = visibleStory.get({ id, me, at: now() });
    if (!story) fail(404, 'Story unavailable.');
    return { ...story, store: story.serverId ? serverStories : personalStories };
  }
  for (const store of storyStores) store.sweep();
  const cleanupStories = setInterval(() => {
    if (db.isOpen === false) return clearInterval(cleanupStories);
    try { for (const store of storyStores) store.sweep(); }
    catch (error) { console.error('Story cleanup failed:', error.message); }
  }, 60000).unref();

  const storyBody = express.raw({ type: () => true, limit: 10 * 1024 * 1024 });
  const readStory = (req, res, next) => storyBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Stories can be up to 10 MB.') : error));
  const storyLimit = limiter(30, 3600e3, req => req.user.id);
  function checkStoryAuthor(req, official) {
    if (official && !moderation.isOwner(req.user)) fail(403, 'Only the owner can post as Destinova.');
    if (req.params.groupId) {
      if (!features.on(req.user).includes(SERVER_STORIES)) fail(403, 'Server stories are unavailable.');
      allowedGroup(req, 'manage_server');
    }
  }
  const checkStory = (req, official) => {
    checkStoryAuthor(req, official);
    const layers = req.get('x-story-layers');
    if (layers && !validLayers(layers)) fail(400, 'Invalid story elements.');
    const { groupId } = req.params;
    return { layers, target: { official, groupId }, store: groupId ? serverStories : personalStories };
  };
  const postStory = official => route(async req => {
    const { layers, target, store } = checkStory(req, official);
    const type = Buffer.isBuffer(req.body) && imageType(req.body);
    if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
    await moderation.checkPicture(req.body, type, req.user, { where: 'a story', groupId: target.groupId });
    // Membership and roles may have changed during upload or moderation.
    checkStoryAuthor(req, official);
    return { id: store.save(req.user.id, type, req.body, layers, target) };
  });
  app.post('/api/stories', auth, storyLimit, readStory, postStory(false));
  app.post('/api/destinova/stories', auth, storyLimit, readStory, postStory(true));
  app.post('/api/groups/:groupId/stories', auth, storyLimit, readStory, postStory(false));
  // A video (MP4, MOV or WebM), like one sent in a chat: written straight to a file and checked from a few of its
  // frames. A copy that plays everywhere takes its place once it's made.
  const shrinkStory = (store, id) => store.shrink(id, media.shrinkStory)
    .catch(error => console.error(`Story ${id} kept its first video:`, error.message));
  const postStoryVideo = official => route(async req => {
    const { layers, target, store } = checkStory(req, official);
    const got = await media.receive(req, randomUUID(), MAX_VIDEO_BYTES, () => new ApiError(413, 'Videos can be up to 250 MB.'));
    let id;
    try {
      const type = got.size ? videoType(got.head) : undefined;
      if (!type) fail(400, 'Choose an MP4, MOV or WebM video.');
      const seen = await media.look(got.name); // null without ffmpeg here: then the app's own check has to do
      // A little over is fine: cameras stop a moment late.
      if (seen?.length > STORY_SECONDS + 1) fail(400, `Story videos can be up to ${STORY_SECONDS} seconds.`);
      if (seen && !seen.poster) fail(400, 'That video can’t be opened. Choose another one.');
      await moderation.checkVideo(() => media.frames(got.name, { length: seen?.length }), req.user,
        { where: 'a story', groupId: target.groupId });
      checkStoryAuthor(req, official);
      id = store.saveVideo(req.user.id, type, media.pathOf(got.name), seen?.poster, layers, target);
    } catch (error) {
      media.remove(got.name);
      throw error;
    }
    void shrinkStory(store, id);
    return { id };
  });
  app.post('/api/stories/videos', auth, storyLimit, postStoryVideo(false));
  app.post('/api/destinova/stories/videos', auth, storyLimit, postStoryVideo(true));
  app.post('/api/groups/:groupId/stories/videos', auth, storyLimit, postStoryVideo(false));
  if (mediaDir) for (const store of storyStores) for (const id of store.unshrunk()) void shrinkStory(store, id);
  app.get('/api/stories/:id', auth, (req, res, next) => {
    const id = req.params.id;
    const story = storyFor(id, req.user.id);
    const layers = story.store.layers(id);
    if (layers) res.set('x-story-layers', layers);
    // A video's first frame: apps from before video stories show it as a picture story, the others until it plays.
    const video = story.type.startsWith('video/');
    const file = video ? story.store.poster(id) : story.store.path(id);
    if (!file) return next(new ApiError(404, 'Story unavailable.'));
    res.set({ 'cache-control': 'private, no-store', 'content-type': video ? 'image/jpeg' : story.type })
      .sendFile(file, { cacheControl: false, lastModified: false, dotfiles: 'allow' });
  });
  const visibleVideo = (id, me) => {
    const story = storyFor(id, me);
    if (!story.type.startsWith('video/')) fail(404, 'Story unavailable.');
    return story;
  };
  // `copy`: 'small' for the copy that plays everywhere, '' for the video as it was sent.
  const sendStoryVideo = (res, next, id, { store, type }, copy) => {
    res.set({ 'cache-control': 'private, no-store', 'content-type': copy ? 'video/mp4' : type });
    res.sendFile(store.path(id) + (copy && '.small'), { cacheControl: false, lastModified: false, dotfiles: 'allow' }, error => {
      if (error && !res.headersSent) next(error.code === 'ENOENT' || error.status === 404 ? new ApiError(404, 'Story unavailable.') : error);
    });
  };
  // A link that plays a story's video, for players that can't send the sign-in header (see media.mjs)…
  app.get('/api/stories/:id/stream', auth, route(req => {
    const id = req.params.id;
    const { store } = visibleVideo(id, req.user.id);
    return { url: `/api/stories/${id}/play?${media.signed(`story:${id}`, req.user.id, store.small(id) ? 'small' : '')}` };
  }));
  // …what it plays, in parts as the player asks for them…
  app.get('/api/stories/:id/play', (req, res, next) => {
    try {
      const id = req.params.id, me = String(req.query.u);
      const copy = media.opened(`story:${id}`, req.query, /^small$/);
      // They may have been unfriended or suspended since the link was made.
      const user = copy === undefined ? null : q.userById.get(me);
      if (!user || moderation.suspension(user)) fail(403, 'That link has run out. Open the story again.');
      sendStoryVideo(res, next, id, visibleVideo(id, me), copy);
    } catch (error) {
      next(error);
    }
  });
  // …and the video itself, where streaming it doesn't work.
  app.get('/api/stories/:id/video', auth, (req, res, next) => {
    try {
      const id = req.params.id;
      const story = visibleVideo(id, req.user.id);
      sendStoryVideo(res, next, id, story, story.store.small(id) ? 'small' : '');
    } catch (error) {
      next(error);
    }
  });
  // The uploader and, for server posts, the server owner can take it down and see viewers.
  app.delete('/api/stories/:id', auth, route(req => {
    const id = req.params.id;
    const story = storyFor(id, req.user.id);
    if (!story.mine || !story.store.remove(id, story.author)) fail(404, 'Story unavailable.');
  }));
  app.get('/api/stories/:id/viewers', auth, route((req, res) => {
    const id = req.params.id;
    const story = storyFor(id, req.user.id);
    if (!story.mine) fail(404, 'Story unavailable.');
    res.set('cache-control', 'private, no-store');
    return { viewers: story.store.viewers(id, req.user.id) };
  }));
  app.post('/api/stories/:id/view', auth, route(req => {
    const id = req.params.id;
    storyFor(id, req.user.id).store.view(id, req.user.id);
  }));

  app.put('/api/me/avatar', auth, limiter(30, 3600e3, req => req.user.id),
    readAvatar, route(async req => {
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const type = bytes.length && imageType(bytes);
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      await moderation.checkPicture(bytes, type, req.user, { where: 'a profile picture' });
      q.putAvatar.run(req.user.id, bytes, type, now());
    }));
  app.put('/api/me/status', auth, limiter(60, 600e3, req => req.user.id), route(req => {
    const status = String(req.body.status ?? '');
    if (!STATUSES.includes(status)) fail(400, 'Choose online, idle, do not disturb or offline.');
    const same = status === req.user.status && !away.has(req.user.id);
    q.setStatus.run(status, req.user.id);
    if (status !== req.user.status) activities.statusChanged(req.user.id, status);
    away.delete(req.user.id); // choosing a status means they're here
    handover.awaySaid(req.user.id);
    if (!same) presenceChanged(req.user.id);
    return { status };
  }));
  // The app says whether you've stepped away (see `away` above). Only tells the others when what they see changes.
  app.put('/api/me/away', auth, limiter(120, 600e3, req => req.user.id), route(req => {
    if (typeof req.body.away !== 'boolean') fail(400, 'Bad request.');
    const before = statusOf(req.user.id, req.user.status);
    if (req.body.away) away.add(req.user.id);
    else away.delete(req.user.id);
    handover.awaySaid(req.user.id);
    const shown = statusOf(req.user.id, req.user.status);
    if (shown !== before) presenceChanged(req.user.id);
    return { away: req.body.away, status: shown };
  }));
  // Your custom status: up to 60 characters of text (no swearing or slurs) and/or one emoji (an ordinary one, or a custom one as <:name:id>:
  // yours or a server's), clearing itself after `clearAfter` minutes if given (up to 30 days). Neither text nor emoji
  // clears it.
  app.put('/api/me/custom-status', auth, limiter(60, 600e3, req => req.user.id), route(req => {
    const clean = value => String(value ?? '').replace(/[\p{Cc}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/gu, ' ').trim();
    const text = clean(req.body.text);
    const emoji = clean(req.body.emoji);
    if ([...text].length > 60) fail(400, 'A custom status can be up to 60 characters.');
    // Shown everywhere you are, so the built-in profanity filter (word-filter.mjs) always applies to it.
    if (hasProfanity(text)) fail(400, 'Your custom status can’t have swearing or slurs in it.');
    if (CUSTOM_EMOJI_TOKEN.test(emoji)) {
      const id = emoji.slice(emoji.lastIndexOf(':') + 1, -1);
      if (!eq.one.get(id) && !ueq.one.get(id)) fail(400, 'That emoji no longer exists.');
    } else if ([...emoji].length > 16 || /\s/u.test(emoji)) fail(400, 'Choose one emoji.');
    const minutes = req.body.clearAfter;
    if (minutes != null && !(Number.isFinite(minutes) && minutes > 0 && minutes <= 30 * 24 * 60)) fail(400, 'Bad time to clear it.');
    const until = text || emoji ? (minutes != null ? now() + Math.round(minutes * 60e3) : null) : null;
    q.setCustomStatus.run(text || null, emoji || null, until, req.user.id);
    if (text || emoji) customStatuses.set(req.user.id, { text: text || null, emoji: emoji || null, until });
    else customStatuses.delete(req.user.id);
    presenceChanged(req.user.id);
    return { customStatus: customStatusOf(req.user.id) };
  }));
  app.put('/api/me/game-history', auth, limiter(60, 600e3, req => req.user.id), route(req => {
    const enabled = req.body?.enabled;
    if (typeof enabled !== 'boolean') fail(400, 'Choose whether to share game history.');
    activities.setHistory(req.user, enabled);
    return { enabled };
  }));
  // What you're doing (the Windows app finds the game running, or an app you added in Settings): { name, kind, since,
  // icon } — kind 'playing' (a game) or 'using' (an app you added); since: when it started, ms, at most a day back;
  // icon: the program's icon, a small PNG in base64 (optional). Or { name: null } when you stopped. The name is up to
  // 64 characters, no swearing or slurs (you can write your own, and a game's name comes from its folder). Only told to
  // others when it changes; the app also repeats it periodically to confirm the game is still running.
  app.put('/api/me/activity', auth, limiter(120, 600e3, req => req.user.id), route(req => {
    const raw = req.body?.name;
    if (raw !== null && typeof raw !== 'string') fail(400, 'Choose a game or app name.');
    const name = (raw ?? '').replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/gu, ' ').trim();
    if ([...name].length > 64) fail(400, 'That name is too long.');
    if (name && hasProfanity(name)) fail(400, 'That name can’t have swearing or slurs in it.');
    if (!name) {
      activities.stop(req.user.id, req.tokenHash);
      return { activity: null };
    }
    const kind = req.body.kind ?? 'playing'; // older apps only sent games
    if (kind !== 'using' && kind !== 'playing') fail(400, 'Choose whether you are playing a game or using an app.');
    let icon = null;
    if (req.body.icon != null) {
      icon = typeof req.body.icon === 'string' ? Buffer.from(req.body.icon, 'base64') : Buffer.alloc(0);
      const png = icon.length > 8 && icon.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));
      if (!png || icon.length > 20e3) fail(400, 'The icon must be a small PNG.');
    }
    const iconId = icon && createHash('sha256').update(icon).digest('base64url').slice(0, 16);
    activities.report(req.user, req.tokenHash, { run: req.activityRun, name, kind, since: Number(req.body.since), icon, iconId });
    return { activity: activityOf(req.user.id, req.user.status) };
  }));
  // You're sharing your screen in a call: { room: id } (a server's voice room you can join) or { call: id } (a DM's or
  // group chat's call); neither when you stopped. Only told to others when it starts, moves or stops; the app says it
  // again every couple of minutes while it lasts (see `streams`). The start is kept while it's the same call.
  app.put('/api/me/streaming', auth, limiter(120, 600e3, req => req.user.id), route(req => {
    const before = streams.get(req.user.id);
    const roomId = typeof req.body?.room === 'string' ? req.body.room : null;
    const chatId = !roomId && typeof req.body?.call === 'string' ? req.body.call : null;
    if (!roomId && !chatId) {
      if (before?.session === req.tokenHash && streams.delete(req.user.id)) activityChanged(req.user.id);
      return { streaming: null };
    }
    if (roomId) {
      const room = q.room.get(roomId);
      const group = room && q.group.get(room.group_id);
      if (!group || !q.member.get(group.id, req.user.id) || !inRoomAllowed(room, group, req.user.id)) fail(404, 'That room was not found.');
    } else {
      const group = q.group.get(chatId);
      if (!group || group.kind === 'server' || !q.member.get(group.id, req.user.id)) fail(404, 'That conversation was not found.');
    }
    const same = before?.session === req.tokenHash && before.roomId === roomId && before.chatId === chatId;
    const lapsed = before && now() - before.at > STREAM_MS;
    streams.set(req.user.id, { session: req.tokenHash, roomId, chatId, since: same && !lapsed ? before.since : now(), at: now() });
    if (!same || lapsed) activityChanged(req.user.id);
    return { streaming: streamingOf(req.user.id, req.user.status, req.user.id) };
  }));
  const streamChat = createStreamChat();
  app.post('/api/me/stream-chat', auth, limiter(12, 60000, req => req.user.id), route(req => {
    const twitch = twitchChannel(req.body.twitch), youtube = youtubeChannel(req.body.youtube);
    if (twitch === undefined || youtube === undefined || !(twitch || youtube)) fail(400, 'Check your chat channels.');
    const { count, seconds, commands } = req.body;
    if (!Number.isInteger(count) || count < 1 || count > 15 ||
        !Number.isInteger(seconds) || seconds < 0 || seconds > 300) fail(400, 'Check your chat settings.');
    const ticket = streamChat.open(req.user.id, { twitch, youtube, count, seconds, commands: commands === true });
    if (!ticket) fail(503, 'Stream chat is busy. Try again later.');
    return { ticket };
  }));
  app.get('/api/stream-chat', route(req => {
    const rows = streamChat.read(req.get('x-stream-chat'));
    if (!rows) fail(404, 'Stream chat expired.');
    return { rows };
  }));

  // Your Twitch and YouTube channels, to show "Streaming now" with a link while one is live: { twitch, youtube }, each
  // its name, @handle or link as typed (null or empty: none), and `show`: whether they're also on your profile card
  // all the time (left out: as it was). Answers with them as kept, and what's live right now.
  const channelsOf = userId => ({ twitch: linked.get(userId)?.twitch ?? null, youtube: linked.get(userId)?.youtube ?? null });
  const showsChannels = userId => linked.get(userId)?.show ?? q.showsChannels.get(userId)?.on_ !== 0;
  app.get('/api/me/channels', auth, route(req =>
    ({ channels: channelsOf(req.user.id), show: showsChannels(req.user.id), live: liveOf(req.user.id, req.user.status) })));
  app.put('/api/me/channels', auth, limiter(30, 600e3, req => req.user.id), route(async req => {
    const twitch = twitchChannel(req.body?.twitch), youtube = youtubeChannel(req.body?.youtube);
    if (twitch === undefined) fail(400, 'That doesn’t look like a Twitch channel. Use its name or its twitch.tv link.');
    if (youtube === undefined) fail(400, 'That doesn’t look like a YouTube channel. Use its @handle or its youtube.com link.');
    const id = req.user.id;
    const before = channelsOf(id), wasLive = JSON.stringify(liveOf(id, req.user.status));
    const show = typeof req.body?.show === 'boolean' ? req.body.show : showsChannels(id);
    // A mistyped Twitch name is said at once (only known with Twitch's API).
    if (twitch && twitch !== before.twitch && await liveChannels.exists?.('twitch', twitch) === false) {
      fail(400, `There’s no Twitch channel called “${twitch}”.`);
    }
    q.setChannels.run(twitch, youtube, show ? 1 : 0, id);
    if (twitch || youtube) linked.set(id, { twitch, youtube, show });
    else linked.delete(id);
    // A new or changed channel is looked at right away, so it shows at once when it's live.
    await Promise.all(STREAM_SITES.map(on => {
      if (before[on] === channelsOf(id)[on]) return null;
      liveState.delete(`${id}:${on}`);
      return checkLive(id, on);
    }));
    const live = liveOf(id, req.user.status);
    if (JSON.stringify(live) !== wasLive) activityChanged(id);
    return { channels: channelsOf(id), show, live };
  }));
  // Your Spotify account, for "Listening on Spotify" (see spotify.mjs and `spotifyLinked`): { ready: whether this
  // server has Spotify set up, linked, name: the account's name, show: whether what you play shows, listening: what's
  // playing now, as others see it }.
  const mySpotify = (userId, status) => {
    const linkedSpotify = spotifyLinked.get(userId);
    const listening = linkedSpotify && listeningOf(userId, status);
    return { ready: spotify.ready, linked: Boolean(linkedSpotify), ...(linkedSpotify?.name && { name: linkedSpotify.name }),
      show: showsSpotifyFor(userId), ...(listening && { listening }) };
  };
  app.get('/api/me/spotify', auth, route(req => mySpotify(req.user.id, req.user.status)));
  // Linking: the app opens { url } in the browser; Spotify sends it back to /spotify-auth with [state], which says
  // whose account it's for (for 10 minutes, once).
  const spotifyStates = new Map(); // state → { userId, at }
  const spotifyRedirect = req => `${/^(localhost|127\.)/.test(req.get('host') ?? '') ? req.protocol : 'https'}://${req.get('host')}/spotify-auth`;
  app.post('/api/me/spotify/link', auth, limiter(20, 600e3, req => req.user.id), route(req => {
    if (!spotify.ready) fail(503, 'Spotify isn’t set up on this server yet.');
    for (const [state, asked] of spotifyStates) if (now() - asked.at > 10 * 60e3) spotifyStates.delete(state);
    if (spotifyStates.size > 5000) fail(429, 'Too many people are linking Spotify right now. Try again in a minute.');
    const state = randomBytes(24).toString('base64url');
    spotifyStates.set(state, { userId: req.user.id, at: now() });
    return { url: spotify.authorizeUrl(state, spotifyRedirect(req)) };
  }));
  // Spotify sends the browser back here. First a page asking whether to link it to this Destinova account (by name):
  // the link to Spotify's sign-in can be sent to someone else, who would otherwise link their Spotify to the sender's
  // account without knowing, and show the sender what they listen to. Pressing Link (a POST) does it.
  const spotifyAnswer = [limiter(30 * loose, 60e3), express.urlencoded({ extended: false, limit: '8kb' })];
  app.all('/spotify-auth', ...spotifyAnswer, async (req, res, next) => {
    if (req.method !== 'GET' && req.method !== 'POST') return next();
    const given = req.method === 'POST' ? req.body ?? {} : req.query;
    const html = value => String(value).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
    const page = (title, text) => res.set({ 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' }).type('html')
      .send('<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
        + `<title>Destinova</title><body style="font-family:system-ui;background:#111;color:#eee;text-align:center;padding:40px">`
        + `<h2>${title}</h2><p>${text}</p></body>`);
    const state = typeof given.state === 'string' ? given.state : '';
    const asked = spotifyStates.get(state);
    const code = typeof given.code === 'string' ? given.code : '';
    const owner = asked && now() - asked.at <= 10 * 60e3 && q.userById.get(asked.userId);
    if (req.method === 'GET' && owner && !given.error && code && code.length <= 2000 && spotify.ready) {
      return page(`Link Spotify to ${html(seenName(owner.username))}?`,
        `Your Spotify account will be linked to the Destinova account <b>${html(owner.username)}</b>, which can then show what you’re listening to. `
        + 'Only go on if that’s your account.'
        + `<form method="post" action="/spotify-auth" style="margin-top:24px"><input type="hidden" name="state" value="${html(state)}">`
        + `<input type="hidden" name="code" value="${html(code)}">`
        + '<button style="font:inherit;padding:10px 28px;border:0;border-radius:8px;background:#1db954;color:#000;font-weight:600;cursor:pointer">Link</button></form>');
    }
    spotifyStates.delete(state);
    if (!owner) return page('That link has run out', 'Go back to Destinova and press Link again.');
    if (given.error) return page('Spotify wasn’t linked', 'You can close this and go back to Destinova.');
    if (!code || code.length > 2000 || !spotify.ready) return page('Spotify wasn’t linked', 'Go back to Destinova and try again.');
    try {
      const got = await spotify.exchange(code, spotifyRedirect(req));
      const account = await spotify.profile(got.access);
      if (!got.refresh) throw new Error('Spotify sign-in: no refresh token');
      if (!q.userById.get(asked.userId)) return page('Spotify wasn’t linked', 'That Destinova account is gone.');
      q.setSpotify.run(spotify.seal(got.refresh), account.name || null, asked.userId);
      const show = q.showsSpotify.get(asked.userId)?.on_ !== 0;
      spotifyLinked.set(asked.userId, { refresh: got.refresh, name: account.name || null, show, access: got.access,
        expiresAt: got.expiresAt, at: 0, fails: 0, notBefore: 0, playing: null });
      void checkSpotify(asked.userId); // shows at once if something's playing
      return page('Spotify linked', `${account.name ? `Linked as ${account.name.replace(/[<>&"]/g, '')}. ` : ''}You can close this and go back to Destinova.`);
    } catch (error) {
      console.error('Spotify link:', error.message);
      // An app in Spotify's development mode only lets in the accounts added to it in Spotify's dashboard.
      if (error.status === 403) {
        return page('This Spotify account can’t be linked yet', 'Destinova’s Spotify connection is still in testing, and only works for accounts that have been added to it. Ask Destinova’s team to add yours.');
      }
      return page('Spotify wasn’t linked', 'Spotify didn’t answer as expected. Go back to Destinova and try again.');
    }
  });
  // What the Spotify app on your computer is playing: { window: its window's title, "Artist - Song" }, or {} when
  // nothing is (the Windows app reads it every few seconds, and says it again every minute while it lasts). Kept only
  // while you show what you listen to (`show` below).
  app.put('/api/me/listening', auth, limiter(240, 600e3, req => req.user.id), route(req => {
    const text = String(req.body?.window ?? '').replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/gu, ' ').trim();
    const at = text.indexOf(' - ');
    const before = desktopListening.get(req.user.id);
    const cut = (t, max) => { const c = [...t.trim()]; return c.length > max ? c.slice(0, max - 1).join('') + '…' : c.join(''); };
    const title = at > 0 && [...text].length <= 300 ? cut(text.slice(at + 3), 120) : '';
    if (!title || !showsSpotifyFor(req.user.id)) {
      if (before?.session === req.tokenHash && desktopListening.delete(req.user.id)) activityChanged(req.user.id);
      return { listening: null };
    }
    const artist = cut(text.slice(0, at), 120);
    const same = before?.session === req.tokenHash && before.title === title && before.artist === artist && now() - before.at <= LISTEN_MS;
    desktopListening.set(req.user.id, { session: req.tokenHash, title, artist, started: same ? before.started : now(), at: now() });
    if (!same) activityChanged(req.user.id);
    return { listening: listeningOf(req.user.id, req.user.status) };
  }));
  // { show }: whether what you play on Spotify shows to others.
  app.put('/api/me/spotify', auth, limiter(30, 600e3, req => req.user.id), route(req => {
    if (typeof req.body?.show !== 'boolean') fail(400, 'Say whether to show it.');
    const linkedSpotify = spotifyLinked.get(req.user.id);
    const was = Boolean(linkedSpotify?.show && linkedSpotify.playing);
    q.setShowSpotify.run(req.body.show ? 1 : 0, req.user.id);
    if (linkedSpotify) {
      linkedSpotify.show = req.body.show;
      if (!req.body.show) linkedSpotify.playing = null;
      else linkedSpotify.at = 0; // looked at in the next few seconds
    }
    if (!req.body.show && desktopListening.delete(req.user.id)) activityChanged(req.user.id);
    else if (was && !req.body.show) activityChanged(req.user.id);
    return mySpotify(req.user.id, req.user.status);
  }));
  app.delete('/api/me/spotify', auth, route(req => {
    if (spotifyLinked.has(req.user.id)) dropSpotify(req.user.id);
    else q.setSpotify.run(null, null, req.user.id);
    return mySpotify(req.user.id, req.user.status);
  }));
  const knowsUser = (me, id) => id === me || q.isFriend.get(me, id) || q.request.get(me, id)
    || q.request.get(id, me) || q.sharesAny.get(id, me);
  // A stale icon request must not fetch a different program's icon, or reveal hidden activity.
  app.get('/api/users/:userId/activity-icon', auth, (req, res, next) => {
    const id = req.params.userId, me = req.user.id;
    const playing = activities.get(id);
    if (!playing?.icon || (req.query.v != null && req.query.v !== playing.iconId)
        || hidesFrom(id, me) || !knowsUser(me, id) || !activityOf(id, q.userById.get(id)?.status)) {
      return next(new ApiError(404, 'No icon.'));
    }
    res.set({ 'content-type': 'image/png', 'cache-control': 'private, max-age=86400', etag: `"${playing.iconId}"` });
    if (req.get('if-none-match') === `"${playing.iconId}"`) return res.status(304).end();
    res.end(playing.icon);
  });
  app.delete('/api/me/avatar', auth, route(req => { q.dropAvatar.run(req.user.id); }));

  // A new name. The #tag stays the same when nobody else has the new name with it; otherwise you get a new one.
  app.put('/api/me/name', auth, limiter(10, 3600e3, req => req.user.id), route(req => {
    const me = q.userById.get(req.user.id);
    if (me.email.endsWith('invalid')) fail(403, 'This account’s name can’t be changed.');
    const name = validName(req.body?.name);
    // The 4 numbers after the #: the ones you chose, if nobody else has them with this name; else they stay when free.
    const chosen = req.body?.tag == null || req.body.tag === '' ? null : String(req.body.tag).trim();
    if (chosen != null && (!/^\d{4}$/.test(chosen) || chosen === '0000')) fail(400, 'The number after the # is 4 digits, 0001 to 9999.');
    if (chosen != null && q.usernameTaken.get(`${name}#${chosen}`, me.id)) fail(409, `${name}#${chosen} is taken. Try other numbers.`);
    const tag = chosen ?? /#(\d{4})$/.exec(me.username)?.[1] ?? null;
    const username = newHandle(name, tag, me.id);
    if (username !== me.username) {
      q.rename.run(username, me.id);
      refreshName(me);
    }
    return { user: publicUser(q.userById.get(me.id)) };
  }));

  // The name people see (or none: the name part of your username shows).
  app.put('/api/me/display-name', auth, limiter(20, 3600e3, req => req.user.id), route(req => {
    const me = q.userById.get(req.user.id);
    if (me.email.endsWith('invalid')) fail(403, 'This account’s name can’t be changed.');
    q.setDisplayName.run(validDisplayName(req.body?.displayName), me.id);
    refreshName(me);
    return { user: publicUser(q.userById.get(me.id)) };
  }));

  // The font your name shows in for everyone (one of NAME_FONTS, which the apps carry), or null for the app's own.
  app.put('/api/me/name-font', auth, limiter(30, 3600e3, req => req.user.id), route(req => {
    const font = req.body?.nameFont ?? null;
    if (font !== null && !NAME_FONTS.includes(font)) fail(400, 'Unknown font.');
    q.setNameFont.run(font, req.user.id);
    refreshName(req.user);
    return { user: publicUser(q.userById.get(req.user.id)) };
  }));

  // Anyone signed in can see anyone's picture, by username (the app shows people by name everywhere). The answer has
  // an ETag, so the app's regular re-checks get a short "not modified" instead of the whole picture again. Browsers may
  // keep it too, but have to ask before each use: a picture that was changed, or taken down, doesn't show again.
  // With ?still=1 a moving one (a GIF) comes as its first frame, a PNG, and x-moving says so: that's all the apps show of
  // it nearly everywhere, and they fetch the picture itself (up to 5 MB) only where it plays.
  const avatarVersion = avatar => (avatar ? `"${avatar.updated_at.toString(36)}"` : null);
  // Someone's picture as it is now, to send, or null without one. `still`: a moving one (a GIF) as its first frame. That's
  // made the first time, and by then the picture may have been changed or taken away: then it starts over. (`patient`: see
  // avatarStill.)
  async function avatarNow(username, still, patient = false) {
    for (;;) {
      const at = q.avatarAt.get(username); // the picture itself (up to 5 MB) is only read to send it
      if (!at) return null;
      const frame = still ? await copies.avatarStill(at.user_id, at.updated_at, { patient }) : null;
      const avatar = frame ? q.avatarAt.get(username) : q.avatar.get(username);
      if (avatar?.updated_at !== at.updated_at) continue;
      return frame ? { type: 'image/png', bytes: frame, moving: true, at } : { type: avatar.type, bytes: asBuffer(avatar.image), at };
    }
  }
  app.get('/api/avatars/:username', auth, async (req, res) => {
    const { username } = req.params, had = q.avatarAt.get(username);
    const same = had && req.get('if-none-match') === avatarVersion(had);
    const avatar = same ? { at: had } : await avatarNow(username, req.query.still === '1', Boolean(req.get('range')));
    if (!avatar) fail(404, 'No picture.');
    res.set({ etag: avatarVersion(avatar.at), 'last-modified': new Date(avatar.at.updated_at).toUTCString(), 'cache-control': 'private, no-cache' });
    if (same) return res.status(304).end();
    res.set({ 'content-type': avatar.type, ...(avatar.moving && { 'x-moving': '1' }) }).end(avatar.bytes);
  });

  // Which of these people's pictures aren't the ones an app has any more: given { name: the ETag it has, null for none },
  // only the ones that differ come back, with what they are now. The apps check everyone on screen with this at once.
  app.post('/api/avatars/versions', auth, limiter(240, 60e3, req => req.user.id), route(req => {
    const asked = Object.entries(req.body?.versions ?? {});
    if (asked.length > 200) fail(400, 'Ask about 200 people at most.');
    const versions = asked.map(([name, version]) => [name, version, avatarVersion(q.avatarAt.get(name))])
      .filter(([, had, has]) => had !== has).map(([name, , has]) => [name, has]);
    return { versions: Object.fromEntries(versions) };
  }));

  // A profile picture for an iPhone push notification: the app's notification extension shows the sender's picture
  // with the app's logo in its corner (an iOS "communication notification"), but it has no sign-in of its own, so the
  // push carries this link, signed by the server and good for a day. The key is new each start; older links stop.
  const pushPictureKey = randomBytes(32);
  const pushPictureSig = (username, until) =>
    createHmac('sha256', pushPictureKey).update(`${username}\n${until}`).digest('base64url');
  // The link is the same for the whole hour, so a phone that gets several messages can show the picture it has. Rounded
  // down: it's never good for longer than a day. `v` makes it another one once the picture changes.
  function pushPicture(username) {
    const avatar = q.avatarAt.get(username);
    if (!avatar) return null;
    const until = Math.floor(now() / 3600e3) * 3600e3 + 24 * 3600e3;
    return `/api/push-pictures/${encodeURIComponent(username)}?until=${until}&sig=${pushPictureSig(username, until)}&v=${avatar.updated_at.toString(36)}`;
  }
  app.get('/api/push-pictures/:username', async (req, res) => {
    const until = Number(req.query.until);
    const sig = Buffer.from(String(req.query.sig ?? ''));
    const want = Buffer.from(pushPictureSig(req.params.username, String(req.query.until ?? '')));
    if (!(until > now()) || sig.length !== want.length || !timingSafeEqual(sig, want)) fail(404, 'No picture.');
    // A moving one as its first frame, all iOS shows of it: the notification waits for the download.
    const avatar = await avatarNow(req.params.username, true);
    if (!avatar) fail(404, 'No picture.');
    res.set({ 'cache-control': 'private, max-age=3600', 'content-type': avatar.type }).end(avatar.bytes);
  });

  // ---------- Bio and banner ----------
  // What a profile card shows besides the name: a short bio, a banner colour, and when the banner picture last
  // changed (base 36, for GET /api/banners/:userId; absent without one).
  // [viewer]: who looks (themselves by default); a style the owner keeps hidden shows as plain to others.
  // A style they may no longer use after a trial or Supporter expires shows as the plain card.
  const shownCardStyle = (row, style, viewer) => style && shop.cardStyleAllowed(row, style)
    && (!viewer || viewer.id === row.id || shop.cardStyleVisibleTo(viewer, style, row.id)) ? style : null;
  function profileShape(userId, viewer = null) {
    const row = q.profileOf.get(userId) ?? {};
    const bannerAt = q.bannerAt.get(userId)?.updated_at;
    const badges = shownBadges(row);
    const cardStyle = shownCardStyle(row, row.card_style, viewer);
    return { ...(row.bio && { bio: row.bio }), ...(row.banner_color != null && { bannerColor: row.banner_color }),
      ...(bannerAt && { banner: bannerAt.toString(36) }), ...(cardStyle && { cardStyle }),
      ...(row.keep_banner_effect && { keepBannerEffect: true }),
      ...(badges.length && { badges }) };
  }
  // Badges on the profile card: 'admin' for Destinova's admins (the owners and those they made admins; not a server's
  // admins) and 'tester' for the app's testers (everyone who joined during enrollment, and whoever an admin adds in
  // Settings → Admins), 'supporter' for subscribers or those an admin gave it and 'developer' for those an owner
  // gave it. Subscribing makes the badge available, leaving its visibility up to the subscriber.
  const heldBadges = row => [...(moderation.isAdmin(row) ? ['admin'] : []), ...(moderation.isDeveloper(row) ? ['developer'] : []),
    ...(moderation.isTester(row) ? ['tester'] : []),
    ...(moderation.isSupporter(row) || shop.supporterUntil(row.id) ? ['supporter'] : [])];
  const shownBadges = (row, held) => {
    if (!row.badges) return [];
    const chosen = String(row.badges ?? '').split(',');
    return (held ?? heldBadges(row)).filter(b => chosen.includes(b));
  };
  const badgesOf = userId => {
    const row = q.profileOf.get(userId) ?? {};
    const available = heldBadges(row);
    return { available, shown: shownBadges(row, available) };
  };
  // Which of your badges show: { badges: ['admin', 'tester'] } (any you don't hold are left out).
  app.put('/api/me/badges', auth, limiter(120, 3600e3, req => req.user.id), route(req => {
    const wanted = req.body?.badges;
    if (!Array.isArray(wanted)) fail(400, 'Bad request.');
    const held = heldBadges(q.profileOf.get(req.user.id) ?? {});
    q.setBadges.run(held.filter(b => wanted.includes(b)).join(',') || null, req.user.id);
    return { badges: badgesOf(req.user.id), profile: profileShape(req.user.id) };
  }));
  // The style of your profile card: one of the app's styles by name, or one put together in its Customise menu
  // (mix_<colours>_<frame>_<effect>); apps show ones they don't know as the plain card. Null for the plain one.
  function cardChoice(req) {
    const style = req.body?.style ?? null;
    if (style !== null && !(typeof style === 'string' && /^[a-z0-9_-]{1,64}$/.test(style))) fail(400, 'Unknown card style.');
    if (style !== null && !shop.cardStyleAllowed(req.user, style)) fail(403, 'Get this style in the shop first.');
    const keep = req.body?.keepBannerEffect;
    if (keep !== undefined && typeof keep !== 'boolean') fail(400, 'Bad request.');
    return [style === 'plain' ? null : style, keep === undefined ? null : Number(keep)];
  }
  app.put('/api/me/card-style', auth, limiter(120, 3600e3, req => req.user.id), route(req => {
    q.setCardStyle.run(...cardChoice(req), req.user.id);
    return { profile: profileShape(req.user.id) };
  }));
  app.put('/api/me/profile', auth, limiter(60, 3600e3, req => req.user.id), route(req => {
    const bio = String(req.body?.bio ?? '').replace(/\r\n?/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
    if ([...bio].length > 190) fail(400, 'Your bio can be up to 190 characters.');
    const color = req.body?.bannerColor;
    if (color != null && !(Number.isInteger(color) && color >= 0 && color <= 0xFFFFFFFF)) fail(400, 'Bad banner colour.');
    q.setProfile.run(bio || null, color ?? null, req.user.id);
    return { profile: profileShape(req.user.id) };
  }));
  // A banner picture: like a profile picture (PNG, JPEG, WebP or GIF), made wide by the app, but up to 10 MB, as
  // moving banners (GIFs, animated WebP) go up as they are and wide ones are often big.
  const bannerBody = express.raw({ type: () => true, limit: MAX_BANNER_BYTES });
  const readBanner = (req, res, next) => bannerBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Banners can be up to 10 MB.') : error));
  app.put('/api/me/banner', auth, limiter(30, 3600e3, req => req.user.id),
    readBanner, route(async req => {
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const type = bytes.length && imageType(bytes);
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      await moderation.checkPicture(bytes, type, req.user, { where: 'a profile banner' });
      q.putBanner.run(req.user.id, bytes, type, now());
      return { profile: profileShape(req.user.id) };
    }));
  app.delete('/api/me/banner', auth, route(req => {
    q.dropBanner.run(req.user.id);
    return { profile: profileShape(req.user.id) };
  }));
  // With ?w= (see copyWidth) a still one comes no wider than that, where there's such a copy: x-sized says so.
  const bannerCopy = (table, owner, req) => {
    const w = copyWidth(req.query.w);
    return w ? copies.banner(table, owner, w, { patient: Boolean(req.get('range')) }) : null;
  };
  app.get('/api/banners/:userId', auth, async (req, res, next) => {
    const copy = await bannerCopy('banners', req.params.userId, req);
    const banner = q.bannerAt.get(req.params.userId);
    if (!banner) return next(new ApiError(404, 'No banner.'));
    const sized = copy?.at === banner.updated_at && copy; // (or it was changed while the copy was made)
    const version = banner.updated_at.toString(36), etag = `"${version}${sized ? `-${req.query.w}` : ''}"`;
    // Asked for by its version (the apps do), it never changes: browsers needn't ask again. Else they ask each time.
    res.set({ etag, 'last-modified': new Date(banner.updated_at).toUTCString(),
      'cache-control': req.query.v === version ? 'private, max-age=31536000, immutable' : 'private, no-cache' });
    if (req.get('if-none-match') === etag) return res.status(304).end();
    // The apps keep what they get as the version they asked for (?v=), for good. One that comes back with its saved look
    // must not get the banner of a look that went up since: better none, until they load the profile again.
    const asked = parseInt(req.query.v, 36);
    if (asked && asked !== banner.updated_at && q.lookAt.get(req.params.userId, asked)) return next(new ApiError(404, 'No banner.'));
    if (sized) res.set('x-sized', req.query.w);
    const { image, type } = sized || q.banner.get(req.params.userId);
    res.set('content-type', type).end(asBuffer(image));
  });

  // ---------- Saved profile looks ----------
  // Your profile picture, banner and card style as they are now, kept aside (up to MAX_PROFILE_SAVES) so you can
  // switch back to them later without uploading them again. Using one puts them back as they were saved: one saved
  // without a banner takes your banner off (the banner colour stays). Looks saved before card styles were kept leave
  // the card style as it is.
  const MAX_PROFILE_SAVES = 12;
  // Switching between them by itself: how often (minutes) people can choose, from a quarter of an hour to a month.
  const LOOK_CYCLE_MIN = 15, LOOK_CYCLE_MAX = 30 * 24 * 60;
  const saveShape = row => ({ id: row.id, at: row.created_at, avatar: !!row.has_avatar, banner: !!row.has_banner,
    ...(row.card_style && { cardStyle: row.card_style }) });
  const cycleShape = userId => {
    const c = q.lookCycle.get(userId);
    return c?.look_cycle_minutes ? { every: c.look_cycle_minutes, next: c.look_cycle_next } : null;
  };
  app.get('/api/me/profile-saves', auth, route(req =>
    ({ saves: q.profileSaves.all(req.user.id).map(saveShape), max: MAX_PROFILE_SAVES, cycle: cycleShape(req.user.id) })));
  app.post('/api/me/profile-saves', auth, limiter(60, 3600e3, req => req.user.id), route(req => {
    if (!q.hasOwnAvatar.get(req.user.id) && !q.bannerAt.get(req.user.id) && !q.profileOf.get(req.user.id)?.card_style) {
      fail(400, 'Add a profile picture, banner or card style first.');
    }
    if (q.profileSaveCount.get(req.user.id).n >= MAX_PROFILE_SAVES) {
      fail(400, `You can keep up to ${MAX_PROFILE_SAVES} saved looks. Delete one first.`);
    }
    const id = randomUUID();
    q.addProfileSave.run(id, now(), req.user.id);
    return { save: saveShape(q.profileSaves.all(req.user.id).find(s => s.id === id)) };
  }));
  app.get('/api/me/profile-saves/:id/:part', auth, (req, res, next) => {
    const { id, part } = req.params;
    const picture = part === 'avatar' ? q.profileSaveAvatar.get(id, req.user.id)
      : part === 'banner' ? q.profileSaveBanner.get(id, req.user.id) : null;
    if (!picture?.image) return next(new ApiError(404, 'No picture.'));
    res.set({ 'content-type': picture.type, 'cache-control': 'private, max-age=86400' }).end(asBuffer(picture.image));
  });
  // Puts a saved look back (its pictures checked again: a picture Destinova's moderators blocked since it was saved
  // can't come back this way). A card style they may no longer use (a shop style that ran out) is left as it is.
  // [byItself]: a timed switch, which only checks for blocked pictures (they were scanned when they went up), so
  // switching every quarter of an hour doesn't scan them over and over.
  async function useProfileSave(user, save, { byItself = false } = {}) {
    const check = { blockedOnly: byItself };
    if (save.avatar) await moderation.checkPicture(Buffer.from(save.avatar), save.avatar_type, user, { where: 'a profile picture', ...check });
    if (save.banner) await moderation.checkPicture(Buffer.from(save.banner), save.banner_type, user, { where: 'a profile banner', ...check });
    const style = save.card_style === 'plain' ? null : save.card_style;
    transaction(() => {
      if (save.avatar) q.putBackAvatar.run(user.id, save.avatar, save.avatar_type, save.created_at, now());
      else q.dropAvatar.run(user.id);
      if (save.banner) q.putBackBanner.run(user.id, save.banner, save.banner_type, save.created_at, now());
      else q.dropBanner.run(user.id);
      if (save.card_style && (style === null || shop.cardStyleAllowed(user, style))) q.setCardStyle.run(style, null, user.id);
      q.setLookCycleLast.run(save.id, user.id);
    });
  }
  app.post('/api/me/profile-saves/:id/use', auth, limiter(60, 3600e3, req => req.user.id), route(async req => {
    const save = q.profileSave.get(req.params.id, req.user.id);
    if (!save) fail(404, 'That saved look is gone.');
    await useProfileSave(req.user, save);
    return { profile: profileShape(req.user.id) };
  }));
  app.delete('/api/me/profile-saves/:id', auth, route(req => { q.dropProfileSave.run(req.params.id, req.user.id); }));
  // Switch between your saved looks by themselves every { every: minutes } (null: stop). The first switch is one
  // [every] from now.
  app.put('/api/me/profile-saves/cycle', auth, limiter(60, 3600e3, req => req.user.id), route(req => {
    const every = req.body?.every ?? null;
    if (every !== null && !(Number.isInteger(every) && every >= LOOK_CYCLE_MIN && every <= LOOK_CYCLE_MAX)) {
      fail(400, 'Choose between 15 minutes and 30 days.');
    }
    q.setLookCycle.run(every, every === null ? null : now() + every * 60e3, req.user.id);
    return { cycle: cycleShape(req.user.id) };
  }));
  // Whoever's switch is due gets their next saved look (oldest first, going round). One that can't be used (a
  // blocked picture) is skipped; with fewer than two looks nothing changes.
  async function cycleLooks() {
    for (const { id: userId } of q.lookCyclesDue.all(now())) {
      const user = q.userById.get(userId), cycle = q.lookCycle.get(userId);
      if (!user || !cycle?.look_cycle_minutes) continue;
      q.setLookCycleNext.run(now() + cycle.look_cycle_minutes * 60e3, userId);
      if (user.suspended_until && user.suspended_until > now()) continue;
      const ids = q.profileSavesOldestFirst.all(userId).map(s => s.id);
      if (ids.length < 2) continue;
      const from = ids.indexOf(cycle.look_cycle_last);
      for (let step = 1; step < ids.length; step++) {
        const save = q.profileSave.get(ids[(from + step + ids.length) % ids.length], userId);
        if (!save) continue;
        try {
          await useProfileSave(user, save, { byItself: true });
          break;
        } catch (error) {
          q.setLookCycleLast.run(save.id, userId); // skipped next time round too, until it's its turn again
          if (!(error instanceof ApiError)) console.error('Saved looks:', error);
        }
      }
    }
  }
  let cyclingLooks = false;
  setInterval(async () => {
    if (cyclingLooks) return;
    cyclingLooks = true;
    try { await cycleLooks(); } catch (error) { console.error('Saved looks:', error); } finally { cyclingLooks = false; }
  }, lookCycleTickMs).unref();

  // Test and live both run COM. On live, who can use it is the COM feature switch (comLimited above).
  com = comOwnerEmailHash ? createCom({
    db, cops, ownerEmailHash: comOwnerEmailHash, profileShape, cardChoice, hidesFrom, withStatus,
    shownCardStyle: (id, style, viewer) => shownCardStyle(q.profileOf.get(id) ?? {}, style, viewer),
    knownCardStyle: id => shop.catalog.view().known(id),
    seesAllCards: id => shop.seesAll(q.profileOf.get(id)),
    ownedCardStyles: id => shop.ownedStyles({ id }),
    now, transaction, fail, text, q, chat, dashboard, inviteCode,
    groupChanged, mutedUntil, maxRooms: MAX_ROOMS,
    canBan: (group, id) => powers(group, id).perms.has('ban'),
    protectedMember: (group, id) => powers(group, id).perms.has('admin'),
    async onComBan(group, target, req, reason) {
      const user = q.userById.get(target);
      memberLeft(group, user, { kind:'ban', actorId:req.user.id, detail:reason });
      audit(group, req, `banned ${seenName(user.username)} from COM (${reason})`);
      groupChanged(group.id);
      await Promise.allSettled(q.rooms.all(group.id).map(room => liveKit.removeParticipant(voiceRoom(room.id), target)));
    },
    wake: ids => ids.forEach(callsChanged),
    canPush: id => push.reaches(id, 'match'),
    pushMatch: (ids, found) => {
      const group = com.groupId();
      push.tell(ids.map(userId => ({ userId, kind: 'match', target: `group:${group}:${com.playId()}`, ...found })));
    },
    nameOf: username => seenName(username),
    leaveRooms(rooms, id) {
      void Promise.allSettled(rooms.map(room => liveKit.removeParticipant(voiceRoom(room), id)));
    },
    closeRoom: id => {
      roomSounds.clear(id);
      void liveKit.removeAll(voiceRoom(id));
    },
  }) : null;
  com?.routes(app, { auth, route, limiter, memberGroup });

  // ---------- Servers ----------
  // How many people's pictures the server list gets for each server with people in voice.
  const VOICE_PEOPLE_SHOWN = 8;
  app.get('/api/groups', auth, route(async req => {
    com?.provision(req.user);
    const rows = q.groupsOf.all(req.user.id);
    // Each server's voice rooms you can see, so the server list can show where people are in voice (one LiveKit
    // request for all of them, and its answers are reused for two seconds).
    if (!rows.length) return { groups: [] };
    const groups = new Map(rows.map(g => [g.id, { group: { ...g, kind: 'server' }, rooms: [], snapshot: {} }]));
    const ids = [...groups.keys()];
    const encodedIds = JSON.stringify(ids);
    // The story editor lists the servers this member can represent. Use the same
    // batch of role grants for the room previews below.
    const grants = listGrants(encodedIds, req.user.id);
    const managers = new Set();
    for (const [id, { perms }] of grants) {
      if (perms.has('admin') || perms.has('manage_server')) managers.add(id);
    }
    for (const room of q.listRooms.iterate(encodedIds)) {
      const { group, rooms, snapshot } = groups.get(room.group_id);
      if (comLimited(group.id, req.user.id)) continue;
      if (room.view_roles == null && !room.category_id) {
        rooms.push(voiceRoom(room.id));
        continue;
      }
      chat.prepareVisibility(snapshot, group, req.user.id, grants, room);
      if (seesRoom(room, group, req.user.id, snapshot)) rooms.push(voiceRoom(room.id));
    }
    const inRooms = await liveKit.occupants(rows.flatMap(g => groups.get(g.id).rooms), { wait: LIST_VOICE_WAIT_MS });
    const previews = new Map();
    const people = new Set();
    for (const [id, { rooms }] of groups) {
      const first = new Set();
      let voice = 0;
      for (const room of rooms) {
        const occupants = inRooms.get(room);
        if (!occupants) continue;
        voice += occupants.length;
        for (const person of occupants) {
          if (first.size === VOICE_PEOPLE_SHOWN) break;
          first.add(person);
          people.add(person);
        }
      }
      previews.set(id, { voice, first });
    }
    const names = new Map();
    if (people.size) for (const u of q.voiceNames.iterate(JSON.stringify([...people]))) names.set(u.id, u.username);
    const badges = chat.serverBadges(ids, req.user.id);
    return {
      groups: rows.map(g => {
        const { voice, first } = previews.get(g.id);
        // The first few of them (usernames), for the pictures when you hover the server (apps from before ignore it).
        const voicePeople = [...first].map(id => names.get(id)).filter(Boolean);
        return { id: g.id, name: g.name, isOwner: g.owner_id === req.user.id,
          ...(managers.has(g.id) && { manageServer: true }),
          ...(g.icon_at && { icon: g.icon_at.toString(36) }), ...badges.get(g.id),
          // How many people are in its voice rooms (only when someone is).
          ...(voice > 0 && { voice }), ...(voicePeople.length && { voicePeople }) };
      }),
    };
  }));

  // Mark everything read: every channel you can see in all your servers, DMs and group chats. { only: 'servers' }
  // or { only: 'dms' } (DMs and group chats) marks just those; without it (as older apps send), everything.
  app.post('/api/read-all', auth, route(req => {
    const only = req.body?.only;
    if (only !== undefined && only !== 'servers' && only !== 'dms') fail(400, 'Mark servers, dms or everything read.');
    let channels = 0;
    const read = [];
    if (only !== 'dms') {
      for (const g of q.groupsOf.all(req.user.id)) {
        channels += chat.readAllIn(g.id, req.user.id);
        read.push({ id: g.id, kind: 'server' });
      }
    }
    let chats = 0;
    if (only !== 'servers') {
      for (const g of q.chatsOf.all(req.user.id)) {
        chats += chat.readAllIn(g.id, req.user.id) > 0 ? 1 : 0;
        read.push(g);
      }
    }
    if (chats) dmsChanged(null, req.user.id); // gone from your other devices' DM lists too
    pushRead(read, req.user.id, req.tokenHash);
    return { channels, chats };
  }));

  app.post('/api/groups', auth, route(async req => {
    const name = text(req.body.name, { max: 40, name: 'Group name' });
    if (q.ownedCount.get(req.user.id).n >= MAX_GROUPS_OWNED) fail(400, `You can own up to ${MAX_GROUPS_OWNED} servers.`);
    const id = randomUUID();
    transaction(() => {
      q.insertGroup.run(id, name, req.user.id, inviteCode(), now());
      q.insertMember.run(id, req.user.id, now());
      dashboard.record(id, 'join', req.user.id, { via: 'created' });
      // Like Discord: a category for the text channels and one for the voice rooms, which can be renamed or deleted.
      const [text, voice] = [randomUUID(), randomUUID()];
      q.insertCategory.run(text, id, 'Text channels', 0, now());
      q.insertCategory.run(voice, id, 'Voice rooms', 1, now());
      chat.addFirstChannel(id, 'general', text);
      const room = randomUUID();
      q.insertRoom.run(room, id, 'Lobby', now(), id);
      q.roomCategory.run(voice, room);
    });
    return { group: await groupDetail(q.group.get(id), req.user.id) };
  }));

  // A new server made from a Discord server template link ({ link }): its name, roles, channels (with who can see and
  // write in them) and voice rooms. You own it, like one you made. See discord-import.mjs.
  app.post('/api/groups/import-discord', auth, limiter(10, 3600e3, req => req.user.id), route(async req => {
    if (q.ownedCount.get(req.user.id).n >= MAX_GROUPS_OWNED) fail(400, `You can own up to ${MAX_GROUPS_OWNED} servers.`);
    const code = templateCode(req.body.link);
    if (!code) fail(400, 'Paste a Discord server template link (it looks like discord.new/AbCdEf).');
    let template;
    try { template = await discordTemplate(code); } catch (e) { fail(400, e.message); }
    const plan = planImport(template, { channels: chat.MAX_CHANNELS, rooms: MAX_ROOMS, roles: MAX_ROLES, categories: MAX_CATEGORIES });
    const id = randomUUID();
    // Role icons: an emoji comes as it is; a picture is fetched from Discord and checked like any role icon.
    const icons = await Promise.all(plan.roles.map(async role => {
      if (!role.iconHash) return role.emoji && isEmoji(role.emoji) ? { emoji: role.emoji } : null;
      const bytes = await discordRoleIcon(role.id, role.iconHash);
      const type = bytes && imageType(bytes);
      if (!type) return null;
      try { await moderation.checkPicture(bytes, type, req.user, { where: 'a role icon from a Discord import' }); } catch { return null; }
      return { bytes, type };
    }));
    // Others may have been made while Discord was answering.
    if (q.ownedCount.get(req.user.id).n >= MAX_GROUPS_OWNED) fail(400, `You can own up to ${MAX_GROUPS_OWNED} servers.`);
    transaction(() => {
      q.insertGroup.run(id, plan.name, req.user.id, inviteCode(), now());
      q.insertMember.run(id, req.user.id, now());
      dashboard.record(id, 'join', req.user.id, { via: 'created' });
      const roleIds = plan.roles.map((role, i) => {
        const roleId = randomUUID();
        rq.insertRole.run(roleId, id, role.name, roleColor(role.color ?? 0x99aab5), i + 1, 0, now(), role.permissions.join(','), null, 0, 0, role.color ? 0 : 1,
          role.mentionable === false ? 0 : 1);
        if (icons[i]?.emoji) rq.setIcon.run(icons[i].emoji, roleId);
        else if (icons[i]) rq.putRoleIcon.run(roleId, icons[i].bytes, icons[i].type, now());
        return roleId;
      });
      if (plan.everyoneMentions) rq.saveEveryoneMentions.run(id, 1);
      const ids = list => list && list.map(i => roleIds[i]);
      const categoryIds = plan.categories.map((name, i) => {
        const categoryId = randomUUID();
        q.insertCategory.run(categoryId, id, name, i, now());
        return categoryId;
      });
      // In Discord's order: each channel and room in its category (or in none), sharing one order.
      for (const item of plan.items) {
        const categoryId = item.category == null ? null : categoryIds[item.category];
        if (item.room) {
          const roomId = randomUUID();
          q.insertRoom.run(roomId, id, item.name, now(), id);
          if (categoryId) q.roomCategory.run(categoryId, roomId);
          if (item.viewRoles) q.setRoomAccess.run(ids(item.viewRoles).join(','), roomId);
          if (item.joinRoles) q.setRoomJoin.run(ids(item.joinRoles).join(','), roomId);
        } else {
          chat.importChannel(id, { ...item, categoryId, viewRoles: ids(item.viewRoles), sendRoles: ids(item.sendRoles) });
        }
      }
      if (!plan.channels.some(c => c.kind === 'text' && !c.viewRoles)) chat.importChannel(id, { name: 'general' });
      if (!plan.rooms.length) q.insertRoom.run(randomUUID(), id, 'Lobby', now(), id);
    });
    return {
      group: await groupDetail(q.group.get(id), req.user.id),
      imported: { roles: plan.roles.length, roleIcons: icons.filter(Boolean).length,
        roleIconsMissed: plan.roles.filter((role, i) => (role.iconHash || role.emoji) && !icons[i]).length, channels: plan.channels.length, rooms: plan.rooms.length,
        categories: plan.categories.length, skipped: plan.skipped },
    };
  }));

  app.post('/api/groups/join', auth, signLimit, route(async req => {
    const code = codeOf(req.body.code);
    const group = code && q.groupByCode.get(code);
    if (!group) fail(404, 'No server has that invite code.');
    if (q.banned.get(group.id, req.user.id)) fail(403, 'You were banned from that server.');
    if (q.insertMember.run(group.id, req.user.id, now()).changes) {
      memberJoined(group, req.user, { via: `invite:${code}` });
      audit(group, req, `joined with the invite code ${code}`);
    }
    groupChanged(group.id);
    // The channel to open: the one the invite is set to (public, so everyone who joins sees it), else the app's usual.
    const channelId = comLimited(group.id, req.user.id) ? null : inviteChannelOf(group.id);
    return { group: await groupDetail(group, req.user.id), ...(channelId && { channelId }) };
  }));

  // What an invite link leads to, to ask "Join … ?" before joining.
  app.get('/api/invites/:code', auth, lookupLimit, route(req => {
    const group = q.groupByCode.get(codeOf(req.params.code));
    if (!group) fail(404, 'This invite link doesn’t work anymore. Ask for a new one.');
    const iconAt = eq.iconAt.get(group.id)?.updated_at;
    const bannerAt = eq.bannerAt.get(group.id)?.updated_at;
    const members = q.members.all(group.id);
    return { invite: { code: shownInvite(group), groupId: group.id, name: group.name, members: members.length,
      online: members.filter(m => statusOf(m.id, m.status) !== 'offline').length,
      button: inviteButtonOf(rq.settings.get(group.id)),
      joined: Boolean(q.member.get(group.id, req.user.id)),
      ...(iconAt && { icon: iconAt.toString(36) }), ...(bannerAt && { banner: bannerAt.toString(36) }) } };
  }));

  // With `mark`, waits until the group has changed since then (see Live group marks). With `have`, the mark the app's
  // copy came with: when only some of its members changed since, `changedMembers` and `memberCount` come in place of
  // `members`, which in a big server are nearly all of it (older apps don't say it). With `dots`, a channel's `unread`
  // only says whether anything is (0 or 1), which is all the app shows: counting on made it another answer with every
  // message in a channel that has its dot already.
  app.get('/api/groups/:groupId', auth, route(async (req, res) => {
    const first = memberGroup(req);
    const batch = await waitForGroup(first.id, String(req.query.mark ?? ''), req);
    if (res.destroyed) return;
    const group = memberGroup(req); // may have been deleted, or you removed, while waiting
    const mark = groupMark(group.id); // taken first, so a change during the lookup isn't missed
    const found = {};
    const detail = await groupDetail(group, req.user.id, found, batch,
      req.query.have ? groupChangesSince(group.id, req.query.have) : null, req.query.dots ? 1 : undefined);
    // Voice isn't as everyone was last told (someone's call ended by a crash, say), and this look is the first to
    // find out: everyone else with the group open is told now, instead of each at their own next look. This answer
    // already has it, so it gets the new mark.
    if (found.voiceMoved && groupMark(group.id) === mark) {
      groupChanged(group.id, { voice: true });
      return { group: detail, mark: groupMark(group.id) };
    }
    return { group: detail, mark };
  }));

  app.patch('/api/groups/:groupId', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const name = text(req.body.name, { max: 40, name: 'Group name' });
    q.renameGroup.run(name, group.id);
    if (name !== group.name) audit(group, req, `renamed the server to ${name}`);
    groupChanged(group.id);
    return { group: await groupDetail(q.group.get(group.id), req.user.id) };
  }));

  app.delete('/api/groups/:groupId', auth, route(async req => {
    const group = ownedGroup(req);
    const rooms = q.rooms.all(group.id);
    q.deleteGroup.run(group.id);
    groupChanged(group.id);
    for (const room of rooms) roomSounds.clear(room.id);
    await Promise.all(rooms.map(room => liveKit.removeAll(voiceRoom(room.id))));
  }));

  function checkInviteSize(group, requesterId) {
    if (q.memberCount.get(group.id).n < 100 && !shop.supporterUntil(requesterId))
      fail(403, 'Custom link requests require 100 members or an active Supporter subscription.');
  }

  function customCode(value) {
    const code = codeOf(value);
    if (code.length < 3 || code.length > 32) fail(400, 'A custom link must be 3–32 letters or numbers.');
    // It would be one of the site's own pages (destinovacall.com/shop).
    if (RESERVED_PATHS.has(code.toLowerCase())) fail(409, 'That link is already taken.');
    return code;
  }

  function setCustomInvite(group, req, code) {
    if (code === group.custom_code) return { inviteCode: code.toLowerCase() };
    if (q.codeTaken.get(code)) fail(409, 'That link is already taken.');
    q.setCustomInvite.run(code, group.id);
    q.clearInviteRequest.run(group.id);
    audit(group, req, `set the invite link to ${code.toLowerCase()}`);
    groupChanged(group.id);
    return { inviteCode: code.toLowerCase() };
  }

  app.post('/api/groups/:groupId/invite-request', auth, route(req => {
    const group = allowedGroup(req, 'manage_server');
    checkInviteSize(group, req.user.id);
    const code = customCode(req.body?.code);
    if (q.pendingInvite.get(group.id)) fail(409, 'A custom link is already awaiting review.');
    if (q.codeTaken.get(code)) fail(409, 'That link is already taken.');
    db.prepare('INSERT INTO invite_requests (id, group_id, user_id, code, created_at) VALUES (?, ?, ?, ?, ?)')
      .run(randomUUID(), group.id, req.user.id, code, now());
    groupChanged(group.id);
    return { pendingInvite: code.toLowerCase() };
  }));

  app.get('/api/admin/invite-requests', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    return { requests: db.prepare(`SELECT r.id, lower(r.code) AS code, g.name, u.username,
      (SELECT COUNT(*) FROM members WHERE group_id = g.id) AS members
      FROM invite_requests r JOIN groups g ON g.id = r.group_id JOIN users u ON u.id = r.user_id
      ORDER BY r.created_at`).all() };
  }));

  app.post('/api/admin/invite-requests/:id', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    const request = db.prepare('SELECT * FROM invite_requests WHERE id = ?').get(req.params.id);
    if (!request) fail(404, 'That request is no longer pending.');
    const group = q.group.get(request.group_id);
    if (req.body?.approve === true) {
      checkInviteSize(group, request.user_id);
      if (!powers(group, request.user_id).perms.has('manage_server')) fail(409, 'The requester can no longer manage this server.');
      return setCustomInvite(group, req, request.code);
    }
    if (req.body?.approve !== false) fail(400, 'Approve or decline the request.');
    q.clearInviteRequest.run(group.id);
    audit(group, req, `declined the custom link ${request.code.toLowerCase()}`);
    groupChanged(group.id);
    return { declined: true };
  }));

  app.post('/api/groups/:groupId/invite', auth, route(req => {
    // Site admins can set custom links in servers they've joined without a management role.
    if (req.body?.code != null) {
      const group = memberGroup(req);
      if (!moderation.isAdmin(req.user)) fail(403, 'Only site admins can set custom links directly.');
      return setCustomInvite(group, req, customCode(req.body.code));
    }
    const group = allowedGroup(req, 'manage_server');
    // A new random link replaces the old random one only: a custom link stays, and a code in use is never reused.
    let code = inviteCode();
    while (q.codeTaken.get(code)) code = inviteCode();
    q.setInvite.run(code, group.id);
    return { inviteCode: code };
  }));

  app.post('/api/groups/:groupId/leave', auth, route(req => {
    const group = memberGroup(req);
    if (group.owner_id === req.user.id) fail(400, 'You own this server: delete it instead of leaving.');
    if (q.deleteMember.run(group.id, req.user.id).changes) {
      memberLeft(group, req.user);
      audit(group, req, 'left the server');
    }
    groupChanged(group.id);
  }));

  // A line in the server's audit log channels (if it has any): what [req]'s person did.
  const audit = (group, req, words) => { if (group.kind === 'server') chat.audit(group.id, req.user.id, words); };
  const nameOf = id => seenName(q.userById.get(id)?.username ?? 'someone');
  const forHowLong = minutes => minutes < 60 ? `${minutes} minute${minutes === 1 ? '' : 's'}`
    : minutes < 48 * 60 ? `${Math.round(minutes / 60)} hour${Math.round(minutes / 60) === 1 ? '' : 's'}` : `${Math.round(minutes / 1440)} days`;

  // Kick someone (Kick members), or keep them out with ban: true (Ban members). They are also dropped from voice at once.
  app.delete('/api/groups/:groupId/members/:userId', auth, route(async req => {
    const ban = req.query.ban === '1' || Boolean(req.body?.ban);
    const group = allowedGroup(req, ban ? 'ban' : 'kick');
    const target = req.params.userId;
    if (target === req.user.id) fail(400, 'You can’t remove yourself.');
    const removed = q.userById.get(target);
    if (!removed) fail(404, 'That person isn’t in this server.');
    if (q.member.get(group.id, target)) mustOutrank(group, req, target, ban ? 'ban' : 'kick');
    else if (!ban || target === group.owner_id) fail(404, 'That person isn’t in this server.');
    const left = transaction(() => {
      const gone = q.deleteMember.run(group.id, target).changes;
      if (ban) q.insertBan.run(group.id, target);
      return gone;
    });
    if (left && removed) memberLeft(group, removed, { kind: ban ? 'ban' : 'kick', actorId: req.user.id });
    else if (ban) dashboard.record(group.id, 'ban', target, { actorId: req.user.id });
    audit(group, req, `${ban ? 'banned' : 'kicked'} ${seenName(removed.username)}`);
    await Promise.all(q.rooms.all(group.id).map(room => liveKit.removeParticipant(voiceRoom(room.id), target)));
    groupChanged(group.id);
  }));

  // Who's banned, and taking a ban back (Ban members).
  app.get('/api/groups/:groupId/bans', auth, route(req => ({ bans: rq.bans.all(allowedGroup(req, 'ban').id) })));
  app.delete('/api/groups/:groupId/bans/:userId', auth, route(req => {
    const group = allowedGroup(req, 'ban');
    if (rq.unban.run(group.id, req.params.userId).changes) {
      audit(group, req, `unbanned ${nameOf(req.params.userId)}`);
      dashboard.record(group.id, 'unban', req.params.userId, { actorId: req.user.id });
    }
    return { bans: rq.bans.all(group.id) };
  }));

  // ---------- The server's dashboard (Server settings → Dashboard; see dashboard.mjs) ----------
  // Only the server owner and admins can view the overview and member log.
  function dashboardGroup(req) {
    const group = memberGroup(req);
    const mine = powers(group, req.user.id);
    if (!mine.owner && !mine.perms.has('admin')) fail(403, 'Only the server owner and admins can see the dashboard.');
    return group;
  }
  // The viewer's time zone, as minutes ahead of UTC (days and hours are theirs).
  const offsetOf = value => {
    const minutes = Math.round(Number(value));
    return Number.isFinite(minutes) ? Math.max(-14 * 60, Math.min(14 * 60, minutes)) * 60e3 : 0;
  };
  const dashboardLimit = limiter(30, 60e3, mine);
  const dashboardCache = new Map(); // `group range offset` → { at, data }: the same look within 30 seconds is reused
  app.get('/api/groups/:groupId/dashboard', auth, dashboardLimit, route(async req => {
    const group = dashboardGroup(req);
    const range = DASHBOARD_RANGES[req.query.range] ? String(req.query.range) : '7d';
    const offsetMs = offsetOf(req.query.tz);
    const key = `${group.id} ${range} ${offsetMs}`;
    // Keep matchmaking current even when the voice and membership snapshot is cached.
    const response = data => ({ dashboard: group.id === com?.groupId() && !comLimited(group.id, req.user.id)
      ? { ...data, com: com.dashboardStats(data.points[0].from) } : data });
    const cached = dashboardCache.get(key);
    if (cached && now() - cached.at < 30e3) return response(cached.data);
    const members = q.members.all(group.id);
    const roomIds = q.rooms.all(group.id).map(room => voiceRoom(room.id));
    let inVoice = null, roomsInUse = null;
    try {
      const occupants = await liveKit.occupants?.(roomIds, { wait: 1500 });
      if (occupants) {
        const people = new Set();
        roomsInUse = 0;
        for (const id of roomIds) {
          const ids = occupants.get(id) ?? [];
          if (ids.length) roomsInUse++;
          for (const person of ids) people.add(person);
        }
        inVoice = people.size;
      }
    } catch { /* LiveKit didn't answer: not shown */ }
    dashboardGroup(req); // Roles may have changed while waiting for LiveKit.
    const live = { online: members.filter(m => statusOf(m.id, m.status) !== 'offline').length, inVoice, roomsInUse };
    const data = dashboard.overview(group.id, range, { offsetMs, live });
    if (dashboardCache.size > 500) dashboardCache.clear();
    dashboardCache.set(key, { at: now(), data });
    return response(data);
  }));
  // The member log: joins, leaves, kicks, bans and mutes, newest first, 50 at a time (`before`: the last page's next).
  app.get('/api/groups/:groupId/dashboard/log', auth, dashboardLimit, route(req => {
    const group = dashboardGroup(req);
    const before = Number(req.query.before);
    return dashboard.log(group.id, {
      filter: String(req.query.filter ?? 'all'),
      beforeId: Number.isSafeInteger(before) && before > 0 ? before : null,
      search: String(req.query.search ?? '').slice(0, 64),
    });
  }));

  // ---------- Muting (the /mute command; Mute members) ----------
  // Someone muted can read and listen, but can't write in the server's text channels (nor react) or talk in its voice
  // rooms until the time is up (at most 28 days).
  const MAX_MUTE_MINUTES = 28 * 24 * 60;
  const mq = {
    active: db.prepare('SELECT user_id, until FROM mutes WHERE group_id = ? AND until > ?'),
    get: db.prepare('SELECT until FROM mutes WHERE group_id = ? AND user_id = ?'),
    put: db.prepare(`INSERT INTO mutes (group_id, user_id, until) VALUES (?, ?, ?)
      ON CONFLICT(group_id, user_id) DO UPDATE SET until = excluded.until`),
    drop: db.prepare('DELETE FROM mutes WHERE group_id = ? AND user_id = ?'),
    ended: db.prepare('SELECT group_id, user_id FROM mutes WHERE until <= ?'),
  };
  /// When someone's mute in a server ends (ms), or null if they aren't muted.
  function mutedUntil(groupId, userId) {
    const until = mq.get.get(groupId, userId)?.until;
    return until != null && until > now() ? until : null;
  }
  /// Tells LiveKit whether they may talk in a room ([talks]: what it goes by now, if that's sure), as things are now:
  /// again when a moderator changed it while LiveKit was being told. False when LiveKit didn't take it.
  async function tellTalks(name, groupId, userId, talks) {
    for (let may; talks !== (may = mutedUntil(groupId, userId) == null); talks = may) {
      if (await liveKit.setCanPublish(name, userId, may) === false) return false;
    }
    return true;
  }
  /// Lets them talk (or not) in every voice room of the server they may be in right now. LiveKit is told again where it
  /// didn't take it.
  async function setVoiceMuted(groupId, userId, names = q.rooms.all(groupId).map(room => voiceRoom(room.id)), tries = 3) {
    const taken = await Promise.all(names.map(name => tellTalks(name, groupId, userId)));
    const left = names.filter((_, i) => !taken[i]);
    if (left.length) toldAgain(tries, () => setVoiceMuted(groupId, userId, left, tries - 1));
  }
  /// LiveKit didn't take a mute or a removal: once more in a moment, three times in all.
  function toldAgain(tries, again) {
    if (tries > 1) setTimeout(() => again().catch(toldFailed), passRetryMs).unref();
    else toldFailed('it didn’t take a mute or a removal.');
  }
  const toldFailed = error => console.error('LiveKit:', error?.message ?? error);
  // Mutes that ran out: their voice comes back, and everyone's apps hear that they can write again.
  const unmuteTimer = setInterval(() => {
    const ended = mq.ended.all(now());
    for (const { group_id, user_id } of ended) {
      mq.drop.run(group_id, user_id);
      setVoiceMuted(group_id, user_id).catch(toldFailed);
      groupChanged(group_id);
    }
  }, 15e3);
  unmuteTimer.unref();

  // ---------- The word filter's strikes ----------
  const fq = {
    get: db.prepare('SELECT offences, mutes, last_at FROM filter_strikes WHERE group_id = ? AND user_id = ?'),
    put: db.prepare(`INSERT INTO filter_strikes (group_id, user_id, offences, mutes, last_at) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(group_id, user_id) DO UPDATE SET offences = excluded.offences, mutes = excluded.mutes, last_at = excluded.last_at`),
    drop: db.prepare('DELETE FROM filter_strikes WHERE group_id = ? AND user_id = ?'),
  };
  /// Someone's message had a blocked word (chat.mjs refuses it): a strike against them, as the server's word filter
  /// settings say (a warning, a mute or a kick or ban). Returns what to add to the refusal, so they know. The owner and
  /// moderators (who can manage messages, mute, kick or ban) are never punished (their message is still refused).
  function wordFilterStrike(group, userId, channelId) {
    const p = settingsJson(group.id).filterPunish;
    if (!p.mute || !userId) return '';
    const perms = powers(group, userId).perms;
    if (['manage_messages', 'mute', 'kick', 'ban'].some(x => perms.has(x))) return '';
    const at = now();
    let s = fq.get.get(group.id, userId);
    if (s && p.resetDays && at - s.last_at > p.resetDays * 864e5) s = null;
    const offences = (s?.offences ?? 0) + 1;
    const mutes = s?.mutes ?? 0;
    const nextMute = forHowLong(muteMinutesFor(p, mutes + 1));
    if (offences <= p.warnings) {
      fq.put.run(group.id, userId, offences, mutes, at);
      return offences < p.warnings ? `Warning ${offences} of ${p.warnings}.`
        : `Last warning: next time you’ll be muted for ${nextMute}.`;
    }
    if (p.kickAfter && mutes >= p.kickAfter) {
      const ban = p.removal === 'ban';
      const user = q.userById.get(userId);
      transaction(() => {
        q.deleteMember.run(group.id, userId);
        if (ban) q.insertBan.run(group.id, userId);
        fq.drop.run(group.id, userId);
      });
      if (user) memberLeft(group, user, { kind: ban ? 'ban' : 'kick', detail: 'by the word filter' });
      chat.audit(group.id, userId, `was ${ban ? 'banned' : 'kicked'} by the word filter`);
      void Promise.all(q.rooms.all(group.id).map(room => liveKit.removeParticipant(voiceRoom(room.id), userId)));
      groupChanged(group.id);
      return ban ? 'You’ve been banned from this server.' : 'You’ve been removed from this server.';
    }
    const minutes = muteMinutesFor(p, mutes + 1);
    fq.put.run(group.id, userId, offences, mutes + 1, at);
    mq.put.run(group.id, userId, at + minutes * 60e3);
    setVoiceMuted(group.id, userId).catch(toldFailed);
    chat.audit(group.id, userId, `was muted for ${forHowLong(minutes)} by the word filter`);
    dashboard.record(group.id, 'mute', userId, { detail: `${forHowLong(minutes)}, by the word filter` });
    if (channelId) chat.postNotice(channelId, userId, 'mute', `${nameOf(userId)}, you’ve been muted for ${forHowLong(minutes)}.`);
    groupChanged(group.id);
    const removeNext = p.kickAfter && mutes + 1 >= p.kickAfter;
    return `You’ve been muted for ${forHowLong(minutes)}.${removeNext ? ` Next time you’ll be ${p.removal === 'ban' ? 'banned' : 'removed'}.` : ''}`;
  }

  const muteNotices = new Map(); // `group:user` → when the channel last told them
  app.post('/api/groups/:groupId/members/:userId/mute', auth, route(async req => {
    const group = allowedGroup(req, 'mute');
    const target = req.params.userId;
    if (target === req.user.id) fail(400, 'You can’t mute yourself.');
    if (!q.member.get(group.id, target)) fail(404, 'That person isn’t in this server.');
    mustOutrank(group, req, target, 'mute');
    const minutes = Math.round(Number(req.body.minutes));
    if (!Number.isFinite(minutes) || minutes < 1 || minutes > MAX_MUTE_MINUTES) fail(400, 'Mute someone for between 1 minute and 28 days.');
    const until = now() + minutes * 60e3;
    mq.put.run(group.id, target, until);
    audit(group, req, `muted ${nameOf(target)} for ${forHowLong(minutes)}`);
    dashboard.record(group.id, 'mute', target, { actorId: req.user.id, detail: forHowLong(minutes) });
    // LiveKit is told in the background: waiting for it (a call per voice room) made /mute slow to answer.
    setVoiceMuted(group.id, target).catch(toldFailed);
    // The channel /mute was typed in (apps from before this send none) tells them, so they know why they can't write.
    const channelId = typeof req.body.channelId === 'string' ? req.body.channelId : null;
    // (Once a minute for each person: muting someone over and over would fill the channel with these.)
    const noticeKey = `${group.id}:${target}`;
    const told = (muteNotices.get(noticeKey) ?? 0) > now() - 60e3;
    if (!told && chat.canView(channelId, group.id, req.user.id)) {
      if (muteNotices.size > 5000) muteNotices.clear();
      muteNotices.set(noticeKey, now());
    }
    if (!told && chat.canView(channelId, group.id, req.user.id)) chat.postNotice(channelId, target, 'mute', `${nameOf(target)}, you’ve been muted for ${forHowLong(minutes)}.`);
    groupChanged(group.id);
    return { mutedUntil: until };
  }));

  app.delete('/api/groups/:groupId/members/:userId/mute', auth, route(async req => {
    const group = allowedGroup(req, 'mute');
    const target = req.params.userId;
    // Not your own mute either (someone above you muted you), unless the server is yours.
    if (target !== req.user.id || group.owner_id !== req.user.id) mustOutrank(group, req, target, 'unmute');
    if (mq.drop.run(group.id, target).changes) {
      audit(group, req, `unmuted ${nameOf(target)}`);
      dashboard.record(group.id, 'unmute', target, { actorId: req.user.id });
      setVoiceMuted(group.id, target).catch(toldFailed);
      groupChanged(group.id);
    }
  }));

  // Drop someone from the server's voice rooms (Disconnect members); they can join again.
  app.post('/api/groups/:groupId/members/:userId/disconnect', auth, route(async req => {
    const group = allowedGroup(req, 'disconnect');
    const target = req.params.userId;
    if (target !== req.user.id) mustOutrank(group, req, target, 'disconnect');
    const removals = await Promise.allSettled(q.rooms.all(group.id).map(async room =>
      liveKit.removeParticipant(voiceRoom(room.id), target)));
    groupChanged(group.id);
    if (removals.some(r => r.status === 'rejected' || r.value === false)) {
      fail(503, 'Couldn’t confirm the voice disconnect. Check the room and try again.');
    }
    if (target !== req.user.id) audit(group, req, `disconnected ${nameOf(target)} from voice`);
  }));

  // Move someone in one of the server's voice rooms to another (Move members). Their app hears it through /api/calls
  // (`move`), leaves the room and joins the new one. Apps from before moves don't know it: if they're still in the old
  // room after MOVE_GRACE_MS, they're taken out of it, so a move never leaves anyone silently in the wrong room.
  app.post('/api/groups/:groupId/members/:userId/move', auth, route(async req => {
    const group = allowedGroup(req, 'move');
    const target = req.params.userId;
    if (target === req.user.id) fail(400, 'Join the room yourself to move.');
    if (!q.member.get(group.id, target)) fail(404, 'That person isn’t in this server.');
    mustOutrank(group, req, target, 'move');
    const to = q.room.get(String(req.body?.roomId ?? ''));
    if (!to || comRoom(to) || to.group_id !== group.id || !chat.seesPlace(to, group, req.user.id)) fail(404, 'That voice room isn’t in this server.');
    // The moved person needn't be able to see or join it themselves: the mover's Move members is what counts (see
    // movedInto). They still can't go in by themselves.
    const rooms = q.rooms.all(group.id);
    for (const room of rooms) liveKit.forget(voiceRoom(room.id));
    const inRooms = await liveKit.occupants(rooms.map(room => voiceRoom(room.id)));
    // Moved a moment ago and still switching (maybe between rooms, in none): they count as in the room they're going
    // to, so they can be moved again straight away.
    const pending = pendingMoves(group.id, inRooms).get(target);
    const from = pending ? rooms.find(room => room.id === pending.roomId)
      : rooms.find(room => room.id !== to.id && inRooms.get(voiceRoom(room.id))?.includes(target));
    if (!from) {
      if (inRooms.get(voiceRoom(to.id))?.includes(target)) return { moved: false };
      fail(409, `${nameOf(target)} isn’t in a voice room here.`);
    }
    if (from.id === to.id) return { moved: false };
    audit(group, req, `moved ${nameOf(target)} from ${from.name} to ${to.name}`);
    const move = { id: randomBytes(6).toString('hex'), groupId: group.id, from: from.id, roomId: to.id, roomName: to.name, by: req.user.username, at: now() };
    userLives.entry(target).move = move;
    movedIn.set(target, { roomId: to.id, at: move.at });
    callsChanged(target);
    // Still in another of the server's rooms after the grace time (an app from before moves): taken out of it. A
    // newer move has its own check.
    const check = setTimeout(async () => {
      if (userLives.entry(target).move !== move) return;
      const others = q.rooms.all(group.id).filter(room => room.id !== to.id).map(room => voiceRoom(room.id));
      for (const name of others) liveKit.forget(name);
      const still = await liveKit.occupants(others);
      await Promise.all(others.filter(name => still.get(name)?.includes(target)).map(name => liveKit.removeParticipant(name, target)));
      groupChanged(group.id);
    }, moveGraceMs);
    check.unref?.();
    groupChanged(group.id);
    return { moved: true };
  }));

  // Anyone in a server can add one of their friends to it straight away.
  app.post('/api/groups/:groupId/members', auth, route(async req => {
    const group = memberGroup(req);
    const friend = q.userById.get(String(req.body.userId ?? ''));
    if (!friend || !q.isFriend.get(req.user.id, friend.id)) fail(404, 'You can only add your friends.');
    if (q.banned.get(group.id, friend.id)) fail(403, `${seenName(friend.username)} was banned from this server.`);
    if (q.member.get(group.id, friend.id)) fail(400, `${seenName(friend.username)} is already in ${group.name}.`);
    if (q.insertMember.run(group.id, friend.id, now()).changes) {
      memberJoined(group, friend, { via: 'added', actorId: req.user.id });
      audit(group, req, `added ${seenName(friend.username)} to the server`);
    }
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // ---------- Friends ----------
  const MAX_PENDING = 100;
  const unfriend = (a, b) => { q.dropFriends.run(a, b, b, a); q.dropRequests.run(a, b, b, a); friendsChanged(a, b); };
  const friendList = userId => ({ friends: q.friendsOf.all(userId).map(f => withStatus(f, userId)), incoming: q.incoming.all(userId), outgoing: q.outgoing.all(userId) });
  function befriend(a, b) {
    transaction(() => {
      q.dropRequests.run(a, b, b, a);
      q.insertFriend.run(a, b, now());
      q.insertFriend.run(b, a, now());
    });
    friendsChanged(a, b);
  }

  app.get('/api/friends', auth, route(req => friendList(req.user.id)));

  // Send a friend request by username. If they already asked you, you become friends straight away.
  // A friend request to `other`, or friends at once when they already asked you.
  function askFriend(me, other) {
    if (other.id === me.id) fail(400, 'That’s you!');
    if (q.isFriend.get(me.id, other.id)) fail(400, `You’re already friends with ${seenName(other.username)}.`);
    if (q.blocks.all(me.id).some(u => u.id === other.id)) fail(400, `Unblock ${seenName(other.username)} first (Settings).`);
    if (q.request.get(other.id, me.id)) {
      befriend(me.id, other.id);
      return { ...friendList(me.id), message: `You and ${seenName(other.username)} are now friends.` };
    }
    if (q.outgoingCount.get(me.id).n >= MAX_PENDING) fail(400, 'You have too many requests waiting. Cancel some first.');
    // Someone who blocked you never sees your request, but you aren't told that.
    if (!q.blockedEither.get(other.id, me.id, other.id, me.id)) {
      q.insertRequest.run(me.id, other.id, now());
      friendsChanged(me.id, other.id);
    }
    return { ...friendList(me.id), message: `Friend request sent to ${seenName(other.username)}.` };
  }
  const friendLimit = limiter(60, 3600e3, req => req.user.id);

  app.post('/api/friends', auth, friendLimit, route(req => {
    const name = String(req.body.username ?? '').trim().replace(/^@/, '').replace(/\s*#\s*/, '#');
    if (/^[A-Za-z0-9_.]+$/.test(name)) fail(400, `Add the # and 4 numbers after the name, like ${name}#1234. They can see theirs on the Friends page.`);
    const other = name && q.userByUsername.get(name);
    if (!other) fail(404, `No one is called “${name}”. Check the name and the number.`);
    return askFriend(req.user, other);
  }));

  // Your "add me as a friend" link: anyone who opens it can send you a friend request. POST makes a new one (the old
  // link stops working).
  const friendCodeOf = user => {
    const had = q.friendCode.get(user.id)?.friend_code;
    if (had) return had;
    const code = inviteCode(10);
    q.setFriendCode.run(code, user.id);
    return code;
  };
  app.get('/api/me/friend-link', auth, route(req => ({ code: friendCodeOf(req.user) })));
  app.post('/api/me/friend-link', auth, route(req => {
    const code = inviteCode(10);
    q.setFriendCode.run(code, req.user.id);
    return { code };
  }));
  // Who a friend link belongs to, to ask "Add … as a friend?".
  app.get('/api/friend-links/:code', auth, lookupLimit, route(req => {
    const other = q.userByFriendCode.get(codeOf(req.params.code, 'add'));
    if (!other) fail(404, 'This friend link doesn’t work anymore. Ask for a new one.');
    const me = req.user.id;
    const friend = other.id === me ? 'you' : q.isFriend.get(me, other.id) ? 'friends' : q.request.get(other.id, me) ? 'incoming'
      : q.request.get(me, other.id) ? 'outgoing' : null;
    return { user: { id: other.id, username: other.username }, friend };
  }));
  app.post('/api/friend-links/:code', auth, friendLimit, route(req => {
    const other = q.userByFriendCode.get(codeOf(req.params.code, 'add'));
    if (!other) fail(404, 'This friend link doesn’t work anymore. Ask for a new one.');
    return askFriend(req.user, other);
  }));

  app.post('/api/friends/:userId/accept', auth, route(req => {
    if (!q.request.get(req.params.userId, req.user.id)) fail(404, 'That friend request is gone.');
    befriend(req.user.id, req.params.userId);
    return friendList(req.user.id);
  }));

  // Unfriend, decline a request, or cancel one you sent.
  app.delete('/api/friends/:userId', auth, route(req => {
    unfriend(req.user.id, req.params.userId);
    return friendList(req.user.id);
  }));

  // ---------- Profile cards ----------
  const callTimeOf = db.prepare('SELECT ms FROM call_time WHERE user_a = ? AND user_b = ?');
  // Start with this DM’s channels so SQLite never scans the sender’s entire history.
  const dmCounts = db.prepare(`SELECT COUNT(*) AS n FROM channels c CROSS JOIN messages msg ON msg.channel_id = c.id
    WHERE c.group_id = ? AND msg.user_id = ? AND msg.deleted = 0`);
  const betweenUs = (me, other) => {
    const [a, b] = me < other ? [me, other] : [other, me];
    const dm = q.directWith.get(me, other);
    const count = id => dm ? dmCounts.get(dm.id, id).n : 0;
    return { callTimeTogether: callTimeOf.get(a, b)?.ms ?? 0,
      dmMessages: { mine: count(me), theirs: count(other) } };
  };
  // Someone's card: shown to people who share a server or chat with them, are friends, or have a request between them.
  app.get('/api/users/:userId', auth, route(req => {
    const other = q.userById.get(req.params.userId);
    const me = req.user.id;
    if (!other || !knowsUser(me, other.id)) fail(404, 'That person was not found.');
    const friend = q.isFriend.get(me, other.id) ? 'friends' : q.request.get(other.id, me) ? 'incoming' : q.request.get(me, other.id) ? 'outgoing' : null;
    // Opened from a server (?server=id) both are in: when they joined it.
    const server = typeof req.query.server === 'string' && q.member.get(req.query.server, me) ? req.query.server : null;
    const channels = shownChannels(other.id);
    const serverJoinedAt = server ? q.memberSince.get(server, other.id)?.joined_at : undefined;
    return {
      user: { id: other.id, username: other.username, joinedAt: other.created_at,
        ...(hidesFrom(other.id, me) ? { status: 'offline' } : { status: statusOf(other.id, other.status),
          ...withCustomStatus(other.id), ...withActivity(other.id, other.status, me) }), ...profileShape(other.id, req.user),
        // The Twitch and YouTube channels they linked and chose to show.
        ...(channels.length && { channels }) },
      ...gameHistory(other, me),
      ...com?.profile(other.id, me, req.user, server),
      mutualServers: other.id === me ? [] : q.mutualServers.all(me, other.id)
        .map(g => ({ id: g.id, name: g.name, ...(g.icon_at && { icon: g.icon_at.toString(36) }) })),
      mutualFriends: other.id === me ? [] : q.mutualFriends.all(other.id, me),
      friend, blocked: q.blocks.all(me).some(u => u.id === other.id),
      ...(restricted(me, other.id) && { restricted: true }),
      ...(serverJoinedAt && { serverJoinedAt }),
      // You and them: time in calls together (ms) and messages in your DM (yours and theirs).
      ...(other.id !== me && betweenUs(me, other.id)),
      ...(other.id !== me && friendsOnlyFor(me, other.id) && { friendsOnly: true }),
      ...(other.id !== me && !q.isFriend.get(me, other.id) && q.dmsFriendsOnly.get(other.id)?.on_ === 2 && { messageRequests: true }),
      // For Destinova's owners and admins only: which app versions they last used, on which platform and when.
      ...(moderation.isAdmin(req.user) && { apps: pq.apps.all(other.id)
        .map(a => ({ platform: a.platform, lastAt: a.last_at, build: a.build ?? null, version: a.version ?? null })) }),
    };
  }));

  // ---------- DMs and group chats ----------
  // A DM is between two people; a group chat is a few friends (up to MAX_GROUP_CHAT) in one conversation. Both have one
  // text channel, with the same texting as servers. Whoever starts a group chat owns it and can remove people; anyone
  // in it can rename it and add their friends.
  const chatTitle = (group, viewerId, members = q.members.all(group.id)) => {
    const others = members.filter(m => m.id !== viewerId).map(m => seenName(m.username));
    if (group.kind === 'dm') return others[0] ?? 'Deleted account';
    return group.name || others.join(', ') || 'Just you';
  };
  // A new message, to the iPhones of those it's for (see push.mjs): everyone else in a DM or group chat, or in a server
  // whoever it @mentions or replies to (`pinged`, `tagged` the ones it @names). Encrypted words can't be read here: they
  // go along scrambled (`e`), with the conversation's key locked for that person, and the iPhone opens them itself
  // (the app's ios/NotificationService), showing "New message" if it can't. Left out when too long for a push.
  // A picture, video or GIF without words (`media`, see sentNote in chat.mjs) says so: "📷 Sent an image".
  function pushMessage({ group, channel, messageId, sender, words, enc, preview, media, pinged = null, tagged = new Set() }) {
    if (!push.on) return;
    const plain = String(words ?? '').replace(/<:([A-Za-z0-9_]{2,32}):[A-Za-z0-9-]{8,64}>/g, ':$1:')
      .replace(/(\*\*|__|~~|\|\||`)/g, '').replace(/^>>>\s*/gm, '').replace(/\s+/g, ' ').trim();
    const body = (media && (enc || !plain || isLoneGifLink(plain)) ? media : enc ? '' : notificationPreview(plain)) || 'New message';
    // iOS can hide the subtitle of a communication notification: a server's message names the server in its title.
    const name = seenName(sender.username);
    const title = group.kind === 'dm' ? name : group.kind === 'server' ? group.name + ' · ' + name : 'Group chat · ' + name;
    // Who sent it, for the iPhone to show their picture (`p`) with the app's logo in its corner.
    const from = { u: sender.username, p: pushPicture(sender.username) };
    if (group.kind !== 'server') {
      const sealed = m => {
        if (!enc) return null;
        const locked = kq.lockedKey.get(group.id, enc, m.id)?.key;
        return locked ? { c: group.id, v: enc, m: preview ?? words, k: locked } : null;
      };
      const members = q.members.all(group.id);
      push.tell(members.filter(m => m.id !== sender.id && !blockedEither(m.id, sender.id) && !requestFor(group, m.id)
        && !restrictedDm(group, m.id)).map(m => ({
        userId: m.id, kind: group.kind === 'dm' ? 'dm' : 'groupChat', title, body, target: `dm:${group.id}`, groupId: group.id,
        ...(group.kind !== 'dm' && { subtitle: chatTitle(group, m.id, members) }),
        sealed: sealed(m), from,
      })));
      return;
    }
    push.tell((pinged ?? []).map(id => ({
      userId: id, channelId: channel.id, messageId, kind: tagged.has(id) ? 'mention' : 'reply',
      title: tagged.has(id) ? name + ' tagged you in ' + group.name : title, body, target: `group:${group.id}`, groupId: group.id,
      subtitle: tagged.has(id) ? undefined : '#' + channel.name, from,
    })));
  }
  // Chats someone read (or wrote in) on the device signed in as [session]: their pushes leave Notification Centre on
  // their iPhones (push.mjs). A DM or group chat once nothing in it is unread; a server once no mention of them or
  // reply to them is (as the app does for what it has read itself).
  function pushRead(groups, userId, session) {
    if (!push.on) return;
    const targets = [];
    for (const g of groups) {
      const target = `${g.kind === 'server' ? 'group' : 'dm'}:${g.id}`;
      if (!push.shown(userId, target)) continue;
      const left = chat.unreadOf(g.id, userId);
      if (g.kind === 'server' ? left.mentions === 0 : !left.unread) targets.push(target);
    }
    if (targets.length) push.read(userId, targets, session);
  }
  function inboxMembers(ids) {
    const members = new Map();
    if (ids.length) for (const { group_id, ...member } of q.inboxMembers.iterate(JSON.stringify(ids))) {
      if (!members.has(group_id)) members.set(group_id, []);
      members.get(group_id).push(member);
    }
    return members;
  }
  function dmSummary(group, viewerId, encrypted = false, batch) {
    const members = batch ? batch.members.get(group.id) ?? [] : q.members.all(group.id);
    const previews = batch?.previews ?? chat.inboxPreviews([group.id], viewerId, encrypted);
    return {
      id: group.id, kind: group.kind, name: group.name || null, title: chatTitle(group, viewerId, members),
      ownerId: group.owner_id, isOwner: group.owner_id === viewerId, members: members.map(m => withStatus(m, viewerId)),
      ...(previews.get(group.id) ?? { channelId: null, unread: 0, last: null }),
      createdAt: group.created_at, ...withDmStreak(group),
    };
  }
  const memberChat = req => {
    const group = memberOfAny(req, req.params.chatId);
    if (group.kind === 'server') fail(404, 'That conversation was not found.');
    return group;
  };
  const groupChat = req => {
    const group = memberChat(req);
    if (group.kind !== 'group') fail(400, 'That’s a DM: start a group chat to add more people.');
    return group;
  };
  const blockedEither = (a, b) => Boolean(q.blockedEither.get(a, b, b, a));
  // [other] lets only friends message them, and [me] isn't one.
  const friendsOnlyFor = (me, other) => q.dmsFriendsOnly.get(other)?.on_ === 1 && !q.isFriend.get(me, other);
  // A DM is a message request for [viewerId] when they take requests, the other person isn't their friend, and they
  // haven't accepted it (or written in it): 'pending' or 'declined'; null when it's an ordinary DM for them.
  function requestFor(group, viewerId, takesRequests, members) {
    if (group.kind !== 'dm' || !(takesRequests ?? (q.dmsFriendsOnly.get(viewerId)?.on_ === 2))) return null;
    const other = (members ?? q.members.all(group.id)).find(m => m.id !== viewerId);
    if (!other || q.isFriend.get(viewerId, other.id)) return null;
    const state = q.requestState.get(group.id, viewerId)?.state;
    return state === 'accepted' ? null : state === 'declined' ? 'declined' : 'pending';
  }
  // A DM with someone [viewerId] restricted: it goes in their Restricted list (Privacy & Security), not their DMs, with
  // no notification or ring. The other person isn't told: for them it's an ordinary DM.
  const restrictedDm = (group, viewerId, members) => group.kind === 'dm' && Boolean(restrictedSets.get(viewerId)?.size)
    && (members ?? q.members.all(group.id)).some(m => m.id !== viewerId && restricted(viewerId, m.id));
  const chatName = value => (value == null || String(value).trim() === '' ? '' : text(value, { max: 40, name: 'Group chat name' }));

  // Your DMs and group chats, newest conversation first.
  app.get('/api/dms', auth, route(async req => {
    // Message requests come apart (`requests`, only those with a message in them), so they don't count as unread
    // or make a sound; declined ones aren't shown at all.
    // DMs with people you restricted come apart too (`restricted`), with no unread count, sound or notification.
    const me = req.user.id;
    const takesRequests = q.dmsFriendsOnly.get(me)?.on_ === 2;
    const groups = q.chatsOf.all(me);
    const classified = takesRequests || restrictedSets.get(me)?.size
      ? inboxMembers(groups.filter(g => g.kind === 'dm').map(g => g.id)) : null;
    const all = groups.map(g => {
      const members = classified?.get(g.id) ?? [];
      return { g, request: requestFor(g, me, takesRequests, members), restricted: restrictedDm(g, me, members) };
    });
    const chats = all.filter(c => !c.request && !c.restricted).map(c => c.g);
    const inCalls = await liveKit.occupants(chats.map(g => callRoom(g.id)), { wait: LIST_VOICE_WAIT_MS });
    // Fetch current membership and messages after the asynchronous call lookup.
    const ids = all.filter(c => c.request !== 'declined' || c.restricted).map(c => c.g.id);
    const encrypted = readsEncrypted(req);
    const batch = { members: inboxMembers(ids), previews: chat.inboxPreviews(ids, me, encrypted) };
    const summary = g => dmSummary(g, me, encrypted, batch);
    const newest = (a, b) => (b.last?.at ?? b.createdAt) - (a.last?.at ?? a.createdAt);
    // Closed ones stay out until something newer is in them (a message, or a call's line) or a call is going.
    const closed = new Map(q.closedOf.all(req.user.id).map(c => [c.group_id, c.closed_at]));
    const shown = d => !closed.has(d.id) || (d.last?.at ?? 0) > closed.get(d.id) || d.inCall.length > 0;
    return {
      stories: activeStories.all({ me, at: now() }),
      dms: chats.map(g => withCall(summary(g), inCalls.get(callRoom(g.id))))
        .filter(d => (d.kind !== 'dm' || d.members.length === 2) && shown(d))
        .sort(newest),
      requests: all.filter(c => c.request === 'pending' && !c.restricted).map(c => ({ ...summary(c.g), request: true }))
        .filter(d => d.members.length === 2 && d.last)
        .sort(newest),
      restricted: all.filter(c => c.restricted).map(c => ({ ...summary(c.g), restricted: true }))
        .filter(d => d.members.length === 2)
        .sort(newest),
    };
  }));

  // Start a DM ({ userIds: [one person] }), which opens the one you already have, or a group chat with friends
  // ({ userIds: [two or more], name? }).
  app.post('/api/dms', auth, limiter(30, 3600e3, req => req.user.id), route(req => {
    const me = req.user.id;
    const ids = [...new Set((Array.isArray(req.body.userIds) ? req.body.userIds : []).map(String))].filter(id => id !== me);
    if (!ids.length) fail(400, 'Choose who to message.');
    const people = ids.map(id => q.userById.get(id) ?? fail(404, 'That person was not found.'));
    for (const person of people) if (blockedEither(me, person.id)) fail(403, `You can’t message ${seenName(person.username)}.`);
    if (people.length === 1 && !req.body.group) {
      const [other] = people;
      if (!q.isFriend.get(me, other.id) && !q.sharesAny.get(other.id, me)) fail(403, `Add ${seenName(other.username)} as a friend to message them.`);
      if (friendsOnlyFor(me, other.id)) fail(403, `${seenName(other.username)} only takes messages from friends. Add them as a friend first.`);
      const found = q.directWith.get(me, other.id);
      if (found) {
        // Opening a DM you closed puts it back in your list.
        if (q.reopenChat.run(found.id, me).changes) dmsChanged(found.id, me);
        return { dm: dmSummary(found, me, readsEncrypted(req)) };
      }
      const id = randomUUID();
      transaction(() => {
        q.insertChat.run(id, '', me, 'dm-' + randomUUID(), now(), 'dm');
        q.insertMember.run(id, me, now());
        q.insertMember.run(id, other.id, now());
        chat.addFirstChannel(id, 'dm');
      });
      return { dm: dmSummary(q.group.get(id), me, readsEncrypted(req)) };
    }
    if (people.length + 1 > MAX_GROUP_CHAT) fail(400, `A group chat can have up to ${MAX_GROUP_CHAT} people.`);
    for (const person of people) if (!q.isFriend.get(me, person.id)) fail(403, `You can only add friends to a group chat (${seenName(person.username)} isn’t one yet).`);
    const id = randomUUID();
    transaction(() => {
      q.insertChat.run(id, chatName(req.body.name), me, 'chat-' + randomUUID(), now(), 'group');
      q.insertMember.run(id, me, now());
      for (const person of people) q.insertMember.run(id, person.id, now());
      chat.addFirstChannel(id, 'chat');
    });
    return { dm: dmSummary(q.group.get(id), me, readsEncrypted(req)) };
  }));

  app.get('/api/dms/:chatId', auth, route(req => ({ dm: dmSummary(memberChat(req), req.user.id, readsEncrypted(req)) })));

  // Close a DM or group chat: it leaves your list (only yours) until a new message comes or you open it again
  // (POST /api/dms with them, or /reopen). Nothing in it changes.
  app.post('/api/dms/:chatId/close', auth, route(req => {
    const group = memberChat(req);
    q.closeChat.run(group.id, req.user.id, now());
    dmsChanged(group.id, req.user.id);
  }));
  app.post('/api/dms/:chatId/reopen', auth, route(req => {
    const group = memberChat(req);
    if (q.reopenChat.run(group.id, req.user.id).changes) dmsChanged(group.id, req.user.id);
    return { dm: dmSummary(group, req.user.id, readsEncrypted(req)) };
  }));
  // Delete a conversation for yourself: all its messages so far are gone for you (the others keep theirs), it's read,
  // and it's closed. Writing again, or their next message, starts it afresh in your list.
  app.post('/api/dms/:chatId/delete', auth, route(req => {
    const group = memberChat(req);
    chat.viewChanged(req.user.id); // your other devices, with it open, have messages that are gone now
    transaction(() => {
      q.hideAllIn.run(req.user.id, group.id);
      chat.readAllIn(group.id, req.user.id);
      q.closeChat.run(group.id, req.user.id, now());
    });
    pushRead([group], req.user.id, req.tokenHash);
    dmsChanged(group.id, req.user.id);
  }));

  // Answer a message request: { accept: true } moves it to your DMs; false declines it (it's hidden, and they can't
  // message or call you there unless you become friends or let everyone message you).
  app.post('/api/dms/:chatId/request', auth, route(req => {
    const group = memberChat(req);
    if (!requestFor(group, req.user.id)) fail(400, 'That isn’t a message request.');
    q.setRequestState.run(group.id, req.user.id, req.body?.accept === true ? 'accepted' : 'declined');
    dmsChanged(group.id, req.user.id);
    return { dm: dmSummary(group, req.user.id, readsEncrypted(req)) };
  }));

  app.patch('/api/dms/:chatId', auth, route(req => {
    const group = groupChat(req);
    q.renameGroup.run(chatName(req.body.name), group.id);
    chat.changed(chat.firstChannel(group.id));
    return { dm: dmSummary(q.group.get(group.id), req.user.id, readsEncrypted(req)) };
  }));

  app.post('/api/dms/:chatId/members', auth, route(req => {
    const group = groupChat(req);
    const friend = q.userById.get(String(req.body.userId ?? ''));
    if (!friend || !q.isFriend.get(req.user.id, friend.id)) fail(404, 'You can only add your friends.');
    if (q.member.get(group.id, friend.id)) fail(400, `${seenName(friend.username)} is already in this group chat.`);
    if (q.memberCount.get(group.id).n >= MAX_GROUP_CHAT) fail(400, `A group chat can have up to ${MAX_GROUP_CHAT} people.`);
    q.insertMember.run(group.id, friend.id, now());
    chat.changed(chat.firstChannel(group.id));
    return { dm: dmSummary(group, req.user.id, readsEncrypted(req)) };
  }));

  // The owner removes someone; anyone can remove themselves (leave). The last one out deletes the chat, and an owner
  // who leaves hands it to whoever has been in it longest.
  app.delete('/api/dms/:chatId/members/:userId', auth, route(async req => {
    const group = groupChat(req);
    const target = req.params.userId;
    if (target !== req.user.id && group.owner_id !== req.user.id) fail(403, 'Only the group chat’s owner can remove people.');
    transaction(() => {
      q.deleteMember.run(group.id, target);
      const left = q.members.all(group.id);
      if (!left.length) q.deleteGroup.run(group.id);
      else if (target === group.owner_id) q.setOwner.run(q.handOverTo.get(group.id).user_id, group.id);
    });
    chat.changed(chat.firstChannel(group.id));
    // Someone removed (or who left) is out of the chat's call too, so they can't keep listening in.
    await liveKit.removeParticipant(callRoom(group.id), target);
  }));

  // The owner takes someone out of the group chat's call (they stay in the chat and can join again), like Disconnect
  // members in a server's voice rooms.
  app.post('/api/dms/:chatId/members/:userId/disconnect', auth, route(async req => {
    const group = groupChat(req);
    const target = req.params.userId;
    if (target === req.user.id) fail(400, 'Hang up to leave the call yourself.');
    if (group.owner_id !== req.user.id) fail(403, 'Only the group chat’s owner can disconnect people from its call.');
    if (!q.member.get(group.id, target)) fail(404, 'They aren’t in this group chat.');
    await liveKit.removeParticipant(callRoom(group.id), target);
    liveKit.forget(callRoom(group.id));
  }));

  // ---------- End-to-end encryption (DMs and group chats) ----------
  // The app makes everything here; the server only keeps it. A person's key pair: the public half, and the private half
  // locked (AES-GCM) with a key the app makes from their password (PBKDF2, `salt`, `iterations`). A conversation's key:
  // random, one copy per member locked to their public key, with a new version when its people (or their keys) change.
  const B64 = /^[A-Za-z0-9+/]+={0,2}$/;
  const b64 = (value, bytes, name) => {
    const ok = typeof value === 'string' && B64.test(value) && Buffer.from(value, 'base64').length === bytes;
    return ok ? value : fail(400, `That ${name} isn’t valid.`);
  };
  const PUBLIC_BYTES = 32;
  const LOCKED_PRIVATE_BYTES = 12 + 32 + 16; // nonce, key, tag
  const LOCKED_CHAT_KEY_BYTES = 32 + 12 + 32 + 16; // one-time public key, nonce, key, tag
  const kq = {
    userKey: db.prepare('SELECT public_key, private_key, salt, iterations FROM user_keys WHERE user_id = ?'),
    putUserKey: db.prepare('INSERT INTO user_keys (user_id, public_key, private_key, salt, iterations, created_at) VALUES (?, ?, ?, ?, ?, ?)'),
    dropUserKey: db.prepare('DELETE FROM user_keys WHERE user_id = ?'),
    publicKeys: db.prepare(`SELECT m.user_id AS id, k.public_key FROM members m LEFT JOIN user_keys k ON k.user_id = m.user_id
      WHERE m.group_id = ?`),
    current: db.prepare('SELECT MAX(version) AS version FROM chat_keys WHERE group_id = ?'),
    version: db.prepare('SELECT 1 FROM chat_keys WHERE group_id = ? AND version = ? LIMIT 1'),
    lockedFor: db.prepare('SELECT user_id, public_key FROM chat_keys WHERE group_id = ? AND version = ?'),
    mine: db.prepare('SELECT version, key FROM chat_keys WHERE group_id = ? AND user_id = ? ORDER BY version'),
    allMine: db.prepare(`SELECT k.group_id, k.version, k.key FROM chat_keys k JOIN members m ON m.group_id = k.group_id AND m.user_id = k.user_id
      WHERE k.user_id = ? ORDER BY k.group_id, k.version`),
    putChatKey: db.prepare('INSERT INTO chat_keys (group_id, version, user_id, public_key, key, created_at) VALUES (?, ?, ?, ?, ?, ?)'),
    lockedKey: db.prepare('SELECT key FROM chat_keys WHERE group_id = ? AND version = ? AND user_id = ?'),
  };
  app.get('/api/me/keys', auth, route(req => {
    const key = kq.userKey.get(req.user.id);
    return { key: key ? { publicKey: key.public_key, privateKey: key.private_key, salt: key.salt, iterations: key.iterations } : null };
  }));
  // Only once: a key pair is never replaced, as that would lock you out of your conversations (a password reset
  // clears it, and the app then makes a new one).
  app.put('/api/me/keys', auth, limiter(20, 3600e3, req => req.user.id), route(req => {
    const iterations = Number(req.body.iterations);
    if (!Number.isInteger(iterations) || iterations < 100000 || iterations > 5000000) fail(400, 'That key isn’t valid.');
    const row = [b64(req.body.publicKey, PUBLIC_BYTES, 'key'), b64(req.body.privateKey, LOCKED_PRIVATE_BYTES, 'key'), b64(req.body.salt, 16, 'key')];
    if (kq.userKey.get(req.user.id)) fail(409, 'You already have an encryption key. Sign in again to unlock it.');
    kq.putUserKey.run(req.user.id, ...row, iterations, now());
  }));
  // Your locked copies of the keys of every conversation you're in, so the app can open them all at once.
  app.get('/api/me/chat-keys', auth, route(req => ({
    keys: kq.allMine.all(req.user.id).map(k => ({ chatId: k.group_id, version: k.version, key: k.key })),
  })));
  // Where a conversation's encryption stands: everyone's public key (null for someone whose app doesn't have
  // encryption yet), the current key version, whether it needs a new one (`stale`: its people or their keys have
  // changed since), and your locked copies of each version.
  function keyState(groupId, userId) {
    const members = kq.publicKeys.all(groupId).map(m => ({ id: m.id, publicKey: m.public_key ?? null }));
    const version = kq.current.get(groupId).version ?? 0;
    const lockedFor = new Map(version ? kq.lockedFor.all(groupId, version).map(r => [r.user_id, r.public_key]) : []);
    const stale = !version || lockedFor.size !== members.length || members.some(m => lockedFor.get(m.id) !== m.publicKey);
    return { members, version, stale, keys: kq.mine.all(groupId, userId) };
  }
  app.get('/api/dms/:chatId/keys', auth, route(req => keyState(memberChat(req).id, req.user.id)));
  // A new version of a conversation's key, locked for each person in it (all of them, each with their current
  // public key). Two apps making one at the same moment: the second is told to use the first's.
  const rekeyed = new Map(); // conversation id → when it got a new key without needing one
  app.post('/api/dms/:chatId/keys', auth, limiter(60, 3600e3, req => req.user.id), route(req => {
    const group = memberChat(req);
    const version = Number(req.body.version);
    const given = Array.isArray(req.body.keys) ? req.body.keys : [];
    transaction(() => {
      const state = keyState(group.id, req.user.id);
      if (version !== state.version + 1) fail(409, 'Someone just changed this conversation’s key. Try again.');
      if (state.members.some(m => !m.publicKey)) fail(400, 'Not everyone here can use encryption yet.');
      const byUser = new Map(given.map(k => [String(k?.userId), k]));
      if (byUser.size !== given.length || byUser.size !== state.members.length) fail(409, 'The people here have changed. Try again.');
      for (const m of state.members) {
        const k = byUser.get(m.id);
        if (!k || k.publicKey !== m.publicKey) fail(409, 'The people here have changed. Try again.');
        kq.putChatKey.run(group.id, version, m.id, m.publicKey, b64(k.key, LOCKED_CHAT_KEY_BYTES, 'key'), now());
      }
      // A new key when nothing changed (the app only makes one when the people or their keys did): a few an hour per
      // conversation, or one member could pile up versions the others then have to keep. Counted only for a key that
      // was otherwise right (refused here, it isn't kept).
      if (!state.stale) {
        const t = now();
        const recent = (rekeyed.get(group.id) ?? []).filter(at => t - at < 3600e3);
        if (recent.length >= 3) fail(429, 'Too many attempts. Try again in an hour.');
        recent.push(t);
        if (rekeyed.size > 5000) rekeyed.clear();
        rekeyed.set(group.id, recent);
      }
    });
    return keyState(group.id, req.user.id);
  }));

  // A new role goes at the bottom.
  app.post('/api/groups/:groupId/roles', auth, route(async req => {
    const group = allowedGroup(req, 'manage_roles');
    const { n, top } = rq.roleCount.get(group.id);
    if (n >= MAX_ROLES) fail(400, `A server can have up to ${MAX_ROLES} roles.`);
    const perms = cleanPerms(req.body.permissions);
    mustHavePerms(group, req, perms);
    const roleName = text(req.body.name, { max: 32, name: 'Role name' });
    const roleId = randomUUID();
    rq.insertRole.run(roleId, group.id, roleName, roleColor(req.body.color), top + 1,
      req.body.auto ? 1 : 0, now(), perms.join(','), secondColor(req.body.color2), req.body.animated ? 1 : 0,
      req.body.hidden ? 1 : 0, req.body.plain ? 1 : 0, req.body.mentionable === false ? 0 : 1);
    if (req.body.noLinks || req.body.noEmbeds) rq.setLinkLimits.run(req.body.noLinks ? 1 : 0, req.body.noEmbeds ? 1 : 0, roleId);
    audit(group, req, `made the role ${roleName}`);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  app.patch('/api/roles/:roleId', auth, route(async req => {
    const { role, group } = managedRole(req);
    let perms = permsOf(role);
    // A platform role can be renamed and recoloured, but it gives nothing and nobody gets it by joining.
    if (role.platform) {
      req.body.permissions = null;
      req.body.auto = null;
    }
    if (req.body.permissions != null) {
      const known = req.body.knownPermissions == null ? OLD_APP_PERMISSIONS : cleanPerms(req.body.knownPermissions);
      // Ones the app doesn't know about stay as they were.
      const wanted = [...cleanPerms(req.body.permissions).filter(p => known.includes(p)), ...perms.filter(p => !known.includes(p))];
      // Only the permissions you change are checked: a role can keep ones you don't have, if you leave them alone.
      const added = wanted.filter(p => !perms.includes(p));
      mustHavePerms(group, req, [...added, ...perms.filter(p => !wanted.includes(p))]);
      // As when setting up the onboarding: a role anyone can pick in it can't carry permissions.
      if (added.length && onboardingJson(group.id).questions.some(qn => qn.options.some(o => o.roleIds.includes(role.id)))) {
        fail(400, `${role.name} is given by an onboarding answer anyone can pick, so it can’t have permissions.`);
      }
      perms = wanted;
    }
    // A role everyone gets by joining: turning that on is giving it out, so its permissions have to be your own (as when
    // giving it to someone). Otherwise a role manager could hand a role with more than they have to an account that joins.
    if (req.body.auto != null && Boolean(req.body.auto) && !role.auto) mustHavePerms(group, req, perms);
    rq.updateRole.run(
      req.body.name == null ? role.name : text(req.body.name, { max: 32, name: 'Role name' }),
      req.body.color == null ? role.color : roleColor(req.body.color),
      req.body.auto == null ? role.auto : req.body.auto ? 1 : 0,
      perms.join(','),
      // Left out (as older apps do): kept. null: back to one colour.
      req.body.color2 === undefined ? role.color2 : secondColor(req.body.color2),
      req.body.animated == null ? role.animated : req.body.animated ? 1 : 0,
      // Left out (as older apps do): kept.
      req.body.hidden == null ? role.hidden : req.body.hidden ? 1 : 0,
      req.body.plain == null ? role.plain : req.body.plain ? 1 : 0,
      // Whether anyone can @mention it. Left out (as older apps do): kept.
      req.body.mentionable == null ? role.mentionable : req.body.mentionable ? 1 : 0,
      role.id,
    );
    // Link limits. Left out (as older apps do): kept.
    if (req.body.noLinks != null || req.body.noEmbeds != null) {
      const noLinks = req.body.noLinks == null ? role.no_links : req.body.noLinks ? 1 : 0;
      const noEmbeds = req.body.noEmbeds == null ? role.no_embeds : req.body.noEmbeds ? 1 : 0;
      rq.setLinkLimits.run(noLinks, noEmbeds, role.id);
      if (noLinks !== role.no_links) audit(group, req, noLinks ? `stopped the role ${role.name} from sending links` : `let the role ${role.name} send links again`);
      if (noEmbeds !== role.no_embeds) audit(group, req, noEmbeds ? `turned off link previews for the role ${role.name}` : `turned link previews back on for the role ${role.name}`);
    }
    if (req.body.mentionable != null && (req.body.mentionable ? 1 : 0) !== role.mentionable) {
      audit(group, req, req.body.mentionable ? `let anyone @mention the role ${role.name}`
        : `made the role ${role.name} mentionable only by those who can mention everyone`);
    }
    if (req.body.permissions != null) await dropUnseen(group); // e.g. no longer Manage channels: out of private rooms
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // A role's icon: an emoji (PUT with { emoji }) or a picture (PUT with the image's bytes, PNG, JPEG, WebP or GIF,
  // up to 1 MB). One replaces the other. DELETE takes it away.
  const MAX_ROLE_ICON_BYTES = 1024 * 1024;
  const roleIconBody = express.raw({ type: t => !String(t.headers['content-type'] ?? '').includes('json'), limit: MAX_ROLE_ICON_BYTES });
  const readRoleIcon = (req, res, next) => roleIconBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Role icons can be up to 1 MB.') : error));
  app.put('/api/roles/:roleId/icon', auth, limiter(60, 3600e3, req => req.user.id), readRoleIcon, route(async req => {
    const { role, group } = managedRole(req);
    if (Buffer.isBuffer(req.body)) {
      const type = req.body.length && imageType(req.body);
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      await moderation.checkPicture(req.body, type, req.user, { where: 'a role icon', groupId: group.id });
      transaction(() => {
        rq.putRoleIcon.run(role.id, req.body, type, now());
        rq.setIcon.run(null, role.id);
      });
    } else {
      const emoji = String(req.body?.emoji ?? '');
      if (!isEmoji(emoji)) fail(400, 'Choose an emoji.');
      transaction(() => {
        rq.dropRoleIcon.run(role.id);
        rq.setIcon.run(emoji, role.id);
      });
    }
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/roles/:roleId/icon', auth, route(async req => {
    const { role, group } = managedRole(req);
    transaction(() => {
      rq.dropRoleIcon.run(role.id);
      rq.setIcon.run(null, role.id);
    });
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // Anyone signed in can see a role's picture (like profile pictures), with an ETag for cheap re-checks.
  app.get('/api/roles/:roleId/icon', auth, (req, res, next) => {
    const icon = rq.roleIconAt.get(req.params.roleId);
    if (!icon) return next(new ApiError(404, 'No icon.'));
    sendPicture(req, res, icon.updated_at.toString(36), () => rq.roleIcon.get(req.params.roleId));
  });

  // ---------- Server emojis and icon ----------
  // A server's own emojis (up to 50), put up by people who may change its settings: a name (2–32 letters, digits or
  // _) and a picture (PNG, JPEG or WebP up to 1 MB, a GIF up to 3 MB). Messages and reactions use them as :name:, so apps that
  // don't know them show the name. Anyone in the server can see them.
  const MAX_EMOJIS = 50;
  const eq = {
    list: db.prepare('SELECT id, name FROM group_emojis WHERE group_id = ? ORDER BY created_at, id'),
    count: db.prepare('SELECT COUNT(*) AS n FROM group_emojis WHERE group_id = ?'),
    byName: db.prepare('SELECT id FROM group_emojis WHERE group_id = ? AND name = ?'),
    // Without the picture, which only whoever sends or copies it needs to read (`whole`).
    one: db.prepare('SELECT id, group_id, name FROM group_emojis WHERE id = ?'),
    whole: db.prepare('SELECT * FROM group_emojis WHERE id = ?'),
    insert: db.prepare('INSERT INTO group_emojis (id, group_id, name, image, type, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    rename: db.prepare('UPDATE group_emojis SET name = ? WHERE id = ?'),
    drop: db.prepare('DELETE FROM group_emojis WHERE id = ?'),
    iconAt: db.prepare('SELECT updated_at FROM group_icons WHERE group_id = ?'),
    icon: db.prepare('SELECT image, type, updated_at FROM group_icons WHERE group_id = ?'),
    putIcon: db.prepare(`INSERT INTO group_icons (group_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(group_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    dropIcon: db.prepare('DELETE FROM group_icons WHERE group_id = ?'),
    bannerAt: db.prepare('SELECT updated_at FROM group_banners WHERE group_id = ?'),
    banner: db.prepare('SELECT image, type, updated_at FROM group_banners WHERE group_id = ?'),
    putBanner: db.prepare(`INSERT INTO group_banners (group_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(group_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    dropBanner: db.prepare('DELETE FROM group_banners WHERE group_id = ?'),
  };
  const emojiNameIn = value => /^:([A-Za-z0-9_]{2,32}):$/.exec(String(value))?.[1] ?? '';
  const emojiName = value => {
    const name = String(value ?? '').trim().replace(/^:|:$/g, '').replace(/[\s-]+/g, '_');
    if (!/^[A-Za-z0-9_]{2,32}$/.test(name)) fail(400, 'Emoji names are 2 to 32 letters, digits or _.');
    return name;
  };
  const MAX_SERVER_PICTURE_BYTES = 1024 * 1024;
  const pictureBody = express.raw({ type: () => true, limit: MAX_SERVER_PICTURE_BYTES });
  const readServerPicture = (req, res, next) => pictureBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Pictures here can be up to 1 MB.') : error));
  // An emoji (a server's or your own): a GIF can be up to 3 MB, any other picture up to 1 MB.
  const MAX_GIF_EMOJI_BYTES = 3 * 1024 * 1024;
  const emojiBody = express.raw({ type: () => true, limit: MAX_GIF_EMOJI_BYTES });
  const readEmojiPicture = (req, res, next) => emojiBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Emojis can be up to 3 MB (a GIF) or 1 MB.') : error));
  const pictureIn = req => {
    const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
    const type = bytes.length && imageType(bytes);
    if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
    return { bytes, type };
  };
  const emojiPictureIn = req => {
    const picture = pictureIn(req);
    if (picture.type !== 'image/gif' && picture.bytes.length > MAX_SERVER_PICTURE_BYTES) {
      fail(413, 'That picture is too big. Emojis can be up to 1 MB (a GIF up to 3 MB).');
    }
    return picture;
  };
  // Sends the picture [read] gives, unless whoever asks has this [version] of it already: then it isn't read at all.
  const sendPicture = (req, res, version, read) => {
    const etag = `"${version}"`;
    res.set({ etag, 'cache-control': 'private, max-age=86400' });
    if (req.get('if-none-match') === etag) return res.status(304).end();
    const { image, type } = read();
    res.set('content-type', type).end(asBuffer(image));
  };
  function managedEmoji(req) {
    const emoji = eq.one.get(req.params.emojiId);
    if (!emoji) fail(404, 'That emoji was not found.');
    return { emoji, group: allowedGroup(req, 'manage_server', emoji.group_id) };
  }

  // Asked before the picture is checked and again after it: another one may have come in meanwhile (sent twice).
  const roomForServerEmoji = (groupId, name) => {
    if (eq.count.get(groupId).n >= MAX_EMOJIS) fail(400, `A server can have up to ${MAX_EMOJIS} emojis.`);
    if (eq.byName.get(groupId, name)) fail(400, `This server already has an emoji called :${name}:.`);
  };

  // POST the picture's bytes, with the name in ?name=.
  app.post('/api/groups/:groupId/emojis', auth, limiter(60, 3600e3, req => req.user.id), readEmojiPicture, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const name = emojiName(req.query.name);
    const { bytes, type } = emojiPictureIn(req);
    roomForServerEmoji(group.id, name);
    await moderation.checkPicture(bytes, type, req.user, { where: 'a server emoji', groupId: group.id });
    roomForServerEmoji(group.id, name);
    eq.insert.run(randomUUID(), group.id, name, bytes, type, req.user.id, now());
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.patch('/api/emojis/:emojiId', auth, route(async req => {
    const { emoji, group } = managedEmoji(req);
    const name = emojiName(req.body?.name);
    const taken = eq.byName.get(group.id, name);
    if (taken && taken.id !== emoji.id) fail(400, `This server already has an emoji called :${name}:.`);
    eq.rename.run(name, emoji.id);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/emojis/:emojiId', auth, route(async req => {
    const { emoji, group } = managedEmoji(req);
    eq.drop.run(emoji.id);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // An emoji's picture (a server's or someone's own) never changes (a new picture is a new emoji), so it can be kept
  // for long.
  app.get('/api/emojis/:emojiId', auth, (req, res, next) => {
    const { emojiId } = req.params;
    if (!eq.one.get(emojiId) && !ueq.one.get(emojiId)) return next(new ApiError(404, 'No emoji.'));
    sendPicture(req, res, emojiId, () => eq.whole.get(emojiId) ?? ueq.whole.get(emojiId));
  });

  // ---------- Your own emojis ----------
  // Up to 50 emojis of your own, on your profile: ones you put up, and ones you saved from a message or a reaction (a
  // copy, so it stays when the original is deleted). Yours and those of every server you're in work anywhere (DMs and
  // other servers too) as <:name:id>; apps from before show that as words.
  const MAX_MY_EMOJIS = 50;
  const ueq = {
    list: db.prepare('SELECT id, name, source_id FROM user_emojis WHERE user_id = ? ORDER BY created_at, id'),
    count: db.prepare('SELECT COUNT(*) AS n FROM user_emojis WHERE user_id = ?'),
    byName: db.prepare('SELECT id FROM user_emojis WHERE user_id = ? AND name = ?'),
    bySource: db.prepare('SELECT id FROM user_emojis WHERE user_id = ? AND (source_id = ? OR id = ?)'),
    one: db.prepare('SELECT id, user_id, name FROM user_emojis WHERE id = ?'), // without the picture, as for a server's
    whole: db.prepare('SELECT * FROM user_emojis WHERE id = ?'),
    insert: db.prepare('INSERT INTO user_emojis (id, user_id, name, image, type, source_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    rename: db.prepare('UPDATE user_emojis SET name = ? WHERE id = ?'),
    drop: db.prepare('DELETE FROM user_emojis WHERE id = ?'),
    ofServers: db.prepare(`SELECT e.id, e.name, e.group_id FROM group_emojis e JOIN members m ON m.group_id = e.group_id
      WHERE m.user_id = ? ORDER BY e.created_at, e.id`),
  };
  const emojiToken = value => /^<:([A-Za-z0-9_]{2,32}):([A-Za-z0-9-]{8,64})>$/.exec(String(value));
  /// Whether [userId] may use [value] in [group]: the server's own as :name:, or as <:name:id> one of theirs or of a
  /// server they're in (given back as it's kept, with the emoji's current name).
  function usableEmoji(group, value, userId) {
    const token = emojiToken(value);
    if (!token) return group?.kind === 'server' && Boolean(eq.byName.get(group.id, emojiNameIn(value)));
    const id = token[2];
    const mine = ueq.one.get(id);
    if (mine?.user_id === userId) return `<:${mine.name}:${mine.id}>`;
    const server = eq.one.get(id);
    if (server && q.member.get(server.group_id, userId)) return `<:${server.name}:${server.id}>`;
    return false;
  }
  function myEmojis(userId) {
    const byServer = new Map();
    for (const e of ueq.ofServers.all(userId)) {
      byServer.set(e.group_id, [...byServer.get(e.group_id) ?? [], { id: e.id, name: e.name }]);
    }
    return {
      mine: ueq.list.all(userId).map(e => ({ id: e.id, name: e.name, ...(e.source_id && { savedFrom: e.source_id }) })),
      servers: q.groupsOf.all(userId).filter(g => byServer.has(g.id)).map(g => ({ id: g.id, name: g.name,
        ...(g.icon_at && { icon: g.icon_at.toString(36) }), emojis: byServer.get(g.id) })),
    };
  }
  /// [name], or name_2, name_3… if you already have one called that.
  function freeName(userId, name) {
    for (let n = 1; ; n++) {
      const tail = n === 1 ? '' : `_${n}`;
      const tried = name.slice(0, 32 - tail.length) + tail;
      if (!ueq.byName.get(userId, tried)) return tried;
    }
  }
  const roomForEmoji = (userId, name) => {
    if (ueq.count.get(userId).n >= MAX_MY_EMOJIS) fail(400, `You can have up to ${MAX_MY_EMOJIS} emojis. Delete one first.`);
    if (name && ueq.byName.get(userId, name)) fail(400, `You already have an emoji called :${name}:.`);
  };
  function ownEmoji(req) {
    const emoji = ueq.one.get(req.params.emojiId);
    if (!emoji || emoji.user_id !== req.user.id) fail(404, 'That emoji was not found.');
    return emoji;
  }

  // Yours, and those of the servers you're in (by server).
  app.get('/api/me/custom-emojis', auth, route(req => myEmojis(req.user.id)));
  // POST the picture's bytes, with the name in ?name=.
  app.post('/api/me/custom-emojis', auth, limiter(60, 3600e3, req => req.user.id), readEmojiPicture, route(async req => {
    const name = emojiName(req.query.name);
    const { bytes, type } = emojiPictureIn(req);
    roomForEmoji(req.user.id, name);
    await moderation.checkPicture(bytes, type, req.user, { where: 'an emoji' });
    roomForEmoji(req.user.id, name);
    ueq.insert.run(randomUUID(), req.user.id, name, bytes, type, null, now());
    return myEmojis(req.user.id);
  }));
  // A GIPHY GIF (its link, { url }) as an emoji, { name }: yours (usable anywhere), or the server's with { groupId }
  // (needs Manage server). It stays animated.
  const gifEmoji = async url => {
    let bytes;
    try {
      bytes = await gifs.emojiPicture?.(url);
    } catch {
      fail(502, 'Couldn’t get that GIF from GIPHY. Try again in a moment.');
    }
    if (!bytes) fail(400, 'Only GIFs from the GIF picker can be made into emojis.');
    return { bytes, type: 'image/gif' };
  };
  app.post('/api/me/custom-emojis/gif', auth, limiter(60, 3600e3, req => req.user.id), route(async req => {
    const name = emojiName(req.body?.name);
    const groupId = req.body?.groupId;
    if (groupId) {
      const group = allowedGroup(req, 'manage_server', String(groupId));
      roomForServerEmoji(group.id, name);
      const { bytes, type } = await gifEmoji(req.body?.url);
      await moderation.checkPicture(bytes, type, req.user, { where: 'a server emoji', groupId: group.id });
      roomForServerEmoji(group.id, name);
      eq.insert.run(randomUUID(), group.id, name, bytes, type, req.user.id, now());
      groupChanged(group.id);
      return { group: await groupDetail(group, req.user.id) };
    }
    roomForEmoji(req.user.id, name);
    const { bytes, type } = await gifEmoji(req.body?.url);
    await moderation.checkPicture(bytes, type, req.user, { where: 'an emoji' });
    roomForEmoji(req.user.id, name);
    ueq.insert.run(randomUUID(), req.user.id, name, bytes, type, null, now());
    return myEmojis(req.user.id);
  }));
  // Saves a copy of an emoji you saw ({ id }, a server's or someone's own) to yours, under its name (or { name }).
  app.post('/api/me/custom-emojis/save', auth, limiter(120, 3600e3, req => req.user.id), route(req => {
    const id = String(req.body?.id ?? '');
    const from = eq.whole.get(id) ?? ueq.whole.get(id);
    if (!from) fail(404, 'That emoji was not found.');
    if (ueq.bySource.get(req.user.id, from.source_id ?? from.id, from.id)
      || (from.source_id && ueq.bySource.get(req.user.id, from.id, from.source_id))) {
      fail(400, 'That emoji is already in your emojis.');
    }
    roomForEmoji(req.user.id);
    const name = freeName(req.user.id, req.body?.name ? emojiName(req.body.name) : from.name);
    const saved = randomUUID();
    ueq.insert.run(saved, req.user.id, name, from.image, from.type, from.source_id ?? from.id, now());
    return { ...myEmojis(req.user.id), saved: { id: saved, name } };
  }));
  app.patch('/api/me/custom-emojis/:emojiId', auth, route(req => {
    const emoji = ownEmoji(req);
    const name = emojiName(req.body?.name);
    const taken = ueq.byName.get(req.user.id, name);
    if (taken && taken.id !== emoji.id) fail(400, `You already have an emoji called :${name}:.`);
    ueq.rename.run(name, emoji.id);
    return myEmojis(req.user.id);
  }));
  app.delete('/api/me/custom-emojis/:emojiId', auth, route(req => {
    ueq.drop.run(ownEmoji(req).id);
    return myEmojis(req.user.id);
  }));

  // The server's icon, shown in the server list instead of its initials. Up to 5 MB, so moving GIFs fit (they go up as
  // they are; still pictures are made small by the app).
  const MAX_SERVER_ICON_BYTES = 5 * 1024 * 1024;
  const serverIconBody = express.raw({ type: () => true, limit: MAX_SERVER_ICON_BYTES });
  const readServerIcon = (req, res, next) => serverIconBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Server icons can be up to 5 MB.') : error));
  app.put('/api/groups/:groupId/icon', auth, limiter(30, 3600e3, req => req.user.id), readServerIcon, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const { bytes, type } = pictureIn(req);
    await moderation.checkPicture(bytes, type, req.user, { where: 'a server icon', groupId: group.id });
    eq.putIcon.run(group.id, bytes, type, now());
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/groups/:groupId/icon', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    eq.dropIcon.run(group.id);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // Anyone signed in can see a server's icon (it shows on invites too).
  app.get('/api/groups/:groupId/icon', auth, (req, res, next) => {
    const icon = eq.iconAt.get(req.params.groupId);
    if (!icon) return next(new ApiError(404, 'No icon.'));
    sendPicture(req, res, icon.updated_at.toString(36), () => eq.icon.get(req.params.groupId));
  });

  // The server's banner: a wide picture (made 16:9 by the app; GIFs and moving WebPs go up as they are, so up to
  // 10 MB, like profile banners) across the top of its channel list and on its invites.
  const groupBannerBody = express.raw({ type: () => true, limit: MAX_BANNER_BYTES });
  const readGroupBanner = (req, res, next) => groupBannerBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Banners can be up to 10 MB.') : error));
  app.put('/api/groups/:groupId/banner', auth, limiter(30, 3600e3, req => req.user.id), readGroupBanner, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const { bytes, type } = pictureIn(req);
    await moderation.checkPicture(bytes, type, req.user, { where: 'a server banner', groupId: group.id });
    eq.putBanner.run(group.id, bytes, type, now());
    audit(group, req, 'changed the server banner');
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/groups/:groupId/banner', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    eq.dropBanner.run(group.id);
    audit(group, req, 'removed the server banner');
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // Anyone signed in can see a server's banner (it shows on invites too).
  app.get('/api/groups/:groupId/banner', auth, async (req, res, next) => {
    const copy = await bannerCopy('group_banners', req.params.groupId, req);
    const banner = eq.bannerAt.get(req.params.groupId);
    if (!banner) return next(new ApiError(404, 'No banner.'));
    if (copy?.at === banner.updated_at) {
      res.set('x-sized', req.query.w);
      return sendPicture(req, res, `${banner.updated_at.toString(36)}-${req.query.w}`, () => copy);
    }
    sendPicture(req, res, banner.updated_at.toString(36), () => eq.banner.get(req.params.groupId));
  });
  // And without signing in, to whoever has a working invite: the picture a shared invite link shows in other apps.
  app.get('/invite/:code/banner', (req, res, next) => {
    const group = q.groupByCode.get(codeOf(req.params.code));
    const banner = group && eq.banner.get(group.id);
    if (!banner) return next(new ApiError(404, 'No banner.'));
    res.set({ 'cache-control': 'public, max-age=3600', 'content-type': banner.type }).end(asBuffer(banner.image));
  });
  // The invite as a picture of the app's invite card (invite-card.mjs), what the link shows in Discord and other apps.
  // Kept for the same server and look (the counts included), so a link shared in a busy chat is drawn once.
  const cards = new Map();
  const inviteCardFacts = group => {
    const members = q.members.all(group.id);
    return { name: group.name, members: members.length,
      online: members.filter(m => statusOf(m.id, m.status) !== 'offline').length,
      bannerAt: eq.bannerAt.get(group.id)?.updated_at ?? 0, iconAt: eq.iconAt.get(group.id)?.updated_at ?? 0,
      button: inviteButtonOf(rq.settings.get(group.id)) };
  };
  const cardVersion = facts => createHash('sha1').update(JSON.stringify(facts)).digest('base64url').slice(0, 12);
  // Drawn once per server and look: a moving card takes a few seconds, so the link's page starts it (drawCard) and
  // the picture, asked for right after, waits for the same drawing.
  // Drawing one (a moving banner especially) is seconds of processor work, and anyone with the link can ask for it,
  // so: one is drawn at a time, and a server's card is drawn at most CARD_REDRAWS times in CARD_REDRAW_MS. After
  // that it keeps showing the last one for a while, even when its look or numbers have changed since (changing a
  // colour over and over would otherwise redraw it every time).
  const CARD_REDRAW_MS = 10 * 60e3;
  const CARD_REDRAWS = 6;
  let drawing = Promise.resolve();
  // Moving ones are up to a few MB each: past [cardBytes] in all, the ones drawn longest ago go. Not one drawn in the last
  // CARD_REDRAW_MS, or its server could have it drawn again and again after all.
  const dropOldCards = () => {
    let bytes = 0;
    for (const [id, kept] of [...cards].reverse()) {
      bytes += kept.bytes ?? 0;
      if (bytes > cardBytes && now() - kept.draws.at(-1) >= CARD_REDRAW_MS) cards.delete(id);
    }
  };
  const drawCard = group => {
    const facts = inviteCardFacts(group);
    const version = cardVersion(facts);
    let entry = cards.get(group.id);
    const recent = (entry?.draws ?? []).filter(at => now() - at < CARD_REDRAW_MS);
    if (!entry || (entry.version !== version && recent.length < CARD_REDRAWS)) {
      const previous = entry;
      const draw = () => inviteCard({ ...facts, banner: facts.bannerAt ? eq.banner.get(group.id)?.image : null,
        icon: facts.iconAt ? eq.icon.get(group.id)?.image : null });
      const card = drawing.then(draw, draw);
      drawing = card.catch(() => {});
      entry = { version, draws: [...recent, now()], card };
      card.then(made => { entry.bytes = made?.bytes.length ?? 0; dropOldCards(); }, () => {});
      // One that fails leaves the card from before (or none, to try again).
      card.catch(() => { if (cards.get(group.id) === entry) { if (previous) cards.set(group.id, previous); else cards.delete(group.id); } });
      cards.delete(group.id);
      cards.set(group.id, entry);
      if (cards.size > 100) cards.delete(cards.keys().next().value);
    }
    return { card: entry.card, version: entry.version };
  };
  const cardLimit = limiter(60 * loose, 60e3);
  // /card.png: the first links shared (it may be a GIF all the same; apps go by the content type).
  app.get(['/invite/:code/card', '/invite/:code/card.png'], cardLimit, async (req, res, next) => {
    try {
      const group = q.groupByCode.get(codeOf(req.params.code));
      if (!group) return next(new ApiError(404, 'No such invite.'));
      const card = await drawCard(group).card;
      if (!card) return next(new ApiError(404, 'No card.'));
      res.set({ 'cache-control': 'public, max-age=3600', 'content-type': card.type }).end(card.bytes);
    } catch (e) { next(e); }
  });

  // A picture for one of your server folders (see db.mjs folder_pictures): yours alone, up to 100 folders.
  const fpq = {
    one: db.prepare('SELECT image, type FROM folder_pictures WHERE user_id = ? AND folder_id = ?'),
    at: db.prepare('SELECT updated_at FROM folder_pictures WHERE user_id = ? AND folder_id = ?'),
    count: db.prepare('SELECT COUNT(*) AS n FROM folder_pictures WHERE user_id = ?'),
    put: db.prepare(`INSERT INTO folder_pictures (user_id, folder_id, image, type, updated_at) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(user_id, folder_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    drop: db.prepare('DELETE FROM folder_pictures WHERE user_id = ? AND folder_id = ?'),
  };
  const folderIdIn = req => {
    const id = String(req.params.folderId ?? '');
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) fail(400, 'Bad request.');
    return id;
  };
  app.put('/api/me/folders/:folderId/picture', auth, limiter(60, 3600e3, req => req.user.id), readServerPicture, route(async req => {
    const id = folderIdIn(req);
    const { bytes, type } = pictureIn(req);
    if (!fpq.at.get(req.user.id, id) && fpq.count.get(req.user.id).n >= 100) fail(400, 'You have too many folder pictures.');
    await moderation.checkPicture(bytes, type, req.user, { where: 'a folder picture' });
    const at = now();
    fpq.put.run(req.user.id, id, bytes, type, at);
    return { picture: at.toString(36) };
  }));
  app.delete('/api/me/folders/:folderId/picture', auth, route(req => {
    fpq.drop.run(req.user.id, folderIdIn(req));
    return {};
  }));
  app.get('/api/me/folders/:folderId/picture', auth, (req, res, next) => {
    try {
      const id = folderIdIn(req), picture = fpq.at.get(req.user.id, id);
      if (!picture) return next(new ApiError(404, 'No picture.'));
      sendPicture(req, res, picture.updated_at.toString(36), () => fpq.one.get(req.user.id, id));
    } catch (e) { next(e); }
  });

  app.delete('/api/roles/:roleId', auth, route(async req => {
    const { role, group } = managedRole(req);
    if (role.platform) fail(403, 'This role is kept up to date automatically. A site admin can turn platform roles off.');
    rq.deleteRole.run(role.id);
    audit(group, req, `deleted the role ${role.name}`);
    await dropUnseen(group);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The roles' order, highest first: a member's name shows in the colour of their highest role. Someone who isn't the
  // owner only reorders the roles below their own; those above stay where they are.
  app.put('/api/groups/:groupId/roles/order', auth, route(async req => {
    const group = allowedGroup(req, 'manage_roles');
    const me = powers(group, req.user.id);
    const ids = Array.isArray(req.body.roleIds) ? req.body.roleIds.map(String) : [];
    const movable = rq.roles.all(group.id).filter(r => me.owner || r.position > me.rank);
    const byId = new Map(movable.map(r => [r.id, r]));
    const order = [...new Set(ids)].filter(id => byId.has(id));
    for (const r of movable) if (!order.includes(r.id)) order.push(r.id); // any left out keep their turn at the end
    const slots = me.owner ? movable.map((_, i) => i + 1) : movable.map(r => r.position).sort((a, b) => a - b);
    transaction(() => order.forEach((id, i) => rq.moveRole.run(slots[i], id)));
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // Sets exactly which roles a member has. Someone who isn't the owner only gives or takes roles below their own, without
  // permissions they lack, to people below them (or themselves); other roles the member has stay as they are.
  app.put('/api/groups/:groupId/members/:userId/roles', auth, route(async req => {
    const group = allowedGroup(req, 'manage_roles');
    const target = req.params.userId;
    if (!q.member.get(group.id, target)) fail(404, 'That person isn’t in this server.');
    const me = powers(group, req.user.id);
    if (target !== req.user.id) mustOutrank(group, req, target, 'change the roles of');
    const all = rq.roles.all(group.id).filter(r => !r.platform); // platform roles look after themselves
    const wanted = new Set((Array.isArray(req.body.roleIds) ? req.body.roleIds.map(String) : []));
    const has = new Set(rq.memberRoles.all(group.id).filter(r => r.user_id === target).map(r => r.role_id));
    const changes = all.filter(r => wanted.has(r.id) !== has.has(r.id));
    for (const r of changes) {
      mustBeBelow(group, req, r);
      // Giving or taking alike (as the app allows): only roles without permissions you lack.
      if (!me.owner && permsOf(r).some(p => !me.perms.has(p))) fail(403, 'You can only give or take roles with permissions you have yourself.');
    }
    transaction(() => {
      for (const r of changes) wanted.has(r.id) ? rq.give.run(r.id, group.id, target) : rq.take.run(r.id, target);
    });
    for (const r of changes) audit(group, req, `${wanted.has(r.id) ? 'gave' : 'took'} the role ${r.name} ${wanted.has(r.id) ? 'to' : 'from'} ${nameOf(target)}`);
    if (changes.length) await dropUnseen(group);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // From a role's own settings: gives it to members ({ add: [userIds] }), takes it from them ({ remove: [userIds] }), or
  // gives it to everyone in the server ({ everyone: true }). Same rules as setting someone's roles: the role is below
  // your own without permissions you lack, and only people below you (or yourself). With everyone, those above you are
  // left as they are.
  app.put('/api/roles/:roleId/members', auth, route(async req => {
    const { role, group } = managedRole(req);
    if (role.platform) fail(403, 'This role is kept up to date automatically.');
    const me = powers(group, req.user.id);
    if (!me.owner && permsOf(role).some(p => !me.perms.has(p))) fail(403, 'You can only give or take roles with permissions you have yourself.');
    const members = q.members.all(group.id);
    const inServer = new Set(members.map(m => m.id));
    const has = new Set(rq.memberRoles.all(group.id).filter(r => r.role_id === role.id).map(r => r.user_id));
    const mayChange = id => id === req.user.id || outranks(group, req.user.id, id);
    const ids = value => [...new Set(Array.isArray(value) ? value.map(String) : [])];
    let give, take = [];
    if (req.body?.everyone === true) {
      give = members.map(m => m.id).filter(id => !has.has(id) && mayChange(id));
    } else {
      give = ids(req.body?.add).filter(id => !has.has(id));
      take = ids(req.body?.remove).filter(id => has.has(id));
      for (const id of [...give, ...take]) {
        if (!inServer.has(id)) fail(404, 'That person isn’t in this server.');
        if (id !== req.user.id) mustOutrank(group, req, id, 'change the roles of');
      }
    }
    transaction(() => {
      for (const id of give) rq.give.run(role.id, group.id, id);
      for (const id of take) rq.take.run(role.id, id);
    });
    if (req.body?.everyone === true) {
      if (give.length) audit(group, req, `gave the role ${role.name} to everyone (${give.length === 1 ? '1 person' : `${give.length} people`})`);
    } else {
      for (const id of give) audit(group, req, `gave the role ${role.name} to ${nameOf(id)}`);
      for (const id of take) audit(group, req, `took the role ${role.name} from ${nameOf(id)}`);
    }
    if (give.length || take.length) {
      await dropUnseen(group);
      groupChanged(group.id);
    }
    return { group: await groupDetail(group, req.user.id), given: give.length, taken: take.length };
  }));

  // A nickname: the name someone goes by in this server, shown there instead of their display name (same rules as
  // display names; empty clears it). Anyone can set their own; changing someone else's takes Manage nicknames, and
  // only for people below you (like kicking), so nobody can rename the people above them.
  const nicknameLimit = limiter(60, 3600e3, req => req.user.id);
  app.put('/api/groups/:groupId/members/:userId/nickname', auth, nicknameLimit, route(async req => {
    const target = req.params.userId;
    const self = target === req.user.id;
    const group = self ? memberGroup(req) : allowedGroup(req, 'manage_nicknames');
    const was = q.nicknameOf.get(group.id, target);
    if (!was) fail(404, 'That person isn’t in this server.');
    if (!self) mustOutrank(group, req, target, 'change the nicknames of');
    const nickname = validDisplayName(req.body?.nickname, 'Nicknames');
    if (nickname !== was.nickname) {
      q.setNickname.run(nickname, group.id, target);
      // Only a moderator's change goes in the audit log: setting your own is like changing your display name.
      if (!self) {
        const who = nameOf(target);
        audit(group, req, nickname ? `changed ${who}’s nickname to ${nickname}` : `cleared ${who}’s nickname`);
      }
      groupChanged(group.id);
    }
    return { group: await groupDetail(group, req.user.id) };
  }));

  // Everyone and the apps they've used, newest use per app (site admins only).
  app.get('/api/admin/platforms', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    return { people: pq.people.all().filter(r => r.username !== 'Deleted user')
      .map(r => ({ username: r.username, platform: r.platform, lastAt: r.last_at })) };
  }));

  // Adds the platform roles a server is missing (all of them when turning them on; a new one, like iOS, to a server
  // that already has the others). False when that would go over the role limit.
  function addPlatformRoles(groupId) {
    const have = new Set(pq.roles.all(groupId).map(r => r.platform));
    const missing = PLATFORMS.filter(([platform]) => !have.has(platform));
    if (!missing.length) return true;
    const { n, top } = rq.roleCount.get(groupId);
    if (n + missing.length > MAX_ROLES) return false;
    transaction(() => missing.forEach(([platform, name, color], i) => {
      const id = randomUUID();
      rq.insertRole.run(id, groupId, name, color, top + 1 + i, 0, now(), '', null, 0, 0, 0, 1);
      pq.setPlatform.run(platform, id);
    }));
    syncPlatformRoles(groupId);
    return true;
  }
  // The iOS role was called iPhone at first: rename it where it still has that name.
  db.prepare("UPDATE roles SET name = 'iOS' WHERE platform = 'ios' AND name = 'iPhone'").run();
  // Servers that turned platform roles on before the iOS role existed get it too.
  for (const { group_id } of db.prepare('SELECT DISTINCT group_id FROM roles WHERE platform IS NOT NULL').all()) {
    addPlatformRoles(group_id);
  }

  // Platform roles on or off in a server (site admins only, in a server they're in).
  app.put('/api/groups/:groupId/platform-roles', auth, route(async req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Only site admins can do that.');
    const group = memberGroup(req, req.params.groupId);
    const existing = pq.roles.all(group.id);
    if (req.body.on) {
      if (!addPlatformRoles(group.id)) fail(400, `A server can have up to ${MAX_ROLES} roles.`);
    } else {
      transaction(() => existing.forEach(r => rq.deleteRole.run(r.id)));
    }
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The join and leave messages: which text channel each goes to (null: off) and what it says ({user}, {server}).
  app.patch('/api/groups/:groupId/settings', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const current = settingsJson(group.id);
    const channel = (key, current) => {
      if (!(key in req.body)) return current;
      const id = req.body[key];
      if (id == null || id === '') return null;
      if (!rq.channelOf.get(String(id), group.id)) fail(404, 'That text channel was not found.');
      return String(id);
    };
    const words = (key, current) => (key in req.body ? text(req.body[key], { max: 300, name: 'Message' }) : current);
    rq.saveSettings.run(group.id, channel('welcomeChannelId', current.welcomeChannelId), words('welcomeText', current.welcomeText),
      channel('goodbyeChannelId', current.goodbyeChannelId), words('goodbyeText', current.goodbyeText));
    // Levels: on or off, whether and where a level-up is announced (no channel: where they wrote), and what it says
    // ({user}, {level}, {server}).
    const flag = (key, current) => (key in req.body ? req.body[key] === true : current);
    const levelsOn = flag('levelsOn', current.levelsOn);
    lq.saveSettings.run(group.id, levelsOn ? 1 : 0, channel('levelChannelId', current.levelChannelId),
      'levelText' in req.body ? text(req.body.levelText, { max: 300, name: 'Message' }) : rq.settings.get(group.id)?.level_text ?? '',
      flag('levelAnnounce', current.levelAnnounce) ? 1 : 0);
    if (levelsOn !== current.levelsOn) audit(group, req, `turned levels ${levelsOn ? 'on' : 'off'}`);
    // Reward roles: [{ level, roleId }], all of them (replacing the ones before). Setting them takes managing roles,
    // and only roles you could give yourself.
    if ('levelRoles' in req.body) {
      if (!Array.isArray(req.body.levelRoles)) fail(400, 'Bad request.');
      if (req.body.levelRoles.length > MAX_LEVEL_ROLES) fail(400, `A server can have up to ${MAX_LEVEL_ROLES} level rewards.`);
      const me = powers(group, req.user.id);
      const before = new Map(current.levelRoles.map(r => [r.roleId, r.level]));
      const wanted = new Map();
      for (const entry of req.body.levelRoles) {
        const level = Number(entry?.level);
        if (!Number.isInteger(level) || level < 1 || level > 500) fail(400, 'A reward’s level has to be from 1 to 500.');
        const role = rq.role.get(String(entry?.roleId ?? ''));
        if (!role || role.group_id !== group.id || role.platform) fail(404, 'That role was not found.');
        wanted.set(role.id, { role, level });
      }
      const changed = [...wanted.values()].filter(w => before.get(w.role.id) !== w.level);
      const dropped = [...before.keys()].filter(id => !wanted.has(id));
      if (changed.length || dropped.length) {
        if (!me.perms.has('manage_roles')) fail(403, NOT_ALLOWED.manage_roles);
        for (const { role } of changed) {
          mustBeBelow(group, req, role);
          if (!me.owner && permsOf(role).some(p => !me.perms.has(p))) fail(403, 'You can only give roles with permissions you have yourself.');
        }
        transaction(() => {
          lq.clearRewards.run(group.id);
          for (const { role, level } of wanted.values()) lq.addReward.run(group.id, level, role.id);
          // Those already at that level get it now.
          if (levelsOn) for (const { role, level } of changed) for (const { user_id } of lq.reachedBy.all(group.id, level)) rq.give.run(role.id, group.id, user_id);
        });
        for (const { role, level } of changed) audit(group, req, `made the role ${role.name} the reward for level ${level}`);
      }
    }
    // Whether everyone here can use @everyone, @here and mention every role ({ everyoneMentions }).
    if ('everyoneMentions' in req.body) {
      const on = req.body.everyoneMentions === true;
      if (on !== current.everyoneMentions) {
        rq.saveEveryoneMentions.run(group.id, on ? 1 : 0);
        audit(group, req, on ? 'let everyone use @everyone, @here and mention every role'
          : 'let only roles allowed to use @everyone, @here and mention every role');
      }
    }
    // The word filter: the whole list ({ blockedWords: [...] }), replacing the one before.
    if ('blockedWords' in req.body) {
      const list = tidyBlockedWords(req.body.blockedWords, fail);
      if (list.join('\n') !== current.blockedWords.join('\n')) {
        rq.saveBlockedWords.run(group.id, list.join('\n'));
        // The words themselves stay out of the audit log, which more people may read.
        audit(group, req, list.length ? `changed the word filter (${list.length} blocked)` : 'turned the word filter off');
      }
    }
    // What happens to someone who uses a blocked word ({ filterPunish: { mute, warnings, ... } }, any of them).
    if ('filterPunish' in req.body) {
      const p = tidyPunishment(req.body.filterPunish, current.filterPunish, fail);
      if (JSON.stringify(p) !== JSON.stringify(current.filterPunish)) {
        rq.saveFilterPunish.run(group.id, JSON.stringify(p));
        if (p.mute !== current.filterPunish.mute) {
          audit(group, req, p.mute ? 'turned on muting for the word filter' : 'turned off muting for the word filter');
        } else audit(group, req, 'changed what the word filter does');
      }
    }
    // The invite card's button ({ inviteButton: { color, effect } }): color 0xRRGGBB or null for the app's accent.
    if ('inviteButton' in req.body) {
      const b = req.body.inviteButton ?? {};
      const color = b.color == null ? null : Number(b.color);
      if (color != null && !(Number.isInteger(color) && color >= 0 && color <= 0xFFFFFF)) fail(400, 'Choose a colour.');
      const effect = String(b.effect ?? '');
      if (!INVITE_EFFECTS.includes(effect)) fail(400, 'Choose an effect.');
      if (color !== current.inviteButton.color || effect !== current.inviteButton.effect) {
        rq.saveInviteButton.run(group.id, color, effect);
        audit(group, req, 'changed the invite button');
      }
    }
    // The channel people joining with the invite open in ({ inviteChannelId }: a public text channel, or null).
    if ('inviteChannelId' in req.body) {
      const id = (req.body.inviteChannelId == null ? null : String(req.body.inviteChannelId)) || null;
      const picked = id && rq.channelOf.get(id, group.id);
      if (id && !picked) fail(404, 'That text channel was not found.');
      if (id && !chat.isPublic(id, group.id)) fail(400, 'Pick a channel everyone can see: new people can’t open a private one.');
      if (id !== current.inviteChannelId) {
        rq.saveInviteChannel.run(group.id, id);
        audit(group, req, id ? `made the invite open #${picked.name}` : 'made the invite open the first channel');
      }
    }
    // The profanity filter: on or off ({ profanityFilter }).
    if ('profanityFilter' in req.body) {
      const on = req.body.profanityFilter === true;
      if (on !== current.profanityFilter) {
        rq.saveProfanityFilter.run(group.id, on ? 1 : 0);
        audit(group, req, `turned the profanity filter ${on ? 'on' : 'off'}`);
      }
    }
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The leaderboard: the top 100 by XP, and where you are (also when you're not in it). Anyone in the server.
  app.get('/api/groups/:groupId/levels', auth, route(req => {
    const group = memberGroup(req);
    const on = Boolean(rq.settings.get(group.id)?.levels_on);
    const people = lq.board.all(group.id, 100);
    // Equal XP, equal rank.
    let rank = 0;
    const board = people.map((r, i) => levelEntry(r, (rank = i > 0 && people[i - 1].xp === r.xp ? rank : i + 1)));
    const mine = lq.of.get(group.id, req.user.id);
    const me = board.find(e => e.userId === req.user.id) ?? levelEntry({ user_id: req.user.id, username: req.user.username, xp: mine?.xp ?? 0 },
      (mine?.xp ?? 0) > 0 ? lq.above.get(group.id, mine.xp).n + 1 : null);
    return { levels: { on, people: board, me, xpPerMessage: XP_PER_MESSAGE } };
  }));

  // Starts everyone's levels again from nothing (their reward roles stay). Whoever can change the server's settings.
  app.delete('/api/groups/:groupId/levels', auth, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    lq.reset.run(group.id);
    audit(group, req, 'reset everyone’s levels');
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // ---------- Voice rooms ----------
  app.post('/api/groups/:groupId/rooms', auth, route(async req => {
    const group = allowedGroup(req, 'manage_channels');
    if (q.roomCount.get(group.id).n >= MAX_ROOMS) fail(400, `A server can have up to ${MAX_ROOMS} voice rooms.`);
    const categoryId = chat.categoryOf(group.id, req.body.categoryId);
    const roomId = randomUUID();
    q.insertRoom.run(roomId, group.id, text(req.body.name, { max: 32, name: 'Room name' }), now(), group.id);
    if (categoryId) q.roomCategory.run(categoryId, roomId);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The order of a server's voice rooms: { ids } as they should be listed. Ones left out go after.
  app.put('/api/groups/:groupId/rooms/order', auth, route(async req => {
    const group = allowedGroup(req, 'manage_channels');
    const ids = Array.isArray(req.body?.ids) ? req.body.ids.map(String) : fail(400, 'Give the rooms in order.');
    const all = q.rooms.all(group.id).map(r => r.id);
    const order = [...new Set(ids.filter(id => all.includes(id))), ...all.filter(id => !ids.includes(id))];
    transaction(() => order.forEach((id, position) => q.setRoomPosition.run(position, id, group.id)));
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // ---------- Categories ----------
  // A server's channels and rooms can be grouped in categories (a name), in their own order. Deleting one leaves its
  // channels and rooms, outside any category.
  const MAX_CATEGORIES = 50;
  app.post('/api/groups/:groupId/categories', auth, route(async req => {
    const group = allowedGroup(req, 'manage_channels');
    if (group.kind !== 'server') fail(400, 'Only servers have categories.');
    const { n, top } = q.categoryCount.get(group.id);
    if (n >= MAX_CATEGORIES) fail(400, `A server can have up to ${MAX_CATEGORIES} categories.`);
    const name = text(req.body.name, { max: 40, name: 'Category name' });
    q.insertCategory.run(randomUUID(), group.id, name, top + 1, now());
    audit(group, req, `made the category ${name}`);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  function categoryFor(req) {
    const category = q.category.get(req.params.categoryId);
    if (!category) fail(404, 'That category is gone.');
    return { category, group: allowedGroup(req, 'manage_channels', category.group_id) };
  }
  // { name } renames it, { viewRoles } makes it (and everything in it) private to those roles (null: everyone).
  app.patch('/api/categories/:categoryId', auth, route(async req => {
    const { category, group } = categoryFor(req);
    if (req.body.name != null || !('viewRoles' in req.body)) {
      const name = text(req.body.name, { max: 40, name: 'Category name' });
      q.renameCategory.run(name, category.id);
      if (name !== category.name) audit(group, req, `renamed the category ${category.name} to ${name}`);
    }
    if ('viewRoles' in req.body) {
      const roles = chat.viewRolesIn(group.id, req.body.viewRoles);
      if (roles !== category.view_roles) {
        q.setCategoryAccess.run(roles, category.id);
        audit(group, req, roles == null ? `made the category ${category.name} open to everyone` : `made the category ${category.name} private`);
        await dropUnseen(group);
      }
    }
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/categories/:categoryId', auth, route(async req => {
    const { category, group } = categoryFor(req);
    transaction(() => {
      q.unfileChannels.run(category.id);
      q.unfileRooms.run(category.id);
      q.deleteCategory.run(category.id);
    });
    audit(group, req, `deleted the category ${category.name}`);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // The whole list at once, as dragged in the app: { categories: ids in order, items: [{ type: 'channel' | 'room', id,
  // categoryId }] in the order they're listed (channels and rooms share it) }. Ones left out stay as they were.
  app.put('/api/groups/:groupId/layout', auth, route(async req => {
    const group = allowedGroup(req, 'manage_channels');
    const categories = new Set(q.categories.all(group.id).map(c => c.id));
    const order = Array.isArray(req.body?.categories) ? req.body.categories.map(String).filter(id => categories.has(id)) : [];
    const items = Array.isArray(req.body?.items) ? req.body.items : fail(400, 'Give the channels and rooms in order.');
    transaction(() => {
      [...new Set(order)].forEach((id, position) => q.setCategoryPosition.run(position, id, group.id));
      items.forEach((item, position) => {
        const categoryId = item?.categoryId == null ? null : String(item.categoryId);
        if (categoryId != null && !categories.has(categoryId)) return;
        (item?.type === 'room' ? q.placeRoom : q.placeChannel).run(categoryId, position, String(item?.id), group.id);
      });
    });
    await dropUnseen(group);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // A room you can see (a private one only with one of its roles, or its category's; see chat.seesPlace).
  function roomFor(req) {
    const room = q.room.get(req.params.roomId);
    if (!room) fail(404, 'That room was not found.');
    const group = memberGroup(req, room.group_id);
    if (!seesRoom(room, group, req.user.id)) fail(404, 'That room was not found.');
    return { room, group };
  }
  // After a room, a category or someone's roles change: takes whoever can no longer see or join a room out of its voice.
  async function leaveUnseenRooms(group) {
    if (group.kind !== 'server') return;
    const rooms = q.rooms.all(group.id);
    for (const room of rooms) liveKit.forget(voiceRoom(room.id));
    const inRooms = await liveKit.occupants(rooms.map(room => voiceRoom(room.id)));
    await Promise.all(rooms.flatMap(room => (inRooms.get(voiceRoom(room.id)) ?? [])
      .filter(id => !inRoomAllowed(room, group, id)).map(id => liveKit.removeParticipant(voiceRoom(room.id), id))));
  }
  const dropUnseen = group => leaveUnseenRooms(group).catch(error => console.error('Leaving private rooms:', error?.message ?? error));

  app.patch('/api/rooms/:roomId', auth, route(async req => {
    const { room, group } = roomFor(req);
    allowedGroup(req, 'manage_channels', group.id);
    if (comRoom(room)) fail(403, 'COM manages team voice rooms.');
    // { name } renames it, { categoryId } moves it into a category (null: into none), { userLimit } sets how many
    // people can be in it at once (0 or null: no limit), { viewRoles } makes it private to those roles (null:
    // everyone), { joinRoles } lets only those roles join it (null: everyone who sees it). Any can be left out.
    const limit = 'userLimit' in req.body ? roomLimit(req.body.userLimit) : null;
    if (req.body.name != null) q.renameRoom.run(text(req.body.name, { max: 32, name: 'Room name' }), room.id);
    if ('categoryId' in req.body) q.roomCategory.run(chat.categoryOf(group.id, req.body.categoryId), room.id);
    if (limit != null && limit !== (room.user_limit ?? 0)) {
      q.setRoomLimit.run(limit, room.id);
      audit(group, req, limit ? `set the people limit of ${room.name} to ${limit}` : `removed the people limit of ${room.name}`);
    }
    if ('viewRoles' in req.body) {
      if (group.kind !== 'server') fail(400, 'Only a server’s rooms can be private.');
      const roles = chat.viewRolesIn(group.id, req.body.viewRoles);
      if (roles !== room.view_roles) {
        q.setRoomAccess.run(roles, room.id);
        audit(group, req, roles == null ? `made the voice room ${room.name} open to everyone` : `made the voice room ${room.name} private`);
      }
    }
    if ('joinRoles' in req.body) {
      if (group.kind !== 'server') fail(400, 'Only a server’s rooms can be limited to some roles.');
      const roles = chat.viewRolesIn(group.id, req.body.joinRoles);
      if (roles !== room.join_roles) {
        q.setRoomJoin.run(roles, room.id);
        audit(group, req, roles == null ? `let everyone who sees ${room.name} join it` : `let only some roles join ${room.name}`);
      }
    }
    if ('categoryId' in req.body || 'viewRoles' in req.body || 'joinRoles' in req.body) await dropUnseen(group);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  app.delete('/api/rooms/:roomId', auth, route(async req => {
    const { room, group } = roomFor(req);
    allowedGroup(req, 'manage_channels', group.id);
    if (comRoom(room)) fail(403, 'COM manages team voice rooms.');
    if (q.rooms.all(group.id).filter(r => !comRoom(r)).length <= 1) fail(400, 'A server needs at least one voice room.');
    q.deleteRoom.run(room.id);
    roomSounds.clear(room.id);
    await liveKit.removeAll(voiceRoom(room.id));
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The pass for joining a room's voice: valid for a few hours, only for this room and this person.
  // The app sends an id for the device it runs on, so a call left behind by a closed app can be cleared later.
  const deviceId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(value) ? value : undefined;
  app.post('/api/rooms/:roomId/token', auth, route(async req => {
    const { room, group } = roomFor(req);
    // Going to another room: a moderator's move into one you can't join yourself no longer holds.
    if (movedIn.get(req.user.id)?.roomId !== room.id) movedIn.delete(req.user.id);
    const moved = !chat.joinsRoom(room, group, req.user.id);
    if (moved && !movedJustNow(req.user.id, room)) fail(403, `You can’t join ${room.name}: only some roles can.`);
    if (!liveKit.ready) fail(503, 'Voice is not set up on this server yet.');
    // A room with a people limit that's full: no pass (someone already in it, coming back, isn't counted twice).
    if (room.user_limit > 0 && !passesLimit(group, room, req.user.id)) {
      const vr = voiceRoom(room.id);
      liveKit.forget(vr);
      const others = ((await liveKit.occupants([vr])).get(vr) ?? []).filter(id => id !== req.user.id && !watchesRoom(room, id));
      if (others.length >= room.user_limit) fail(409, roomFullMessage(room));
    }
    // The match can end while checking the room limit.
    if (comRoom(room) && !com?.canJoin(room, req.user.id)) fail(404, 'That match has ended.');
    // Muted: in, but listening only.
    const muted = mutedUntil(group.id, req.user.id) != null;
    const token = liveKit.joinToken(voiceRoom(room.id), req.user.id, req.user.username, deviceId(req.body?.device), { canPublish: !muted, moved });
    growth.joinedVoice(req.user.id);
    return { url: liveKit.url, token, room: room.name, joinState: true, ...(muted && { muted: true }) };
  }));

  // The app on this device is not in voice (it just opened, or is closing): take you out of any room you are still
  // shown in from this device. Your other devices stay in their calls.
  app.post('/api/voice/leave', auth, route(async req => {
    const device = deviceId(req.body?.device);
    if (!device) fail(400, 'Missing device.');
    // Only calls from before this: an app switching rooms may already be in the next one (see removeDevice).
    const asked = Date.now();
    const groups = new Map(), chats = [], names = [], outgoing = new Map();
    for (const { group_id: id, kind, room_id } of q.voicePlaces.iterate(req.user.id)) {
      if (kind !== 'server') {
        chats.push(id);
        names.push(callRoom(id));
        const ring = ringing.get(id);
        if (ring?.from.id === req.user.id) outgoing.set(id, ring);
      } else if (room_id != null) {
        names.push(voiceRoom(room_id));
        if (!groups.has(id)) groups.set(id, []);
        groups.get(id).push({ id: room_id });
      }
    }
    // Only the rooms that are running can have you in them (one question to LiveKit instead of one for each of your
    // rooms and conversations, every time an app opens).
    const running = await Promise.resolve(liveKit.rooms?.()).then(names => names && new Set(names), () => null);
    await Promise.all(names.filter(name => !running || running.has(name))
      .map(name => liveKit.removeDevice(name, req.user.id, device, asked)));
    // Check this person's servers and calls independently, after all device removals finished.
    await Promise.all([
      voiceMoved([...groups].map(([id, rooms]) => [{ id }, rooms]), { fresh: !liveKit.pushing, unknown: false }),
      checkCalls(chats, outgoing),
    ]);
  }));

  // The app closed a room's voice before it was properly in it (you hung up or picked another room while it was
  // still connecting): LiveKit may have had you there for a moment, and nothing else says you've gone. This device
  // is taken out of the room if it's still there, and everyone with the group open sees it at once.
  app.post('/api/rooms/:roomId/left', auth, route(async req => {
    const { room, group } = roomFor(req);
    const device = deviceId(req.body?.device);
    if (!device) fail(400, 'Missing device.');
    // Only a connection from before this: the app may be on its way back into the room (as in /api/voice/leave).
    await liveKit.removeDevice(voiceRoom(room.id), req.user.id, device, Date.now());
    await voiceMoved([[group, [room]]]);
  }));

  // What your app says about you in a room's voice: microphone off, deafened (see voiceState). Everyone with the group
  // open sees it at once. Kept until the server restarts; only shown while you're in the room.
  const voiceStates = new Map();
  function rememberVoiceState(room, req) {
    if (voiceStates.size > 20000) voiceStates.clear();
    voiceStates.set(`${room.id}:${req.user.id}`, { micOff: req.body?.micOff === true, deafened: req.body?.deafened === true });
  }
  app.post('/api/rooms/:roomId/state', auth, limiter(120, 60e3, req => req.user.id), route(async req => {
    const { room, group } = roomFor(req);
    rememberVoiceState(room, req);
    // Told only if it shows: not when it's what was already shown, or you aren't in the room (yet).
    await voiceMoved([[group, [room]]], { fresh: false });
  }));

  // ---------- Who's in voice, told at once ----------
  // What everyone with a group open was last told about each of its voice rooms: who's in it and how (microphone off,
  // deafened, sharing), and the group's mark then. Whatever reports a change (LiveKit's own message, the app's
  // "joined" or "left", its microphone state), everyone is told only when this differs: one join is one update.
  const voiceShown = new Map(); // room id → { sig, version }
  function roomSig(room, ids) {
    if (!ids.length) return '[]';
    const described = liveKit.described?.(voiceRoom(room.id)) ?? new Map();
    return JSON.stringify([...ids].sort().map(id => [id, voiceState(described.get(id), voiceStates.get(`${room.id}:${id}`))]));
  }
  // Looks at who's in these rooms (each entry: a group and some of its rooms) and tells everyone with a group open
  // whose voice changed. [fresh]: LiveKit is asked again, not what was last known used. [unknown]: whether a room
  // nobody has been told about yet counts as changed (it can't, where nobody can have seen it differently).
  async function voiceMoved(list, { fresh = true, unknown = true } = {}) {
    const all = list.flatMap(([, rooms]) => rooms);
    if (fresh) for (const room of all) liveKit.forget(voiceRoom(room.id));
    const inRooms = await liveKit.occupants(all.map(room => voiceRoom(room.id)));
    for (const [group, rooms] of list) showVoice(group, rooms, inRooms, unknown);
  }
  function showVoice(group, rooms, inRooms, unknown = true) {
    if (voiceShown.size > 50000) voiceShown.clear();
    const sigs = rooms.map(room => roomSig(room, inRooms.get(voiceRoom(room.id)) ?? []));
    const moved = rooms.some((room, i) => { const was = voiceShown.get(room.id); return was ? was.sig !== sigs[i] : unknown; });
    // LiveKit didn't answer (or isn't set up): nothing to compare, so they're told, as before, and look themselves.
    const sure = rooms.every(room => liveKit.known?.(voiceRoom(room.id)) ?? true);
    if (moved || !sure) groupChanged(group.id, { voice: true });
    const version = groupLives.value(group.id);
    rooms.forEach((room, i) => voiceShown.set(room.id, { sig: sigs[i], version }));
  }
  // An app looked at [group] and got [inRooms]: true when that isn't what everyone was last told and nobody has been
  // told anything since (a call ended by a crash, a message from LiveKit that didn't arrive), so the others should be.
  function voiceSeen(group, rooms, inRooms) {
    const version = groupLives.value(group.id);
    let moved = false;
    for (const room of rooms) {
      const sig = roomSig(room, inRooms.get(voiceRoom(room.id)) ?? []);
      const was = voiceShown.get(room.id);
      if (was && was.sig !== sig && was.version === version) moved = true;
      voiceShown.set(room.id, { sig, version });
    }
    return moved;
  }
  // The same for DM and group chat calls: who's in each, as the conversations' lists were last told.
  const callShown = new Map(); // chat id → ids
  // LiveKit says the moment someone joins or leaves a room, or starts or stops sharing (its `webhook` setting, which
  // vps/setup.sh writes): everyone who sees the room is told at once, also when no app says so (a crash, a closed
  // browser tab, a lost connection). The test and live sites share one LiveKit, so each also hears of the other's rooms.
  const VOICE_EVENTS = new Set(['participant_joined', 'participant_left', 'participant_connection_aborted', 'track_published',
    'track_unpublished', 'room_finished']);
  // One fresh answer covers the room list, the call's duration and any screens that left.
  // Capture the call and streams first so a delayed answer can't close their replacements.
  async function voicePushed(name, leaving) {
    const room = name.startsWith(voiceRoom('')) && q.room.get(name.slice(voiceRoom('').length));
    const chatId = name.startsWith(callRoom('')) && name.slice(callRoom('').length);
    const group = (room || chatId) && q.group.get(room ? room.group_id : chatId);
    if (!group) return;
    const call = chatId && calls.get(chatId);
    const sharing = leaving ? [...streams].filter(([, s]) => (s.roomId ? voiceRoom(s.roomId) : callRoom(s.chatId)) === name) : [];
    liveKit.forget(name);
    const inRooms = await liveKit.occupants([name]);
    if (room) showVoice(group, [room], inRooms);
    if (liveKit.known?.(name) === false) return;
    const ids = inRooms.get(name);
    if (!ids) return;
    if (chatId) {
      const shown = [...ids].sort().join(' ');
      if (callShown.size > 50000) callShown.clear();
      if (callShown.get(chatId) !== shown) {
        callShown.set(chatId, shown);
        dmsChanged(chatId, null);
      }
      if (!ids.length) endIfCurrent(chatId, call);
    }
    if (sharing.length) streamsLeft(sharing, ids);
  }
  app.post('/api/livekit/webhook', express.raw({ type: () => true, limit: '256kb' }), route(req => {
    const event = liveKit.webhook?.(req.get('authorization'), req.body);
    if (!event) fail(401, 'Not from the voice server.');
    const name = event.room?.name;
    // Answered at once (LiveKit sends a room's next message only after this one), and looked into after.
    if (typeof name === 'string' && VOICE_EVENTS.has(event.event)) {
      if (event.event === 'participant_joined' || event.event === 'participant_left' || event.event === 'room_finished') {
        alone.reset(name);
      }
      const leaving = event.event === 'participant_left' || event.event === 'participant_connection_aborted' || event.event === 'room_finished';
      voicePushed(name, leaving).catch(error => console.error('Voice change from LiveKit:', error?.message ?? error));
      if (event.event === 'participant_joined') {
        cameIn(name, event.participant).catch(toldFailed);
      }
    }
  }));
  // A pass for a call goes on working by itself for minutes. Someone whose connection was away while they were muted or
  // taken out (or their account suspended) comes back in with the one from before that: they were heard again. So whoever
  // comes in is held to how things are now. The same for a mute that ended meanwhile: then they may talk again.
  // Someone a moderator moved into a room they can't join has that in their pass: movedIn is forgotten too soon to go by
  // (another room's pass fetched ahead, the server started anew), and they'd be out for good.
  async function cameIn(name, participant, tries = 3) {
    const userId = participant?.identity;
    const room = name.startsWith(voiceRoom('')) && q.room.get(name.slice(voiceRoom('').length));
    const chatId = name.startsWith(callRoom('')) && name.slice(callRoom('').length);
    const group = (room || chatId) && q.group.get(room ? room.group_id : chatId);
    if (!group || typeof userId !== 'string') return;
    const user = q.userById.get(userId);
    const moved = () => { try { return JSON.parse(participant.metadata || '{}').moved === true; } catch { return false; } };
    let taken = true;
    if (!user || user.delete_at != null || moderation.suspension(user) || !q.member.get(group.id, userId) ||
        (room && !inRoomAllowed(room, group, userId) && !moved())) {
      taken = await liveKit.removeParticipant(name, userId);
    } else if (room && participant.permission) { // a DM or group chat has no mutes
      // LiveKit leaves out of its message what is off. After a try it didn't take, what it goes by isn't sure any more.
      taken = await tellTalks(name, group.id, userId, tries === 3 ? participant.permission.canPublish === true : null);
    }
    if (taken === false) toldAgain(tries, () => cameIn(name, participant, tries - 1));
  }
  // A screen sharer who left the call (e.g. their app crashed) isn't live any more.
  function streamsLeft(sharing, ids) {
    const there = new Set(ids);
    for (const [userId, s] of sharing) {
      if (there.has(userId) || streams.get(userId) !== s) continue;
      streams.delete(userId);
      activityChanged(userId);
    }
  }
  // One whose app stopped saying it's still sharing lapses after STREAM_MS: told then too, not only when asked.
  setInterval(() => {
    for (const [userId, s] of streams) {
      if (now() - s.at <= STREAM_MS) continue;
      streams.delete(userId);
      activityChanged(userId);
    }
  }, Math.min(60e3, STREAM_MS)).unref();

  // Alone in a room’s voice for 5 minutes (looked at once a minute, see alone.mjs): taken out by the server, for
  // apps that don't do it themselves. "Stay" in the app's "Still there?" popup starts the time again.
  const alone = aloneWatch({
    liveKit, ownsRoom: ourRoom, limitMs: aloneMs, now,
    onRemoved: name => {
      const room = q.room.get(name.slice(voiceRoom('').length));
      if (room) groupChanged(room.group_id);
    },
  });
  if (liveKit?.rooms) setInterval(() => void alone.check(), aloneCheckMs).unref();

  // Time in calls together, for profile cards (see together.mjs).
  const addCallTime = db.prepare(`INSERT INTO call_time (user_a, user_b, ms) VALUES (?, ?, ?)
    ON CONFLICT (user_a, user_b) DO UPDATE SET ms = ms + excluded.ms`);
  // The same look also counts time in each server's voice rooms, and the most in its voice at once, for its dashboard.
  let voiceNow = new Map(); // group id → who is in its voice in this look
  const together = togetherWatch({ liveKit, ownsRoom: ourRoom, now, add: (a, b, ms) => {
    try { addCallTime.run(a, b, ms); } catch { /* an id that isn't an account (a guest gone): skip */ }
  }, each: (name, ids, ms) => {
    if (!name.startsWith(voiceRoom(''))) return;
    const room = q.room.get(name.slice(voiceRoom('').length));
    if (!room) return;
    dashboard.voiceStep(room.group_id, room.id, ids, ms);
    if (!voiceNow.has(room.group_id)) voiceNow.set(room.group_id, new Set());
    for (const id of ids) voiceNow.get(room.group_id).add(id);
  }, done: () => {
    for (const [groupId, people] of voiceNow) dashboard.voicePeak(groupId, people.size);
    voiceNow = new Map();
  } });
  if (liveKit?.rooms) setInterval(() => void together.check(), togetherCheckMs).unref();
  app.post('/api/rooms/:roomId/stay', auth, route(req => {
    const { room } = roomFor(req);
    alone.stay(voiceRoom(room.id), req.user.id);
  }));

  // The app has just connected to a room's voice: everyone with the group open sees you there at once.
  // In a room with a people limit, someone who got in past it (with a pass fetched ahead, while there was still
  // space, as apps do; or two joining at once) is taken out again: the ones who were there first stay.
  app.post('/api/rooms/:roomId/joined', auth, route(async req => {
    const { room, group } = roomFor(req);
    const vr = voiceRoom(room.id);
    const stateKey = `${room.id}:${req.user.id}`;
    const previousState = voiceStates.get(stateKey);
    // In with a pass from before the room was limited to some roles: out again.
    if (!inRoomAllowed(room, group, req.user.id)) {
      await liveKit.removeParticipant(vr, req.user.id);
      groupChanged(group.id);
      fail(403, `You can’t join ${room.name}: only some roles can.`);
    }
    if (room.user_limit > 0 && !passesLimit(group, room, req.user.id)) {
      liveKit.forget(vr);
      const ids = ((await liveKit.occupants([vr])).get(vr) ?? []).filter(id => !watchesRoom(room, id));
      if (ids.includes(req.user.id) && ids.length > room.user_limit) {
        const described = liveKit.described?.(vr) ?? new Map();
        const joinedAt = id => {
          const p = described.get(id);
          const ms = Number(p?.joined_at_ms ?? p?.joinedAtMs ?? NaN);
          return Number.isFinite(ms) && ms > 0 ? ms : Number(p?.joined_at ?? p?.joinedAt ?? NaN) * 1000;
        };
        const mine = joinedAt(req.user.id);
        // Those not known to have come in after you count as there before you.
        const before = ids.filter(id => id !== req.user.id && !(Number.isFinite(mine) && joinedAt(id) > mine)).length;
        if (before >= room.user_limit) {
          await liveKit.removeParticipant(vr, req.user.id);
          groupChanged(group.id);
          fail(409, roomFullMessage(room));
        }
      }
    }
    // New clients include their initial mute state in the join. Do not
    // overwrite a newer update that arrived during the capacity check.
    if (typeof req.body?.micOff === 'boolean' && typeof req.body?.deafened === 'boolean' &&
        voiceStates.get(stateKey) === previousState) rememberVoiceState(room, req);
    // The group's other rooms are asked about afresh too: you may have just left one of them (or closed it while it
    // was still connecting), and what was known a moment ago would show you in both. Not when LiveKit tells us of
    // changes itself and has already said you're here: then everyone knows, and nothing is asked or told again.
    const told = liveKit.pushing && (await liveKit.occupants([vr])).get(vr)?.includes(req.user.id);
    await voiceMoved([[group, q.rooms.all(group.id)]], { fresh: !told });
  }));

  // ---------- People limits of voice rooms ----------
  const MAX_ROOM_LIMIT = 99;
  function roomLimit(value) {
    const limit = value == null || value === '' ? 0 : Number(value);
    if (!Number.isInteger(limit) || limit < 0 || limit > MAX_ROOM_LIMIT) {
      fail(400, `The people limit is a whole number from 1 to ${MAX_ROOM_LIMIT}, or 0 for no limit.`);
    }
    return limit;
  }
  const roomFullMessage = room => `${room.name} is full (${room.user_limit}/${room.user_limit}). Try again when someone leaves.`;
  // Who may still go into a full room: whoever can move people between rooms (the owner, admins, Move members), and
  // someone a moderator just moved into it.
  // COM's staff listening in on a match: they never take a player's seat.
  const watchesRoom = (room, userId) => comRoom(room) && Boolean(com?.staffIn(room, userId));
  function passesLimit(group, room, userId) {
    if (watchesRoom(room, userId)) return true;
    if (powers(group, userId).perms.has('move')) return true;
    const move = userLives.entry(userId).move;
    return Boolean(move && move.roomId === room.id && now() - move.at < 60e3);
  }
  // Someone a moderator moved into a room they can't see or join themselves (it's only for some roles) may go in, see
  // it and stay in it: user id → { roomId, at }. Going in takes a pass fetched within a minute of the move; once they
  // have left the room (or gone to another), it's over and they can't come back by themselves.
  const movedIn = new Map();
  const movedInto = (userId, room) => movedIn.get(userId)?.roomId === room.id && !comLimited(room.group_id, userId);
  const movedJustNow = (userId, room) => movedInto(userId, room) && now() - movedIn.get(userId).at < 60e3;
  const seesRoom = (room, group, userId, snapshot) => chat.seesPlace(room, group, userId, snapshot) || movedInto(userId, room);
  function visibleRooms(group, userId) {
    const snapshot = {};
    return q.rooms.all(group.id).filter(room => seesRoom(room, group, userId, snapshot));
  }
  const inRoomAllowed = (room, group, userId) => chat.joinsRoom(room, group, userId) || movedInto(userId, room);
  // Once a minute: the moves whose minute to go in is over, for people no longer in that room, are forgotten.
  if (liveKit?.occupants) setInterval(async () => {
    const done = [...movedIn].filter(([, m]) => now() - m.at >= 60e3);
    if (!done.length) return;
    const names = [...new Set(done.map(([, m]) => voiceRoom(m.roomId)))];
    const inRooms = await liveKit.occupants(names).catch(() => null);
    if (!inRooms) return;
    for (const [id, m] of done) {
      if (movedIn.get(id) === m && !inRooms.get(voiceRoom(m.roomId))?.includes(id)) movedIn.delete(id);
    }
  }, 60e3).unref();

  // ---------- What apps in a voice room wait on for soundboard plays (see room-sounds.mjs) ----------
  const roomSounds = createRoomSounds({ now });
  function soundRoom(req, { control = false } = {}) {
    const { room, group } = roomFor(req);
    if (control && mutedUntil(group.id, req.user.id) != null) fail(403, 'You’re muted in this server.');
    return room;
  }
  const roomSoundState = roomId => ({ ...roomSounds.state(roomId), now: now() });
  // With `mark`, waits until someone plays a sound in the room. (Still at .../music for the apps already out there.)
  app.get('/api/rooms/:roomId/music', auth, route(async req => {
    const room = soundRoom(req);
    await roomSounds.wait(room.id, typeof req.query.mark === 'string' ? req.query.mark : null, req);
    return roomSoundState(room.id);
  }));
  // Music in voice rooms was removed: apps from before that are told so when they try to add a song.
  app.post(['/api/rooms/:roomId/music', '/api/rooms/:roomId/music/control'], auth, route(() => {
    fail(410, 'Music in voice rooms has been removed from Destinova.');
  }));
  app.post(['/api/rooms/:roomId/music/loaded', '/api/rooms/:roomId/music/ended'], auth, route(() => {}));

  // ---------- The soundboard (see soundboard.mjs) ----------
  // People who may change the server's settings put up, rename and delete its sounds (like its emojis); anyone in
  // the server who may talk plays them in a voice room, one every few seconds at most.
  const sq = {
    list: db.prepare('SELECT id, name, emoji, key, duration FROM group_sounds WHERE group_id = ? ORDER BY created_at, id'),
    count: db.prepare('SELECT COUNT(*) AS n FROM group_sounds WHERE group_id = ?'),
    one: db.prepare('SELECT id, group_id, name, emoji, key FROM group_sounds WHERE id = ?'), // without the audio
    file: db.prepare('SELECT audio, type FROM group_sounds WHERE id = ? AND key = ?'),
    insert: db.prepare(`INSERT INTO group_sounds (id, group_id, name, emoji, audio, type, key, duration, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    update: db.prepare('UPDATE group_sounds SET name = ?, emoji = ? WHERE id = ?'),
    drop: db.prepare('DELETE FROM group_sounds WHERE id = ?'),
  };
  const soundUrl = sound => `/api/sounds/${sound.id}/${sound.key}`;
  // In the server's details only when it has sounds, so most servers' answers stay as they were.
  function soundboardOf(groupId) {
    const sounds = sq.list.all(groupId);
    return sounds.length ? { sounds: sounds.map(s => ({ id: s.id, name: s.name, emoji: s.emoji, url: soundUrl(s),
      ...(s.duration && { duration: s.duration }) })) } : {};
  }
  const soundNameIn = value => {
    const name = soundName(value);
    if (!name) fail(400, 'Give the sound a name.');
    return name;
  };
  const soundEmojiIn = value => {
    const emoji = String(value ?? '').trim();
    if (!emoji) return '🔊';
    if (!isEmoji(emoji)) fail(400, 'Choose an emoji for the sound.');
    return emoji;
  };
  const soundBody = express.raw({ type: () => true, limit: MAX_SOUND_BYTES });
  const readSound = (req, res, next) => soundBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'Sounds can be up to 1 MB.') : error));
  function managedSound(req) {
    const sound = sq.one.get(req.params.soundId);
    if (!sound) fail(404, 'That sound was not found.');
    return { sound, group: allowedGroup(req, 'manage_server', sound.group_id) };
  }

  // POST the file's bytes, with ?name= and ?emoji=.
  app.post('/api/groups/:groupId/sounds', auth, limiter(60, 3600e3, req => req.user.id), readSound, route(async req => {
    const group = allowedGroup(req, 'manage_server');
    const name = soundNameIn(req.query.name);
    const emoji = soundEmojiIn(req.query.emoji);
    const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
    const type = bytes.length ? soundType(bytes) : undefined;
    if (!type) fail(400, 'Choose an MP3, OGG, WAV or M4A sound.');
    const duration = audioLength(bytes, type);
    // A little leeway, as lengths read from headers can be a few frames out.
    if (duration > MAX_SOUND_MS + 250) fail(400, `Sounds can be up to ${MAX_SOUND_MS / 1000} seconds long.`);
    if (sq.count.get(group.id).n >= MAX_SOUNDS) fail(400, `A server can have up to ${MAX_SOUNDS} sounds.`);
    sq.insert.run(randomUUID(), group.id, name, emoji, bytes, type, randomBytes(16).toString('base64url'),
      duration || null, req.user.id, now());
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // { name, emoji }: either can be left out.
  app.patch('/api/sounds/:soundId', auth, route(async req => {
    const { sound, group } = managedSound(req);
    const name = req.body?.name == null ? sound.name : soundNameIn(req.body.name);
    const emoji = req.body?.emoji == null ? sound.emoji : soundEmojiIn(req.body.emoji);
    sq.update.run(name, emoji, sound.id);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  app.delete('/api/sounds/:soundId', auth, route(async req => {
    const { sound, group } = managedSound(req);
    sq.drop.run(sound.id);
    groupChanged(group.id);
    return { group: await groupDetail(group, req.user.id) };
  }));
  // A sound's file. It never changes (a new file is a new sound), so players can keep it.
  app.get('/api/sounds/:soundId/:key', (req, res, next) => {
    const sound = sq.file.get(req.params.soundId, req.params.key);
    if (!sound) return next(new ApiError(404, 'That sound was not found.'));
    res.set({ 'content-type': sound.type, 'cache-control': 'private, max-age=86400' }).end(asBuffer(sound.audio));
  });
  // Plays one of the server's sounds for everyone in the room: { soundId }. Answers with the room's state (which
  // carries the play), so the app that played it hears it straight away too.
  const lastSound = new Map(); // user id → when they last played a sound
  app.post('/api/rooms/:roomId/soundboard', auth, route(async req => {
    const room = soundRoom(req, { control: true });
    const sound = sq.one.get(String(req.body?.soundId ?? ''));
    if (!sound || sound.group_id !== room.group_id) fail(404, 'That sound was not found.');
    // Only from inside the room: someone who merely sees it (or can't even join it) doesn't get to make noise in it.
    if (liveKit.ready) {
      const vr = voiceRoom(room.id);
      if (!((await liveKit.occupants([vr])).get(vr) ?? []).includes(req.user.id)) fail(403, 'Join the room to play a sound in it.');
    }
    const last = lastSound.get(req.user.id);
    if (last != null && now() - last < SOUND_COOLDOWN_MS) fail(429, 'Wait a moment before playing another sound.');
    lastSound.set(req.user.id, now());
    if (lastSound.size > 10000) lastSound.clear();
    roomSounds.played(room.id, {
      id: randomUUID(), soundId: sound.id, name: sound.name, emoji: sound.emoji, url: soundUrl(sound),
      by: { id: req.user.id, username: req.user.username },
    });
    return roomSoundState(room.id);
  }));

  // ---------- Calls in DMs and group chats ----------
  // Each DM and group chat has its own voice room. Whoever starts a call rings the others: their apps wait on
  // /api/calls and show "… is calling" until they join, decline, the caller hangs up, or RING_MS pass.
  const RING_MS = 45000;
  const CALL_CHECK_MS = 15000;
  const ringing = new Map(); // chat id → { from: { id, username }, at, done: Set(user ids that answered or declined), timer }
  const userLives = liveEntries(now); // user id → { version, dms, pings, settings, waiters }; ones nobody follows are dropped now and then
  const callsBoot = randomBytes(4).toString('hex');
  const callsMark = userId => `${callsBoot}.${userLives.value(userId)}`;
  const iosChatWaits = chatWaits(now, GROUP_WAIT_MS);
  setInterval(() => { groupLives.prune(); userLives.prune(); iosChatWaits.prune(); }, 5 * 60e3).unref();
  function callsChanged(userId) {
    const entry = userLives.entry(userId);
    entry.version = userLives.next();
    for (const wake of entry.waiters) wake();
    entry.waiters.clear();
  }
  // Someone pinged you in a server: wakes your /api/calls wait, whose answer's `pings` then differs, so the app
  // checks your servers' mentions at once (and plays its sound) instead of at its next 15-second check.
  function pinged(userIds) {
    for (const id of userIds) {
      userLives.entry(id).pings = userLives.next();
      callsChanged(id);
    }
  }
  // Your friends or friend requests changed: wakes your /api/calls wait, whose answer's `friends` then differs, so
  // the app reloads the friends list (and its "new requests" badge) at once; it doesn't check it on a timer.
  function friendsChanged(...userIds) {
    for (const id of userIds) {
      userLives.entry(id).friends = userLives.next();
      callsChanged(id);
    }
  }
  // Your settings were saved (PUT /api/me/settings, e.g. the order of your server list): wakes your /api/calls wait,
  // whose answer's `settings` then differs, so your other open apps fetch them at once instead of when next opened.
  function settingsChanged(userId) {
    userLives.entry(userId).settings = userLives.next();
    callsChanged(userId);
  }
  // Your DMs and group chats changed (a new message, or you read one): wakes your /api/calls wait, whose answer's
  // `dms` then differs, so the app reloads the DM list right away instead of at its next 8-second check.
  function dmsChanged(chatId, userId) {
    for (const id of userId ? [userId] : q.members.all(chatId).map(m => m.id)) {
      userLives.entry(id).dms = userLives.next();
      callsChanged(id);
    }
  }
  const ringChanged = chatId => { for (const m of q.members.all(chatId)) callsChanged(m.id); };
  function stopRinging(chatId) {
    const ring = ringing.get(chatId);
    if (!ring) return;
    clearTimeout(ring.timer);
    ringing.delete(chatId);
    ringChanged(chatId);
  }
  function withCall(summary, ids = []) {
    const names = new Map(summary.members.map(m => [m.id, m.username]));
    return { ...summary, inCall: ids.filter(id => names.has(id)).map(id => ({ id, username: names.get(id) })) };
  }
  function callChat(req) {
    const group = memberChat(req);
    if (group.kind === 'dm' && q.members.all(group.id).some(m => m.id !== req.user.id && blockedEither(req.user.id, m.id))) {
      fail(403, 'You can’t call this person.');
    }
    if (group.kind === 'dm' && q.members.all(group.id).some(m => m.id !== req.user.id && friendsOnlyFor(req.user.id, m.id))) {
      fail(403, 'This person only takes calls and messages from friends.');
    }
    // A message request: no calls either way until it's accepted.
    if (group.kind === 'dm' && q.members.all(group.id).some(m => requestFor(group, m.id))) {
      fail(403, requestFor(group, req.user.id) ? 'Accept the message request to call.' : 'They haven’t accepted your message request yet.');
    }
    return group;
  }

  const watch = watchTogether(app, { route, limiter, liveKit, fail });
  const watchLimit = limiter(12, 60e3, mine);
  app.post('/api/rooms/:roomId/watch', auth, watchLimit, route(req =>
    watch(voiceRoom(roomFor(req).room.id), req.user)));
  app.post('/api/dms/:chatId/watch', auth, watchLimit, route(req =>
    watch(callRoom(callChat(req).id), req.user)));

  // The pass for a DM's or group chat's call.
  app.post('/api/dms/:chatId/call/token', auth, route(req => {
    const group = callChat(req);
    if (!liveKit.ready) fail(503, 'Voice is not set up on this server yet.');
    const token = liveKit.joinToken(callRoom(group.id), req.user.id, req.user.username, deviceId(req.body?.device));
    growth.joinedVoice(req.user.id);
    dmTalkedToday(group, req.user.id); // joining a DM's call counts for its streak
    return { url: liveKit.url, token, room: chatTitle(group, req.user.id) };
  }));

  // "Connect your phone to your PC" (lib/phone_link.dart): your own devices find each other here and pass the few
  // messages that set up the connection (the phone's addresses on the Wi-Fi, its port and a one-time key). The
  // picture and sound then go straight from the phone to the PC (same Wi-Fi, or a USB cable), never through us.
  // Each device with the page open calls this every couple of seconds with its id, kind ('pc' or 'phone') and
  // name; it gets back your other devices seen in the last few seconds and the messages sent to it (each once).
  // Kept in memory only: nothing about it is stored.
  const linkDevices = new Map(); // user id -> Map(device id -> { kind, name, seen, inbox: [] })
  const LINK_SEEN_MS = 8000;
  app.post('/api/phone-link', auth, route(req => {
    const device = deviceId(req.body?.device);
    if (!device) fail(400, 'Missing device.');
    const kind = req.body?.kind === 'pc' ? 'pc' : req.body?.kind === 'phone' ? 'phone' : null;
    if (!kind) fail(400, 'Unknown device kind.');
    const name = (typeof req.body?.name === 'string' ? req.body.name.trim().slice(0, 60) : '') || (kind === 'pc' ? 'PC' : 'Phone');
    const at = now();
    let mine = linkDevices.get(req.user.id);
    if (!mine) linkDevices.set(req.user.id, mine = new Map());
    for (const [id, d] of mine) if (at - d.seen > 60_000) mine.delete(id);
    if (!mine.has(device) && mine.size >= 8) fail(429, 'Too many devices are linked at once.');
    const me = mine.get(device) ?? { inbox: [] };
    Object.assign(me, { kind, name, seen: at });
    mine.set(device, me);
    // Messages to your other devices (to one that isn't here, nothing happens). Small JSON objects, a few at a time.
    const send = Array.isArray(req.body?.send) ? req.body.send.slice(0, 4) : [];
    for (const m of send) {
      const to = mine.get(deviceId(m?.to));
      if (!to || to === me || !m.message || typeof m.message !== 'object') continue;
      if (JSON.stringify(m.message).length > 4000) fail(400, 'Message too long.');
      to.inbox.push({ from: device, message: m.message, at });
      if (to.inbox.length > 8) to.inbox.shift();
    }
    const inbox = me.inbox.filter(m => at - m.at < 60_000).map(({ from, message }) => ({ from, message }));
    me.inbox = [];
    const devices = [...mine].filter(([id, d]) => id !== device && at - d.seen < LINK_SEEN_MS)
      .map(([id, d]) => ({ device: id, kind: d.kind, name: d.name }));
    return { devices, inbox };
  }));
  // Leaving the page: the other devices stop listing this one at once.
  app.post('/api/phone-link/left', auth, route(req => {
    linkDevices.get(req.user.id)?.delete(deviceId(req.body?.device));
  }));
  setInterval(() => {
    const at = now();
    for (const [user, mine] of linkDevices) {
      for (const [id, d] of mine) if (at - d.seen > 60_000) mine.delete(id);
      if (!mine.size) linkDevices.delete(user);
    }
  }, 60_000).unref();

  // You're now in the call: if nobody else was ringing, the others' phones ring; if they were ringing you, it stops.
  app.post('/api/dms/:chatId/call/joined', auth, route(async req => {
    const group = callChat(req);
    liveKit.forget(callRoom(group.id));
    // Answering a call that's ringing (whether there was one).
    const answered = () => {
      const ring = ringing.get(group.id);
      if (!ring) return false;
      calls.get(group.id)?.people.add(req.user.id);
      ring.done.add(req.user.id);
      const everyone = q.members.all(group.id).every(m => m.id === ring.from.id || ring.done.has(m.id));
      if (everyone) stopRinging(group.id);
      else ringChanged(group.id);
      return true;
    };
    if (answered()) return;
    const others = (await liveKit.occupants([callRoom(group.id)])).get(callRoom(group.id)).filter(id => id !== req.user.id);
    if (answered()) return; // you called each other at the same moment: theirs started while LiveKit was asked
    const going = others.length && calls.get(group.id);
    if (going) { going.people.add(req.user.id); ringChanged(group.id); return; } // joined a call that was already going
    callStarted(group, req.user);
    // Already in it with you, before either app had said so: nobody has to call them.
    for (const id of others) calls.get(group.id)?.people.add(id);
    const toRing = q.members.all(group.id).filter(m => m.id !== req.user.id && !others.includes(m.id));
    if (others.length && !toRing.length) { ringChanged(group.id); return; }
    if (fcm) push.tell(toRing.filter(m =>
      !blockedEither(m.id, req.user.id) && !requestFor(group, m.id) && !restrictedDm(group, m.id))
      .map(m => ({ userId: m.id, kind: group.kind === 'dm' ? 'dm' : 'groupChat',
        groupId: group.id, target: 'dm:' + group.id, call: true })));
    ringing.set(group.id, {
      from: { id: req.user.id, username: req.user.username }, at: now(), done: new Set(others),
      timer: setTimeout(() => stopRinging(group.id), RING_MS),
    });
    ringChanged(group.id);
  }));

  // The app closed the call before it was properly in it (as /api/rooms/:roomId/left): this device is taken out of
  // it if it's still there, and the others' lists stop showing you in the call.
  app.post('/api/dms/:chatId/call/left', auth, route(async req => {
    const group = memberChat(req);
    const device = deviceId(req.body?.device);
    if (!device) fail(400, 'Missing device.');
    const room = callRoom(group.id);
    const ring = ringing.get(group.id);
    await liveKit.removeDevice(room, req.user.id, device, Date.now());
    liveKit.forget(room);
    dmsChanged(group.id, null);
    await checkCalls([group.id], ring?.from.id === req.user.id ? new Map([[group.id, ring]]) : undefined);
  }));

  // Each call that's going: a line in its chat says who started it and, once everyone has left, how long it lasted.
  // Text "started a call" reads right in apps that show it as an ordinary message from the caller, too.
  const calls = new Map(); // chat id → { messageId, startedAt, people: Set(user ids that joined) }
  let callCheck = null;
  function callStarted(group, user) {
    if (calls.has(group.id)) callEnded(group.id); // the last one emptied before we noticed
    const messageId = chat.postNotice(chat.firstChannel(group.id), user.id, 'call', 'started a call');
    if (!messageId) return;
    calls.set(group.id, { messageId, startedAt: Date.now(), people: new Set([user.id]) });
    dmsChanged(group.id, null);
    callCheck ??= setInterval(checkCalls, CALL_CHECK_MS);
    callCheck.unref?.();
  }
  function callEnded(chatId) {
    const call = calls.get(chatId);
    calls.delete(chatId);
    if (!call) return;
    const minutes = Math.round((Date.now() - call.startedAt) / 60e3);
    chat.updateNotice(call.messageId, call.people.size < 2 ? 'started a call that nobody answered' : minutes < 1 ? 'started a call that lasted under a minute'
      : `started a call that lasted ${minutes < 60 ? `${minutes} minute${minutes === 1 ? '' : 's'}`
        : `${Math.floor(minutes / 60)} h ${minutes % 60} min`}`);
    dmsChanged(chatId, null);
    if (!calls.size) { clearInterval(callCheck); callCheck = null; }
  }
  // Calls still going when the server last stopped (a deploy restarts it) are picked up again, so they end properly.
  // The words are written as in the messages_open_calls index (db.mjs), so this doesn't read every message there is.
  for (const row of db.prepare(`SELECT m.id, m.created_at, c.group_id FROM messages m JOIN channels c ON c.id = m.channel_id
      WHERE m.kind = 'call' AND m.text = 'started a call' ORDER BY m.created_at`).all()) {
    if (calls.has(row.group_id)) callEnded(row.group_id);
    calls.set(row.group_id, { messageId: row.id, startedAt: row.created_at, people: new Set(['?', '??']) }); // who answered is unknown
  }
  if (calls.size) { callCheck = setInterval(checkCalls, CALL_CHECK_MS); callCheck.unref?.(); }

  // A slow answer about an earlier call must not close its replacement.
  function endIfCurrent(id, call) {
    if (call && calls.get(id) === call && !ringing.has(id)) callEnded(id);
  }

  // Only the periodic sweep needs all calls. A device leaving checks just its own
  // chats, including any calls it started that may still be ringing on another device.
  async function checkCalls(chatIds = calls.keys(), outgoing = new Map()) {
    // As with voicePushed, only clear reports from before the lookup. A hangup or the
    // periodic check can be our only notice that a sharer left while others stayed.
    const sharing = Map.groupBy([...streams].filter(([, s]) => s.chatId), ([, s]) => s.chatId);
    const pending = new Map();
    for (const id of chatIds) {
      const call = calls.get(id), ring = ringing.get(id);
      if (!sharing.has(id) && (ring ? outgoing.get(id) !== ring : !call)) continue;
      pending.set(id, { call, ring });
      liveKit.forget(callRoom(id));
    }
    if (!pending.size) return;
    const inCalls = await liveKit.occupants([...pending.keys()].map(callRoom));
    for (const [id, { call, ring }] of pending) {
      const name = callRoom(id), ids = inCalls.get(name);
      if (!ids || liveKit.known?.(name) === false) continue;
      if (sharing.has(id)) streamsLeft(sharing.get(id), ids);
      if (ring && outgoing.get(id) === ring && ringing.get(id) === ring && !ids.includes(ring.from.id)) stopRinging(id);
      if (!ids.length) endIfCurrent(id, call);
    }
  }

  app.post('/api/dms/:chatId/call/decline', auth, route(req => {
    const group = memberChat(req);
    const ring = ringing.get(group.id);
    if (!ring) return;
    ring.done.add(req.user.id);
    callsChanged(req.user.id);
    if (q.members.all(group.id).every(m => m.id === ring.from.id || ring.done.has(m.id))) stopRinging(group.id);
  }));

  // Calls ringing for you right now. With `mark`, waits until that changes (or 25 seconds pass).
  app.get('/api/calls', auth, route(async (req, res) => {
    const me = req.user.id;
    const mark = String(req.query.mark ?? '');
    if (mark && mark === callsMark(me)) {
      await new Promise(resolve => {
        const entry = userLives.entry(me);
        const done = () => { clearTimeout(timer); entry.waiters.delete(done); req.off('close', done); resolve(); };
        const timer = setTimeout(done, GROUP_WAIT_MS);
        entry.waiters.add(done);
        req.once('close', done);
      });
      if (res.destroyed) return;
    }
    const nextMark = callsMark(me);
    const calls = [];
    for (const [chatId, ring] of ringing) {
      if (ring.from.id === me || ring.done.has(me) || !q.member.get(chatId, me)) continue;
      const group = q.group.get(chatId);
      if (!group || blockedEither(me, ring.from.id) || restrictedDm(group, me)) continue;
      calls.push({ chatId, title: chatTitle(group, me), isGroup: group.kind === 'group', from: ring.from, at: ring.at });
    }
    // A moderator moved you to another voice room in the last minute: the app leaves `from` and joins `roomId`.
    const move = userLives.entry(me).move;
    return { calls, mark: nextMark, dms: `${callsBoot}.${userLives.value(me, 'dms')}`,
      pings: `${callsBoot}.${userLives.value(me, 'pings')}`, friends: `${callsBoot}.${userLives.value(me, 'friends')}`,
      settings: `${callsBoot}.${userLives.value(me, 'settings')}`,
      ...(move && now() - move.at < 60e3 && { move }) };
  }));

  // Everything an open app follows, in one waiting request: calls ringing for you, the open server and the open
  // channel. The host only lets a few requests through to this server at once, and apps that kept one waiting for
  // each filled them all up, so everything else queued for up to 25 seconds. (The single ones above stay for older
  // apps.) `w` is JSON: {"calls": mark, "group:<id>": mark, "channel:<id>": mark}. Answers {marks} as soon as one
  // of them is no longer the mark given, or after at most 25 seconds. iOS chat waits that keep getting cut off
  // finish sooner (see chatWaits). A mark is null when that thing can't be followed.
  app.get('/api/live', auth, route(async (req, res) => {
    let want;
    try { want = JSON.parse(String(req.query.w ?? '{}')); } catch { fail(400, 'Bad request.'); }
    if (!want || typeof want !== 'object' || Array.isArray(want)) fail(400, 'Bad request.');
    const keys = Object.keys(want).slice(0, 10);
    const look = () => {
      const marks = {};
      const entries = [];
      for (const key of keys) {
        marks[key] = null;
        try {
          if (key === 'calls') {
            marks[key] = callsMark(req.user.id);
            entries.push(userLives.entry(req.user.id));
          } else if (key.startsWith('group:')) {
            const group = memberGroup(req, key.slice(6));
            marks[key] = groupMark(group.id);
            entries.push(groupLives.entry(group.id));
          } else if (key.startsWith('channel:')) {
            const { mark, entry } = chat.liveChannel(req, key.slice(8));
            marks[key] = mark;
            entries.push(entry);
          }
        } catch {}
      }
      return { marks, entries };
    };
    const { marks, entries } = look();
    if (!keys.length || keys.some(key => marks[key] === null || marks[key] !== want[key])) return { marks };
    const channel = keys.find(key => key.startsWith('channel:'));
    const wait = channel && platformOf(req) === 'ios' ? iosChatWaits.start(req.tokenHash, channel) : null;
    const started = now();
    await new Promise(resolve => {
      const done = () => {
        clearTimeout(timer);
        for (const entry of entries) entry.waiters.delete(done);
        res.off('close', done);
        resolve();
      };
      const timer = setTimeout(done, wait?.ms ?? GROUP_WAIT_MS);
      for (const entry of entries) entry.waiters.add(done);
      res.once('close', done);
    });
    wait?.finish(res.destroyed);
    if (res.destroyed) return;
    // Waiting when an update started: `updating` lets the app say so while it reconnects (older apps ignore it).
    if (updateNoticeAt < started) return { marks: look().marks };
    res.set('connection', 'close');
    return { marks: look().marks, updating: true };
  }));

  // A server update is starting (the live updater sends SIGUSR2 just before this copy stops, see server.mjs and
  // vps/rolling-live.mjs): every waiting request answers now, so no app hangs on to a copy that's about to go, and
  // for a minute answers close their connection, so the proxy's next request reaches the new copy.
  app.locals.serverUpdating = () => {
    updateNoticeAt = now();
    closeUntil = updateNoticeAt + 60e3;
    activities.sweep({ flush: true });
    handover.handOver();
    groupLives.wakeAll();
    userLives.wakeAll();
    chat.wakeAll();
    roomSounds.wakeAll();
  };

  // ---------- Text channels ----------
  chat.routes(app, { auth, route, sendLimit: limiter(messagesPer10s ?? 20, 10e3, req => req.user.id),
    pictureLimit: limiter(60, 600e3, req => req.user.id), raw: express.raw,
    adminAs: [limiter(120, 60e3, req => req.ip), adminAs] });
  creatorAlerts({ app, auth, route, db, chat, now, transaction, fail, liveChannels, liveTickMs, liveCheckMs,
    ownerFor: id => {
      const user = q.userById.get(id);
      if (!user || user.delete_at != null || moderation.suspension(user) || !features.on(user).includes(CREATOR_ALERTS)) return null;
      return user;
    } });

  // ---------- Link cards under messages (see links.mjs) ----------
  // The key that signs their pictures' addresses is kept, so the cards open apps already have still work after a
  // restart (and while an update has the old and the new server running at once).
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  db.prepare("INSERT OR IGNORE INTO server_keys (name, value) VALUES ('link_pictures', ?)").run(randomBytes(32).toString('base64url'));
  links.setSecret?.(db.prepare("SELECT value FROM server_keys WHERE name = 'link_pictures'").get().value);
  // In pieces of a few KB (see pieces.mjs) a picture counts once, by its first piece; the others have the pieces' own
  // budget. Each counted, a few GIFs used up the minute and the next ones showed as bare links.
  const linkPictures = limiter(600, 60e3, req => req.user.id);
  links.routes(app, { auth, route, fail, limit: limiter(90, 60e3, req => req.user.id),
    imageLimit: (req, res, next) => (/^bytes=[1-9]/.test(req.headers.range ?? '') ? next() : linkPictures(req, res, next)) });
  // ---------- The GIF picker (see gifs.mjs) ----------
  gifs.routes(app, { auth, route, fail, limit: limiter(60, 60e3, req => req.user.id) });
  // ---------- Translating a message (see translate.mjs) ----------
  // Per user, and for everyone together, so Google doesn't start refusing the server's address.
  translator.routes(app, { auth, route, fail, limit: [limiter(30, 60e3, req => req.user.id), limiter(600, 60e3, () => 'all')] });
  // ---------- /search: Critical Ops players (see cops.mjs) ----------
  cops.routes(app, { auth, route, fail, limit: [limiter(10, 60e3, req => req.user.id), limiter(50, 60e3, () => 'all')] });

  // ---------- Favourite GIFs, in folders you name ----------
  // Up to 500 GIFs (their links: GIPHY's files as the picker sends them, or any GIF link sent in a chat), each in one
  // of up to 50 folders or in none. They follow your account to every device. Each change answers with all of them:
  // { folders, gifs } (newest first). A GIPHY preview is GIPHY's own link; any other is this server's picture proxy
  // (made afresh each time, never stored signed), so the apps load nothing from elsewhere.
  const MAX_FAVOURITE_GIFS = 500;
  const MAX_GIF_FOLDERS = 50;
  const favq = {
    folders: db.prepare('SELECT id, name FROM gif_folders WHERE user_id = ? ORDER BY created_at, id'),
    folder: db.prepare('SELECT id, name FROM gif_folders WHERE id = ? AND user_id = ?'),
    folderNamed: db.prepare('SELECT id FROM gif_folders WHERE user_id = ? AND lower(name) = lower(?)'),
    folderCount: db.prepare('SELECT COUNT(*) AS n FROM gif_folders WHERE user_id = ?'),
    addFolder: db.prepare('INSERT INTO gif_folders (id, user_id, name, created_at) VALUES (?, ?, ?, ?)'),
    renameFolder: db.prepare('UPDATE gif_folders SET name = ? WHERE id = ?'),
    dropFolder: db.prepare('DELETE FROM gif_folders WHERE id = ?'),
    gifs: db.prepare('SELECT url, preview, title, folder_id FROM gif_favourites WHERE user_id = ? ORDER BY added_at DESC, url'),
    gif: db.prepare('SELECT url FROM gif_favourites WHERE user_id = ? AND url = ?'),
    gifCount: db.prepare('SELECT COUNT(*) AS n FROM gif_favourites WHERE user_id = ?'),
    addGif: db.prepare('INSERT INTO gif_favourites (user_id, url, preview, title, folder_id, added_at) VALUES (?, ?, ?, ?, ?, ?)'),
    moveGif: db.prepare('UPDATE gif_favourites SET folder_id = ? WHERE user_id = ? AND url = ?'),
    dropGif: db.prepare('DELETE FROM gif_favourites WHERE user_id = ? AND url = ?'),
  };
  // `tile`: a big one of this server's own has a small copy for the picker, { path, width, height } (the GIF's own size; the
  // copy is TILE wide). `preview` stays the GIF itself.
  const favouriteGifs = userId => ({
    folders: favq.folders.all(userId),
    gifs: favq.gifs.all(userId).map(g => {
      const preview = giphyLink(g.preview) ?? links.proxied(g.preview), own = ownGif(g.preview);
      const tile = own && copies.gifTile(own.id, own.host);
      return { url: g.url, preview, title: g.title, folder: g.folder_id, ...(tile && { tile: { path: `${preview}&w=${TILE}`, ...tile } }) };
    }),
  });
  // Only GIPHY's own GIF files, so the apps load nothing from anywhere else.
  const giphyLink = value => {
    const url = String(value ?? '').trim();
    return url.length <= 500 && /^https:\/\/(?:media\d*|i)\.giphy\.com\/[A-Za-z0-9_./=-]+\.(?:gif|webp)$/.test(url) ? url : null;
  };
  const gifFolderName = value => {
    const name = String(value ?? '').replace(/\s+/g, ' ').trim();
    if (!name) fail(400, 'Give the folder a name.');
    if (name.length > 32) fail(400, 'Folder names can be up to 32 characters.');
    return name;
  };
  const ownGifFolder = (req, id) => {
    const folder = favq.folder.get(String(id ?? ''), req.user.id);
    if (!folder) fail(404, 'That folder was not found.');
    return folder;
  };
  const gifLimit = limiter(300, 600e3, req => req.user.id);

  app.get('/api/me/gif-favourites', auth, route(req => favouriteGifs(req.user.id)));
  // Adds a GIF ({ url, preview, title }) to your favourites, or moves one you have: { folder } is a folder's id, or
  // null for none (left out: none for a new one, where it was for one you have).
  app.post('/api/me/gif-favourites', auth, gifLimit, route(async req => {
    const giphy = giphyLink(req.body?.url);
    const url = giphy ?? String(req.body?.url ?? '').trim();
    if (!giphy && (!/^https?:\/\/\S+$/i.test(url) || url.length > 500)) fail(400, 'That isn’t a GIF’s link.');
    const folder = req.body?.folder == null ? null : ownGifFolder(req, req.body.folder).id;
    if (favq.gif.get(req.user.id, url)) {
      if (req.body && 'folder' in req.body) favq.moveGif.run(folder, req.user.id, url);
    } else {
      if (favq.gifCount.get(req.user.id).n >= MAX_FAVOURITE_GIFS) {
        fail(400, `You can have up to ${MAX_FAVOURITE_GIFS} favourite GIFs. Remove one first.`);
      }
      let preview = giphy && (giphyLink(req.body?.preview) ?? url);
      if (!preview) {
        // Any other GIF link: its picture as the chat shows it (the link itself, or a GIF page's GIF).
        const card = await links.preview(url).catch(() => null);
        if (!card?.imageOnly || !card.image) fail(400, 'That GIF couldn’t be loaded.');
        preview = card.image;
      }
      // Checked again: another add may have finished while the picture was looked up.
      if (favq.gif.get(req.user.id, url)) return favouriteGifs(req.user.id);
      favq.addGif.run(req.user.id, url, preview, String(req.body?.title ?? '').slice(0, 100), folder, now());
    }
    return favouriteGifs(req.user.id);
  }));
  // A GIF sent as a picture (not a link) to your favourites: the app sends its bytes (it has them, also from an
  // encrypted chat), and the server keeps a copy at a public, unguessable link (/gif/<id>.gif) that's favourited
  // like any GIF link, so it can be sent anywhere. The same GIF again is the same copy. Up to 25 MB: above what a
  // picture in a chat can be (20 MB), so any GIF sent as one can be kept.
  const MAX_GIF_FILE_BYTES = 25 * 1024 * 1024;
  const MAX_GIF_FILES = 500;
  const MAX_GIF_FILES_BYTES = 400 * 1024 * 1024; // all of one person's together
  const gifFileLimit = limiter(40, 600e3, req => req.user.id);
  const gifFileBody = express.raw({ type: () => true, limit: MAX_GIF_FILE_BYTES });
  const readGifFile = (req, res, next) => gifFileBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'GIFs can be up to 25 MB to favourite.') : error));
  const gfq = {
    byHash: db.prepare('SELECT id, host FROM gif_files WHERE user_id = ? AND hash = ?'),
    count: db.prepare('SELECT COUNT(*) AS n, COALESCE(SUM(LENGTH(image)), 0) AS bytes FROM gif_files WHERE user_id = ?'),
    insert: db.prepare('INSERT INTO gif_files (id, user_id, hash, host, image, created_at) VALUES (?, ?, ?, ?, ?, ?)'),
    one: db.prepare('SELECT host, image FROM gif_files WHERE id = ?'),
    hostOf: db.prepare('SELECT host FROM gif_files WHERE id = ?'),
  };
  const gifFileLink = /^\/gif\/([A-Za-z0-9_-]{22})\.gif$/;
  // Which of these a link would be, going by the link alone: { id, host }.
  function ownGif(raw) {
    let u;
    try { u = new URL(raw); } catch { return null; }
    const id = gifFileLink.exec(u.pathname)?.[1];
    return id && !u.search ? { id, host: u.host } : null;
  }
  links.setOwnImages?.(raw => {
    const own = ownGif(raw), file = own && gfq.one.get(own.id);
    return file && file.host === own.host ? { type: 'image/gif', bytes: Buffer.from(file.image) } : null;
  }, async (raw, w) => {
    const own = w === String(TILE) && ownGif(raw);
    return own && gfq.hostOf.get(own.id)?.host === own.host ? copies.gifTilePicture(own.id) : null;
  });
  app.get('/gif/:file', (req, res, next) => {
    const id = gifFileLink.exec(`/gif/${req.params.file}`)?.[1];
    const file = id && gfq.one.get(id);
    if (!file) return next(new ApiError(404, 'That GIF is gone.'));
    res.set({ 'content-type': 'image/gif', 'cache-control': 'public, max-age=31536000, immutable' }).end(asBuffer(file.image));
  });
  app.post('/api/me/gif-favourites/file', auth, gifLimit, gifFileLimit, readGifFile, route(async req => {
    const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
    if (!bytes.length || imageType(bytes) !== 'image/gif') fail(400, 'Only GIFs can be favourited.');
    const hash = createHash('sha256').update(bytes).digest('base64url');
    let file = gfq.byHash.get(req.user.id, hash);
    if (!file) {
      const kept = gfq.count.get(req.user.id);
      if (kept.n >= MAX_GIF_FILES) fail(400, `You can favourite up to ${MAX_GIF_FILES} GIFs sent as pictures.`);
      if (kept.bytes + bytes.length > MAX_GIF_FILES_BYTES) fail(400, 'Your favourite GIFs sent as pictures take up too much space to keep another.');
      await moderation.checkPicture(bytes, 'image/gif', req.user, { where: 'a favourite GIF' });
      file = gfq.byHash.get(req.user.id, hash);
      if (!file) {
        file = { id: randomBytes(16).toString('base64url'), host: req.get('host') };
        gfq.insert.run(file.id, req.user.id, hash, file.host, bytes, now());
      }
    }
    const url = `${req.protocol}://${file.host}/gif/${file.id}.gif`;
    if (!favq.gif.get(req.user.id, url)) {
      if (favq.gifCount.get(req.user.id).n >= MAX_FAVOURITE_GIFS) {
        fail(400, `You can have up to ${MAX_FAVOURITE_GIFS} favourite GIFs. Remove one first.`);
      }
      favq.addGif.run(req.user.id, url, url, '', null, now());
    }
    return { ...favouriteGifs(req.user.id), added: url };
  }));
  app.post('/api/me/gif-favourites/remove', auth, gifLimit, route(req => {
    favq.dropGif.run(req.user.id, String(req.body?.url ?? '').trim());
    return favouriteGifs(req.user.id);
  }));
  // Folders: { name } to make one; rename; delete (its GIFs stay favourites, in no folder).
  app.post('/api/me/gif-folders', auth, gifLimit, route(req => {
    const name = gifFolderName(req.body?.name);
    if (favq.folderCount.get(req.user.id).n >= MAX_GIF_FOLDERS) fail(400, `You can have up to ${MAX_GIF_FOLDERS} folders.`);
    if (favq.folderNamed.get(req.user.id, name)) fail(400, `You already have a folder called ${name}.`);
    const id = randomUUID();
    favq.addFolder.run(id, req.user.id, name, now());
    return { ...favouriteGifs(req.user.id), created: id };
  }));
  app.patch('/api/me/gif-folders/:folderId', auth, gifLimit, route(req => {
    const folder = ownGifFolder(req, req.params.folderId);
    const name = gifFolderName(req.body?.name);
    const taken = favq.folderNamed.get(req.user.id, name);
    if (taken && taken.id !== folder.id) fail(400, `You already have a folder called ${name}.`);
    favq.renameFolder.run(name, folder.id);
    return favouriteGifs(req.user.id);
  }));
  app.delete('/api/me/gif-folders/:folderId', auth, gifLimit, route(req => {
    favq.dropFolder.run(ownGifFolder(req, req.params.folderId).id);
    return favouriteGifs(req.user.id);
  }));

  // ---------- Safety: blocking and reporting ----------
  app.get('/api/blocks', auth, route(req => ({ blocked: q.blocks.all(req.user.id) })));
  // Each change tells everyone who can see either of them, so not over and over (nor when nothing changed).
  const blockLimit = limiter(60, 600e3, req => req.user.id);
  app.post('/api/blocks/:userId', auth, blockLimit, route(req => {
    if (req.params.userId === req.user.id) fail(400, 'You can’t block yourself.');
    if (!q.userById.get(req.params.userId)) fail(404, 'That person was not found.');
    const changed = transaction(() => {
      const added = q.insertBlock.run(req.user.id, req.params.userId).changes;
      unfriend(req.user.id, req.params.userId);
      return added;
    });
    addPair(blockedSets, req.user.id, req.params.userId);
    if (changed) restrictChanged(req.user.id, req.params.userId);
  }));
  app.delete('/api/blocks/:userId', auth, blockLimit, route(req => {
    const changed = q.deleteBlock.run(req.user.id, req.params.userId).changes;
    blockedSets.get(req.user.id)?.delete(req.params.userId);
    if (changed) restrictChanged(req.user.id, req.params.userId);
  }));
  // Restricting someone (as on Instagram): they can still message you, but their DM goes to Restricted (Privacy &
  // safety) instead of your DMs, without a notification, and they can't see when you're online, what you're doing,
  // when you're typing or that you've read their messages. They aren't told, and stay your friend if they were one.
  app.get('/api/restricts', auth, route(req => ({ restricted: q.restricts.all(req.user.id) })));
  app.post('/api/restricts/:userId', auth, blockLimit, route(req => {
    if (req.params.userId === req.user.id) fail(400, 'You can’t restrict yourself.');
    if (!q.userById.get(req.params.userId)) fail(404, 'That person was not found.');
    const changed = q.insertRestrict.run(req.user.id, req.params.userId, now()).changes;
    addPair(restrictedSets, req.user.id, req.params.userId);
    if (changed) restrictChanged(req.user.id, req.params.userId);
  }));
  app.delete('/api/restricts/:userId', auth, blockLimit, route(req => {
    const changed = q.deleteRestrict.run(req.user.id, req.params.userId).changes;
    restrictedSets.get(req.user.id)?.delete(req.params.userId);
    if (changed) restrictChanged(req.user.id, req.params.userId);
  }));
  // Both lists of DMs change, and the other person's friends list and servers show your status again (or not).
  function restrictChanged(me, other) {
    if (!q.userById.get(other)) return;
    chat.viewChanged(me); // their messages go from your chats (or come back)
    dmsChanged(null, me);
    dmsChanged(null, other);
    friendsChanged(me, other);
    for (const g of q.presenceServers.all(me)) groupChanged(g.id);
    // An open DM between them shows (or stops showing) typing and "Seen" at once.
    const dm = q.directWith.get(me, other);
    if (dm) chat.changed(chat.firstChannel(dm.id));
  }

  // ---------- Tickets, for Claude ----------
  // Every ticket in every tickets channel, with its replies, read with the site ticket key (Authorization: Bearer
  // <key>) instead of an account, so Claude can read what people ask for when the owner says to. Read only: it changes
  // nothing (except the status route below). Without a key (or with one shorter than 24 characters) it isn't there.
  // ?status=open,in_progress keeps those (default: all).
  const ticketsKeyHash = typeof ticketsKey === 'string' && ticketsKey.length >= 24 ? createHash('sha256').update(ticketsKey).digest() : null;
  const tx = {
    all: db.prepare(`SELECT t.*, u.username, c.name AS channel_name, g.name AS group_name,
        (SELECT COUNT(*) FROM ticket_votes v WHERE v.ticket_id = t.id) AS votes
      FROM tickets t JOIN users u ON u.id = t.user_id JOIN channels c ON c.id = t.channel_id JOIN groups g ON g.id = c.group_id
      ORDER BY t.updated_at DESC LIMIT 500`),
    replies: db.prepare(`SELECT r.kind, r.text, r.created_at, r.pictures, u.username FROM ticket_replies r JOIN users u ON u.id = r.user_id
      WHERE r.ticket_id = ? ORDER BY r.created_at, r.rowid LIMIT 200`),
  };
  const ticketsKeyOk = req => {
    if (!ticketsKeyHash) fail(404, 'Not found.');
    const given = /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1] ?? '';
    if (!timingSafeEqual(createHash('sha256').update(given).digest(), ticketsKeyHash)) fail(401, 'Wrong key.');
  };
  // Acting as one account with that key instead of a sign-in (?as=<username>): only for bringing clips into a
  // guess-the-rank channel when the owner says to (chat.mjs guessRoutes).
  const ownerOfChannel = db.prepare('SELECT g.owner_id AS id FROM channels c JOIN groups g ON g.id = c.group_id WHERE c.id = ?');
  function adminAs(req, res, next) {
    try {
      ticketsKeyOk(req);
      // The whole name (name#1234), or only the name while one person has it.
      const name = String(req.query.as ?? '');
      // Nobody named: the owner of the channel's server.
      let found = name ? q.userByUsername.get(name) : ownerOfChannel.get(String(req.params.channelId ?? ''));
      if (!found && /^[A-Za-z0-9_.]{2,24}$/.test(name)) {
        const named = q.usersNamed.all(likeName(name));
        if (named.length === 1) found = named[0];
      }
      const user = found && q.userById.get(found.id);
      if (!user) fail(404, name ? 'There’s no account with that name to post as.' : 'That channel is gone.');
      req.user = user;
      req.imported = true;
      next();
    } catch (error) {
      next(error);
    }
  }
  app.get('/api/admin/guess', limiter(30, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    return { channels: chat.guessChannels() };
  }));
  // A ticket's or reply's pictures and videos, as addresses to fetch them from with the same key (below).
  const ticketPictureLinks = value => {
    try {
      const ids = JSON.parse(value ?? '[]');
      return Array.isArray(ids) ? ids.filter(id => typeof id === 'string').map(id => `/api/admin/tickets/pictures/${id}`) : [];
    } catch {
      return [];
    }
  };
  tx.picture = db.prepare(`SELECT p.image, p.type, p.file, p.video FROM pictures p WHERE p.id = ? AND (
      EXISTS (SELECT 1 FROM tickets t, json_each(t.pictures) j WHERE t.pictures IS NOT NULL AND j.value = p.id)
      OR EXISTS (SELECT 1 FROM ticket_replies r, json_each(r.pictures) j WHERE r.pictures IS NOT NULL AND j.value = p.id))`);
  app.get('/api/admin/tickets/pictures/:pictureId', limiter(120, 60e3, req => req.ip), (req, res, next) => {
    try {
      ticketsKeyOk(req);
      const picture = tx.picture.get(req.params.pictureId);
      if (!picture) fail(404, 'That picture is gone.');
      res.set({ 'content-type': picture.type, 'x-content-type-options': 'nosniff', 'cache-control': 'private, no-store' });
      if (picture.video) return media.send(req, res, next, picture); // a video (kept as a file), streamed in parts
      res.end(asBuffer(picture.image));
    } catch (error) {
      next(error);
    }
  });
  // iPhone push notifications, for checking from afar why they don't arrive (see push.mjs): whether Apple's key is set,
  // the saved iPhones and what Apple answered for the last pushes. POST { username } sends that person a test push.
  app.get('/api/admin/push', limiter(30, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    return push.report();
  }));
  app.post('/api/admin/push/test', limiter(10, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    return push.test(req.body?.username);
  }));
  app.get('/api/admin/tickets', limiter(30, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    const statuses = String(req.query.status ?? '').split(',').map(x => x.trim()).filter(Boolean);
    const iso = ms => new Date(ms).toISOString();
    return {
      tickets: tx.all.all().filter(t => !statuses.length || statuses.includes(t.status)).map(t => ({
        id: t.id, server: t.group_name, channel: t.channel_name, number: t.number, kind: t.kind, status: t.status, title: t.title,
        body: t.body, author: t.username, votes: t.votes, appVersion: t.app_version ?? null, platform: t.platform ?? null,
        ...(t.pictures && { pictures: ticketPictureLinks(t.pictures) }),
        createdAt: iso(t.created_at), updatedAt: iso(t.updated_at),
        replies: tx.replies.all(t.id).map(r => ({ author: r.username, text: r.text, ...(r.kind && { kind: r.kind }),
          ...(r.pictures && { pictures: ticketPictureLinks(r.pictures) }), at: iso(r.created_at) })),
      })),
    };
  }));

  // Closing a ticket (or setting another status) with the same key, when the owner says to: e.g. one that's already
  // done or a duplicate. Body: { status: 'done' | 'closed' | 'in_progress' | 'open', reply?: 'Added in 0.1.12.' }.
  // It's recorded as from the owner of the ticket's server, as if they set it in the app.
  tx.owner = db.prepare('SELECT g.owner_id FROM tickets t JOIN channels c ON c.id = t.channel_id JOIN groups g ON g.id = c.group_id WHERE t.id = ?');
  app.post('/api/admin/tickets/:ticketId/status', limiter(60, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    const owner = tx.owner.get(req.params.ticketId)?.owner_id;
    if (!owner || !chat.setTicketStatus(req.params.ticketId, req.body?.status, owner, req.body?.reply)) fail(404, 'That ticket is gone.');
    return { ticket: { id: req.params.ticketId, status: req.body.status } };
  }));

  // ---------- Performance reports, for Claude ----------
  // While someone records in Settings → Performance, the app sends the report every minute and once more when they
  // stop (PUT, with an id the app made, so each send replaces the one before). Kept compressed and encrypted with
  // AES-256-GCM under the report encryption key, so the database alone doesn't show them; read back as plain text
  // with that key (like the tickets). Without TICKETS_KEY they aren't taken (404) and the app says so.
  const MAX_PERF_REPORTS = 300;
  const MAX_PERF_REPORT_BYTES = 4 * 1024 * 1024;
  const perfKey = ticketsKeyHash && (reportEncryptionKey ?? reportKeyFor(ticketsKey));
  const cipher = perfKey && reportCipher(perfKey, previousReportKey);
  const compress = promisify(gzip), decompress = promisify(gunzip);
  const perfSeal = async text => cipher.seal(await compress(text));
  const perfOpen = async bytes => decompress(await cipher.open(bytes));
  if (previousReportKey && cipher) app.locals.rekeyReports = () => cipher.migrate(db);
  // Serialize revisions of each report so a slower partial upload cannot
  // overwrite its final version. Bound outstanding text during bursts.
  const pendingReports = new Map();
  let pendingBytes = 0, pendingCount = 0;
  const px = {
    get: db.prepare('SELECT user_id FROM performance_reports WHERE id = ?'),
    upsert: db.prepare(`INSERT INTO performance_reports (id, user_id, created_at, updated_at, platform, app_version, done, size, data)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET updated_at = excluded.updated_at,
      platform = excluded.platform, app_version = excluded.app_version, done = excluded.done, size = excluded.size, data = excluded.data`),
    trim: db.prepare('DELETE FROM performance_reports WHERE id NOT IN (SELECT id FROM performance_reports ORDER BY updated_at DESC LIMIT ?)'),
    trimMine: db.prepare(`DELETE FROM performance_reports WHERE user_id = ? AND id NOT IN
      (SELECT id FROM performance_reports WHERE user_id = ? ORDER BY updated_at DESC LIMIT 20)`),
    all: db.prepare(`SELECT p.id, p.created_at, p.updated_at, p.platform, p.app_version, p.done, p.size, u.username
      FROM performance_reports p JOIN users u ON u.id = p.user_id ORDER BY p.updated_at DESC LIMIT 100`),
    one: db.prepare('SELECT data FROM performance_reports WHERE id = ?'),
  };
  const perfBody = express.text({ type: () => true, limit: MAX_PERF_REPORT_BYTES });
  const readPerfBody = (req, res, next) => perfBody(req, res, error =>
    next(error?.type === 'entity.too.large' ? new ApiError(413, 'That report is too big to send.') : error));
  const perfText = (value, max) => typeof value === 'string' && value ? value.slice(0, max) : null;
  app.put('/api/performance-reports/:id', auth, limiter(40, 600e3, req => req.user.id), readPerfBody, route(async req => {
    if (!perfKey) fail(404, 'This server doesn’t take performance reports.');
    if (!/^[a-f0-9]{16,64}$/.test(req.params.id)) fail(400, 'That report id isn’t right.');
    const text = typeof req.body === 'string' ? req.body : '';
    if (!text.trim()) fail(400, 'The report is empty.');
    const id = req.params.id, size = Buffer.byteLength(text);
    if (pendingBytes + size > 8 * MAX_PERF_REPORT_BYTES || pendingCount >= 64) fail(503, 'Reports are busy. Try again shortly.');
    pendingBytes += size;
    pendingCount++;
    const previous = pendingReports.get(id);
    const save = async () => {
      const owner = px.get.get(id)?.user_id;
      if (owner && owner !== req.user.id) fail(404, 'That report was not found.');
      const sealed = await perfSeal(text);
      transaction(() => {
        const current = px.get.get(id)?.user_id;
        if (current && current !== req.user.id) fail(404, 'That report was not found.');
        if (q.session.get(req.tokenHash, sessionCutoff())?.user_id !== req.user.id) fail(401, 'Please sign in again.');
        px.upsert.run(id, req.user.id, now(), now(), perfText(req.query.platform, 20), perfText(req.query.version, 40),
          req.query.done === '1' ? 1 : 0, size, sealed);
        // One person's reports can't push everyone else's out: each keeps their newest few.
        px.trimMine.run(req.user.id, req.user.id);
        if (!current) px.trim.run(MAX_PERF_REPORTS);
      });
    };
    const pending = previous ? previous.then(save, save) : save();
    pendingReports.set(id, pending);
    try { await pending; } finally {
      pendingBytes -= size;
      pendingCount--;
      if (pendingReports.get(id) === pending) pendingReports.delete(id);
    }
  }));
  // When the machine's processor stayed busy in the last two weeks, and what was busy then (see busyTimes in
  // machine.mjs), with the same key as the tickets, so it can be looked into afterwards. This site's own server's
  // numbers (`site`) are only this site's: ask both sites.
  app.get('/api/admin/busy-times', limiter(30, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    return { busyTimes: machine?.busyTimes?.() ?? [] };
  }));

  app.get('/api/admin/performance-reports', limiter(30, 60e3, req => req.ip), route(req => {
    ticketsKeyOk(req);
    const iso = ms => new Date(ms).toISOString();
    return {
      reports: px.all.all().map(r => ({ id: r.id, author: r.username, platform: r.platform, appVersion: r.app_version,
        finished: r.done === 1, bytes: r.size, startedAt: iso(r.created_at), updatedAt: iso(r.updated_at),
        report: `/api/admin/performance-reports/${r.id}` })),
    };
  }));
  app.get('/api/admin/performance-reports/:id', limiter(120, 60e3, req => req.ip), async (req, res, next) => {
    try {
      ticketsKeyOk(req);
      const row = px.one.get(req.params.id);
      if (!row) fail(404, 'That report is gone.');
      let text;
      try {
        text = await perfOpen(row.data);
      } catch {
        fail(410, 'That report could not be decrypted.');
      }
      res.set({ 'content-type': 'text/plain; charset=utf-8', 'x-content-type-options': 'nosniff', 'cache-control': 'private, no-store' });
      res.end(text);
    } catch (error) {
      next(error);
    }
  });

  // Reports, read and acted on by the app's admins (ADMIN_EMAILS).
  moderation.routes(app, { auth, route, limiter, raw: express.raw, removeMessage: message => chat.erase(message) });

  // ---------- Numbers, for the admins ----------
  // ---------- Crash reports ----------
  // At its next start, an app that closed unexpectedly sends why (on Android, the record the phone keeps), so crashes
  // can be found without the phone in hand. Signed in or not (a crash can come before signing in). Admins read them.
  const MAX_CRASH_REPORTS = 500;
  const crashText = (value, max) => typeof value === 'string' && value ? value.slice(0, max) : null;
  app.post('/api/crash-reports', limiter(20, 3600e3), route(req => {
    const token = /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1];
    const userId = token ? q.session.get(hashToken(token), sessionCutoff())?.user_id ?? null : null;
    const body = req.body ?? {};
    // Those sent without a sign-in are kept apart below: a stranger sending made-up crashes can't push the real ones
    // off the list.
    const reports = Array.isArray(body.reports) ? body.reports.slice(0, 5) : [];
    const insert = db.prepare(`INSERT INTO crash_reports (created_at, crashed_at, user_id, platform, app_version, device, os,
      reason, description, trace) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`);
    transaction(() => {
      for (const r of reports) {
        if (!r || typeof r !== 'object') continue;
        // Older Android apps also sent Android clearing the app from memory while it was off screen: not a crash.
        if (/^(LOW_MEMORY|SIGNALED)$/.test(r.reason) && /in the background(?! with voice)/.test(r.description ?? '')) continue;
        // (A time that isn't one would break the admins' list of crashes.)
        insert.run(now(), Number.isInteger(r.at) && r.at > 0 && r.at < now() + 864e5 ? r.at : null, userId, crashText(body.platform, 20) ?? 'unknown',
          crashText(body.appVersion, 40), crashText(body.device, 120), crashText(body.os, 80),
          crashText(r.reason, 40) ?? 'unknown', crashText(r.description, 2000), crashText(r.trace, 20000));
      }
      db.prepare(`DELETE FROM crash_reports WHERE user_id IS ${userId ? 'NOT NULL' : 'NULL'} AND id <= (SELECT id FROM crash_reports
        WHERE user_id IS ${userId ? 'NOT NULL' : 'NULL'} ORDER BY id DESC LIMIT 1 OFFSET ?)`).run(userId ? MAX_CRASH_REPORTS : 40);
    });
  }));
  app.get('/api/admin/crash-reports', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    return {
      reports: db.prepare(`SELECT c.*, u.username FROM crash_reports c LEFT JOIN users u ON u.id = c.user_id
        ORDER BY c.id DESC LIMIT 100`).all().map(c => ({
        id: c.id, at: new Date(c.created_at).toISOString(), crashedAt: c.crashed_at ? new Date(c.crashed_at).toISOString() : null, username: c.username, platform: c.platform,
        appVersion: c.app_version, device: c.device, os: c.os, reason: c.reason, description: c.description, trace: c.trace,
      })),
    };
  }));

  // The app review account's sign-ins (see noteReviewLogin below).
  app.get('/api/admin/review-logins', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    return {
      username: reviewAccounts.map(a => a.username).join(', ') || null,
      logins: db.prepare('SELECT at, platform FROM review_logins ORDER BY id DESC LIMIT 20').all()
        .map(l => ({ at: new Date(l.at).toISOString(), platform: l.platform })),
    };
  }));

  // How many people signed up and use Destinova. "Online" is whose app is open now; "active" is who used it in that
  // time (a sign-in is marked used at most once an hour, so it's close, not exact).
  const statsQ = { count: (sql, ...args) => db.prepare(sql).get(...args).n };
  const daysAgo = days => now() - days * 864e5;
  const startOfDay = () => { const d = new Date(now()); d.setUTCHours(0, 0, 0, 0); return d.getTime(); };
  app.get('/api/admin/stats', auth, route(async req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    const c = statsQ.count;
    const online = [...lastSeen.values()].filter(at => now() - at <= ONLINE_MS).length;
    const active = since => c('SELECT COUNT(DISTINCT user_id) AS n FROM sessions WHERE used_at >= ?', since);
    const today = startOfDay();
    // Sign-ups per day (UTC) for the last 30 days, oldest first, days without any included.
    const perDay = new Map(db.prepare(`SELECT CAST((created_at - ?) / 86400000 AS INTEGER) AS day, COUNT(*) AS n FROM users
      WHERE created_at >= ? GROUP BY day`).all(today - 29 * 864e5, today - 29 * 864e5).map(r => [r.day, r.n]));
    return {
      users: {
        total: c("SELECT COUNT(*) AS n FROM users WHERE id != 'deleted'"),
        today: c('SELECT COUNT(*) AS n FROM users WHERE created_at >= ?', today),
        week: c('SELECT COUNT(*) AS n FROM users WHERE created_at >= ?', daysAgo(7)),
        month: c('SELECT COUNT(*) AS n FROM users WHERE created_at >= ?', daysAgo(30)),
        unverified: c('SELECT COUNT(*) AS n FROM pending_signups'),
        suspended: c('SELECT COUNT(*) AS n FROM users WHERE suspended_until > ?', now()),
      },
      // Count the app that completed each registration once, even if the person later changes devices.
      signupsTodayByPlatform: Object.fromEntries(PLATFORMS.map(([p]) => [p, 0]).concat([['unknown', 0]],
        db.prepare(`SELECT COALESCE(signup_platform, 'unknown') AS platform, COUNT(*) AS n FROM users
          WHERE created_at >= ? GROUP BY signup_platform`).all(today).map(r => [r.platform, r.n]))),
      // How many people have used each app (since this was first counted).
      platforms: Object.fromEntries(PLATFORMS.map(([p]) => [p, 0]).concat(pq.counts.all().map(r => [r.platform, r.n]))),
      // The same per app, with who used it in the last 30 days and where each copy came from (store: 'microsoft',
      // 'google', 'apple' or 'none' for the site's installer/APK; 'unknown' for apps from before they said).
      apps: (() => {
        const apps = Object.fromEntries(PLATFORMS.map(([p]) => [p, { total: 0, month: 0, from: {} }]));
        for (const r of pq.byStore.all(daysAgo(30))) {
          const app = apps[r.platform] ??= { total: 0, month: 0, from: {} };
          // The browser and iPhone have only one source.
          const from = r.platform === 'browser' ? 'none' : r.platform === 'ios' ? 'apple' : r.store ?? 'unknown';
          app.total += r.n;
          app.month += r.recent ?? 0;
          app.from[from] ??= { total: 0, month: 0 };
          app.from[from].total += r.n;
          app.from[from].month += r.recent ?? 0;
        }
        return apps;
      })(),
      online,
      active: { day: active(daysAgo(1)), week: active(daysAgo(7)), month: active(daysAgo(30)) },
      voice: await liveKit.inVoice?.(ourRoom) ?? null,
      // The machine itself (see machine.mjs) and whether the voice server accepts our keys.
      machine: machine?.snapshot() ?? null,
      voiceServer: await liveKit.status?.() ?? null,
      servers: c("SELECT COUNT(*) AS n FROM groups WHERE kind = 'server'"),
      groupChats: c("SELECT COUNT(*) AS n FROM groups WHERE kind = 'group'"),
      dms: c("SELECT COUNT(*) AS n FROM groups WHERE kind = 'dm'"),
      messages: {
        today: c('SELECT COUNT(*) AS n FROM messages WHERE created_at >= ? AND kind IS NULL', today),
        total: c('SELECT COUNT(*) AS n FROM messages WHERE kind IS NULL'),
      },
      signupsPerDay: Array.from({ length: 30 }, (_, day) => ({ day: new Date(today - (29 - day) * 864e5).toISOString().slice(0, 10), count: perDay.get(day) ?? 0 })),
      newest: db.prepare("SELECT username, created_at FROM users WHERE id != 'deleted' ORDER BY created_at DESC LIMIT 10").all()
        .map(u => ({ username: u.username, joinedAt: u.created_at })),
    };
  }));

  // The growth charts: online and voice over time, active people, sign-ups, accounts and messages (see growth.mjs).
  app.get('/api/admin/stats/history', auth, route(req => {
    if (!moderation.isAdmin(req.user)) fail(403, 'Admins only.');
    return growth.historyAsync(String(req.query.range ?? '7d'));
  }));

  // ---------- Your data (GDPR right of access and portability) ----------
  // Everything the server has about you, as one JSON file. The app asks for a one-time link (valid a few minutes) and
  // opens it in the browser, which downloads the file; that works the same on the website, phones and PCs.
  const exportTickets = new Map(); // ticket → { userId, until }
  app.post('/api/me/export', auth, limiter(10, 3600e3, req => req.user.id), route(req => {
    for (const [ticket, t] of exportTickets) if (t.until < now()) exportTickets.delete(ticket);
    const ticket = randomBytes(24).toString('base64url');
    exportTickets.set(ticket, { userId: req.user.id, until: now() + 5 * 60e3 });
    return { url: `/api/export/${ticket}` };
  }));
  app.get('/api/export/:ticket', (req, res, next) => {
    try {
      const t = exportTickets.get(req.params.ticket);
      exportTickets.delete(req.params.ticket);
      if (!t || t.until < now()) fail(404, 'That download link has expired. Ask for a new one in the app.');
      const data = exportOf(t.userId);
      res.set({ 'content-type': 'application/json; charset=utf-8',
        'content-disposition': `attachment; filename="destinova-data-${shownName(data.account.username)}.json"` })
        .send(JSON.stringify(data, null, 2));
    } catch (error) {
      next(error);
    }
  });
  function exportOf(userId) {
    const all = (sql, ...args) => db.prepare(sql).all(...args);
    const user = db.prepare('SELECT id, email, username, display_name, status, created_at, terms_at FROM users WHERE id = ?').get(userId) ?? fail(404, 'Not found.');
    const at = ms => (ms == null ? null : new Date(ms).toISOString());
    const key = db.prepare('SELECT public_key, created_at FROM user_keys WHERE user_id = ?').get(userId);
    return {
      about: 'Everything Destinova’s server stores about you. End-to-end encrypted messages and pictures (enc is set) are '
        + 'only stored scrambled: the server can’t read them, so they are included as they are stored.',
      exportedAt: at(now()),
      account: { id: user.id, email: user.email, username: user.username, displayName: user.display_name, status: user.status, createdAt: at(user.created_at),
        termsAcceptedAt: at(user.terms_at), hasProfilePicture: Boolean(db.prepare('SELECT 1 FROM avatars WHERE user_id = ?').get(userId)),
        encryptionPublicKey: key?.public_key ?? null, ...profileShape(userId), settings: settingsOf(userId) },
      memberships: all(`SELECT g.id, g.kind, g.name, g.owner_id = ? AS owner, m.joined_at FROM members m JOIN groups g ON g.id = m.group_id
        WHERE m.user_id = ? ORDER BY m.joined_at`, userId, userId).map(g => ({ id: g.id, kind: g.kind, name: g.name || null,
        owner: Boolean(g.owner), joinedAt: at(g.joined_at) })),
      friends: all(`SELECT u.username, f.created_at FROM friends f JOIN users u ON u.id = f.friend_id WHERE f.user_id = ?`, userId)
        .map(f => ({ username: f.username, since: at(f.created_at) })),
      friendRequestsSent: all(`SELECT u.username FROM friend_requests r JOIN users u ON u.id = r.to_id WHERE r.from_id = ?`, userId).map(r => r.username),
      blocked: all(`SELECT u.username FROM blocks b JOIN users u ON u.id = b.blocked_id WHERE b.user_id = ?`, userId).map(b => b.username),
      restricted: all(`SELECT u.username FROM restricts r JOIN users u ON u.id = r.restricted_id WHERE r.user_id = ?`, userId).map(r => r.username),
      messages: all(`SELECT m.id, m.channel_id, c.group_id, m.text, m.enc, m.picture_id, m.more_pictures, m.reply_to, m.created_at, m.edited_at, m.deleted
        FROM messages m JOIN channels c ON c.id = m.channel_id WHERE m.user_id = ? AND m.kind IS NULL ORDER BY m.seq`, userId)
        .map(m => ({ id: m.id, conversation: m.group_id, channel: m.channel_id, ...(m.enc ? { encrypted: m.text, enc: m.enc } : { text: m.text }),
          picture: m.picture_id, ...(m.more_pictures && { morePictures: JSON.parse(m.more_pictures) }), replyTo: m.reply_to, sentAt: at(m.created_at), editedAt: at(m.edited_at), deleted: Boolean(m.deleted) })),
      emojis: all('SELECT id, name, created_at FROM user_emojis WHERE user_id = ? ORDER BY created_at', userId)
        .map(e => ({ id: e.id, name: e.name, addedAt: at(e.created_at) })),
      reactions: all('SELECT message_id, emoji, created_at FROM reactions WHERE user_id = ?', userId)
        .map(r => ({ message: r.message_id, emoji: r.emoji, at: at(r.created_at) })),
      daysActive: all('SELECT day, voice FROM stats_active WHERE user_id = ? ORDER BY day', userId)
        .map(d => ({ day: d.day, joinedVoice: Boolean(d.voice) })),
      reportsMade: all('SELECT target_name, reason, created_at, resolved_at FROM reports WHERE reporter_id = ?', userId)
        .map(r => ({ about: r.target_name, reason: r.reason, at: at(r.created_at), resolvedAt: at(r.resolved_at) })),
    };
  }

  app.get('/api/health', async (_req, res) => {
    if (app.locals.backendId) res.set('X-Destinova-Backend', app.locals.backendId);
    if (app.locals.rekeyReports) res.set('X-Destinova-Ticket-Auth', 'site-v2');
    // Tells the updater this copy handles SIGUSR2 (see serverUpdating); to an older one the signal would be fatal.
    res.set('X-Destinova-Update-Notice', '1');
    res.json({ ok: true, voice: await liveKit.status(), email: mail.ready, guests, ...(com && { comReady: com.ready(), comHosting: Boolean(cops.hosting), comReadyCheck: true }),
      pictureCheck: scanner ? scanner.status ?? Boolean(scanner.enabled) : false });
  });
  app.use('/api', (_req, _res, next) => next(new ApiError(404, 'Not found.')));

  // ---------- Privacy policy and terms of use (see legal.mjs) ----------
  legalRoutes(app, legal);
  // Public product information only. The account shop and payments keep their own access checks.
  app.get('/shop', (_req, res) => res.set('Cache-Control', 'no-store')
    .send(shopPage(shop.catalog.view(), shop.catalog.now(), legal.email, features.everyone(SUPPORTER_SUBSCRIPTION))));

  // ---------- Invite and friend links open the apps (Android App Links, iPhone Universal Links; see app-links.mjs) ----------
  // The Android build leaves its signing key's fingerprint next to the APK it publishes (downloads/, see build.yml).
  appLinkRoutes(app, { androidCerts, appleTeamId, iosBuild: () => releases.greenlitBuild('ios'), androidCertFile: webDir ? join(webDir, 'downloads', 'android-cert-sha256.txt') : null });

  // ---------- Signing in with Twitch from the phone (app/lib/twitch_sign_in.dart) ----------
  // Twitch sends the browser back here with the sign-in in the address's #fragment (or ?error=…); this page hands it to
  // the app (iOS's sign-in sheet waits for the destinova-twitch: address). Nothing reaches the server: the fragment
  // stays in the browser.
  app.get('/twitch-auth', (_req, res) => res.set({ 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' }).type('html')
    .send('<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
      + '<title>Destinova</title><body style="font-family:system-ui;background:#111;color:#eee;text-align:center;padding:40px">'
      + '<p>Going back to Destinova…</p><script>'
      + 'var p=(location.hash||"").slice(1)||(location.search||"").slice(1);'
      + 'location.replace("destinova-twitch://auth?"+p);'
      + '</script></body>'));

  // ---------- Signing in with Streamlabs from the phone (app/lib/stream_alerts.dart) ----------
  // Streamlabs sends the browser back here with a one-time code; the server swaps it for the account's socket token
  // with the Streamlabs app's secret (STREAMLABS_CLIENT_SECRET, never in the apps) and hands that to the app the same
  // way as Twitch's (destinova-streamlabs:). Nothing is kept.
  app.get('/streamlabs-auth', limiter(10 * loose, 60e3), async (req, res) => {
    const back = params => res.set({ 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' }).type('html')
      .send('<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
        + '<title>Destinova</title><body style="font-family:system-ui;background:#111;color:#eee;text-align:center;padding:40px">'
        + '<p>Going back to Destinova…</p><script>location.replace('
        + JSON.stringify(`destinova-streamlabs://auth?${new URLSearchParams(params)}`).replace(/</g, '\\u003c')
        + ');</script></body>');
    const state = String(req.query.state ?? '').slice(0, 100);
    if (req.query.error) return back({ error: String(req.query.error).slice(0, 100), state });
    if (!streamlabs?.secret) return back({ error: 'not_set_up', state });
    const code = String(req.query.code ?? '');
    if (!code || code.length > 2000) return back({ error: 'no_code', state });
    try {
      const get = streamlabs.fetch ?? fetch;
      const tokenAnswer = await get('https://streamlabs.com/api/v2.0/token', {
        method: 'POST',
        headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({
          grant_type: 'authorization_code',
          client_id: streamlabs.clientId ?? STREAMLABS_CLIENT_ID,
          client_secret: streamlabs.secret,
          // Always https on the sites (behind Hostinger's proxy the request itself may look like http).
          redirect_uri: `${/^(localhost|127\.)/.test(req.get('host') ?? '') ? req.protocol : 'https'}://${req.get('host')}/streamlabs-auth`,
          code,
        }),
        signal: AbortSignal.timeout(15e3),
      });
      const access = (await tokenAnswer.json().catch(() => ({})))?.access_token;
      if (!tokenAnswer.ok || !access) return back({ error: 'token', state });
      const socketAnswer = await get('https://streamlabs.com/api/v2.0/socket/token', {
        headers: { authorization: `Bearer ${access}`, accept: 'application/json' },
        signal: AbortSignal.timeout(15e3),
      });
      const socket = (await socketAnswer.json().catch(() => ({})))?.socket_token;
      if (!socketAnswer.ok || !socket) return back({ error: 'socket', state });
      return back({ socket_token: socket, state });
    } catch {
      return back({ error: 'unreachable', state });
    }
  });

  // ---------- The browser version ----------
  if (webDir && existsSync(webDir)) {
    // The site's files keep the same names between versions (main.dart.js, flutter_bootstrap.js…), so browsers
    // check for a newer copy every time; an unchanged file is answered with a quick "not modified". Only the
    // rendering engine (canvaskit), which changes with the Flutter version alone, is kept for a day.
    const cacheControl = path => /[\\/]canvaskit[\\/]/.test(path) ? 'public, max-age=86400' : 'no-cache';
    // The build squeezes the big files ahead of time (file.br next to file, see build.yml), much smaller than what
    // gets squeezed on the fly: browsers that can open them get those, which makes the site load faster.
    const root = resolve(webDir);
    app.use((req, res, next) => {
      if (req.method !== 'GET' && req.method !== 'HEAD') return next();
      let path;
      try { path = resolve(root, '.' + decodeURIComponent(req.path)); } catch { return next(); }
      if (!path.startsWith(root + sep) || !/\.(wasm|m?js|json|otf|ttf)$/.test(path) || !existsSync(path + '.br')) return next();
      // Vary on both responses so a shared cache never serves the wrong one.
      res.vary('Accept-Encoding');
      if (req.acceptsEncodings('br', 'identity') !== 'br') return next();
      res.set({ 'content-encoding': 'br', 'cache-control': cacheControl(path) });
      res.type(extname(path));
      res.sendFile(path + '.br', { cacheControl: false }, error => error && next(error));
    });
    // The front page (home.html): what Destinova is, with its downloads. The web app itself opens at /app (and every
    // other address). Without home.html, / is the app as before.
    // The features page (features.html) is at /features.
    app.get('/', (_req, res) => res.set('cache-control', 'no-cache')
      .sendFile(existsSync(join(webDir, 'home.html')) ? 'home.html' : 'index.html', { root: webDir }));
    app.get('/features', (_req, res) => res.set('cache-control', 'no-cache')
      .sendFile(existsSync(join(webDir, 'features.html')) ? 'features.html' : 'index.html', { root: webDir }));
    // Which app build to update to: the server answers once releases are held (see releases.mjs), per person; else
    // the file as it is. The site's own download links send everyone the build greenlit after the copy on disk.
    app.get('/downloads/latest.json', (req, res, next) => {
      const manifest = releases.manifest(signedInOrNull(req));
      if (!manifest) return next();
      res.set('cache-control', 'no-store').vary('Authorization').json(manifest);
    });
    for (const [file, platform] of [['DestinovaSetup.exe', 'windows'], ['Destinova.apk', 'android']]) {
      app.get(`/downloads/${file}`, (_req, res, next) => {
        const url = releases.greenlitDownload(platform);
        if (!url) return next();
        res.set('cache-control', 'no-cache').redirect(302, url);
      });
    }
    installerRoute(app, webDir);
    app.use(express.static(webDir, {
      setHeaders: (res, path) => {
        res.set('cache-control', cacheControl(path));
        if (/\.apk$/.test(path)) res.set('content-type', 'application/vnd.android.package-archive');
      },
    }));
    // Invite and friend links open the site, which asks "Join …?" or "Add … as a friend?". Shared in a chat app, they
    // show a card saying what they are.
    // [image]: a wide picture (a server's banner) shown big on the card instead of the app's icon.
    const page = (title, description, image = null) => {
      const html = readFileSync(`${webDir}/index.html`, 'utf8');
      const safe = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
      // (Functions, so a "$&" or "$'" in a server's name isn't read as part of the replacement.)
      let out = html.replace(/(<meta property="og:title" content=")[^"]*/, (_all, start) => start + safe(title));
      // No [description]: no line under the title at all (apps would show the site's own otherwise).
      out = description == null
        ? out.replace(/\s*<meta (property="og:description"|name="description") content="[^"]*">/g, '')
        : out.replace(/(<meta property="og:description" content=")[^"]*/, (_all, start) => start + safe(description));
      if (image) {
        out = out
          .replace(/(<meta property="og:image" content=")[^"]*/, (_all, start) => start + safe(image))
          .replace(/\s*<meta property="og:image:(width|height)" content="[^"]*">/g, '')
          .replace(/(<meta name="twitter:card" content=")[^"]*/, '$1summary_large_image');
      }
      return out;
    };
    const invitePage = (req, res) => {
      const group = q.groupByCode.get(codeOf(req.params.code));
      // The title "You're invited to …", and as the picture the app's invite card (banner, picture, name, counts, Join
      // button) where the server can draw it, else the banner alone.
      const bannerAt = group && eq.bannerAt.get(group.id)?.updated_at;
      const base = group && `https://${req.get('host')}/invite/${encodeURIComponent(shownInvite(group))}`;
      const image = group && (canDrawCards()
        ? `${base}/card?v=${drawCard(group).version}`
        : bannerAt && `${base}/banner?v=${bannerAt.toString(36)}`);
      res.set('cache-control', 'no-cache').type('html').send(group
        ? page(`You’re invited to ${group.name}`, null, image)
        : page('Destinova', 'This invite link doesn’t work anymore.'));
    };
    app.get('/invite/:code', invitePage);
    // The short link, /CODE. The site's own pages, and codes no server has, go on to the routes below.
    app.get('/:code', (req, res, next) =>
      isShortInvite(req.params.code) && q.groupByCode.get(codeOf(req.params.code)) ? invitePage(req, res) : next());
    app.get('/add/:code', (req, res) => {
      const other = q.userByFriendCode.get(codeOf(req.params.code, 'add'));
      res.set('cache-control', 'no-cache').type('html').send(other
        ? page(`Add ${seenName(other.username)} on Destinova`, `${seenName(other.username)} wants to be friends on Destinova.`)
        : page('Destinova', 'This friend link doesn’t work anymore.'));
    });
    app.get('/download', (_req, res) => res.set('cache-control', 'no-cache').type('html')
      .sendFile(existsSync(join(webDir, 'download.html')) ? 'download.html' : 'index.html', { root: webDir }));
    // A download that isn't there (the apps weren't built for this site yet) says so, instead of opening the site.
    app.get('/downloads/{*path}', (_req, res) => res.status(404).type('text')
      .send('This download isn’t available yet. Try again in a few minutes, or ask whoever runs this site.'));
    app.get('/{*path}', (_req, res) => res.set('cache-control', 'no-cache').sendFile('index.html', { root: webDir }));
  }

  app.use((error, req, res, _next) => {
    if (/^\/api\/admin\//i.test(req.path) && [401, 403].includes(error.status)) securityAlert('admin_denied', req.user?.id);
    if (error.status === 429) securityAlert('rate_limited', req.user?.id);
    if (error instanceof ApiError) return res.status(error.status).json({ ...error.extra, error: error.message });
    if (error.type === 'entity.too.large') return res.status(413).json({ error: 'That file is too big.' });
    if (error.type === 'entity.parse.failed') return res.status(400).json({ error: 'The request was not valid JSON.' });
    // A badly escaped address (/api/channels/%ff/messages).
    if (error instanceof URIError) return res.status(400).json({ error: 'That address isn’t valid.' });
    // What the body reader refuses (an unknown encoding or character set, a broken gzip).
    if (error.expose && error.status >= 400 && error.status < 500) return res.status(error.status).json({ error: 'The request wasn’t valid.' });
    console.error('Unhandled server error', req.method, req.route?.path, error.name);
    res.status(500).json({ error: 'Something went wrong on the server.' });
  });
  // The newest update's notes go into the updates channels that don't have them yet. Given as a function (server.mjs),
  // they're read again every minute: an app build (Windows, Android, iPhone) is added by the deploy once it's out,
  // without the server restarting, and its post goes out then.
  chat.shareUpdate();
  if (typeof updateNotes === 'function') {
    setInterval(() => {
      try { chat.shareUpdate(); } catch (error) { console.error('Posting the update notes failed:', error); }
    }, updateNotesEveryMs).unref();
  }

  // ---------- Everyone in one server (for now) ----------
  // With autoJoinInvite (AUTO_JOIN_INVITE, an invite code or link), everyone is put in that server: new accounts as
  // they're made, and everyone already here once (the first time the server starts with that invite), without a
  // welcome message each. Whoever leaves stays out; whoever is banned from it isn't put back.
  // The server is found by its invite code, or, once its link has been changed, by the server remembered the last time.
  function everyoneServer() {
    const code = autoJoinInvite && codeOf(autoJoinInvite);
    if (!code) return null;
    const byCode = q.groupByCode.get(code);
    if (byCode) return byCode;
    const last = db.prepare('SELECT group_id FROM everyone_joined WHERE group_id IS NOT NULL ORDER BY at DESC LIMIT 1').get();
    return last ? db.prepare("SELECT * FROM groups WHERE id = ? AND kind = 'server'").get(last.group_id) ?? null : null;
  }
  function joinEveryoneServer(userId, { welcome = false } = {}) {
    const group = everyoneServer();
    if (!group || userId === 'deleted' || q.banned.get(group.id, userId)) return null;
    if (!q.insertMember.run(group.id, userId, now()).changes) return null;
    if (!welcome) chat.markGroupRead(group.id, userId);
    if (welcome) {
      memberJoined(group, q.userById.get(userId), { via: 'auto' });
      chat.audit(group.id, userId, 'joined (new account, put in this server automatically)');
    }
    else {
      for (const r of rq.autoRoles.all(group.id)) rq.give.run(r.id, group.id, userId);
      dashboard.record(group.id, 'join', userId, { via: 'auto' });
    }
    return group;
  }
  {
    const code = autoJoinInvite && codeOf(autoJoinInvite);
    const group = everyoneServer();
    // Records from before the server was remembered: one whose code still leads to a server is that server; one whose
    // code leads nowhere was this server before its link was changed (so its people aren't all put back in).
    if (group) {
      transaction(() => {
        for (const table of ['everyone_joined', 'everyone_levels']) {
          for (const row of db.prepare(`SELECT code FROM ${table} WHERE group_id IS NULL`).all()) {
            const owner = q.groupByCode.get(row.code);
            const known = db.prepare(`SELECT 1 FROM ${table} WHERE group_id = ?`).get(group.id);
            const id = owner ? owner.id : known ? null : group.id;
            if (id) db.prepare(`UPDATE ${table} SET group_id = ? WHERE code = ?`).run(id, row.code);
          }
        }
      });
    }
    const done = table => db.prepare(`SELECT 1 FROM ${table} WHERE group_id = ? OR code = ?`).get(group.id, code);
    if (group && !done('everyone_joined')) {
      transaction(() => {
        for (const { id } of db.prepare('SELECT id FROM users').all()) joinEveryoneServer(id);
        db.prepare('INSERT OR REPLACE INTO everyone_joined (code, at, group_id) VALUES (?, ?, ?)').run(code, now(), group.id);
      });
      syncPlatformRoles(group.id);
      groupChanged(group.id);
    }
  // Levels are on in that server: turned on once, the first time the server starts with that invite, so its owners
    // can still turn them off afterwards.
    if (group && !done('everyone_levels')) {
      transaction(() => {
        db.prepare(`INSERT INTO server_settings (group_id, levels_on) VALUES (?, 1)
          ON CONFLICT(group_id) DO UPDATE SET levels_on = 1`).run(group.id);
        db.prepare('INSERT OR REPLACE INTO everyone_levels (code, at, group_id) VALUES (?, ?, ?)').run(code, now(), group.id);
      });
      groupChanged(group.id);
    }
  }

  // ---------- The app review account (see review-account.mjs) ----------
  // Its sign-ins (when, and which app) are shown to the admins in the moderation tab, so they can see when a reviewer
  // tried the app. Only the newest 100 are kept.
  function noteReviewLogin(req) {
    const platform = String(req.get('x-platform') ?? '').slice(0, 20) || (/^Mozilla\//.test(req.get('user-agent') ?? '') ? 'web' : null);
    db.prepare('INSERT INTO review_logins (at, platform) VALUES (?, ?)').run(now(), platform);
    db.prepare('DELETE FROM review_logins WHERE id <= (SELECT id FROM review_logins ORDER BY id DESC LIMIT 1 OFFSET 100)').run();
  }
  // Each made once, without an email code, if neither its name nor its email is taken.
  for (const account of stores) {
    // Already made: it takes the password given here (a changed hash is a changed password; see review-account.mjs).
    const made = q.userByEmail.get(account.email);
    if (made) {
      const password = account.password || 'disabled';
      if (made.password !== password) transaction(() => {
        q.setPassword.run(password, made.id);
        q.deleteSessionsOf.run(made.id);
        q.dropReset.run(made.id);
      });
      continue;
    }
    if (!account.password || q.userByName.get(account.username)) continue;
    // It keeps its plain name (no #tag), so the name given to the store's reviewers always signs in.
    const id = randomUUID();
    q.insertUser.run(id, account.email, account.username, account.password, now(), now(), null);
    joinEveryoneServer(id);
  }

  return app;
}
