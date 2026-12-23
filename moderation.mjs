// Keeping Destinova safe: reports, the admins' moderation queue, suspending accounts, and the automatic picture check.
//
// - Anyone can report a person (from their profile card) or a message (holding or right-clicking it), picking why from
//   a list (REPORT_CATEGORIES, or "Something else" with their own words) and adding screenshots if they like. A
//   message's report keeps a copy of what it said and showed, so deleting it doesn't hide it. In an end-to-end
//   encrypted chat the server can't read messages, so the reporter's app sends what it showed them.
// - The admins (ADMIN_EMAILS) get an email about each new report, and see them all in the app (Settings → Moderation):
//   they can remove the message, suspend the account for some days or for good, or dismiss the report. The reporter
//   sees what came of it (Settings → Privacy & Security); someone suspended is told why, until when, and how to appeal
//   when they try to sign in. For each reported person the admins can open their log: every report about them and
//   what came of it, and their recent messages in servers (DMs and group chats are encrypted, so not those).
// - A child at risk (category 'child') is handled at once: a reported message with pictures or videos is hidden for
//   everyone straight away, and every picture and video in it is copied into the report first (videos kept as files go
//   in the evidence folder), so the evidence stays for the police even if the message or the account is deleted. The
//   reported person's email is kept with the report too. The admins' email says what to do (report it to Child Focus
//   or the police; never download or forward it), and an admin can mark the report as passed to the police, which
//   bans the account for good.
// - Pictures (and videos, from a few of their frames) are checked when they're sent (see scanner.mjs). In a server
//   channel, any that look sexual (clearly or borderline) are removed: never shown, kept with an automatic report,
//   and the sender can appeal. An appeal goes to the admins, who either let it through (that picture or video can then
//   be sent by them) or keep it removed; the sender is emailed either way and sees it in Settings → Privacy & Security.
//   Elsewhere (DMs, profile pictures, emoji...) clearly sexual ones are refused, borderline ones go through and are
//   reported for an admin to look at.
import { createHash, randomUUID } from 'node:crypto';
import { copyFile, mkdir } from 'node:fs/promises';
import { join } from 'node:path';
import { pictureType, MAX_PICTURE_BYTES } from './chat.mjs';

const FOREVER = 8.64e15; // the largest date there is: suspended for good
const MAX_SCREENSHOTS = 5; // per report
// Where a child at risk can be reported in Belgium (shown to the admins with such a report).
export const CHILD_SAFETY_HELP = 'Report it to Child Focus (childfocus.be, or call 116 000) or to the federal police '
  + '(police.be), with the report’s details. Don’t download, screenshot or forward the picture or video: it is kept on '
  + 'the server as evidence, and the police can ask for it there.';

/** Why someone can be reported, as the app lists them. "other" needs the reporter's own words. */
export const REPORT_CATEGORIES = {
  harassment: 'Harassment or bullying',
  hate: 'Hate speech or discrimination',
  threats: 'Threats or violence',
  sexual: 'Sexual content',
  child: 'A child may be at risk',
  selfharm: 'Self-harm or suicide',
  spam: 'Spam or scams',
  impersonation: 'Pretending to be someone else',
  other: 'Something else',
};

// What the admins see of a report (the queue, and a person's log). Whether its picture is still up is only compared when
// both have the same size: with CASE, as SQLite reads both pictures (up to 10 MB) for an AND too.
const REPORT_FIELDS = `SELECT r.id, r.source, r.category, r.reason, r.created_at, r.target_id, r.target_name, r.group_id, r.message_id,
    r.content, r.evidence IS NOT NULL AS has_picture, r.refused_for, r.resolved_at, r.action, r.note,
    r.resolved_by, handler.username AS handler, r.decision_history, r.allowed_hash, u.username AS reporter, g.name AS group_name,
    g.kind AS group_kind, t.suspended_until, t.suspension_report_id, (SELECT COUNT(*) FROM reports o WHERE o.target_id = r.target_id) AS target_reports,
    (SELECT deleted = 0 FROM messages m WHERE m.id = r.message_id) AS message_there,
    (SELECT COUNT(*) FROM report_pictures p WHERE p.report_id = r.id) AS screenshots,
    (SELECT COUNT(*) FROM report_media x WHERE x.report_id = r.id) AS media, r.held, r.target_email, r.appeal, r.appealed_at,
    (SELECT CASE WHEN length(a.image) = length(r.evidence) THEN a.image = r.evidence ELSE 0 END
      FROM avatars a WHERE a.user_id = r.target_id) AS is_avatar,
    (SELECT CASE WHEN length(b.image) = length(r.evidence) THEN b.image = r.evidence ELSE 0 END
      FROM banners b WHERE b.user_id = r.target_id) AS is_banner,
    EXISTS (SELECT 1 FROM blocked_pictures b WHERE b.report_id = r.id) AS blocked_here
  FROM reports r LEFT JOIN users u ON u.id = r.reporter_id LEFT JOIN groups g ON g.id = r.group_id LEFT JOIN users t ON t.id = r.target_id
    LEFT JOIN users handler ON handler.id = r.resolved_by`;

/** Someone by name: name#1234, or just the name while only one person has it ({ id, username, email }). */
export function userByName(db, fail, input) {
  const name = String(input ?? '').trim().replace(/^@/, '');
  if (!name) fail(400, 'Type their name.');
  let user = db.prepare("SELECT id, username, email FROM users WHERE username = ? AND id != 'deleted'").get(name);
  if (!user && /^[A-Za-z0-9_.]{2,24}$/.test(name)) {
    const named = db.prepare("SELECT id, username, email FROM users WHERE username LIKE ? ESCAPE '\\' LIMIT 2")
      .all(name.replace(/[\\%_]/g, '\\$&') + '#____');
    if (named.length > 1) fail(400, `More than one person is called ${name}. Add their # number (like ${name}#1234).`);
    user = named[0];
  }
  if (!user) fail(404, `Nobody is called ${name}.`);
  return user;
}

