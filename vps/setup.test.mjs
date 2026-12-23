// node --test vps/setup.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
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

test('the lines to paste on an existing server put the same script there, or nothing when the download fails', t => {
  const paste = readFileSync(join(import.meta.dirname, 'README.md'), 'utf8').split('## Sending more at once\n')[1].split('```sh\n')[1].split('```')[0];
  for (const [download, works] of [[`cat '${join(import.meta.dirname, 'setup.sh')}'`, true], ['exit 22', false], ['echo "404: Not Found"', false]]) {
    const dir = folder(t), bin = join(dir, 'usr/local/bin'), unit = join(dir, 'etc/systemd/system/destinova-update.service.d/70-network.conf');
    for (const name of [bin, join(dir, 'fake')]) mkdirSync(name, { recursive: true });
    writeFileSync(join(dir, 'fake/curl'), `#!/bin/sh\n${download}\n`, { mode: 0o755 });
    writeFileSync(join(dir, 'fake/systemctl'), `#!/bin/sh\necho "$*" >> '${dir}/systemctl'\n`, { mode: 0o755 });
    const result = spawnSync('bash', [], { encoding: 'utf8', input: paste.replaceAll(/\/(usr\/local\/bin|etc\/systemd)/g, dir + '$&'),
      env: { ...process.env, PATH: join(dir, 'fake') + ':' + process.env.PATH } });
    assert.equal(result.stdout.endsWith('Done\n'), works, result.stderr);
    assert.equal(existsSync(join(bin, 'destinova-network')), works);
    assert.equal(existsSync(unit), works);
    if (!works) continue;
    assert.equal(readFileSync(join(bin, 'destinova-network'), 'utf8'), written('/usr/local/bin/destinova-network'));
    assert.equal(statSync(join(bin, 'destinova-network')).mode & 0o777, 0o755);
    assert.equal(readFileSync(unit, 'utf8').replaceAll(dir, ''), '[Service]\nExecStartPre=-/usr/local/bin/destinova-network\n');
    assert.equal(readFileSync(join(dir, 'systemctl'), 'utf8'), 'daemon-reload\n');
  }
});
