// node --test vps/relay.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const here = import.meta.dirname;
const setup = readFileSync(join(here, 'setup.sh'), 'utf8');

test('the relay only passes on our own addresses, with the visitor’s address', () => {
  const config = execFileSync('bash', [join(here, 'relay.sh'), 'config', '192.0.2.1', 'example.com'], { encoding: 'utf8' });
  assert.match(config, /req\.ssl_sni -i example\.com www\.example\.com test\.example\.com voice\.example\.com turn\.example\.com\n/);
  assert.match(config, /tcp-request content reject\n/);
  assert.match(config, /server main 192\.0\.2\.1:443 send-proxy-v2\n/);
  assert.notEqual(spawnSync('bash', [join(here, 'relay.sh'), 'config', 'nonsense', 'example.com']).status, 0);
});

test('the main server trusts exactly the relay given, and off puts its file back', () => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-'));
  try {
    writeFileSync(join(dir, 'caddy'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
    const file = join(dir, 'Caddyfile');
    const before = '{\n  servers :443 {\n    listener_wrappers {\n      layer4 {\n      }\n      tls\n    }\n  }\n}\n';
    writeFileSync(file, before);
    const run = relay => spawnSync('bash', [join(here, 'relay-origin.sh'), relay],
      { env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, CADDYFILE: file, ONLY_FILE: '1' } }).status;
    assert.equal(run('192.0.2.7'), 0);
    assert.equal(run('192.0.2.8'), 0); // another relay takes the first one's place
    const now = readFileSync(file, 'utf8');
    assert.deepEqual(now.match(/allow .*/g), ['allow 192.0.2.8/32']);
    assert.ok(now.indexOf('proxy_protocol') < now.indexOf('layer4'), 'before the voice relay part');
    // setup.sh writes the same lines, so running it again keeps the relay.
    const lines = text => text.match(/proxy_protocol \{[^}]*\}/)[0].replace(/\s+/g, ' ');
    assert.equal(lines(setup.slice(setup.indexOf('relay_part() {'))).replace('$relay', '192.0.2.8'), lines(now));
    assert.equal(run('off'), 0);
    assert.equal(readFileSync(file, 'utf8'), before);
    assert.notEqual(run('1.2.3.4; reboot'), 0);
    writeFileSync(file, '{\n}\n');
    assert.notEqual(run('192.0.2.7'), 0); // no voice relay part: refused, and nothing changed
    assert.equal(readFileSync(file, 'utf8'), '{\n}\n');
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
