import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const workflow = readFileSync('.github/workflows/build.yml', 'utf8');
const job = name => workflow.split('\n  ' + name + ':\n')[1].split(/\n  [\w-]+:\n/)[0];

test('the site requires all four independent jobs and same-run artifacts', () => {
  const site = job('deploy-site');
  assert.match(site, /needs: \[server-tests, app-tests, web, picture-check\]/);
  assert.doesNotMatch(site.split('    runs-on:')[0], /always\(|cancelled\(|failure\(/);
  for (const name of ['server-tests', 'app-tests', 'web', 'picture-check']) {
    assert.match(job(name), /needs: phone-policy\s+if: inputs.phone_check != true/);
    assert.doesNotMatch(job(name), /continue-on-error: true/);
  }
  const condition = body => body.match(/^    if: .+$/m)[0];
  assert.equal(condition(job('picture-check')), condition(site));
  for (const [producer, artifact] of [['web', 'destinova-web'], ['picture-check', 'destinova-scanner']]) {
    assert.ok(job(producer).includes('name: ' + artifact + ','));
    assert.ok(site.includes('name: ' + artifact + ','));
  }
  assert.ok(site.includes('chmod 755 out/picture-check/picture-check'));
});

test('Windows native cache covers the shared core and the standalone audio object', () => {
  const windows = job('windows');
  assert.ok(windows.includes('rust-cache-key.sh app/native/dfn app/native/core native/flutter_webrtc/loopback_mix.rs'));
  assert.ok(windows.includes('test -s native/dfn/out/windows/loopback_mix.obj'));
  assert.ok(windows.includes('test -s native/dfn/out/windows/destinova_dfn.lib'));
  assert.match(windows, /test -s native\/dfn\/out\/windows\/loopback_mix.obj[\s\S]*actions\/cache\/save@v4[\s\S]*steps.audio.outputs.cache-primary-key[\s\S]*flutter build windows/);
  assert.ok(!job('android').includes('steps.audio.'));
});

test('only TEST trades installer size for faster compression', () => {
  const installer = readFileSync('app/windows/installer.iss', 'utf8');
  assert.match(installer, /#ifdef TestApp\s+Compression=lzma2\/fast\s+#else\s+Compression=lzma2\s+#endif/);
});

test('the Windows packages leave out what only the linker needs, and updates remove it', () => {
  const installer = readFileSync('app/windows/installer.iss', 'utf8');
  const files = installer.split('[Files]')[1].split('[Registry]')[0];
  assert.match(files, /^Source: "[^"]*\\Release\\\*"; Excludes: "\*\.lib,\*\.exp"; DestDir: "\{app\}"/m);
  const removed = installer.split('[InstallDelete]')[1].split('[Files]')[0];
  for (const file of ['rnnoise.lib', 'glass_pane.lib', 'destinova.lib', 'destinova.exp']) {
    assert.ok(removed.includes('Type: files; Name: "{app}\\' + file + '"'));
  }
  assert.match(job('store'), /Remove-Item [^\n]*Release\\\*\.lib, [^\n]*Release\\\*\.exp\s+flutter pub add --dev msix/);
});

test('both Windows packages patch flutter_webrtc after fetching it and before building', () => {
  for (const name of ['windows', 'store']) {
    const steps = job(name);
    const order = ['use-webrtc-h264.ps1', 'lighter-video-drawing.ps1', 'lighter-replies.ps1'].map(file => {
      assert.equal(steps.split('run: ../.github/' + file).length, 2, name + ' ' + file);
      return steps.indexOf('run: ../.github/' + file);
    });
    order.push(steps.indexOf('flutter build windows'));
    assert.deepEqual(order, order.toSorted((a, b) => a - b));
    // An older release's build brings its own scripts, and may have none for this.
    assert.match(steps, /if: hashFiles\('.github\/lighter-replies.ps1'\) != ''\s+shell: pwsh\s+run: ..\/.github\/lighter-replies.ps1/);
  }
});

test('iOS reuses only matching audio outputs and keeps the Swift check on cache hits', () => {
  const ios = job('ios');
  assert.ok(ios.includes('rust-cache-key.sh app/native/dfn app/native/core app/native/broadcast'));
  const audio = ios.split('id: ios-audio')[1].split('      - uses: subosito')[0];
  assert.match(audio, /key: dfn-iphoneos-.*runner.arch.*steps.ios-native.outputs.toolchain.*steps.ios-native.outputs.key/);
  assert.doesNotMatch(audio, /restore-keys/);
  assert.match(audio, /Compare broadcast PCM conversion with Swift\s+if: steps.claim.outputs.won == 'true'\s+run: bash native\/test\/run_broadcast.sh/);
  for (const file of ['libdestinova_dfn.a', 'broadcast/libdestinova_broadcast.a',
    'broadcast/module.modulemap', 'broadcast/broadcast_audio.h']) {
    assert.ok(audio.split('native/dfn/build-ios.sh\n          fi')[1].includes('test -s native/dfn/out/ios/' + file));
  }
  assert.doesNotMatch(ios, /key: .*github.run_id|^ +~\/ios-build$/m);
});

test('preparing cached DeepFilterNet sources preserves timestamps after the first patch', t => {
  const dir = mkdtempSync(join(tmpdir(), 'dfn-prep-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const lib = join(dir, 'vendor/DeepFilterNet/libDF');
  mkdirSync(join(lib, 'src'), { recursive: true });
  copyFileSync('app/native/dfn/prepare-tract.sh', join(dir, 'prepare-tract.sh'));
  const manifest = join(lib, 'Cargo.toml');
  const source = join(lib, 'src/tract.rs');
  writeFileSync(manifest, 'tract-core = "^0.21.4"\nndarray = "^0.15"\n');
  writeFileSync(source, 'model.symbol_table.sym("s")\n');
  function prepare() {
    const result = spawnSync('bash', ['prepare-tract.sh'], { cwd: dir, encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
  }
  prepare();
  assert.equal(readFileSync(manifest, 'utf8'), 'tract-core = "^0.22.3"\nndarray = "^0.16"\n');
  assert.equal(readFileSync(source, 'utf8'), 'model.symbols.sym("s")\n');
  for (const file of [manifest, source]) utimesSync(file, 1000000000, 1000000000);
  prepare();
  for (const file of [manifest, source]) assert.equal(statSync(file).mtimeMs, 1000000000000);
});

test('only transient LiveKit downloads retry and repeated errors still fail', () => {
  const url = 'https://github.com/livekit/rust-sdks/releases/download/livekit-ffi/v0.16.0/build-x86_64-unknown-linux-gnu.zip';
  const check = (reason, recover, status, attempts) => {
    const run = spawnSync('bash', ['-c', [
      'sleep() { :; }',
      'flutter() { echo "called $*"; echo "$reason" >&2; [[ $recover == yes && $attempt == 2 ]] || return 7; }',
      'source .github/flutter-test.sh --no-pub test/language_test.dart',
    ].join('\n')], { encoding: 'utf8', env: { ...process.env, reason, recover } });
    assert.equal(run.status, status, run.stderr + run.stdout);
    assert.equal(run.stdout.split('called test --no-pub test/language_test.dart').length - 1, attempts);
  };
  check('Exception: Failed to download ' + url + ': HTTP 504', 'yes', 0, 2);
  check('Failed to download checksum for ' + url + ': HTTP 502', 'no', 7, 3);
  check('Failed to download ' + url + ': HTTP 404', 'no', 7, 1);
  check('Checksum mismatch for ' + url, 'no', 7, 1);
  check('Expected one matching widget', 'no', 7, 1);
});
