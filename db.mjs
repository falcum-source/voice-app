// The app's own data: accounts, profile pictures, sign-in sessions, groups, voice rooms, text channels and messages, friends, blocks and reports.
// Kept in one SQLite file (DATA_DIR/destinova.db) so the server needs no separate database.
import { DatabaseSync } from 'node:sqlite';
import { randomUUID } from 'node:crypto';
import { chmodSync, existsSync, mkdirSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Worker } from 'node:worker_threads';

export function openDatabase(dataDir) {
  let file = ':memory:';
  if (dataDir !== ':memory:') {
    mkdirSync(dataDir, { recursive: true, mode: 0o700 });
    file = join(dataDir, 'destinova.db');
  }
  const db = new DatabaseSync(file);
  if (file !== ':memory:') {
    for (const suffix of ['', '-wal', '-shm', '-journal']) if (existsSync(file + suffix)) chmodSync(file + suffix, 0o600);
  }
  // A live update opens the database while the server it replaces is still writing to it: changes made here wait for
  // such a write to end instead of failing. Put back at the end, so requests never hold everyone up waiting.
  const wait = db.prepare('PRAGMA busy_timeout').get().timeout;
  db.exec('PRAGMA busy_timeout = 3000');
  // The first gigabyte of the file is read through the system's own file cache (a memory map) instead of being copied
  // into SQLite's 2 MB cache again for almost every request. That memory shows up as the server's, but it's the file
  // cache's: the system takes it back when something else needs it. In exchange, a disk that fails to read ends the
  // server (systemd starts it again) rather than one request.
  if (file !== ':memory:') db.exec('PRAGMA mmap_size = 1073741824');
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA foreign_keys = ON;
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL UNIQUE COLLATE NOCASE,
      username TEXT NOT NULL UNIQUE COLLATE NOCASE,
      password TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS game_history_enabled (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
    );
    CREATE TABLE IF NOT EXISTS game_play (
      user_id TEXT NOT NULL REFERENCES game_history_enabled(user_id) ON DELETE CASCADE,
      name TEXT NOT NULL, started INTEGER NOT NULL, ended INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS game_play_user ON game_play(user_id, ended);
    CREATE INDEX IF NOT EXISTS game_play_expiry ON game_play(ended);
    CREATE TABLE IF NOT EXISTS authenticators (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      secret BLOB NOT NULL,
      recovery TEXT,
      last_step INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS sessions (
      token_hash TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      used_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS groups (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      invite_code TEXT NOT NULL UNIQUE,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS members (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      joined_at INTEGER NOT NULL,
      PRIMARY KEY (group_id, user_id)
    );
    CREATE TABLE IF NOT EXISTS bans (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY (group_id, user_id)
    );
    CREATE TABLE IF NOT EXISTS rooms (
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS blocks (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      blocked_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY (user_id, blocked_id)
    );
    CREATE TABLE IF NOT EXISTS reports (
      id TEXT PRIMARY KEY,
      reporter_id TEXT REFERENCES users(id) ON DELETE SET NULL,
      target_id TEXT REFERENCES users(id) ON DELETE SET NULL,
      target_name TEXT NOT NULL,
      group_id TEXT,
      reason TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      resolved_at INTEGER
    );
    -- Sign-ups waiting for the emailed code. The account is only created once the code is entered.
    CREATE TABLE IF NOT EXISTS pending_signups (
      email TEXT PRIMARY KEY COLLATE NOCASE,
      username TEXT NOT NULL,
      password TEXT NOT NULL,
      code_hash TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS password_resets (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      code_hash TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0
    );
    -- Friends: a request waits in friend_requests until it's accepted, then both people get a friends row.
    CREATE TABLE IF NOT EXISTS friend_requests (
      from_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      to_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (from_id, to_id)
    );
    CREATE TABLE IF NOT EXISTS friends (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      friend_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (user_id, friend_id)
    );
    CREATE TABLE IF NOT EXISTS stories (
      id TEXT PRIMARY KEY,
      author TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      expires INTEGER NOT NULL,
      type TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS stories_author ON stories(author, expires, id);
    CREATE INDEX IF NOT EXISTS stories_expiry ON stories(expires);
    CREATE TABLE IF NOT EXISTS story_views (
      story TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
      viewer TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY(story, viewer)
    );
    -- Keep server posts outside stories. An older process sharing this database during an
    -- update would otherwise serve them to the uploader's friends.
    CREATE TABLE IF NOT EXISTS server_stories (
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      author TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      expires INTEGER NOT NULL,
      type TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS server_stories_group ON server_stories(group_id, expires);
    CREATE INDEX IF NOT EXISTS server_stories_expiry ON server_stories(expires);
    CREATE TABLE IF NOT EXISTS server_story_views (
      story TEXT NOT NULL REFERENCES server_stories(id) ON DELETE CASCADE,
      viewer TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY(story, viewer)
    );
    -- Text channels: each group has its own, next to its voice rooms.
    CREATE TABLE IF NOT EXISTS channels (
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );
    -- Messages in a text channel, numbered in the order they were sent (seq). One deleted for everyone keeps its row,
    -- emptied, so replies to it can say "Message deleted".
    CREATE TABLE IF NOT EXISTS messages (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      text TEXT NOT NULL,
      reply_to TEXT REFERENCES messages(id) ON DELETE SET NULL,
      created_at INTEGER NOT NULL,
      edited_at INTEGER,
      deleted INTEGER NOT NULL DEFAULT 0
    );
    -- Reactions: each person can put several different emojis on a message (each one once).
    CREATE TABLE IF NOT EXISTS reactions (
      message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      emoji TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (message_id, user_id, emoji)
    );
    -- How far each person has read in each channel (the seq of the newest message they've seen).
    CREATE TABLE IF NOT EXISTS channel_reads (
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      seq INTEGER NOT NULL,
      at INTEGER NOT NULL,
      PRIMARY KEY (channel_id, user_id)
    );
    -- Messages someone deleted only for themselves.
    CREATE TABLE IF NOT EXISTS hidden_messages (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
      PRIMARY KEY (user_id, message_id)
    );
    -- The emoji each person used last (reacting, or in messages they sent), for their reactions bar.
    CREATE TABLE IF NOT EXISTS recent_emojis (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      emoji TEXT NOT NULL,
      used_at INTEGER NOT NULL,
      PRIMARY KEY (user_id, emoji)
    );
    -- Profile pictures: a small square image per person, kept apart from users so lists of people stay light.
    CREATE TABLE IF NOT EXISTS avatars (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      image BLOB NOT NULL,
      type TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    );
    -- The first frame of a moving profile picture (a GIF), made by picture-copies.mjs: what the apps show of it nearly
    -- everywhere. Without an image: that picture has none, it's sent itself. It goes with the picture it's from.
    CREATE TABLE IF NOT EXISTS avatar_stills (
      user_id TEXT PRIMARY KEY REFERENCES avatars(user_id) ON DELETE CASCADE,
      updated_at INTEGER NOT NULL,
      image BLOB
    );
    CREATE TRIGGER IF NOT EXISTS avatar_still_gone AFTER UPDATE ON avatars
      BEGIN DELETE FROM avatar_stills WHERE user_id = OLD.user_id; END;
    CREATE INDEX IF NOT EXISTS channels_by_group ON channels(group_id);
    -- Role pings start with @, but survive edits that remove the role name.
    CREATE INDEX IF NOT EXISTS messages_by_mention ON messages(channel_id, seq)
      WHERE deleted = 0 AND (instr(text, '@') > 0 OR reply_to IS NOT NULL OR edited_at IS NOT NULL);
    CREATE INDEX IF NOT EXISTS messages_by_channel ON messages(channel_id, seq);
    -- Profile cards count visible DM messages without reading their bodies.
    CREATE INDEX IF NOT EXISTS messages_by_sender ON messages(channel_id, user_id) WHERE deleted = 0;
    CREATE INDEX IF NOT EXISTS friend_requests_to ON friend_requests(to_id);
    CREATE INDEX IF NOT EXISTS members_by_user ON members(user_id);
    CREATE INDEX IF NOT EXISTS rooms_by_group ON rooms(group_id);
  `);
  // Reactions used to be one per person per message (keyed on message and person): rebuild the table keyed on the
  // emoji too, keeping everyone's reactions and their order.
  if (db.prepare("SELECT COUNT(*) AS n FROM pragma_table_info('reactions') WHERE pk > 0").get().n === 2) {
    db.exec('BEGIN');
    try {
      db.exec(`CREATE TABLE reactions_multi (
          message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
          user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
          emoji TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          PRIMARY KEY (message_id, user_id, emoji)
        );
        INSERT OR IGNORE INTO reactions_multi (message_id, user_id, emoji, created_at)
          SELECT r.message_id, r.user_id, r.emoji, r.created_at FROM reactions r
          WHERE EXISTS (SELECT 1 FROM messages m WHERE m.id = r.message_id) AND EXISTS (SELECT 1 FROM users u WHERE u.id = r.user_id)
          ORDER BY r.created_at, r.rowid;
        DROP TABLE reactions;
        ALTER TABLE reactions_multi RENAME TO reactions;`);
      db.exec('COMMIT');
    } catch (e) {
      db.exec('ROLLBACK');
      throw e;
    }
  }
  if (!db.prepare('PRAGMA table_info(stories)').all().some(column => column.name === 'official')) {
    db.exec('ALTER TABLE stories ADD COLUMN official INTEGER NOT NULL DEFAULT 0');
  }
  // A "group" row is a server ('server'), a one-to-one DM ('dm') or a group chat in DMs ('group'). DMs and group
  // chats have one text channel and no voice rooms or invite code use; their members are in the same members table.
  if (!db.prepare('PRAGMA table_info(groups)').all().some(column => column.name === 'kind')) {
    db.exec("ALTER TABLE groups ADD COLUMN kind TEXT NOT NULL DEFAULT 'server'");
  }
  db.exec(`CREATE INDEX IF NOT EXISTS groups_by_kind ON groups(kind)`);
  // A server's custom invite link (set by a site admin), kept beside its usual invite code: both lead to the server, so
  // setting one doesn't break links already shared, and a new random link doesn't drop the custom one.
  if (!db.prepare('PRAGMA table_info(groups)').all().some(column => column.name === 'custom_code')) {
    db.exec('ALTER TABLE groups ADD COLUMN custom_code TEXT');
  }
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS groups_by_custom_code ON groups(custom_code) WHERE custom_code IS NOT NULL');
  db.exec(`CREATE TABLE IF NOT EXISTS invite_requests (
    id TEXT PRIMARY KEY,
    group_id TEXT NOT NULL UNIQUE,
    user_id TEXT NOT NULL,
    code TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    FOREIGN KEY (group_id, user_id) REFERENCES members(group_id, user_id) ON DELETE CASCADE
  )`);
  // The status people choose for themselves: 'online', 'idle', 'dnd' (do not disturb) or 'offline' (show as offline).
  if (!db.prepare('PRAGMA table_info(users)').all().some(column => column.name === 'status')) {
    db.exec("ALTER TABLE users ADD COLUMN status TEXT NOT NULL DEFAULT 'online'");
  }
  // The name people see, chosen freely (spaces, capitals, emoji); null shows the name part of the username instead.
  if (!db.prepare('PRAGMA table_info(users)').all().some(column => column.name === 'display_name')) {
    db.exec('ALTER TABLE users ADD COLUMN display_name TEXT');
  }
  // Your personal "add me as a friend" link (…/add/<code>), made the first time you ask for it.
  if (!db.prepare('PRAGMA table_info(users)').all().some(column => column.name === 'friend_code')) {
    db.exec('ALTER TABLE users ADD COLUMN friend_code TEXT');
  }
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS users_by_friend_code ON users(friend_code)');
  // Pictures sent in chats. Uploaded first, then attached to the message that sends them (picture_id).
  db.exec(`CREATE TABLE IF NOT EXISTS pictures (
      id TEXT PRIMARY KEY,
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      image BLOB NOT NULL,
      type TEXT NOT NULL,
      width INTEGER NOT NULL,
      height INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      attached INTEGER NOT NULL DEFAULT 0
    )`);
  // Pictures as wide as the chat shows them, made by picture-copies.mjs when they're asked for (`w`: how wide). Without an
  // image: this one is sent itself at that width. They go with the picture, and after a month nobody asked for one.
  db.exec(`CREATE TABLE IF NOT EXISTS picture_sizes (
      picture_id TEXT NOT NULL REFERENCES pictures(id) ON DELETE CASCADE,
      w INTEGER NOT NULL,
      used_at INTEGER NOT NULL,
      size INTEGER NOT NULL,
      type TEXT,
      image BLOB,
      PRIMARY KEY (picture_id, w)
    );
    CREATE INDEX IF NOT EXISTS picture_sizes_by_use ON picture_sizes(used_at, size)`);
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'picture_id')) {
    db.exec('ALTER TABLE messages ADD COLUMN picture_id TEXT REFERENCES pictures(id) ON DELETE SET NULL');
  }
  // A message with several pictures or videos: the first is picture_id (all that apps from before albums show), the
  // rest are in more_pictures, a JSON list of their ids.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'more_pictures')) {
    db.exec('ALTER TABLE messages ADD COLUMN more_pictures TEXT');
  }
  // Videos are sent the same way as pictures, and kept with them (video = 1).
  if (!db.prepare('PRAGMA table_info(pictures)').all().some(column => column.name === 'video')) {
    db.exec('ALTER TABLE pictures ADD COLUMN video INTEGER NOT NULL DEFAULT 0');
  }
  // Files and voice messages are kept with them too: `kind` says which ('file' or 'voice'; null for a picture or
  // video), `name` is a file's name, `wave` a voice message's loudness (a digit 0-9 per bar), `duration` its length in
  // milliseconds. In encrypted chats `name` and `wave` are scrambled like the words.
  // Videos are kept as files beside the database (see media.mjs): `file` is its name there (image is then empty) and
  // `size` its length in bytes.
  // `step`: how far a video file has been made smaller (see media.mjs: 1 sharp when sent, then smaller as it gets
  // older); null for one from before (made smaller once, at the old setting) or one not made smaller.
  // `poster`: a video's first frame (a small JPEG), shown before it plays; null for an encrypted one (the server can't
  // open it) or one ffmpeg couldn't read.
  for (const [column, type] of [['kind', 'TEXT'], ['name', 'TEXT'], ['wave', 'TEXT'], ['duration', 'INTEGER'], ['file', 'TEXT'], ['size', 'INTEGER'], ['step', 'INTEGER'], ['poster', 'BLOB']]) {
    if (!db.prepare('PRAGMA table_info(pictures)').all().some(c => c.name === column)) {
      db.exec(`ALTER TABLE pictures ADD COLUMN ${column} ${type}`);
    }
  }
  // Server roles: named and coloured, given to members by the owner (or automatically when someone joins).
  db.exec(`CREATE TABLE IF NOT EXISTS roles (
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      color INTEGER NOT NULL,
      position INTEGER NOT NULL,
      auto INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS member_roles (
      role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY (role_id, user_id)
    );
    CREATE INDEX IF NOT EXISTS roles_by_group ON roles(group_id);
    CREATE INDEX IF NOT EXISTS member_roles_by_group ON member_roles(group_id, user_id);
    -- What a server says when someone joins or leaves, and in which text channel (none: off).
    CREATE TABLE IF NOT EXISTS server_settings (
      group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
      welcome_channel_id TEXT REFERENCES channels(id) ON DELETE SET NULL,
      welcome_text TEXT NOT NULL DEFAULT '',
      goodbye_channel_id TEXT REFERENCES channels(id) ON DELETE SET NULL,
      goodbye_text TEXT NOT NULL DEFAULT ''
    )`);
  // What a role lets its members do: a comma-separated list (see PERMISSIONS in app.mjs). Roles made before had none.
  if (!db.prepare('PRAGMA table_info(roles)').all().some(column => column.name === 'permissions')) {
    db.exec("ALTER TABLE roles ADD COLUMN permissions TEXT NOT NULL DEFAULT ''");
  }
  // A role's name can be a gradient: from its colour to color2 (NULL: one colour), optionally slowly moving (animated).
  if (!db.prepare('PRAGMA table_info(roles)').all().some(column => column.name === 'color2')) {
    db.exec('ALTER TABLE roles ADD COLUMN color2 INTEGER');
    db.exec('ALTER TABLE roles ADD COLUMN animated INTEGER NOT NULL DEFAULT 0');
  }
  // hidden: the role isn't shown on its members' profiles. plain: it doesn't colour their names (the next role down does).
  if (!db.prepare('PRAGMA table_info(roles)').all().some(column => column.name === 'hidden')) {
    db.exec('ALTER TABLE roles ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0');
    db.exec('ALTER TABLE roles ADD COLUMN plain INTEGER NOT NULL DEFAULT 0');
  }
  // A role's icon, shown next to its members' names: an emoji (icon) or a small picture (role_icons).
  if (!db.prepare('PRAGMA table_info(roles)').all().some(column => column.name === 'icon')) {
    db.exec('ALTER TABLE roles ADD COLUMN icon TEXT');
  }
  db.exec(`CREATE TABLE IF NOT EXISTS role_icons (
    role_id TEXT PRIMARY KEY REFERENCES roles(id) ON DELETE CASCADE,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  // A server's onboarding (Server settings → Onboarding): what someone who joins sees first. A welcome (title, text,
  // colour, button), rules to accept, and questions whose answers give roles (rules and questions are JSON). While it's
  // on, whoever joined and hasn't finished it (onboarding_members, done 0) can read but not write; their answers are kept
  // there so they can change them later.
  db.exec(`CREATE TABLE IF NOT EXISTS onboarding (
    group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
    enabled INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL DEFAULT '',
    text TEXT NOT NULL DEFAULT '',
    color INTEGER,
    button TEXT NOT NULL DEFAULT '',
    rules TEXT NOT NULL DEFAULT '[]',
    questions TEXT NOT NULL DEFAULT '[]',
    channels TEXT NOT NULL DEFAULT '[]',
    updated_at INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE IF NOT EXISTS onboarding_members (
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    done INTEGER NOT NULL DEFAULT 0,
    answers TEXT NOT NULL DEFAULT '{}',
    PRIMARY KEY (group_id, user_id)
  )`);
  // A server's own emojis, used in messages and reactions as :name: (unique in the server), and its icon.
  db.exec(`CREATE TABLE IF NOT EXISTS group_emojis (
    id TEXT PRIMARY KEY,
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    created_by TEXT,
    created_at INTEGER NOT NULL,
    UNIQUE (group_id, name)
  )`);
  // Your own emojis (on your profile): put up by you, or saved from an emoji someone used (a copy, `source_id` the
  // one it was saved from). Used anywhere as <:name:id>.
  db.exec(`CREATE TABLE IF NOT EXISTS user_emojis (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    source_id TEXT,
    created_at INTEGER NOT NULL,
    UNIQUE (user_id, name)
  )`);
  // Your favourite GIFs (GIPHY links, from the picker or a message), each in one of your named folders or in none.
  db.exec(`CREATE TABLE IF NOT EXISTS gif_folders (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at INTEGER NOT NULL
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS gif_favourites (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    url TEXT NOT NULL,
    preview TEXT NOT NULL,
    title TEXT NOT NULL DEFAULT '',
    folder_id TEXT REFERENCES gif_folders(id) ON DELETE SET NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, url)
  )`);
  // GIFs saved to favourites from a picture sent in a chat (not a link): a copy of their own, shown at a public,
  // unguessable link (/gif/<id>.gif) so the GIF can be sent like any GIF link. One per person and picture (hash).
  db.exec(`CREATE TABLE IF NOT EXISTS gif_files (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    hash TEXT NOT NULL,
    host TEXT NOT NULL,
    image BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (user_id, hash)
  )`);
  // A small moving copy of the big ones for the GIF picker, made by picture-copies.mjs (`width` and `height`: the GIF's own).
  // Without an image: that GIF is fine itself. In a table of its own: after `image` above, reading it would read all of that.
  db.exec(`CREATE TABLE IF NOT EXISTS gif_tiles (
    gif_id TEXT PRIMARY KEY REFERENCES gif_files(id) ON DELETE CASCADE,
    used_at INTEGER NOT NULL,
    width INTEGER,
    height INTEGER,
    image BLOB
  )`);
  // The picture you chose for one of your server folders in the server list (the folders themselves are in your
  // settings, under `serverFolders`). Only you see it.
  db.exec(`CREATE TABLE IF NOT EXISTS folder_pictures (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    folder_id TEXT NOT NULL,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, folder_id)
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS group_icons (
    group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  // A server's banner: a wide (16:9) picture across the top of its channel list and on its invites.
  db.exec(`CREATE TABLE IF NOT EXISTS group_banners (
    group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  // A server's soundboard: short sounds anyone in its voice rooms can play for the room (see soundboard.mjs). `key` is
  // in the address the apps' players fetch the file from, as they can't sign in; `duration` is in ms when known.
  db.exec(`CREATE TABLE IF NOT EXISTS group_sounds (
    id TEXT PRIMARY KEY,
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    emoji TEXT NOT NULL,
    audio BLOB NOT NULL,
    type TEXT NOT NULL,
    key TEXT NOT NULL,
    duration INTEGER,
    created_by TEXT,
    created_at INTEGER NOT NULL
  )`);
  // All a server's list of sounds shows, so every look at a server doesn't read through the audio of every sound.
  db.exec('CREATE INDEX IF NOT EXISTS sounds_by_group ON group_sounds(group_id, created_at, id, name, emoji, key, duration)');
  // Join and leave notices are messages too, shown differently: kind 'join' or 'leave' (normal messages: NULL).
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'kind')) {
    db.exec('ALTER TABLE messages ADD COLUMN kind TEXT');
  }
  // End-to-end encryption for DMs and group chats (see e2ee in app.mjs). Each person has a key pair: the public half
  // is here as it is; the private half only locked with a key made from their password on their own device, so the
  // server can't open it. Each conversation has a key of its own (a new version whenever its people change), stored
  // once per member, locked to that member's public key. Messages and pictures sent with it (`enc`: the version) are
  // only the scrambled bytes here.
  db.exec(`CREATE TABLE IF NOT EXISTS user_keys (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      public_key TEXT NOT NULL,
      private_key TEXT NOT NULL,
      salt TEXT NOT NULL,
      iterations INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS chat_keys (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      version INTEGER NOT NULL,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      public_key TEXT NOT NULL,
      key TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (group_id, version, user_id)
    );
    CREATE INDEX IF NOT EXISTS chat_keys_by_user ON chat_keys(user_id)`);
  // Moderation: what a report is about (a message, and a copy of what it said and showed, so deleting it doesn't hide
  // it from the admins), whether a person or the picture check made it, and what the admins decided.
  const reportColumns = { message_id: 'TEXT', channel_id: 'TEXT', content: 'TEXT', evidence: 'BLOB', evidence_type: 'TEXT',
    source: "TEXT NOT NULL DEFAULT 'user'", action: 'TEXT', note: 'TEXT', resolved_by: 'TEXT', category: 'TEXT',
    decision_history: 'TEXT', allowed_hash: 'TEXT',
    // Child-safety reports (see moderation.mjs): the reported person's email, kept even if they delete their account,
    // and held (1) when the message was hidden for everyone as soon as it was reported.
    target_email: 'TEXT', held: 'INTEGER',
    // A picture or video the check removed from a server channel: its fingerprint (sha256), and the sender's appeal
    // (their words, and when) if they think the check got it wrong.
    picture_hash: 'TEXT', appeal: 'TEXT', appealed_at: 'INTEGER',
    // A picture the check refused (kept as evidence until an admin decides): 'avatar' for a profile picture (which the
    // admin can then let them keep), 'other' for anything else.
    refused_for: 'TEXT' };
  // site_admin (1): made one of Destinova's admins by an owner (ADMIN_EMAILS), from the app (Settings → Admins).
  // app_tester: 1 added as one of the app's testers by an admin (Settings → Admins), -1 taken off, 0 as their account's
  // age says (see isTester in moderation.mjs). supporter (1): given the Supporter badge by an admin (Settings → Admins).
  // developer (1): given the Developer badge by an owner (Settings → Admins).
  // badges: the badges they chose to show on their profile card ('admin', 'developer', 'tester', 'supporter', comma-separated; see
  // GET /api/me), shown only while they hold them.
  const userColumns = { suspended_until: 'INTEGER', suspended_reason: 'TEXT', site_admin: 'INTEGER NOT NULL DEFAULT 0',
    app_tester: 'INTEGER NOT NULL DEFAULT 0', supporter: 'INTEGER NOT NULL DEFAULT 0', developer: 'INTEGER NOT NULL DEFAULT 0',
    badges: 'TEXT' };
  for (const [table, columns] of [['reports', reportColumns], ['users', userColumns]]) {
    const have = new Set(db.prepare(`PRAGMA table_info(${table})`).all().map(column => column.name));
    for (const [name, type] of Object.entries(columns)) if (!have.has(name)) db.exec(`ALTER TABLE ${table} ADD COLUMN ${name} ${type}`);
  }
  db.exec('CREATE INDEX IF NOT EXISTS reports_by_target ON reports(target_id)');
  db.exec('CREATE INDEX IF NOT EXISTS reports_allowed ON reports(target_id, allowed_hash) WHERE allowed_hash IS NOT NULL');
  // Older accounts only recorded the suspension's end and reason. Link an existing restriction
  // only when one decision matches both, allowing for the time between suspension and resolution.
  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'suspension_report_id')) {
    db.exec('BEGIN');
    try {
      db.exec('ALTER TABLE users ADD COLUMN suspension_report_id TEXT');
      const decisions = db.prepare(`SELECT id, action, resolved_at FROM reports WHERE target_id = ?
        AND resolved_by IS NOT NULL AND coalesce(note, 'breaking the community rules') = ?`);
      const link = db.prepare('UPDATE users SET suspension_report_id = ? WHERE id = ?');
      for (const user of db.prepare('SELECT id, suspended_until, suspended_reason FROM users WHERE suspended_until > ?').all(Date.now())) {
        const matches = decisions.all(user.id, user.suspended_reason).filter(r => {
          if (user.suspended_until === 8.64e15) return r.action?.includes('banned the account');
          const days = r.action?.match(/suspended the account for ([0-9.]+) days?/)?.[1];
          if (!days) return false;
          const elapsed = r.resolved_at - (user.suspended_until - Math.min(Number(days), 3650) * 864e5);
          return elapsed >= 0 && elapsed < 60000;
        });
        if (matches.length === 1) link.run(matches[0].id, user.id);
      }
      db.exec('COMMIT');
    } catch (error) { db.exec('ROLLBACK'); throw error; }
  }
  // Legacy pictures and videos an admin let through on appeal (by fingerprint, for that person): the check skips them after.
  db.exec(`CREATE TABLE IF NOT EXISTS allowed_pictures (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    hash TEXT NOT NULL,
    PRIMARY KEY (user_id, hash)
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS messages_by_user ON messages(user_id, seq)'); // a reported person's log
  // Screenshots the reporter added to a report (a few at most), kept with it.
  db.exec(`CREATE TABLE IF NOT EXISTS report_pictures (
    report_id TEXT NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
    n INTEGER NOT NULL,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    PRIMARY KEY (report_id, n)
  )`);
  // Every picture and video of a message reported as putting a child at risk, copied when it was reported, so they're
  // kept for the police even once the message or the account is gone: in the database, or (videos kept as files) as
  // a file in the evidence folder (see moderation.mjs). enc: 1 when it was end-to-end encrypted (unreadable here).
  db.exec(`CREATE TABLE IF NOT EXISTS report_media (
    report_id TEXT NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
    n INTEGER NOT NULL,
    image BLOB,
    file TEXT,
    type TEXT NOT NULL,
    video INTEGER NOT NULL DEFAULT 0,
    enc INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (report_id, n)
  )`);
  // Pictures an admin blocked from a report (see moderation.mjs), by the SHA-256 of their bytes: the same picture is
  // refused wherever someone puts it up again (profile picture, banner, chat, emoji, icons).
  // Two reports can independently block the same bytes.
  const createBlocks = `CREATE TABLE IF NOT EXISTS blocked_pictures (
    hash TEXT NOT NULL,
    blocked_at INTEGER NOT NULL,
    blocked_by TEXT,
    report_id TEXT,
    PRIMARY KEY (hash, report_id)
  )`;
  db.exec(createBlocks);
  if (db.prepare('PRAGMA table_info(blocked_pictures)').all().some(c => c.name === 'report_id' && !c.pk)) {
    db.exec('BEGIN');
    try {
      db.exec('ALTER TABLE blocked_pictures RENAME TO old_picture_blocks');
      db.exec(createBlocks);
      db.exec(`INSERT INTO blocked_pictures SELECT hash, blocked_at, blocked_by, report_id FROM old_picture_blocks;
        DROP TABLE old_picture_blocks; COMMIT`);
    } catch (error) { db.exec('ROLLBACK'); throw error; }
  }
  db.exec('CREATE INDEX IF NOT EXISTS blocked_by_report ON blocked_pictures(report_id)');
  // The client that finished registration. Last-used apps can change and cannot reconstruct old sign-ups.
  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'signup_platform')) {
    db.exec('ALTER TABLE users ADD COLUMN signup_platform TEXT');
  }
  // When someone accepted the terms of use and privacy policy (null: before they were asked, or an older app).
  for (const table of ['users', 'pending_signups']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(column => column.name === 'terms_at')) {
      db.exec(`ALTER TABLE ${table} ADD COLUMN terms_at INTEGER`);
    }
  }
  for (const table of ['messages', 'pictures']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(column => column.name === 'enc')) {
      db.exec(`ALTER TABLE ${table} ADD COLUMN enc INTEGER`);
    }
  }
  // Groups made before text channels existed get a "general" channel.
  db.exec(`INSERT INTO channels (id, group_id, name, created_at)
    SELECT lower(hex(randomblob(4)) || '-' || hex(randomblob(2)) || '-4' || substr(hex(randomblob(2)), 2) || '-' ||
      substr('89ab', 1 + abs(random()) % 4, 1) || substr(hex(randomblob(2)), 2) || '-' || hex(randomblob(6))), g.id, 'general', g.created_at
    FROM groups g WHERE g.kind = 'server' AND NOT EXISTS (SELECT 1 FROM channels c WHERE c.group_id = g.id)`);
  // Channels and voice rooms can be put in any order (dragging them in the app): `position`, from 0. Ones made before
  // keep the order they were made in.
  for (const table of ['channels', 'rooms']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(column => column.name === 'position')) {
      db.exec(`ALTER TABLE ${table} ADD COLUMN position INTEGER`);
      db.exec(`UPDATE ${table} SET position = (SELECT COUNT(*) FROM ${table} o WHERE o.group_id = ${table}.group_id
        AND (o.created_at < ${table}.created_at OR (o.created_at = ${table}.created_at AND o.id < ${table}.id)))`);
    }
  }
  // Who can see a text channel, and who can send messages in it: role ids, comma-separated; NULL is everyone (who can
  // see it). The owner, admins and whoever can manage channels always can.
  for (const column of ['view_roles', 'send_roles']) {
    if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === column)) db.exec(`ALTER TABLE channels ADD COLUMN ${column} TEXT`);
  }
  // A channel's type: NULL a normal one, 'announcement', 'rules' or 'audit' (see access in chat.mjs).
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'kind')) db.exec('ALTER TABLE channels ADD COLUMN kind TEXT');
  // Categories: named groups of a server's channels and voice rooms, in their own order (position). A channel or room
  // is in one (category_id) or in none, above them all. Channels and rooms share one order (position) inside each.
  db.exec(`CREATE TABLE IF NOT EXISTS categories (
    id TEXT PRIMARY KEY,
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    position INTEGER NOT NULL,
    created_at INTEGER NOT NULL
  )`);
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'category_id')) {
    db.exec('ALTER TABLE channels ADD COLUMN category_id TEXT');
    db.exec('ALTER TABLE rooms ADD COLUMN category_id TEXT');
    // Servers from before look as they did: their channels under "Text channels", their rooms under "Voice rooms".
    const add = db.prepare('INSERT INTO categories (id, group_id, name, position, created_at) VALUES (?, ?, ?, ?, ?)');
    for (const { id } of db.prepare("SELECT id FROM groups WHERE kind = 'server'").all()) {
      const text = randomUUID(), voice = randomUUID();
      add.run(text, id, 'Text channels', 0, Date.now());
      add.run(voice, id, 'Voice rooms', 1, Date.now());
      db.prepare('UPDATE channels SET category_id = ? WHERE group_id = ?').run(text, id);
      db.prepare('UPDATE rooms SET category_id = ? WHERE group_id = ?').run(voice, id);
    }
  }
  // Private voice rooms and categories, like private text channels (view_roles above): role ids, comma-separated; NULL
  // is everyone. A channel or room in a private category is private to its roles too (see seesPlace in chat.mjs).
  for (const table of ['rooms', 'categories']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(c => c.name === 'view_roles')) db.exec(`ALTER TABLE ${table} ADD COLUMN view_roles TEXT`);
  }
  // Who can join a voice room, apart from who can see it (like send_roles for a text channel): role ids,
  // comma-separated; NULL is everyone who sees it (see joinsRoom in chat.mjs).
  if (!db.prepare('PRAGMA table_info(rooms)').all().some(c => c.name === 'join_roles')) db.exec('ALTER TABLE rooms ADD COLUMN join_roles TEXT');
  // A message sent on with "Forward": shown as forwarded, so it isn't taken for the sender's own words.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'forwarded')) {
    db.exec('ALTER TABLE messages ADD COLUMN forwarded INTEGER NOT NULL DEFAULT 0');
  }
  // A reply sent with its ping off (the @ in the reply bar): the person it answers isn't pinged.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'no_reply_ping')) {
    db.exec('ALTER TABLE messages ADD COLUMN no_reply_ping INTEGER NOT NULL DEFAULT 0');
  }
  // A reply to a story: which one, so apps can show it above the words while it's up (see story_id in chat.mjs).
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'story_id')) {
    db.exec('ALTER TABLE messages ADD COLUMN story_id TEXT');
  }
  // Pinned messages: when (pinned_at; NULL when not pinned) and by whom.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'pinned_at')) {
    db.exec('ALTER TABLE messages ADD COLUMN pinned_at INTEGER');
    db.exec('ALTER TABLE messages ADD COLUMN pinned_by TEXT');
  }
  // Ordinary messages need no entry. Both opening pins and checking the
  // channel limit should be proportional to the number of active pins.
  db.exec(`CREATE INDEX IF NOT EXISTS messages_by_pin ON messages(channel_id, pinned_at DESC)
    WHERE pinned_at IS NOT NULL AND deleted = 0`);
  // A nickname someone goes by in one server (shown there instead of their display name); NULL: none.
  if (!db.prepare('PRAGMA table_info(members)').all().some(c => c.name === 'nickname')) {
    db.exec('ALTER TABLE members ADD COLUMN nickname TEXT');
  }
  // Profile: a short "about me" (bio), a banner colour, and the app's settings that follow you to every device
  // (settings: JSON, such as the accent colour), and the style of their profile card (card_style; NULL: the plain one).
  // ...and the font their name shows in for everyone (name_font: one of NAME_FONTS in app.mjs; NULL: the app's own).
  for (const [column, type] of [['bio', 'TEXT'], ['banner_color', 'INTEGER'], ['settings', 'TEXT'], ['card_style', 'TEXT'], ['keep_banner_effect', 'INTEGER NOT NULL DEFAULT 0'], ['name_font', 'TEXT']]) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} ${type}`);
  }
  // A custom status: a short line people see under your name ("Playing Valorant"), with an emoji before it if you
  // chose one, and when it clears itself (NULL: it stays until you clear it).
  for (const [column, type] of [['custom_status', 'TEXT'], ['custom_status_emoji', 'TEXT'], ['custom_status_until', 'INTEGER']]) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} ${type}`);
  }
  // The Twitch and YouTube channels someone linked, to show "Streaming now" while one is live (see live-channels.mjs):
  // a Twitch name, and a YouTube '@handle' or 'channel/UC…'.
  for (const column of ['twitch_channel', 'youtube_channel']) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} TEXT`);
  }
  // Whether those channels are also on their profile card all the time (1: yes, their choice).
  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'show_channels')) {
    db.exec('ALTER TABLE users ADD COLUMN show_channels INTEGER NOT NULL DEFAULT 1');
  }
  // A linked Spotify account, for "Listening on Spotify" (see spotify.mjs): its refresh token (encrypted), the
  // account's name, and whether what's playing shows (1: yes, their choice).
  for (const [column, type] of [['spotify_token', 'TEXT'], ['spotify_name', 'TEXT'], ['show_spotify', 'INTEGER NOT NULL DEFAULT 1']]) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} ${type}`);
  }
  // Talking streaks (see streaks.mjs): how many days in a row they've talked, up to streak_last ('YYYY-MM-DD',
  // Belgian time; NULL: never).
  for (const [column, type] of [['streak_days', 'INTEGER NOT NULL DEFAULT 0'], ['streak_last', 'TEXT']]) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} ${type}`);
  }
  // DM streaks (see streaks.mjs): days in a row both people in the DM talked there, up to `last` ('YYYY-MM-DD',
  // Belgian time); `waiting` already did on `waiting_day` while the other hadn't yet. (The users' streak_ columns
  // above are from before, when streaks were each person's own; no longer used.)
  db.exec(`CREATE TABLE IF NOT EXISTS dm_streaks (
    group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
    days INTEGER NOT NULL DEFAULT 0,
    last TEXT,
    waiting TEXT,
    waiting_day TEXT
  )`);
  // How long two people have been in a call together (see together.mjs), user_a < user_b; in milliseconds.
  db.exec(`CREATE TABLE IF NOT EXISTS call_time (
    user_a TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    user_b TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    ms INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_a, user_b)
  )`);
  // Only friends can message you: no new DMs, messages or calls in a DM from anyone who isn't a friend (1: on).
  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'dms_friends_only')) {
    db.exec('ALTER TABLE users ADD COLUMN dms_friends_only INTEGER NOT NULL DEFAULT 0');
  }
  // dms_friends_only 2: message requests. A DM from someone who isn't a friend waits as a request until it's accepted
  // (or declined). Here: the DMs someone has answered ('accepted' or 'declined'); none and no reply yet: a request.
  db.exec(`CREATE TABLE IF NOT EXISTS dm_requests (
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    state TEXT NOT NULL,
    PRIMARY KEY (group_id, user_id)
  )`);
  // People someone restricted: their DMs to them go to a hidden Restricted list (no unread, sound or notification),
  // and they can't see when that person is online, what they're doing, when they're typing or that they read a message.
  db.exec(`CREATE TABLE IF NOT EXISTS restricts (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    restricted_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, restricted_id)
  )`);
  // DMs and group chats someone closed: gone from their list until something newer than closed_at is in it (or they
  // open it again). Only for them; the others still see it.
  db.exec(`CREATE TABLE IF NOT EXISTS dm_closed (
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    closed_at INTEGER NOT NULL,
    PRIMARY KEY (group_id, user_id)
  )`);
  // A banner picture across the top of a profile card (like profile pictures, kept apart from users).
  db.exec(`CREATE TABLE IF NOT EXISTS banners (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    image BLOB NOT NULL,
    type TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  // Still banners as wide as the apps show them, made like the chats' (picture_sizes above): of one version of the banner, and
  // gone with it.
  for (const [table, owner] of [['banners', 'user_id'], ['group_banners', 'group_id']]) {
    db.exec(`CREATE TABLE IF NOT EXISTS ${table}_sizes (
      ${owner} TEXT NOT NULL REFERENCES ${table}(${owner}) ON DELETE CASCADE,
      w INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      type TEXT,
      image BLOB,
      UNIQUE (${owner}, w)
    );
    CREATE TRIGGER IF NOT EXISTS ${table}_sizes_gone AFTER UPDATE ON ${table}
      BEGIN DELETE FROM ${table}_sizes WHERE ${owner} = OLD.${owner}; END`);
  }
  // Saved profile looks: a profile picture and/or banner kept aside, to switch back to later (Settings → Profile).
  db.exec(`CREATE TABLE IF NOT EXISTS profile_saves (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    avatar BLOB,
    avatar_type TEXT,
    banner BLOB,
    banner_type TEXT,
    created_at INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS profile_saves_by_user ON profile_saves(user_id, created_at)');
  // A saved look's card style too ('plain' for the plain card; null: saved before looks kept it, so using it leaves
  // the card style as it is).
  if (!db.prepare('PRAGMA table_info(profile_saves)').all().some(c => c.name === 'card_style')) {
    db.exec('ALTER TABLE profile_saves ADD COLUMN card_style TEXT');
  }
  // Switching between your saved looks by itself: every look_cycle_minutes (null: off), next at look_cycle_next, going
  // on from look_cycle_last (the save used last).
  for (const [column, type] of [['look_cycle_minutes', 'INTEGER'], ['look_cycle_next', 'INTEGER'], ['look_cycle_last', 'TEXT']]) {
    if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === column)) db.exec(`ALTER TABLE users ADD COLUMN ${column} ${type}`);
  }
  // An account its owner deleted: closed at once and deleted for good at delete_at (7 days on); signing in before then
  // cancels it (see DELETE /api/me in app.mjs).
  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'delete_at')) db.exec('ALTER TABLE users ADD COLUMN delete_at INTEGER');
  // Why the apps closed unexpectedly (Android keeps a record of it; the app sends it at its next start), for finding
  // crashes nobody can show us. Only the newest few hundred are kept.
  db.exec(`CREATE TABLE IF NOT EXISTS crash_reports (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at INTEGER NOT NULL,
    crashed_at INTEGER,
    user_id TEXT,
    platform TEXT NOT NULL,
    app_version TEXT,
    device TEXT,
    os TEXT,
    reason TEXT NOT NULL,
    description TEXT,
    trace TEXT
  )`);
  // Performance reports the apps send while and after recording (Settings → Performance; see app.mjs). Stored
  // compressed and encrypted (AES-256-GCM, with a key made from TICKETS_KEY): only that key reads them back.
  db.exec(`CREATE TABLE IF NOT EXISTS performance_reports (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    platform TEXT,
    app_version TEXT,
    done INTEGER NOT NULL DEFAULT 0,
    size INTEGER NOT NULL,
    data BLOB NOT NULL
  )`);
  // Someone muted in a server (the /mute command, Mute members): until then they can't write in its text channels or
  // talk in its voice rooms. Kept when they leave, so leaving and joining again doesn't lift it.
  db.exec(`CREATE TABLE IF NOT EXISTS mutes (
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    until INTEGER NOT NULL,
    PRIMARY KEY (group_id, user_id)
  )`);
  // Which apps each person uses ('windows', 'android' or 'browser') and when they last did, for the platform roles a
  // site admin can turn on in a server (see app.mjs).
  db.exec(`CREATE TABLE IF NOT EXISTS user_platforms (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    platform TEXT NOT NULL,
    last_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, platform)
  );
  -- People a message pinged without naming them: everyone in a role it @mentions, or @everyone / @here.
  CREATE TABLE IF NOT EXISTS message_pings (
    message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    PRIMARY KEY (message_id, user_id)
  )`);
  // The app build and version each person last used on each platform (sent by the app as x-app-build and
  // x-app-version; apps from before 0.1.16 send no version), shown to Destinova's admins on profile cards.
  // store: where that app came from, as newer apps say (x-app-store): 'microsoft' (Microsoft Store), 'google' (Google
  // Play), 'none' (the site's installer or APK); null for apps from before that don't say.
  for (const [column, type] of [['build', 'INTEGER'], ['version', 'TEXT'], ['store', 'TEXT']]) {
    if (!db.prepare('PRAGMA table_info(user_platforms)').all().some(c => c.name === column)) db.exec(`ALTER TABLE user_platforms ADD COLUMN ${column} ${type}`);
  }
  // A role kept up to date automatically: everyone in the server who uses that app ('windows', 'android', 'browser').
  if (!db.prepare('PRAGMA table_info(roles)').all().some(c => c.name === 'platform')) db.exec('ALTER TABLE roles ADD COLUMN platform TEXT');

  // Invites everyone already here was put in once (AUTO_JOIN_INVITE, see app.mjs), so leaving it sticks.
  db.exec('CREATE TABLE IF NOT EXISTS everyone_joined (code TEXT PRIMARY KEY, at INTEGER NOT NULL)');
  // The everyone server whose levels were turned on at start (once, so its owners can still turn them off).
  db.exec('CREATE TABLE IF NOT EXISTS everyone_levels (code TEXT PRIMARY KEY, at INTEGER NOT NULL)');
  // Both also remember the server itself, so changing its invite link doesn't lose it (or put everyone in again).
  for (const table of ['everyone_joined', 'everyone_levels']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(c => c.name === 'group_id')) db.exec(`ALTER TABLE ${table} ADD COLUMN group_id TEXT`);
  }

  // Stands in for people who deleted their account: their messages stay (as Discord's do), shown as from
  // "Deleted user". Nobody can sign in as it (no password), find it (the space isn't allowed in usernames) or add it.
  db.prepare(`INSERT OR IGNORE INTO users (id, email, username, password, created_at, status)
    VALUES ('deleted', 'deleted-user@invalid', 'Deleted user', '', 0, 'offline')`).run();
  // Tickets channels (kind 'tickets'): bug reports, feature requests and questions, numbered per channel, each with
  // its replies. A reply with kind 'status' records a change of status (its text is the new status).
  db.exec(`CREATE TABLE IF NOT EXISTS tickets (
    id TEXT PRIMARY KEY,
    channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    number INTEGER NOT NULL,
    kind TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'open',
    app_version TEXT,
    platform TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS tickets_by_channel ON tickets (channel_id, updated_at)');
  // When the person who opened it (or a moderator) last changed its type, title or description.
  if (!db.prepare('PRAGMA table_info(tickets)').all().some(column => column.name === 'edited_at')) {
    db.exec('ALTER TABLE tickets ADD COLUMN edited_at INTEGER');
  }
  db.exec(`CREATE TABLE IF NOT EXISTS ticket_replies (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT,
    text TEXT NOT NULL,
    created_at INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS ticket_replies_by_ticket ON ticket_replies (ticket_id, created_at)');
  // Pictures with a ticket's description or a reply (screenshots of a bug): a JSON list of picture ids (see pictures),
  // uploaded to the tickets channel first like pictures in a chat.
  for (const table of ['tickets', 'ticket_replies']) {
    if (!db.prepare(`PRAGMA table_info(${table})`).all().some(column => column.name === 'pictures')) {
      db.exec(`ALTER TABLE ${table} ADD COLUMN pictures TEXT`);
    }
  }
  // Votes for tickets: one per person (most-voted first in the list).
  db.exec(`CREATE TABLE IF NOT EXISTS ticket_votes (
    ticket_id TEXT NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (ticket_id, user_id)
  )`);
  // Update notes (server/update-notes/<platform>.md, see server.mjs) posted in an updates channel: each update once per channel.
  db.exec(`CREATE TABLE IF NOT EXISTS update_posts (
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      notes_id TEXT NOT NULL,
      posted_at INTEGER NOT NULL,
      PRIMARY KEY (channel_id, notes_id)
    )`);
  // An update's post for one platform's build (web, windows, android, ios) is only shown on that platform (see
  // chat.mjs shareUpdate). Posts from before this are told apart by their first line ("Destinova 0.1.4 for Windows").
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'platform')) {
    db.exec('ALTER TABLE messages ADD COLUMN platform TEXT');
    for (const [platform, where] of [['web', 'on the web'], ['windows', 'for Windows'], ['android', 'for Android'], ['ios', 'for iPhone'], ['ios', 'for iOS']]) {
      db.prepare(`UPDATE messages SET platform = ? WHERE kind = 'update' AND platform IS NULL
        AND instr(text, char(10)) > 0 AND substr(text, 1, instr(text, char(10)) - 1) LIKE ?`).run(platform, `% ${where}`);
    }
  }
  // An app's update post is only shown in apps that have that build (its run number) or newer (see chat.mjs
  // viewerHasBuild); null: everyone on that platform.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'build')) {
    db.exec('ALTER TABLE messages ADD COLUMN build INTEGER');
  }
  // An update post that is held (a live release the owner hasn't greenlit yet, see releases.mjs): only the owners,
  // admins and listed people see it.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(column => column.name === 'held')) {
    db.exec('ALTER TABLE messages ADD COLUMN held INTEGER NOT NULL DEFAULT 0');
  }
  // Whether someone wants a notification when an update is posted in an updates channel (no row: not asked yet).
  db.exec(`CREATE TABLE IF NOT EXISTS channel_follows (
      channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      follow INTEGER NOT NULL,
      PRIMARY KEY (channel_id, user_id)
    )`);
  // When the app review account (review-account.mjs) signed in, and from which app, for the admins' moderation tab.
  db.exec(`CREATE TABLE IF NOT EXISTS review_logins (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      at INTEGER NOT NULL,
      platform TEXT
    )`);
  // Levels (a server can turn them on in its settings): what each member has earned there by writing (xp), their
  // level from it, and when they last earned some (once a minute at most). Kept when levels are turned off.
  db.exec(`CREATE TABLE IF NOT EXISTS member_levels (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      xp INTEGER NOT NULL DEFAULT 0,
      level INTEGER NOT NULL DEFAULT 0,
      earned_at INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (group_id, user_id)
    );
    CREATE INDEX IF NOT EXISTS member_levels_by_xp ON member_levels (group_id, xp DESC);
    -- A role given to whoever reaches a level (its reward).
    CREATE TABLE IF NOT EXISTS level_roles (
      group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      level INTEGER NOT NULL,
      role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
      PRIMARY KEY (group_id, role_id)
    )`);
  // Whether levels are on, where a level-up is announced (NULL: in the channel they wrote in) and what it says.
  for (const [column, type] of [['levels_on', 'INTEGER NOT NULL DEFAULT 0'], ['level_channel_id', 'TEXT REFERENCES channels(id) ON DELETE SET NULL'],
    ['level_text', "TEXT NOT NULL DEFAULT ''"], ['level_announce', 'INTEGER NOT NULL DEFAULT 1']]) {
    if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === column)) db.exec(`ALTER TABLE server_settings ADD COLUMN ${column} ${type}`);
  }
  // Polls: a message (its text a readable stand-in for apps from before polls) with a question and 2–10 options.
  // `multi`: several answers allowed. `ends_at`: when voting stops on its own (NULL: no end); `ended_at`: when its
  // creator ended it early. Votes are one row per person per option they picked.
  db.exec(`CREATE TABLE IF NOT EXISTS polls (
      message_id TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
      question TEXT NOT NULL,
      options TEXT NOT NULL,
      multi INTEGER NOT NULL DEFAULT 0,
      ends_at INTEGER,
      ended_at INTEGER
    );
    CREATE TABLE IF NOT EXISTS poll_votes (
      message_id TEXT NOT NULL REFERENCES polls(message_id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      option INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (message_id, user_id, option)
    )`);
  // Slow mode: how many seconds someone has to wait between messages in a channel (0: off).
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'slow_mode')) {
    db.exec('ALTER TABLE channels ADD COLUMN slow_mode INTEGER NOT NULL DEFAULT 0');
  }
  // Links only: every message in the channel has to have a link in it (1: on).
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'links_only')) {
    db.exec('ALTER TABLE channels ADD COLUMN links_only INTEGER NOT NULL DEFAULT 0');
  }
  // A tickets channel's own settings, as JSON (see ticketSettings in chat.mjs): its ticket types, whether each person
  // sees only their own tickets, votes, the words shown above the list, and the roles that look after its tickets.
  // NULL: the defaults (bug reports, feature requests, questions and other; everyone sees every ticket; votes on).
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'ticket_settings')) {
    db.exec('ALTER TABLE channels ADD COLUMN ticket_settings TEXT');
  }
  // "Guess the rank" channels (kind 'guess', only Destinova's admins make them): people post a gameplay clip with the
  // rank they were (kept hidden), and everyone else guesses it. Numbered per channel like tickets (for unread). `rank`
  // is the index in the channel's list of ranks (guess_settings: JSON { ranks, intro }, NULL for the default ranks).
  if (!db.prepare('PRAGMA table_info(channels)').all().some(c => c.name === 'guess_settings')) {
    db.exec('ALTER TABLE channels ADD COLUMN guess_settings TEXT');
  }
  db.exec(`CREATE TABLE IF NOT EXISTS guess_clips (
    id TEXT PRIMARY KEY,
    channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    number INTEGER NOT NULL,
    video TEXT NOT NULL,
    rank INTEGER NOT NULL,
    note TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS guess_clips_by_channel ON guess_clips (channel_id, number)');
  // The Critical Ops player the clip is from (their in-game name as the game's API gives it, and its id), when the
  // rank was checked with the API (checked 1): then the rank is the player's real one, not just what they said.
  // feed: 'pending' while the kill feed (the names) is being taken out of its video, 'failed' when it couldn't be;
  // others only see the clip once it's done (null).
  // imported: brought in with the site's key (e.g. from the owner's Discord server): the server's clip, nobody's own.
  // fingerprint: what the clip looks like (media.mjs), so the same clip isn't posted twice in a channel; NULL when it
  // couldn't be made (no ffmpeg) or for a clip from before, until the server makes it.
  for (const [column, type] of [['ign', 'TEXT'], ['player_id', 'TEXT'], ['checked', 'INTEGER NOT NULL DEFAULT 0'], ['feed', 'TEXT'], ['fingerprint', 'TEXT'],
    ['imported', 'INTEGER NOT NULL DEFAULT 0']]) {
    if (!db.prepare('PRAGMA table_info(guess_clips)').all().some(c => c.name === column)) {
      db.exec(`ALTER TABLE guess_clips ADD COLUMN ${column} ${type}`);
    }
  }
  db.exec(`CREATE TABLE IF NOT EXISTS guess_guesses (
    clip_id TEXT NOT NULL REFERENCES guess_clips(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rank INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (clip_id, user_id)
  )`);
  // A server's word filter: the words and phrases its messages may not have, one on each line (see word-filter.mjs).
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'blocked_words')) {
    db.exec("ALTER TABLE server_settings ADD COLUMN blocked_words TEXT NOT NULL DEFAULT ''");
  }
  // The profanity filter: whether the built-in list of swearing and slurs is blocked too (see word-filter.mjs).
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'profanity_filter')) {
    db.exec('ALTER TABLE server_settings ADD COLUMN profanity_filter INTEGER NOT NULL DEFAULT 0');
  }
  // What happens to someone who uses a blocked word (warnings, then mutes, then a kick or ban): JSON, see
  // tidyPunishment in word-filter.mjs. Empty: nothing beyond the message being refused.
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'filter_punish')) {
    db.exec("ALTER TABLE server_settings ADD COLUMN filter_punish TEXT NOT NULL DEFAULT ''");
  }
  // Each person's strikes against a server's word filter: how many blocked messages they've tried (offences) and how
  // many times it muted them, since the last one was forgotten.
  db.exec(`CREATE TABLE IF NOT EXISTS filter_strikes (
    group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    offences INTEGER NOT NULL,
    mutes INTEGER NOT NULL,
    last_at INTEGER NOT NULL,
    PRIMARY KEY (group_id, user_id)
  )`);
  // Mentions: whether anyone may @mention a role (mentionable; those with the mention_everyone permission always can),
  // and whether everyone in a server may use @everyone, @here and @mention every role (off: only roles that allow it).
  if (!db.prepare('PRAGMA table_info(roles)').all().some(c => c.name === 'mentionable')) {
    db.exec('ALTER TABLE roles ADD COLUMN mentionable INTEGER NOT NULL DEFAULT 1');
  }
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'everyone_mentions')) {
    db.exec('ALTER TABLE server_settings ADD COLUMN everyone_mentions INTEGER NOT NULL DEFAULT 0');
  }
  // Roles that limit links: no_links (its members can't send messages with web addresses in servers) and no_embeds
  // (their links show no card). A message sent with no_embeds keeps it (messages.no_embeds), so apps leave out the cards.
  if (!db.prepare('PRAGMA table_info(roles)').all().some(c => c.name === 'no_links')) {
    db.exec('ALTER TABLE roles ADD COLUMN no_links INTEGER NOT NULL DEFAULT 0');
    db.exec('ALTER TABLE roles ADD COLUMN no_embeds INTEGER NOT NULL DEFAULT 0');
  }
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'no_embeds')) {
    db.exec('ALTER TABLE messages ADD COLUMN no_embeds INTEGER NOT NULL DEFAULT 0');
  }
  // Keep the author's retry key atomically with the message. Deleted accounts
  // share a sentinel ID and can legitimately have used the same key.
  if (!db.prepare('PRAGMA table_info(messages)').all().some(c => c.name === 'send_tag')) {
    db.exec('ALTER TABLE messages ADD COLUMN send_tag TEXT');
  }
  db.exec(`CREATE UNIQUE INDEX IF NOT EXISTS messages_by_send_tag ON messages(user_id, channel_id, send_tag)
    WHERE send_tag IS NOT NULL AND user_id != 'deleted'`);
  // A voice room's people limit (user_limit): how many can be in it at once; 0 is no limit (see the token in app.mjs).
  if (!db.prepare('PRAGMA table_info(rooms)').all().some(c => c.name === 'user_limit')) {
    db.exec('ALTER TABLE rooms ADD COLUMN user_limit INTEGER NOT NULL DEFAULT 0');
  }
  // How a server's invite card's button looks in chats: its colour (0xRRGGBB; NULL: the app's accent) and effect
  // ('' none, 'shine', 'pulse', 'glow' or 'rainbow').
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'invite_button_color')) {
    db.exec('ALTER TABLE server_settings ADD COLUMN invite_button_color INTEGER');
  }
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'invite_button_effect')) {
    db.exec("ALTER TABLE server_settings ADD COLUMN invite_button_effect TEXT NOT NULL DEFAULT ''");
  }
  // The channel people joining with the server's invite open in (NULL: the app's usual one). Only a public channel.
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'welcome_screen')) {
    db.exec('ALTER TABLE server_settings ADD COLUMN welcome_screen TEXT');
  }
  // The welcome screen (a greeting, rules and up to three channels) became part of onboarding: a server that had one
  // gets onboarding with the same words, once.
  for (const row of db.prepare(`SELECT s.group_id, s.welcome_screen FROM server_settings s
    WHERE s.welcome_screen IS NOT NULL AND NOT EXISTS (SELECT 1 FROM onboarding o WHERE o.group_id = s.group_id)`).all()) {
    try {
      const screen = JSON.parse(row.welcome_screen);
      const rules = String(screen.rules ?? '').split('\n').map(r => r.trim()).filter(Boolean).slice(0, 20);
      db.prepare(`INSERT INTO onboarding (group_id, enabled, text, rules, channels, updated_at) VALUES (?, 1, ?, ?, ?, ?)`)
        .run(row.group_id, String(screen.greeting ?? ''), JSON.stringify(rules), JSON.stringify(screen.channels ?? []), Date.now());
    } catch { /* a broken one is left out */ }
  }
  if (!db.prepare('PRAGMA table_info(server_settings)').all().some(c => c.name === 'invite_channel_id')) {
    db.exec('ALTER TABLE server_settings ADD COLUMN invite_channel_id TEXT REFERENCES channels(id) ON DELETE SET NULL');
  }
  // Everyone's name ends in # and 4 digits (ana#4821): the name is what people see, and the whole thing is how they're
  // added as a friend, so names don't have to be unique. Accounts from before get theirs here. The two accounts with
  // an .invalid email (Deleted user, the app review account) keep a plain name.
  const untagged = db.prepare("SELECT id, username FROM users WHERE instr(username, '#') = 0 AND id != 'deleted' AND email NOT LIKE '%.invalid'").all();
  if (untagged.length) {
    const retag = db.prepare('UPDATE users SET username = ? WHERE id = ?');
    db.exec('BEGIN');
    try {
      for (const user of untagged) retag.run(handleFor(db, user.username), user.id);
      db.exec('COMMIT');
    } catch (error) { db.exec('ROLLBACK'); throw error; }
  }
  // Growth charts in Statistics (see growth.mjs): every few minutes, how many were online and in voice (average and
  // most over those minutes); who used Destinova (and who joined voice) on each Belgian day, kept only 31 days to count
  // people over a week and a month; and those counts per day (numbers only), kept about a year.
  db.exec(`CREATE TABLE IF NOT EXISTS stats_samples (
    at INTEGER PRIMARY KEY,
    minutes REAL NOT NULL,
    online_avg REAL NOT NULL,
    online_peak INTEGER NOT NULL,
    voice_avg REAL,
    voice_peak INTEGER,
    rooms_peak INTEGER
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS stats_active (
    day TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    voice INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (day, user_id)
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS stats_active_by_user ON stats_active(user_id)');
  db.exec(`CREATE TABLE IF NOT EXISTS stats_days (
    day TEXT PRIMARY KEY,
    active INTEGER NOT NULL,
    voice_users INTEGER NOT NULL,
    active_week INTEGER NOT NULL,
    active_month INTEGER NOT NULL
  )`);
  // Messages and sign-ups counted per hour or day for those charts.
  // Include deleted sends in the rolling limits. No message bodies are read.
  db.exec('CREATE INDEX IF NOT EXISTS messages_by_send_time ON messages(channel_id, user_id, created_at) WHERE kind IS NULL');
  db.exec('CREATE INDEX IF NOT EXISTS messages_by_time ON messages(created_at)');
  db.exec('CREATE INDEX IF NOT EXISTS users_by_created ON users(created_at)');
  // For each message, picture or channel deleted, SQLite looks for the replies, messages, hidden messages and pictures
  // that point to it. Without these it read whole tables each time (deleting a channel held the server up for seconds).
  // One at a time, so a server still running during an update can write in between.
  db.exec('CREATE INDEX IF NOT EXISTS messages_by_reply ON messages(reply_to) WHERE reply_to IS NOT NULL');
  db.exec('CREATE INDEX IF NOT EXISTS messages_by_picture ON messages(picture_id) WHERE picture_id IS NOT NULL');
  db.exec('CREATE INDEX IF NOT EXISTS hidden_by_message ON hidden_messages(message_id)');
  db.exec('CREATE INDEX IF NOT EXISTS pictures_by_channel ON pictures(channel_id)');
  // Someone's sign-ins: looked up for each person a message notifies, and when one is trimmed or signed out.
  db.exec('CREATE INDEX IF NOT EXISTS sessions_by_user ON sessions(user_id, used_at)');
  // Calls still open when the server starts (see app.mjs, whose query needs these very words to use it): a call's words
  // change once it's over, so hardly anything is in here.
  db.exec(`CREATE INDEX IF NOT EXISTS messages_open_calls ON messages(created_at)
    WHERE kind = 'call' AND text = 'started a call'`);
  db.exec(`PRAGMA busy_timeout = ${wait}`);
  return db;
}

// The name part of a username (what's shown everywhere): "ana" for "ana#4821".
export const shownName = username => String(username ?? '').replace(/#\d{4}$/, '');

// A free username for `name`: name#tag, keeping `keepTag` when nobody else has name#keepTag, else 4 random digits.
// Returns null when all 9999 are taken.
export function handleFor(db, name, keepTag = null, selfId = '') {
  const taken = db.prepare('SELECT 1 FROM users WHERE username = ? AND id != ?');
  const free = tag => !taken.get(`${name}#${tag}`, selfId);
  if (keepTag && free(keepTag)) return `${name}#${keepTag}`;
  const tagOf = n => String(n).padStart(4, '0');
  for (let i = 0; i < 40; i++) {
    const tag = tagOf(1 + Math.floor(Math.random() * 9999));
    if (free(tag)) return `${name}#${tag}`;
  }
  const used = new Set(db.prepare('SELECT username FROM users WHERE username LIKE ? ESCAPE \'\\\'')
    .all(name.replace(/[\\%_]/g, '\\$&') + '#____').map(u => u.username.slice(-4)));
  for (let n = 1; n <= 9999; n++) if (!used.has(tagOf(n))) return `${name}#${tagOf(n)}`;
  return null;
}

// A full copy of the database every day in DATA_DIR/backups (the last 14 are kept). A day's copy is never replaced:
// a restart later that day would otherwise swap it for one made after whatever it was needed to undo (a deleted
// account was lost that way on 2026-12-17). The copying itself (seconds, with every picture in it) happens in a thread
// of its own, so nobody waits for it.
export function startBackups(db, dataDir, { delayMs = 60e3 } = {}) {
  const folder = join(dataDir, 'backups');
  mkdirSync(folder, { recursive: true, mode: 0o700 });
  chmodSync(folder, 0o700);
  for (const name of readdirSync(folder)) if (/^destinova-.*\.sqlite$/.test(name)) chmodSync(join(folder, name), 0o600);
  const { file } = db.prepare('PRAGMA database_list').all().find(d => d.name === 'main');
  const copyTo = part => {
    // A database in memory can't be opened a second time.
    if (!file) return db.exec(`VACUUM INTO '${part.replaceAll("'", "''")}'`);
    return new Promise((resolve, reject) => {
      const worker = new Worker(new URL('./backup-worker.mjs', import.meta.url), { workerData: { file, copy: part } });
      worker.once('error', reject);
      worker.once('exit', code => (code === 0 ? resolve() : reject(new Error(`it ended with code ${code}`))));
    });
  };
  const makeCopy = async () => {
    const name = `destinova-${new Date().toISOString().slice(0, 10)}.sqlite`;
    // Made under another name and renamed, so a copy cut short (a restart midway) isn't taken for the day's.
    const part = join(folder, `${name}.part`);
    try {
      if (existsSync(join(folder, name))) return;
      rmSync(part, { force: true });
      writeFileSync(part, '', { mode: 0o600 }); // private from the start: SQLite fills an empty file that is there
      await copyTo(part);
      chmodSync(part, 0o600);
      renameSync(part, join(folder, name));
      for (const old of readdirSync(folder).filter(f => f.endsWith('.sqlite')).sort().slice(0, -14)) rmSync(join(folder, old));
    } catch (error) {
      console.error('Backup failed:', error.message);
      try { rmSync(part, { force: true }); } catch { /* removed before the next try */ }
    }
  };
  // One at a time: asked again while a copy is being made, it's the same copy.
  let running = null;
  const backUp = () => (running ??= makeCopy().finally(() => { running = null; }));
  setTimeout(backUp, delayMs).unref();
  // Checked every hour, so a day isn't skipped when the server started late the day before.
  setInterval(backUp, 3600e3).unref();
  return backUp;
}
