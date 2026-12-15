// Destinova single-VPS API rollout. Run as root under systemd, not inside the
// server. A temporary second copy accepts ONLY new Caddy loopback connections.
// The original port is changed only after earlier requests have drained.
import { execFileSync } from 'node:child_process';
import { existsSync, lstatSync, readFileSync, writeFileSync, mkdirSync, renameSync, symlinkSync, rmSync, statfsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { createHash } from 'node:crypto';

const root = '/srv/destinova/live';
const dir = '/srv/destinova/rolling-bridge';
const installed = '/usr/local/lib/destinova/rolling-live.mjs';
const service = 'destinova@live.service';
const bridge = 'destinova-roll-bridge.service';
const drop = '/etc/systemd/system/destinova-update.service.d/80-live-rollout.conf';
const journal = '/var/lib/destinova-rollout';
const rule = ['-p', 'tcp', '-d', '127.0.0.1/32', '--dport', '8080', '-m', 'owner', '--uid-owner', 'caddy',
  '-m', 'comment', '--comment', 'destinova-live-handoff', '-j', 'REDIRECT', '--to-ports', '18080'];
const check = (v, why) => { if (!v) throw Error(why); };
const log = msg => console.log('Destinova:', msg);
const read = p => readFileSync(p, 'utf8');
const atomic = (path, data) => {
  const tmp = path + '.new-' + process.pid;
  writeFileSync(tmp, data, { mode: 0o644, flag: 'wx' });
  renameSync(tmp, path);
};
function run(bin, ...args) {
  return execFileSync(bin, args, { cwd: root, encoding: 'utf8', timeout: 120000, maxBuffer: 8 << 20,
    stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, GIT_TERMINAL_PROMPT: '0', LC_ALL: 'C' } }).trimEnd();
}
const git = (...args) => run('/usr/bin/git', ...args);
const ctl = (...args) => run('/usr/bin/systemctl', ...args);
const state = unit => ctl('show', '-p', 'ActiveState', '--value', unit);
const pid = unit => ctl('show', '-p', 'MainPID', '--value', unit);
const ipt = op => run('/usr/sbin/iptables', '-w', '5', '-t', 'nat', op, 'OUTPUT', ...rule);
function diverted() {
  try { ipt('-C'); return true; } catch (e) { if (e.status === 1) return false; throw e; }
}
function restoreRoute() {
  if (diverted()) ipt('-D');
  check(!diverted(), 'could not restore direct routing');
}
function probe(port, asCaddy = false) {
  const args = ['/usr/bin/curl', '-q', '--noproxy', '*', '-fsSi', '--max-time', '4',
    'http://127.0.0.1:' + port + '/api/health'];
  const result = run(...(asCaddy ? ['/usr/sbin/runuser', '-u', 'caddy', '--', ...args] : args));
  const [headers, body] = result.split(/\r?\n\r?\n/);
  const h = JSON.parse(body);
  check(h.ok === true && h.voice === 'ok' && h.pictureCheck === true && h.email === true && !h.guests,
    'live API, email, voice or picture check not ready');
  return /^x-destinova-bridge: ([0-9a-f]{12})\r?$/im.exec(headers)?.[1] ?? '';
}
async function healthy(port, expected = '', asCaddy = false, tries = 30) {
  let good = 0;
  for (let i = 0; i < tries; i++) {
    try {
      if (probe(port, asCaddy) === expected) {
        if (++good === 2) return;
      } else good = 0;
    } catch { good = 0; }
    await sleep(600);
  }
  throw Error('health gate failed on ' + port);
}
function connections(port) {
  return run('/usr/bin/ss', '-Htn', 'state', 'established', 'sport = :' + port).split('\n').filter(Boolean).length;
}
// One manual rollout for this security change. Query LiveKit directly and
// accept at most the approved call. Never log room names, identities or keys.
export function withinLimit(counts) {
  return Array.isArray(counts) && counts.every(n => Number.isInteger(n) && n >= 0)
    && counts.filter(n => n > 0).length <= 1 && counts.every(n => n <= 2);
}
function approvedCall() {
  try {
    const result = run('/usr/sbin/runuser','-u','destinova','--','/usr/bin/node',
      '--env-file=/etc/destinova/live.env','--input-type=module','-e',`
        import { signToken } from './livekit.mjs';
        const keys = {apiKey: process.env.LIVEKIT_API_KEY.trim(),apiSecret: process.env.LIVEKIT_API_SECRET.trim()};
        async function query(method, body, grants) {
          const token = signToken(keys,{grants,ttlSeconds:30});
          const r = await fetch('http://127.0.0.1:7880/twirp/livekit.RoomService/'+method,
            {method:'POST',redirect:'error',headers:{authorization:'Bearer '+token,'content-type':'application/json'},
             signal:AbortSignal.timeout(4000),body:JSON.stringify(body)});
          if (!r.ok) throw Error('voice status unavailable');
          return await r.json();
        }
        const listing = await query('ListRooms', {}, {roomList:true});
        const counts = [];
        for (const {name:room} of listing.rooms ?? []) {
          const result = await query('ListParticipants',{room},{room,roomAdmin:true});
          const members = result.participants ?? [];
          if (!Array.isArray(members)) throw Error('invalid participants');
          counts.push(members.length);
        }
        console.log(JSON.stringify(counts));
      `);
    return withinLimit(JSON.parse(result));
  } catch { return false; }
}
export async function refreshPool(idle, verify, request = fetch) {
  const origin = 'http://127.0.0.1:2019';
  const endpoint = origin + '/config/apps/http';
  const readConfig = async () => {
    const r = await request(endpoint,{headers:{Origin:origin},redirect:'error',signal:AbortSignal.timeout(4000)});
    check(r.ok && r.headers.get('etag'), 'Caddy HTTP config unavailable');
    const body = await r.text();
    check(JSON.parse(body)?.servers && body.includes('"127.0.0.1:8080"'), 'unexpected proxy configuration');
    return {body, tag:r.headers.get('etag')};
  };
  const {body,tag} = await readConfig();
  verify();
  check(idle(), 'more than one call, over two participants, or voice status unknown, leaving proxy alone');
  const response = await request(endpoint, {method:'PATCH', redirect:'error', body,
    headers:{Origin:origin,'Content-Type':'application/json','If-Match':tag,'Cache-Control':'must-revalidate'},
    signal:AbortSignal.timeout(90000)});
  check(response.ok, 'proxy refresh refused, HTTP ' + response.status);
  check((await readConfig()).tag === tag, 'proxy configuration changed during handoff');
  verify();
}
async function drain(port, verify, seconds = 90, refresh) {
  const end = Date.now() + seconds * 1000;
  let empty = 0;
  const refreshAt = Date.now() + 12000;
  while (Date.now() < end) {
    verify();
    empty = connections(port) ? 0 : empty + 1;
    if (empty === 3) return;
    if (refresh && !empty && Date.now() >= refreshAt) {
      await refresh();
      return drain(port, verify, seconds);
    }
    await sleep(1000);
  }
  throw Error('port ' + port + ' still busy, refusing to stop its service');
}

