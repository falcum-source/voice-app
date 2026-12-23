// Importing a Discord server from one of its server template links (discord.new/CODE). Discord gives a template's
// layout to anyone with the link, without signing in: the server's name, its roles (names, colours, permissions) and
// its channels (text, voice, categories) with who can see and write in them. Messages and members aren't in a
// template, so they can't come along.

// Discord's permission bits that mean something here.
const BIT = {
  kick: 1n << 1n, ban: 1n << 2n, admin: 1n << 3n, manageChannels: 1n << 4n, manageServer: 1n << 5n,
  view: 1n << 10n, send: 1n << 11n, manageMessages: 1n << 13n, mentionEveryone: 1n << 17n, connect: 1n << 20n,
  mute: 1n << 22n, move: 1n << 24n, manageRoles: 1n << 28n, timeout: 1n << 40n, bypassSlowMode: 1n << 52n,
};
const has = (bits, bit) => (bits & bit) === bit;
const bigint = value => { try { return BigInt(value ?? 0); } catch { return 0n; } };

/// The template code in a link someone pasted: discord.new/CODE, discord.com/template/CODE, or the code alone.
export function templateCode(link) {
  const text = String(link ?? '').trim();
  const found = text.match(/(?:discord\.new\/|discord(?:app)?\.com\/template\/|^)([A-Za-z0-9-]{2,64})\/?(?:[?#].*)?$/);
  return found ? found[1] : null;
}

/// Asks Discord for a template. Gives its JSON, or throws an Error whose message can be shown.
export async function fetchTemplate(code) {
  let response;
  try {
    response = await fetch(`https://discord.com/api/v10/guilds/templates/${encodeURIComponent(code)}`, {
      headers: { 'user-agent': 'DestinovaServerImport (https://destinovacall.com, 1.0)' }, signal: AbortSignal.timeout(10e3),
    });
  } catch {
    throw new Error('Discord couldn’t be reached. Try again in a moment.');
  }
  if (response.status === 404) throw new Error('Discord doesn’t know that template link. Check it, or make a new one.');
  if (!response.ok) throw new Error(`Discord answered ${response.status}. Try again in a moment.`);
  return response.json();
}

/// A role's picture icon from Discord's CDN (a still PNG, 64 pixels): its bytes, or null if Discord doesn't give it.
/// Templates number their roles 0, 1, 2…, not with the server's real role ids, so this tries the id the template has.
export async function fetchRoleIcon(roleId, hash) {
  try {
    const response = await fetch(`https://cdn.discordapp.com/role-icons/${encodeURIComponent(roleId)}/${encodeURIComponent(hash)}.png?size=64`,
      { signal: AbortSignal.timeout(5e3) });
    if (!response.ok) return null;
    const bytes = Buffer.from(await response.arrayBuffer());
    return bytes.length && bytes.length <= 1024 * 1024 ? bytes : null;
  } catch {
    return null;
  }
}

/// Destinova's permissions for a Discord role's.
export function permissionsOf(bits) {
  const b = bigint(bits);
  if (has(b, BIT.admin)) return ['admin'];
  return [
    has(b, BIT.manageServer) && 'manage_server',
    has(b, BIT.manageRoles) && 'manage_roles',
    has(b, BIT.manageChannels) && 'manage_channels',
    has(b, BIT.manageMessages) && 'manage_messages',
    has(b, BIT.kick) && 'kick',
    has(b, BIT.ban) && 'ban',
    has(b, BIT.move) && 'disconnect',
    has(b, BIT.move) && 'move',
    (has(b, BIT.mute) || has(b, BIT.timeout)) && 'mute',
    has(b, BIT.mentionEveryone) && 'mention_everyone',
    has(b, BIT.bypassSlowMode) && 'bypass_slow_mode',
  ].filter(Boolean);
}

/// What to make from a template: { name, roles, categories, channels, rooms, items, skipped }. Roles are highest first;
/// categories (their names) in Discord's order; items are the channels and rooms together in Discord's order (those
/// without a category first, then each category's), each with `category` (an index into categories, or null) and
/// `room: true` for a voice room. channels and rooms are the same, apart. A channel's viewRoles / sendRoles and a
/// room's viewRoles / joinRoles are indexes into roles, or null for everyone. [limits]: { channels, rooms, roles,
/// categories }, the most a server can have.
export function planImport(template, limits) {
  const source = template?.serialized_source_guild ?? {};
  const allRoles = Array.isArray(source.roles) ? source.roles : [];
  const everyoneRole = allRoles.find(r => String(r.id) === '0');
  const roles = allRoles.filter(r => String(r.id) !== '0' && r.name !== '@everyone');
  // Discord lists them lowest first; here the first is the highest.
  const ordered = roles.slice().reverse().slice(0, limits.roles).map(r => ({
    id: String(r.id), name: String(r.name ?? 'role').trim().slice(0, 32) || 'role', color: Number(r.color) || null,
    permissions: permissionsOf(r.permissions),
    // Whether anyone can @mention it (Discord's mentionable; left out: no).
    mentionable: r.mentionable === true,
    // Its icon: an emoji (Discord's unicode_emoji) or a picture on Discord's CDN (icon: its hash), or neither.
    emoji: typeof r.unicode_emoji === 'string' && r.unicode_emoji ? r.unicode_emoji : null,
    iconHash: typeof r.icon === 'string' && /^(a_)?[0-9a-f]{32}$/.test(r.icon) ? r.icon : null,
  }));
  const roleBits = ordered.map(r => bigint(roles.find(role => String(role.id) === r.id).permissions));

  const all = Array.isArray(source.channels) ? source.channels : [];
  const byId = new Map(all.map(c => [String(c.id), c]));
  const position = c => Number(c.position) || 0;
  const categories = all.filter(c => c.type === 4).sort((a, b) => position(a) - position(b));
  const inCategory = id => all.filter(c => c.type !== 4 && String(c.parent_id ?? '') === id);
  // Discord shows channels without a category first, then each category's.
  // Discord lists a category's text channels before its voice channels.
  const voice = c => c.type === 2 || c.type === 13;
  const sorted = [];
  const kept = categories.slice(0, limits.categories ?? 50);
  for (const [index, group] of [inCategory(''), ...kept.map(cat => inCategory(String(cat.id)))].entries()) {
    const category = index === 0 ? null : index - 1;
    sorted.push(...group.sort((a, b) => Number(voice(a)) - Number(voice(b)) || position(a) - position(b))
      .map(channel => ({ channel, category })));
  }
  // Channels in categories past the limit go without one.
  for (const cat of categories.slice(kept.length)) {
    sorted.push(...inCategory(String(cat.id)).sort((a, b) => position(a) - position(b)).map(channel => ({ channel, category: null })));
  }

  // Who can see / write in / join a channel (null: everyone), as Discord works it out: what @everyone and each role
  // can do in the whole server, changed by the channel's own permission overwrites (or its category's when it has none).
  function limitedTo(channel, bit) {
    let overwrites = channel.permission_overwrites;
    if (!overwrites?.length && channel.parent_id != null) overwrites = byId.get(String(channel.parent_id))?.permission_overwrites;
    if (!Array.isArray(overwrites)) overwrites = [];
    const forRole = id => overwrites.find(o => String(o.id) === id && (id === '0' || o.type === 0 || o.type === '0' || o.type === 'role'));
    const everyone = forRole('0');
    const denied = has(bigint(everyone?.deny), bit);
    if (has(bigint(everyone?.allow), bit) || (!denied && (everyoneRole?.permissions == null || has(bigint(everyoneRole.permissions), bit)))) return null;
    return ordered.map((_, i) => i).filter(i => {
      const own = forRole(ordered[i].id);
      return has(bigint(own?.allow), bit) || (!denied && !has(bigint(own?.deny), bit) && has(roleBits[i], bit));
    });
  }
  const kindOf = channel => {
    const name = String(channel.name ?? '').toLowerCase();
    if (/audit|mod-?log/.test(name)) return 'audit';
    if (/rule/.test(name)) return 'rules';
    if (channel.type === 5 || /announce|news/.test(name)) return 'announcement';
    return 'text';
  };

  const channels = [], rooms = [], items = [];
  const skipped = { channels: 0, rooms: 0, roles: Math.max(0, roles.length - ordered.length), categories: categories.length - kept.length };
  for (const { channel: c, category } of sorted) {
    const name = String(c.name ?? '').trim();
    if (!name) continue;
    if (voice(c)) {
      if (rooms.length >= limits.rooms) { skipped.rooms++; continue; }
      rooms.push(name.slice(0, 32));
      items.push({ room: true, name: name.slice(0, 32), category, viewRoles: limitedTo(c, BIT.view), joinRoles: limitedTo(c, BIT.connect) });
    } else if (c.type === 0 || c.type === 5 || c.type === 15 || c.type === 16) {
      if (channels.length >= limits.channels) { skipped.channels++; continue; }
      const channel = { name, kind: kindOf(c), viewRoles: limitedTo(c, BIT.view), sendRoles: limitedTo(c, BIT.send) };
      channels.push(channel);
      items.push({ ...channel, category });
    }
  }
  return {
    name: String(source.name ?? template?.name ?? 'Imported server').trim().slice(0, 40) || 'Imported server',
    // Whether everyone can use @everyone, @here and mention every role (Discord's @everyone role has the permission).
    everyoneMentions: has(bigint(everyoneRole?.permissions), BIT.mentionEveryone),
    roles: ordered, categories: kept.map(c => String(c.name ?? '').trim().slice(0, 40) || 'Category'), channels, rooms, items, skipped,
  };
}
