// Destinova single-VPS API rollout. Run as root under systemd, not inside the
// server. A temporary second copy accepts ONLY new Caddy loopback connections.
// The original port is changed only after earlier requests have drained.
import { execFileSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { mkdtempSync, existsSync, lstatSync, readFileSync, writeFileSync, mkdirSync, renameSync, symlinkSync, rmSync, statfsSync } from 'node:fs';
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
// A busy upstream pool can reuse old sockets indefinitely, even after new
// connections have switched ports. Reload only an unchanged HTTP config, with
// no LiveKit rooms (including test), TURN TLS or RTC TCP connections.
function voiceIdle() {
  try {
    const result = run('/usr/sbin/runuser','-u','destinova','--','/usr/bin/node',
      '--env-file=/etc/destinova/live.env','--input-type=module','-e',`
        import {liveKit} from './livekit.mjs';
        const lk = liveKit({url:'ws://127.0.0.1:7880', apiKey:process.env.LIVEKIT_API_KEY?.trim(),
          apiSecret:process.env.LIVEKIT_API_SECRET?.trim()});
        if (lk.ready && await lk.status() === 'ok' && (await lk.rooms()).length === 0)
          console.log('idle');
      `);
    return result === 'idle' && !connections(5349) && !connections(7881);
  } catch { return false; }
}
class VoiceBusy extends Error {}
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
  if (!idle()) throw new VoiceBusy('voice active or idle status unknown, leaving proxy alone');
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
// A GitHub-hosted Windows installer is already downloadable. Publish its feed
// and matching notes without switching the API, website or Android build.
// A local commit keeps the checkout clean for validation and rollback.
export function publishWindows(from, to, cwd = root) {
  const feed = 'web/downloads/latest.json', notes = 'update-builds.json';
  const gitAt = (args, input, env = process.env) => execFileSync('/usr/bin/git', args,
    {cwd, input, env, encoding:'utf8', timeout:30000, maxBuffer:8 << 20}).trimEnd();
  const json = (rev, path) => JSON.parse(gitAt(['show', rev + ':' + path]));
  const live = json(from, feed), next = json(to, feed);
  if (!Number.isSafeInteger(live.build) || !Number.isSafeInteger(next.build) || next.build < live.build ||
      next.version !== '0.1.' + next.build || !/^\d+\.\d+\.\d+$/.test(next.name) ||
      next.windows?.url !== 'https://github.com/falcum-source/voice-app/releases/download/v' + next.name + '/DestinovaSetup.exe' ||
      !/^[a-f0-9]{64}$/.test(next.windows.sha256)) return from;
  const current = json(from, notes), pending = json(to, notes).windows;
  const files = [];
  if (next.build > live.build) {
    const {version, name, build, windows} = next;
    files.push([feed, {...live, version, name, build, windows}]);
  } else if (live.windows?.sha256 !== next.windows.sha256 || live.name !== next.name) return from;
  if (pending?.build === next.build && pending.version === next.name && pending.id && pending.text &&
      JSON.stringify(current.windows) !== JSON.stringify(pending)) {
    files.push([notes, {...current, windows:pending}]);
  }
  if (!files.length) return from;
  const tmp = mkdtempSync(join(tmpdir(), 'destinova-index-'));
  try {
    const env = {...process.env, GIT_INDEX_FILE:join(tmp,'index')};
    gitAt(['read-tree',from], undefined, env);
    for (const [path, data] of files) {
      check(gitAt(['ls-tree',from,'--',path]).startsWith('100644 blob '), 'unexpected feed file mode');
      const hash = gitAt(['hash-object','-w','--stdin'], JSON.stringify(data,null,2)+'\n');
      gitAt(['update-index','--cacheinfo','100644',hash,path], undefined, env);
    }
    const tree = gitAt(['write-tree'], undefined, env);
    const commit = gitAt(['-c','user.name=Destinova updater','-c','user.email=updater@localhost',
      'commit-tree',tree,'-p',from,'-m','Publish Windows build ' + next.build + ' independently']);
    check(gitAt(['rev-parse','HEAD']) === from, 'live revision changed');
    gitAt(['checkout','-q','--detach',commit]);
    log('published Windows build ' + next.build + ' without restarting services');
    return commit;
  } finally { rmSync(tmp,{recursive:true,force:true}); }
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

// `now`: the owner chose not to wait for voice to be empty. LiveKit itself isn't restarted, so calls carry on;
// apps may reconnect to the API and voice signalling for a moment when the proxy is refreshed.
// Automatic updates never override a busy or unavailable voice check.
let skipVoiceWait = false;
const voiceReady = () => skipVoiceWait || voiceIdle();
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
        await refreshPool(voiceReady, checkBridge);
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
// The reviewed 0.1.38 -> 0.1.40 transition also changes backup scheduling.
// Match both db.mjs blobs so this exception cannot cover unrelated edits.
const oldDb = '0d0d931de98d1d1cf2d94234010d27f3d008a7cc';
const reviewedDb = 'cb62c88322c8455c47acffd8f13a2a5edf786e04';

// Only accept the existing one-line, idempotent nullable-column idiom,
// immediately after another such migration. Everything else needs review.
const nullable = /^  if \(!db\.prepare\('PRAGMA table_info\(users\)'\)\.all\(\)\.some\(c => c\.name === '([a-z_]\w*)'\)\) db\.exec\('ALTER TABLE users ADD COLUMN \1 (?:INTEGER|TEXT|REAL|BLOB)'\);$/;
export function additiveMigration(before, after) {
  const lines = before.split('\n');
  let i = 0, added = false;
  for (const line of after.split('\n')) {
    if (line === lines[i]) { i++; continue; }
    if (!nullable.test(lines[i-1]) || !nullable.test(line)) return false;
    added = true;
  }
  return added && i === lines.length;
}
export function releaseType(names, from, to, runGit = git) {
  const type = classify(names);
  if (!names.includes('db.mjs') || classify(names.filter(n => n !== 'db.mjs')) === 'review') return type;
  const blob = rev => runGit('rev-parse', rev + ':db.mjs');
  if (blob(from) === oldDb && blob(to) === reviewedDb) return 'backend';
  const source = rev => runGit('show', rev + ':db.mjs');
  return additiveMigration(source(from), source(to)) ? 'backend' : 'review';
}

// Other schema changes require approval of this exact revision.
export const approvalFile = to => journal + '/reviewed-' + to;
export function reviewCleared(type, to, exists = existsSync) {
  return type !== 'review' || (/^[0-9a-f]{40}$/.test(to) && exists(approvalFile(to)));
}
async function approve() {
  validateHost();
  git('fetch','-q','--depth','1','origin','deploy');
  const from = git('rev-parse','HEAD'), to = git('rev-parse','FETCH_HEAD');
  check(from !== to, 'already active ' + to.slice(0,12));
  const names = git('diff','--name-only','-z',from,to).split('\0').filter(Boolean);
  const flagged = names.filter(p => classify([p]) === 'review');
  check(flagged.length, 'release ' + to.slice(0,12) + ' needs no approval');
  // The rollout runs no npm install and links the old models: only a schema change can be approved here.
  check(flagged.every(p => p === 'db.mjs'), 'dependency or model change, update by hand: ' + flagged.join(' '));
  mkdirSync(journal, { recursive:true, mode:0o755 });
  atomic(approvalFile(to), 'Reviewed ' + new Date().toISOString() + ': db.mjs\n');
  log('approved ' + to.slice(0,12) + ' (db.mjs); it goes out on the next check once voice is idle');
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
// Run the new file once under the timer lock on the existing rolling host.
function upgradePolicy() {
  validateHost();
  check(!diverted() && !existsSync(journal + '/transition') && state(bridge) === 'inactive', 'handoff in progress');
  const current = read(installed), source = read(fileURLToPath(import.meta.url));
  if (current === source) return;
  check(['194dab3cb5590b931ad21d44790112d4f4fcc36e537178ec4d148354bca5e23e',
    'f8da281b0545dae89b23064798411fcbb2bb54b5ddfd2478e28bd5c84ed329bd'].includes(
    createHash('sha256').update(current).digest('hex')), 'unexpected installed updater, review before replacing');
  atomic(installed + '.previous-' + createHash('sha256').update(current).digest('hex').slice(0,12), current);
  atomic(installed, source);
  log('updated rollout policy, timer will check the release');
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
  git('fetch','-q','--depth','1','origin','deploy');
  let from = git('rev-parse','HEAD');
  const to = git('rev-parse','FETCH_HEAD');
  if (retry) await upgrade(from,to);
  if (from === to) {
    if (retry) log('already active ' + to.slice(0,12));
    return;
  }
  validateHost();
  const type = releaseType(git('diff','--name-only','-z',from,to).split('\0').filter(Boolean), from, to);
  if (type !== 'static' && !retry) {
    try { from = publishWindows(from, to); }
    catch (error) {
      log('Windows feed deferred: ' + error.message);
      validateHost();
      check(git('rev-parse','HEAD') === from, 'checkout changed, retry next tick');
    }
  }
  check(reviewCleared(type, to), 'schema, model or dependency update needs compatibility review, then: node '
    + installed + ' approve (release ' + to.slice(0,12) + ')');
  check(retry || !existsSync(journal+'/failed-'+to), 'release held after a failed handoff');
  await healthy(8080,'',true);
  if (type === 'static') {
    git('checkout','-q','--detach',to);
    log('active ' + to.slice(0,12) + ', static update');
  }
  else {
    if (!voiceReady()) {
      log('voice active or idle status unknown, retrying on the next timer tick');
      return;
    }
    try { await rollout(from,to); }
    catch (error) {
      // A call began while draining. switchBackend has restored the old route.
      if (error instanceof VoiceBusy) { log(error.message); return; }
      atomic(journal+'/failed-'+to, 'Rollout failed. Check the journal before retrying.\n');
      throw error;
    }
  }
  if (retry) rmSync(journal+'/failed-'+to, {force:true});
}
if (fileURLToPath(import.meta.url) === process.argv[1]) {
  try {
    if (process.argv[2] === 'install') await install();
    else if (process.argv[2] === 'upgrade-policy') upgradePolicy();
    else if (process.argv[2] === 'update') await update();
    else if (process.argv[2] === 'retry') await update(true);
    else if (process.argv[2] === 'approve') await approve();
    else if (process.argv[2] === 'now') { skipVoiceWait = true; await update(); }
    else throw Error('expected install, upgrade-policy, retry, update, approve or now');
  } catch (e) {
    console.error('Destinova rollout stopped:', String(e.message).split('\n')[0]);
    process.exitCode = 1;
  }
}