// Keep the bridge short-lived. It must not schedule a second SQLite backup or
// use an externally reachable address. A changed startup contract needs review.
export function bridgeSource(source, sha) {
  check(/^[0-9a-f]{40}$/.test(sha), 'bad revision');
  function replace(from, to) {
    check(source.split(from).length === 2, 'server startup contract changed');
    source = source.replace(from, () => to);
  }
  replace('startBackups(db, dataDir);', "db.exec('PRAGMA busy_timeout=3000');");
  replace('app.listen(port, () => {', "const standby = app.listen(port, '127.0.0.1', () => {");
  return source + "\nstandby.maxRequestsPerSocket = 1;\nstandby.prependListener('request', (req, res) => {\n" +
    "  if (req.url === '/api/health') res.setHeader('X-Destinova-Bridge', '" + sha.slice(0,12) + "');\n});\n";
}

export function classify(names) {
  if (names.some(p => /^(?:db\.mjs|package(?:-lock)?\.json|picture-check\/|node_modules\/)/.test(p))) return 'review';
  return names.some(p => !p.startsWith('web/') && !['README.md', 'version.json', 'update-builds.json'].includes(p))
    ? 'backend' : 'static';
}
function prepare(sha) {
  check(state(bridge) === 'inactive' && !diverted(), 'another rollout is active');
  check(!run('/usr/bin/ss', '-Hlnt', 'sport = :18080'), 'standby port already taken');
  if (existsSync(dir)) {
    check(lstatSync(dir).isDirectory() && read(join(dir, '.destinova-bridge')) === 'owned\n', 'unexpected bridge directory');
    rmSync(dir, { recursive: true });
  }
  mkdirSync(dir, { mode: 0o755 });
  writeFileSync(join(dir, '.destinova-bridge'), 'owned\n');
  for (const entry of git('ls-tree', '-z', sha).split('\0').filter(Boolean)) {
    const [meta, name] = entry.split('\t');
    if (['web','picture-check','fonts','update-notes','.gitignore','.env.example','README.md'].includes(name)) continue;
    check(/^100(644|755) blob /.test(meta) && /^[a-zA-Z0-9._-]+$/.test(name), 'unknown backend resource layout');
    const data = execFileSync('/usr/bin/git', ['show', sha + ':' + name], { cwd: root, maxBuffer: 16 << 20 });
    writeFileSync(join(dir, name), name === 'server.mjs' ? bridgeSource(data.toString('utf8'), sha) : data);
  }
  for (const name of ['node_modules','web','picture-check','fonts','update-notes']) symlinkSync(join(root, name), join(dir, name));
  ctl('start', bridge);
}
function validateHost() {
  check(process.getuid() === 0 && process.platform === 'linux', 'use the VPS root terminal');
  check(ctl('show', '-p', 'User', '--value', 'caddy') === 'caddy', 'unexpected proxy account');
  check(ctl('show', '-p', 'WorkingDirectory', '--value', service) === root, 'unexpected live directory');
  check(ctl('show', '-p', 'User', '--value', service) === 'destinova', 'unexpected app account');
  check(/^PORT=8080$/m.test(read('/etc/destinova/live.env')), 'unexpected live port');
  check(!git('status', '--porcelain', '--untracked-files=no'), 'tracked live files modified');
  const disk = statfsSync(root);
  check(disk.bsize * disk.bavail > 2 ** 30, 'insufficient free disk space');
  check(Number(/MemAvailable:\s+(\d+)/.exec(read('/proc/meminfo'))?.[1]) > 1048576, 'insufficient available memory');
}
async function finishBridge() {
  if (state(bridge) === 'inactive') return;
  check(!diverted(), 'standby still receiving traffic');
  await drain(18080, () => check(probe(8080) === '', 'primary unavailable'));
  ctl('stop', bridge);
}

