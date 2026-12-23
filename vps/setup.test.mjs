// node --test vps/setup.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const setup = readFileSync(join(import.meta.dirname, 'setup.sh'), 'utf8');
// A script that setup.sh writes to the server, as it ends up there.
const written = path => setup.split(`cat > ${path} <<'EOF'\n`)[1].split('\nEOF\n')[0] + '\n';
const folder = t => {
  const dir = mkdtempSync(join(tmpdir(), 'setup-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
};

test('the server sends more at once only where fq spreads it out, and the way out of the server is never lost', t => {
  const dir = folder(t), calls = join(dir, 'calls'), routes = join(dir, 'routes'), qdisc = join(dir, 'qdisc');
  writeFileSync(join(dir, 'destinova-network'), written('/usr/local/bin/destinova-network'));
  // Stand-ins that keep what's set in files and write down each change, as many words as they got.
  writeFileSync(join(dir, 'ip'), `#!/bin/bash
[ "$*" = "-4 route show default" ] && { cat "$ROUTES"; exit; }
printf '[%s]' ip "$@" >> "$CALLS"; echo >> "$CALLS"
[ "$FAIL" = ip ] && exit 2
[ "$1 $2 $3 $4" = "-4 route change default" ] || exit 1
line="\${*:4}"; old="\${line% initcwnd 30}"
while IFS= read -r route; do if [ "\${route% }" = "$old" ]; then echo "$line "; else echo "$route"; fi; done < "$ROUTES" > "$ROUTES.new"; mv "$ROUTES.new" "$ROUTES"
`, { mode: 0o755 });
  writeFileSync(join(dir, 'tc'), `#!/bin/bash
[ "$1 $2" = "qdisc show" ] && { cat "$QDISC"; exit; }
echo "tc $*" >> "$CALLS"
[ "$FAIL" = tc ] && { echo 'Error: Specified qdisc kind is unknown.' >&2; exit 2; }
echo "qdisc fq 8001: root refcnt 3 limit 10000p flow_limit 1000p" > "$QDISC"
`, { mode: 0o755 });
  const run = (fail = '') => {
    writeFileSync(calls, '');
    const result = spawnSync('sh', [join(dir, 'destinova-network')], { encoding: 'utf8',
      env: { ...process.env, PATH: dir + ':' + process.env.PATH, CALLS: calls, ROUTES: routes, QDISC: qdisc, FAIL: fail } });
    assert.equal(result.status, 0, result.stderr);
    return readFileSync(calls, 'utf8').trim().split('\n').filter(Boolean);
  };
  const route = 'default via 172.31.1.1 dev eth0 proto dhcp src 192.0.2.4 metric 100 onlink', other = 'default via 10.0.0.1 dev wg0 metric 200';
  const fq = 'tc qdisc replace dev eth0 root fq flow_limit 1000';
  const change = `[ip][-4][route][change]${route.replace(/\S+/g, '[$&]').replaceAll(' ', '')}[initcwnd][30]`;
  const now = file => readFileSync(file, 'utf8');
  for (const usual of ['qdisc mq 0: root \n', 'qdisc fq_codel 0: root refcnt 2 limit 10240p flows 1024\n']) {
    writeFileSync(routes, `${route} \n${other} \n`);
    writeFileSync(qdisc, usual);
    // Without fq nothing may change: 30 packets at once would be worse than Linux's 10.
    assert.deepEqual(run('tc'), [fq]);
    assert.equal(now(routes), `${route} \n${other} \n`);
    assert.deepEqual(run('ip'), [fq, change]);
    assert.equal(now(routes), `${route} \n${other} \n`);
    assert.deepEqual(run(), [change]);
    assert.equal(now(routes), `${route} initcwnd 30 \n${other} \n`);
    assert.deepEqual(run(), []);
  }
  // Set up anew (a DHCP renewal): put back. No network yet: nothing to do.
  writeFileSync(routes, `${route} \n`);
  assert.deepEqual(run(), [change]);
  writeFileSync(routes, '');
  assert.deepEqual(run(), []);
  // The updater's timer runs it, and goes on without it.
  assert.match(written('/etc/systemd/system/destinova-update.service'), /\nExecStartPre=-\/usr\/local\/bin\/destinova-network\nExecStart=/);
});

test('a site is brought up to date with its branch, and the app downloads in it are not packed twice', t => {
  const dir = folder(t), work = join(dir, 'work'), site = join(dir, 'sites/test'), trace = join(dir, 'trace'), done = join(dir, 'done');
  const env = { ...process.env, PATH: join(dir, 'fake') + ':' + process.env.PATH, HOME: dir, GIT_CONFIG_NOSYSTEM: '1',
    GIT_AUTHOR_NAME: 'x', GIT_AUTHOR_EMAIL: 'x@x', GIT_COMMITTER_NAME: 'x', GIT_COMMITTER_EMAIL: 'x@x' };
  const run = (command, args, options = {}) => {
    const result = spawnSync(command, args, { encoding: 'utf8', env, ...options });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
  };
  const git = (cwd, ...args) => run('git', args, { cwd });
  mkdirSync(join(dir, 'fake'));
  // systemctl is-active says no: the site has to be started.
  for (const [name, text] of [['npm', 'mkdir -p node_modules'], ['curl', 'exit 7'], ['systemctl', '[ "$1" != is-active ]']])
    writeFileSync(join(dir, 'fake', name), `#!/bin/sh\necho "${name} $*" >> '${done}'\n${text}\n`, { mode: 0o755 });
  const publish = version => {
    writeFileSync(join(work, 'server.mjs'), `// ${version}\n`);
    writeFileSync(join(work, 'DestinovaSetup.exe.part1'), randomBytes(2 << 20));
    git(work, 'add', '-A');
    git(work, 'commit', '-qm', version);
    git(work, 'push', '-qf', 'origin', 'HEAD:deploy-test');
  };
  git(dir, 'init', '-q', '--bare', 'origin.git');
  git(dir, 'init', '-q', 'work');
  git(work, 'remote', 'add', 'origin', join(dir, 'origin.git'));
  writeFileSync(join(work, '.gitignore'), 'node_modules\n');
  publish('one');
  git(dir, 'clone', '-q', '--depth', '1', '-b', 'deploy-test', 'file://' + join(dir, 'origin.git'), site);
  publish('two');

  writeFileSync(join(dir, 'destinova-update'), written('/usr/local/bin/destinova-update').replaceAll('/srv/destinova/', join(dir, 'sites/')));
  const update = () => {
    writeFileSync(done, '');
    writeFileSync(trace, '');
    run('bash', [join(dir, 'destinova-update'), 'test'], { env: { ...env, GIT_TRACE: trace } });
    return readFileSync(done, 'utf8');
  };
  assert.match(update(), /^npm install [^]*\nsystemctl restart destinova@test\n$/);
  // Straight into a pack: unpacking squeezed the installer once more, and gc then did it again.
  assert.doesNotMatch(readFileSync(trace, 'utf8'), /unpack-objects/);
  assert.equal(git(site, 'rev-parse', 'HEAD'), git(work, 'rev-parse', 'HEAD'));
  assert.equal(git(site, 'status', '--porcelain'), '');
  assert.ok(readFileSync(join(site, 'DestinovaSetup.exe.part1')).equals(readFileSync(join(work, 'DestinovaSetup.exe.part1'))));
  // The old installer is gone, and nothing is broken.
  git(site, 'fsck', '--full', '--strict');
  const kept = git(site, 'count-objects', '-v');
  assert.match(kept, /^count: 0$/m);
  assert.match(kept, /^packs: 1$/m);
  assert.ok(+kept.match(/^size-pack: (\d+)$/m)[1] < 3 << 10, kept);
  assert.equal(update(), '');
});

test('an unused connection is closed after a minute, with and without the voice relay', t => {
  const dir = folder(t);
  for (const relay of [0, 1]) {
    const write = 'write_caddyfile() {\n' + setup.split('\nwrite_caddyfile() {\n')[1].split('\n}\nwrite_caddyfile\n')[0] + '\n}\n';
    const file = join(dir, 'Caddyfile' + relay);
    const result = spawnSync('bash', ['-eu', '-c', `points_here() { true; }; TURN_TLS=${relay} TURN=turn.x VOICE=voice.x TEST=test.x LIVE=x\n`
      + write.replaceAll('/etc/caddy/Caddyfile', file) + 'write_caddyfile'], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    // The part for port 443 replaces the general one there: it has to say it too.
    const parts = readFileSync(file, 'utf8').match(/^  servers.*\{\n    timeouts \{\n      idle .+$/gm);
    assert.deepEqual(parts.map(part => part.replace(/\s+/g, ' ').trim()),
      ['servers { timeouts { idle 1m', ...relay ? ['servers :443 { timeouts { idle 1m'] : []]);
  }
});

test('the lines to paste on an existing server bring it the same scripts, and stop when something is not right', t => {
  const paste = readFileSync(join(import.meta.dirname, 'README.md'), 'utf8').split('## Sending more at once\n')[1].split('```sh\n')[1].split('```')[0];
  const code = text => text.replace(/^ *#(?!!).*\n/gm, '');
  const network = written('/usr/local/bin/destinova-network'), updater = written('/usr/local/bin/destinova-update');
  // The updater as it is on the server now.
  const before = code(updater).replace('git -c fetch.unpackLimit=1 -c core.bigFileThreshold=1m fetch', 'git fetch').replace(' -c core.bigFileThreshold=1m gc', ' gc');
  assert.doesNotMatch(before, /bigFile|unpackLimit/);
  const good = `cat '${join(import.meta.dirname, 'setup.sh')}'`;
  for (const { download = good, old = before, works = true, updated = code(updater) } of [{}, { old: updater, updated: updater },
    { download: 'exit 22', works: false, updated: before }, { download: 'echo "404: Not Found"', works: false, updated: before },
    { old: before.replace('git fetch', 'git  fetch'), works: null, updated: before.replace('git fetch', 'git  fetch') }]) {
    const dir = folder(t), bin = join(dir, 'usr/local/bin'), unit = join(dir, 'etc/systemd/system/destinova-update.service.d/70-network.conf');
    for (const name of [bin, join(dir, 'fake')]) mkdirSync(name, { recursive: true });
    writeFileSync(join(bin, 'destinova-update'), old, { mode: 0o755 });
    writeFileSync(join(dir, 'fake/curl'), `#!/bin/sh\n${download}\n`, { mode: 0o755 });
    writeFileSync(join(dir, 'fake/systemctl'), `#!/bin/sh\necho "$*" >> '${dir}/systemctl'\n`, { mode: 0o755 });
    // Twice: pasting it again must change nothing.
    for (let i = 0; i < 2; i++) {
      const result = spawnSync('bash', [], { encoding: 'utf8', input: paste.replaceAll(/\/(usr\/local\/bin|etc\/systemd)/g, dir + '$&'),
        env: { ...process.env, PATH: join(dir, 'fake') + ':' + process.env.PATH } });
      assert.equal(result.stdout.endsWith('Done\n'), works === true, result.stderr);
      assert.equal(readFileSync(join(bin, 'destinova-update'), 'utf8'), updated);
      assert.equal(statSync(join(bin, 'destinova-update')).mode & 0o777, 0o755);
      assert.equal(existsSync(join(bin, 'destinova-network')), works !== false);
      assert.equal(existsSync(unit), works !== false);
    }
    if (works === false) continue;
    assert.equal(readFileSync(join(bin, 'destinova-network'), 'utf8'), network);
    assert.equal(statSync(join(bin, 'destinova-network')).mode & 0o777, 0o755);
    assert.equal(readFileSync(unit, 'utf8').replaceAll(dir, ''), '[Service]\nExecStartPre=-/usr/local/bin/destinova-network\n');
    assert.match(readFileSync(join(dir, 'systemctl'), 'utf8'), /^(daemon-reload\n){2}$/);
    if (old === before) assert.equal(readFileSync(join(bin, 'destinova-update.before'), 'utf8'), before);
  }
});
