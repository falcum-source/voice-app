import { createCombos } from './combos.mjs';
import { notificationPreview } from './notification-preview.mjs';
// Text channels: each group has some next to its voice rooms, and the same texting as the dashboard's family chat.
// Replies, reactions (any emoji, several per person), "Seen by" under your newest message, who is typing, editing,
// and deleting for everyone or only for you.
//
// New messages show at once without asking every few seconds: a request for a channel's messages can name the mark
// of what it already shows, and the server holds it until something in that channel changes (a message, a reaction,
// someone reading or typing) or 25 seconds pass. The marks are kept in memory, so this suits one running server.
import { comRoom } from './com.mjs';
import { copsName } from './cops.mjs';
import { sameClip } from './media.mjs';
import { copyWidth } from './picture-copies.mjs';
import { AsyncLocalStorage } from 'node:async_hooks';
import { randomBytes, randomUUID } from 'node:crypto';
import { setImmediate as yieldToLoop } from 'node:timers/promises';
import { pictureType, videoType, recordingType as audioType } from './core.mjs';
import { copyWrites, liveEntries, writeMark } from './live.mjs';
import { createMentions } from './mentions.mjs';
import { shownName } from './db.mjs';
import { BLOCKED_TEXT, hasBlockedWord, hasProfanity } from './word-filter.mjs';
import { hasLink } from './links.mjs';

export const reactionEmojis = ['❤️', '👍', '😂', '😮', '😢', '🙏'];
/// How many different emojis one person can put on a message, and how many different ones a message can have.
const MAX_REACTIONS_EACH = 20;
const MAX_REACTION_KINDS = 20;
// One emoji, as people see it: a picture character with its skin tone, variation and joined parts (👍🏽, ❤️, 👨‍👩‍👧),
// a flag (🇳🇱) or a keycap (1️⃣).
const EMOJI = '(?:\\p{Regional_Indicator}{2}|[0-9#*]\\ufe0f?\\u20e3|\\p{Extended_Pictographic}[\\ufe0f\\p{Emoji_Modifier}]*(?:\\u200d\\p{Extended_Pictographic}[\\ufe0f\\p{Emoji_Modifier}]*)*)';
export const isEmoji = value => value.length <= 32 && new RegExp(`^${EMOJI}$`, 'u').test(value);
export const emojisIn = text => text.match(new RegExp(EMOJI, 'gu')) ?? [];
const RECENT_EMOJIS = 5;
const MAX_CHANNELS = 30;
const PAGE = 50;
const MAX_TEXT = 2000;
const MAX_PINS = 50;
// The waits slow mode can be set to, in seconds (0: off), as the app offers them.
export const SLOW_MODES = [0, 5, 10, 30, 60, 300, 900, 3600];
const TYPING_MS = 6000;
const WAIT_MS = 25000;
export const MAX_PICTURE_BYTES = 20 * 1024 * 1024;
// A video's first frame, sent by the app for an encrypted video (a small JPEG, scrambled).
const MAX_POSTER_BYTES = 1024 * 1024;
export const MAX_ALBUM = 10; // the most pictures and videos sent together in one message
export const MAX_VIDEO_BYTES = 250 * 1024 * 1024;
export const MAX_FILE_BYTES = 25 * 1024 * 1024;
// A voice message is up to 15 minutes; even uncompressed (the website's WAV, 16 kHz mono) that fits in 32 MB.
export const MAX_VOICE_BYTES = 32 * 1024 * 1024;
export const MAX_VOICE_MS = 15 * 60e3;
// What a reply quotes in place of a message the viewer can't see.
export const HIDDEN_TEXT = 'Message hidden';
// What kind of picture some bytes are (PNG, JPEG, WebP or GIF), from their first bytes; undefined for anything else.
// End-to-end encrypted DMs and group chats: the app sends `cipher` (base64 of the scrambled words) and `enc` (the
// version of the conversation's key) instead of `text`, and pictures scrambled the same way. The server keeps them as
// they come and can't read them. Apps from before encryption say nothing about it (the x-e2ee header) and get
// LOCKED_TEXT instead, as they couldn't show them anyway.
export const LOCKED_TEXT = '🔒 Encrypted message. Update Destinova to read it.';
const MAX_CIPHER = 12000; // 2000 characters of up to 4 bytes, scrambled, in base64
// Whole groups of 4 only: the apps' base64 decoder throws on anything else, which broke the chat (and DM list) for everyone in it.
export const isCipher = value => typeof value === 'string' && value.length >= 40 && value.length <= MAX_CIPHER && value.length % 4 === 0 &&
  /^[A-Za-z0-9+/]+={0,2}$/.test(value);
export const readsEncrypted = req => req.get('x-e2ee') === '1';

