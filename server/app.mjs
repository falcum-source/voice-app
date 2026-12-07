// The app's API: accounts, groups with invite codes, voice rooms, voice access tokens, blocking and reporting.
// Every phone, PC and web client talks to this; the live audio itself goes to LiveKit.
import express from 'express';
import { createHash, randomBytes, randomUUID, scrypt as scryptCb, timingSafeEqual } from 'node:crypto';
import { existsSync } from 'node:fs';
import { promisify } from 'node:util';

const scrypt = promisify(scryptCb);
const now = () => Date.now();
const hashToken = token => createHash('sha256').update(token).digest('hex');
const SESSION_DAYS = 90;
const MAX_GROUPS_OWNED = 25;
const MAX_ROOMS = 20;

class ApiError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
const fail = (status, message) => { throw new ApiError(status, message); };

async function hashPassword(password) {
  const salt = randomBytes(16);
  const key = await scrypt(password, salt, 64);
  return `scrypt$${salt.toString('base64url')}$${key.toString('base64url')}`;
}
async function checkPassword(password, stored) {
  const [, salt, key] = stored.split('$');
  const expected = Buffer.from(key, 'base64url');
  const actual = await scrypt(password, Buffer.from(salt, 'base64url'), expected.length);
  return timingSafeEqual(actual, expected);
}

// Invite codes people can read out loud: no 0/O or 1/I/L.
const codeLetters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const inviteCode = () => Array.from(randomBytes(8), byte => codeLetters[byte % codeLetters.length]).join('');

const text = (value, { min = 1, max, name }) => {
  const clean = String(value ?? '').trim().replace(/\s+/g, ' ');
  if (clean.length < min || clean.length > max) fail(400, `${name} must be ${min}–${max} characters.`);
  return clean;
};

// A few attempts a minute per address for sign-in and sign-up, so passwords can't be guessed quickly.
function limiter(limit, windowMs) {
  const hits = new Map();
  return (req, _res, next) => {
    const key = req.ip;
    const t = now();
    const recent = (hits.get(key) ?? []).filter(at => t - at < windowMs);
    if (recent.length >= limit) return next(new ApiError(429, 'Too many attempts. Wait a minute and try again.'));
    recent.push(t);
    hits.set(key, recent);
    if (hits.size > 10000) hits.clear();
    next();
  };
}