// Isolate the cutover state machine so all failure paths can run without root.
export async function switchBackend(ops) {
  let changed = false;
  try {
    await ops.start();
    await ops.redirect();
    await ops.drain();
    changed = true;
    await ops.activate();
    await ops.verify();
  } catch (failure) {
    if (changed) {
      await ops.rollback();
      await ops.verify();
    }
    await ops.restore();
    await ops.finish();
    throw failure;
  }
  await ops.restore();
  await ops.finish();
}

async function rollout(from, to) {
  const id = to.slice(0,12);
  const before = pid(service);
  const checkBridge = () => check(probe(8080, true) === id && probe(18080) === id, 'standby routing or readiness lost');
  const activate = sha => {
    git('checkout','-q','--detach',sha);
    ctl('restart',service);
  };
  await switchBackend({
    start: async () => {
      git('update-ref','refs/destinova/previous',from);
      atomic(journal + '/transition', from + ' ' + to + '\n');
      prepare(to);
      await healthy(18080,id);
      log('standby healthy at ' + id);
    },
    redirect: async () => {
      ipt('-I');
      await healthy(8080,id,true,5);
      log('new proxy connections are reaching the standby');
    },
    drain: async () => {
      await drain(8080, checkBridge, 90, async () => {
        log('checking voice before refreshing persistent proxy connections');
        await refreshPool(approvedCall, checkBridge);
        log('proxy refreshed with unchanged settings');
      });
      check(pid(service) === before && !connections(8080), 'old API changed or acquired a connection');
    },
    activate: () => { checkBridge(); activate(to); },
    verify: async () => {
      await healthy(8080);
      check(pid(service) !== before, 'primary PID did not change');
    },
    rollback: () => { log('reverting to previous version behind the bridge'); activate(from); },
    restore: async () => {
      await healthy(8080);
      restoreRoute();
      await healthy(8080,'',true);
    },
    finish: async () => {
      await finishBridge();
      rmSync(journal + '/transition', { force:true });
    },
  });
  check(git('rev-parse','HEAD') === to && state(service) === 'active' && state(bridge) === 'inactive'
    && !diverted() && probe(8080,true) === '', 'check primary after handoff');
  log('active ' + id + ', bridge drained, PID ' + pid(service));
}


export function allowedRelease(from,to) {
  return from === '6a49710cf2b49f54d5e9a47b72eb8a2cbd7ea61f' &&
    to === '202be439f88ac78a0cea1578cb64e98c70a616f6';
}
async function once() {
  check(process.argv[2] === 'allow-one-call', 'manual action required');
  validateHost();
  check(createHash('sha256').update(read(installed)).digest('hex') === '30e6f831d90520d7d571d2f8af5277c10f6ae61e93dde928de4b47dc2eaacaaf', 'installed updater changed');
  check(!existsSync(journal+'/transition') && !diverted() && state(bridge) === 'inactive','rollout already in progress');
  git('fetch','-q','--depth','1','origin','deploy');
  const from=git('rev-parse','HEAD'), to=git('rev-parse','FETCH_HEAD');
  if(from === to) {log('already on '+to.slice(0,12));return}
  check(allowedRelease(from,to) && !existsSync(journal+'/failed-'+to),'release changed or held');
  check(state(service) === 'active' && state('livekit') === 'active', 'service not ready');
  await healthy(8080,'',true);
  check(approvedCall(),'more than one call, over two participants, or voice status unknown');
  await rollout(from,to);
}
if (fileURLToPath(import.meta.url) === process.argv[1]) {
  try { await once(); } catch (e) {
    console.error('Destinova rollout stopped:', String(e.message).split('\n')[0]); process.exitCode = 1;
  }
}