// Whether a message's words are only a link to a GIF (the app's GIF picker sends GIPHY's; as isLoneGifLink in the
// app's gif_picker.dart): the app shows the GIF, so its notification says "Sent a GIF".
const GIF_LINK = /^https?:\/\/(?:[^\s/]+\/[^\s?#]*\.gif(?:[?#]\S*)?|(?:www\.)?giphy\.com\/(?:gifs|stickers)\/\S+|(?:media\d*|i)\.giphy\.com\/\S+|(?:www\.)?tenor\.com\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?view\/\S+)$/i;
export const isLoneGifLink = words => GIF_LINK.test(String(words ?? '').trim());

export { pictureType, videoType, audioType };

// A file's name as people sent it, made safe to show and to save: no folders, no characters Windows refuses, no
// invisible ones, not too long (the end, with its extension, is kept). 'file' when nothing is left.
export function fileName(value) {
  let name = String(value ?? '').split(/[\\/]/).pop()
    .replace(/[\u0000-\u001f\u007f<>:"|?*​-‏‪-‮⁦-⁩]/g, '').replace(/\s+/g, ' ').trim()
    .replace(/^[.\s]+|[.\s]+$/g, '');
  if (name.length > 120 || Buffer.byteLength(name) > 240) {
    const dot = name.lastIndexOf('.');
    const extension = dot > 0 && name.length - dot <= 12 ? name.slice(dot) : '';
    let stem = '';
    for (const point of name.slice(0, name.length - extension.length)) {
      const next = stem + point;
      if (next.length + extension.length > 120 || Buffer.byteLength(next + extension) > 240) break;
      stem = next;
    }
    name = stem.trim() + extension;
  }
  return name || 'file';
}

// What a file says it is (its MIME type, as the app guessed from its name) when it looks like one; else plain bytes.
const fileType = value => {
  const type = String(value ?? '').toLowerCase();
  return /^[a-z0-9][a-z0-9!#$&^_.+-]{0,60}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,100}$/.test(type) ? type : 'application/octet-stream';
};

// Which app the person asking uses (web, windows, android, ios; null: an older app that doesn't say) and its build
// number (x-app-build; null if it doesn't say), for the length of their request (see app.mjs). An update's post for
// one platform's build is only shown there, and in an app only once it has that build (see viewerHasBuild).
export const viewer = new AsyncLocalStorage();
export function viewerBuild(req) {
  const value = req.get('x-app-build') ?? '';
  if (!/^\d+$/.test(value)) return null;
  const build = Number(value);
  return Number.isSafeInteger(build) && build > 0 ? build : null;
}
// Whether the person asking may see an update post made for app build [build] (null: any). The website always
// may (it's updated as it's posted); an app only once it has that build or a newer one, so nobody hears of an update
// they can't get yet (an iPhone build takes Apple a while). Older apps don't say their build: they see it once updated.
// Outside a request (no viewer): yes.
function viewerHasBuild(build) {
  const store = viewer.getStore();
  if (build == null || !store || store.platform === 'web') return 1;
  return (store.build ?? 0) >= build ? 1 : 0;
}
// Whether the person asking may see an update post that is still held (see releases.mjs): the owners, admins and
// people listed for its platform (`insider`, set once they're signed in, see app.mjs). Outside a request (no one
// asking, e.g. a notification's count) or signed out: no. A post those people have newer, still held notes for (`held`
// 2, see replaceOlderPosts) is the other way round: only everyone else still sees it.
function viewerSeesHeld(platform, held) {
  const insider = viewer.getStore()?.insider;
  return Boolean(insider && insider(platform)) === (held !== 2) ? 1 : 0;
}
export function viewerPlatform(req) {
  const said = String(req.get('x-platform') ?? '').toLowerCase();
  if (['web', 'windows', 'android', 'ios'].includes(said)) return said;
  return said ? null : /^Mozilla\//.test(req.get('user-agent') ?? '') ? 'web' : null;
}

export function createChat({ db, fail, text, now, transaction, memberGroup, allowedGroup, can, listGrants, titleOf = null, onDmActivity = () => {}, onRead = () => {}, onPing = () => {}, onMessage = () => {},
  keyVersion = () => false, checkPicture = async () => {}, checkVideo = async () => {}, customEmoji = () => false, groupChanged = () => {}, mutedUntil = () => null, onBlockedWord = () => '',
  comLimited = () => false, canJoinTeam = () => false, comStaff = () => false, copsPlayer = null, rolePings = () => [], linkLimits = () => ({ noLinks: false, noEmbeds: false }), updateNotes = null, appTitle = 'Destinova', isOwner = () => false, isAdmin = () => false, onServerMessage = () => {}, onTalk = () => {}, media,
  copies, outbound, messagesPer10s, hiddenFrom = () => false, activeUser = () => true, updateHeld = () => false }) {
  db.function('viewer_sees_held', { deterministic: false }, viewerSeesHeld);
  db.function('viewer_platform', { deterministic: false }, () => viewer.getStore()?.platform ?? null);
  db.function('viewer_has_build', { deterministic: false }, viewerHasBuild);
  // Shared by channel badges and the inbox. Both must apply the same visibility rules and limit.
  const unreadMessages = `(SELECT COUNT(*) FROM (SELECT 1 FROM messages m WHERE m.channel_id = c.id AND (m.user_id != @me OR m.kind = 'update')
        AND m.deleted = 0 AND m.seq > COALESCE((SELECT seq FROM channel_reads r WHERE r.channel_id = c.id AND r.user_id = @me), 0)
        AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
        AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id) LIMIT @cap))`;
  const unreadColumns = `c.id, ${unreadMessages}
      -- A tickets channel has no messages: tickets others opened since you last looked at its list are its unread.
      + (SELECT COUNT(*) FROM (SELECT 1 FROM tickets t WHERE c.kind = 'tickets' AND t.channel_id = c.id AND t.user_id != @me
        AND t.number > COALESCE((SELECT seq FROM channel_reads r WHERE r.channel_id = c.id AND r.user_id = @me), 0)
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = t.user_id) LIMIT @cap))
      -- A guess-the-rank channel: clips others posted since you last looked.
      + (SELECT COUNT(*) FROM (SELECT 1 FROM guess_clips g WHERE c.kind = 'guess' AND g.channel_id = c.id AND (g.user_id != @me OR g.imported = 1)
        AND g.feed IS NULL AND g.number > COALESCE((SELECT seq FROM channel_reads r WHERE r.channel_id = c.id AND r.user_id = @me), 0)
        AND (g.imported = 1 OR NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = g.user_id)) LIMIT @cap)) AS n,
      c.kind, c.ticket_settings`;
  // Uploads not sent yet, by who made them: for the limit on them below (few rows: sent ones aren't in it).
  db.exec('CREATE INDEX IF NOT EXISTS pictures_unsent ON pictures(user_id, created_at) WHERE attached = 0');
  const q = {
    channels: db.prepare(`SELECT id, name, kind, view_roles, send_roles, category_id, position, slow_mode, links_only FROM channels
      WHERE group_id = ?
      ORDER BY position IS NULL, position, created_at, id`),
    channel: db.prepare('SELECT * FROM channels WHERE id = ?'),
    // COM's report channels come and go by themselves: they don't use up the server's channels.
    channelCount: db.prepare("SELECT COUNT(*) AS n FROM channels WHERE group_id = ? AND kind IS NOT 'com-report'"),
    // A new channel goes at the end (after the voice rooms too: channels and rooms share one order in a category).
    insertChannel: db.prepare(`INSERT INTO channels (id, group_id, name, created_at, position, kind)
      VALUES (?1, ?2, ?3, ?4, (SELECT COALESCE(MAX(p), -1) + 1 FROM (SELECT position AS p FROM channels WHERE group_id = ?5
        UNION ALL SELECT position FROM rooms WHERE group_id = ?5)), ?6)`),
    setCategory: db.prepare('UPDATE channels SET category_id = ? WHERE id = ?'),
    categoryIn: db.prepare('SELECT id FROM categories WHERE id = ? AND group_id = ?'),
    auditChannels: db.prepare("SELECT id FROM channels WHERE group_id = ? AND kind = 'audit'"),
    setPosition: db.prepare('UPDATE channels SET position = ? WHERE id = ? AND group_id = ?'),
    setAccess: db.prepare('UPDATE channels SET view_roles = ?, send_roles = ? WHERE id = ?'),
    group: db.prepare('SELECT * FROM groups WHERE id = ?'),
    myRoles: db.prepare('SELECT role_id FROM member_roles WHERE group_id = ? AND user_id = ?'),
    // Joined while the server's onboarding is on and hasn't finished it yet: reads, but doesn't write.
    onboarding: db.prepare(`SELECT 1 FROM onboarding_members p JOIN onboarding o ON o.group_id = p.group_id AND o.enabled = 1
      WHERE p.group_id = ? AND p.user_id = ? AND p.done = 0`),
    categoryRoles: db.prepare('SELECT view_roles FROM categories WHERE id = ?'),
    roleIds: db.prepare('SELECT id FROM roles WHERE group_id = ?'),
    renameChannel: db.prepare('UPDATE channels SET name = ? WHERE id = ?'),
    deleteChannel: db.prepare('DELETE FROM channels WHERE id = ?'),
    // Messages from people you blocked, ones you deleted for yourself and ones deleted for everyone are left out.
    page: db.prepare(`SELECT m.*, u.username FROM messages m JOIN users u ON u.id = m.user_id
      WHERE m.channel_id = ? AND m.seq < ? AND m.deleted = 0 AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = ? AND b.blocked_id = m.user_id)
        AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = ? AND h.message_id = m.id)
      ORDER BY m.seq DESC LIMIT ?`),
    message: db.prepare('SELECT m.*, u.username FROM messages m JOIN users u ON u.id = m.user_id WHERE m.id = ?'),
    // Load each quoted message once per page, including the current viewer's privacy checks.
    quotes: db.prepare(`SELECT m.*, u.username,
        EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
        OR EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id) AS quote_hidden
      FROM messages m JOIN users u ON u.id = m.user_id WHERE m.id IN (SELECT value FROM json_each(@ids))`),
    useEmoji: db.prepare(`INSERT INTO recent_emojis (user_id, emoji, used_at) VALUES (?, ?, ?)
      ON CONFLICT(user_id, emoji) DO UPDATE SET used_at = excluded.used_at`),
    recentEmojis: db.prepare('SELECT emoji FROM recent_emojis WHERE user_id = ? ORDER BY used_at DESC LIMIT ?'),
    dropOldEmojis: db.prepare(`DELETE FROM recent_emojis WHERE user_id = ? AND emoji NOT IN
      (SELECT emoji FROM recent_emojis WHERE user_id = ? ORDER BY used_at DESC LIMIT 20)`),
    previousSend: db.prepare(`SELECT id FROM messages WHERE user_id = ? AND channel_id = ? AND send_tag = ?
      AND user_id != 'deleted'`),
    insertMessage: db.prepare('INSERT INTO messages (id, channel_id, user_id, text, reply_to, created_at, picture_id, enc, forwarded, no_reply_ping, send_tag) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'),
    // Seek the NOCASE username index for each distinct ASCII handle. '$'
    // follows '#' so the range includes the bare name and all its #tags.
    // Validate the tag below and require membership via the composite key.
    memberNames: db.prepare(`SELECT u.id, u.username FROM json_each(?) n
      CROSS JOIN users u ON u.username >= n.value AND u.username < n.value || '$'
      CROSS JOIN members m ON m.group_id = ? AND m.user_id = u.id`),
    insertPicture: db.prepare('INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, enc, video) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'),
    insertAttachment: db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, enc, kind, name,
      wave, duration) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    pictureInfo: db.prepare(`SELECT id, channel_id, user_id, width, height, attached, enc, video, length(poster) > 0 AS has_poster
      FROM pictures WHERE id = ?`),
    poster: db.prepare('SELECT id, user_id, attached, channel_id, poster, enc FROM pictures WHERE id = ?'),
    setPoster: db.prepare('UPDATE pictures SET poster = ? WHERE id = ?'),
    attachmentInfo: db.prepare('SELECT id, type, enc, kind, name, wave, duration, width, height, length(image) AS size FROM pictures WHERE id = ?'),
    isVideo: db.prepare('SELECT video FROM pictures WHERE id = ?'),
    attachmentKind: db.prepare('SELECT kind FROM pictures WHERE id = ?'),
    pictureMime: db.prepare('SELECT type FROM pictures WHERE id = ?'),
    pictureFile: db.prepare('SELECT id, user_id, attached, image, file, type, channel_id, kind, name, enc, video FROM pictures WHERE id = ?'),
    insertVideoFile: db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, enc, video, file, size)
      VALUES (?, ?, ?, X'', ?, ?, ?, ?, ?, 1, ?, ?)`),
    attachPicture: db.prepare('UPDATE pictures SET attached = 1 WHERE id = ?'),
    dropPicture: db.prepare('DELETE FROM pictures WHERE id = ?'),
    setMorePictures: db.prepare('UPDATE messages SET more_pictures = ? WHERE id = ?'),
    // Pictures uploaded but never sent (the app was closed in between) are cleared out after a day.
    dropUnsent: db.prepare('DELETE FROM pictures WHERE attached = 0 AND created_at < ?'),
    // What someone uploaded and hasn't sent (yet), since a time: how many, how many of them videos, and the bytes kept
    // in the database (videos are files, see media.mjs).
    unsentOf: db.prepare(`SELECT COUNT(*) AS n, COALESCE(SUM(video), 0) AS videos, COALESCE(SUM(LENGTH(image)), 0) AS bytes
      FROM pictures INDEXED BY pictures_unsent WHERE user_id = ? AND attached = 0 AND created_at > ?`),
    // The story a DM answers: one of the other person's that's still up.
    setStory: db.prepare(`UPDATE messages SET story_id = @story WHERE id = @id AND EXISTS (SELECT 1 FROM stories s
      JOIN members gm ON gm.user_id = s.author AND gm.group_id = @group
      WHERE s.id = @story AND s.author <> @me AND s.official = 0 AND s.expires > @at)`),
    setNoEmbeds: db.prepare('UPDATE messages SET no_embeds = ? WHERE id = ?'),
    editMessage: db.prepare('UPDATE messages SET text = ?, enc = ?, edited_at = ? WHERE id = ?'),
    eraseMessage: db.prepare("UPDATE messages SET text = '', enc = NULL, deleted = 1, edited_at = NULL WHERE id = ?"),
    hidden: db.prepare('SELECT 1 FROM hidden_messages WHERE user_id = ? AND message_id = ?'),
    hide: db.prepare('INSERT OR IGNORE INTO hidden_messages (user_id, message_id) VALUES (?, ?)'),
    reactionsOn: db.prepare(`SELECT r.message_id, r.user_id, r.emoji, u.username FROM reactions r JOIN users u ON u.id = r.user_id
      WHERE r.message_id IN (SELECT value FROM json_each(?)) ORDER BY r.created_at, r.rowid`),
    react: db.prepare('INSERT OR IGNORE INTO reactions (message_id, user_id, emoji, created_at) VALUES (?, ?, ?, ?)'),
    unreact: db.prepare('DELETE FROM reactions WHERE message_id = ? AND user_id = ?'),
    unreactOne: db.prepare('DELETE FROM reactions WHERE message_id = ? AND user_id = ? AND emoji = ?'),
    reactionKinds: db.prepare('SELECT COUNT(DISTINCT emoji) AS n FROM reactions WHERE message_id = ?'),
    dropReactions: db.prepare('DELETE FROM reactions WHERE message_id = ?'),
    latestSeq: db.prepare('SELECT MAX(seq) AS seq FROM messages WHERE channel_id = ?'),
    reads: db.prepare(`SELECT r.user_id, r.seq, r.at, u.username FROM channel_reads r JOIN users u ON u.id = r.user_id
      JOIN members m ON m.user_id = r.user_id AND m.group_id = ? WHERE r.channel_id = ?`),
    readsBy: db.prepare(`SELECT r.user_id AS userId, u.username, r.seq, r.at FROM channel_reads r JOIN users u ON u.id = r.user_id
      JOIN members m ON m.user_id = r.user_id AND m.group_id = ? WHERE r.channel_id = ? AND r.user_id IN (SELECT value FROM json_each(?))`),
    markRead: db.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at) VALUES (?, ?, ?, ?)
      ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = MAX(seq, excluded.seq), at = excluded.at WHERE excluded.seq > seq`),
    readSeq: db.prepare('SELECT seq FROM channel_reads WHERE channel_id = ? AND user_id = ?'),
    // Mark unread: moves how far you've read back (markRead only ever moves it on).
    setRead: db.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at) VALUES (?, ?, ?, ?)
      ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = excluded.seq, at = excluded.at`),
    // Someone joining a server starts with everything already in it read (in a tickets channel, its tickets), so
    // only what's posted after they joined lights up.
    markGroupRead: db.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at)
      SELECT id, @me, n, @at FROM (SELECT c.id, MAX(COALESCE((SELECT MAX(seq) FROM messages m WHERE m.channel_id = c.id), 0),
        COALESCE((SELECT MAX(number) FROM tickets t WHERE t.channel_id = c.id), 0),
        COALESCE((SELECT MAX(number) FROM guess_clips g WHERE g.channel_id = c.id), 0)) AS n FROM channels c WHERE c.group_id = @group)
      WHERE n > 0
      ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = MAX(seq, excluded.seq), at = excluded.at WHERE excluded.seq > seq`),
    // Unread: messages by others after the newest one you've seen (not deleted, not from someone you blocked).
    // Ones you deleted for yourself don't count either: the chat never loads them, so reading it can't mark them read.
    // Your own messages aren't unread, except an update's notes: they're posted in the server owner's name, and the
    // owner should see them light up too.
    badges: db.prepare(`SELECT c.group_id, ${unreadColumns}
      FROM json_each(@groups) g CROSS JOIN channels c ON c.group_id = g.value`),
    listChannels: db.prepare(`SELECT c.group_id, c.id, c.name, c.kind, c.view_roles, c.category_id,
        g.owner_id, g.kind AS group_kind, cat.view_roles AS category_roles FROM json_each(?) ids
      CROSS JOIN groups g ON g.id = ids.value CROSS JOIN channels c ON c.group_id = g.id
      LEFT JOIN categories cat ON cat.id = c.category_id`),
    unread: db.prepare(`SELECT ${unreadColumns}
      FROM channels c WHERE c.group_id = @group`),
    unreadIn: db.prepare(`SELECT ${unreadMessages} AS n FROM channels c WHERE c.id = @channel`),
    usernameOf: db.prepare('SELECT username FROM users WHERE id = ?'),
    pin: db.prepare('UPDATE messages SET pinned_at = ?, pinned_by = ? WHERE id = ?'),
    pinCount: db.prepare('SELECT COUNT(*) AS n FROM messages WHERE channel_id = ? AND pinned_at IS NOT NULL AND deleted = 0'),
    // A channel's pinned messages, newest pin first (not from people you blocked, nor ones you deleted for yourself).
    pins: db.prepare(`SELECT m.*, u.username FROM messages m JOIN users u ON u.id = m.user_id
      WHERE m.channel_id = ? AND m.pinned_at IS NOT NULL AND m.deleted = 0 AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = ? AND b.blocked_id = m.user_id)
        AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = ? AND h.message_id = m.id)
      ORDER BY m.pinned_at DESC LIMIT ?`),
    follows: db.prepare(`SELECT c.id AS channel_id, f.follow FROM channels c
      JOIN channel_follows f ON f.channel_id = c.id AND f.user_id = ?
      WHERE c.group_id = ? AND c.kind = 'updates'`),
    setFollow: db.prepare(`INSERT INTO channel_follows (channel_id, user_id, follow) VALUES (?, ?, ?)
      ON CONFLICT (channel_id, user_id) DO UPDATE SET follow = excluded.follow`),
    // The updates channels you follow that have an update you haven't read.
    newUpdates: db.prepare(`SELECT c.id FROM channels c JOIN channel_follows f ON f.channel_id = c.id AND f.user_id = ? AND f.follow = 1
      WHERE c.group_id = ? AND c.kind = 'updates' AND EXISTS (SELECT 1 FROM messages m WHERE m.channel_id = c.id AND m.kind = 'update'
        AND m.deleted = 0 AND (m.user_id != ? OR m.kind = 'update') AND m.seq > COALESCE((SELECT seq FROM channel_reads r WHERE r.channel_id = c.id AND r.user_id = ?), 0)
        AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held)))`),
    notePing: db.prepare('INSERT OR IGNORE INTO message_pings (message_id, user_id) VALUES (?, ?)'),
    pingsOf: db.prepare('SELECT message_id FROM message_pings WHERE user_id = ? AND message_id IN (SELECT value FROM json_each(?))'),
    // A new ticket or clip takes the number of the newest one if that was deleted: nobody has seen it, whatever they'd read.
    notRead: db.prepare('UPDATE channel_reads SET seq = ? - 1 WHERE channel_id = ? AND seq >= ?'),
    memberCount: db.prepare('SELECT COUNT(*) AS n FROM members WHERE group_id = ?'),
    isMember: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
    firstChannel: db.prepare('SELECT id FROM channels WHERE group_id = ? ORDER BY created_at LIMIT 1'),
    // Seek the newest visible row per conversation using (channel_id, seq).
    // No window function over the entire history, even for long-lived DMs.
    inbox: db.prepare(`SELECT g.value AS group_id, c.id AS channel_id, ${unreadMessages} AS unread,
        last.text, last.enc, last.picture_id, last.created_at, last.user_id, last.kind, u.username
      FROM json_each(@groups) g
      JOIN channels c ON c.id = (SELECT id FROM channels WHERE group_id = g.value ORDER BY created_at LIMIT 1)
      LEFT JOIN messages last ON last.seq = (
        SELECT m.seq FROM messages m WHERE m.channel_id = c.id AND m.deleted = 0
          AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
          AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id)
          AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
        ORDER BY m.seq DESC LIMIT 1)
      LEFT JOIN users u ON u.id = last.user_id`),
    otherMembers: db.prepare('SELECT user_id FROM members WHERE group_id = ? AND user_id != ?'),
    blocked: db.prepare('SELECT 1 FROM blocks WHERE user_id = ? AND blocked_id = ?'),
    blockedEither: db.prepare('SELECT 1 FROM blocks WHERE (user_id = ? AND blocked_id = ?) OR (user_id = ? AND blocked_id = ?)'),
    friendsOnlyBlocks: db.prepare(`SELECT 1 FROM users u WHERE u.id = ? AND u.dms_friends_only = 1
      AND NOT EXISTS (SELECT 1 FROM friends f WHERE f.user_id = ? AND f.friend_id = u.id)`),
    // They take message requests (dms_friends_only 2), aren't friends with you, and declined your DM.
    requestDeclined: db.prepare(`SELECT 1 FROM users u JOIN dm_requests r ON r.user_id = u.id AND r.group_id = ? AND r.state = 'declined'
      WHERE u.id = ? AND u.dms_friends_only = 2 AND NOT EXISTS (SELECT 1 FROM friends f WHERE f.user_id = ? AND f.friend_id = u.id)`),
    // Writing in a DM answers its request, if it was one.
    acceptRequest: db.prepare(`INSERT INTO dm_requests (group_id, user_id, state) VALUES (?, ?, 'accepted')
      ON CONFLICT (group_id, user_id) DO UPDATE SET state = 'accepted'`),
    setSlowMode: db.prepare('UPDATE channels SET slow_mode = ? WHERE id = ?'),
    setLinksOnly: db.prepare('UPDATE channels SET links_only = ? WHERE id = ?'),
    // When someone last wrote in a channel (their own messages, not lines the server writes for them; deleted ones
    // count, so deleting a message doesn't get around slow mode).
    recentSends: db.prepare(`SELECT created_at FROM messages
      WHERE channel_id = ? AND user_id = ? AND created_at > ? AND kind IS NULL
      ORDER BY created_at DESC LIMIT ?`),
    // Someone's newest messages anywhere, newest first (messages_by_user; no time filter, so the scan stops at the limit).
    recentSendsAnywhere: db.prepare(`SELECT created_at FROM messages WHERE user_id = ? AND kind IS NULL
      ORDER BY seq DESC LIMIT ?`),
    lastSent: db.prepare(`SELECT created_at FROM messages WHERE user_id = ? AND channel_id = ? AND kind IS NULL
      ORDER BY seq DESC LIMIT 1`),
    blockedWords: db.prepare('SELECT blocked_words, profanity_filter FROM server_settings WHERE group_id = ?'),
  };
  // Unread messages that name someone, ping them or answer them, kept between the server list's polls.
  const mentionsFor = createMentions({ db });

  // ---------- Live marks: what each open channel waits on ----------
  const bootId = randomBytes(4).toString('hex');
  // channel id → { version, content, waiters, typing: Map(user id → { name, until, timer }), reads, readers: Map(user
  // id → version) }: `version` goes up with every change, `content` only when the messages (may) have changed, and
  // `readers` are the ones whose read mark moved since `reads`. Channels nobody follows are dropped now and then (see
  // live.mjs).
  const lives = liveEntries(now, { busy: entry => entry.typing.size > 0, fresh: () => ({ typing: new Map(), readers: new Map() }) });
  const live = lives.map;
  const liveOf = id => lives.entry(id);
  const markOf = id => `${bootId}.${lives.value(id)}`;
  setInterval(() => lives.prune(), 5 * 60e3).unref?.();
  // Marks emoji as just used by someone, in order (the last one ends up the most recent); keeps their latest 20.
  function useEmojis(userId, emojis) {
    if (!emojis.length) return;
    const t = now();
    emojis.forEach((emoji, i) => q.useEmoji.run(userId, emoji, t - emojis.length + i + 1));
    q.dropOldEmojis.run(userId, userId);
  }

  // Something in the channel changed: everyone waiting on it is told. Unless it's just someone typing or reading, its
  // messages may be other ones now (see changesSince).
  function bump(id, { messages = true } = {}) {
    const entry = liveOf(id);
    entry.version = lives.next();
    if (messages) entry.content = entry.version;
    for (const wake of entry.waiters) wake();
    entry.waiters.clear();
  }
  // How far someone has read a channel, and that it changed ([save]: q.markRead or q.setRead).
  const MAX_READERS = 1000;
  function saveRead(save, channelId, userId, seq, at) {
    save.run(channelId, userId, seq, at);
    const entry = liveOf(channelId);
    if (entry.readers.size >= MAX_READERS && !entry.readers.has(userId)) {
      entry.readers.clear();
      entry.reads = lives.next();
    }
    entry.readers.set(userId, lives.next());
  }
  // Waits until the channel's mark is not `mark` anymore (or WAIT_MS pass, or the request goes away).
  function waitForChange(id, mark, req, ms = WAIT_MS) {
    if (!mark || mark !== markOf(id)) return Promise.resolve();
    return new Promise(resolve => {
      const entry = liveOf(id);
      const done = () => { clearTimeout(timer); entry.waiters.delete(done); req.off('close', done); resolve(); };
      const timer = setTimeout(done, ms);
      entry.waiters.add(done);
      req.once('close', done);
    });
  }
  function setTyping(channelId, user, typing) {
    const entry = liveOf(channelId);
    const was = entry.typing.get(user.id);
    clearTimeout(was?.timer);
    if (!typing) {
      entry.typing.delete(user.id);
      if (was) bump(channelId, { messages: false });
      return;
    }
    const timer = setTimeout(() => { entry.typing.delete(user.id); bump(channelId, { messages: false }); }, TYPING_MS);
    timer.unref?.();
    entry.typing.set(user.id, { name: user.username, until: now() + TYPING_MS, timer });
    if (!was) bump(channelId, { messages: false });
  }
  // What someone sees in a channel can also change without the channel changing: when they block or unblock a person.
  const viewChanges = new Map(); // user id → the version from which their pages have to be new
  const viewChanged = userId => viewChanges.set(userId, lives.next());
  const copyWrote = copyWrites(db, lives);
  // What changed in a channel since the mark an app's page came with: who has read it since (`readers`), and whether
  // the messages are still the `same` for [userId], apart from who is typing. Null when that isn't known.
  function changesSince(id, userId, mark) {
    const [, boot, version] = /^([0-9a-f]+)\.(\d+)$/.exec(String(mark ?? '')) ?? [];
    if (boot !== bootId) return null;
    const since = Number(version);
    if (since < Math.max(lives.value(id, 'reads'), copyWrote())) return null;
    return { same: since >= Math.max(lives.value(id, 'content'), viewChanges.get(userId) ?? 0),
      readers: [...(live.get(id)?.readers ?? [])].filter(([, at]) => at > since).map(([reader]) => reader) };
  }

  // How far everyone has read a channel. Each change there makes everyone with it open ask again, for the same list
  // (each leaves themself out of it): the last one is kept until something is written.
  const written = writeMark(db);
  let lastReads = null;
  function readsIn(group, channel) {
    const mark = written();
    if (lastReads?.channel !== channel.id || lastReads.mark !== mark) {
      lastReads = { channel: channel.id, mark, rows: q.reads.all(group.id, channel.id)
        .map(r => ({ userId: r.user_id, username: r.username, seq: r.seq, at: r.at })) };
    }
    return lastReads.rows;
  }

  // In a DM, someone who blocked you (or whom you blocked) can't be messaged, nor old messages to them edited.
  const blockedBetween = (a, b) => Boolean(q.blockedEither.get(a, b, b, a));
  function mayWriteIn(group, userId) {
    notMuted(group, userId);
    if (group.kind === 'dm' && q.otherMembers.all(group.id, userId).some(o => blockedBetween(userId, o.user_id))) {
      fail(403, 'You can’t message this person.');
    }
    // They only take messages from friends (Privacy & Security), and this person isn't one.
    if (group.kind === 'dm' && q.otherMembers.all(group.id, userId).some(o => q.friendsOnlyBlocks.get(o.user_id, userId))) {
      fail(403, 'This person only takes messages from friends.');
    }
    if (group.kind === 'dm') {
      if (q.otherMembers.all(group.id, userId).some(o => q.requestDeclined.get(group.id, o.user_id, userId))) {
        fail(403, 'This person didn’t accept your message request.');
      }
      q.acceptRequest.run(group.id, userId);
    }
  }

  /// Before an upload is taken in: only from someone who could send it here, and not on top of a pile of uploads they
  /// never sent (each is kept for a while, so without this one account could fill the disk without sending anything).
  const MAX_UNSENT = 40, MAX_UNSENT_VIDEOS = 12, MAX_UNSENT_BYTES = 300 * 1024 * 1024;
  function mayUpload(group, userId, { video = false } = {}) {
    notMuted(group, userId);
    if (group.kind === 'dm' && q.otherMembers.all(group.id, userId).some(o => blockedBetween(userId, o.user_id))) {
      fail(403, 'You can’t message this person.');
    }
    const unsent = q.unsentOf.get(userId, now() - 3600e3);
    if (unsent.n >= MAX_UNSENT || unsent.bytes >= MAX_UNSENT_BYTES || (video && unsent.videos >= MAX_UNSENT_VIDEOS)) {
      fail(429, 'You’ve uploaded a lot without sending it. Send or wait a while, then try again.');
    }
  }

  /// Someone muted in a server (/mute) can't write or react in its channels until it ends.
  function notMuted(group, userId) {
    const until = group.kind === 'server' ? mutedUntil(group.id, userId) : null;
    if (until == null) return;
    const minutes = Math.max(1, Math.ceil((until - now()) / 60e3));
    const left = minutes < 120 ? `${minutes} more minute${minutes === 1 ? '' : 's'}`
      : minutes < 48 * 60 ? `${Math.ceil(minutes / 60)} more hours` : `${Math.ceil(minutes / 1440)} more days`;
    fail(403, `You’re muted in this server for ${left}.`);
  }

  // ---------- Slow mode and the word filter ----------
  // Slow mode makes everyone wait between messages in a channel; those who can manage messages or channels don't
  // (they're the ones keeping it calm, and may need to answer quickly), nor roles given 'Ignore slow mode'.
  const slowModeOf = channel => (SLOW_MODES.includes(channel.slow_mode) ? channel.slow_mode : 0);
  const slowModeExempt = (group, userId) =>
    can(group, userId, 'bypass_slow_mode') || can(group, userId, 'manage_messages') || can(group, userId, 'manage_channels');
  /// How many milliseconds [userId] still has to wait before writing in [channel] (0: they can write now).
  function slowModeLeft(channel, group, userId) {
    const seconds = group.kind === 'server' ? slowModeOf(channel) : 0;
    if (!seconds || slowModeExempt(group, userId)) return 0;
    const last = q.lastSent.get(userId, channel.id)?.created_at;
    return last == null ? 0 : Math.max(0, last + seconds * 1000 - now());
  }
  // "12 seconds", or "4 minutes" for longer waits (rounded up, so it's never too soon).
  const waitWords = ms => {
    const seconds = Math.max(1, Math.ceil(ms / 1000));
    if (seconds <= 90) return `${seconds} second${seconds === 1 ? '' : 's'}`;
    const minutes = Math.ceil(seconds / 60);
    return `${minutes} minutes`;
  };
  const slowModeWords = seconds => (seconds < 60 ? `${seconds} seconds`
    : seconds < 3600 ? `${seconds / 60} minute${seconds === 60 ? '' : 's'}` : '1 hour');
  // Server-wide policy independent of slow-mode permissions. The same account
  // shares one budget per conversation across sessions and server restarts.
  // High-volume test fixtures can override the existing messagesPer10s option.
  const burst = messagesPer10s ?? 6;
  const minute = messagesPer10s == null ? 20 : messagesPer10s * 6;
  const everyBurst = burst * 2;
  const everyMinute = minute * 2;
  function checkSendRate(channelId, userId) {
    const time = now();
    const sends = q.recentSends.all(channelId, userId, time - 60000, minute);
    const wait = Math.max(
      sends.length >= burst ? sends[burst - 1].created_at + 10000 - time : 0,
      sends.length >= minute ? sends[minute - 1].created_at + 60000 - time : 0,
    );
    if (wait > 0) fail(429, `Too many messages. Try again in ${waitWords(wait)}.`, { retryAfter: Math.ceil(wait / 1000) });
    // And one budget for the account over every conversation, so a script can't get around the limit above by
    // spreading its messages over many channels: more than anyone types, even chatting in several places at once.
    const all = q.recentSendsAnywhere.all(userId, everyMinute).map(m => m.created_at).filter(at => at > time - 60000);
    const waitAll = Math.max(
      all.length >= everyBurst && all[everyBurst - 1] > time - 10000 ? all[everyBurst - 1] + 10000 - time : 0,
      all.length >= everyMinute ? all[everyMinute - 1] + 60000 - time : 0,
    );
    if (waitAll > 0) fail(429, `Too many messages. Try again in ${waitWords(waitAll)}.`, { retryAfter: Math.ceil(waitAll / 1000) });
  }
  /// Refuses a message sent too soon in a slow-mode channel. The words say how long is left, so apps from before slow
  /// mode (which only show the error) still make sense of it.
  function notTooSoon(channel, group, userId) {
    checkSendRate(channel.id, userId);
    const left = slowModeLeft(channel, group, userId);
    if (left > 0) fail(429, `Slow mode: you can send another message in ${waitWords(left)}.`);
  }
  /// Refuses words that have one of the server's blocked words (Server settings → Word filter), or, with its
  /// profanity filter on, swearing or a slur from the built-in list. It applies to
  /// everyone, moderators and the owner too: it's the server's rule, the same for all, and a moderator can still word
  /// a warning without the word itself. Encrypted messages are only in DMs and group chats, which have no filter.
  /// The refusal doesn't repeat the word. It may also count as a strike against them (a warning, a mute or a kick: see
  /// the server's word filter settings), which the refusal says.
  function allowedWords(group, words, enc, userId, channelId) {
    if (group.kind !== 'server' || enc || !words) return;
    const s = q.blockedWords.get(group.id);
    const list = String(s?.blocked_words ?? '').split('\n').filter(Boolean);
    if (hasBlockedWord(words, list) || (s?.profanity_filter && hasProfanity(words))) {
      const more = onBlockedWord(group, userId, channelId);
      fail(400, more ? `${BLOCKED_TEXT} ${more}` : BLOCKED_TEXT);
    }
  }
  /// Refuses a message with a link from someone whose role can't send links (Server settings → Roles). Returns whether
  /// their links show no card (a role with "No link previews"), to keep with the message.
  function allowedLinks(group, userId, words, enc) {
    if (group.kind !== 'server' || enc) return false;
    const limits = linkLimits(group, userId);
    if (limits.noLinks && hasLink(words)) fail(403, 'Your role doesn’t let you send links in this server.');
    return limits.noEmbeds;
  }
  /// Links only: a server channel where every message has to have a link in it (pictures, files and polls without one
  /// are refused too). Those who can manage messages or channels can still write anything there, to explain the
  /// channel or answer.
  const linksOnly = (channel, group) => group.kind === 'server' && channel.links_only === 1;
  const linksOnlyExempt = (group, userId) => can(group, userId, 'manage_messages') || can(group, userId, 'manage_channels');
  function onlyLinks(channel, group, userId, words) {
    if (!linksOnly(channel, group) || linksOnlyExempt(group, userId) || hasLink(words)) return;
    fail(400, `#${channel.name} is for links only: put a link in your message.`);
  }

  // ---------- Shapes sent to the app ----------
  const pictureShape = id => pictureDetails(q.pictureInfo.get(id));
  const pictureDetails = p => {
    return p ? { id: p.id, width: p.width, height: p.height, ...(p.enc && { enc: p.enc }), ...(p.has_poster && { poster: true }) }
      : undefined;
  };
  // The error for an upload that's too big, as the server's other errors are.
  const tooBig = message => {
    try {
      fail(413, message);
    } catch (error) {
      return error;
    }
  };
  const isVideo = pictureId => q.isVideo.get(pictureId)?.video === 1;
  // A message's picture or video: as `picture`, or as `video` (so apps from before videos don't try to show one as a
  // picture).
  // Files and voice messages go as `file` and `voice`, which apps from before them don't know.
  const attachment = pictureId => {
    const kind = attachmentKind(pictureId);
    if (kind) {
      const p = q.attachmentInfo.get(pictureId);
      return { [kind]: kind === 'file' ? fileShape(p) : voiceShape(p) };
    }
    return { [isVideo(pictureId) ? 'video' : 'picture']: pictureShape(pictureId) };
  };
  // A file or voice message ('file' or 'voice'); undefined for a picture or video.
  const attachmentKind = pictureId => q.attachmentKind.get(pictureId)?.kind ?? undefined;
  // A message's other pictures and videos, after its first (see more_pictures in db.mjs).
  const morePictures = row => {
    try {
      const ids = JSON.parse(row.more_pictures ?? '[]');
      return Array.isArray(ids) ? ids.filter(id => typeof id === 'string') : [];
    } catch {
      return [];
    }
  };
  function albumItems(row) {
    const items = [];
    for (const id of morePictures(row)) {
      const p = q.pictureInfo.get(id);
      if (p) items.push({ [p.video === 1 ? 'video' : 'picture']: pictureDetails(p) });
    }
    return items;
  }
  // Deletes a message's pictures, files and videos (all of them).
  const dropPicturesOf = row => {
    for (const id of [row.picture_id, ...morePictures(row)]) if (id) q.dropPicture.run(id);
  };
  // A file as the app shows it: its name and type (in an encrypted chat the name is scrambled and the type left out:
  // the app works it out from the name), and its size. A picture sent as a file also has its width and height, when
  // the app that sent it said (1 x 1: it didn't), so the chat can show it. A voice message: its length (ms) and
  // loudness bars.
  const fileShape = p => ({ id: p.id, name: p.name ?? 'file', size: p.size,
    ...(p.enc ? { enc: p.enc } : { type: p.type }),
    ...((p.width > 1 || p.height > 1) && { width: p.width, height: p.height }) });
  const voiceShape = p => ({ id: p.id, duration: p.duration ?? 0,
    ...(p.wave && { wave: p.wave }), ...(p.enc && { enc: p.enc }) });
  // A message that is only a picture reads "Photo" where there's no room to show it ("Video" for a video, "File" or
  // "Voice message").
  const kindPreview = { file: '📎 File', voice: '🎤 Voice message' };
  const isGif = pictureId => q.pictureMime.get(pictureId)?.type === 'image/gif';
  const preview = row => row.text || (row.picture_id
    ? (morePictures(row).length ? `📷 ${morePictures(row).length + 1} photos`
      : kindPreview[attachmentKind(row.picture_id)]
        ?? (isVideo(row.picture_id) ? '🎬 Video' : isGif(row.picture_id) ? '📷 GIF' : '📷 Photo')) : '');
  // What a new message sends, for its notification when it has no words to show (or they're encrypted): "📷 Sent an
  // image", "🎬 Sent a video", "📷 Sent a GIF" (an uploaded GIF, or only a GIF's link), "📷 Sent 3 images", a file or a
  // voice message; null for one that's only words.
  const sentNote = (picture, more, words, enc) => {
    if (!picture) return !enc && isLoneGifLink(words) ? '📷 Sent a GIF' : null;
    const kind = attachmentKind(picture.id);
    if (kind === 'voice') return '🎤 Sent a voice message';
    if (kind === 'file') return '📎 Sent a file';
    const all = [picture, ...more];
    if (all.length > 1) {
      const videos = all.filter(p => p.video).length;
      return videos === all.length ? `🎬 Sent ${all.length} videos`
        : videos ? `📷 Sent ${all.length} images and videos` : `📷 Sent ${all.length} images`;
    }
    if (picture.video) return '🎬 Sent a video';
    return !picture.enc && isGif(picture.id) ? '📷 Sent a GIF' : '📷 Sent an image';
  };
  // What apps from before files and voice messages show for one sent without words (they can't show the file).
  const durationText = ms => `${Math.floor(ms / 60e3)}:${String(Math.floor(ms / 1e3) % 60).padStart(2, '0')}`;
  const sizeText = bytes => bytes < 1024 * 1024
    ? `${Math.max(1, Math.round(bytes / 1024))} KB` : `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  const fallbackText = pictureId => {
    const p = q.attachmentInfo.get(pictureId);
    return p.kind === 'file' ? `📎 ${p.name} (${sizeText(p.size)}). Update Destinova to download it.`
      : `🎤 Voice message (${durationText(p.duration ?? 0)}). Update Destinova to play it.`;
  };
  // An encrypted message's words: for apps that can open them, the scrambled words and the key version (the app
  // makes its own preview); for older apps, a note to update.
  const words = (row, encrypted, max) => {
    if (!row.enc) return { text: max === 120 ? notificationPreview(preview(row)) : preview(row).slice(0, max) };
    if (!encrypted) return { text: LOCKED_TEXT };
    return { text: '', cipher: row.text, enc: row.enc,
      ...(row.picture_id && ({ file: { hasFile: true }, voice: { hasVoice: true } }[attachmentKind(row.picture_id)]
        ?? (isVideo(row.picture_id) ? { hasVideo: true } : { hasPicture: true }))) };
  };
  // A reply to a message the viewer can't see (its writer is blocked, or they deleted it for themselves) doesn't quote it.
  const replyPreview = (row, viewerId, encrypted) => {
    if (row.deleted) return { id: row.id, username: row.username, deleted: true };
    if (row.quote_hidden) {
      return { id: row.id, seq: row.seq, userId: row.user_id, username: row.username, text: HIDDEN_TEXT, hidden: true, mine: row.user_id === viewerId };
    }
    return { id: row.id, seq: row.seq, userId: row.user_id, username: row.username, ...words(row, encrypted, 200), mine: row.user_id === viewerId };
  };
  function shape(rows, viewerId, encrypted = false) {
    if (!rows.length) return [];
    const ids = JSON.stringify(rows.map(row => row.id));
    const reactions = new Map();
    for (const r of q.reactionsOn.iterate(ids)) {
      const list = reactions.get(r.message_id) ?? [];
      let group = list.find(g => g.emoji === r.emoji);
      if (!group) list.push(group = { emoji: r.emoji, users: [], mine: false });
      group.users.push(r.username);
      if (r.user_id === viewerId) group.mine = true;
      reactions.set(r.message_id, list);
    }
    const polls = pollsOf(rows.some(row => row.deleted)
      ? JSON.stringify(rows.filter(row => !row.deleted).map(row => row.id)) : ids, viewerId);
    // Ones that pinged you through a role they @mention, or @everyone / @here (apps highlight them like an @you).
    const pinged = new Set(q.pingsOf.all(viewerId, ids).map(r => r.message_id));
    const quotes = new Map();
    for (const row of rows) {
      if (row.reply_to && !row.kind) quotes.set(row.reply_to, null);
    }
    if (quotes.size) {
      for (const row of q.quotes.iterate({ me: viewerId, ids: JSON.stringify([...quotes.keys()]) })) {
        quotes.set(row.id, replyPreview(row, viewerId, encrypted));
      }
    }
    return rows.map(row => ({
      id: row.id, seq: row.seq, userId: row.user_id, username: row.username, mine: row.user_id === viewerId,
      ...(row.user_id === viewerId && row.send_tag && { sendTag: row.send_tag }),
      text: row.deleted ? '' : row.text, at: row.created_at,
      ...(row.enc && !row.deleted && (encrypted ? { text: '', cipher: row.text, enc: row.enc } : { text: LOCKED_TEXT })),
      // A file or voice message without words: words for apps from before them, marked so newer apps leave them out.
      ...(!row.enc && !row.deleted && !row.text && row.picture_id && attachmentKind(row.picture_id)
        && { text: fallbackText(row.picture_id), textIsFallback: true }),
      ...(row.edited_at && { editedAt: row.edited_at }),
      ...(row.deleted && { deleted: true }),
      ...(row.reply_to && !row.kind && { replyTo: quotes.get(row.reply_to) ?? { deleted: true } }),
      // A notice about a message (a pin): that message's id, to go to it.
      ...(row.reply_to && row.kind && { aboutId: row.reply_to }),
      ...(row.picture_id && !row.deleted && (encrypted || !row.enc) && attachment(row.picture_id)),
      // The rest of an album, each as { picture } or { video } (apps from before albums show only the first).
      ...(row.more_pictures && !row.deleted && (encrypted || !row.enc) && {
        more: albumItems(row),
      }),
      reactions: row.deleted ? [] : reactions.get(row.id) ?? [],
      ...(row.kind && { kind: row.kind }),
      ...(row.forwarded && !row.deleted && { forwarded: true }),
      ...(row.story_id && !row.deleted && { storyId: row.story_id }),
      ...(row.reply_to && row.no_reply_ping && !row.kind && { replyPing: false }),
      // Sent by someone whose role has "No link previews": apps show its links without cards.
      ...(row.no_embeds && !row.deleted && { noEmbeds: true }),
      ...(row.pinned_at && !row.deleted && { pinned: true }),
      ...(polls.has(row.id) && { poll: polls.get(row.id) }),
      ...(pinged.has(row.id) && !row.deleted && { pingedMe: true }),
    }));
  }

  // The words of a message being sent or edited: plain `text`, or (DMs and group chats) `cipher` with the key
  // version `enc` it was scrambled with.
  function messageWords(req, group) {
    if (req.body.cipher == null) {
      const words = String(req.body.text ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '').trim();
      if (words.length > MAX_TEXT) fail(400, `Messages can be up to ${MAX_TEXT} characters.`);
      return { words, enc: null };
    }
    return { words: isCipher(req.body.cipher) ? req.body.cipher : fail(400, 'That encrypted message isn’t valid.'), enc: encVersion(req.body.enc, group) };
  }
  function encVersion(value, group) {
    const enc = Number(value);
    if (group.kind === 'server' || !Number.isInteger(enc) || enc < 1 || !keyVersion(group.id, enc)) fail(400, 'That conversation’s key has changed. Try again.');
    return enc;
  }

  // ---------- Who can see and write in a server's channel ----------
  // A channel can be for some roles only (view_roles), and writing in it for some roles only (send_roles). The owner,
  // admins and whoever can manage channels always can, so nobody can lock out the people who set it.
  // Its type (kind) limits it further: an announcement channel only takes messages from those who can manage messages,
  // a rules channel only from those who can manage channels, and an audit log only from the server itself (what
  // moderators do); it's seen by moderators, and by the roles it's opened to.
  const roleList = value => (value == null ? null : String(value).split(',').filter(Boolean));
  const MODERATOR_PERMISSIONS = ['manage_server', 'manage_roles', 'manage_channels', 'manage_messages', 'kick', 'ban', 'mute', 'disconnect'];
  function prepareVisibility(snapshot, group, userId, grants, place) {
    if (place.category_id) {
      const categories = snapshot.categories ??= new Map();
      if (!categories.has(place.category_id)) categories.set(place.category_id, roleList(place.category_roles));
    }
    if (snapshot.manager !== undefined) return;
    const mine = grants.get(group.id);
    snapshot.roles = mine?.roles ?? new Set();
    snapshot.manager = group.owner_id === userId || Boolean(mine?.perms.has('admin') || mine?.perms.has('manage_channels'));
    snapshot.moderator = snapshot.manager || MODERATOR_PERMISSIONS.some(p => mine?.perms.has(p));
  }
  // Snapshots only live for one viewer, one group and one synchronous listing.
  function categoryView(id, snapshot) {
    if (!id) return null;
    const categories = snapshot.categories ??= new Map();
    if (!categories.has(id)) categories.set(id, roleList(q.categoryRoles.get(id)?.view_roles));
    return categories.get(id);
  }
  function hasRole(list, group, userId, snapshot) {
    if (!list.length) return false;
    const mine = snapshot.roles ??= new Set(q.myRoles.all(group.id, userId).map(r => r.role_id));
    return list.some(id => mine.has(id));
  }
  // A channel in a private category is only for that category's roles as well (both have to let you in).
  function seesChannel(channel, group, userId, snapshot) {
    if (group.kind !== 'server') return true;
    const limited = comLimited(group.id, userId);
    if (channel.kind === 'combos' && !combos.enabled(group.id)) return false;
    if (channel.kind === 'com-update') return limited || group.owner_id === userId;
    if (limited) return false;
    if (channel.kind === 'com-log') return comStaff(userId);
    if (channel.kind === 'com-chat-match' || channel.kind === 'com-chat-party' || channel.kind === 'com-report') return canJoinTeam(channel, userId);
    if (channel.kind !== 'audit' && channel.view_roles == null && !channel.category_id) return true;
    const viewRoles = roleList(channel.view_roles);
    const manager = snapshot.manager ??= can(group, userId, 'manage_channels');
    const has = list => hasRole(list, group, userId, snapshot);
    const categoryRoles = manager ? null : categoryView(channel.category_id, snapshot);
    const inCategory = manager || !categoryRoles || has(categoryRoles);
    if (channel.kind === 'audit') {
      if (!inCategory) return false;
      const moderator = snapshot.moderator ??= manager || MODERATOR_PERMISSIONS.some(p => can(group, userId, p));
      return moderator || Boolean(viewRoles && has(viewRoles));
    }
    return manager || (inCategory && (!viewRoles || has(viewRoles)));
  }
  function access(channel, group, userId, snapshot = {}) {
    if (group.kind !== 'server') return { view: true, send: true };
    const view = seesChannel(channel, group, userId, snapshot);
    if (channel.kind === 'com-update') return { view, send: view && group.owner_id === userId };
    if (!view || channel.kind === 'audit') return { view, send: false };
    const manager = snapshot.manager ??= can(group, userId, 'manage_channels');
    const sendRoles = roleList(channel.send_roles);
    let send = manager || !sendRoles || hasRole(sendRoles, group, userId, snapshot);
    if (channel.kind === 'announcement' || channel.kind === 'updates') send &&= manager || can(group, userId, 'manage_messages');
    if (channel.kind === 'rules') send &&= manager;
    if (send && !manager && (snapshot.onboarding ??= Boolean(q.onboarding.get(group.id, userId)))) send = false;
    return { view, send };
  }
  /// Whether someone can see a server's voice room or category ([place]: its row, with view_roles and, for a room,
  /// category_id): everyone unless it's private (view_roles) or in a private category; then only those roles. The owner,
  /// admins and whoever can manage channels always can.
  function seesPlace(place, group, userId, snapshot = {}) {
    if (comLimited(group.id, userId)) return false;
    // Match rosters take precedence even over channel management permissions.
    if (comRoom(place)) return canJoinTeam(place, userId);
    if (!place || group.kind !== 'server' || (snapshot.manager ??= can(group, userId, 'manage_channels'))) return true;
    const own = roleList(place.view_roles);
    const category = categoryView(place.category_id, snapshot);
    return (!own || hasRole(own, group, userId, snapshot)) && (!category || hasRole(category, group, userId, snapshot));
  }
  /// Whether someone can join a server's voice room: they see it, and it's open to everyone who sees it (join_roles
  /// null) or they have one of its join roles. The owner, admins and whoever can manage channels always can.
  function joinsRoom(room, group, userId, snapshot = {}) {
    if (!seesPlace(room, group, userId, snapshot)) return false;
    if (!room || group.kind !== 'server' || snapshot.manager) return true;
    const join = roleList(room.join_roles);
    return !join || hasRole(join, group, userId, snapshot);
  }
  /// Role ids for a place's view_roles from a request's value: null (everyone) or a list of the server's roles
  /// (others dropped; an empty list leaves only those who can manage channels).
  function viewRolesIn(groupId, value) {
    if (value == null) return null;
    if (!Array.isArray(value)) fail(400, 'Choose roles.');
    const roles = new Set(q.roleIds.all(groupId).map(r => r.id));
    return [...new Set(value.map(String).filter(id => roles.has(id)))].join(',');
  }
  /// For those who can manage channels: the roles a place is private to (only ones that still exist), or null.
  function viewRolesOf(place, groupId, column = 'view_roles') {
    const list = roleList(place[column]);
    if (!list) return null;
    const roles = new Set(q.roleIds.all(groupId).map(r => r.id));
    return list.filter(id => roles.has(id));
  }
  const CHANNEL_KINDS = ['text', 'announcement', 'rules', 'audit', 'tickets', 'updates', 'guess', 'combos'];
  // Channels that hold something else than messages (tickets, guess-the-rank clips).
  // COM kinds can only be provisioned by the test server, never created or imported by clients.
  const comViews = ['com', 'com-ranks', 'com-history', 'com-ticket', 'com-log'];
  const comKinds = [...comViews, 'com-report', 'com-chat-match', 'com-chat-party', ...['global', 'eu', 'na', 'sa', 'tr', 'asia'].map(region => 'com-chat-' + region)];
  const NO_MESSAGES = { combos: 'is a combo library', ...Object.fromEntries(comViews.map(kind => [kind, 'is for matchmaking'])), 'com-ticket': 'is for opening reports', tickets: 'takes tickets, not messages: open a ticket instead', guess: 'takes clips to guess, not messages: post a clip instead' };
  const kindOf = channel => (comKinds.includes(channel.kind) || CHANNEL_KINDS.includes(channel.kind) ? channel.kind : 'text');

  /// Writes [words] (what a moderator did, e.g. "banned ann") into each of the server's audit log channels, as
  /// [actorId]'s line.
  // What a deleted message said, for the audit log: “its words” (cut short) and whether it had a picture.
  function quoteOf(message) {
    const words = message.enc ? '' : String(message.text ?? '').replace(/\s+/g, ' ').trim();
    const cut = words.length > 150 ? `${words.slice(0, 150)}…` : words;
    const kind = message.picture_id && attachmentKind(message.picture_id);
    const what = kind === 'voice' ? 'voice message' : kind || (message.picture_id && isVideo(message.picture_id) ? 'video' : 'picture');
    return `${cut ? `: “${cut}”` : ''}${message.picture_id ? (cut ? ` (with a ${what})` : ` (a ${what})`) : ''}`;
  }
  // A line in each of the server's audit logs. With `picture`: a copy of that picture goes with it (kept there after
  // the original is deleted).
  const copyPicture = db.prepare(`INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, attached)
    SELECT ?, ?, user_id, image, type, width, height, created_at, 1 FROM pictures WHERE id = ? AND enc IS NULL AND video = 0 AND kind IS NULL`);
  function audit(groupId, actorId, words, { picture = null } = {}) {
    for (const { id } of q.auditChannels.all(groupId)) {
      const copy = picture ? randomUUID() : null;
      const copied = copy && copyPicture.run(copy, id, picture).changes > 0;
      postNotice(id, actorId, 'audit', words, { picture: copied ? copy : null });
    }
  }
  // The channels of a server you can see (in their order).
  function visibleChannels(groupId, userId) {
    const group = q.group.get(groupId);
    const snapshot = {};
    return q.channels.all(groupId).filter(c => !group || seesChannel(c, group, userId, snapshot));
  }
  // Lists needing a set of channels across servers do not need channel order.
  // Each group has separate grants, valid until this synchronous pass ends.
  function visibleChannelSets(ids, userId) {
    const visible = new Map();
    if (!ids.length) return visible;
    const snapshots = new Map();
    const encodedIds = JSON.stringify(ids);
    let grants;
    for (const c of q.listChannels.iterate(encodedIds)) {
      const id = c.group_id;
      if (!snapshots.has(id)) {
        snapshots.set(id, { group: { id, owner_id: c.owner_id, kind: c.group_kind } });
        visible.set(id, []);
      }
      const snapshot = snapshots.get(id);
      if (listGrants && (c.view_roles != null || c.category_id || c.kind === 'audit')) {
        grants ??= listGrants(encodedIds, userId);
        prepareVisibility(snapshot, snapshot.group, userId, grants, c);
      }
      if (seesChannel(c, snapshot.group, userId, snapshot)) visible.get(id).push(c);
    }
    return visible;
  }

  // A channel you can see ({ send: true }: and write in), with its group.
  function channelFor(req, id = req.params.channelId, { send = false } = {}) {
    const channel = q.channel.get(id);
    if (!channel) fail(404, 'That channel was not found.');
    const group = memberGroup(req, channel.group_id);
    const allowed = access(channel, group, req.user.id);
    if (!allowed.view) fail(404, 'That channel was not found.');
    if (send && !allowed.send) {
      if (q.onboarding.get(group.id, req.user.id)) fail(403, `Finish joining ${group.name} first: read its welcome and rules.`);
      fail(403, `You can’t send messages in #${channel.name}.`);
    }
    return { channel, group };
  }
  function messageFor(req) {
    const message = q.message.get(req.params.messageId);
    if (!message) fail(404, 'That message is gone.');
    const { channel, group } = channelFor(req, message.channel_id);
    return { message, channel, group };
  }
  // Channel names like Discord's: lower case, with dashes instead of spaces.
  const channelName = value => text(value, { max: 32, name: 'Channel name' }).toLowerCase().replace(/[\s#]+/g, '-').replace(/^-+|-+$/g, '') || fail(400, 'Choose a channel name.');

  // Who a new server message pings: those it @names and whoever it replies to (unless `replyTo` is null because the
  // reply's ping is off), if they can see the channel.
  // With `tagged`, the ones it @names (or tags through a role) are added to that set; the rest only get a reply.
  function pingedBy(channel, group, senderId, words, replyTo, extra = [], tagged = null) {
    // Role recipients were already checked for view access synchronously.
    const alreadyVisible = extra.length ? new Set(extra) : null;
    const ids = new Set(extra);
    for (const id of extra) tagged?.add(id);
    if (replyTo) {
      const original = q.message.get(replyTo);
      // Not someone who has left (or was kicked) since: a public channel's words are for its members.
      if (original && q.isMember.get(group.id, original.user_id)) ids.add(original.user_id);
    }
    // With and without dots at the end: they may end the sentence, or the name.
    const named = new Set([...String(words ?? '').matchAll(/(?<![\w@])@([A-Za-z0-9_.]+)/g)]
      .flatMap(m => [m[1], m[1].replace(/\.+$/, '')]).filter(Boolean).map(name => name.toLowerCase()));
    if (named.size) {
      for (const m of q.memberNames.all(JSON.stringify([...named]), group.id)) {
        if (named.has(shownName(m.username).toLowerCase())) { ids.add(m.id); tagged?.add(m.id); }
      }
    }
    ids.delete(senderId);
    // Someone who blocked the sender isn't pinged by them (their messages are hidden from them anyway).
    return [...ids].filter(id => (alreadyVisible?.has(id) || access(channel, group, id).view) && !q.blocked.get(id, senderId));
  }

  function notifyServerMessage(group, channel, sender, id, words, replyTo, roleTagged, media = null) {
    const tagged = new Set();
    const pinged = pingedBy(channel, group, sender.id, words, replyTo, roleTagged, tagged);
    onPing(pinged);
    if (pinged.length) onMessage({ group, channel, messageId: id, sender, words, enc: null, media, pinged, tagged });
  }

  // A normal, editable message. Scheduling it doesn't mark the owner's chat as read,
  // clear their typing indicator or earn XP. Notify readers only after the commit.
  function postCreatorAlert(channelId, user, text) {
    const { channel, group } = channelFor({ user }, channelId, { send: true });
    if (group.kind !== 'server' || group.owner_id !== user.id || !['text', 'announcement'].includes(kindOf(channel))) {
      fail(403, 'Only the server’s owner can do that.');
    }
    mayWriteIn(group, user.id);
    notTooSoon(channel, group, user.id);
    const { words } = messageWords({ body: { text } }, group);
    allowedWords(group, words, null, user.id, channel.id);
    onlyLinks(channel, group, user.id, words);
    const noEmbeds = allowedLinks(group, user.id, words, null);
    const roleTagged = rolePings(group, user, words).filter(uid => uid !== user.id && access(channel, group, uid).view);
    const id = randomUUID();
    outbound.alert(user, group, channel, words, () => {
      q.insertMessage.run(id, channel.id, user.id, words, null, now(), null, null, 0, 0, null);
      if (noEmbeds) q.setNoEmbeds.run(1, id);
      for (const uid of roleTagged) q.notePing.run(id, uid);
    });
    return () => {
      bump(channel.id);
      notifyServerMessage(group, channel, user, id, words, null, roleTagged);
    };
  }

  // ---------- What the group page shows ----------
  // In a server, a new message only lights its channel up; one that @mentions you or replies to you is counted, like
  // a notification. (In DMs and group chats every message is for you, so the unread count is shown.)
  // With `tags`, also how many of them @name you (the rest only reply to you), for the app's notification choices,
  // and in `tags.latest` the newest of them (who sent it and its words, for the notification).
  function mentionCounts(groupId, userId, visible, tags = null, viewerInfo = {}) {
    const username = viewerInfo.username ??= shownName(q.usernameOf.get(userId)?.username);
    const counts = new Map();
    if (!username) return counts;
    const named = viewerInfo.named ??= namesYou(username);
    for (const row of mentionsFor.of(userId, groupId, username, named)) {
      if (!visible.has(row.channelId)) continue;
      if (row.reply || row.tagged) {
        counts.set(row.channelId, (counts.get(row.channelId) ?? 0) + 1);
        const newest = tags && !tags.latest && mentionsFor.message(row.seq);
        if (newest?.username) {
          tags.latest = { channelId: row.channelId, messageId: newest.id, username: newest.username, channel: newest.channel, text: notificationPreview(newest.text ?? '') };
        }
      }
      if (row.tagged && tags) tags.n++;
    }
    return counts;
  }
  // Whether some words @name [username] (and not someone whose name only starts the same).
  const namesYou = username => new RegExp(`(?<![\\w@])@${username.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?![A-Za-z0-9_]|\\.[A-Za-z0-9_])`, 'i');

  // ---------- Inbox: the messages that tagged you ----------
  // Across all your servers (or one: ?groupId=), newest first, read or not, sent since you joined: those that @name you, ping you through a
  // role or @everyone / @here, or reply to you, in channels you can see. ?beforeSeq= gets the next page. Each says
  // its server and channel, whether you've read it yet (`unread`), and why it's here (`reason`: 'mention' or 'reply').
  const INBOX_PAGE = 30;
  // Looked for from the newest message back, this many of the site's messages at a time (then more), letting other
  // requests go first in between: reading all there ever were at once held everyone up.
  const INBOX_STEP = 4096;
  const INBOX_MOST = 16_384;
  const INBOX_BATCH = 300; // at most this many that might be for you
  const inboxGroups = db.prepare(`SELECT g.id, g.name FROM groups g JOIN members m ON m.group_id = g.id
    WHERE m.user_id = ? AND g.kind = 'server' ORDER BY m.joined_at`);
  const inboxQuery = (columns, from, which) => db.prepare(`SELECT ${columns}, CASE WHEN m.no_reply_ping = 0 THEN r.user_id END AS reply_user,
      EXISTS (SELECT 1 FROM message_pings p WHERE p.message_id = m.id AND p.user_id = @me) AS role_ping
    FROM ${from} JOIN users u ON u.id = m.user_id LEFT JOIN messages r ON r.id = m.reply_to
    WHERE (instr(m.text, '@') > 0 OR m.reply_to IS NOT NULL OR m.edited_at IS NOT NULL)
      AND m.channel_id IN (SELECT value FROM json_each(@channels)) AND ${which} AND m.user_id != @me
      AND m.deleted = 0 AND m.enc IS NULL AND m.kind IS NULL
      AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
      AND ((r.user_id = @me AND m.no_reply_ping = 0) OR m.text LIKE '%@' || @name || '%' OR role_ping)
      -- Only since you joined that server: tags from before (or from an earlier time you were in it) aren't for you now.
      AND m.created_at >= (SELECT mb.joined_at FROM members mb JOIN channels ch ON ch.group_id = mb.group_id
        WHERE ch.id = m.channel_id AND mb.user_id = @me)
      AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
      AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id)
    ORDER BY m.seq DESC LIMIT ${INBOX_BATCH}`);
  const inboxFind = inboxQuery('m.seq, m.text', 'messages m INDEXED BY messages_by_mention', 'm.seq >= @from AND m.seq < @before');
  const inboxRows = inboxQuery(`m.*, u.username,
      m.seq > COALESCE((SELECT seq FROM channel_reads cr WHERE cr.channel_id = m.channel_id AND cr.user_id = @me), 0) AS is_unread`,
    'json_each(@seqs) j CROSS JOIN messages m ON m.seq = j.value', 'TRUE');
  const inboxNewest = db.prepare('SELECT MAX(seq) AS seq FROM messages');
  const inboxSession = db.prepare('SELECT 1 FROM sessions WHERE token_hash = ? AND user_id = ?');
  async function inbox(req, res) {
    const me = req.user.id;
    // The channels you can see now, in all your servers or the one asked for.
    const channelsNow = () => {
      let groups = inboxGroups.all(me);
      if (req.query.groupId) {
        groups = groups.filter(g => g.id === String(req.query.groupId));
        if (!groups.length) fail(404, 'That server was not found.');
      }
      const channels = new Map();
      const visible = visibleChannelSets(groups.map(g => g.id), me);
      for (const g of groups) for (const c of visible.get(g.id) ?? []) channels.set(c.id, { channel: c, group: g });
      return channels;
    };
    let channels = channelsNow();
    let ids = JSON.stringify([...channels.keys()]);
    const who = { me, name: shownName(q.usernameOf.get(me)?.username) };
    const named = namesYou(who.name);
    // The query's words only might tag you: checked exactly here.
    const reasonOf = row => named.test(row.text) || row.role_ping === 1 ? 'mention' : row.reply_user === me ? 'reply' : null;
    const found = []; // their numbers, newest first: one more than a page, or all there are
    let before = channels.size ? Math.min(Number(req.query.beforeSeq) || Infinity, (inboxNewest.get().seq ?? 0) + 1) : 0;
    for (let step = INBOX_STEP; before > 0; step = Math.min(step * 2, INBOX_MOST)) {
      const from = before - step;
      const rows = inboxFind.all({ ...who, channels: ids, from, before });
      for (const row of rows) if (reasonOf(row)) found.push(row.seq);
      if (found.length > INBOX_PAGE) break;
      before = rows.length < INBOX_BATCH ? from : rows.at(-1).seq;
      await yieldToLoop();
      if (res.destroyed) return;
    }
    // Meanwhile you may have signed out or left, or a message was deleted: this page's are read as they are now.
    if (!inboxSession.get(req.tokenHash, me)) fail(401, 'Please sign in again.');
    channels = channelsNow();
    ids = JSON.stringify([...channels.keys()]);
    const seqs = found.slice(0, INBOX_PAGE);
    const page = inboxRows.all({ ...who, channels: ids, seqs: JSON.stringify(seqs) }).filter(reasonOf);
    const shaped = shape(page, me, readsEncrypted(req));
    const more = found.length > INBOX_PAGE;
    return {
      messages: shaped.map((m, i) => {
        const { channel, group } = channels.get(page[i].channel_id);
        return { ...m, channelId: channel.id, channelName: channel.name, groupId: group.id, groupName: group.name,
          reason: reasonOf(page[i]), ...(page[i].is_unread === 1 && { unread: true }) };
      }),
      more,
      ...(more && { nextBeforeSeq: seqs.at(-1) }),
    };
  }
  // A server's channels as you see them: only those you can see, whether you can write in them, and (for those who
  // can manage channels) which roles they're limited to. [cap]: how far to count what's unread in each.
  function channelsFor(groupId, userId, cap) {
    const group = q.group.get(groupId);
    const snapshot = {};
    const send = new Map();
    const channels = q.channels.all(groupId).filter(c => {
      const allowed = group ? access(c, group, userId, snapshot) : { view: true, send: true };
      if (allowed.view) send.set(c.id, allowed.send);
      return allowed.view;
    });
    const visible = new Set(send.keys());
    const counts = new Map(unreadCounts(groupId, userId, cap).map(row => [row.id, row.n]));
    const mentions = mentionCounts(groupId, userId, visible);
    const managing = group?.kind === 'server' && snapshot.manager;
    const roles = managing ? new Set(q.roleIds.all(groupId).map(r => r.id)) : null;
    const existing = list => list && list.filter(id => roles.has(id));
    const follows = new Map(channels.some(c => c.kind === 'updates')
      ? q.follows.all(userId, groupId).map(f => [f.channel_id, Boolean(f.follow)]) : []);
    const exempt = group?.kind === 'server' && slowModeExempt(group, userId);
    return channels.map(c => ({
      // An updates channel: whether you get a notification for each update (null: not asked yet).
      id: c.id, name: c.name, kind: kindOf(c), unread: counts.get(c.id) ?? 0, mentions: mentions.get(c.id) ?? 0,
      position: c.position ?? 0, ...(c.category_id && { categoryId: c.category_id }),
      canSend: send.get(c.id),
      ...(c.kind === 'updates' && { follow: follows.get(c.id) ?? null }),
      ...(managing && { viewRoles: existing(roleList(c.view_roles)), sendRoles: existing(roleList(c.send_roles)) }),
      // Slow mode (seconds between messages), and whether it leaves you out.
      ...(group?.kind === 'server' && slowModeOf(c) && { slowMode: slowModeOf(c), ...(exempt && { slowModeExempt: true }) }),
      // Links only, and whether it leaves you out.
      ...(group && linksOnly(c, group) && { linksOnly: true, ...(linksOnlyExempt(group, userId) && { linksOnlyExempt: true }) }),
    }));
  }
  // Each channel's unread count. In a private tickets channel others' tickets are only new to those who look after
  // its tickets (the rest can't see them).
  function unreadCounts(groupId, userId, cap = 100, rows = q.unread.all({ me: userId, group: groupId, cap })) {
    if (!rows.some(row => row.kind === 'tickets' && row.n > 0 && ticketSettings(row).private)) return rows;
    const group = q.group.get(groupId);
    return rows.map(row => (row.kind === 'tickets' && row.n > 0 && ticketSettings(row).private
      && !(group && managesTickets(group, userId, row)) ? { ...row, n: 0 } : row));
  }
  // For the server list: whether anything is new, and how many messages are for you.
  function serverBadges(groupIds, userId) {
    // Read each channel once. Keep only candidates and run the same viewer,
    // role and ticket checks as a single-server refresh, after the voice wait.
    const byGroup = new Map();
    for (const row of q.badges.iterate({ groups: JSON.stringify(groupIds), me: userId, cap: 1 })) {
      if (!row.n) continue;
      if (!byGroup.has(row.group_id)) byGroup.set(row.group_id, []);
      byGroup.get(row.group_id).push(row);
    }
    // Load only servers with unread candidates. Include every channel there
    // because mentions and followed updates use the complete visibility set.
    const visible = visibleChannelSets([...byGroup.keys()], userId);
    const viewerInfo = {};
    return new Map(groupIds.map(id => [id, unreadOf(id, userId, byGroup.get(id) ?? [], viewerInfo, visible.get(id))]));
  }
  function unreadOf(groupId, userId, rows, viewerInfo, listedChannels) {
    // A server badge only needs one qualifying row per channel. If all
    // are read, no role or category lookup can change the answer.
    const candidates = unreadCounts(groupId, userId, 1, rows).filter(row => row.n > 0);
    if (!candidates.length) return { unread: false, mentions: 0, tags: 0 };
    const channels = listedChannels ?? visibleChannels(groupId, userId);
    const visible = new Set(channels.map(c => c.id));
    const seen = candidates.filter(row => visible.has(row.id));
    // COM's open and match chats are always busy: only your party's lights the server up. Messages for you still count.
    const unread = seen.some(row => !row.kind?.startsWith('com-chat-') || row.kind === 'com-chat-party');
    let mentions = 0;
    const tags = { n: 0 };
    if (seen.length) for (const n of mentionCounts(groupId, userId, visible, tags, viewerInfo).values()) mentions += n;
    // Updates you follow: one per channel however many are unread, so the next notifies only once you've read it.
    const updates = unread && channels.some(c => c.kind === 'updates')
      ? q.newUpdates.all(userId, groupId, userId, userId).filter(c => visible.has(c.id)).length : 0;
    return { unread, mentions, tags: tags.n, ...(updates && { updates }), ...(tags.latest && { latest: tags.latest }) };
  }
  // How many messages are new to them in one channel (up to 100). The caller checks that they can see it.
  const unreadIn = (channelId, userId) => q.unreadIn.get({ channel: channelId, me: userId, cap: 100 })?.n ?? 0;
  const hasUnread = (groupId, userId) => unreadOf(groupId, userId).unread;
  // Marks every channel you can see in a server, DM or group chat read up to its newest message (a tickets channel: its
  // newest ticket). Returns how many channels it moved on.
  function readAllIn(groupId, userId) {
    const at = now();
    let changed = 0;
    for (const c of visibleChannels(groupId, userId)) {
      const newest = c.kind === 'tickets' ? tq.newest.get(c.id).n : c.kind === 'guess' ? gq.newest.get(c.id).n : q.latestSeq.get(c.id).seq ?? 0;
      if (newest > (q.readSeq.get(c.id, userId)?.seq ?? 0)) {
        saveRead(q.markRead, c.id, userId, newest, at);
        bump(c.id, { messages: false });
        changed++;
      }
    }
    return changed;
  }
  const markGroupRead = (groupId, userId) => q.markGroupRead.run({ group: groupId, me: userId, at: now() });
  /// A channel made by importing a server: [name] tidied like any channel name; viewRoles / sendRoles are role ids or null.
  function importChannel(groupId, { name, kind = 'text', viewRoles = null, sendRoles = null, categoryId = null }) {
    let tidy;
    try { tidy = channelName(name); } catch { tidy = 'channel'; }
    const id = randomUUID();
    q.insertChannel.run(id, groupId, tidy, now(), groupId, CHANNEL_KINDS.includes(kind) && kind !== 'text' && kind !== 'combos' ? kind : null);
    if (categoryId) q.setCategory.run(categoryId, id);
    if (viewRoles || sendRoles) q.setAccess.run(viewRoles?.join(',') ?? null, sendRoles?.join(',') ?? null, id);
    return id;
  }
  const addFirstChannel = (groupId, name = 'general', categoryId = null) => {
    const id = randomUUID();
    q.insertChannel.run(id, groupId, name, now(), groupId, null);
    if (categoryId) q.setCategory.run(categoryId, id);
  };
  /// The category [value] names in [groupId] (null for none); fails when it isn't one of the server's.
  const categoryOf = (groupId, value) => {
    if (value == null || value === '') return null;
    if (!q.categoryIn.get(String(value), groupId)) fail(404, 'That category is gone.');
    return String(value);
  };
  const firstChannel = groupId => q.firstChannel.get(groupId)?.id ?? null;
  // DMs and group chats have one text channel. Keep previews per request
  // because both the read cursor and encrypted preview depend on the viewer.
  function inboxPreviews(groupIds, viewerId, encrypted) {
    const previews = new Map();
    if (!groupIds.length) return previews;
    for (const row of q.inbox.iterate({ groups: JSON.stringify(groupIds), me: viewerId, cap: 100 })) {
      const last = row.user_id == null ? null : {
        ...words(row, encrypted, 120), deleted: false, at: row.created_at, username: row.username, mine: row.user_id === viewerId,
        ...(row.kind && { kind: row.kind }),
      };
      previews.set(row.group_id, { channelId: row.channel_id, unread: row.unread, last });
    }
    return previews;
  }

  // ---------- Searching messages ----------
  // `q`: words that must all be in the message (in any order, any case); `from`: whose (a user id, or a name with or
  // without its #tag); `after` / `before`: when (milliseconds, or a date the browser can read), `after` counting from
  // that moment and `before` up to it; `beforeSeq`: the next page, older than that message. Newest first,
  // SEARCH_PAGE at a time.
  // Left out: deleted messages, ones you deleted for yourself, those of people you blocked, and lines the server
  // writes about joining, leaving, calls and levels (the audit log's and updates' lines are kept: they're worth
  // finding). End-to-end encrypted messages can't be searched here (the server can't read them): `encrypted` says some
  // were skipped, and the app searches the ones it has opened itself.
  const SEARCH_PAGE = 50;
  const searchEnd = db.prepare(`SELECT MAX((SELECT MAX(seq) FROM messages WHERE channel_id = c.value AND seq < ?)) AS seq
    FROM json_each(?) c`);
  const likeWord = word => `%${word.replace(/[\\%_]/g, c => `\\${c}`)}%`;
  function searchTime(value, name) {
    if (value == null || value === '') return null;
    const ms = /^\d+$/.test(String(value)) ? Number(value) : Date.parse(String(value));
    return Number.isFinite(ms) ? ms : fail(400, `That ${name} date isn’t valid.`);
  }
  // Keep link recognition consistent with the chat renderer in markdown.dart.
  db.function('message_has_link', { deterministic: true }, text =>
    Number(/https?:\/\/[^\s<>"]+[^\s<>".,;:!?)\]]/i.test(text)));
  function search(req, group, channels) {
    const words = String(req.query.q ?? '').trim().split(/\s+/).filter(Boolean).slice(0, 10).map(w => w.slice(0, 100));
    const from = String(req.query.from ?? '').trim().replace(/^@/, '').slice(0, 64);
    const after = searchTime(req.query.after, 'after');
    const before = searchTime(req.query.before, 'before');
    const has = String(req.query.has ?? '');
    if (has && !['image', 'video', 'file', 'voice', 'link'].includes(has)) fail(400, 'Unknown message filter.');
    if (!words.length && !from && !has) fail(400, 'Type some words to search for, or whose messages.');
    const beforeSeq = Number(req.query.beforeSeq) || Number.MAX_SAFE_INTEGER;
    const ids = JSON.stringify(channels.map(c => c.id));
    // Let SQLite reject nonmatching text before the more expensive per-row
    // visibility checks. The final limit still applies only to visible hits.
    const terms = words.map(() => " AND m.text LIKE ? ESCAPE '\\'").join('');
    const params = [...words.map(likeWord), req.user.id, req.user.id];
    let where = '';
    if (has === 'link') {
      // Avoid calling the JS matcher for every line of plain text.
      where += " AND instr(m.text, '://') > 0 AND message_has_link(m.text)";
    } else if (has === 'file' || has === 'voice') {
      where += ' AND EXISTS (SELECT 1 FROM pictures p WHERE p.id = m.picture_id AND p.kind = ?)';
      params.push(has);
    } else if (has) {
      // Mixed albums qualify for both filters. Match before pagination, once per message.
      where += ` AND m.picture_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM pictures p WHERE p.kind IS NULL AND p.video = ?
          AND p.id IN (SELECT m.picture_id UNION ALL SELECT value FROM json_each(m.more_pictures))
      )`;
      params.push(has === 'video' ? 1 : 0);
    }
    if (from) {
      // A name matches with any #tag after it (or none, for older accounts and the exact handle).
      // Resolve handles once, including former members whose messages remain.
      // This lets SQLite seek (channel_id, user_id) before checking the text.
      where += ` AND m.user_id IN (SELECT ? UNION ALL SELECT id FROM users WHERE username = ?
        UNION ALL SELECT id FROM users WHERE username LIKE ? ESCAPE '\\')`;
      params.push(from, from, `${from.replace(/[\\%_]/g, c => `\\${c}`)}#____`);
    }
    if (after != null) { where += ' AND m.created_at >= ?'; params.push(after); }
    if (before != null) { where += ' AND m.created_at < ?'; params.push(before); }
    // Look in a bounded window first. SQLite walks the channel index forwards
    // and sorts only the matches. A full reverse scan is costly for rare terms.
    const end = searchEnd.get(beforeSeq, ids).seq ?? 0;
    const find = db.prepare(`SELECT m.*, u.username FROM messages m INDEXED BY ${from ? 'messages_by_sender' : 'messages_by_channel'}
      JOIN users u ON u.id = m.user_id WHERE m.channel_id IN (SELECT value FROM json_each(?))
        AND m.seq >= ? AND m.seq < ? AND m.deleted = 0 AND m.enc IS NULL${terms}
        AND (m.kind IS NULL OR m.kind IN ('audit', 'update')) AND (m.platform IS NULL OR viewer_platform() IS NULL OR m.platform = viewer_platform() AND viewer_has_build(m.build)) AND (m.held = 0 OR viewer_sees_held(m.platform, m.held))
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = ? AND b.blocked_id = m.user_id)
        AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = ? AND h.message_id = m.id)${where}
      ORDER BY m.seq DESC LIMIT ?`);
    // Disjoint ranges, newest first. Apply all visibility rules before
    // limiting, and include one extra hit to decide whether to offer a next page.
    const rows = [];
    let until = beforeSeq;
    for (const start of [Math.max(0, end - 1023), Math.max(0, end - 16383), 0]) {
      rows.push(...find.all(ids, start, until, ...params, SEARCH_PAGE + 1 - rows.length));
      if (rows.length > SEARCH_PAGE || start === 0) break;
      until = start;
    }
    const more = rows.length > SEARCH_PAGE;
    const page = rows.slice(0, SEARCH_PAGE);
    const byId = new Map(channels.map(c => [c.id, c]));
    const title = page.length && group.kind !== 'server' && titleOf ? titleOf(group, req.user.id) : null;
    const shaped = shape(page, req.user.id, readsEncrypted(req));
    const encrypted = group.kind !== 'server' && Boolean(db.prepare(`SELECT 1 FROM messages
      WHERE channel_id IN (SELECT value FROM json_each(?)) AND enc IS NOT NULL AND deleted = 0 LIMIT 1`).get(ids));
    return {
      messages: shaped.map((m, i) => ({ ...m, channelId: page[i].channel_id, channelName: title ?? byId.get(page[i].channel_id).name,
        groupId: group.id })),
      more, encrypted,
    };
  }

  // ---------- Routes ----------
  const combos = createCombos({ db, fail, now, text, transaction, isOwner, can, channelFor, access,
    mayWriteIn, allowedWords, allowedLinks, pictureShape, bump, groupChanged });

  function routes(app, { auth, route, sendLimit, pictureLimit = (req, res, next) => next(), raw, adminAs = null }) {
    // Whether you get a notification for each update posted in an updates channel.
    app.put('/api/channels/:channelId/follow', auth, route(req => {
      const { channel, group } = channelFor(req);
      if (channel.kind !== 'updates') fail(400, `#${channel.name} isn’t an updates channel.`);
      q.setFollow.run(channel.id, req.user.id, req.body?.follow ? 1 : 0);
      groupChanged(group.id);
    }));

    app.post('/api/groups/:groupId/channels', auth, route(req => {
      const group = allowedGroup(req, 'manage_channels');
      if (q.channelCount.get(group.id).n >= MAX_CHANNELS) fail(400, `A server can have up to ${MAX_CHANNELS} text channels.`);
      const kind = req.body.kind == null ? 'text' : String(req.body.kind);
      if (!CHANNEL_KINDS.includes(kind)) fail(400, 'Choose what kind of channel it is.');
      if (kind !== 'text' && group.kind !== 'server') fail(400, 'Only a server’s channels can have a type.');
      // Destinova's own update notes: only its admins choose which servers get them.
      if (kind === 'updates' && !isAdmin(req.user)) fail(403, 'Only Destinova’s admins can make an updates channel.');
      if (kind === 'combos' && !combos.enabled(group.id)) fail(403, 'Combo channels have not been enabled for this server.');
      if (kind === 'guess' && !isAdmin(req.user)) fail(403, 'Only Destinova’s admins can make a guess-the-rank channel.');
      const id = randomUUID();
      const categoryId = categoryOf(group.id, req.body.categoryId);
      q.insertChannel.run(id, group.id, channelName(req.body.name), now(), group.id, kind === 'text' ? null : kind);
      if (categoryId) q.setCategory.run(categoryId, id);
      const label = { text: 'channel', announcement: 'announcement channel', rules: 'rules channel', audit: 'audit log', tickets: 'tickets channel', updates: 'updates channel', guess: 'guess-the-rank channel', combos: 'combo channel' }[kind];
      audit(group.id, req.user.id, `made the ${label} #${q.channel.get(id).name}`);
      if (kind === 'updates') shareUpdate();
      groupChanged(group.id);
      return { channel: { id, name: q.channel.get(id).name } };
    }));

    // The order of a server's channels: { ids } as they should be listed. Ones left out go after.
    app.put('/api/groups/:groupId/channels/order', auth, route(req => {
      const group = allowedGroup(req, 'manage_channels');
      const ids = Array.isArray(req.body?.ids) ? req.body.ids.map(String) : fail(400, 'Give the channels in order.');
      const all = q.channels.all(group.id).map(c => c.id);
      const order = [...new Set(ids.filter(id => all.includes(id))), ...all.filter(id => !ids.includes(id))];
      transaction(() => order.forEach((id, position) => q.setPosition.run(position, id, group.id)));
      groupChanged(group.id);
    }));

    // Renaming a channel ({ name }), and who can see it and write in it ({ viewRoles, sendRoles }: role ids, or null
    // for everyone). Each can be left out to keep it.
    app.patch('/api/channels/:channelId', auth, route(req => {
      const { channel, group } = channelFor(req);
      allowedGroup(req, 'manage_channels', group.id);
      if (channel.kind === 'com-update') fail(403, 'COM manages the update channel.');
      if (['com-chat-match', 'com-chat-party', 'com-report'].includes(channel.kind)) fail(403, 'COM manages private chat.');
      if (req.body.name != null) {
        const name = channelName(req.body.name);
        q.renameChannel.run(name, channel.id);
        if (name !== channel.name) audit(group.id, req.user.id, `renamed #${channel.name} to #${name}`);
      }
      // Into a category (null: into none).
      if ('categoryId' in req.body) q.setCategory.run(categoryOf(group.id, req.body.categoryId), channel.id);
      if ('viewRoles' in req.body || 'sendRoles' in req.body) {
        if (group.kind !== 'server') fail(400, 'Only a server’s channels can be limited to some roles.');
        const roles = new Set(q.roleIds.all(group.id).map(r => r.id));
        const list = (key, current) => {
          if (!(key in req.body)) return current;
          const value = req.body[key];
          if (value == null) return null;
          if (!Array.isArray(value)) fail(400, 'Choose roles.');
          return [...new Set(value.map(String).filter(id => roles.has(id)))].join(',');
        };
        q.setAccess.run(list('viewRoles', channel.view_roles), list('sendRoles', channel.send_roles), channel.id);
      }
      // Links only (true/false): every message has to have a link.
      if ('linksOnly' in req.body) {
        if (group.kind !== 'server') fail(400, 'Only a server’s channels can be for links only.');
        const on = req.body.linksOnly === true;
        if (on !== (channel.links_only === 1)) {
          q.setLinksOnly.run(on ? 1 : 0, channel.id);
          audit(group.id, req.user.id, on ? `made #${channel.name} links only` : `let people write anything in #${channel.name} again`);
        }
      }
      // Slow mode: seconds between someone's messages, one of SLOW_MODES (0 or null: off).
      if ('slowMode' in req.body) {
        if (group.kind !== 'server') fail(400, 'Only a server’s channels can have slow mode.');
        const seconds = req.body.slowMode == null ? 0 : Number(req.body.slowMode);
        if (!SLOW_MODES.includes(seconds)) fail(400, 'Choose how long slow mode makes people wait.');
        if (seconds !== slowModeOf(channel)) {
          q.setSlowMode.run(seconds, channel.id);
          audit(group.id, req.user.id, seconds ? `set slow mode in #${channel.name} to ${slowModeWords(seconds)}`
            : `turned slow mode off in #${channel.name}`);
        }
      }
      bump(channel.id);
      groupChanged(group.id);
    }));

    app.delete('/api/channels/:channelId', auth, route(req => {
      const { channel, group } = channelFor(req);
      allowedGroup(req, 'manage_channels', group.id);
      if (channel.kind === 'com-update' || comKinds.includes(channel.kind)) fail(403, 'COM needs its matchmaking channel.');
      // The last ordinary channel must remain usable if a combo grant is withdrawn.
      if (channel.kind !== 'combos' && !db.prepare(`SELECT 1 FROM channels WHERE group_id=? AND id<>?
          AND kind IS NOT 'com-report' AND kind IS NOT 'combos'`).get(group.id,channel.id)) {
        fail(400, 'A server needs at least one text channel.');
      }
      q.deleteChannel.run(channel.id);
      audit(group.id, req.user.id, `deleted the channel #${channel.name}`);
      bump(channel.id);
      live.delete(channel.id);
      groupChanged(group.id);
    }));

    // The newest page of messages (or the page before `before`), who has read how far, and who is typing.
    // With `mark`, waits until something has changed since then. With `since`, the mark an app's page came with: when
    // the messages are still the same it gets { same: true } and only the rest (older apps don't say it).
    app.get('/api/channels/:channelId/messages', auth, route(async (req, res) => {
      await waitForChange(channelFor(req).channel.id, String(req.query.mark ?? ''), req);
      if (res.destroyed) return;
      // Read again after the wait: the change may be the channel's own (its name, slow mode), or that you can't see it now.
      const { channel, group } = channelFor(req);
      const before = Number(req.query.before) || Number.MAX_SAFE_INTEGER;
      // An older page is only asked for its messages: who has read and who is typing go with the newest one, which can
      // be most of a page in a server with many people.
      const older = before !== Number.MAX_SAFE_INTEGER;
      const changes = older ? null : changesSince(channel.id, req.user.id, req.query.since);
      // Not people you blocked (in a DM, nor someone who blocked you: neither of you can write to the other). In a DM
      // or group chat, not someone who restricted you either (hiddenFrom): you don't see them typing or reading.
      const hidden = id => group.kind !== 'server' && hiddenFrom(id, req.user.id);
      const typing = older ? [] : [...(live.get(channel.id)?.typing ?? new Map())]
        .filter(([id, t]) => id !== req.user.id && t.until > now() && !hidden(id) && !(group.kind === 'dm' ? blockedBetween(req.user.id, id) : q.blocked.get(req.user.id, id)))
        .map(([, t]) => t.name);
      // In a server, where everyone who ever read it can be a long list, an app that has it gets just the ones who read
      // since then (`readsSince`).
      const readsSince = changes !== null && group.kind === 'server';
      // (In one query: after a message everyone looking at the channel reads it, and each of them asks for the others.)
      const readers = readsSince ? changes.readers.filter(id => id !== req.user.id) : [];
      const reads = older ? [] : readsSince
        ? (readers.length ? q.readsBy.all(group.id, channel.id, JSON.stringify(readers)) : [])
        : readsIn(group, channel).filter(r => r.userId !== req.user.id && !hidden(r.userId));
      const members = q.memberCount.get(group.id).n;
      // How far you had read (0: nothing yet), so the app can put a "New messages" line above the first unread one.
      const readSeq = q.readSeq.get(channel.id, req.user.id)?.seq ?? 0;
      const mark = markOf(channel.id);
      // The app has the messages already (`since`): only who is typing and who has read.
      if (changes?.same) return { retrySafe: true, same: true, mark, typing, reads, ...(readsSince && { readsSince }), members, readSeq };
      const rows = q.page.all(channel.id, before, req.user.id, req.user.id, PAGE + 1);
      const more = rows.length > PAGE;
      const page = rows.slice(0, PAGE).reverse();
      const waitLeft = slowModeLeft(channel, group, req.user.id);
      return {
        channel: { id: channel.id, name: group.kind === 'server' || !titleOf ? channel.name : titleOf(group, req.user.id), groupId: group.id, kind: group.kind,
          // Slow mode: its seconds, whether it leaves you out, and how many milliseconds you still have to wait (only
          // while you do).
          ...(group.kind === 'server' && slowModeOf(channel) && { slowMode: slowModeOf(channel),
            ...(slowModeExempt(group, req.user.id) && { slowModeExempt: true }) }),
          ...(waitLeft > 0 && { slowModeLeft: waitLeft }),
          ...(linksOnly(channel, group) && { linksOnly: true, ...(linksOnlyExempt(group, req.user.id) && { linksOnlyExempt: true }) }) },
        // `changes`: this server answers `since`, so the app can ask that way next time.
        retrySafe: true, changes: true, messages: shape(page, req.user.id, readsEncrypted(req)), more, mark,
        typing, reads, ...(readsSince && { readsSince }), members, readSeq,
      };
    }));

    app.post('/api/channels/:channelId/messages', auth, sendLimit, route(req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      if (NO_MESSAGES[channel.kind]) fail(400, `#${channel.name} ${NO_MESSAGES[channel.kind]}.`);
      // Check access first, then acknowledge a lost POST response without
      // consuming slow mode, attaching media or emitting notifications twice.
      const tag = typeof req.body.sendTag === 'string' && /^[a-f0-9]{32}$/.test(req.body.sendTag) ? req.body.sendTag : null;
      const prior = tag && q.previousSend.get(req.user.id, channel.id, tag);
      if (prior) {
        const saved = q.message.get(prior.id);
        if (saved.deleted || q.hidden.get(req.user.id, prior.id)) fail(409, 'This message was already sent and removed.');
        return { message: shape([saved], req.user.id, readsEncrypted(req))[0] };
      }
      mayWriteIn(group, req.user.id);
      notTooSoon(channel, group, req.user.id);
      const { words, enc } = messageWords(req, group);
      allowedWords(group, words, enc, req.user.id, channel.id);
      onlyLinks(channel, group, req.user.id, words);
      const noEmbeds = allowedLinks(group, req.user.id, words, enc);
      let picture = null;
      if (req.body.pictureId) {
        picture = q.pictureInfo.get(String(req.body.pictureId));
        if (!picture || picture.channel_id !== channel.id || picture.user_id !== req.user.id || picture.attached) {
          fail(404, 'That picture didn’t upload. Try sending it again.');
        }
      }
      // An album: more pictures and videos with the first (not files or voice messages).
      const more = [];
      const moreIds = Array.isArray(req.body.morePictureIds) ? req.body.morePictureIds.map(String) : [];
      if (moreIds.length) {
        if (!picture || attachmentKind(picture.id)) fail(400, 'Send several pictures or videos together, not files.');
        if (moreIds.length > MAX_ALBUM - 1) fail(400, `Send up to ${MAX_ALBUM} pictures or videos at a time.`);
        for (const moreId of moreIds) {
          const p = q.pictureInfo.get(moreId);
          if (!p || p.channel_id !== channel.id || p.user_id !== req.user.id || p.attached || attachmentKind(p.id)
            || p.id === picture.id || more.some(m => m.id === p.id)) {
            fail(404, 'One of the pictures didn’t upload. Try sending them again.');
          }
          more.push(p);
        }
      }
      if (!words && !picture) fail(400, 'Write a message first.');
      if ((picture?.enc || more.some(p => p.enc)) && !enc) fail(400, 'Send the words of an encrypted picture encrypted too.');
      let replyTo = null;
      if (req.body.replyTo) {
        const original = q.message.get(String(req.body.replyTo));
        if (!original || original.channel_id !== channel.id) fail(404, 'The message you replied to is gone.');
        replyTo = original.id;
      }
      // `replyPing: false`: a reply that doesn't ping the person it answers (older apps leave it out: it pings).
      const noReplyPing = req.body.replyPing === false;
      const id = randomUUID();
      // Everyone in a role it @mentions, or @everyone / @here (for those allowed, see rolePings in app.mjs), who can see the channel.
      const roleTagged = enc || group.kind !== 'server' ? []
        : rolePings(group, req.user, words).filter(uid => uid !== req.user.id && access(channel, group, uid).view);
      outbound.send(req, group, channel, enc ? null : words, () => {
        q.insertMessage.run(id, channel.id, req.user.id, words, replyTo, now(), picture?.id ?? null, enc, req.body.forwarded === true ? 1 : 0,
          replyTo && noReplyPing ? 1 : 0, tag);
        if (noEmbeds) q.setNoEmbeds.run(1, id);
        // A story that's just gone doesn't stop the reply: it goes out without it.
        if (group.kind === 'dm' && typeof req.body.storyId === 'string') {
          q.setStory.run({ story: req.body.storyId, id, group: group.id, me: req.user.id, at: now() });
        }
        for (const uid of roleTagged) q.notePing.run(id, uid);
        if (picture) q.attachPicture.run(picture.id);
        if (more.length) {
          q.setMorePictures.run(JSON.stringify(more.map(p => p.id)), id);
          for (const p of more) q.attachPicture.run(p.id);
        }
        const { seq } = q.message.get(id);
        saveRead(q.markRead, channel.id, req.user.id, seq, now());
      });
      // Emoji in it count as recently used (the last one in the message the most recent).
      if (!enc) useEmojis(req.user.id, emojisIn(words));
      setTyping(channel.id, req.user, false);
      bump(channel.id);
      onRead(group, req.user.id, req.tokenHash); // writing here is having read it
      onTalk(req.user.id, group); // in a DM: a day of its streak, once both wrote
      // DMs and group chats: everyone in it sees the new message (and its unread number) at once.
      if (group.kind !== 'server') {
        onDmActivity(group.id, null);
        // A long encrypted message can carry a second, short ciphertext for APNs only.
        const preview = enc && words.length > 2400 && isCipher(req.body.previewCipher) && req.body.previewCipher.length <= 1700
          ? req.body.previewCipher : null;
        onMessage({ group, channel, sender: req.user, words, enc, preview, media: sentNote(picture, more, words, enc) });
      } else {
        // In a server, whoever it pings hears about it at once (their app shows the mention and plays its sound).
        notifyServerMessage(group, channel, req.user, id, words, noReplyPing ? null : replyTo, roleTagged, sentNote(picture, more, words, enc));
      }
      // Levels (if the server has them on): XP for writing, maybe a level-up.
      if (group.kind === 'server') onServerMessage(group, channel, req.user);
      return { message: shape([q.message.get(id)], req.user.id, readsEncrypted(req))[0] };
    }));

    // A picture's or video's width or height, as the app said it.
    const side = value => Math.min(Math.max(Math.round(Number(value) || 0), 1), 20000);

    // A picture to send: its raw bytes (PNG, JPEG, WebP or GIF), with its size as ?width=&height=. The app makes big
    // photos smaller first. Sending a message with the returned id then shows it in the chat.
    app.post('/api/channels/:channelId/pictures', auth, pictureLimit, raw({ type: () => true, limit: MAX_PICTURE_BYTES }), route(async req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      mayUpload(group, req.user.id);
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      // An encrypted picture can't be checked: it's only scrambled bytes until the people in the chat open it.
      const enc = req.query.enc == null ? null : encVersion(req.query.enc, group);
      const type = enc ? (bytes.length > 28 ? 'application/octet-stream' : undefined) : bytes.length ? pictureType(bytes) : undefined;
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      // Unencrypted pictures are checked first (see moderation.mjs); encrypted ones can't be.
      if (!enc) {
        await checkPicture(bytes, type, req.user, {
          where: group.kind === 'server' ? 'a server channel' : 'a direct message', groupId: group.id, channelId: channel.id,
          server: group.kind === 'server',
        });
      }
      const id = randomUUID();
      q.dropUnsent.run(now() - 24 * 3600e3);
      q.insertPicture.run(id, channel.id, req.user.id, bytes, type, side(req.query.width), side(req.query.height), now(), enc, 0);
      return { picture: pictureShape(id) };
    }));

    // A video to send (MP4, MOV or WebM, up to 250 MB), like a picture: its raw bytes, with its size as ?width=&height=
    // (the app's guess when it can't tell). Sending a message with the returned id then shows it in the chat. It's
    // written straight to a file (see media.mjs), and an unencrypted one is then made smaller there. An unencrypted one
    // is checked for sexual content from a few of its frames first (see moderation.mjs).
    const takeVideo = route(async req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      mayUpload(group, req.user.id, { video: true });
      const enc = req.query.enc == null ? null : encVersion(req.query.enc, group);
      const id = randomUUID();
      // An encrypted one may be a little over: the scrambling adds a few bytes.
      const got = await media.receive(req, id, MAX_VIDEO_BYTES + (enc ? 1024 : 0), () => tooBig('Videos can be up to 250 MB.'));
      try {
        const type = enc ? (got.size > 28 ? 'application/octet-stream' : undefined) : got.size ? videoType(got.head) : undefined;
        if (!type) fail(400, 'Choose an MP4, MOV or WebM video.');
        // Checked from a few of its frames, like a picture (an encrypted one can't be).
        if (!enc) {
          await checkVideo(() => media.frames(got.name), req.user, {
            where: group.kind === 'server' ? 'a server channel' : 'a direct message', groupId: group.id, channelId: channel.id,
            server: group.kind === 'server', hash: group.kind === 'server' ? got.hash ?? await media.hashOf(got.name) : null,
          });
        }
        q.dropUnsent.run(now() - 24 * 3600e3);
        q.insertVideoFile.run(id, channel.id, req.user.id, type, side(req.query.width), side(req.query.height), now(), enc, got.name, got.size);
      } catch (error) {
        media.remove(got.name);
        throw error;
      }
      if (!enc) {
        // Its first frame, shown in the chat before it's played (before it's made smaller, which may take a while).
        await media.makePoster(id).catch(error => console.error(`Video ${id} got no poster:`, error.message));
        // A clip to guess is made smaller together with taking its kill feed out, once it's posted (see hideFeed).
        if (channel.kind !== 'guess' || !media.hidesKillFeed) media.compressLater(id);
      }
      return { video: pictureShape(id) };
    });
    app.post('/api/channels/:channelId/videos', auth, pictureLimit, takeVideo);

    // Any file to send (up to 25 MB), like a picture: its raw bytes, with its name as ?name= and what it is as ?type=
    // (both from the app). In an encrypted chat the bytes come scrambled and the name too (as the words are: base64);
    // the type is left out there (and a little over 25 MB let in, for the scrambling's few extra bytes). Files aren't
    // opened by the server, except that an unencrypted picture is checked like one; people can report the rest. The app
    // says a picture's size as ?width=&height=, to show it in the chat.
    app.post('/api/channels/:channelId/files', auth, pictureLimit, (req, res, next) =>
      raw({ type: () => true, limit: MAX_FILE_BYTES + 1024 })(req, res, error =>
        next(error?.type === 'entity.too.large' ? tooBig('Files can be up to 25 MB.') : error)),
    route(async req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      mayUpload(group, req.user.id);
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const enc = req.query.enc == null ? null : encVersion(req.query.enc, group);
      if (!bytes.length || (enc && bytes.length <= 28)) fail(400, 'That file is empty.');
      let name;
      if (!enc) {
        name = fileName(req.query.name);
        // The name shows in the chat like a message's words: the server's rules for words and links hold for it too.
        allowedWords(group, name, null, req.user.id, channel.id);
        // Without its ending: "clip.mov" and "archive.zip" look like web addresses, and aren't.
        allowedLinks(group, req.user.id, name.replace(/\.[A-Za-z0-9]{1,8}$/, ''), null);
        if (bytes.length > MAX_FILE_BYTES) fail(413, 'Files can be up to 25 MB.');
        if (/\.(exe|com|bat|cmd|msi|scr|pif|ps1|vbs|vbe|js|jse|wsf|hta|lnk|url|desktop|reg|jar|sh|appimage)$/i.test(name)
            || bytes.subarray(0, 2).toString('latin1') === 'MZ' || bytes.readUInt8(0) === 127 && bytes.subarray(1, 4).toString() === 'ELF') {
          fail(400, 'Executable files and scripts can’t be sent here.');
        }
      }
      else if (isCipher(req.query.name) && req.query.name.length <= 1000) name = req.query.name;
      else fail(400, 'That encrypted file name isn’t valid.');
      const id = randomUUID();
      q.dropUnsent.run(now() - 24 * 3600e3);
      const type = enc ? 'application/octet-stream' : fileType(req.query.type);
      // A picture sent as a file is checked like any picture (an encrypted one can't be).
      const picture = enc ? undefined : pictureType(bytes);
      if (picture) {
        await checkPicture(bytes, picture, req.user, {
          where: group.kind === 'server' ? 'a server channel' : 'a direct message', groupId: group.id, channelId: channel.id,
          server: group.kind === 'server',
        });
      }
      const [width, height] = picture || enc ? [side(req.query.width), side(req.query.height)] : [1, 1];
      q.insertAttachment.run(id, channel.id, req.user.id, bytes, type, width, height, now(), enc, 'file', name, null, null);
      return { file: fileShape(q.attachmentInfo.get(id)) };
    }));

    // A voice message to send (up to 15 minutes): the recording's raw bytes (M4A, Ogg, WebM, WAV or MP3), with its
    // length in milliseconds as ?duration= and its loudness bars as ?wave= (digits 0-9; scrambled in an encrypted
    // chat).
    app.post('/api/channels/:channelId/voice', auth, pictureLimit, (req, res, next) =>
      raw({ type: () => true, limit: MAX_VOICE_BYTES })(req, res, error =>
        next(error?.type === 'entity.too.large' ? tooBig('Voice messages can be up to 15 minutes.') : error)),
    route(req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      mayUpload(group, req.user.id);
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const enc = req.query.enc == null ? null : encVersion(req.query.enc, group);
      const type = enc ? (bytes.length > 28 ? 'application/octet-stream' : undefined) : audioType(bytes);
      if (!type) fail(400, 'That recording couldn’t be read. Try recording it again.');
      // A little over 15 minutes is let through: the app stops at 15, and its count may run a moment ahead.
      const duration = Math.round(Number(req.query.duration) || 0);
      if (duration > MAX_VOICE_MS + 5e3) fail(400, 'Voice messages can be up to 15 minutes.');
      const wave = req.query.wave == null || req.query.wave === '' ? null : String(req.query.wave);
      if (wave && !(enc ? isCipher(wave) && wave.length <= 1000 : /^[0-9]{1,100}$/.test(wave))) fail(400, 'That voice message isn’t valid.');
      const id = randomUUID();
      q.dropUnsent.run(now() - 24 * 3600e3);
      const length = Math.min(Math.max(duration, 0), MAX_VOICE_MS);
      q.insertAttachment.run(id, channel.id, req.user.id, bytes, type, 1, 1, now(), enc, 'voice', null, wave, length);
      return { voice: voiceShape(q.attachmentInfo.get(id)) };
    }));

    // A picture sent in a chat you're in. It never changes, so the app (and browser) may keep it. A video comes in
    // parts when the player asks for a range (it plays as it loads).
    // With ?w= (see copyWidth) it comes no wider than that, as the chat shows it, where there's such a copy: x-sized says so.
    app.get('/api/pictures/:pictureId', auth, async (req, res, next) => {
      try {
        const w = copyWidth(req.query.w), id = req.params.pictureId;
        const seen = () => {
          const picture = q.pictureInfo.get(id);
          if (!picture) fail(404, 'That picture is gone.');
          checkPictureAccess(req, picture);
          return true;
        };
        const copy = w && seen() && await copies.chatPicture(id, w, { patient: Boolean(req.headers.range) });
        // (It may have been deleted, or this person taken out, while the copy was made.)
        if (copy && seen()) {
          return res.set({
            'content-type': copy.type, 'cache-control': 'private, max-age=31536000, immutable', etag: `"${w}"`, 'x-sized': String(w),
          }).end(copy.image);
        }
        const picture = q.pictureFile.get(req.params.pictureId);
        if (!picture) fail(404, 'That picture is gone.');
        checkPictureAccess(req, picture);
        res.set({ 'content-type': picture.type, 'cache-control': 'private, max-age=31536000, immutable' });
        // A file is only ever downloaded, never shown in the browser as a page from this site (it could be anything,
        // even a web page with scripts in it).
        if (picture.kind === 'file') {
          const name = picture.enc ? 'file' : picture.name ?? 'file';
          // The name twice: plain letters for old browsers, and in full (any language) for the rest.
          const ascii = name.replace(/[^\x20-\x7e]|["\\]/g, '_');
          const full = encodeURIComponent(name).replace(/['()*]/g, c => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
          res.set({
            'content-type': 'application/octet-stream', 'x-content-type-options': 'nosniff',
            'content-disposition': `attachment; filename="${ascii}"; filename*=UTF-8''${full}`,
          });
          return res.end(Buffer.from(picture.image));
        }
        media.send(req, res, next, picture);
      } catch (error) {
        next(error);
      }
    });

    // A video's first frame (a JPEG), shown before it's played: `poster` in its shape says it has one. Never changes.
    app.get('/api/pictures/:pictureId/poster', auth, (req, res, next) => {
      try {
        const row = q.poster.get(req.params.pictureId);
        if (!row?.poster?.length) fail(404, 'That video has no picture.');
        checkPictureAccess(req, row);
        res.set({ 'content-type': row.enc ? 'application/octet-stream' : 'image/jpeg', 'cache-control': 'private, max-age=31536000, immutable' });
        res.end(Buffer.from(row.poster));
      } catch (error) {
        next(error);
      }
    });

    // The first frame of an encrypted video you've just uploaded, made and scrambled by your app (the server can't
    // read the video, so it can't make one itself). Only before it's sent, and only once. Its raw scrambled bytes.
    app.put('/api/pictures/:pictureId/poster', auth, pictureLimit, raw({ type: () => true, limit: MAX_POSTER_BYTES }), route(req => {
      const p = q.pictureInfo.get(req.params.pictureId);
      if (!p || !p.video || p.user_id !== req.user.id) fail(404, 'That video is gone.');
      // An unencrypted one gets its first frame from the server (which checks it like any picture).
      if (!p.enc) fail(400, 'The server makes this video’s picture itself.');
      if (p.attached || p.has_poster) fail(409, 'That video already has its picture.');
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      if (bytes.length <= 28) fail(400, 'Send the video’s first frame.');
      q.setPoster.run(bytes, p.id);
      return { video: pictureShape(p.id) };
    }));

    // A link to play a video you can see, for players that can't send the sign-in header (see media.mjs). Encrypted
    // ones aren't streamed: the app has to open the whole video first.
    app.get('/api/pictures/:pictureId/stream', auth, route(req => {
      const picture = q.pictureInfo.get(req.params.pictureId);
      if (!picture || !picture.video) fail(404, 'That video is gone.');
      checkPictureAccess(req, picture);
      if (picture.enc) fail(400, 'Encrypted videos can’t be streamed.');
      return { url: media.link(picture.id, req.user.id) };
    }));
    // What such a link plays, in parts as the player asks for them.
    app.get('/api/media/:pictureId', (req, res, next) => {
      try {
        const file = media.opened(req.params.pictureId, req.query);
        if (file === undefined) fail(403, 'That link has run out. Open the video again.');
        const picture = q.pictureFile.get(req.params.pictureId);
        if (!picture || !picture.video) fail(404, 'That video is gone.');
        // The signed user may have lost access since the link was issued (or been suspended, or deleted their account).
        if (!activeUser(String(req.query.u))) fail(403, 'That link has run out. Open the video again.');
        checkPictureAccess({ user: { id: String(req.query.u) } }, picture);
        res.set('cache-control', 'private, max-age=21600');
        // The file the link was made for (a smaller copy may have replaced it since; it's kept while links to it last).
        media.send(req, res, next, file ? { file, type: picture.type === 'application/octet-stream' ? 'video/mp4' : picture.type }
          : picture);
      } catch (error) {
        next(error);
      }
    });

    // You have seen the channel up to message `seq` (the newest one when left out).
    app.post('/api/channels/:channelId/read', auth, route(req => {
      const { channel, group } = channelFor(req);
      const latest = q.latestSeq.get(channel.id).seq ?? 0;
      const seq = Math.min(Number(req.body?.seq) || latest, latest);
      const before = q.readSeq.get(channel.id, req.user.id)?.seq ?? 0;
      if (seq > before) {
        saveRead(q.markRead, channel.id, req.user.id, seq, now());
        bump(channel.id, { messages: false });
        if (group.kind !== 'server') onDmActivity(group.id, req.user.id); // read here: gone from your other devices too
        onRead(group, req.user.id, req.tokenHash);
      }
    }));

    // Mark unread: everything from message `seq` on counts as unread again (the DM list shows it as new), without a
    // sound or notification. Only for messages you can see here.
    app.post('/api/channels/:channelId/unread', auth, route(req => {
      const { channel, group } = channelFor(req);
      const latest = q.latestSeq.get(channel.id).seq ?? 0;
      const seq = Math.trunc(Number(req.body?.seq));
      if (!(seq >= 1 && seq <= latest)) fail(400, 'That message isn’t here.');
      const before = q.readSeq.get(channel.id, req.user.id)?.seq ?? 0;
      if (seq - 1 >= before) return { readSeq: before };
      saveRead(q.setRead, channel.id, req.user.id, seq - 1, now());
      bump(channel.id, { messages: false });
      if (group.kind !== 'server') onDmActivity(group.id, req.user.id);
      return { readSeq: seq - 1 };
    }));

    app.post('/api/channels/:channelId/typing', auth, route(req => {
      const { channel, group } = channelFor(req);
      // Only someone who could send here shows as typing (not someone muted, blocked, or reading a channel they can't
      // write in). Nothing is said about it: the app only sends this along while you type.
      try {
        channelFor(req, req.params.channelId, { send: true });
        notMuted(group, req.user.id);
        if (group.kind === 'dm' && q.otherMembers.all(group.id, req.user.id).some(o => blockedBetween(req.user.id, o.user_id))) return;
      } catch {
        return;
      }
      setTyping(channel.id, req.user, Boolean(req.body?.typing));
    }));

    // ---------- Pinned messages ----------
    // Pin or unpin a message ({ pinned }): in a server, whoever can manage messages; in a DM or group chat, anyone in it.
    app.post('/api/messages/:messageId/pin', auth, route(req => {
      const { message, channel, group } = messageFor(req);
      if (message.deleted || message.kind) fail(400, 'That message can’t be pinned.');
      if (group.kind === 'server' && !can(group, req.user.id, 'manage_messages')) fail(403, 'Only people who can manage messages can pin them here.');
      if (group.kind !== 'server') mayWriteIn(group, req.user.id);
      const pinned = req.body?.pinned !== false;
      if (pinned && !message.pinned_at && q.pinCount.get(channel.id).n >= MAX_PINS) {
        fail(400, `A channel can have up to ${MAX_PINS} pinned messages. Unpin one first.`);
      }
      if (pinned !== Boolean(message.pinned_at)) {
        q.pin.run(pinned ? now() : null, pinned ? req.user.id : null, message.id);
        if (group.kind === 'server') {
          const whose = message.user_id === req.user.id ? 'their own message' : `a message by ${shownName(q.usernameOf.get(message.user_id)?.username ?? 'someone')}`;
          audit(group.id, req.user.id, `${pinned ? 'pinned' : 'unpinned'} ${whose} in #${channel.name}`);
        }
        // A line in the chat, like "ana joined": who pinned or unpinned a message (both kind 'pin', so apps already
        // out show it with the pushpin).
        // It keeps which message (`about`), so tapping "pinned" in it goes to that message.
        postNotice(channel.id, req.user.id, 'pin', `${shownName(req.user.username)} ${pinned ? 'pinned' : 'unpinned'} a message.`, { about: message.id });
        bump(channel.id);
      }
      return { message: shape([q.message.get(message.id)], req.user.id, readsEncrypted(req))[0] };
    }));

    app.get('/api/channels/:channelId/pins', auth, route(req => {
      const { channel } = channelFor(req);
      return { messages: shape(q.pins.all(channel.id, req.user.id, req.user.id, MAX_PINS), req.user.id, readsEncrypted(req)) };
    }));

    // ---------- Search ----------
    // Search one channel, or every channel of a server (or DM) you can see. See `search` below.
    app.get('/api/channels/:channelId/search', auth, route(req => {
      const { channel, group } = channelFor(req);
      return search(req, group, [channel]);
    }));
    app.get('/api/groups/:groupId/search', auth, route(req => {
      const group = memberGroup(req, req.params.groupId);
      return search(req, group, visibleChannels(group.id, req.user.id));
    }));

    // Edit your own message.
    app.patch('/api/messages/:messageId', auth, route(req => {
      const { message } = messageFor(req);
      if (message.user_id !== req.user.id) fail(403, 'You can only edit your own messages.');
      if (message.deleted) fail(400, 'That message was deleted.');
      // A line like "ana joined" or a call's is written by the server, not a message to edit.
      if (message.kind) fail(400, 'That can’t be edited.');
      // A poll's words are its question and options: changing them after people voted would change what they voted for.
      if (pq.poll.get(message.id)) fail(400, 'A poll can’t be edited.');
      const { channel, group } = channelFor(req, message.channel_id, { send: true });
      mayWriteIn(group, req.user.id);
      const { words, enc } = messageWords(req, group);
      if (words !== message.text) allowedWords(group, words, enc, req.user.id, message.channel_id);
      if (words !== message.text) onlyLinks(channel, group, req.user.id, words);
      const noEmbeds = words !== message.text ? allowedLinks(group, req.user.id, words, enc) : message.no_embeds === 1;
      if (!words && !message.picture_id) fail(400, 'Write something, or delete the message instead.');
      // An older app can't open an encrypted message, so it can't edit one either.
      if (message.enc && !enc) fail(400, 'Update Destinova to edit encrypted messages.');
      if (words !== message.text || enc !== message.enc) {
        outbound.send(req, group, channel, enc ? null : words, () => {
          if (noEmbeds !== (message.no_embeds === 1)) q.setNoEmbeds.run(noEmbeds ? 1 : 0, message.id);
          q.editMessage.run(words, enc, now(), message.id);
        });
      }
      bump(message.channel_id);
      return { message: shape([q.message.get(message.id)], req.user.id, readsEncrypted(req))[0] };
    }));

    // Delete for everyone (your own messages; in a server, someone with Manage messages can do it to anyone's) or only for you.
    app.delete('/api/messages/:messageId', auth, route(req => {
      const { message, channel, group } = messageFor(req);
      const everyone = req.query.for !== 'me';
      if (everyone && message.kind === 'audit') fail(403, 'The audit log can’t be changed.');
      if (everyone) {
        // In a server, the owner and anyone allowed to manage messages can delete anyone's; in DMs and group chats only your own.
        const moderator = group.kind === 'server' && can(group, req.user.id, 'manage_messages');
        if (message.user_id !== req.user.id && !moderator) fail(403, 'You can only delete your own messages for everyone.');
        // Lines the server wrote about you in a server ("you've been muted", "joined") aren't yours to take away.
        if (group.kind === 'server' && !moderator && ['mute', 'join', 'leave', 'level', 'pin', 'call', 'update'].includes(message.kind)) {
          fail(403, 'Only people who can manage messages can delete this.');
        }
        // Already deleted: nothing more to do (and no second line in the audit log).
        if (message.deleted) return { deleted: true, forEveryone: true };
        // Every message deleted in a server shows in its audit log, with what it said (cut short) and its picture,
        // which only the audit log's readers (moderators) can still see.
        if (group.kind === 'server' && !message.kind) {
          const whose = message.user_id === req.user.id ? 'their own message' : `a message by ${shownName(q.usernameOf.get(message.user_id)?.username ?? 'someone')}`;
          audit(group.id, req.user.id, `deleted ${whose} in #${channel.name}${quoteOf(message)}`, { picture: message.picture_id });
        }
        erase(message);
      } else {
        q.hide.run(req.user.id, message.id);
      }
      bump(message.channel_id);
      return { deleted: true, forEveryone: everyone };
    }));

    // The /clear command: deletes the newest messages in a server's channel for everyone (Manage messages), up to 100
    // at a time. Gives how many went.
    const MAX_CLEAR = 100;
    const newest = db.prepare('SELECT * FROM messages WHERE channel_id = ? AND deleted = 0 ORDER BY seq DESC LIMIT ?');
    app.post('/api/channels/:channelId/clear', auth, route(req => {
      const { channel, group } = channelFor(req);
      if (group.kind !== 'server' || !can(group, req.user.id, 'manage_messages')) fail(403, 'You aren’t allowed to delete other people’s messages here.');
      if (channel.kind === 'audit') fail(403, 'The audit log can’t be changed.');
      const count = Math.floor(Number(req.body.count));
      if (!Number.isFinite(count) || count < 1 || count > MAX_CLEAR) fail(400, `Clear between 1 and ${MAX_CLEAR} messages at a time.`);
      const gone = newest.all(channel.id, count);
      transaction(() => {
        for (const message of gone) {
          q.eraseMessage.run(message.id);
          q.dropReactions.run(message.id);
          dropPicturesOf(message);
        }
      });
      bump(channel.id);
      if (gone.length) audit(group.id, req.user.id, `cleared ${gone.length} message${gone.length === 1 ? '' : 's'} in #${channel.name}`);
      return { deleted: gone.length };
    }));

    // React with any emoji (or one of the server's own). With `multi` (newer apps) each emoji is toggled on its own,
    // so one person can put several on a message; the same one again takes just that one off. Without it (apps from
    // before), a new one replaces all of yours and the same one again (or an empty one) takes yours off.
    app.post('/api/messages/:messageId/react', auth, route(req => {
      const { message, group } = messageFor(req);
      if (message.deleted) fail(400, 'That message was deleted.');
      notMuted(group, req.user.id);
      // Someone you can't write to (either of you blocked the other) doesn't get your reactions either.
      if (group.kind === 'dm' && q.otherMembers.all(group.id, req.user.id).some(o => blockedBetween(req.user.id, o.user_id))) {
        fail(403, 'You can’t message this person.');
      }
      const emoji = String(req.body?.emoji ?? '');
      const multi = req.body?.multi === true;
      // A custom emoji: the server's own (:name:, in that server only), or one of yours or of a server you're in
      // (<:name:id>, anywhere). It isn't kept in your recent ones (apps from before show it as words).
      const custom = Boolean(emoji) && customEmoji(group, emoji, req.user.id);
      if (emoji && !custom && !isEmoji(emoji)) fail(400, 'Choose an emoji to react with.');
      const reaction = typeof custom === 'string' ? custom : emoji;
      const mine = q.reactionsOn.all(JSON.stringify([message.id])).filter(r => r.user_id === req.user.id).map(r => r.emoji);
      if (multi) {
        if (!reaction) fail(400, 'Choose an emoji to react with.');
        if (mine.includes(reaction)) {
          q.unreactOne.run(message.id, req.user.id, reaction);
          bump(message.channel_id);
          return { reacted: null, removed: reaction };
        }
        if (mine.length >= MAX_REACTIONS_EACH) fail(400, `You can add up to ${MAX_REACTIONS_EACH} reactions to a message.`);
        if (q.reactionKinds.get(message.id).n >= MAX_REACTION_KINDS
          && !q.reactionsOn.all(JSON.stringify([message.id])).some(r => r.emoji === reaction)) {
          fail(400, `A message can have up to ${MAX_REACTION_KINDS} different reactions.`);
        }
        if (!custom) useEmojis(req.user.id, [emoji]);
        q.react.run(message.id, req.user.id, reaction, now());
        bump(message.channel_id);
        return { reacted: reaction };
      }
      const adding = Boolean(reaction) && mine[0] !== reaction;
      if (adding && !custom) useEmojis(req.user.id, [emoji]);
      // Changing your reaction takes the old ones off first, so the new one comes last even within the same millisecond.
      q.unreact.run(message.id, req.user.id);
      if (adding) q.react.run(message.id, req.user.id, reaction, now());
      bump(message.channel_id);
      return { reacted: adding ? reaction : null };
    }));

    // The messages that tagged you, in all your servers or one (see `inbox`).
    app.get('/api/me/mentions', auth, route((req, res) => inbox(req, res)));

    // Your 5 most recently used emoji (newest first), for the reactions bar. Fewer if you haven't used 5 yet.
    app.get('/api/me/emojis', auth, route(req => ({
      emojis: q.recentEmojis.all(req.user.id, RECENT_EMOJIS).map(r => r.emoji),
    })));

    ticketRoutes(app, { auth, route, sendLimit });
    combos.routes(app, { auth, route, sendLimit });
    guessRoutes(app, { auth, route, sendLimit, adminAs, takeVideo });
    pollRoutes(app, { auth, route, sendLimit });
  }

  // ---------- Polls ----------
  // A poll is a message with a question and 2–10 options people vote on (one, or several with `multi`), open until
  // its time is up (or for good) or its creator ends it. The message's own text is a readable stand-in ("📊 Poll: …"
  // with the options) for apps from before polls, which don't know the `poll` field; newer apps show the poll instead.
  // Server channels only: DMs and group chats are end-to-end encrypted, and a poll's question and options would be
  // readable by the server, so they'd quietly be the one thing in the chat that isn't private.
  const MAX_POLL_OPTIONS = 10;
  const MAX_QUESTION = 300;
  const MAX_OPTION = 80;
  const MAX_POLL_SECONDS = 30 * 24 * 3600;
  const pq = {
    poll: db.prepare('SELECT * FROM polls WHERE message_id = ?'),
    polls: db.prepare('SELECT * FROM polls WHERE message_id IN (SELECT value FROM json_each(?))'),
    votes: db.prepare(`SELECT message_id, user_id, option FROM poll_votes
      WHERE message_id IN (SELECT value FROM json_each(?)) ORDER BY message_id, user_id`),
    insert: db.prepare('INSERT INTO polls (message_id, question, options, multi, ends_at) VALUES (?, ?, ?, ?, ?)'),
    vote: db.prepare('INSERT INTO poll_votes (message_id, user_id, option, created_at) VALUES (?, ?, ?, ?)'),
    unvote: db.prepare('DELETE FROM poll_votes WHERE message_id = ? AND user_id = ?'),
    end: db.prepare('UPDATE polls SET ended_at = ? WHERE message_id = ? AND ended_at IS NULL'),
  };
  const pollEnded = poll => poll.ended_at != null || (poll.ends_at != null && now() >= poll.ends_at);

  // The polls among these messages (message id → what the app shows): each option's votes and whether you picked
  // it, how many people voted, and when it ends or ended.
  function pollsOf(list, viewerId) {
    const found = new Map();
    const polls = pq.polls.all(list);
    if (!polls.length) return found;
    for (const poll of polls) {
      const options = JSON.parse(poll.options).map(text => ({ text, votes: 0, mine: false }));
      const ended = pollEnded(poll);
      found.set(poll.message_id, {
        question: poll.question, options, multi: Boolean(poll.multi), voters: 0, ended,
        ...(poll.ends_at != null && { endsAt: poll.ends_at }),
        ...(ended && { endedAt: poll.ended_at ?? poll.ends_at }),
      });
    }
    // The primary key groups each person's choices within a poll. Count
    // voters once without retaining every vote or rescanning for each poll.
    let previousPoll, previousUser;
    for (const v of pq.votes.iterate(list)) {
      const poll = found.get(v.message_id);
      const option = poll?.options[v.option];
      if (!option) continue;
      option.votes++;
      if (v.user_id === viewerId) option.mine = true;
      if (poll !== previousPoll || v.user_id !== previousUser) poll.voters++;
      previousPoll = poll;
      previousUser = v.user_id;
    }
    return found;
  }

  function pollFor(req) {
    const found = messageFor(req);
    const poll = found.message.deleted ? null : pq.poll.get(found.message.id);
    if (!poll) fail(404, 'That poll is gone.');
    return { ...found, poll };
  }
  const shaped = (req, id) => ({ message: shape([q.message.get(id)], req.user.id, readsEncrypted(req))[0] });

  function pollRoutes(app, { auth, route, sendLimit }) {
    // A new poll: { question, options: [2–10 words], multi?: bool, duration?: seconds (none or 0: no end) }.
    app.post('/api/channels/:channelId/polls', auth, sendLimit, route(req => {
      const { channel, group } = channelFor(req, req.params.channelId, { send: true });
      if (group.kind !== 'server') fail(400, 'Polls work in server channels only: this chat is end-to-end encrypted, and a poll wouldn’t be.');
      if (NO_MESSAGES[channel.kind]) fail(400, `#${channel.name} ${NO_MESSAGES[channel.kind]}.`);
      mayWriteIn(group, req.user.id);
      const clean = value => String(value ?? '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
      const question = clean(req.body?.question);
      if (!question || question.length > MAX_QUESTION) fail(400, `Ask a question of up to ${MAX_QUESTION} characters.`);
      const given = Array.isArray(req.body?.options) ? req.body.options.map(clean).filter(Boolean) : [];
      if (given.length < 2 || given.length > MAX_POLL_OPTIONS) fail(400, `A poll needs 2–${MAX_POLL_OPTIONS} options.`);
      if (given.some(o => o.length > MAX_OPTION)) fail(400, `Options can be up to ${MAX_OPTION} characters.`);
      if (new Set(given.map(o => o.toLowerCase())).size !== given.length) fail(400, 'Each option must be different.');
      notTooSoon(channel, group, req.user.id);
      allowedWords(group, [question, ...given].join('\n'), null, req.user.id, channel.id);
      allowedLinks(group, req.user.id, [question, ...given].join('\n'), null);
      onlyLinks(channel, group, req.user.id, [question, ...given].join('\n'));
      const duration = req.body?.duration == null ? 0 : Number(req.body.duration);
      if (!Number.isInteger(duration) || duration < 0 || (duration > 0 && duration < 60) || duration > MAX_POLL_SECONDS) {
        fail(400, 'Choose how long the poll runs (up to 30 days).');
      }
      const id = randomUUID();
      const at = now();
      // What apps from before polls show: the question and the options, and that updating lets them vote.
      const standIn = `📊 Poll: ${question}\n${given.map((o, i) => `${i + 1}. ${o}`).join('\n')}\nUpdate Destinova to vote.`;
      outbound.send(req, group, channel, standIn, () => {
        q.insertMessage.run(id, channel.id, req.user.id, standIn, null, at, null, null, 0, 0, null);
        pq.insert.run(id, question, JSON.stringify(given), req.body?.multi === true ? 1 : 0, duration ? at + duration * 1000 : null);
        saveRead(q.markRead, channel.id, req.user.id, q.message.get(id).seq, at);
      });
      setTyping(channel.id, req.user, false);
      bump(channel.id);
      onServerMessage(group, channel, req.user);
      return shaped(req, id);
    }));

    // Your vote: { options: [indexes] } replaces what you picked before (one at most unless several answers are
    // allowed); an empty list takes your vote back.
    app.put('/api/messages/:messageId/vote', auth, route(req => {
      const { message, group, poll } = pollFor(req);
      notMuted(group, req.user.id);
      if (pollEnded(poll)) fail(400, 'This poll has ended.');
      const count = JSON.parse(poll.options).length;
      const picked = Array.isArray(req.body?.options) ? [...new Set(req.body.options.map(Number))] : null;
      if (!picked || picked.some(i => !Number.isInteger(i) || i < 0 || i >= count)) fail(400, 'Choose one of the poll’s options.');
      if (!poll.multi && picked.length > 1) fail(400, 'This poll takes one answer.');
      transaction(() => {
        pq.unvote.run(message.id, req.user.id);
        for (const i of picked) pq.vote.run(message.id, req.user.id, i, now());
      });
      bump(message.channel_id);
      return shaped(req, message.id);
    }));

    // Ends a poll now: its creator, or (as they can delete it anyway) someone who can manage messages.
    app.post('/api/messages/:messageId/poll/end', auth, route(req => {
      const { message, group, poll } = pollFor(req);
      if (message.user_id !== req.user.id && !can(group, req.user.id, 'manage_messages')) fail(403, 'Only whoever made the poll can end it.');
      if (!pollEnded(poll)) {
        pq.end.run(now(), message.id);
        bump(message.channel_id);
      }
      return shaped(req, message.id);
    }));
  }

  // ---------- Tickets channels ----------
  // A tickets channel (kind 'tickets') holds bug reports, feature requests and questions instead of messages. Whoever
  // can write in it opens tickets and replies to them; those who look after its tickets (manage messages, manage
  // channels, or one of its helper roles) set their status, and the person who opened one can close it or open it
  // again. Everyone who sees the channel sees every ticket, so the same bug isn't reported twice, unless the channel
  // is private: then each person sees only their own (a support desk).
  //
  // Each server sets up its own tickets channels (whoever can manage channels): the types of ticket people choose
  // from (with a name, an icon and what to write), private or not, votes on or off, words shown above the list and in
  // the form, the roles that look after the tickets, and whether the app's version and platform go with each ticket.
  const TICKET_STATUSES = ['open', 'in_progress', 'done', 'closed'];
  const TICKET_ICONS = ['bug', 'idea', 'question', 'note', 'help', 'report', 'shop', 'person', 'shield', 'star', 'chat', 'tool'];
  const DEFAULT_TICKET_TYPES = [
    { id: 'bug', name: 'Bug', icon: 'bug', hint: 'What happened, and what did you expect? How can someone make it happen again?' },
    { id: 'feature', name: 'Feature request', icon: 'idea', hint: 'What would you like, and what would you use it for?' },
    { id: 'question', name: 'Question', icon: 'question', hint: 'What do you want to know?' },
    { id: 'other', name: 'Other', icon: 'note', hint: 'Tell us more.' },
  ];
  const MAX_TICKET_TYPES = 10;
  // A tickets channel's settings (its ticket_settings column), with the defaults for what isn't set.
  function ticketSettings(channel) {
    let saved = null;
    try {
      saved = JSON.parse(channel?.ticket_settings ?? 'null');
    } catch {}
    if (!saved || typeof saved !== 'object') saved = {};
    return {
      types: Array.isArray(saved.types) && saved.types.length ? saved.types : DEFAULT_TICKET_TYPES,
      private: saved.private === true,
      votes: saved.votes !== false,
      appInfo: saved.appInfo !== false,
      intro: typeof saved.intro === 'string' ? saved.intro : '',
      helperRoles: Array.isArray(saved.helperRoles) ? saved.helperRoles : [],
    };
  }
  // A ticket's type from what was asked for: one of the channel's types. An app from before custom types only knows
  // the default ones: what it sends goes in as the channel's first type.
  function ticketKind(settings, value) {
    if (settings.types.some(t => t.id === value)) return value;
    if (DEFAULT_TICKET_TYPES.some(t => t.id === value)) return settings.types[0].id;
    fail(400, 'Choose what kind of ticket it is.');
  }
  // The settings as the app gets them (the helper roles only for those who can change them).
  function settingsShape(settings, group, userId) {
    const shape = { ...settings };
    if (!can(group, userId, 'manage_channels')) delete shape.helperRoles;
    else {
      const roles = new Set(q.roleIds.all(group.id).map(r => r.id));
      shape.helperRoles = settings.helperRoles.filter(id => roles.has(id));
    }
    return shape;
  }
  // Settings from a request ({ types, private, votes, appInfo, intro, helperRoles }; what's left out stays as it was).
  function settingsFrom(body, current, groupId) {
    const next = { ...current };
    if (body.types !== undefined) {
      if (body.types === null) next.types = DEFAULT_TICKET_TYPES;
      else {
        if (!Array.isArray(body.types) || !body.types.length) fail(400, 'Add at least one type of ticket.');
        if (body.types.length > MAX_TICKET_TYPES) fail(400, `A tickets channel can have up to ${MAX_TICKET_TYPES} types.`);
        const ids = new Set();
        next.types = body.types.map(type => {
          const given = typeof type?.id === 'string' && /^[a-z0-9_-]{1,24}$/.test(type.id) && !ids.has(type.id) ? type.id : null;
          const id = given ?? `t${randomUUID().slice(0, 8)}`;
          ids.add(id);
          const hint = String(type?.hint ?? '').replace(/\s+/g, ' ').trim();
          if (hint.length > 200) fail(400, 'What to write for a type must be up to 200 characters.');
          return {
            id, name: text(type?.name, { min: 1, max: 30, name: 'A type’s name' }),
            icon: TICKET_ICONS.includes(type?.icon) ? type.icon : 'note', hint,
          };
        });
      }
    }
    for (const key of ['private', 'votes', 'appInfo']) {
      if (body[key] !== undefined) next[key] = body[key] === true;
    }
    if (body.intro !== undefined) next.intro = body.intro == null ? '' : longText(body.intro, { min: 0, max: 1000, name: 'The words above the tickets' });
    if (body.helperRoles !== undefined) {
      if (body.helperRoles !== null && !Array.isArray(body.helperRoles)) fail(400, 'Choose roles.');
      const roles = new Set(q.roleIds.all(groupId).map(r => r.id));
      next.helperRoles = [...new Set((body.helperRoles ?? []).map(String).filter(id => roles.has(id)))];
    }
    return next;
  }
  const tq = {
    // Most-voted first, then the most recently active. With a person (a private channel): only their tickets.
    list: db.prepare(`SELECT t.*, u.username, (SELECT COUNT(*) FROM ticket_replies r WHERE r.ticket_id = t.id AND r.kind IS NULL) AS replies,
        (SELECT COUNT(*) FROM ticket_votes v WHERE v.ticket_id = t.id) AS votes,
        EXISTS (SELECT 1 FROM ticket_votes v WHERE v.ticket_id = t.id AND v.user_id = @me) AS voted
      FROM tickets t JOIN users u ON u.id = t.user_id WHERE t.channel_id = @channel AND (@only IS NULL OR t.user_id = @only)
      ORDER BY CASE WHEN @votes THEN votes ELSE 0 END DESC, t.updated_at DESC LIMIT 500`),
    setSettings: db.prepare('UPDATE channels SET ticket_settings = ? WHERE id = ?'),
    one: db.prepare(`SELECT t.*, u.username, (SELECT COUNT(*) FROM ticket_votes v WHERE v.ticket_id = t.id) AS votes,
        EXISTS (SELECT 1 FROM ticket_votes v WHERE v.ticket_id = t.id AND v.user_id = ?) AS voted
      FROM tickets t JOIN users u ON u.id = t.user_id WHERE t.id = ?`),
    vote: db.prepare('INSERT OR IGNORE INTO ticket_votes (ticket_id, user_id, created_at) VALUES (?, ?, ?)'),
    unvote: db.prepare('DELETE FROM ticket_votes WHERE ticket_id = ? AND user_id = ?'),
    next: db.prepare('SELECT COALESCE(MAX(number), 0) + 1 AS n FROM tickets WHERE channel_id = ?'),
    newest: db.prepare('SELECT COALESCE(MAX(number), 0) AS n FROM tickets WHERE channel_id = ?'),
    insert: db.prepare(`INSERT INTO tickets (id, channel_id, user_id, number, kind, title, body, status, app_version, platform, created_at, updated_at,
        pictures) VALUES (?, ?, ?, ?, ?, ?, ?, 'open', ?, ?, ?, ?, ?)`),
    // The newest 1000, oldest first.
    replies: db.prepare(`SELECT * FROM (SELECT r.*, r.rowid AS row, u.username FROM ticket_replies r JOIN users u ON u.id = r.user_id
      WHERE r.ticket_id = ? ORDER BY r.created_at DESC, r.rowid DESC LIMIT 1000) ORDER BY created_at, row`),
    reply: db.prepare('INSERT INTO ticket_replies (id, ticket_id, user_id, kind, text, created_at, pictures) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    setPictures: db.prepare('UPDATE tickets SET pictures = ? WHERE id = ?'),
    replyPictures: db.prepare('SELECT pictures FROM ticket_replies WHERE ticket_id = ? AND pictures IS NOT NULL'),
    touch: db.prepare('UPDATE tickets SET updated_at = ? WHERE id = ?'),
    status: db.prepare('UPDATE tickets SET status = ?, updated_at = ? WHERE id = ?'),
    edit: db.prepare('UPDATE tickets SET kind = ?, title = ?, body = ?, updated_at = ?, edited_at = ? WHERE id = ?'),
    remove: db.prepare('DELETE FROM tickets WHERE id = ?'),
  };

  // Words written over several lines (a description, a reply): line breaks kept, at most two blank lines in a row.
  const longText = (value, { min = 1, max, name }) => {
    const clean = String(value ?? '').replace(/\r\n?/g, '\n').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
    if (clean.length < min || clean.length > max) fail(400, `${name} must be ${min}–${max} characters.`);
    return clean;
  };
  const shortLabel = (value, max) => (value == null ? null : String(value).trim().slice(0, max) || null);

  // Pictures and videos with a ticket or a reply: ids from the list in its `pictures` column (both kinds in the one
  // list), and as the app shows them: `pictures` and `videos` apart, so apps from before videos only see pictures.
  const MAX_TICKET_PICTURES = 6;
  const MAX_TICKET_VIDEOS = 2;
  const ticketPictureIds = value => {
    try {
      const ids = JSON.parse(value ?? '[]');
      return Array.isArray(ids) ? ids.filter(id => typeof id === 'string') : [];
    } catch {
      return [];
    }
  };
  const ticketPictures = value => ticketPictureIds(value).filter(id => !isVideo(id)).map(pictureShape).filter(Boolean);
  const ticketVideos = value => ticketPictureIds(value).filter(isVideo).map(pictureShape).filter(Boolean);
  // The pictures (?pictureIds) and videos (?videoIds) asked for: each one you uploaded to this channel and haven't sent
  // yet, or (when changing a ticket) one it already has. No files or voice messages. When changing a ticket, a kind
  // that isn't given keeps what it had (so an app from before videos keeps a ticket's videos when it changes it).
  const chosenPictures = (req, channel, { had = [] } = {}) => {
    const editing = req.method === 'PATCH';
    const pick = (given, video) => {
      if (given == null) return editing ? had.filter(id => isVideo(id) === video) : [];
      if (!Array.isArray(given)) fail(400, video ? 'Those videos aren’t valid.' : 'Those pictures aren’t valid.');
      const ids = [...new Set(given.map(String))];
      const most = video ? MAX_TICKET_VIDEOS : MAX_TICKET_PICTURES;
      if (ids.length > most) fail(400, video ? `Add up to ${most} videos.` : `Add up to ${most} pictures.`);
      for (const id of ids) {
        if (had.includes(id) && isVideo(id) === video) continue;
        const p = q.pictureInfo.get(id);
        if (!p || p.channel_id !== channel.id || p.user_id !== req.user.id || p.attached || Boolean(p.video) !== video || p.enc
          || attachmentKind(id)) {
          fail(404, video ? 'One of the videos didn’t upload. Try adding it again.' : 'One of the pictures didn’t upload. Try adding it again.');
        }
      }
      return ids;
    };
    return [...pick(req.body?.pictureIds, false), ...pick(req.body?.videoIds, true)];
  };
  const keepPictures = ids => {
    for (const id of ids) q.attachPicture.run(id);
  };
  const dropPictures = ids => {
    for (const id of ids) q.dropPicture.run(id);
  };

  // With the channel's settings: the name and icon of its type too (a type that was taken out shows as "Other").
  const ticketShape = (row, settings = null) => ({
    id: row.id, number: row.number, kind: row.kind, title: row.title, status: row.status,
    ...(settings && (type => ({ kindName: type?.name ?? 'Other', kindIcon: type?.icon ?? 'note' }))(settings.types.find(t => t.id === row.kind))),
    author: { id: row.user_id, username: row.username }, createdAt: row.created_at, updatedAt: row.updated_at,
    ...(row.edited_at && { editedAt: row.edited_at }),
    ...(row.replies != null && { replies: row.replies }),
    votes: row.votes ?? 0, voted: Boolean(row.voted),
    ...(row.app_version && { appVersion: row.app_version }), ...(row.platform && { platform: row.platform }),
    channelId: row.channel_id,
    ...(row.pictures && (ids => ({ pictureCount: ids.filter(id => !isVideo(id)).length, videoCount: ids.filter(isVideo).length }))(
      ticketPictureIds(row.pictures))),
  });

  function ticketsChannel(req, id, { send = false } = {}) {
    const found = channelFor(req, id, { send });
    if (found.channel.kind !== 'tickets') fail(400, `#${found.channel.name} isn’t a tickets channel.`);
    return found;
  }
  // Whether someone looks after a tickets channel's tickets: moderators, and its helper roles.
  function managesTickets(group, userId, channel) {
    if (can(group, userId, 'manage_messages') || can(group, userId, 'manage_channels')) return true;
    const helpers = ticketSettings(channel).helperRoles;
    if (!helpers.length || group.kind !== 'server') return false;
    const mine = new Set(q.myRoles.all(group.id, userId).map(r => r.role_id));
    return helpers.some(id => mine.has(id));
  }
  // Ticket attachments are JSON lists of server-generated IDs. Only private tickets
  // viewed by non-managers need the extra lookup, including replies by helpers.
  const ownTicketMedia = db.prepare(`SELECT 1 FROM tickets t
    WHERE t.channel_id = ? AND t.user_id = ? AND (
      EXISTS (SELECT 1 FROM json_each(t.pictures) WHERE value = ?) OR
      EXISTS (SELECT 1 FROM ticket_replies r, json_each(r.pictures) p
        WHERE r.ticket_id = t.id AND p.value = ?)
    ) LIMIT 1`);
  function checkPictureAccess(req, picture) {
    const { channel, group } = channelFor(req, picture.channel_id);
    const userId = req.user.id;
    if (!picture.attached) {
      if (picture.user_id !== userId) fail(404, 'That picture is gone.');
      return;
    }
    if (channel.kind === 'tickets' && ticketSettings(channel).private &&
        !managesTickets(group, userId, channel) && !ownTicketMedia.get(channel.id, userId, picture.id, picture.id)) {
      fail(404, 'That picture is gone.');
    }
  }
  function ticketFor(req, { send = false } = {}) {
    const ticket = tq.one.get(req.user.id, req.params.ticketId);
    if (!ticket) fail(404, 'That ticket is gone.');
    const found = ticketsChannel(req, ticket.channel_id, { send });
    const settings = ticketSettings(found.channel);
    // In a private channel, someone else's ticket is only there for those who look after them.
    if (settings.private && ticket.user_id !== req.user.id && !managesTickets(found.group, req.user.id, found.channel)) {
      fail(404, 'That ticket is gone.');
    }
    return { ticket, settings, ...found };
  }

  // Sets a ticket's status as `userId` (recorded as a 'status' reply, as in the app), with an optional reply before it.
  // Also used by the admin route that Claude closes tickets with (app.mjs). Returns false if there's no such ticket.
  function setTicketStatus(ticketId, status, userId, note = null) {
    if (!TICKET_STATUSES.includes(status)) fail(400, 'That status isn’t one of the choices.');
    const ticket = tq.one.get(userId, ticketId);
    if (!ticket) return false;
    const words = note == null || !String(note).trim() ? null : longText(note, { min: 1, max: 3000, name: 'A reply' });
    if (status === ticket.status && !words) return true;
    const at = now();
    transaction(() => {
      if (words) tq.reply.run(randomUUID(), ticket.id, userId, null, words, at, null);
      if (status !== ticket.status) {
        tq.status.run(status, at + (words ? 1 : 0), ticket.id);
        tq.reply.run(randomUUID(), ticket.id, userId, 'status', status, at + (words ? 1 : 0), null);
      } else {
        tq.touch.run(at, ticket.id);
      }
    });
    bump(ticket.channel_id);
    return true;
  }

  function ticketRoutes(app, { auth, route, sendLimit }) {
    // The channel’s tickets, the most voted first (then the most recently active), and what you may do in it.
    app.get('/api/channels/:channelId/tickets', auth, route(req => {
      const { channel, group } = ticketsChannel(req, req.params.channelId);
      const { send } = access(channel, group, req.user.id);
      // Looking at the list is reading the channel: its tickets (numbered in order) are seen up to the newest.
      // `seenUpTo` is how far you had seen before, so the app can tag the new ones.
      const seenUpTo = q.readSeq.get(channel.id, req.user.id)?.seq ?? 0;
      const newest = tq.newest.get(channel.id).n;
      if (newest > seenUpTo) saveRead(q.markRead, channel.id, req.user.id, newest, now());
      const settings = ticketSettings(channel);
      const canManage = managesTickets(group, req.user.id, channel);
      const only = settings.private && !canManage ? req.user.id : null;
      const tickets = tq.list.all({ me: req.user.id, channel: channel.id, only, votes: settings.votes ? 1 : 0 });
      return {
        tickets: tickets.map(t => ticketShape(t, settings)), canOpen: send, canManage, seenUpTo,
        settings: settingsShape(settings, group, req.user.id), canSetUp: can(group, req.user.id, 'manage_channels'),
      };
    }));

    // How the channel works (whoever can manage channels): see settingsFrom.
    app.put('/api/channels/:channelId/ticket-settings', auth, route(req => {
      const { channel, group } = ticketsChannel(req, req.params.channelId);
      allowedGroup(req, 'manage_channels', group.id);
      const settings = settingsFrom(req.body ?? {}, ticketSettings(channel), group.id);
      tq.setSettings.run(JSON.stringify(settings), channel.id);
      audit(group.id, req.user.id, `changed how tickets work in #${channel.name}`);
      bump(channel.id);
      groupChanged(group.id);
      return { settings: settingsShape(settings, group, req.user.id) };
    }));

    app.post('/api/channels/:channelId/tickets', auth, sendLimit, route(req => {
      const { channel, group } = ticketsChannel(req, req.params.channelId, { send: true });
      mayWriteIn(group, req.user.id);
      const settings = ticketSettings(channel);
      const kind = ticketKind(settings, req.body?.kind);
      const title = text(req.body?.title, { min: 3, max: 120, name: 'The title' });
      const body = longText(req.body?.body, { min: 1, max: 5000, name: 'The description' });
      // The server's rules for words and links hold in tickets as in its chats.
      allowedWords(group, title + '\n' + body, null, req.user.id, channel.id);
      allowedLinks(group, req.user.id, title + '\n' + body, null);
      const pictures = chosenPictures(req, channel);
      const id = randomUUID();
      const at = now();
      outbound.send(req, group, channel, title + '\n' + body, () => {
        const { n: number } = tq.next.get(channel.id);
        q.notRead.run(number, channel.id, number);
        tq.insert.run(id, channel.id, req.user.id, number, kind, title, body,
          settings.appInfo ? shortLabel(req.body?.appVersion, 40) : null, settings.appInfo ? shortLabel(req.body?.platform, 40) : null, at, at,
          pictures.length ? JSON.stringify(pictures) : null);
        keepPictures(pictures);
        // Your own ticket isn't new to you.
        saveRead(q.markRead, channel.id, req.user.id, tq.newest.get(channel.id).n, at);
      });
      bump(channel.id);
      groupChanged(group.id); // the channel lights up for everyone else at once
      return { ticket: ticketShape(tq.one.get(req.user.id, id), settings) };
    }));

    // One ticket: its description and replies (with its changes of status), and what you may do with it.
    app.get('/api/tickets/:ticketId', auth, route(req => {
      const { ticket, channel, group, settings } = ticketFor(req);
      const mine = ticket.user_id === req.user.id;
      return {
        ticket: { ...ticketShape(ticket, settings), body: ticket.body, pictures: ticketPictures(ticket.pictures),
          videos: ticketVideos(ticket.pictures) },
        replies: tq.replies.all(ticket.id).map(r => ({
          id: r.id, author: { id: r.user_id, username: r.username }, text: r.text, createdAt: r.created_at, ...(r.kind && { kind: r.kind }),
          ...(r.pictures && { pictures: ticketPictures(r.pictures), videos: ticketVideos(r.pictures) }),
        })),
        canReply: access(channel, group, req.user.id).send,
        canManage: managesTickets(group, req.user.id, channel),
        mine,
        settings: settingsShape(settings, group, req.user.id),
      };
    }));

    app.post('/api/tickets/:ticketId/replies', auth, sendLimit, route(req => {
      const { ticket, channel, group } = ticketFor(req, { send: true });
      mayWriteIn(group, req.user.id);
      const pictures = chosenPictures(req, channel);
      // Words, pictures and videos, or some of them.
      const words = pictures.length && !String(req.body?.text ?? '').trim() ? ''
        : longText(req.body?.text, { min: 1, max: 3000, name: 'A reply' });
      allowedWords(group, words, null, req.user.id, channel.id);
      allowedLinks(group, req.user.id, words, null);
      const at = now();
      outbound.send(req, group, channel, words, () => {
        tq.reply.run(randomUUID(), ticket.id, req.user.id, null, words, at, pictures.length ? JSON.stringify(pictures) : null);
        keepPictures(pictures);
        tq.touch.run(at, ticket.id);
      });
      bump(ticket.channel_id);
    }));

    // Its status (moderators; the person who opened it can close it or open it again), or its title and description
    // (the person who opened it, or a moderator).
    app.patch('/api/tickets/:ticketId', auth, route(req => {
      const { ticket, channel, group, settings } = ticketFor(req);
      const manager = managesTickets(group, req.user.id, channel);
      const mine = ticket.user_id === req.user.id;
      const at = now();
      if (req.body?.status !== undefined) {
        const status = TICKET_STATUSES.includes(req.body.status) ? req.body.status : fail(400, 'That status isn’t one of the choices.');
        if (!manager && !(mine && (status === 'closed' || (status === 'open' && ticket.status === 'closed')))) {
          fail(403, 'Only moderators can change a ticket’s status.');
        }
        if (!manager) notMuted(group, req.user.id);
        if (status !== ticket.status) setTicketStatus(ticket.id, status, req.user.id);
      }
      if (req.body?.title !== undefined || req.body?.body !== undefined || req.body?.kind !== undefined
        || req.body?.pictureIds !== undefined || req.body?.videoIds !== undefined) {
        if (!manager && !mine) fail(403, 'Only the person who opened it, or a moderator, can change it.');
        mayWriteIn(group, req.user.id);
        const kind = req.body.kind === undefined || req.body.kind === ticket.kind ? ticket.kind : ticketKind(settings, req.body.kind);
        const title = req.body.title === undefined ? ticket.title : text(req.body.title, { min: 3, max: 120, name: 'The title' });
        const body = req.body.body === undefined ? ticket.body : longText(req.body.body, { min: 1, max: 5000, name: 'The description' });
        if (title !== ticket.title || body !== ticket.body) {
          allowedWords(group, title + '\n' + body, null, req.user.id, channel.id);
          allowedLinks(group, req.user.id, title + '\n' + body, null);
        }
        // Its pictures and videos (when given): the ones it keeps, and new ones uploaded for it. The rest are deleted.
        const had = ticketPictureIds(ticket.pictures);
        const pictures = req.body.pictureIds === undefined && req.body.videoIds === undefined ? null
          : chosenPictures(req, channel, { had });
        outbound.send(req, group, channel, title + '\n' + body, () => {
          tq.edit.run(kind, title, body, at, at, ticket.id);
          if (pictures) {
            tq.setPictures.run(pictures.length ? JSON.stringify(pictures) : null, ticket.id);
            keepPictures(pictures.filter(id => !had.includes(id)));
            dropPictures(had.filter(id => !pictures.includes(id)));
          }
        });
      }
      bump(ticket.channel_id);
      return { ticket: ticketShape(tq.one.get(req.user.id, ticket.id), settings) };
    }));

    // Your vote for a ticket (true), or taking it back (false): one per person, the most-voted show first.
    app.put('/api/tickets/:ticketId/vote', auth, sendLimit, route(req => {
      const { ticket, group, channel, settings } = ticketFor(req);
      if (req.body?.vote === false) {
        tq.unvote.run(ticket.id, req.user.id);
      } else {
        if (!settings.votes) fail(400, `Votes are off in #${channel.name}.`);
        notMuted(group, req.user.id);
        tq.vote.run(ticket.id, req.user.id, now());
      }
      bump(ticket.channel_id);
      return { ticket: ticketShape(tq.one.get(req.user.id, ticket.id), settings) };
    }));

    app.delete('/api/tickets/:ticketId', auth, route(req => {
      const { ticket, channel, group } = ticketFor(req);
      const mine = ticket.user_id === req.user.id;
      if (!mine && !managesTickets(group, req.user.id, channel)) fail(403, 'Only the person who opened it, or a moderator, can delete it.');
      transaction(() => {
        dropPictures([...ticketPictureIds(ticket.pictures), ...tq.replyPictures.all(ticket.id).flatMap(r => ticketPictureIds(r.pictures))]);
        tq.remove.run(ticket.id);
      });
      bump(ticket.channel_id);
      if (!mine) audit(group.id, req.user.id, `deleted ticket #${ticket.number} (“${ticket.title}”) in #${channel.name}`);
    }));
  }

  // ---------- Guess-the-rank channels ----------
  // A guess channel (kind 'guess'; only Destinova's admins make one) is a game: people post a gameplay clip and say
  // which rank they were, kept hidden. Everyone else watches it and guesses the rank; once you've guessed (one guess,
  // no changing it) you see the answer and how everyone guessed. Points: 3 for the exact rank, 1 for one off.
  // Whoever can manage channels sets the list of ranks (lowest first) and words shown above the clips.
  const DEFAULT_GUESS_RANKS = ['Iron', 'Bronze', 'Silver', 'Gold', 'Platinum', 'Diamond', 'Master', 'Spec Ops', 'Elite Ops'];
  const MAX_GUESS_RANKS = 20;
  function guessSettings(channel) {
    let saved = null;
    try {
      saved = JSON.parse(channel?.guess_settings ?? 'null');
    } catch {}
    if (!saved || typeof saved !== 'object') saved = {};
    return {
      ranks: Array.isArray(saved.ranks) && saved.ranks.length ? saved.ranks : DEFAULT_GUESS_RANKS,
      intro: typeof saved.intro === 'string' ? saved.intro : '',
      // Each clip's rank is checked with Critical Ops' API: the poster gives their in-game name, and the rank has to
      // be that player's current or highest rank this season (the game's ranks 1–9 are this list's 1st–9th).
      checkCops: saved.checkCops !== false,
    };
  }
  // A Critical Ops player looked up for a clip, with the ranks they can post as (indexes in the channel's list, null
  // when unranked or not in the list): their current rank and their highest this season.
  async function copsRanks(name, settings) {
    const clean = copsName(name);
    if (!clean) fail(400, 'Type your Critical Ops name (as it is in the game).');
    if (!copsPlayer) fail(503, 'Ranks can’t be checked with Critical Ops right now.');
    let player;
    try {
      player = await copsPlayer(clean);
    } catch (error) {
      if (error.busy) fail(503, 'Critical Ops is busy right now. Try again in a minute.');
      fail(502, 'Couldn’t reach Critical Ops to check your rank. Try again in a moment.');
    }
    if (!player) fail(404, `There’s no Critical Ops player called ${clean}.`);
    const index = n => (Number.isInteger(n) && n >= 1 && n <= settings.ranks.length ? n - 1 : null);
    return {
      name: player.name || clean, id: player.id == null ? null : String(player.id), level: player.level ?? 0,
      current: index(player.ranked?.rank), highest: index(player.ranked?.highestRank),
    };
  }
  const gq = {
    list: db.prepare(`SELECT g.*, u.username, (SELECT gr.name FROM channels ch JOIN groups gr ON gr.id = ch.group_id WHERE ch.id = g.channel_id) AS server_name, (SELECT COUNT(*) FROM guess_guesses x WHERE x.clip_id = g.id) AS guesses,
        (SELECT rank FROM guess_guesses x WHERE x.clip_id = g.id AND x.user_id = @me) AS my_guess
      FROM guess_clips g JOIN users u ON u.id = g.user_id WHERE g.channel_id = @channel
        AND (g.feed IS NULL OR g.user_id = @me)
        AND (g.imported = 1 OR NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = g.user_id))
      ORDER BY g.number DESC LIMIT 500`),
    one: db.prepare(`SELECT g.*, u.username, (SELECT gr.name FROM channels ch JOIN groups gr ON gr.id = ch.group_id WHERE ch.id = g.channel_id) AS server_name, (SELECT COUNT(*) FROM guess_guesses x WHERE x.clip_id = g.id) AS guesses,
        (SELECT rank FROM guess_guesses x WHERE x.clip_id = g.id AND x.user_id = ?) AS my_guess
      FROM guess_clips g JOIN users u ON u.id = g.user_id WHERE g.id = ?`),
    spread: db.prepare('SELECT rank, COUNT(*) AS n FROM guess_guesses WHERE clip_id = ? GROUP BY rank'),
    next: db.prepare('SELECT COALESCE(MAX(number), 0) + 1 AS n FROM guess_clips WHERE channel_id = ?'),
    // The newest clip others can see (one still having its kill feed taken out isn't read yet).
    newest: db.prepare('SELECT COALESCE(MAX(number), 0) AS n FROM guess_clips WHERE channel_id = ? AND feed IS NULL'),
    insert: db.prepare(`INSERT INTO guess_clips (id, channel_id, user_id, number, video, rank, note, created_at, ign, player_id, checked, feed, fingerprint, imported)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    fingerprints: db.prepare('SELECT number, fingerprint FROM guess_clips WHERE channel_id = ? AND fingerprint IS NOT NULL'),
    noFingerprint: db.prepare('SELECT id, video FROM guess_clips WHERE fingerprint IS NULL ORDER BY created_at DESC LIMIT 2000'),
    setFingerprint: db.prepare('UPDATE guess_clips SET fingerprint = ? WHERE id = ? AND fingerprint IS NULL'),
    setFeed: db.prepare('UPDATE guess_clips SET feed = ? WHERE id = ?'),
    pendingFeeds: db.prepare("SELECT id, video, channel_id FROM guess_clips WHERE feed = 'pending'"),
    guess: db.prepare('INSERT OR IGNORE INTO guess_guesses (clip_id, user_id, rank, created_at) VALUES (?, ?, ?, ?)'),
    remove: db.prepare('DELETE FROM guess_clips WHERE id = ?'),
    setSettings: db.prepare('UPDATE channels SET guess_settings = ? WHERE id = ?'),
    // Everyone's points over the channel's clips: 3 for the exact rank, 1 for one off.
    board: db.prepare(`SELECT x.user_id, u.username,
        SUM(CASE WHEN x.rank = g.rank THEN 3 WHEN ABS(x.rank - g.rank) = 1 THEN 1 ELSE 0 END) AS points,
        SUM(x.rank = g.rank) AS exact, COUNT(*) AS guesses
      FROM guess_guesses x JOIN guess_clips g ON g.id = x.clip_id JOIN users u ON u.id = x.user_id
      WHERE g.channel_id = ? GROUP BY x.user_id ORDER BY points DESC, exact DESC, guesses ASC LIMIT 50`),
  };
  // A clip as the app shows it. Its rank (the answer) and how everyone guessed only once you've guessed, or for your own.
  // A clip brought in with the site's key (imported) is the server's, nobody's own: everyone can guess it, and it
  // shows the server's name as who posted it.
  function clipShape(row, settings, userId) {
    const mine = !row.imported && row.user_id === userId;
    const revealed = mine || row.my_guess != null;
    let spread = null;
    if (revealed) {
      spread = settings.ranks.map(() => 0);
      for (const { rank, n } of gq.spread.all(row.id)) if (rank >= 0 && rank < spread.length) spread[rank] = n;
    }
    return {
      // Who posted it only once the rank is out: it would give the rank away. Apps from before 0.1.35 show
      // "by <name>", so they get a stand-in name (they need the fields).
      id: row.id, number: row.number,
      author: !revealed ? { id: '', username: 'Someone' } : row.imported ? { id: '', username: row.server_name ?? 'Destinova' }
        : { id: row.user_id, username: row.username },
      createdAt: row.created_at,
      video: pictureShape(row.video), note: row.note, guesses: row.guesses ?? 0, mine,
      ...(row.my_guess != null && { myGuess: row.my_guess }),
      // Checked with Critical Ops. The player's name only once the rank is out (it would give the rank away).
      ...(row.checked && { checked: true }),
      // Your own clip while its kill feed is being taken out ('pending'), or when that failed ('failed').
      ...(row.feed && mine && { feed: row.feed }),
      ...(revealed && { rank: row.rank, spread, ...(row.ign && { ign: row.ign }) }),
    };
  }
  function guessChannel(req, id, { send = false } = {}) {
    const found = channelFor(req, id, { send });
    if (found.channel.kind !== 'guess') fail(400, `#${found.channel.name} isn’t a guess-the-rank channel.`);
    return found;
  }
  // Every guess-the-rank channel, for bringing clips in with the site's key (app.mjs): where it is, its ranks (a
  // clip's rank is an index in them) and its server's owner.
  gq.channels = db.prepare(`SELECT c.id, c.name, c.guess_settings, g.name AS server, u.username AS owner,
      (SELECT COUNT(*) FROM guess_clips x WHERE x.channel_id = c.id) AS clips
    FROM channels c JOIN groups g ON g.id = c.group_id LEFT JOIN users u ON u.id = g.owner_id WHERE c.kind = 'guess'`);
  const guessChannels = () => gq.channels.all().map(c => ({
    id: c.id, name: c.name, server: c.server, owner: c.owner, clips: c.clips, ranks: guessSettings(c).ranks }));
  const managesGuesses = (group, userId) => can(group, userId, 'manage_messages') || can(group, userId, 'manage_channels');
  function clipFor(req, { send = false } = {}) {
    const clip = gq.one.get(req.user.id, req.params.clipId);
    if (!clip) fail(404, 'That clip is gone.');
    return { clip, ...guessChannel(req, clip.channel_id, { send }) };
  }
  const rankIn = (settings, value) => {
    const rank = Number(value);
    if (!Number.isInteger(rank) || rank < 0 || rank >= settings.ranks.length) fail(400, 'Choose one of the ranks.');
    return rank;
  };

  // Takes the kill feed (the players' names) out of a clip's video; others see the clip once that's done. Clips left
  // waiting when the server stopped are done again when it starts. That also makes the video smaller; one that is kept
  // as it was sent (nothing to hide, or it couldn't be done) is made smaller after all.
  function hideFeed(clipId, video, channelId) {
    media.hideKillFeed(video).then(result => {
      if (result !== 'hidden') media.compressLater(video);
      if (gq.setFeed.run(result === 'failed' ? 'failed' : null, clipId).changes === 0) return;
      bump(channelId);
      const group = q.channel.get(channelId)?.group_id;
      if (group) groupChanged(group);
    }, error => {
      console.error(`Clip ${clipId}'s kill feed:`, error.message);
      media.compressLater(video);
    });
  }
  // The same clip twice in a channel (also made smaller or re-encoded: see media.mjs sameClip) isn't taken.
  async function fingerprintOf(video, channelId) {
    const print = media?.fingerprint ? await media.fingerprint(video).catch(() => null) : null;
    const twin = print && gq.fingerprints.all(channelId).find(clip => sameClip(clip.fingerprint, print));
    if (twin) fail(409, `That clip is already here (clip #${twin.number}). Post another one.`);
    return print;
  }
  // Clips from before fingerprints (or posted while theirs couldn't be made) get one, a while after the server starts.
  if (media?.fingerprint) {
    setTimeout(async () => {
      if (db.isOpen === false) return;
      for (const clip of gq.noFingerprint.all()) {
        const print = await media.fingerprint(clip.video, { background: true }).catch(() => null);
        if (db.isOpen === false) return;
        if (print) gq.setFingerprint.run(print, clip.id);
      }
    }, 60e3).unref?.();
  }
  if (media?.hidesKillFeed) {
    setTimeout(() => {
      if (db.isOpen === false) return;
      for (const clip of gq.pendingFeeds.all()) hideFeed(clip.id, clip.video, clip.channel_id);
    }, 30e3).unref?.();
  }

  function guessRoutes(app, { auth, route, sendLimit, adminAs, takeVideo }) {
    // The channel's clips (newest first), the leaderboard, and what you may do.
    app.get('/api/channels/:channelId/guess', auth, route(req => {
      const { channel, group } = guessChannel(req, req.params.channelId);
      const { send } = access(channel, group, req.user.id);
      const seenUpTo = q.readSeq.get(channel.id, req.user.id)?.seq ?? 0;
      const newest = gq.newest.get(channel.id).n;
      if (newest > seenUpTo) saveRead(q.markRead, channel.id, req.user.id, newest, now());
      const settings = guessSettings(channel);
      return {
        clips: gq.list.all({ me: req.user.id, channel: channel.id }).map(c => clipShape(c, settings, req.user.id)),
        board: gq.board.all(channel.id).map(r => ({
          user: { id: r.user_id, username: r.username }, points: r.points, exact: r.exact, guesses: r.guesses,
        })),
        settings, seenUpTo, canPost: send, canManage: managesGuesses(group, req.user.id),
        canSetUp: can(group, req.user.id, 'manage_channels'),
      };
    }));

    // Looks up a Critical Ops player before posting (?name=): their name, level, and the ranks they can post as.
    app.get('/api/channels/:channelId/guess/player', auth, sendLimit, route(async req => {
      const { channel } = guessChannel(req, req.params.channelId, { send: true });
      return { player: await copsRanks(req.query.name, guessSettings(channel)) };
    }));

    // The ranks to choose from (lowest first) and the words above the clips (whoever can manage channels).
    app.put('/api/channels/:channelId/guess-settings', auth, route(req => {
      const { channel, group } = guessChannel(req, req.params.channelId);
      allowedGroup(req, 'manage_channels', group.id);
      const next = guessSettings(channel);
      if (req.body?.ranks !== undefined) {
        if (req.body.ranks === null) next.ranks = DEFAULT_GUESS_RANKS;
        else {
          if (!Array.isArray(req.body.ranks) || req.body.ranks.length < 2) fail(400, 'Add at least two ranks.');
          if (req.body.ranks.length > MAX_GUESS_RANKS) fail(400, `Up to ${MAX_GUESS_RANKS} ranks.`);
          next.ranks = req.body.ranks.map(r => text(r, { min: 1, max: 24, name: 'A rank’s name' }));
        }
      }
      if (req.body?.intro !== undefined) {
        next.intro = req.body.intro == null ? '' : longText(req.body.intro, { min: 0, max: 1000, name: 'The words above the clips' });
      }
      if (req.body?.checkCops !== undefined) next.checkCops = req.body.checkCops === true;
      gq.setSettings.run(JSON.stringify(next), channel.id);
      audit(group.id, req.user.id, `changed the ranks in #${channel.name}`);
      bump(channel.id);
      return { settings: next };
    }));

    // A clip to guess: { videoId (uploaded to this channel first), rank (index in the ranks), note?, ign }. With the
    // Critical Ops check on, ign (the in-game name) is needed and the rank has to be that player's current or highest.
    const postClip = route(async req => {
      const { channel, group } = guessChannel(req, req.params.channelId, { send: true });
      mayWriteIn(group, req.user.id);
      const settings = guessSettings(channel);
      const rank = rankIn(settings, req.body?.rank);
      const video = String(req.body?.videoId ?? '');
      const p = video && q.pictureInfo.get(video);
      if (!p || p.channel_id !== channel.id || p.user_id !== req.user.id || p.attached || !p.video || p.enc || attachmentKind(video)) {
        fail(404, 'The clip didn’t upload. Try adding it again.');
      }
      const note = req.body?.note == null ? '' : longText(req.body.note, { min: 0, max: 300, name: 'The note' });
      if (note) {
        allowedWords(group, note, null, req.user.id, channel.id);
        allowedLinks(group, req.user.id, note, null);
      }
      const print = await fingerprintOf(video, channel.id);
      let player = null;
      if (req.imported) {
        // Brought in with the site's key: the rank is as the clip's own post said, not checked with Critical Ops.
        const ign = String(req.body?.ign ?? '').trim().replace(/^@/, '').slice(0, 40);
        if (ign) player = { name: ign, id: null, unchecked: true };
      } else if (settings.checkCops) {
        player = await copsRanks(req.body?.ign, settings);
        if (player.current == null && player.highest == null) fail(400, `${player.name} has no rank yet this season.`);
        if (rank !== player.current && rank !== player.highest) {
          const current = player.current == null ? 'unranked' : settings.ranks[player.current];
          const best = player.highest != null && player.highest !== player.current ? ` (highest this season: ${settings.ranks[player.highest]})` : '';
          fail(400, `Critical Ops says ${player.name} is ${current}${best}. Choose that rank.`);
        }
      }
      // The video may have been taken by someone else meanwhile (the lookups waited): check it again.
      if (q.pictureInfo.get(video)?.attached) fail(404, 'The clip didn’t upload. Try adding it again.');
      const id = randomUUID();
      const at = now();
      const write = () => {
        const { n: number } = gq.next.get(channel.id);
        q.notRead.run(number, channel.id, number);
        gq.insert.run(id, channel.id, req.user.id, number, video, rank, note, at,
          player?.name ?? null, player?.id ?? null, player && !player.unchecked ? 1 : 0, media?.hidesKillFeed ? 'pending' : null, print, req.imported ? 1 : 0);
        q.attachPicture.run(video);
        if (!req.imported) saveRead(q.markRead, channel.id, req.user.id, gq.newest.get(channel.id).n, at);
      };
      // An import has no sign-in of its own for the sending guard to check.
      if (req.imported) transaction(write);
      else outbound.send(req, group, channel, note, write);
      bump(channel.id);
      groupChanged(group.id);
      if (media?.hidesKillFeed) hideFeed(id, video, channel.id);
      return { clip: clipShape(gq.one.get(req.user.id, id), settings, req.user.id) };
    });
    app.post('/api/channels/:channelId/guess', auth, sendLimit, postClip);

    // Bringing clips in from elsewhere (e.g. the owner's Discord server) with the site's key instead of a sign-in:
    // the same two steps. They're kept under the server's owner (or the account named in ?as=, which has to be able to
    // post in the channel) but shown as the server's own (see clipShape). Only into a guess-the-rank channel. The rank
    // isn't checked with Critical Ops (see postClip).
    if (adminAs) {
      const guessOnly = (req, res, next) => {
        try {
          guessChannel(req, req.params.channelId, { send: true });
          next();
        } catch (error) {
          next(error);
        }
      };
      app.post('/api/admin/guess/:channelId/videos', adminAs, guessOnly, takeVideo);
      app.post('/api/admin/guess/:channelId/clips', adminAs, guessOnly, postClip);
      // Taking one of those back out (e.g. to bring it in again after a fix): only a clip that was brought in.
      app.delete('/api/admin/guess/:channelId/clips/:clipId', adminAs, guessOnly, route(req => {
        const clip = gq.one.get(req.user.id, req.params.clipId);
        if (!clip || clip.channel_id !== req.params.channelId || !clip.imported) fail(404, 'That clip is gone, or wasn’t brought in.');
        transaction(() => {
          q.dropPicture.run(clip.video);
          gq.remove.run(clip.id);
        });
        bump(clip.channel_id);
        return { removed: clip.number };
      }));
    }

    // Your guess for a clip: { rank }. One each, not on your own clip; gives the clip with its answer.
    app.put('/api/guess-clips/:clipId/guess', auth, sendLimit, route(req => {
      const { clip, channel, group } = clipFor(req);
      if (!clip.imported && clip.user_id === req.user.id) fail(400, 'That’s your own clip.');
      notMuted(group, req.user.id);
      const settings = guessSettings(channel);
      gq.guess.run(clip.id, req.user.id, rankIn(settings, req.body?.rank), now());
      bump(channel.id);
      return { clip: clipShape(gq.one.get(req.user.id, clip.id), settings, req.user.id) };
    }));

    app.delete('/api/guess-clips/:clipId', auth, route(req => {
      const { clip, channel, group } = clipFor(req);
      const mine = !clip.imported && clip.user_id === req.user.id;
      if (!mine && !managesGuesses(group, req.user.id)) fail(403, 'Only the person who posted it, or a moderator, can delete it.');
      transaction(() => {
        q.dropPicture.run(clip.video);
        gq.remove.run(clip.id);
      });
      bump(channel.id);
      if (!mine) audit(group.id, req.user.id, `deleted clip #${clip.number} in #${channel.name}`);
    }));
  }

  // Deletes a message for everyone: its words, picture and reactions.
  function erase(message) {
    transaction(() => {
      q.eraseMessage.run(message.id);
      q.dropReactions.run(message.id);
      dropPicturesOf(message);
    });
    bump(message.channel_id);
  }

  // A line of its own in a chat rather than a message: someone joined or left a server ('join' / 'leave'), pinned a
  // message ('pin'), or a call started in a DM or group chat ('call'). Gives the message's id. `about`: the message it
  // is about (a pin's), kept in reply_to with its ping off, so it's never taken for a reply to that message's sender.
  function postNotice(channelId, userId, kind, words, { picture = null, max = MAX_TEXT, platform = null, about = null, build = null, held = false } = {}) {
    const channel = channelId && q.channel.get(channelId);
    if (!channel || channel.kind === 'combos' || !words) return null;
    const id = randomUUID();
    db.prepare('INSERT INTO messages (id, channel_id, user_id, text, reply_to, no_reply_ping, created_at, picture_id, kind, platform, build, held) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .run(id, channel.id, userId, words.slice(0, max), about, about ? 1 : 0, now(), picture, kind, platform, build, held ? 1 : 0);
    bump(channel.id);
    return id;
  }
  // ---------- Updates channels ----------
  // Update notes go into every updates channel once, as a notice of kind 'update' in the server owner's name; a
  // channel made later gets the newest. `updateNotes` (see server.mjs) is { id, version, text } or a list of them, or a
  // function giving that (read again each time). An entry with a `platform` is that platform's build (the website,
  // Windows, Android, iOS), listed by the deploy once that build has gone out: each platform gets its own post,
  // "Destinova 0.1.5 for Windows", shown only on that platform (see `viewer`). A channel that already got the notes as
  // one post (before builds were posted per platform) doesn't get them again.
  // A live release's notes are held (`updateHeld`, see releases.mjs): posted, but only shown to the owners, admins and
  // listed people until the owner greenlights that platform; releaseHeldUpdates then puts them out for everyone.
  const PLATFORM_NAMES = { web: 'on the web', windows: 'for Windows', android: 'for Android', ios: 'for iOS' };
  const uq = {
    channels: db.prepare(`SELECT c.id, g.id AS group_id, g.owner_id FROM channels c JOIN groups g ON g.id = c.group_id
      WHERE c.kind = 'updates' AND NOT EXISTS (SELECT 1 FROM update_posts p WHERE p.channel_id = c.id AND p.notes_id IN (?, ?))`),
    posted: db.prepare('INSERT OR IGNORE INTO update_posts (channel_id, notes_id, posted_at) VALUES (?, ?, ?)'),
    everyChannel: db.prepare("SELECT id FROM channels WHERE kind = 'updates'"),
    // The posts for one platform and version (same first line), newest first.
    sameVersion: db.prepare(`SELECT id, held FROM messages WHERE channel_id = ? AND kind = 'update' AND deleted = 0
      AND platform = ? AND substr(text, 1, ?) = ? ORDER BY seq DESC`),
    setHeld: db.prepare('UPDATE messages SET held = ? WHERE id = ?'),
  };
  // Edited notes for a version that already has a post (another build of the same release) replace it: only the newest
  // post stays. While the newest is held, the one everyone already had stays for whoever can't see the held one yet
  // (`held` 2), and goes at the greenlight.
  function replaceOlderPosts(channelId, platform, words) {
    const head = `${words.split('\n')[0]}\n`;
    let out = false; // whether a newer post than this one is out for everyone
    let changed = false;
    for (const [i, post] of uq.sameVersion.all(channelId, platform, head.length, head).entries()) {
      const held = post.held === 1;
      const want = held ? 1 : i > 0 ? 2 : 0;
      if (out || (held && i > 0)) q.eraseMessage.run(post.id);
      else if (post.held !== want) uq.setHeld.run(want, post.id);
      else { out ||= !held; continue; }
      out ||= !held;
      changed = true;
    }
    if (changed) bump(channelId);
  }
  function shareUpdate() {
    const current = typeof updateNotes === 'function' ? updateNotes() : updateNotes;
    const list = (Array.isArray(current) ? current : [current]).filter(notes => notes?.id && notes.text);
    let count = 0;
    for (const notes of list) {
      const key = notes.platform ? `${notes.id}:${notes.platform}` : notes.id;
      const where = PLATFORM_NAMES[notes.platform];
      const words = `${appTitle}${notes.version ? ` ${notes.version}` : ''}${where ? ` ${where}` : ''}\n\n${notes.text}`;
      const channels = uq.channels.all(key, notes.id);
      const held = channels.length > 0 && Boolean(notes.platform) && updateHeld(notes);
      for (const { id, group_id, owner_id } of channels) {
        transaction(() => {
          // An app's post only reaches apps with that build (`build`, see viewerHasBuild); the website's reaches all.
          const build = notes.platform && notes.platform !== 'web' && Number.isSafeInteger(notes.build) ? notes.build : null;
          postNotice(id, owner_id, 'update', words, { max: 8000, platform: notes.platform ?? null, build, held });
          uq.posted.run(id, key, now());
        });
        groupChanged(group_id); // followers' apps hear of it (a notification)
      }
      count += channels.length;
      // Every time, not only for a new post: channels that got both before edited notes replaced a released post.
      if (notes.platform) for (const { id } of uq.everyChannel.all()) transaction(() => replaceOlderPosts(id, notes.platform, words));
    }
    return count;
  }

  // The owner greenlit [platform] (releases.mjs): its held update posts go out for everyone. Each is posted again as
  // a new message (and the held one deleted, as a message deleted for everyone is), so it's new and unread for everyone and followers get the usual
  // notification, even those who have read the channel since it was posted.
  function releaseHeldUpdates(platform) {
    const posts = db.prepare(`SELECT m.id, m.channel_id, m.user_id, m.text, m.build, c.group_id FROM messages m
      JOIN channels c ON c.id = m.channel_id WHERE m.kind = 'update' AND m.held = 1 AND m.deleted = 0 AND m.platform = ?
      ORDER BY m.seq`).all(platform);
    const groups = new Set();
    for (const post of posts) {
      transaction(() => {
        q.eraseMessage.run(post.id);
        postNotice(post.channel_id, post.user_id, 'update', post.text, { max: 8000, platform, build: post.build });
        replaceOlderPosts(post.channel_id, platform, post.text);
      });
      groups.add(post.group_id);
    }
    for (const id of groups) groupChanged(id); // followers' apps hear of it (a notification)
    return posts.length;
  }

  // Rewords a notice, e.g. a call's once it has ended.
  function updateNotice(messageId, words) {
    const row = db.prepare('SELECT channel_id FROM messages WHERE id = ? AND kind IS NOT NULL').get(messageId);
    if (!row) return;
    db.prepare('UPDATE messages SET text = ? WHERE id = ?').run(words.slice(0, MAX_TEXT), messageId);
    bump(row.channel_id);
  }

  // For /api/live: a channel's mark and its waiters, if `req`'s person may read it (throws if not).
  function liveChannel(req, id) {
    channelFor(req, id);
    return { mark: markOf(id), entry: liveOf(id) };
  }

  // Whether [userId] can see the channel [channelId] of the server [groupId].
  function canView(channelId, groupId, userId) {
    const channel = channelId && q.channel.get(channelId);
    const group = q.group.get(groupId);
    return Boolean(channel && group && channel.group_id === group.id && access(channel, group, userId).view);
  }
  /// Whether everyone in the server [groupId] sees the channel [channelId]: it isn't private to some roles, isn't in a
  /// private category and isn't an audit log (where new people can be sent when they join with the invite).
  function isPublic(channelId, groupId) {
    const channel = channelId && q.channel.get(channelId);
    if (!channel || channel.group_id !== groupId || ['audit', 'com-log', 'combos'].includes(kindOf(channel)) || roleList(channel.view_roles)) return false;
    return !(channel.category_id && roleList(q.categoryRoles.get(channel.category_id)?.view_roles));
  }
  // COM deletes the channel and messages with the match, then wakes pending readers after commit.
  function forgetChannel(id) {
    bump(id);
    live.delete(id);
  }
  return { routes, combosEnabled: combos.enabled, channelFor, forgetChannel, canView, isPublic, seesPlace, prepareVisibility, joinsRoom, viewRolesIn, viewRolesOf, liveChannel, erase, postNotice, postCreatorAlert, audit, importChannel, categoryOf, MAX_CHANNELS, shareUpdate, releaseHeldUpdates, updateNotice, channelsFor, hasUnread, markGroupRead, unreadOf, unreadIn, serverBadges, readAllIn, addFirstChannel, firstChannel, inboxPreviews, changed: id => id && bump(id), viewChanged, wakeAll: () => lives.wakeAll(), reactionEmojis, setTicketStatus, guessChannels };
}