export function createApp({ db, liveKit, webDir, adminEmails = [], trustProxy = false, attemptsPerMinute = 10 }) {
  const app = express();
  if (trustProxy) app.set('trust proxy', 1);
  app.disable('x-powered-by');
  app.use(express.json({ limit: '32kb' }));

  // The browser version is served from the same address, so it needs no CORS. Desktop and phone apps
  // aren't browsers, so they aren't affected by CORS either.
  app.use((req, res, next) => {
    res.set({ 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer' });
    if (req.path.startsWith('/api/')) res.set('cache-control', 'no-store');
    next();
  });

  const q = {
    userById: db.prepare('SELECT id, email, username, created_at FROM users WHERE id = ?'),
    userByLogin: db.prepare('SELECT * FROM users WHERE email = ? OR username = ?'),
    insertUser: db.prepare('INSERT INTO users (id, email, username, password, created_at) VALUES (?, ?, ?, ?, ?)'),
    deleteUser: db.prepare('DELETE FROM users WHERE id = ?'),
    passwordOf: db.prepare('SELECT password FROM users WHERE id = ?'),
    insertSession: db.prepare('INSERT INTO sessions (token_hash, user_id, created_at, used_at) VALUES (?, ?, ?, ?)'),
    session: db.prepare('SELECT user_id, used_at FROM sessions WHERE token_hash = ?'),
    touchSession: db.prepare('UPDATE sessions SET used_at = ? WHERE token_hash = ?'),
    deleteSession: db.prepare('DELETE FROM sessions WHERE token_hash = ?'),
    deleteOldSessions: db.prepare('DELETE FROM sessions WHERE used_at < ?'),
    groupsOf: db.prepare(`SELECT g.id, g.name, g.owner_id FROM groups g JOIN members m ON m.group_id = g.id
      WHERE m.user_id = ? ORDER BY m.joined_at`),
    group: db.prepare('SELECT * FROM groups WHERE id = ?'),
    groupByCode: db.prepare('SELECT * FROM groups WHERE invite_code = ?'),
    ownedCount: db.prepare('SELECT COUNT(*) AS n FROM groups WHERE owner_id = ?'),
    insertGroup: db.prepare('INSERT INTO groups (id, name, owner_id, invite_code, created_at) VALUES (?, ?, ?, ?, ?)'),
    renameGroup: db.prepare('UPDATE groups SET name = ? WHERE id = ?'),
    setInvite: db.prepare('UPDATE groups SET invite_code = ? WHERE id = ?'),
    deleteGroup: db.prepare('DELETE FROM groups WHERE id = ?'),
    member: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
    members: db.prepare(`SELECT u.id, u.username FROM members m JOIN users u ON u.id = m.user_id
      WHERE m.group_id = ? ORDER BY u.username COLLATE NOCASE`),
    insertMember: db.prepare('INSERT OR IGNORE INTO members (group_id, user_id, joined_at) VALUES (?, ?, ?)'),
    deleteMember: db.prepare('DELETE FROM members WHERE group_id = ? AND user_id = ?'),
    banned: db.prepare('SELECT 1 FROM bans WHERE group_id = ? AND user_id = ?'),
    insertBan: db.prepare('INSERT OR IGNORE INTO bans (group_id, user_id) VALUES (?, ?)'),
    rooms: db.prepare('SELECT id, name FROM rooms WHERE group_id = ? ORDER BY created_at'),
    room: db.prepare('SELECT * FROM rooms WHERE id = ?'),
    roomCount: db.prepare('SELECT COUNT(*) AS n FROM rooms WHERE group_id = ?'),
    insertRoom: db.prepare('INSERT INTO rooms (id, group_id, name, created_at) VALUES (?, ?, ?, ?)'),
    renameRoom: db.prepare('UPDATE rooms SET name = ? WHERE id = ?'),
    deleteRoom: db.prepare('DELETE FROM rooms WHERE id = ?'),
    roomsOwnedBy: db.prepare('SELECT r.id FROM rooms r JOIN groups g ON g.id = r.group_id WHERE g.owner_id = ?'),
    blocks: db.prepare(`SELECT u.id, u.username FROM blocks b JOIN users u ON u.id = b.blocked_id WHERE b.user_id = ?
      ORDER BY u.username COLLATE NOCASE`),
    insertBlock: db.prepare('INSERT OR IGNORE INTO blocks (user_id, blocked_id) VALUES (?, ?)'),
    deleteBlock: db.prepare('DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?'),
    insertReport: db.prepare(`INSERT INTO reports (id, reporter_id, target_id, target_name, group_id, reason, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)`),
    openReports: db.prepare(`SELECT r.id, r.reason, r.created_at, r.target_id, r.target_name, r.group_id, u.username AS reporter
      FROM reports r LEFT JOIN users u ON u.id = r.reporter_id WHERE r.resolved_at IS NULL ORDER BY r.created_at DESC LIMIT 200`),
    resolveReport: db.prepare('UPDATE reports SET resolved_at = ? WHERE id = ?'),
  };
  const transaction = work => { db.exec('BEGIN'); try { const out = work(); db.exec('COMMIT'); return out; } catch (e) { db.exec('ROLLBACK'); throw e; } };
  const voiceRoom = roomId => 'room_' + roomId;
  const publicUser = user => ({ id: user.id, username: user.username, ...(user.email && { email: user.email }) });

  function startSession(userId) {
    const token = randomBytes(32).toString('base64url');
    q.insertSession.run(hashToken(token), userId, now(), now());
    return token;
  }

  const route = handler => async (req, res, next) => {
    try { res.json(await handler(req, res) ?? { ok: true }); } catch (error) { next(error); }
  };

  function auth(req, _res, next) {
    const token = /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1];
    const session = token && q.session.get(hashToken(token));
    if (!session || now() - session.used_at > SESSION_DAYS * 864e5) return next(new ApiError(401, 'Please sign in again.'));
    const user = q.userById.get(session.user_id);
    if (!user) return next(new ApiError(401, 'Please sign in again.'));
    if (now() - session.used_at > 3600e3) q.touchSession.run(now(), hashToken(token));
    req.user = user;
    req.tokenHash = hashToken(token);
    next();
  }

  function memberGroup(req, groupId = req.params.groupId) {
    const group = q.group.get(groupId);
    if (!group || !q.member.get(group.id, req.user.id)) fail(404, 'That group was not found.');
    return group;
  }
  function ownedGroup(req, groupId) {
    const group = memberGroup(req, groupId);
    if (group.owner_id !== req.user.id) fail(403, 'Only the group owner can do that.');
    return group;
  }

  async function groupDetail(group, viewerId) {
    const members = q.members.all(group.id);
    const names = new Map(members.map(m => [m.id, m.username]));
    const rooms = await Promise.all(q.rooms.all(group.id).map(async room => ({
      ...room,
      inVoice: (await liveKit.participants(voiceRoom(room.id))).filter(id => names.has(id)).map(id => ({ id, username: names.get(id) })),
    })));
    const isOwner = group.owner_id === viewerId;
    return { id: group.id, name: group.name, ownerId: group.owner_id, isOwner, inviteCode: group.invite_code, rooms, members };
  }

  // ---------- Accounts ----------
  const signLimit = limiter(attemptsPerMinute, 60e3);

  app.post('/api/signup', signLimit, route(async req => {
    const email = text(req.body.email, { min: 3, max: 254, name: 'Email' }).toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) fail(400, 'Enter a valid email address.');
    const username = text(req.body.username, { min: 2, max: 24, name: 'Username' });
    if (!/^[A-Za-z0-9_.]+$/.test(username)) fail(400, 'Usernames can use letters, numbers, dots and underscores.');
    const password = String(req.body.password ?? '');
    if (password.length < 8 || password.length > 200) fail(400, 'Passwords must be at least 8 characters.');
    if (q.userByLogin.get(email, username)) fail(409, 'That email or username is already taken.');
    const id = randomUUID();
    q.insertUser.run(id, email, username, await hashPassword(password), now());
    return { token: startSession(id), user: publicUser(q.userById.get(id)) };
  }));

  app.post('/api/login', signLimit, route(async req => {
    const login = String(req.body.login ?? '').trim();
    const user = login && q.userByLogin.get(login.toLowerCase(), login);
    const ok = user && await checkPassword(String(req.body.password ?? ''), user.password);
    if (!ok) fail(401, 'Wrong email/username or password.');
    q.deleteOldSessions.run(now() - SESSION_DAYS * 864e5);
    return { token: startSession(user.id), user: publicUser(user) };
  }));

  app.post('/api/logout', auth, route(req => { q.deleteSession.run(req.tokenHash); }));
  app.get('/api/me', auth, route(req => ({ user: publicUser(req.user), admin: adminEmails.includes(req.user.email) })));

  // Deleting an account removes the person, their sign-ins, memberships, blocks and the groups they own.
  app.delete('/api/me', auth, signLimit, route(async req => {
    const stored = q.passwordOf.get(req.user.id).password;
    if (!await checkPassword(String(req.body.password ?? ''), stored)) fail(401, 'That password is not right.');
    const ownedRooms = q.roomsOwnedBy.all(req.user.id);
    const joinedRooms = q.groupsOf.all(req.user.id).flatMap(g => q.rooms.all(g.id));
    q.deleteUser.run(req.user.id);
    await Promise.all([...ownedRooms.map(room => liveKit.removeAll(voiceRoom(room.id))),
      ...joinedRooms.map(room => liveKit.removeParticipant(voiceRoom(room.id), req.user.id))]);
  }));

  // ---------- Groups ----------
  app.get('/api/groups', auth, route(req => ({
    groups: q.groupsOf.all(req.user.id).map(g => ({ id: g.id, name: g.name, isOwner: g.owner_id === req.user.id })),
  })));

  app.post('/api/groups', auth, route(async req => {
    const name = text(req.body.name, { max: 40, name: 'Group name' });
    if (q.ownedCount.get(req.user.id).n >= MAX_GROUPS_OWNED) fail(400, `You can own up to ${MAX_GROUPS_OWNED} groups.`);
    const id = randomUUID();
    transaction(() => {
      q.insertGroup.run(id, name, req.user.id, inviteCode(), now());
      q.insertMember.run(id, req.user.id, now());
      q.insertRoom.run(randomUUID(), id, 'Lobby', now());
    });
    return { group: await groupDetail(q.group.get(id), req.user.id) };
  }));

  app.post('/api/groups/join', auth, signLimit, route(async req => {
    const code = String(req.body.code ?? '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    const group = code && q.groupByCode.get(code);
    if (!group) fail(404, 'No group has that invite code.');
    if (q.banned.get(group.id, req.user.id)) fail(403, 'You were removed from that group.');
    q.insertMember.run(group.id, req.user.id, now());
    return { group: await groupDetail(group, req.user.id) };
  }));

  app.get('/api/groups/:groupId', auth, route(async req => ({ group: await groupDetail(memberGroup(req), req.user.id) })));

  app.patch('/api/groups/:groupId', auth, route(async req => {
    const group = ownedGroup(req);
    q.renameGroup.run(text(req.body.name, { max: 40, name: 'Group name' }), group.id);
    return { group: await groupDetail(q.group.get(group.id), req.user.id) };
  }));

  app.delete('/api/groups/:groupId', auth, route(async req => {
    const group = ownedGroup(req);
    const rooms = q.rooms.all(group.id);
    q.deleteGroup.run(group.id);
    await Promise.all(rooms.map(room => liveKit.removeAll(voiceRoom(room.id))));
  }));

  app.post('/api/groups/:groupId/invite', auth, route(req => {
    const group = ownedGroup(req);
    const code = inviteCode();
    q.setInvite.run(code, group.id);
    return { inviteCode: code };
  }));

  app.post('/api/groups/:groupId/leave', auth, route(req => {
    const group = memberGroup(req);
    if (group.owner_id === req.user.id) fail(400, 'Owners can delete the group instead of leaving it.');
    q.deleteMember.run(group.id, req.user.id);
  }));

  // Owners can remove someone (and keep them out with ban: true). They are also dropped from voice at once.
  app.delete('/api/groups/:groupId/members/:userId', auth, route(async req => {
    const group = ownedGroup(req);
    const target = req.params.userId;
    if (target === req.user.id) fail(400, 'You can’t remove yourself.');
    transaction(() => {
      q.deleteMember.run(group.id, target);
      if (req.query.ban === '1' || req.body?.ban) q.insertBan.run(group.id, target);
    });
    await Promise.all(q.rooms.all(group.id).map(room => liveKit.removeParticipant(voiceRoom(room.id), target)));
  }));

  // ---------- Voice rooms ----------
  app.post('/api/groups/:groupId/rooms', auth, route(async req => {
    const group = ownedGroup(req);
    if (q.roomCount.get(group.id).n >= MAX_ROOMS) fail(400, `A group can have up to ${MAX_ROOMS} voice rooms.`);
    q.insertRoom.run(randomUUID(), group.id, text(req.body.name, { max: 32, name: 'Room name' }), now());
    return { group: await groupDetail(group, req.user.id) };
  }));

  function roomFor(req) {
    const room = q.room.get(req.params.roomId);
    if (!room) fail(404, 'That room was not found.');
    return { room, group: memberGroup(req, room.group_id) };
  }

  app.patch('/api/rooms/:roomId', auth, route(async req => {
    const { room, group } = roomFor(req);
    ownedGroup(req, group.id);
    q.renameRoom.run(text(req.body.name, { max: 32, name: 'Room name' }), room.id);
    return { group: await groupDetail(group, req.user.id) };
  }));

  app.delete('/api/rooms/:roomId', auth, route(async req => {
    const { room, group } = roomFor(req);
    ownedGroup(req, group.id);
    if (q.roomCount.get(group.id).n <= 1) fail(400, 'A group needs at least one voice room.');
    q.deleteRoom.run(room.id);
    await liveKit.removeAll(voiceRoom(room.id));
    return { group: await groupDetail(group, req.user.id) };
  }));

  // The pass for joining a room's voice: valid for a few hours, only for this room and this person.
  app.post('/api/rooms/:roomId/token', auth, route(req => {
    const { room } = roomFor(req);
    if (!liveKit.ready) fail(503, 'Voice is not set up on this server yet.');
    return { url: liveKit.url, token: liveKit.joinToken(voiceRoom(room.id), req.user.id, req.user.username), room: room.name };
  }));

  // ---------- Safety: blocking and reporting ----------
  app.get('/api/blocks', auth, route(req => ({ blocked: q.blocks.all(req.user.id) })));
  app.post('/api/blocks/:userId', auth, route(req => {
    if (req.params.userId === req.user.id) fail(400, 'You can’t block yourself.');
    if (!q.userById.get(req.params.userId)) fail(404, 'That person was not found.');
    q.insertBlock.run(req.user.id, req.params.userId);
  }));
  app.delete('/api/blocks/:userId', auth, route(req => { q.deleteBlock.run(req.user.id, req.params.userId); }));

  app.post('/api/reports', auth, limiter(20, 3600e3), route(req => {
    const target = q.userById.get(String(req.body.userId ?? ''));
    if (!target) fail(404, 'That person was not found.');
    const reason = text(req.body.reason, { min: 3, max: 1000, name: 'Reason' });
    const groupId = req.body.groupId ? String(req.body.groupId) : null;
    q.insertReport.run(randomUUID(), req.user.id, target.id, target.username, groupId, reason, now());
  }));

  // Reports are read by the app's admins (ADMIN_EMAILS).
  const admin = (req, _res, next) => next(adminEmails.includes(req.user.email) ? undefined : new ApiError(403, 'Admins only.'));
  app.get('/api/admin/reports', auth, admin, route(() => ({ reports: q.openReports.all() })));
  app.post('/api/admin/reports/:reportId/resolve', auth, admin, route(req => { q.resolveReport.run(now(), req.params.reportId); }));

  app.get('/api/health', async (_req, res) => res.json({ ok: true, voice: await liveKit.status() }));
  app.use('/api', (_req, _res, next) => next(new ApiError(404, 'Not found.')));

  // ---------- The browser version ----------
  if (webDir && existsSync(webDir)) {
    app.use(express.static(webDir, {
      setHeaders: (res, path) => res.set('cache-control', /index\.html$|flutter_service_worker|version\.json/.test(path) ? 'no-cache' : 'public, max-age=3600'),
    }));
    app.get('/{*path}', (_req, res) => res.sendFile('index.html', { root: webDir }));
  }

  app.use((error, _req, res, _next) => {
    if (error instanceof ApiError) return res.status(error.status).json({ error: error.message });
    if (error.type === 'entity.parse.failed') return res.status(400).json({ error: 'The request was not valid JSON.' });
    console.error(error);
    res.status(500).json({ error: 'Something went wrong on the server.' });
  });
  return app;
}
