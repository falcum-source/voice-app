// Fills a local server with a demo squad for screenshots. node seed.mjs <base> <picdir>
import { execSync } from 'child_process';
import fs from 'fs';
const [base, pics] = process.argv.slice(2);
const call = async (tok, method, path, body, raw) => {
  for (;;) { try { return await call1(tok, method, path, body, raw); } catch (e) { if (!/ 429 /.test(e.message)) throw e; execSync('bash restart.sh'); } }
};
const call1 = async (tok, method, path, body, raw) => {
  const r = await fetch(base + path, { method, headers: { ...(tok && { authorization: 'Bearer ' + tok }), 'content-type': raw ? 'image/png' : 'application/json' }, body: raw ?? (body && JSON.stringify(body)) });
  const t = await r.text(); if (!r.ok) throw new Error(method + ' ' + path + ' ' + r.status + ' ' + t); return t ? JSON.parse(t) : null;
};
const names = ['Alex', 'Sam', 'Jade', 'Max', 'Nova', 'Kai'];
const u = {};
for (const n of names) {
  let r; try { r = await call(null, 'POST', '/api/login', { login: n.toLowerCase() + '@example.com', password: 'password123' }); }
  catch { r = await call(null, 'POST', '/api/signup', { email: n.toLowerCase() + '@example.com', username: n, password: 'password123', acceptedTerms: true }); }
  u[n] = { tok: r.token, ...r.user };
  await call(r.token, 'PUT', '/api/me/avatar', null, fs.readFileSync(`${pics}/${n.toLowerCase()}.png`));
}
const A = u.Alex.tok;
const g = await call(A, 'POST', '/api/groups', { name: 'Squad' });
const group = g.group ?? g;
for (const n of names.slice(1)) await call(u[n].tok, 'POST', '/api/groups/join', { code: group.inviteCode ?? group.invite_code ?? group.code });
for (const n of names.slice(1, 5)) { await call(A, 'POST', '/api/friends', { username: u[n].username }); await call(u[n].tok, 'POST', `/api/friends/${u.Alex.id}/accept`); }
fs.writeFileSync('seed-out.json', JSON.stringify({ u, group }, null, 1));
console.log(JSON.stringify(group).slice(0, 600));
