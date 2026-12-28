// Destinova single-VPS API rollout. Run as root under systemd, not inside the
// server. A temporary second copy accepts ONLY new Caddy loopback connections.
// The original port is changed only after earlier requests have drained.
import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, lstatSync, readFileSync, writeFileSync, mkdirSync, renameSync, symlinkSync, rmSync, statfsSync } from 'node:fs';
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
// A busy upstream pool can reuse old sockets indefinitely, even after new connections have switched ports. Reload
// only an unchanged HTTP config. LiveKit isn't part of it, so calls carry on; apps reconnect to the API at once.
export async function refreshPool(verify, request = fetch) {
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
  return names.some(p => !p.startsWith('web/') && !['README.md', 'version.json', 'update-builds.json', 'held-apps.json'].includes(p))
    ? 'backend' : 'static';
}
// Whether two versions of package.json ask for the same packages and Node: only its commands (scripts) differ, which the
// live server never runs.
export function samePackages(before, after) {
  const rest = text => { const { scripts, ...kept } = JSON.parse(text); return JSON.stringify(kept); };
  return rest(before) === rest(after);
}
// What changed between two revisions, and what of it needs a review first.
function changes(from, to) {
  const names = git('diff','--name-only','-z',from,to).split('\0').filter(Boolean);
  const flagged = names.filter(p => classify([p]) === 'review'
    && !(p === 'package.json' && samePackages(git('show',from+':'+p), git('show',to+':'+p))));
  return { names, flagged };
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

// Tells the apps on [unit] (listening on [port]) that a server update is starting, just before its connections are
// moved or it's stopped: the server answers every waiting request at once (the apps show "Updating Destinova…" until
// they reach the server again) and closes its connections for a minute. Only a server that says on /api/health that
// it handles SIGUSR2 gets it (to an older one it would be fatal). Never stops an update.
function announceUpdate(unit, port) {
  try {
    const headers = run('/usr/bin/curl', '-q', '--noproxy', '*', '-fsSI', '--max-time', '4',
      'http://127.0.0.1:' + port + '/api/health');
    if (!/^x-destinova-update-notice: 1\r?$/im.test(headers)) return false;
    ctl('kill', '--kill-whom=main', '-s', 'SIGUSR2', unit);
    log('told the apps a server update is starting');
    return true;
  } catch { return false; }
}

// After a backend release goes live it's watched for WATCH_MS. If /api/health fails HEALTH_FAILS checks in a row
// (one a minute), or systemd restarts the API CRASH_RESTARTS times within CRASH_WINDOW_MS (a crash loop), the
// previous good revision goes back live and the bad one is held (failed-<sha>) until a newer one arrives.
export const WATCH_MS = 6 * 3600e3;
export const HEALTH_FAILS = 5;
export const CRASH_RESTARTS = 3;
export const CRASH_WINDOW_MS = 15 * 60e3;
const watchFile = journal + '/watch.json';
export const startWatch = (good, release, now) => ({ good, release, since: now, fails: 0, restarts: [] });
// One check of a watched release. [healthy]: /api/health answered ok (null: unknown, e.g. LiveKit itself is down, so
// a failing answer says nothing about the release). [restarts]: systemd's NRestarts for the API (null: unknown).
// Gives the watch to keep, and what to do: 'watch', 'done' (watched long enough) or 'rollback' (with why).
export function watchStep(watch, { now, healthy, restarts }) {
  if (!watch || !Number.isFinite(watch.since)) return { action: 'done', why: 'nothing watched' };
  if (now - watch.since >= WATCH_MS) return { action: 'done', why: 'healthy for ' + WATCH_MS / 3600e3 + ' h' };
  const fails = healthy === false ? (watch.fails ?? 0) + 1 : healthy === true ? 0 : (watch.fails ?? 0);
  let samples = (Array.isArray(watch.restarts) ? watch.restarts : [])
    .filter(v => Array.isArray(v) && Number.isFinite(v[0]) && Number.isFinite(v[1]) && now - v[0] <= CRASH_WINDOW_MS);
  if (Number.isFinite(restarts)) {
    // The counter starts again from 0 when the service is started by hand.
    if (samples.length && samples.at(-1)[1] > restarts) samples = [];
    samples.push([now, restarts]);
  }
  const next = { ...watch, fails, restarts: samples };
  const crashes = samples.length ? samples.at(-1)[1] - Math.min(...samples.map(v => v[1])) : 0;
  if (crashes >= CRASH_RESTARTS)
    return { watch: next, action: 'rollback', why: 'API restarted ' + crashes + ' times in '
      + CRASH_WINDOW_MS / 60e3 + ' min (crash loop)' };
  if (fails >= HEALTH_FAILS) return { watch: next, action: 'rollback', why: 'health check failed ' + fails + ' times in a row' };
  return { watch: next, action: 'watch', why: fails ? 'health check failed ' + fails + '/' + HEALTH_FAILS : 'ok' };
}
function readWatch() {
  try { return JSON.parse(read(watchFile)); } catch { return null; }
}
function note(line) {
  mkdirSync(journal, { recursive:true, mode:0o755 });
  writeFileSync(journal + '/releases.log', new Date().toISOString() + ' ' + line + '\n', { flag:'a', mode:0o644 });
}
// Whether the live API answers /api/health with ok. Only the API itself: email, voice and the picture check are
// left out, and while LiveKit isn't running the answer counts as unknown.
function apiHealthy() {
  if (state('livekit') !== 'active') return null;
  try {
    const body = run('/usr/bin/curl', '-q', '--noproxy', '*', '-fsS', '--max-time', '10',
      'http://127.0.0.1:8080/api/health');
    return JSON.parse(body).ok === true;
  } catch { return false; }
}
function restartCount() {
  try {
    const n = Number(ctl('show', '-p', 'NRestarts', '--value', service));
    return Number.isFinite(n) ? n : null;
  } catch { return null; }
}
// Checks a release that went live in the last WATCH_MS; rolls it back when it's broken. True when it rolled back.
async function checkWatch() {
  const watch = readWatch();
  if (!watch) return false;
  const head = git('rev-parse', 'HEAD');
  if (watch.release !== head) {
    rmSync(watchFile, { force:true });
    return false;
  }
  const step = watchStep(watch, { now: Date.now(), healthy: apiHealthy(), restarts: restartCount() });
  if (step.action === 'done') {
    rmSync(watchFile, { force:true });
    log('release ' + head.slice(0,12) + ' ' + step.why + ', no longer watched');
    return false;
  }
  atomic(watchFile, JSON.stringify(step.watch) + '\n');
  if (step.action === 'watch') {
    if (step.watch.fails) log('watching ' + head.slice(0,12) + ': ' + step.why);
    return false;
  }
  await rollBack(head, watch.good, step.why);
  return true;
}
// Puts [good] back live in place of [bad] the way a failed handoff does (check out, restart the API, health gate),
// without the standby: the API is already failing. [bad] is held until a newer release arrives.
async function rollBack(bad, good, why) {
  check(/^[0-9a-f]{40}$/.test(good ?? ''), 'no previous revision to roll back to');
  check(state(bridge) === 'inactive' && !diverted(), 'a handoff is active, not rolling back');
  git('cat-file', '-e', good + '^{commit}');
  log('release ' + bad.slice(0,12) + ' is failing (' + why + '), rolling back to ' + good.slice(0,12));
  atomic(journal + '/failed-' + bad, 'Rolled back ' + new Date().toISOString() + ': ' + why
    + '. Held until a newer release; to try it again: rm ' + journal + '/failed-' + bad + '\n');
  rmSync(watchFile, { force:true });
  note('rolled back ' + bad + ' to ' + good + ': ' + why);
  // A moment for the apps' waiting requests to get their answer before the API stops.
  if (announceUpdate(service, 8080)) await sleep(2000);
  git('update-ref', 'refs/destinova/rolled-back', bad);
  git('checkout', '-q', '--detach', good);
  ctl('restart', service);
  await healthy(8080);
  log('active ' + good.slice(0,12) + ' again, ' + bad.slice(0,12) + ' held');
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
      announceUpdate(service, 8080);
      await drain(8080, checkBridge, 90, async () => {
        log('refreshing persistent proxy connections');
        await refreshPool(checkBridge);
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

const unit = `[Unit]
Description=Destinova temporary live API bridge
After=network.target
[Service]
User=destinova
WorkingDirectory=${dir}
EnvironmentFile=/etc/destinova/live.env
ExecStart=/usr/bin/env PORT=18080 /usr/bin/node server.mjs
LimitNOFILE=100000
Restart=on-failure
RestartSec=1
NoNewPrivileges=yes
`;
const override = `[Service]
ExecStart=
ExecStart=/usr/local/bin/destinova-update test
ExecStart=/usr/bin/flock -n /run/destinova-rollout.lock /usr/bin/node ${installed} update
TimeoutStartSec=15min
`;

async function install() {
  validateHost();
  check(git('rev-parse','HEAD') === '58196939b331f92a1a821231095de7a543327565', 'production has changed, verify again');
  check(!diverted() && !run('/usr/bin/ss','-Hlnt','sport = :18080'), 'route or standby port occupied');
  check(state('destinova-update.timer') === 'active', 'timer disabled');
  const old = pid(service);
  check(state(service) === 'active' && Number(old) > 0, 'live service not active');
  await healthy(8080,'',true);
  // An older timer invocation may still have the original restart command
  // queued. Never announce readiness until that invocation has finished.
  const source = read(fileURLToPath(import.meta.url));
  for (const folder of ['/usr/local/lib/destinova', journal, '/etc/systemd/system/destinova-update.service.d'])
    mkdirSync(folder, { recursive:true, mode:0o755 });
  const files = [[installed,source],['/etc/systemd/system/'+bridge,unit],[drop,override]];
  for (const [file,data] of files) check(!existsSync(file) || read(file) === data, 'existing file differs: '+file);
  for (const [file,data] of files) atomic(file,data);
  ctl('daemon-reload');
  for (let i=0; i<120 && ['active','activating'].includes(state('destinova-update.service')); i++) await sleep(1000);
  check(state('destinova-update.service') === 'inactive','update job not idle, verify before promotion');
  check(ctl('show','-p','ExecStart','--value','destinova-update.service').includes(installed+' update'), 'timer override missing');
  check(!ctl('show','-p','ExecStart','--value','destinova-update.service').includes('destinova-update live'), 'old live command still registered');
  check(state(bridge) === 'inactive', 'standby already running');
  check(pid(service) === old, 'live PID changed during setup');
  await healthy(8080,'',true);
  log('READY ' + createHash('sha256').update(source).digest('hex').slice(0,12) + ' PID '+old+' unchanged');
}

const original = '58196939b331f92a1a821231095de7a543327565';
const tested = ['8c4c2e57d8cdc8412d1b93080e94cb7f67e0e45f','e907301d5531cdb8283e1598081b65de2e8c4f7c'];
// A release that changes the schema goes out only once someone has reviewed it and run
// `node rolling-live.mjs approve`, which records that exact revision. Then it goes like any backend update, on the
// next check. A newer release needs its own approval.
export const approvalFile = to => journal + '/reviewed-' + to;
export function reviewCleared(type, to, exists = existsSync) {
  return type !== 'review' || (/^[0-9a-f]{40}$/.test(to) && exists(approvalFile(to)));
}
// Or without anyone at this machine: the review is recorded on main, in vps/reviewed-db.json, under git's id of the
// checked db.mjs (`git hash-object server/db.mjs`). Whoever can write there can release too, so this lets in nothing
// new. When the list can't be read the release waits, and is asked about again at the next check.
export const reviewedList = 'https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/reviewed-db.json';
export async function reviewedOnMain(id, request = fetch) {
  if (!/^[0-9a-f]{40}$/.test(id)) return false;
  try {
    const answer = await request(reviewedList, { redirect:'error', signal:AbortSignal.timeout(10000) });
    return answer.ok && Object.hasOwn(await answer.json(), id);
  } catch { return false; }
}
async function approve() {
  validateHost();
  git('fetch','-q','--depth','1','origin','deploy');
  const from = git('rev-parse','HEAD'), to = git('rev-parse','FETCH_HEAD');
  check(from !== to, 'already active ' + to.slice(0,12));
  const { flagged } = changes(from,to);
  check(flagged.length, 'release ' + to.slice(0,12) + ' needs no approval');
  // The rollout runs no npm install and links the old models: only a schema change can be approved here.
  check(flagged.every(p => p === 'db.mjs'), 'dependency or model change, update by hand: ' + flagged.join(' '));
  mkdirSync(journal, { recursive:true, mode:0o755 });
  atomic(approvalFile(to), 'Reviewed ' + new Date().toISOString() + ': db.mjs\n');
  log('approved ' + to.slice(0,12) + ' (db.mjs); it goes out on the next check');
}
export function retryAllowed(from, to) {
  return tested.includes(to) && (from === original || (tested.includes(from) && tested.indexOf(from) <= tested.indexOf(to)));
}
async function upgrade(from,to) {
  check(retryAllowed(from,to), 'release changed, check revision before retrying');
  validateHost();
  check(state(bridge) === 'inactive' && state(service) === 'active' && state('caddy') === 'active'
    && state('livekit') === 'active', 'services not in normal state');
  check(state('destinova-update.timer') === 'active' && read(drop) === override
    && read('/etc/systemd/system/'+bridge) === unit, 'rollout units changed');
  const current = read(installed), source = read(fileURLToPath(import.meta.url));
  check(current === source || createHash('sha256').update(current).digest('hex') ===
    '478aff3612099e34e48dc12135255a7330cf9391d81ad6716b8c20815252dbf0', 'installed updater changed');
  await healthy(8080,'',true);
  if (current !== source) atomic(installed,source);
  log('guarded updater installed, primary ' + from.slice(0,12));
}
async function update(retry = false) {
  if (existsSync(journal + '/transition')) {
    // A previous invocation was interrupted. Only return to a healthy primary.
    await healthy(8080);
    restoreRoute();
    await healthy(8080,'',true);
    await finishBridge();
    rmSync(journal + '/transition');
    log('recovered interrupted handoff');
    return;
  }
  check(!diverted(), 'unexpected handoff rule');
  if (!retry && await checkWatch()) return;
  git('fetch','-q','--depth','1','origin','deploy');
  const from = git('rev-parse','HEAD'), to = git('rev-parse','FETCH_HEAD');
  if (retry) await upgrade(from,to);
  if (from === to) {
    if (retry) log('already active ' + to.slice(0,12));
    return;
  }
  validateHost();
  const { names, flagged } = changes(from,to);
  const type = flagged.length ? 'review' : classify(names) === 'static' ? 'static' : 'backend';
  const reviewed = reviewCleared(type, to)
    || (flagged.every(p => p === 'db.mjs') && await reviewedOnMain(git('rev-parse', to + ':db.mjs')));
  check(reviewed, 'schema, model or dependency update needs compatibility review (' + flagged.join(' ')
    + '), then: vps/reviewed-db.json on main, or node ' + installed + ' approve (release ' + to.slice(0,12) + ')');
  const held = journal + '/failed-' + to;
  check(retry || !existsSync(held), 'release ' + to.slice(0,12) + ' held: ' + (existsSync(held) ? read(held).trim() : ''));
  await healthy(8080,'',true);
  if (type === 'static') {
    git('checkout','-q','--detach',to);
    // A watched backend release stays watched, now with this site on top.
    const watch = readWatch();
    if (watch?.release === from) atomic(watchFile, JSON.stringify({ ...watch, release: to }) + '\n');
    log('active ' + to.slice(0,12) + ', static update');
    note('released ' + to + ' (static) after ' + from);
  }
  else {
    try { await rollout(from,to); }
    catch (error) {
      atomic(held, 'Rollout failed. Check the journal before retrying.\n');
      throw error;
    }
    atomic(watchFile, JSON.stringify(startWatch(from, to, Date.now())) + '\n');
    note('released ' + to + ' after ' + from + ', watched for ' + WATCH_MS / 3600e3 + ' h');
  }
  if (retry) rmSync(held, {force:true});
  // Left by the updater from before, when backend releases waited for a quiet time in voice.
  for (const f of existsSync(journal) ? readdirSync(journal) : [])
    if (f.startsWith('waiting-') || f === 'voice-history.json') rmSync(journal + '/' + f, {force:true});
}
if (fileURLToPath(import.meta.url) === process.argv[1]) {
  try {
    if (process.argv[2] === 'install') await install();
    else if (process.argv[2] === 'update') await update();
    else if (process.argv[2] === 'retry') await update(true);
    else if (process.argv[2] === 'approve') await approve();
    // `now` is from when backend releases waited for a quiet time in voice; they don't any more.
    else if (process.argv[2] === 'now') await update();
    else throw Error('expected install, retry, update, approve or now');
  } catch (e) {
    console.error('Destinova rollout stopped:', String(e.message).split('\n')[0]);
    process.exitCode = 1;
  }
}
