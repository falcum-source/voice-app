// Keeping Destinova safe: reports, the admins' moderation queue, suspending accounts, and the automatic picture check.
//
// - Anyone can report a person (from their profile card) or a message (holding or right-clicking it). A message's
//   report keeps a copy of what it said and showed, so deleting it doesn't hide it. In an end-to-end encrypted chat the
//   server can't read messages, so the reporter's app sends what it showed them.
// - The admins (ADMIN_EMAILS) get an email about each new report, and see them all in the app (Settings → Moderation):
//   they can remove the message, suspend the account for some days or for good, or dismiss the report. The reporter
//   sees what came of it (Settings → Privacy & safety); someone suspended is told why, until when, and how to appeal
//   when they try to sign in.
// - Pictures are checked when they're sent (see scanner.mjs): clearly sexual ones are refused, borderline ones go
//   through and are reported for an admin to look at.
import { randomUUID } from 'node:crypto';
import { pictureType, MAX_PICTURE_BYTES } from './chat.mjs';

const FOREVER = 8.64e15; // the largest date there is: suspended for good

export function createModeration({ db, now, fail, text, mail = { ready: false }, adminEmails = [], contactEmail = '', scanner = null }) {
  const q = {
    insert: db.prepare(`INSERT INTO reports (id, reporter_id, target_id, target_name, group_id, reason, created_at, message_id,
      channel_id, content, evidence, evidence_type, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
    report: db.prepare('SELECT * FROM reports WHERE id = ?'),
    setEvidence: db.prepare('UPDATE reports SET evidence = ?, evidence_type = ? WHERE id = ? AND evidence IS NULL'),
    list: db.prepare(`SELECT r.id, r.source, r.reason, r.created_at, r.target_id, r.target_name, r.group_id, r.message_id, r.content,
        r.evidence IS NOT NULL AS has_picture, r.resolved_at, r.action, r.note, u.username AS reporter, g.name AS group_name, g.kind AS group_kind,
        t.suspended_until, (SELECT COUNT(*) FROM reports o WHERE o.target_id = r.target_id) AS target_reports,
        (SELECT deleted = 0 FROM messages m WHERE m.id = r.message_id) AS message_there
      FROM reports r LEFT JOIN users u ON u.id = r.reporter_id LEFT JOIN groups g ON g.id = r.group_id LEFT JOIN users t ON t.id = r.target_id
      WHERE (? OR r.resolved_at IS NULL) ORDER BY r.resolved_at IS NOT NULL, r.created_at DESC LIMIT 200`),
    resolve: db.prepare('UPDATE reports SET resolved_at = ?, action = ?, note = ?, resolved_by = ? WHERE id = ?'),
    mine: db.prepare(`SELECT target_name, reason, created_at, resolved_at, action FROM reports WHERE reporter_id = ?
      ORDER BY created_at DESC LIMIT 50`),
    user: db.prepare('SELECT id, username, email, suspended_until, suspended_reason FROM users WHERE id = ?'),
    suspend: db.prepare('UPDATE users SET suspended_until = ?, suspended_reason = ? WHERE id = ?'),
    endSessions: db.prepare('DELETE FROM sessions WHERE user_id = ?'),
    message: db.prepare(`SELECT m.id, m.user_id, m.text, m.enc, m.deleted, m.picture_id, m.channel_id, c.group_id FROM messages m
      JOIN channels c ON c.id = m.channel_id WHERE m.id = ?`),
    picture: db.prepare('SELECT image, type FROM pictures WHERE id = ?'),
    member: db.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?'),
  };

  const isAdmin = user => adminEmails.includes(String(user?.email ?? '').toLowerCase());
  const appeal = contactEmail ? ` If you think this is a mistake, email ${contactEmail}.` : '';
  // What someone suspended is told (when they try to sign in), or null when they aren't.
  function suspension(user) {
    if (!user?.suspended_until || user.suspended_until <= now()) return null;
    const until = user.suspended_until >= FOREVER ? 'permanently' : `until ${new Date(user.suspended_until).toUTCString().replace(/:\d\d GMT$/, ' UTC')}`;
    return `Your account is suspended ${until}${user.suspended_reason ? `: ${user.suspended_reason}` : ''}.${appeal}`;
  }

  function notifyAdmins(subject, lines) {
    if (!mail.ready || !adminEmails.length) return;
    const body = `${lines.join('\n')}\n\nOpen Destinova → Settings → Moderation to deal with it.`;
    mail.send({ to: adminEmails.join(', '), subject, text: body })
      .catch(error => console.error('Report email failed:', error.message));
  }

  function addReport({ reporterId = null, target, groupId = null, reason, messageId = null, channelId = null, content = null,
    evidence = null, evidenceType = null, source = 'user' }) {
    const id = randomUUID();
    q.insert.run(id, reporterId, target.id, target.username, groupId, reason, now(), messageId, channelId, content, evidence, evidenceType, source);
    notifyAdmins(`New ${source === 'auto' ? 'automatic ' : ''}report on Destinova: ${target.username}`, [
      `${source === 'auto' ? 'The picture check' : 'Someone'} reported ${target.username}.`, `Reason: ${reason}`,
      ...(content ? [`Message: ${content.slice(0, 500)}`] : []),
    ]);
    return id;
  }

  /**
   * Checks a picture someone is putting up (`where`: what it's for, for the report). Refuses clearly sexual ones; lets
   * borderline ones through but reports them. Encrypted pictures can't be checked and aren't given here.
   */
  async function checkPicture(bytes, type, user, { where, groupId = null, channelId = null } = {}) {
    const result = await scanner?.check(bytes);
    if (!result || result.verdict === 'ok') return;
    const score = `explicit ${Math.round(result.explicit * 100)}%, suggestive ${Math.round(result.sexy * 100)}%`;
    if (result.verdict === 'block') {
      // Not kept: it was never shown to anyone. The admins see that someone tried.
      addReport({ target: user, groupId, channelId, source: 'auto', reason: `A picture for ${where} was refused as sexual content (${score}).` });
      fail(400, 'That picture can’t be sent: it looks like sexual content, which isn’t allowed on Destinova.');
    }
    addReport({ target: user, groupId, channelId, source: 'auto', evidence: bytes, evidenceType: type,
      reason: `A picture for ${where} might be sexual content (${score}). It was let through: check it.` });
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

    // A report about a person ({ userId }) or one of their messages ({ messageId, and for an encrypted one, content:
    // what the reporter's app showed }). A picture in an encrypted message goes up after, to /api/reports/:id/picture.
    app.post('/api/reports', auth, limiter(20, 3600e3, req => req.user.id), route(req => {
      const reason = text(req.body.reason, { min: 3, max: 1000, name: 'Reason' });
      let groupId = req.body.groupId ? String(req.body.groupId) : null;
      let message = null;
      let target;
      if (req.body.messageId) {
        message = q.message.get(String(req.body.messageId));
        if (!message || !q.member.get(message.group_id, req.user.id)) fail(404, 'That message is gone.');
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
        channelId: message?.channel_id ?? null, content, evidence, evidenceType });
      return { report: { id, picture: Boolean(message?.enc && message.picture_id) } };
    }));

    // The picture of a reported encrypted message, as the reporter's app opened it.
    app.post('/api/reports/:reportId/picture', auth, raw({ type: () => true, limit: MAX_PICTURE_BYTES }), route(req => {
      const report = q.report.get(req.params.reportId);
      if (!report || report.reporter_id !== req.user.id) fail(404, 'That report was not found.');
      const bytes = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const type = bytes.length ? pictureType(bytes) : undefined;
      if (!type) fail(400, 'Choose a PNG, JPEG, WebP or GIF picture.');
      q.setEvidence.run(bytes, type, report.id);
    }));

    // Your reports and what came of them.
    app.get('/api/me/reports', auth, route(req => ({
      reports: q.mine.all(req.user.id).map(r => ({
        about: r.target_name, reason: r.reason, at: r.created_at, resolvedAt: r.resolved_at,
        outcome: !r.resolved_at ? 'We’re looking at it.' : r.action === 'dismissed'
          ? 'We looked at it and didn’t find a rule broken.' : 'We took action. Thanks for reporting.',
      })),
    })));

    // ---------- For the admins ----------
    app.get('/api/admin/reports', auth, admin, route(req => ({
      reports: q.list.all(req.query.all === '1' ? 1 : 0).map(r => ({
        id: r.id, source: r.source, reason: r.reason, at: r.created_at, reporter: r.reporter ?? null,
        target: { id: r.target_id, username: r.target_name, reports: r.target_reports,
          suspendedUntil: r.suspended_until && r.suspended_until > now() ? r.suspended_until : null },
        where: r.group_id ? { id: r.group_id, kind: r.group_kind ?? 'server', name: r.group_kind === 'server' ? r.group_name : null } : null,
        messageId: r.message_id, messageThere: r.message_there === 1, content: r.content, hasPicture: Boolean(r.has_picture),
        resolvedAt: r.resolved_at, action: r.action, note: r.note,
      })),
    })));

    app.get('/api/admin/reports/:reportId/picture', auth, admin, (req, res, next) => {
      try {
        const report = q.report.get(req.params.reportId);
        if (!report?.evidence) fail(404, 'No picture.');
        res.set({ 'content-type': report.evidence_type, 'cache-control': 'private, no-store' }).end(Buffer.from(report.evidence));
      } catch (error) {
        next(error);
      }
    });

    // Deciding on a report: { removeMessage, suspendDays (0: no, -1: for good), note (told to the person suspended) }.
    // With none of them it's dismissed.
    app.post('/api/admin/reports/:reportId/resolve', auth, admin, route(req => {
      const report = q.report.get(req.params.reportId);
      if (!report) fail(404, 'That report was not found.');
      const note = String(req.body?.note ?? '').trim().slice(0, 500);
      const done = [];
      if (req.body?.removeMessage && report.message_id) {
        const message = q.message.get(report.message_id);
        if (message && !message.deleted) {
          removeMessage(message);
          done.push('removed the message');
        }
      }
      const days = Number(req.body?.suspendDays) || 0;
      if (days && report.target_id) {
        const until = days < 0 ? FOREVER : now() + Math.min(days, 3650) * 864e5;
        q.suspend.run(until, note || 'breaking the community rules', report.target_id);
        q.endSessions.run(report.target_id);
        done.push(days < 0 ? 'banned the account' : `suspended the account for ${days} day${days === 1 ? '' : 's'}`);
        changed(report.target_id);
      }
      q.resolve.run(now(), done.length ? done.join(', ') : 'dismissed', note || null, req.user.id, report.id);
    }));

    app.post('/api/admin/users/:userId/unsuspend', auth, admin, route(req => {
      q.suspend.run(null, null, req.params.userId);
    }));
  }

  return { routes, suspension, checkPicture, addReport, isAdmin };
}
