import fs from 'fs';
const base = 'http://127.0.0.1:8090';
const { u, group } = JSON.parse(fs.readFileSync('seed-out.json'));
const call = async (tok, method, path, body) => {
  const r = await fetch(base + path, { method, headers: { authorization: 'Bearer ' + tok, 'content-type': 'application/json' }, body: body && JSON.stringify(body) });
  const t = await r.text(); if (!r.ok) throw new Error(method + ' ' + path + ' ' + r.status + ' ' + t); return t ? JSON.parse(t) : null;
};
const A = u.Alex.tok, G = group.id;
const g = await call(A, 'GET', '/api/groups');
console.log(JSON.stringify(g).slice(0, 300));
const d = await call(A, 'GET', `/api/groups/${G}`); const me = d.group ?? d; console.log(Object.keys(me));
const general = (me.channels ?? []).find(c => c.name === 'general');
if (0) for (const name of ['clips', 'ranked-lfg']) await call(A, 'POST', `/api/groups/${G}/channels`, { name });
for (const name of ['Ranked', 'Chill']) await call(A, 'POST', `/api/groups/${G}/rooms`, { name });
const say = [
  ['Sam', 'anyone on tonight? 🎮'], ['Jade', 'after 8, need to eat first'], ['Max', 'ranked or casual?'],
  ['Nova', 'ranked. I need 2 more wins for diamond'], ['Kai', 'I’m in, hopping in Lobby in 5'],
  ['Sam', 'that clutch yesterday was insane btw'], ['Jade', 'posted it in #clips 👀'],
  ['Max', 'gg wp everyone'], ['Alex', 'queueing now, join Lobby when you’re ready'],
];
for (const [n, text] of say) { await call(u[n].tok, 'POST', `/api/channels/${general.id}/messages`, { text }); await new Promise(r => setTimeout(r, 300)); }
console.log('ok', general.id);