export function createModeration({ db, now, fail, text, mail = { ready: false }, adminEmails = [], contactEmail = '', scanner = null, testersBefore = 0,
  mediaDir = null, evidenceDir = null, canSee = () => true, suspended = () => {} }) {
  const q = {
    insert: db.prepare(`INSERT INTO reports (id, reporter_id, target_id, target_name, group_id, reason, created_at, message_id,
      channel_id, content, evidence, evidence_type, source, category, target_email) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    report: db.prepare('SELECT * FROM reports WHERE id = ?'),
    setEvidence: db.prepare('UPDATE reports SET evidence = ?, evidence_type = ? WHERE id = ? AND evidence IS NULL'),
    list: db.prepare(`${REPORT_FIELDS}
      WHERE (? OR r.resolved_at IS NULL) ORDER BY r.resolved_at IS NOT NULL,
        CASE WHEN r.resolved_at IS NULL AND r.category IN ('child', 'threats', 'selfharm') THEN 0 ELSE 1 END,
        r.created_at DESC LIMIT 200`),
    about: db.prepare(`${REPORT_FIELDS} WHERE r.target_id = ? ORDER BY r.created_at DESC LIMIT 200`),
    screenshotCount: db.prepare('SELECT COUNT(*) AS n FROM report_pictures WHERE report_id = ?'),
    addScreenshot: db.prepare('INSERT INTO report_pictures (report_id, n, image, type) VALUES (?, ?, ?, ?)'),
    screenshot: db.prepare('SELECT image, type FROM report_pictures WHERE report_id = ? AND n = ?'),
    profile: db.prepare(`SELECT id, username, status, created_at, suspended_until, suspended_reason,
        (SELECT COUNT(*) FROM reports WHERE reporter_id = users.id) AS reports_made FROM users WHERE id = ?`),
    servers: db.prepare(`SELECT g.id, g.name, g.owner_id = ? AS owner, m.joined_at FROM members m JOIN groups g ON g.id = m.group_id
      WHERE m.user_id = ? AND g.kind = 'server' ORDER BY m.joined_at`),
    // Their recent messages that the server can read: in servers' text channels (DMs and group chats are encrypted).
    recentMessages: db.prepare(`SELECT m.id, m.text, m.enc, m.deleted, m.picture_id, m.created_at, m.edited_at, c.name AS channel,
        g.id AS group_id, g.name AS group_name, g.kind AS group_kind
      FROM messages m JOIN channels c ON c.id = m.channel_id JOIN groups g ON g.id = c.group_id
      WHERE m.user_id = ? AND m.kind IS NULL AND m.enc IS NULL AND g.kind = 'server' ORDER BY m.seq DESC LIMIT ?`),
    encryptedCount: db.prepare(`SELECT COUNT(*) AS n FROM messages m WHERE m.user_id = ? AND m.kind IS NULL AND m.enc IS NOT NULL
      AND m.created_at >= ?`),
    // An unblock can follow a decision directly. Keep the original handler as well as the latest one.
    resolve: db.prepare(`UPDATE reports SET resolved_at = ?, action = ?, note = ?, resolved_by = ?,
      decision_history = CASE WHEN resolved_by IS NULL THEN decision_history ELSE
        json_insert(coalesce(decision_history, '[]'), '$[#]', json_object('action', action, 'note', note,
          'resolvedAt', resolved_at, 'resolvedBy', (SELECT username FROM users WHERE id = reports.resolved_by))) END
      WHERE id = ?`),
    revert: db.prepare(`UPDATE reports SET resolved_at = NULL, resolved_by = NULL, action = NULL, note = NULL,
      allowed_hash = NULL, decision_history = json_insert(coalesce(decision_history, '[]'), '$[#]',
        json_object('action', action, 'note', note, 'resolvedAt', resolved_at, 'resolvedBy', ?,
          'revertedBy', ?, 'revertedAt', ?)) WHERE id = ?`),
    mine: db.prepare(`SELECT target_name, reason, created_at, resolved_at, action FROM reports WHERE reporter_id = ?
      ORDER BY created_at DESC LIMIT 50`),
    user: db.prepare('SELECT id, username, email, suspended_until, suspended_reason FROM users WHERE id = ?'),
    suspend: db.prepare('UPDATE users SET suspended_until = ?, suspended_reason = ?, suspension_report_id = ? WHERE id = ?'),
    liftForReport: db.prepare(`UPDATE users SET suspended_until = NULL, suspended_reason = NULL, suspension_report_id = NULL
      WHERE id = ? AND suspension_report_id = ?`),
    endSessions: db.prepare('DELETE FROM sessions WHERE user_id = ?'),
    message: db.prepare(`SELECT m.id, m.user_id, m.text, m.enc, m.deleted, m.picture_id, m.more_pictures, m.channel_id, c.group_id FROM messages m
      JOIN channels c ON c.id = m.channel_id WHERE m.id = ?`),
    // Pictures and videos only: a file or voice message isn't something the reports page can show.
    // A video kept as a file isn't copied into the report (it's too big); the message is linked.
    picture: db.prepare('SELECT image, type FROM pictures WHERE id = ? AND kind IS NULL AND file IS NULL'),
    member: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
    // A child-safety report's copies of the message's pictures and videos.
    attachment: db.prepare('SELECT image, file, type, enc, video FROM pictures WHERE id = ?'),
    keptAlready: db.prepare('SELECT 1 FROM report_media x JOIN reports r ON r.id = x.report_id WHERE r.message_id = ? LIMIT 1'),
    addMedia: db.prepare('INSERT INTO report_media (report_id, n, image, file, type, video, enc) VALUES (?, ?, ?, ?, ?, ?, ?)'),
    media: db.prepare('SELECT image, file, type, video, enc FROM report_media WHERE report_id = ? AND n = ?'),
    mediaList: db.prepare('SELECT n, type, video, enc FROM report_media WHERE report_id = ? ORDER BY n'),
    hold: db.prepare('UPDATE reports SET held = 1 WHERE id = ?'),
    // Blocking a reported profile picture: taken off the account, and refused wherever it's put up again.
    avatar: db.prepare('SELECT image FROM avatars WHERE user_id = ?'),
    dropAvatar: db.prepare('DELETE FROM avatars WHERE user_id = ?'),
    block: db.prepare('INSERT OR IGNORE INTO blocked_pictures (hash, blocked_at, blocked_by, report_id) VALUES (?, ?, ?, ?)'),
    blocked: db.prepare('SELECT report_id FROM blocked_pictures WHERE hash = ?'),
    otherBlock: db.prepare('SELECT 1 FROM blocked_pictures WHERE hash = ? AND report_id IS NOT ?'),
    blockForReport: db.prepare('SELECT 1 FROM blocked_pictures WHERE hash = ? AND report_id = ?'),
    unblockReport: db.prepare('DELETE FROM blocked_pictures WHERE report_id = ?'),
    // Removed by the picture check, and appeals against that (see judge).
    setHash: db.prepare('UPDATE reports SET picture_hash = ? WHERE id = ?'),
    setRefused: db.prepare('UPDATE reports SET refused_for = ? WHERE id = ?'),
    dropEvidence: db.prepare('UPDATE reports SET evidence = NULL, evidence_type = NULL WHERE id = ?'),
    putAvatar: db.prepare(`INSERT INTO avatars (user_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    // The same for a profile banner.
    banner: db.prepare('SELECT image FROM banners WHERE user_id = ?'),
    dropBanner: db.prepare('DELETE FROM banners WHERE user_id = ?'),
    putBanner: db.prepare(`INSERT INTO banners (user_id, image, type, updated_at) VALUES (?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET image = excluded.image, type = excluded.type, updated_at = excluded.updated_at`),
    // A grant belongs to its report so reverting it leaves independent approvals intact.
    allowed: db.prepare(`SELECT 1 FROM reports WHERE target_id = ? AND allowed_hash = ?
      UNION ALL SELECT 1 FROM allowed_pictures WHERE user_id = ? AND hash = ?`),
    allow: db.prepare('UPDATE reports SET allowed_hash = ? WHERE id = ?'),
    appeal: db.prepare('UPDATE reports SET appeal = ?, appealed_at = ?, resolved_at = NULL, action = NULL, resolved_by = NULL WHERE id = ?'),
    removedOfMine: db.prepare(`SELECT r.id, r.reason, r.created_at, r.appealed_at, r.resolved_at, r.action, r.note,
      g.name AS group_name
      FROM reports r LEFT JOIN groups g ON g.id = r.group_id WHERE r.target_id = ? AND r.picture_hash IS NOT NULL
      ORDER BY r.created_at DESC LIMIT 50`),
  };
  const hashOf = bytes => createHash('sha256').update(bytes).digest('hex');

  // The owners (ADMIN_EMAILS, set on the server) are admins and can make others admins (users.site_admin), who can do
  // everything the owners can (statistics, moderation, crash reports, updates channels) except make or remove admins.
  const isOwner = user => adminEmails.includes(String(user?.email ?? '').toLowerCase());
  const isAdmin = user => isOwner(user) || user?.site_admin === 1;
  const adminQ = {
    made: db.prepare("SELECT id, username, email FROM users WHERE site_admin = 1 AND id != 'deleted' ORDER BY username"),
    set: db.prepare('UPDATE users SET site_admin = ? WHERE id = ?'),
    testers: db.prepare(`SELECT id, username FROM users WHERE id != 'deleted' AND (app_tester = 1 OR (app_tester = 0
      AND created_at < ? AND email NOT LIKE '%.invalid' AND email NOT LIKE '%@guest.test')) ORDER BY username`),
    setTester: db.prepare('UPDATE users SET app_tester = ? WHERE id = ?'),
    supporters: db.prepare("SELECT id, username FROM users WHERE supporter = 1 AND id != 'deleted' ORDER BY username"),
    // Giving the badge also turns it on on their card (they can turn it off in Settings → Profile).
    addSupporter: db.prepare(`UPDATE users SET supporter = 1, badges = CASE WHEN supporter = 1 THEN badges
      WHEN badges IS NULL OR badges = '' THEN 'supporter' ELSE badges || ',supporter' END WHERE id = ?`),
    removeSupporter: db.prepare('UPDATE users SET supporter = 0 WHERE id = ?'),
    developers: db.prepare("SELECT id, username FROM users WHERE developer = 1 AND id != 'deleted' ORDER BY username"),
    addDeveloper: db.prepare(`UPDATE users SET developer = 1, badges = CASE WHEN developer = 1 THEN badges
      WHEN badges IS NULL OR badges = '' THEN 'developer' ELSE badges || ',developer' END WHERE id = ?`),
    removeDeveloper: db.prepare('UPDATE users SET developer = 0 WHERE id = ?'),
  };
  // The app's testers: everyone who joined before enrollment closed (testersBefore; not guests or the
  // app review accounts), and whoever an admin adds. users.app_tester: 1 added by an admin, -1 taken off by one, 0 as
  // their account's age says.
  // testersBefore is a time, or a function giving the current enrollment cutoff (see features.mjs).
  const testersCutoff = () => (typeof testersBefore === 'function' ? testersBefore() : testersBefore);
  const isTester = user => user?.app_tester === 1 || (user?.app_tester === 0 && user.created_at < testersCutoff()
    && !/(\.invalid|@guest\.test)$/i.test(String(user.email ?? '')));
  const countTesters = () => adminQ.testers.all(testersCutoff()).length;
  // Supporters: whoever an admin gives the Supporter badge (users.supporter).
  const isSupporter = user => user?.supporter === 1;
  // Developers: whoever an owner gives the Developer badge (users.developer).
  const isDeveloper = user => user?.developer === 1;
  const allAdminEmails = () => [...new Set([...adminEmails, ...adminQ.made.all().map(u => u.email.toLowerCase())])];
  const appeal = contactEmail ? ` If you think this is a mistake, email ${contactEmail}.` : '';
  // What someone suspended is told (when they try to sign in), or null when they aren't.
  function suspension(user) {
    if (!user?.suspended_until || user.suspended_until <= now()) return null;
    const until = user.suspended_until >= FOREVER ? 'permanently' : `until ${new Date(user.suspended_until).toUTCString().replace(/:\d\d GMT$/, ' UTC')}`;
    return `Your account is suspended ${until}${user.suspended_reason ? `: ${user.suspended_reason}` : ''}.${appeal}`;
  }

  function notifyAdmins(subject, lines) {
    const to = mail.ready ? allAdminEmails() : [];
    if (!to.length) return;
    const body = `${lines.join('\n')}\n\nOpen Destinova → Settings → Moderation to deal with it.`;
    mail.send({ to: to.join(', '), subject, text: body })
      .catch(error => console.error('Report email failed:', error.message));
  }

  function addReport({ reporterId = null, target, groupId = null, reason, messageId = null, channelId = null, content = null,
    evidence = null, evidenceType = null, source = 'user', category = null, notify = true }) {
    const id = randomUUID();
    const child = category === 'child';
    q.insert.run(id, reporterId, target.id, target.username, groupId, reason, now(), messageId, channelId, content, evidence, evidenceType,
      source, category, child ? target.email ?? null : null);
    if (notify) notifyReport({ target, reason, content, source, category });
    return id;
  }
  function notifyReport({ target, reason, content, source = 'user', category = null, held = false }) {
    const urgent = category === 'child' || category === 'selfharm' || category === 'threats';
    notifyAdmins(`${urgent ? 'Urgent: ' : ''}New ${source === 'security' ? 'account security ' : source === 'auto' ? 'automatic ' : ''}report on Destinova: ${target.username}`, [
      `${source === 'security' ? 'Destinova account protection' : source === 'auto' ? 'The picture check' : 'Someone'} reported ${target.username}.`, `Reason: ${reason}`,
      ...(content ? [`Message: ${content.slice(0, 500)}`] : []),
      ...(category === 'child' ? ['', ...(held ? ['The message has been hidden for everyone, and its pictures and videos are kept as evidence.'] : []),
        'Look at it in the app first: if it is real, mark the report as passed to the police there.', CHILD_SAFETY_HELP] : []),
    ]);
  }

  // Copies every picture and video of a reported message into the report (see report_media), before it's hidden.
  async function keepMedia(reportId, message) {
    let ids = [];
    try {
      ids = JSON.parse(message.more_pictures ?? '[]');
    } catch {}
    ids = [message.picture_id, ...(Array.isArray(ids) ? ids : [])].filter(id => typeof id === 'string');
    let n = 0;
    for (const pictureId of ids) {
      const p = q.attachment.get(pictureId);
      if (!p) continue;
      let file = null;
      if (p.file) {
        if (!mediaDir || !evidenceDir) continue;
        file = `${reportId}-${n}`;
        try {
          await mkdir(evidenceDir, { recursive: true });
          await copyFile(join(mediaDir, p.file), join(evidenceDir, file));
        } catch (error) {
          console.error('Keeping a reported video failed:', error.message);
          continue;
        }
      }
      q.addMedia.run(reportId, n++, p.file ? null : Buffer.from(p.image ?? Buffer.alloc(0)), file, p.type ?? 'application/octet-stream',
        p.video ? 1 : 0, p.enc ? 1 : 0);
    }
    return n;
  }

  /**
   * Checks a picture someone is putting up (`where`: what it's for, for the report). Refuses clearly sexual ones; lets
   * borderline ones through but reports them. Encrypted pictures can't be checked and aren't given here.
   */
  // [blockedOnly]: only refuse one an admin blocked, without scanning it (a picture scanned when it first went up).
  async function checkPicture(bytes, type, user, { where, groupId = null, channelId = null, server = false, blockedOnly = false } = {}) {
    // One an admin blocked (see the resolve route) is refused whether the check is on or not.
    if (q.blocked.get(hashOf(bytes))) fail(400, 'That picture can’t be used: it was removed by Destinova’s moderators.');
    if (!scanner || scanner.enabled === false || blockedOnly) return;
    const hash = hashOf(bytes);
    if (q.allowed.get(user.id, hash, user.id, hash)) return; // let through by an admin before (an appeal, or a refused profile picture)
    judge(await scanner.check(bytes), bytes, type, user, { what: 'A picture', where, groupId, channelId, hash: server ? hash : null });
  }

  /**
   * The same for a video, from a few of its frames (`frames()`: JPEGs, see media.mjs; only taken when the check is
   * on): its worst frame counts, and is what the admins see in a report.
   */
  async function checkVideo(takeFrames, user, { where, groupId = null, channelId = null, server = false, hash = null } = {}) {
    if (!scanner || scanner.enabled === false) return;
    if (!server) hash = null;
    if (hash && q.allowed.get(user.id, hash, user.id, hash)) return; // let through on appeal before
    const frames = await takeFrames();
    let worst = null, shown = null;
    for (const frame of frames) {
      const result = await scanner.check(frame);
      if (result && (!worst || result.explicit + result.sexy / 2 > worst.explicit + worst.sexy / 2)) [worst, shown] = [result, frame];
      if (worst?.verdict === 'block') break;
    }
    judge(worst, shown, 'image/jpeg', user, { what: 'A video', where, groupId, channelId, hash });
  }

  // `hash`: given in a server channel (the picture's or video's fingerprint): anything flagged is removed there, with
  // an appeal (see the top of this file).
  function judge(result, bytes, type, user, { what, where, groupId, channelId, hash = null }) {
    if (!result || result.verdict === 'ok') return;
    const score = result.nsfwOnly ? `NSFW ${Math.round(result.explicit * 100)}%`
      : `explicit ${Math.round(result.explicit * 100)}%, suggestive ${Math.round(result.sexy * 100)}%`;
    if (hash) {
      // Kept (for an appeal), and handled already: the admins only hear about it if the sender appeals.
      const id = addReport({ target: user, groupId, channelId, source: 'auto', category: 'sexual', evidence: bytes, evidenceType: type,
        reason: `${what} for ${where} was removed as sexual content (${score}).`, notify: false });
      q.setHash.run(hash, id);
      q.resolve.run(now(), 'removed automatically', null, null, id);
      fail(400, `That ${what.slice(2).toLowerCase()} was removed: it looks like sexual content, which isn’t allowed in servers. `
        + 'If you think that’s wrong, you can appeal.', { appeal: id });
    }
    if (result.verdict === 'block') {
      // Never shown to anyone, but kept with the report until an admin decides, so they can check it (and let a profile
      // picture through if the check got it wrong). Taken off the report once it's handled.
      const id = addReport({ target: user, groupId, channelId, source: 'auto', evidence: bytes, evidenceType: type,
        reason: `${what} for ${where} was refused as sexual content (${score}).` });
      q.setRefused.run(where === 'a profile picture' ? 'avatar' : where === 'a profile banner' ? 'banner' : 'other', id);
      fail(400, `That ${what.slice(2).toLowerCase()} can’t be sent: it looks like sexual content, which isn’t allowed on Destinova.`);
    }
    addReport({ target: user, groupId, channelId, source: 'auto', evidence: bytes, evidenceType: type,
      reason: `${what} for ${where} might be sexual content (${score}). It was let through: check it.` });
  }

  function routes(app, { auth, route, limiter, raw, removeMessage, changed = () => {} }) {
    const admin = (req, _res, next) => {
      try {
        if (!isAdmin(req.user)) fail(403, 'Admins only.');
        next();
      } catch (error) {
        next(error);
      }
    };

    // Destinova's admins: the owners (ADMIN_EMAILS) and whoever they made admins. Any admin sees the list; only an
    // owner adds ({ name }: name#1234, or just the name while only one person has it) or removes them.
    const adminList = req => ({ canManage: isOwner(req.user),
      owners: adminEmails.map(email => db.prepare('SELECT username FROM users WHERE email = ?').get(email)?.username).filter(Boolean),
      admins: adminQ.made.all().filter(u => !isOwner(u)).map(u => ({ id: u.id, username: u.username })),
      // The app's testers (see isTester): any admin adds or removes them. They can show a Tester badge on their card.
      testers: adminQ.testers.all(testersCutoff()).map(u => ({ id: u.id, username: u.username })),
      // Supporters (see isSupporter): any admin gives or takes the Supporter badge.
      supporters: adminQ.supporters.all().map(u => ({ id: u.id, username: u.username })),
      // Developers (see isDeveloper): only an owner gives or takes the Developer badge.
      developers: adminQ.developers.all().map(u => ({ id: u.id, username: u.username })),
    });
    const byName = input => userByName(db, fail, input);
    const owner = (req, _res, next) => {
      try {
        if (!isOwner(req.user)) fail(403, 'Only the owners can make or remove admins.');
        next();
      } catch (error) {
        next(error);
      }
    };
    app.get('/api/admin/admins', auth, admin, route(req => adminList(req)));
    app.post('/api/admin/admins', auth, owner, route(req => {
      const user = byName(req.body?.name);
      if (isOwner(user)) fail(400, `${user.username} is already an owner.`);
      adminQ.set.run(1, user.id);
      return adminList(req);
    }));
    app.delete('/api/admin/admins/:userId', auth, owner, route(req => {
      adminQ.set.run(0, req.params.userId);
      return adminList(req);
    }));
    app.post('/api/admin/testers', auth, admin, route(req => {
      adminQ.setTester.run(1, byName(req.body?.name).id);
      return adminList(req);
    }));
    app.delete('/api/admin/testers/:userId', auth, admin, route(req => {
      adminQ.setTester.run(-1, req.params.userId);
      return adminList(req);
    }));
    app.post('/api/admin/supporters', auth, admin, route(req => {
      adminQ.addSupporter.run(byName(req.body?.name).id);
      return adminList(req);
    }));
    app.delete('/api/admin/supporters/:userId', auth, admin, route(req => {
      adminQ.removeSupporter.run(req.params.userId);
      return adminList(req);
    }));
    app.post('/api/admin/developers', auth, owner, route(req => {
      adminQ.addDeveloper.run(byName(req.body?.name).id);
      return adminList(req);
    }));
    app.delete('/api/admin/developers/:userId', auth, owner, route(req => {
      adminQ.removeDeveloper.run(req.params.userId);
      return adminList(req);
    }));

    // A report about a person ({ userId }) or one of their messages ({ messageId, and for an encrypted one, content:
    // what the reporter's app showed }), saying why: { category (one of REPORT_CATEGORIES), details (needed for
    // "other") }, or from older apps just { reason }. A picture in an encrypted message goes up after, to
    // /api/reports/:id/picture, and the reporter's screenshots to /api/reports/:id/screenshots.
    const childHides = new Map(); // reporter → { day, n }: messages their reports hid at once today
    app.post('/api/reports', auth, limiter(20, 3600e3, req => req.user.id), route(async req => {
      let category = null;
      let reason;
      if (req.body.category != null) {
        category = String(req.body.category);
        if (!Object.hasOwn(REPORT_CATEGORIES, category)) fail(400, 'Choose why you’re reporting them.');
        const details = category === 'other'
          ? text(req.body.details, { min: 3, max: 1000, name: 'What happened' })
          : String(req.body.details ?? '').trim().slice(0, 1000);
        reason = details ? `${REPORT_CATEGORIES[category]}: ${details}` : REPORT_CATEGORIES[category];
      } else {
        reason = text(req.body.reason, { min: 3, max: 1000, name: 'Reason' });
      }
      let groupId = req.body.groupId ? String(req.body.groupId) : null;
      let message = null;
      let target;
      if (req.body.messageId) {
        message = q.message.get(String(req.body.messageId));
        // Only a message you can see: being in its server isn't enough for one in a channel that's closed to you.
        if (!message || !q.member.get(message.group_id, req.user.id) || !canSee(message.channel_id, message.group_id, req.user.id)) {
          fail(404, 'That message is gone.');
        }
        target = q.user.get(message.user_id);
        groupId = message.group_id;
      } else {
        target = q.user.get(String(req.body.userId ?? ''));
      }
      if (!target) fail(404, 'That person was not found.');
      if (target.id === req.user.id) fail(400, 'You can’t report yourself.');
      let content = null;
      let evidence = null;
      let evidenceType = null;
      if (message) {
        if (message.enc) {
          content = String(req.body.content ?? '').slice(0, 4000) || null;
        } else {
          content = message.deleted ? null : message.text;
          const picture = message.picture_id && q.picture.get(message.picture_id);
          if (picture && !message.deleted) [evidence, evidenceType] = [Buffer.from(picture.image), picture.type];
        }
      }
      const id = addReport({ reporterId: req.user.id, target, groupId, reason, messageId: message?.id ?? null,
        channelId: message?.channel_id ?? null, content, evidence, evidenceType, category, notify: false });
      // A child at risk, in a message with pictures or videos: they're kept as evidence, and the message is hidden for
      // everyone now, without waiting for an admin.
      // (A few a day from one person: more are still reported, and wait for an admin like any report, so nobody can
      // take down a server's pictures one after another by reporting them.)
      let hidden = false;
      const day = Math.floor(now() / 864e5);
      const hides = childHides.get(req.user.id);
      const hidesToday = hides?.day === day ? hides.n : 0;
      // The evidence is kept every time, whatever the count: the sender deleting the message mustn't destroy it.
      // (Once per message: a report of one that's already kept doesn't copy its pictures and videos again.)
      if (category === 'child' && message && !message.deleted && message.picture_id && !q.keptAlready.get(message.id)) {
        await keepMedia(id, message);
      }
      if (category === 'child' && message && !message.deleted && message.picture_id && hidesToday < 3) {
        if (childHides.size > 5000) childHides.clear();
        childHides.set(req.user.id, { day, n: hidesToday + 1 });
        const still = q.message.get(message.id);
        if (still && !still.deleted) removeMessage(still);
        q.hold.run(id);
        hidden = true;
      }
      notifyReport({ target, reason, content, category, held: hidden });
      return { report: { id, picture: Boolean(message?.enc && message.picture_id), screenshots: MAX_SCREENSHOTS, hidden } };
    }));

    // A screenshot the reporter adds to their report (up to MAX_SCREENSHOTS), one picture per request.
    app.post('/api/reports/:reportId/screenshots', auth, limiter(60, 3600e3, req => req.user.id),
      raw({ type: () => true, limit: MAX_PICTURE_BYTES }), route(req => {
        const report = q.report.get(req.params.reportId);
        if (!report || report.reporter_id !== req.user.id) fail(404, 'That report was not found.');
        const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
        const type = bytes.length ? pictureType(bytes) : undefined;
        if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
        const n = q.screenshotCount.get(report.id).n;
        if (n >= MAX_SCREENSHOTS) fail(400, `A report can have up to ${MAX_SCREENSHOTS} pictures.`);
        q.addScreenshot.run(report.id, n, bytes, type);
        return { n };
      }));

    // The picture of a reported encrypted message, as the reporter's app opened it.
    app.post('/api/reports/:reportId/picture', auth, raw({ type: () => true, limit: MAX_PICTURE_BYTES }), route(req => {
      const report = q.report.get(req.params.reportId);
      if (!report || report.reporter_id !== req.user.id) fail(404, 'That report was not found.');
      // Only for an encrypted message with a picture (or one deleted since): the server keeps any other message's
      // picture itself, and the admins mustn't be shown a picture as the reported message's that it never had.
      // A held report's message is gone already (hidden as it was reported): its picture may still follow.
      const message = report.message_id && q.message.get(report.message_id);
      if (!report.held && (!message?.picture_id || !(message.enc || message.deleted))) fail(400, 'That report has no picture to add.');
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const type = bytes.length ? pictureType(bytes) : undefined;
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      q.setEvidence.run(bytes, type, report.id);
    }));

    // Your reports and what came of them, and your pictures and videos the check removed (with your appeals).
    app.get('/api/me/reports', auth, route(req => ({
      reports: q.mine.all(req.user.id).map(r => ({
        about: r.target_name, reason: r.reason, at: r.created_at, resolvedAt: r.resolved_at,
        outcome: !r.resolved_at ? 'We’re looking at it.' : r.action === 'dismissed'
          ? 'We looked at it and didn’t find a rule broken.' : 'We took action. Thanks for reporting.',
      })),
      removed: q.removedOfMine.all(req.user.id).map(r => ({
        id: r.id, at: r.created_at, canAppeal: !r.appealed_at,
        what: `${r.reason.startsWith('A video') ? 'A video' : 'A picture'} you sent${r.group_name ? ` in ${r.group_name}` : ''}`,
        outcome: !r.appealed_at ? 'Removed by the picture check as sexual content.'
          : !r.resolved_at ? 'You appealed: we’re looking at it.'
          : r.action?.includes('accepted the appeal') ? 'Appeal accepted: you can send it again.'
          : `Appeal turned down: it stays removed${r.note ? ` (${r.note})` : ''}.`,
      })),
    })));

    // Appealing against the picture check removing your picture or video ({ reason }: your words, optional). Once.
    app.post('/api/appeals/:reportId', auth, limiter(10, 3600e3, req => req.user.id), route(req => {
      const report = q.report.get(req.params.reportId);
      if (!report?.picture_hash || report.target_id !== req.user.id) fail(404, 'That was not found.');
      if (report.appealed_at) fail(400, 'You already appealed. We’ll email you what we decide.');
      const reason = String(req.body?.reason ?? '').trim().slice(0, 1000);
      q.appeal.run(reason || null, now(), report.id);
      notifyAdmins(`Appeal on Destinova: ${req.user.username}`, [
        `${req.user.username} says the picture check got it wrong.`, `What it did: ${report.reason}`,
        ...(reason ? [`Their words: ${reason}`] : []),
        '', 'Let it through, or keep it removed.',
      ]);
      return { appealed: true };
    }));

    // ---------- For the admins ----------
    const reportJson = r => ({
      id: r.id, source: r.source, category: r.category, reason: r.reason, at: r.created_at, reporter: r.source === 'security' ? 'Destinova account protection' : r.reporter ?? null,
      target: { id: r.target_id, username: r.target_name, reports: r.target_reports,
        suspendedUntil: r.suspended_until && r.suspended_until > now() ? r.suspended_until : null },
      where: r.group_id ? { id: r.group_id, kind: r.group_kind ?? 'server', name: r.group_kind === 'server' ? r.group_name : null } : null,
      messageId: r.message_id, messageThere: r.message_there === 1, content: r.content, hasPicture: Boolean(r.has_picture),
      // The reported picture is the person's profile picture right now: the admins can remove and block it.
      profilePicture: r.is_avatar === 1,
      // A profile picture the check refused (kept until handled): the admins remove (block) it or let them keep it.
      refusedProfilePicture: r.refused_for === 'avatar' && Boolean(r.has_picture),
      // The same for their profile banner: it's their banner now, or the check refused it as their banner.
      banner: r.is_banner === 1,
      refusedBanner: r.refused_for === 'banner' && Boolean(r.has_picture),
      // Blocked when this report was handled: the admins can unblock it (the check or they got it wrong).
      suspensionHere: r.suspension_report_id === r.id && r.suspended_until > now(),
      unlinkedSuspension: r.suspension_report_id == null && r.suspended_until > now(),
      blockHere: r.blocked_here === 1,
      pictureBlocked: r.blocked_here === 1 && Boolean(r.has_picture),
      screenshots: r.screenshots, resolvedAt: r.resolved_at, action: r.action, note: r.note,
      resolvedBy: r.handler ?? null, canRevert: r.resolved_by != null && r.resolved_at != null,
      pictureAllowed: r.allowed_hash != null, history: JSON.parse(r.decision_history ?? '[]'),
      ...(r.appealed_at && { appeal: { at: r.appealed_at, text: r.appeal ?? null } }),
      ...(r.category === 'child' && { childSafety: { help: CHILD_SAFETY_HELP, hidden: r.held === 1, email: r.target_email ?? null,
        media: q.mediaList.all(r.id).map(m => ({ n: m.n, type: m.type, video: m.video === 1, encrypted: m.enc === 1 })) } }),
    });
    app.get('/api/admin/reports', auth, admin, route(req => ({ reports: q.list.all(req.query.all === '1' ? 1 : 0).map(reportJson) })));

    app.get('/api/admin/reports/:reportId/screenshots/:n', auth, admin, (req, res, next) => {
      try {
        const picture = q.screenshot.get(req.params.reportId, Number(req.params.n));
        if (!picture) fail(404, 'No picture.');
        res.set({ 'content-type': picture.type, 'cache-control': 'private, no-store' }).end(Buffer.from(picture.image));
      } catch (error) {
        next(error);
      }
    });

    // A reported person's log: their account, every report about them and what came of it, the servers they're in and
    // their recent messages there (?limit, up to 500). DMs and group chats are end-to-end encrypted: only how many
    // messages they sent there in the last 30 days.
    app.get('/api/admin/users/:userId/log', auth, admin, route(req => {
      const user = q.profile.get(req.params.userId);
      if (!user) fail(404, 'That account no longer exists.');
      const limit = Math.min(Math.max(Number(req.query.limit) || 100, 1), 500);
      return {
        user: { id: user.id, username: user.username, status: user.status ?? null, joinedAt: user.created_at,
          suspendedUntil: user.suspended_until && user.suspended_until > now() ? user.suspended_until : null,
          suspendedReason: user.suspended_until && user.suspended_until > now() ? user.suspended_reason : null,
          reportsMade: user.reports_made },
        reports: q.about.all(user.id).map(reportJson),
        servers: q.servers.all(user.id, user.id).map(g => ({ id: g.id, name: g.name, owner: Boolean(g.owner), joinedAt: g.joined_at })),
        messages: q.recentMessages.all(user.id, limit).map(m => ({
          id: m.id, at: m.created_at, editedAt: m.edited_at, text: m.text, deleted: Boolean(m.deleted), picture: Boolean(m.picture_id),
          where: { id: m.group_id, name: m.group_name, channel: m.channel },
        })),
        encryptedMessages: q.encryptedCount.get(user.id, now() - 30 * 864e5).n,
      };
    }));

    app.get('/api/admin/reports/:reportId/picture', auth, admin, (req, res, next) => {
      try {
        const report = q.report.get(req.params.reportId);
        if (!report?.evidence) fail(404, 'No picture.');
        res.set({ 'content-type': report.evidence_type, 'cache-control': 'private, no-store' }).end(Buffer.from(report.evidence));
      } catch (error) {
        next(error);
      }
    });

    // One of a child-safety report's kept pictures or videos (see keepMedia), for the admins to look at.
    app.get('/api/admin/reports/:reportId/media/:n', auth, admin, (req, res, next) => {
      try {
        const m = q.media.get(req.params.reportId, Number(req.params.n));
        if (!m) fail(404, 'Not kept.');
        const headers = { 'content-type': m.enc ? 'application/octet-stream' : m.type, 'cache-control': 'private, no-store' };
        if (!m.file) return res.set(headers).end(Buffer.from(m.image));
        res.sendFile(join(evidenceDir, m.file), { headers, dotfiles: 'allow' }, error => {
          if (error && !res.headersSent) next(error);
        });
      } catch (error) {
        next(error);
      }
    });

    app.post('/api/admin/reports/:reportId/revert', auth, admin, route(req => {
      db.exec('BEGIN IMMEDIATE');
      try {
        const report = q.report.get(req.params.reportId);
        if (!report) fail(404, 'That report was not found.');
        if (!report.resolved_by || report.resolved_at !== req.body?.resolvedAt) {
          fail(409, 'That decision is no longer available. Refresh the reports and try again.');
        }
        // A refused picture's bytes may already be gone. Its block still belongs to this report.
        q.liftForReport.run(report.target_id, report.id);
        q.unblockReport.run(report.id);
        q.revert.run(q.user.get(report.resolved_by)?.username ?? null, req.user.username, now(), report.id);
        db.exec('COMMIT');
      } catch (error) { db.exec('ROLLBACK'); throw error; }
    }));

    // Deciding on a report: { removeMessage, keepPicture (the reported picture is fine after all: unblocked and
    // let through for them; a refused or blocked profile picture is put back up),
    // removePicture (takes the reported picture off their
    // profile if it's their profile picture, and blocks it: it's refused wherever it's put up again), suspendDays (0: no, -1: for good), note (told to the person suspended),
    // police (a child-safety report passed to Child Focus or the police: the account is banned for good), allow (an
    // appeal against the picture check: accepted, so they can send that picture or video) }. With none of them it's
    // dismissed (an appeal: turned down, it stays removed).
    app.post('/api/admin/reports/:reportId/resolve', auth, admin, route(req => {
      const report = q.report.get(req.params.reportId);
      if (!report) fail(404, 'That report was not found.');
      if (report.resolved_at != null && !(req.body?.keepPicture === true && report.evidence && !req.body?.removePicture
        && !req.body?.removeMessage && !req.body?.suspendDays && !req.body?.police
        && q.blockForReport.get(hashOf(Buffer.from(report.evidence)), report.id))) {
        fail(409, 'This report has already been handled. Refresh to see the decision.');
      }
      if (req.body?.keepPicture && report.evidence && q.otherBlock.get(hashOf(Buffer.from(report.evidence)), report.id)) {
        fail(409, 'Another report blocks this picture. Review that report before restoring it.');
      }
      const note = String(req.body?.note ?? '').trim().slice(0, 500);
      const done = [];
      if (req.body?.removeMessage && report.message_id) {
        const message = q.message.get(report.message_id);
        if (message && !message.deleted) {
          removeMessage(message);
          done.push('removed the message');
        }
      }
      if (req.body?.removePicture && report.evidence) {
        const avatar = report.target_id && q.avatar.get(report.target_id);
        if (avatar && Buffer.from(avatar.image).equals(Buffer.from(report.evidence))) {
          q.dropAvatar.run(report.target_id);
          done.push('removed the profile picture');
        }
        const banner = report.target_id && q.banner.get(report.target_id);
        if (banner && Buffer.from(banner.image).equals(Buffer.from(report.evidence))) {
          q.dropBanner.run(report.target_id);
          done.push('removed the banner');
        }
        q.block.run(hashOf(Buffer.from(report.evidence)), now(), req.user.id, report.id);
        done.push('blocked the picture');
      }
      const police = req.body?.police === true && report.category === 'child';
      if (police) done.push('passed to the police');
      const days = police ? -1 : Number(req.body?.suspendDays) || 0;
      if (days && report.target_id) {
        const until = days < 0 ? FOREVER : now() + Math.min(days, 3650) * 864e5;
        q.suspend.run(until, note || 'breaking the community rules', report.id, report.target_id);
        q.endSessions.run(report.target_id);
        suspended(report.target_id);
        done.push(days < 0 ? 'banned the account' : `suspended the account for ${days} day${days === 1 ? '' : 's'}`);
        changed(report.target_id);
      }
      // Let them keep the reported picture after all (the check, or an earlier decision, got it wrong): unblocked, and
      // the check lets it through for them from now on. A profile picture the check refused, or one taken off their
      // profile when it was blocked (while they have none), is put up as their profile picture.
      if (req.body?.keepPicture === true && !req.body?.removePicture && report.evidence && report.target_id
        && q.user.get(report.target_id)) {
        const bytes = Buffer.from(report.evidence);
        const hash = hashOf(bytes);
        if (q.blockForReport.get(hash, report.id)) {
          q.unblockReport.run(report.id);
          done.push('unblocked the picture');
        }
        q.allow.run(hash, report.id);
        const previous = report.action ?? JSON.parse(report.decision_history ?? '[]').at(-1)?.action ?? '';
        const wasAvatar = report.refused_for === 'avatar' || /removed the profile picture/.test(previous);
        const avatar = q.avatar.get(report.target_id);
        if (!avatar && wasAvatar) q.putAvatar.run(report.target_id, bytes, report.evidence_type, now());
        // A banner the check refused (or one taken off when it was blocked) goes back up as their banner, unless
        // they've put up another one since.
        const wasBanner = report.refused_for === 'banner' || /removed the banner/.test(previous);
        const banner = q.banner.get(report.target_id);
        if (!banner && wasBanner) q.putBanner.run(report.target_id, bytes, report.evidence_type, now());
        if (wasAvatar || (avatar && Buffer.from(avatar.image).equals(bytes))) done.push('let them keep the profile picture');
        else if (wasBanner || (banner && Buffer.from(banner.image).equals(bytes))) done.push('let them keep the banner');
        else done.push('let the picture through');
      }
      // A refused picture is kept only until it's handled.
      if (report.refused_for) q.dropEvidence.run(report.id);
      // An appeal against the picture check: accepted (that picture or video can be sent by them now) or turned down.
      const appealed = Boolean(report.appealed_at && report.picture_hash && report.target_id);
      const allow = appealed && req.body?.allow === true;
      if (allow) {
        q.allow.run(report.picture_hash, report.id);
        done.unshift('accepted the appeal');
      } else if (appealed) {
        done.unshift('kept it removed');
      }
      // Decided again (a blocked picture unblocked): what was done before stays in the record.
      const action = done.length ? done.join(', ') : 'dismissed';
      q.resolve.run(now(), report.resolved_at && report.action && !appealed ? `${report.action}; later ${action}` : action,
        note || null, req.user.id, report.id);
      const person = appealed && mail.ready ? q.user.get(report.target_id) : null;
      if (person?.email) {
        const what = report.reason.startsWith('A video') ? 'video' : 'picture';
        mail.send({ to: person.email, subject: `Your appeal on Destinova was ${allow ? 'accepted' : 'turned down'}`,
          text: allow
            ? `We looked at the ${what} the picture check removed, and it's fine. You can send it again now.`
            : `We looked at the ${what} the picture check removed, and it stays removed: sexual content isn't allowed in servers.${note ? `\n\n${note}` : ''}` })
          .catch(error => console.error('Appeal email failed:', error.message));
      }
    }));

    app.post('/api/admin/users/:userId/unsuspend', auth, admin, route(req => {
      q.suspend.run(null, null, null, req.params.userId);
    }));
  }

  return { routes, suspension, checkPicture, checkVideo, addReport, isAdmin, isOwner, isTester, countTesters, isSupporter, isDeveloper };
}
