// A grant belongs to the server, never to its members or to a template. A section is a
// saved filter with a discussion. Item art is shared within one channel (one ACL) only.
import { randomUUID } from 'node:crypto';

export function createCombos({ db, fail, now, text, transaction, isOwner, can, channelFor, access,
  mayWriteIn, allowedWords, allowedLinks, pictureShape, bump, groupChanged }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS combo_grants (
      group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
      granted_by TEXT REFERENCES users(id) ON DELETE SET NULL, granted_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS combo_items (
      id TEXT PRIMARY KEY, channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      model TEXT NOT NULL, skin TEXT NOT NULL, lookup TEXT NOT NULL,
      picture TEXT REFERENCES pictures(id) ON DELETE SET NULL,
      UNIQUE(channel_id, lookup)
    );
    CREATE INDEX IF NOT EXISTS combo_items_type ON combo_items(channel_id,model,skin);
    CREATE TABLE IF NOT EXISTS combos (
      id TEXT PRIMARY KEY, channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      glove_id TEXT NOT NULL REFERENCES combo_items(id) ON DELETE CASCADE,
      knife_id TEXT NOT NULL REFERENCES combo_items(id) ON DELETE CASCADE,
      created_by TEXT REFERENCES users(id) ON DELETE SET NULL, updated_at INTEGER NOT NULL,
      color TEXT NOT NULL, price INTEGER, screenshot TEXT REFERENCES pictures(id) ON DELETE SET NULL,
      UNIQUE(glove_id,knife_id)
    );
    CREATE INDEX IF NOT EXISTS combos_latest ON combos(channel_id,updated_at);
    CREATE INDEX IF NOT EXISTS combos_knife ON combos(knife_id);
    CREATE TABLE IF NOT EXISTS combo_favorites (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      combo_id TEXT NOT NULL REFERENCES combos(id) ON DELETE CASCADE,
      PRIMARY KEY(user_id,combo_id)
    );
    CREATE INDEX IF NOT EXISTS combo_favorites_combo ON combo_favorites(combo_id);
    CREATE TABLE IF NOT EXISTS combo_sections (
      id TEXT PRIMARY KEY, channel_id TEXT NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
      name TEXT NOT NULL COLLATE NOCASE, color TEXT NOT NULL, field TEXT NOT NULL, value TEXT NOT NULL,
      UNIQUE(channel_id,name)
    );
    CREATE TABLE IF NOT EXISTS combo_replies (
      id TEXT PRIMARY KEY, combo_id TEXT REFERENCES combos(id) ON DELETE CASCADE,
      section_id TEXT REFERENCES combo_sections(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      body TEXT NOT NULL, created_at INTEGER NOT NULL, CHECK((combo_id IS NULL) != (section_id IS NULL))
    );
    CREATE INDEX IF NOT EXISTS combo_replies_pair ON combo_replies(combo_id,created_at);
    CREATE INDEX IF NOT EXISTS combo_replies_section ON combo_replies(section_id,created_at);
  `);
  const grant = db.prepare('SELECT 1 FROM combo_grants WHERE group_id=?');
  const enabled = id => Boolean(grant.get(id));
  const ownerOnly = req => {
    if (!isOwner(req.user)) fail(403, 'Only the Destinova owner can manage combo channel access.');
  };
  const page = req => Math.min(Number.MAX_SAFE_INTEGER, Math.max(0, Math.trunc(Number(req.query.offset) || 0)));
  const tone = color => {
    if (typeof color !== 'string' || !/^#[0-9a-f]{6}$/i.test(color)) fail(400, 'Choose a color.');
    return color.toLowerCase();
  };
  function scope(req, write = false) {
    const { channel, group } = channelFor(req, req.params.channelId, { send: write });
    if (channel.kind !== 'combos' || group.kind !== 'server' || !enabled(group.id)) fail(404, 'Combo channel not found.');
    const me = req.user.id;
    if (write) mayWriteIn(group, me);
    const manager = can(group, me, 'manage_channels');
    const moderate = manager || can(group, me, 'manage_messages');
    function clean(value, name, max = 60) {
      if (typeof value !== 'string') fail(400, 'Enter a value for ' + name + '.');
      const words = text(value, { name, max });
      allowedWords(group, words, null, me, channel.id);
      allowedLinks(group, me, words, null);
      return words;
    }
    return { channel, group, id: channel.id, me, manager, moderate, clean };
  }
  const itemOf = db.prepare('SELECT * FROM combo_items WHERE channel_id=? AND lookup=?');
  const pairOf = db.prepare('SELECT * FROM combos WHERE channel_id=? AND id=?');
  const sectionOf = db.prepare('SELECT * FROM combo_sections WHERE channel_id=? AND id=?');
  const lookup = (model, skin) => JSON.stringify([model, skin]).normalize('NFKC').toLowerCase();
  const drop = db.prepare('DELETE FROM pictures WHERE id=?');
  const claim = db.prepare(`UPDATE pictures SET attached=1 WHERE id=? AND user_id=? AND channel_id=? AND attached=0
    AND video=0 AND enc IS NULL AND kind IS NULL AND type IN ('image/png','image/jpeg','image/webp','image/gif')`);
  function picture(ctx, replacement, old) {
    if (replacement === undefined || replacement === old) return old ?? null;
    if (replacement !== null && (typeof replacement !== 'string' || !claim.run(replacement, ctx.me, ctx.id).changes)) {
      fail(400, 'Choose a new picture uploaded to this channel.');
    }
    if (old) drop.run(old);
    return replacement;
  }
  function item(ctx, model, skin, upload, oldId) {
    const key = lookup(model, skin);
    const row = itemOf.get(ctx.id, key);
    if (oldId && oldId !== row?.id) fail(400, 'Choose a new combo to change the items.');
    if (row && upload === undefined) return row.id;
    if (row?.picture && row.picture !== upload && !ctx.manager &&
        db.prepare('SELECT user_id FROM pictures WHERE id=?').get(row.picture)?.user_id !== ctx.me) {
      fail(403, 'Only the uploader or a channel manager can replace shared item art.');
    }
    const pic = picture(ctx, upload, row?.picture);
    if (row) {
      db.prepare('UPDATE combo_items SET picture=? WHERE id=?').run(pic, row.id);
      return row.id;
    }
    const id = randomUUID();
    db.prepare('INSERT INTO combo_items(id,channel_id,model,skin,lookup,picture) VALUES(?,?,?,?,?,?)')
      .run(id, ctx.id, model, skin, key, pic);
    return id;
  }
  const artwork = id => id ? pictureShape(id) : null;
  const filterColumns = { model: 'k.model', glove: 'g.skin', knife: 'k.skin', color: 'c.color' };
  const join = ' FROM combos c JOIN combo_items g ON g.id=c.glove_id JOIN combo_items k ON k.id=c.knife_id WHERE c.channel_id=?';
  const sections = db.prepare('SELECT id,name,color,field,value FROM combo_sections WHERE channel_id=? ORDER BY name');
  function list(req) {
    const ctx = scope(req);
    const { id, me, manager, moderate, channel, group } = ctx;
    const filters = sections.all(id);
    let from = join;
    const section = filters.find(s => s.id === req.query.section);
    const params = [id];
    if (req.query.section) {
      if (!section) fail(404, 'Section not found.');
      from += ' AND ' + filterColumns[section.field] + ' = ? COLLATE NOCASE';
      params.push(section.value);
    }
    if (req.query.color) { from += ' AND c.color=?'; params.push(tone(req.query.color)); }
    if (req.query.saved === '1') {
      from += ' AND EXISTS (SELECT 1 FROM combo_favorites f WHERE f.user_id=? AND f.combo_id=c.id)';
      params.push(me);
    }
    if (req.query.shots === '1') from += ' AND c.screenshot IS NOT NULL';
    const query = String(req.query.q ?? '').trim().slice(0, 100);
    if (query) {
      from += " AND (instr(lower(g.skin),lower(?))>0 OR instr(lower(k.model || ' ' || k.skin),lower(?))>0)";
      params.push(query, query);
    }
    let count = db.prepare('SELECT COUNT(*) AS n' + from).get(...params).n;
    const order = req.query.sort === 'low' ? 'c.price IS NULL, c.price ASC,' :
      req.query.sort === 'high' ? 'c.price IS NULL, c.price DESC,' : '';
    const rows = db.prepare(`SELECT c.id,c.price,c.color,c.screenshot,c.created_by,g.skin AS glove,k.model,k.skin AS knife,
      g.picture AS gloveArt,k.picture AS knifeArt,
      EXISTS(SELECT 1 FROM combo_favorites f WHERE f.user_id=? AND f.combo_id=c.id) AS saved` + from +
      ' ORDER BY ' + order + ' c.updated_at DESC,g.id,k.id LIMIT 24 OFFSET ?').all(me, ...params, page(req));
    // Posted combos always come first. Count the cross product in linear space and
    // skip whole gloves before the requested page. Never sort or store N x M rows.
    if (req.query.pairs === '1' && !req.query.color && section?.field !== 'color' &&
        req.query.saved !== '1' && req.query.shots !== '1') {
      const inventory = db.prepare(`SELECT id,model,skin,picture,
        instr(lower(trim(model || ' ' || skin)),lower(?))>0 AS matches
        FROM combo_items WHERE channel_id=? ORDER BY model,skin,id`).all(query, id);
      const gloves = inventory.filter(r => !r.model && (section?.field !== 'glove' ||
        r.skin.toLowerCase() === section.value.toLowerCase()));
      const knives = inventory.filter(r => r.model && (!['model','knife'].includes(section?.field) ||
        (section.field === 'model' ? r.model : r.skin).toLowerCase() === section.value.toLowerCase()));
      const matching = knives.filter(k => k.matches);
      const skipPosted = page(req) - count;
      count = gloves.reduce((n, g) => n + (g.matches ? knives : matching).length, 0);
      if (rows.length < 24 && count > page(req) + rows.length) {
        let skip = Math.max(0, skipPosted);
        const perGlove = new Map(db.prepare('SELECT g.id,COUNT(*) AS n' + from + ' GROUP BY g.id')
          .all(...params).map(r => [r.id, r.n]));
        const posted = db.prepare('SELECT knife_id FROM combos WHERE glove_id=?');
        for (const g of gloves) {
          const candidates = g.matches ? knives : matching;
          const missing = candidates.length - (perGlove.get(g.id) ?? 0);
          if (skip >= missing) { skip -= missing; continue; }
          const existing = new Set(posted.all(g.id).map(r => r.knife_id));
          for (const k of candidates) {
            if (existing.has(k.id)) continue;
            if (skip > 0) { skip--; continue; }
            rows.push({ id: null, price: null, color: null, glove: g.skin, model: k.model, knife: k.skin,
              gloveArt: g.picture, knifeArt: k.picture });
            if (rows.length === 24) break;
          }
          if (rows.length === 24) break;
        }
      }
    }
    return { count, sections: filters, manager, canPost: access(channel, group, me).send,
      entries: rows.map(({ created_by, gloveArt, knifeArt, screenshot, saved, ...r }) => ({
        ...r, saved: Boolean(saved), canEdit: !r.id || moderate || created_by === me,
        gloveArt: artwork(gloveArt), knifeArt: artwork(knifeArt), screenshot: artwork(screenshot),
      })) };
  }
  function save(req) {
    const ctx = scope(req, true);
    const b = req.body ?? {};
    const old = req.params.comboId ? pairOf.get(ctx.id, req.params.comboId) : null;
    if (req.params.comboId && !old) fail(404, 'Combo not found.');
    if (old && old.created_by !== ctx.me && !ctx.moderate) fail(403, 'You cannot edit this combo.');
    const price = b.price ?? null;
    if (price !== null && (!Number.isSafeInteger(price) || price < 0 || price > 999999999)) fail(400, 'Enter a whole price in credits.');
    const color = tone(b.color), glove = ctx.clean(b.glove, 'Gloves'), model = ctx.clean(b.model, 'Knife model'), knife = ctx.clean(b.knife, 'Knife skin');
    const id = old?.id ?? randomUUID();
    transaction(() => {
      const g = item(ctx, '', glove, b.gloveArt, old?.glove_id);
      const k = item(ctx, model, knife, b.knifeArt, old?.knife_id);
      const shot = picture(ctx, b.screenshot, old?.screenshot);
      if (old) {
        db.prepare('UPDATE combos SET price=?,color=?,screenshot=?,updated_at=? WHERE id=?').run(price, color, shot, now(), id);
      } else {
        if (db.prepare('SELECT 1 FROM combos WHERE glove_id=? AND knife_id=?').get(g, k)) fail(409, 'This combo already exists. Open it to see its details.');
        db.prepare('INSERT INTO combos(id,channel_id,glove_id,knife_id,created_by,updated_at,color,price,screenshot) VALUES(?,?,?,?,?,?,?,?,?)')
          .run(id, ctx.id, g, k, ctx.me, now(), color, price, shot);
      }
    });
    bump(ctx.id);
    return { id };
  }
  function routes(app, { auth, route, sendLimit }) {
    app.get('/api/admin/combos', auth, route(req => {
      ownerOnly(req);
      const q = String(req.query.q ?? '').trim().slice(0, 100);
      const rows = db.prepare(`SELECT g.id,g.name,u.username AS owner,a.granted_at AS grantedAt FROM groups g
        LEFT JOIN users u ON u.id=g.owner_id LEFT JOIN combo_grants a ON a.group_id=g.id
        WHERE g.kind='server' AND (instr(lower(g.name),lower(?)) OR instr(lower(u.username),lower(?)) OR g.id=?)
        ORDER BY a.group_id IS NULL,g.name COLLATE NOCASE,g.id LIMIT 51 OFFSET ?`).all(q, q, q, page(req));
      return { servers: rows.slice(0, 50), more: rows.length > 50 };
    }));
    app.put('/api/admin/combos/:groupId', auth, route(req => {
      ownerOnly(req);
      const id = req.params.groupId;
      if (!db.prepare("SELECT 1 FROM groups WHERE id=? AND kind='server'").get(id)) fail(404, 'Server not found.');
      if (typeof req.body?.enabled !== 'boolean') fail(400, 'Choose whether to allow combo channels.');
      if (req.body.enabled) db.prepare('INSERT OR IGNORE INTO combo_grants VALUES(?,?,?)').run(id, req.user.id, now());
      else db.prepare('DELETE FROM combo_grants WHERE group_id=?').run(id);
      for (const c of db.prepare("SELECT id FROM channels WHERE group_id=? AND kind='combos'").all(id)) bump(c.id);
      groupChanged(id);
      return { enabled: enabled(id) };
    }));
    const path = '/api/channels/:channelId/combos';
    app.get(path, auth, route(list));
    app.get(path + '/items', auth, route(req => {
      const ctx = scope(req);
      const q = String(req.query.q ?? '').trim().slice(0, 60);
      const kind = req.query.field === 'glove' ? "model=''" : "model<>''";
      const items = db.prepare(`SELECT model,skin,picture FROM combo_items WHERE channel_id=? AND ${kind}
        AND instr(lower(trim(model || ' ' || skin)),lower(?))>0 ORDER BY model,skin LIMIT 24`).all(ctx.id, q);
      return { items: items.map(r => ({ model: r.model, skin: r.skin, art: artwork(r.picture) })) };
    }));
    app.post(path, auth, sendLimit, route(save));
    app.put(path + '/:comboId', auth, sendLimit, route(save));
    app.delete(path + '/:comboId', auth, route(req => {
      const ctx = scope(req);
      const old = pairOf.get(ctx.id, req.params.comboId);
      if (!old) fail(404, 'Combo not found.');
      if (old.created_by !== ctx.me && !ctx.moderate) fail(403, 'You cannot delete this combo.');
      transaction(() => {
        db.prepare('DELETE FROM combos WHERE id=?').run(old.id);
        if (old.screenshot) drop.run(old.screenshot);
        for (const itemId of [old.glove_id, old.knife_id]) {
          const removed = db.prepare(`DELETE FROM combo_items WHERE id=? AND NOT EXISTS
            (SELECT 1 FROM combos WHERE glove_id=? OR knife_id=?) RETURNING picture`).get(itemId, itemId, itemId);
          if (removed?.picture) drop.run(removed.picture);
        }
      });
      bump(ctx.id);
    }));
    app.put(path + '/:comboId/favorite', auth, route(req => {
      const { id, me } = scope(req);
      if (!pairOf.get(id, req.params.comboId)) fail(404, 'Combo not found.');
      db.prepare(req.body?.saved === true ? 'INSERT OR IGNORE INTO combo_favorites VALUES(?,?)' :
        'DELETE FROM combo_favorites WHERE user_id=? AND combo_id=?').run(me, req.params.comboId);
    }));
    app.post(path + '/sections', auth, sendLimit, route(req => {
      const ctx = scope(req, true);
      if (!ctx.manager) fail(403, 'Only channel managers can create sections.');
      const { field, value, name, color } = req.body ?? {};
      if (typeof field !== 'string' || !Object.hasOwn(filterColumns, field)) fail(400, 'Choose a section filter.');
      const rule = field === 'color' ? tone(value) : ctx.clean(value, 'Filter');
      if (sections.all(ctx.id).length >= 500) fail(400, 'This channel has reached 500 sections.');
      const id = randomUUID();
      const made = db.prepare('INSERT OR IGNORE INTO combo_sections VALUES(?,?,?,?,?,?)')
        .run(id, ctx.id, ctx.clean(name, 'Section name', 36), tone(color), field, rule);
      if (!made.changes) fail(409, 'Choose a different section name.');
      bump(ctx.id);
      return { id };
    }));
    app.delete(path + '/sections/:sectionId', auth, route(req => {
      const ctx = scope(req);
      if (!ctx.manager) fail(403, 'Only channel managers can delete sections.');
      db.prepare('DELETE FROM combo_sections WHERE channel_id=? AND id=?').run(ctx.id, req.params.sectionId);
      bump(ctx.id);
    }));
    function thread(req, write = false) {
      const ctx = scope(req, write);
      const target = req.params.target;
      const pair = Boolean(pairOf.get(ctx.id, target));
      if (!pair && !sectionOf.get(ctx.id, target)) fail(404, 'Discussion not found.');
      return { ...ctx, target, column: pair ? 'combo_id' : 'section_id' };
    }
    const replies = path + '/threads/:target';
    app.get(replies, auth, route(req => {
      const ctx = thread(req);
      const rows = db.prepare(`SELECT r.id,r.body,r.user_id,u.username FROM combo_replies r JOIN users u ON u.id=r.user_id
        WHERE r.${ctx.column}=? ORDER BY r.created_at DESC,r.rowid DESC LIMIT 51 OFFSET ?`).all(ctx.target, page(req));
      return { more: rows.length > 50, replies: rows.slice(0, 50).map(({ user_id, ...row }) =>
        ({ ...row, canDelete: ctx.moderate || user_id === ctx.me })) };
    }));
    app.post(replies, auth, sendLimit, route(req => {
      const ctx = thread(req, true);
      db.prepare(`INSERT INTO combo_replies(id,${ctx.column},user_id,body,created_at) VALUES(?,?,?,?,?)`)
        .run(randomUUID(), ctx.target, ctx.me, ctx.clean(req.body?.body, 'Reply', 1200), now());
      bump(ctx.id);
    }));
    app.delete(replies + '/:replyId', auth, route(req => {
      const ctx = thread(req);
      db.prepare(`DELETE FROM combo_replies WHERE ${ctx.column}=? AND id=? AND (user_id=? OR ?)`)
        .run(ctx.target, req.params.replyId, ctx.me, Number(ctx.moderate));
      bump(ctx.id);
    }));
  }
  return { enabled, routes };
}
