import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, cpSync, existsSync, globSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { appTestParts } from '../.github/app-test-parts.mjs';

const workflow = readFileSync('.github/workflows/build.yml', 'utf8');
const job = name => workflow.split('\n  ' + name + ':\n')[1].split(/\n  [\w-]+:\n/)[0];

// Which jobs a run of Build goes through and how each ends, worked out from their needs and conditions as GitHub does.
// `ends` says how a job ends (it succeeds otherwise), `outputs` what it hands on.
const jobsOf = file => Object.fromEntries(('\n' + file.split('\njobs:\n')[1]).split(/\n  (?=[\w-]+:\n)/).slice(1)
  .map(text => [text.slice(0, text.indexOf(':')), text]));
const jobs = jobsOf(workflow);
const defaults = Object.fromEntries([...workflow.split('\n    inputs:\n')[1].split(/\n\S/)[0].matchAll(/^ {6}(\w+):\n(?: {8}.+\n)*? {8}default: '?(.*?)'?$/gm)]
  .map(([, name, value]) => [name, value === 'true' || value !== 'false' && value]));
const orEmpty = values => new Proxy(values, { get: (all, name) => all[name] ?? '' }); // what isn't there is '' to GitHub
function runOf(event, inputs = {}, { ends = {}, outputs = {}, vars = {}, ref = 'refs/heads/main', cancelled = false, all = jobs, isPrivate = false } = {}) {
  const result = {}, before = {};
  const work = name => {
    if (result[name]) return result[name];
    const needs = (all[name].match(/^    needs: \[?([^\]\n]+)/m)?.[1] ?? '').split(', ').filter(Boolean);
    for (const need of needs) work(need);
    // success() looks at everything the job waited for, also through others: a skipped one skips the next, too.
    before[name] = new Set(needs.flatMap(need => [need, ...before[need]]));
    const fine = () => !cancelled && [...before[name]].every(job => result[job] === 'success');
    const [, folded, line = ''] = all[name].match(/^    if: (?:>-\n((?: {6}.*\n)+)|(.+)$)/m) ?? [];
    const condition = (folded ?? line).replace(/^\$\{\{ | \}\}$/g, '').replace(/\.([\w-]+)/g, '["$1"]').replace(/\s+/g, ' ').trim();
    const pass = !condition || new Function('needs', 'inputs', 'github', 'vars', 'always', 'cancelled', `return ${condition}`)(
      Object.fromEntries(needs.map(need => [need, { result: result[need], outputs: orEmpty(result[need] === 'skipped' ? {} : outputs[need] ?? {}) }])),
      orEmpty(event === 'workflow_dispatch' ? { ...defaults, ...inputs } : {}),
      { event_name: event, ref, event: { repository: { private: isPrivate } } }, orEmpty(vars), () => true, () => cancelled);
    return result[name] = pass && (/(always|cancelled)\(\)/.test(condition) || fine()) ? ends[name] ?? 'success' : 'skipped';
  };
  Object.keys(all).forEach(work);
  return result;
}
const ran = result => Object.keys(result).filter(name => result[name] !== 'skipped');

test('the site requires all four independent jobs, the phone workflow check and same-run artifacts', () => {
  const site = job('deploy-site');
  assert.match(site, /needs: \[phone-policy, server-tests, app-tests, web, picture-check\]/);
  assert.doesNotMatch(site.split('    runs-on:')[0], /always\(|cancelled\(|failure\(/);
  for (const name of ['server-tests', 'app-tests', 'web', 'picture-check']) {
    assert.match(job(name), /^    if: inputs.phone_check != true/m);
    assert.doesNotMatch(job(name), /^    needs:/m);
    assert.doesNotMatch(job(name), /continue-on-error: true/);
  }
  // The phone jobs still wait for that check, and nothing is published when it fails.
  for (const name of ['ios', 'android', 'store', 'play', 'play-key']) assert.match(job(name), /^    needs: phone-policy$/m, name);
  const everything = { apps: true, ios: true, play: true, store: true, play_key: 'key' };
  for (const [event, inputs] of [['push'], ['workflow_dispatch', everything], ['workflow_dispatch', { ...everything, release: true }]]) {
    const outputs = { changes: { app: 'true' } };
    const all = ran(runOf(event, inputs, { outputs })), refused = ran(runOf(event, inputs, { outputs, ends: { 'phone-policy': 'failure' } }));
    assert.ok(all.includes('deploy-site') && all.includes('deploy-apps'));
    assert.deepEqual(refused.filter(name => !['phone-policy', 'changes', 'server-tests', 'app-tests', 'web', 'picture-check', 'windows', 'windows-account-check'].includes(name)), []);
  }
  assert.deepEqual(ran(runOf('workflow_dispatch', { phone_check: true })), ['phone-policy', 'android', 'ios']);
  const condition = body => body.match(/^    if: .+$/m)[0];
  assert.equal(condition(job('picture-check')), condition(site));
  for (const [producer, artifact] of [['web', 'destinova-web'], ['picture-check', 'destinova-scanner']]) {
    assert.ok(job(producer).includes('name: ' + artifact + ','));
    assert.ok(site.includes('name: ' + artifact + ','));
  }
  assert.ok(site.includes('chmod 755 out/picture-check/picture-check'));
});

test('the website is checked and squeezed before it is handed over, and checked again before it goes out', () => {
  const web = job('web'), site = job('deploy-site');
  const order = ['run: flutter build web ', 'rm -rfv build/web/canvaskit/', 'run: node --test ../tests/web-build.test.mjs',
    'node ../.github/squeeze-web.mjs build/web', 'name: destinova-web,'].map(text => web.indexOf(text));
  assert.ok(order[0] > 0);
  assert.deepEqual(order, order.toSorted((a, b) => a - b));
  // Squeezed in exactly the runs that deploy the site, with the engines' kept copies put back just before.
  const steps = web.split(/^      - /m), at = steps.findIndex(step => step.includes('node ../.github/squeeze-web.mjs'));
  for (const step of [steps[at - 1], steps[at]]) assert.equal(step.match(/^        if: (.+)$/m)[1], site.match(/^    if: (.+)$/m)[1]);
  assert.match(steps[at - 1], /^uses: actions\/cache@v4\n[^]*\n          key: squeezed-engines-v1-\$\{\{ env\.FLUTTER_VERSION \}\}-\$\{\{ hashFiles\('\.github\/squeeze-web\.mjs'\) \}\}\n(?! {8})/);
  const folder = steps[at - 1].match(/^          path: (.+)$/m)[1];
  assert.ok(folder.startsWith('${{ runner.temp }}/') && steps[at].includes(`env: { SQUEEZE_CACHE: '${folder}' }`));
  const check = site.split(/^      - /m).find(step => step.includes('tests/web-build.test.mjs'));
  assert.match(check, /env: \{ WEB_BUILD: out\/web, SQUEEZED: 1 \}/);
  assert.ok(site.indexOf('name: destinova-web,') < site.indexOf(check) && site.indexOf(check) < site.indexOf('git push'));
});

test('squeezing keeps copies of Flutter\'s engines only, and never hands over a wrong one', t => {
  const dir = mkdtempSync(join(tmpdir(), 'squeeze-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const web = join(dir, 'web'), cache = join(dir, 'cache');
  const engines = ['canvaskit/canvaskit.wasm', 'canvaskit/chromium/canvaskit.js'], own = ['main.dart.js', 'assets/canvaskit/own.json'];
  mkdirSync(join(web, 'canvaskit/chromium'), { recursive: true });
  mkdirSync(join(web, 'assets/canvaskit'), { recursive: true });
  const text = name => Array.from({ length: 900 }, (_, i) => name + i * i).join('\n');
  for (const file of [...engines, ...own]) writeFileSync(join(web, file), text(file));
  writeFileSync(join(web, 'canvaskit/tiny.js'), 'x');
  const squeeze = env => {
    for (const file of globSync('**/*.br', { cwd: web })) rmSync(join(web, file));
    const run = spawnSync('node', ['.github/squeeze-web.mjs', web], { encoding: 'utf8', env: { ...process.env, ...env } });
    assert.equal(run.status, 0, run.stderr);
    const files = globSync('**/*.br', { cwd: web }).sort();
    assert.deepEqual(files, [...engines, ...own].map(file => file + '.br').sort());
    return { kept: run.stdout.split(' (kept)\n').length - 1, files: files.map(file => readFileSync(join(web, file), 'base64')) };
  };
  const without = squeeze({ SQUEEZE_CACHE: '' });
  assert.equal(without.kept, 0);
  assert.deepEqual([squeeze({ SQUEEZE_CACHE: cache }), squeeze({ SQUEEZE_CACHE: cache })].map(run => run.kept), [0, 2]);
  const copies = globSync('*', { cwd: cache });
  assert.equal(copies.length, 2);
  // A copy that broke, and another engine: squeezed again, and the same as without copies.
  writeFileSync(join(cache, copies[0]), readFileSync(join(cache, copies[0])).subarray(0, 40));
  assert.deepEqual(squeeze({ SQUEEZE_CACHE: cache }), { ...without, kept: 1 });
  writeFileSync(join(cache, copies[0]), readFileSync(join(cache, copies[1])));
  assert.deepEqual(squeeze({ SQUEEZE_CACHE: cache }), { ...without, kept: 1 });
  assert.deepEqual(squeeze({ SQUEEZE_CACHE: cache }), { ...without, kept: 2 });
  writeFileSync(join(web, engines[0]), text('another'));
  assert.equal(squeeze({ SQUEEZE_CACHE: cache }).kept, 1);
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

test('both Windows packages patch their plugins after fetching them and before building', () => {
  for (const name of ['windows', 'store']) {
    const steps = job(name);
    const order = ['use-webrtc-h264.ps1', 'lighter-video-drawing.ps1', 'lighter-replies.ps1',
      'free-pasted-pictures.ps1'].map(file => {
      assert.equal(steps.split('run: ../.github/' + file).length, 2, name + ' ' + file);
      return steps.indexOf('run: ../.github/' + file);
    });
    order.push(steps.indexOf('flutter build windows'));
    assert.deepEqual(order, order.toSorted((a, b) => a - b));
    // An older release's build brings its own scripts, and may have none for this.
    assert.match(steps, /if: hashFiles\('.github\/lighter-replies.ps1'\) != ''\s+shell: pwsh\s+run: ..\/.github\/lighter-replies.ps1/);
    assert.match(steps, /if: hashFiles\('.github\/free-pasted-pictures.ps1'\) != ''\s+shell: pwsh\s+run: ..\/.github\/free-pasted-pictures.ps1/);
  }
});

test('both Windows packages build their projects side by side, with the shared headers there first', () => {
  // Not with an older release's code, which doesn't have the rule below.
  for (const [name, older] of [['windows', 'APP_TAG'], ['store', 'LIVE_TAG']]) {
    assert.ok(job(name).split('- run: flutter build windows ')[1].split('\n')[1]
      .endsWith(`env: { CMAKE_BUILD_PARALLEL_LEVEL: "\${{ env.${older} == '' && '4' || '1' }}" }`), name);
  }
  const cmake = readFileSync('app/windows/CMakeLists.txt', 'utf8');
  const after = cmake.split('include(flutter/generated_plugins.cmake)')[1];
  assert.match(after, /foreach\(target IN ITEMS audioplayers_windows_plugin video_player_win_plugin\)[^)]*\)\s+add_dependencies\(\$\{target\} video_player_win_DEPENDENCIES_DOWNLOAD\)/);
});

test('the kept Windows C++ is used only for what the test build before it was made from', () => {
  const steps = job('windows');
  const at = text => { assert.equal(steps.split(text).length, 2, text); return steps.indexOf(text); };
  // Dates go back only after the kept build is there and the last script has changed an add-on; the note is made
  // straight after the build, also of a release (its kept build must not be taken for the one noted before).
  const order = ['run: ../.github/free-pasted-pictures.ps1', 'key: windows-build-', 'run: ../.github/same-sources.ps1 restore',
    '- run: flutter build windows', 'run: ../.github/same-sources.ps1 save', "name: The older release's WebRTC library"].map(at);
  assert.deepEqual(order, order.toSorted((a, b) => a - b));
  assert.doesNotMatch(steps.slice(order[2], order[3]), /run: .*\.ps1(?! restore)/);
  assert.match(steps, /if: github\.event_name == 'push' && hashFiles[^\n]*\n        shell: pwsh\n        run: \.\.\/\.github\/same-sources\.ps1 restore/);
  assert.match(steps, /if: hashFiles\('\.github\/same-sources\.ps1'\) != ''\n        continue-on-error: true\n        shell: pwsh\n        run: \.\.\/\.github\/same-sources\.ps1 save/);
  // Any other build compiles all of it, whatever the kept one was made from (its step is written once, for both jobs).
  for (const name of ['windows', 'store']) {
    const at = ['key: windows-build-', /Compile all of the C\+\+ again|\*compile-all/, '- run: flutter build windows'].map(text => job(name).search(text));
    assert.ok(at[0] > 0 && at[0] < at[1] && at[1] < at[2], name);
  }
  assert.match(steps, /name: Compile all of the C\+\+ again\n        if: github\.event_name != 'push'\n        shell: pwsh\n        run: [^\n]*Get-ChildItem build\\windows\\x64 -Recurse -File -Include \*\.obj \| Remove-Item/);
  // The Microsoft Store's package never uses it.
  assert.doesNotMatch(job('store'), /same-sources/);
  // The build number is read by the resource file alone, or all of the app's C++ is compiled for every build.
  assert.doesNotMatch(readFileSync('app/windows/runner/CMakeLists.txt', 'utf8'), /^target_compile_definitions.*FLUTTER_VERSION/m);
  assert.match(readFileSync('app/windows/runner/Runner.rc', 'utf8'), /#include "flutter_version\.h"/);
});

test('Windows frees the lists the WebRTC library hands over, and builds on without when the header has changed', () => {
  const script = readFileSync('.github/lighter-replies.ps1', 'utf8');
  // Used after this library is in place: it brings the header.
  assert.match(readFileSync('.github/use-webrtc-h264.ps1', 'utf8'), /Move-Item \$from \(Join-Path \$thirdParty 'libwebrtc'\)/);
  const part = script.slice(script.indexOf("'third_party\\libwebrtc\\include\\base\\portable.h'"));
  const changes = [...part.matchAll(/Old = "(.*)"\s+New = "(.*)" }/g)].map(m => [m[1], m[2]].map(t => t.replaceAll('`n', '\n')));
  assert.equal(changes.length, 2);
  // The library's text in these two places (libwebrtc's include/base/portable.h).
  let header = `  vector(move_ref mr) : m_array(mr.m_ref.m_array), m_size(mr.m_ref.m_size) {}
  vector<T>& operator=(move_ref mr) {
  void destroy_all() {
    for (size_t i = 0; i < m_size; ++i) {
      destroy(&m_array[i]);
    }
    m_size = 0;
  }
`;
  for (const [from, to] of changes) {
    assert.equal(header.split(from).length, 2);
    header = header.replace(from, to);
  }
  assert.equal(header, `  vector(move_ref mr) : m_array(mr.m_ref.m_array), m_size(mr.m_ref.m_size) {
    mr.m_ref.m_array = 0;
    mr.m_ref.m_size = 0;
  }
  vector<T>& operator=(move_ref mr) {
  void destroy_all() {
    if (m_size != 0) delete[] m_array;
    m_array = 0;
    m_size = 0;
  }
`);
  assert.doesNotMatch(part, /throw/);
  assert.match(part, /::warning::/);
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
    assert.ok(ios.split('- name: DeepFilterNet for the iPhone\n')[1].split('- uses: actions/cache/save@v4')[0].includes('\n          test -s native/dfn/out/ios/' + file));
  }
  assert.doesNotMatch(ios, /key: .*github.run_id|^ +~\/ios-build$/m);
});

// A step that waits looks once a second. Here ten times as often, for as long, or these tests would mostly sleep.
const oftener = script => script.replace(/s < (\d+)(.*); sleep 1; done/, (_, s, rest) => `s < ${s * 10}${rest}; sleep .1; done`);

test('DeepFilterNet for the iPhone is built behind the Flutter steps, and the app waits for it or fails with it', t => {
  const ios = job('ios');
  const step = name => ios.split('      - name: ' + name + '\n')[1].split('\n      - ')[0];
  const script = name => step(name).split('        run: |\n')[1].replace(/^ {10}/gm, '');
  const [start, wait] = ['Start building DeepFilterNet in the background', 'DeepFilterNet for the iPhone'];
  const waiting = hit => script(wait).replaceAll('${{ steps.ios-audio.outputs.cache-hit }}', hit);
  // Its sources and packages are back before it starts; CocoaPods links it, in both ways to build the app.
  const order = ['id: ios-audio', '            app/native/dfn/vendor\n', 'name: ' + start, 'name: Compare broadcast PCM', 'uses: subosito/flutter-action@',
    'name: Fix flutter_webrtc closing crash', '            app/ios/Pods\n', 'name: ' + wait, 'uses: actions/cache/save@', 'name: Compile without signing', 'name: Prepare the iPhone project'];
  const at = order.map(text => ios.indexOf(text));
  assert.ok(at[0] > 0);
  assert.deepEqual([...at].sort((a, b) => a - b), at);
  assert.match(step(start), /^ +if: \$\{\{ steps\.claim\.outputs\.won == 'true' && \(steps\.ios-audio\.outputs\.cache-hit != 'true'\) \}\}$/m);
  assert.match(step(wait), /^ +if: steps\.claim\.outputs\.won == 'true'$/m);
  // It gives up by itself before the step's time is over: a step that ran out of time wouldn't show the build's output.
  assert.ok(+step(wait).match(/s < (\d+)/)[1] < step(wait).match(/timeout-minutes: (\d+)/)[1] * 60);

  // Both for real, with a build that isn't done until told (or after 20 s) and then works, fails or leaves a file out.
  const outputs = ['libdestinova_dfn.a', 'broadcast/libdestinova_broadcast.a', 'broadcast/module.modulemap', 'broadcast/broadcast_audio.h'];
  for (const { code = 0, made = outputs, hit = '', expected } of [{ expected: 0 }, { code: 101, expected: 101 },
    { made: outputs.slice(1), expected: 1 }, { hit: 'true', expected: 0 }, { hit: 'true', made: [], expected: 1 }]) {
    const dir = mkdtempSync(join(tmpdir(), 'ios-dfn-'));
    t.after(() => rmSync(dir, { recursive: true, force: true }));
    const [bin, dfn] = ['bin', 'app/native/dfn'].map(name => { mkdirSync(join(dir, name), { recursive: true }); return join(dir, name); });
    writeFileSync(join(bin, 'rustup'), '#!/bin/bash\necho "$*" >> "$RUNNER_TEMP/rustup"\n', { mode: 0o755 });
    const make = `cd "$(dirname "$0")"; mkdir -p out/ios/broadcast; for f in ${made.join(' ')}; do echo x > "out/ios/$f"; done`;
    writeFileSync(join(dfn, 'build-ios.sh'), `#!/bin/bash\necho compiling; for _ in {1..200}; do if [ -e "$RUNNER_TEMP/go" ]; then break; fi; sleep .1; done\n${make}; echo 'the last line' >&2; exit ${code}\n`, { mode: 0o755 });
    const env = { ...process.env, PATH: bin + ':' + process.env.PATH, RUNNER_TEMP: dir };
    const run = text => spawnSync('bash', ['-e', '-c', text], { cwd: join(dir, 'app'), env, encoding: 'utf8' });
    if (hit) assert.equal(spawnSync('bash', ['-c', make, join(dfn, 'x')]).status, 0);
    else {
      const first = run(script(start));
      assert.equal(first.status, 0, first.stderr);
      assert.ok(!existsSync(join(dir, 'dfn.exit')), 'the first step must not wait for the build');
      assert.equal(readFileSync(join(dir, 'rustup'), 'utf8'), 'target add aarch64-apple-ios\n');
      writeFileSync(join(dir, 'go'), '');
    }
    const second = run(oftener(waiting(hit)));
    assert.equal(second.status, expected, second.stderr);
    if (!hit) assert.match(second.stdout, /compiling\nthe last line\n/);
    assert.equal(second.stdout.includes('::error::'), code !== 0);
  }
  // A build that never says how it went is not a good one.
  const dir = mkdtempSync(join(tmpdir(), 'ios-dfn-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'dfn.log'), 'compiling\n');
  const late = spawnSync('bash', ['-e', '-c', waiting('').replace(/s < \d+/, 's < 1')], { cwd: dir, env: { ...process.env, RUNNER_TEMP: dir }, encoding: 'utf8' });
  assert.equal(late.status, 1);
  assert.match(late.stdout, /compiling\n::error::DeepFilterNet isn't built \(it is still busy\)/);
});

test('the Android jobs get their tools and check the microphone bridge behind the other steps, and neither can go wrong unseen', t => {
  const android = job('android'), play = job('play');
  const step = name => android.split('name: ' + name + '\n')[1].split('\n      - ')[0].replace(/\n {6}#[^]*$/, '');
  const script = name => step(name).split('        run: |\n')[1].replace(/^ {10}/gm, '');
  const inOrder = (body, texts) => {
    const at = texts.map(text => body.indexOf(text));
    assert.ok(at[0] > 0, texts[0]);
    assert.deepEqual([...at].sort((a, b) => a - b), at);
  };
  const checking = ['Start checking the Android microphone bridge in the background', 'Verify the Android microphone bridge and fallbacks'];
  inOrder(android, ['uses: actions/checkout@', '- &android-tools-start\n', "name: Older release's app code", 'uses: actions/setup-java@', 'name: ' + checking[0],
    'uses: subosito/flutter-action@', 'name: DeepFilterNet for Android', 'name: ' + checking[1], 'name: Packages', '- &android-tools\n', 'flutter build apk']);
  inOrder(play, ['uses: actions/checkout@', '- *android-tools-start\n', "name: Live release's app code", 'name: Packages', '- *android-tools\n', 'flutter build appbundle']);
  // An older release's app code can be without the check: neither step then, never one of them.
  for (const name of checking) assert.match(step(name), /^        if: hashFiles\('app\/native\/test\/run_android_chain\.sh'\) != ''$/m);

  // All of it for real, with stand-ins for sdkmanager and the check that aren't done until told (or after 20 s).
  const [ndk, cmake] = workflow.match(/^  ANDROID_TOOLS: '(ndk;[\d.]+) (cmake;[\d.]+)'$/m).slice(1).map(tool => tool.replace(';', '/'));
  const waitForGo = 'for _ in {1..200}; do if [ -e "$RUNNER_TEMP/go" ]; then break; fi; sleep .1; done';
  const set = (behaviour, flutterNdk = ndk.slice(4)) => {
    const dir = mkdtempSync(join(tmpdir(), 'android-tools-'));
    t.after(() => rmSync(dir, { recursive: true, force: true }));
    const [app, sdk, bin, flutter] = ['app', 'sdk', 'sdk/cmdline-tools/latest/bin', 'flutter/packages/flutter_tools/gradle/src/main/kotlin'].map(name => {
      mkdirSync(join(dir, name), { recursive: true });
      return join(dir, name);
    });
    mkdirSync(join(sdk, 'ndk/27.3.13750724'), { recursive: true });
    writeFileSync(join(bin, 'sdkmanager'), `#!/bin/bash\necho "sdkmanager $*"; ${waitForGo}\ncd "$ANDROID_HOME"; mkdir -p ${ndk} ${cmake} .temp/PackageOperation01\n${behaviour}\n`, { mode: 0o755 });
    writeFileSync(join(flutter, 'FlutterExtension.kt'), `    val ndkVersion: String = "${flutterNdk}"\n`);
    const env = { ...process.env, RUNNER_TEMP: dir, ANDROID_HOME: sdk, ANDROID_TOOLS: `${ndk} ${cmake}`.replaceAll('/', ';'), FLUTTER_ROOT: join(dir, 'flutter') };
    const run = text => spawnSync('bash', ['-e', '-c', text], { cwd: app, env, encoding: 'utf8' });
    return { dir, sdk, app, run, there: name => existsSync(join(sdk, name)) };
  };
  const [startTools, waitTools] = ['Start installing the Android tools in the background', 'Android tools'].map(script);
  const install = `echo x | tee ${ndk}/package.xml ${cmake}/package.xml > /dev/null; rm -r .temp`;
  for (const { behaviour, left, warned, limit, flutterNdk } of [
    { behaviour: install, left: true },
    { behaviour: install, left: true, flutterNdk: '29.0.1', warned: /^::warning::This Flutter wants another NDK than [\d.]+: change ANDROID_TOOLS/m },
    // A download that failed, a licence that isn't accepted (sdkmanager ends with 0) and one that doesn't end: nothing
    // half done may be left, as Gradle stops at that instead of downloading it itself.
    { behaviour: 'exit 1', left: false, warned: /^::warning::The Android tools aren't installed \(1, no ndk;[\d.]+, no cmake;[\d.]+\)/m },
    { behaviour: `echo x > ${cmake}/package.xml`, left: false, warned: /^::warning::The Android tools aren't installed \(0, no ndk;[\d.]+\)/m },
    { behaviour: `while :; do mkdir -p ${ndk} .temp; echo x > ${ndk}/file; sleep .01; done`, limit: 1, left: false, warned: /^::warning::.*\(still busy, no ndk/m },
  ]) {
    const { dir, run, there } = set(behaviour, flutterNdk);
    const first = run(startTools);
    assert.equal(first.status, 0, first.stderr);
    assert.ok(!there(ndk) && !existsSync(join(dir, 'android-tools.exit')), 'the first step must not wait for the download');
    writeFileSync(join(dir, 'go'), '');
    const second = run(limit ? waitTools.replace(/s < 120/, 's < ' + limit) : oftener(waitTools));
    // Never a reason to stop: Gradle can do it.
    assert.equal(second.status, 0, second.stderr);
    assert.ok(second.stdout.startsWith(`sdkmanager --install ${ndk} ${cmake}\n`.replaceAll('/', ';')), second.stdout);
    if (warned) assert.match(second.stdout, warned);
    else assert.doesNotMatch(second.stdout, /::/);
    assert.deepEqual([ndk, cmake, '.temp', 'ndk/27.3.13750724'].map(there), [left, left, false, true]);
  }

  // The check, with a script that passes, fails, or never says how it went.
  const [startCheck, waitCheck] = checking.map(script);
  for (const [code, limit, expected] of [['exit 0', 0, 0], ['exit 134', 0, 134], ['sleep 3', 1, 1]]) {
    const { dir, app, run } = set('');
    mkdirSync(join(app, 'native/test'), { recursive: true });
    writeFileSync(join(app, 'native/test/run_android_chain.sh'), `echo checking; ${waitForGo}\n${code}\n`);
    assert.equal(run(startCheck).status, 0);
    assert.ok(!existsSync(join(dir, 'mic-check.exit')), 'the first step must not wait for the check');
    writeFileSync(join(dir, 'go'), '');
    const second = run(limit ? waitCheck.replace(/s < 300/, 's < ' + limit) : oftener(waitCheck));
    assert.equal(second.status, expected, second.stderr);
    assert.match(second.stdout, expected ? /^checking\n::error::The Android microphone bridge isn't right \(/ : /^checking\n$/);
  }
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

test('every server test file runs once, those a busy machine can upset one at a time', () => {
  const script = readFileSync('server/test/run.sh', 'utf8');
  assert.ok(job('server-tests').includes('run: npm ci && bash test/run.sh'));
  const runs = [...script.matchAll(/node --test --test-concurrency=(\d+) "([^"]+)"/g)]
    .map(([, atOnce, files]) => ({ atOnce, files: globSync(files, { cwd: 'server' }) }));
  assert.deepEqual(runs.map(run => run.atOnce), ['4', '1']);
  assert.deepEqual(runs.flatMap(run => run.files).sort(), globSync('test/*.test.mjs', { cwd: 'server' }).sort());
  // Every name set apart is a real file (a renamed one would go back among the others unseen).
  assert.equal(runs[1].files.length, script.match(/@\(([^)]+)\)/)[1].split('|').length);
});

test('a live release only has a database change that was checked', { skip: process.env.RELEASE !== 'true' }, () => {
  const file = readFileSync('server/db.mjs');
  const id = createHash('sha1').update(`blob ${file.length}\0`).update(file).digest('hex');
  assert.ok(id in JSON.parse(readFileSync('vps/reviewed-db.json', 'utf8')),
    `The live server would hold this release: check server/db.mjs and add ${id} to vps/reviewed-db.json (vps/README.md)`);
});

test('every app test file runs in exactly one of the parts', t => {
  const parts = [...job('app-tests').match(/matrix: \{ part: \[(.+)\] \}/)[1].matchAll(/'([^']+)'/g)].map(m => m[1]);
  assert.ok(parts.length > 1);
  assert.deepEqual(parts, parts.map((_, i) => `${i + 1}/${parts.length}`));
  assert.ok(job('app-tests').includes('run: bash native/test/core.sh ${{ matrix.part }}'));
  const list = part => spawnSync('node', ['.github/app-test-parts.mjs', part, 'app'], { encoding: 'utf8' });
  const given = parts.map(part => list(part).stdout.trim().split('\n'));
  assert.deepEqual(given.flat().sort(), globSync('test/**/*_test.dart', { cwd: 'app' }).sort());
  // About even, going by the times known: no part has more than a slow file extra.
  const seconds = appTestParts(parts.length).map(part => part.seconds);
  assert.ok(Math.max(...seconds) - Math.min(...seconds) < 20, seconds.join(' '));
  for (const wrong of ['', '0/4', '5/4', '4']) {
    assert.equal(list(wrong).status, 1);
    assert.equal(list(wrong).stdout, '');
  }
  // A new file needs nothing else to be run.
  const dir = mkdtempSync(join(tmpdir(), 'app-tests-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, 'test/more'), { recursive: true });
  for (const file of ['a_test.dart', 'b_test.dart', 'more/c_test.dart', 'bench.dart']) writeFileSync(join(dir, 'test', file), '');
  assert.deepEqual(appTestParts(2, dir).flatMap(part => part.files).sort(), ['test/a_test.dart', 'test/b_test.dart', 'test/more/c_test.dart']);
});

test('the app tests run in parts on GitHub and all of them without arguments', t => {
  const bin = mkdtempSync(join(tmpdir(), 'core-sh-'));
  t.after(() => rmSync(bin, { recursive: true, force: true }));
  // Stand-ins that write down how they were called, on a copy of the folders the script needs.
  const stub = (name, body) => writeFileSync(join(bin, name), '#!/bin/bash\n' + body, { mode: 0o755 });
  stub('flutter', 'echo "flutter $*"\n');
  stub('dart', 'echo "dart $*" >> "$CALLS"\n');
  stub('rustc', 'while [[ $# -gt 0 ]]; do [[ $1 == -o ]] && : > "$2"; shift; done\n');
  stub('node', `[[ $1 == *core.cjs ]] || exec '${process.execPath}' "$@"\n`);
  for (const dir of ['app/native/test', 'app/test', '.github']) mkdirSync(join(bin, 'repo', dir), { recursive: true });
  for (const file of ['app/native/test/core.sh', '.github/app-test-parts.mjs', '.github/flutter-test.sh']) copyFileSync(file, join(bin, 'repo', file));
  for (const file of globSync('test/*_test.dart', { cwd: 'app' })) writeFileSync(join(bin, 'repo/app', file), '');
  const run = (...args) => {
    const calls = join(bin, 'calls');
    writeFileSync(calls, '');
    const result = spawnSync('bash', [join(bin, 'repo/app/native/test/core.sh'), ...args],
      { encoding: 'utf8', env: { ...process.env, PATH: bin + ':' + process.env.PATH, CALLS: calls, GITHUB_EVENT_NAME: '' } });
    assert.equal(result.status, 0, result.stderr);
    const core = result.stdout.match(/DESTINOVA_CORE=(\S+)/)[1];
    return { core, dart: readFileSync(calls, 'utf8').includes('markdown_parity.dart'),
      flutter: result.stdout.replaceAll(core, 'CORE').match(/^flutter .+$/gm) };
  };
  const suite = 'flutter test --no-pub --dart-define=DESTINOVA_CORE=CORE';
  const memory = 'flutter test --no-pub --enable-vmservice -r expanded test/history_bench.dart';
  const all = run();
  assert.deepEqual(all.flutter, [suite, memory]);
  assert.ok(all.dart);
  const files = appTestParts(4).map(part => suite + ' ' + part.files.join(' '));
  const [first, second] = [run('1/4'), run('2/4')];
  assert.deepEqual(first.flutter, [files[0], memory]);
  assert.ok(first.dart);
  assert.deepEqual(second.flutter, [files[1]]);
  assert.ok(!second.dart);
  // The same address each time, so Flutter's compiled app can be used again.
  assert.deepEqual([first.core, second.core], [all.core, all.core]);
});

test('every job that keeps the Flutter SDK takes the unused Android engines out first, under the same name', () => {
  const check = readFileSync('.github/workflows/ios-check.yml', 'utf8');
  const key = file => file.match(/^  FLUTTER_SDK_KEY: ('[^']+')/m)[1];
  assert.equal(key(check), key(workflow));
  assert.match(key(workflow), /:os:.*:version:.*:arch:.*:hash:-small/);
  const trim = /^      - (\*small-sdk|&small-sdk\n        name: .+|name: Leave Android's engine copies out of the kept SDK.*)\n/;
  for (const [file, jobs] of [[workflow, 7], [check, 1]]) {
    const steps = file.split(/^      - (?=uses: subosito|&windows-flutter\n|\*windows-flutter\n)/m).slice(1);
    // The iPhone builds here don't keep it: on a Mac that takes longer than it saves. So there is nothing to take out.
    const without = steps.findIndex(step => /^uses: subosito.+\n(?: {8}.+\n)* {8}.*cache: false/.test(step));
    if (file === workflow) {
      const [step] = steps.splice(without, 1);
      assert.ok(job('ios').includes(step.split('\n      - ')[0]));
      assert.match(step, /^uses: .+\n {8}if: .+\n {8}with: \{ flutter-version: '\$\{\{ env\.FLUTTER_VERSION \}\}', cache: false \}\n/);
      assert.doesNotMatch(job('ios'), /FLUTTER_SDK_KEY|artifacts\/engine/);
    } else assert.equal(without, -1);
    assert.equal(steps.length, jobs);
    for (const step of steps) {
      const [, own, next] = step.match(/^(.+\n(?: {8}.+\n)*)([\s\S]*)$/);
      if (own !== '*windows-flutter\n') assert.match(own, /cache: true,?\s+cache-key: '\$\{\{ env\.FLUTTER_SDK_KEY \}\}'/);
      assert.match(next.replace(/^( {6}#.*\n)+/, ''), trim);
    }
    // Only the jars: the folders next to them hold the compilers for Android.
    for (const line of file.match(/^.*rm .*artifacts\/engine.*$/gm)) assert.match(line, /artifacts\/engine\/android-\*\/flutter\.jar$/);
  }
});

test('every Windows job keeps the SDK and the add-ons in the same folders, off the slow drive', () => {
  const windowsJobs = workflow.split(/\n(?=  [\w-]+:\n)/).filter(body => body.includes('runs-on: windows-latest') && body.includes('flutter'));
  assert.ok(windowsJobs.length >= 2);
  for (const body of windowsJobs) assert.match(body, /^      - [&*]windows-flutter$/m);
  const step = job('windows').split('- &windows-flutter\n')[1].split('\n      - ')[0];
  assert.ok(step.includes("cache-path: '${{ runner.temp }}/flutter-sdk'"));
  assert.ok(step.includes("pub-cache-path: '${{ runner.temp }}/pub-cache'"));
  // The C++ build remembers those folders: nothing from before they moved may come back.
  for (const name of workflow.match(/windows-build-.*/g)) assert.ok(name.startsWith('windows-build-v2-'), name);
});

test('the Store package takes the kept C++ build, but nothing of the app it was kept from', () => {
  const kept = body => body.match(/^ {10}path: app\/build\/windows\n(?: {10}#.*\n)*( {10}key: windows-build-.+\n {10}restore-keys: .+\n)/m)[1];
  const store = job('store');
  assert.equal(kept(store), kept(job('windows')));
  const [before, after] = store.split('path: app/build/windows\n');
  assert.ok(before.endsWith('      - uses: actions/cache/restore@v4\n        with:\n          '));
  assert.match(after.split('run: flutter build windows')[0], /\$dir = 'build\\windows\\x64\\runner\\Release'\n +if \(Test-Path \$dir\) \{ Remove-Item -Recurse -Force \$dir \}\n/);
});

test('the iPhone signing tools install behind the other steps, and signing waits for them or fails with them', t => {
  const ios = job('ios');
  const step = name => ios.split('      - name: ' + name + '\n')[1].split('\n      - ')[0];
  const script = name => step(name).split('        run: |\n')[1].replace(/\n {6}#[^]*$/, '').replace(/^ {10}/gm, '');
  const [start, wait] = ['Start installing the App Store tools in the background', 'Install App Store tools'];
  const order = ['name: Newest Xcode', 'uses: actions/setup-python@', 'name: ' + start, 'id: ios-native', 'name: ' + wait, 'name: Get App Store signing files'];
  assert.deepEqual(order.map(name => ios.indexOf(name)).sort((a, b) => a - b), order.map(name => ios.indexOf(name)));
  for (const name of [start, wait]) assert.match(step(name), /^ +if: \$\{\{ steps\.claim\.outputs\.won == 'true' && \(env\.ASC_KEY_ID != ''\) \}\}$/m);
  // Both for real, with a pip that isn't done until told (or after 20 s) and then works or not.
  for (const code of [0, 3]) {
    const dir = mkdtempSync(join(tmpdir(), 'ios-tools-'));
    t.after(() => rmSync(dir, { recursive: true, force: true }));
    const [home, bin, work] = ['home', 'bin', 'app'].map(name => { mkdirSync(join(dir, name)); return join(dir, name); });
    const pip = `#!/bin/bash\necho "pip $*"; for _ in {1..200}; do if [ -e "$RUNNER_TEMP/go" ]; then break; fi; sleep .1; done; exit ${code}\n`;
    writeFileSync(join(bin, 'python3'), `#!/bin/bash\nmkdir -p "$3/bin"; cat > "$3/bin/python" <<'PIP'\n${pip}PIP\nchmod +x "$3/bin/python"\n`, { mode: 0o755 });
    const env = { ...process.env, HOME: home, PATH: bin + ':' + process.env.PATH, RUNNER_TEMP: dir, GITHUB_PATH: join(dir, 'path') };
    writeFileSync(env.GITHUB_PATH, '');
    const run = text => spawnSync('bash', ['-e', '-c', text], { cwd: work, env, encoding: 'utf8' });
    const first = run(script(start));
    assert.equal(first.status, 0, first.stderr);
    assert.ok(!existsSync(join(dir, 'ios-tools.exit')), 'the first step must not wait for pip');
    writeFileSync(join(dir, 'go'), '');
    const second = run(script(wait));
    assert.equal(second.status, code, second.stderr);
    assert.match(second.stdout, /pip -m pip install .*-r \.\.\/\.github\/ios-requirements\.txt/);
    assert.equal(readFileSync(env.GITHUB_PATH, 'utf8'), code ? '' : join(home, 'codemagic/bin') + '\n');
  }
});

test('an iPhone build looks for a free Mac again until one took it, but never keeps the next release waiting', t => {
  const rounds = ['ios', 'ios-2', 'ios-3', 'ios-4'], checks = ['ios-retry-2', 'ios-retry-3', 'ios-retry-4'];
  const search = result => ran(result).filter(name => name.startsWith('ios'));
  const none = Object.fromEntries(rounds.map(name => [name, 'cancelled'])); // how GitHub ends a job that got no Mac
  // How far the search goes: the round in which a Mac takes the build (5: none does), and how that round ends.
  const looking = (inputs, round, end, more = {}) => search(runOf('workflow_dispatch', inputs, { ...more,
    ends: { ...none, ...(round < 5 && { [rounds[round - 1]]: end }), ...more.ends },
    outputs: Object.fromEntries(checks.map((name, i) => [name, { needed: String(round > i + 1) }])) }));
  for (const inputs of [{ phone_check: true }, { ios: true }, { ios: true, ios_live: true }]) {
    assert.deepEqual(looking(inputs, 5), ['ios', 'ios-retry-2', 'ios-2', 'ios-retry-3', 'ios-3', 'ios-retry-4', 'ios-4']);
    assert.deepEqual(looking(inputs, 1, 'success'), ['ios']);
    // The other three Macs never came: that round counts as cancelled although the app is built. Or its build failed.
    for (const end of ['cancelled', 'failure']) {
      assert.deepEqual(looking(inputs, 1, end), ['ios', 'ios-retry-2']);
      assert.deepEqual(looking(inputs, 3, end), ['ios', 'ios-retry-2', 'ios-2', 'ios-retry-3', 'ios-3', 'ios-retry-4']);
    }
    assert.deepEqual(looking(inputs, 2, 'success'), ['ios', 'ios-retry-2', 'ios-2']);
    // Stopped by hand, or with a paid Mac to turn to: no further round.
    assert.deepEqual(looking(inputs, 5, null, { cancelled: true }).filter(name => name !== 'ios-fallback'), []);
    const paid = looking(inputs, 5, null, { vars: { IOS_PAID_MAC: 'macos-latest-xlarge' } });
    assert.deepEqual(paid, inputs.ios ? ['ios', 'ios-fallback'] : ['ios']);
  }
  // Releases wait for each other, whatever they're for: one that looks for a Mac ends when it always did, and a run of
  // its own, which nothing waits for, looks on.
  assert.match(workflow, /^  group: \$\{\{ github\.event_name == 'workflow_dispatch' && \(inputs\.release && 'release' \|\| format\('dispatch-\{0\}', github\.run_id\)\)/m);
  for (const more of [{}, { apps: true }, { same_version: true }, { apps: true, windows: false, same_version: true }]) {
    const release = { release: true, ios: true, ...more };
    assert.deepEqual(looking(release, 5), ['ios', 'ios-own-run']);
    assert.deepEqual(looking(release, 1, 'success'), ['ios']);
    assert.deepEqual(looking(release, 5, null, { vars: { IOS_PAID_MAC: 'macos-latest-xlarge' } }), ['ios', 'ios-fallback']);
    // Not for a release that didn't go out.
    for (const job of ['app-tests', 'deploy-site', ...more.apps ? ['android', 'deploy-apps'] : [], ...more.same_version ? [] : ['tag-release']]) {
      assert.deepEqual(looking(release, 5, null, { ends: { [job]: 'failure' } }), ['ios'], job);
    }
  }
  assert.deepEqual(ran(runOf('workflow_dispatch', { ios: true, ios_live: true, ios_release: '1.0.5 ' + 'a'.repeat(40) })), ['phone-policy', 'ios']);
  // Nothing of it in runs without the iPhone.
  for (const [event, inputs] of [['push'], ['pull_request'], ['workflow_dispatch', { release: true, apps: true }], ['workflow_dispatch', { store: true, play: true }]]) {
    assert.deepEqual(search(runOf(event, inputs)), []);
  }
  // The check itself, with a gh that knows the claim tag or doesn't.
  const dir = mkdtempSync(join(tmpdir(), 'ios-retry-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'gh'), '#!/bin/bash\n[[ $* == "api repos/me/app/git/ref/tags/ios-claim/77-2" && $CLAIMED == yes ]]\n', { mode: 0o755 });
  const script = jobs['ios-retry-2'].split('        run: |\n')[1].split(/\n(?! {10}|$)/)[0].replace(/^ {10}/gm, '');
  for (const [claimed, needed] of [['yes', 'false'], ['no', 'true']]) {
    const output = join(dir, claimed);
    const run = spawnSync('bash', ['-e', '-c', script], { encoding: 'utf8', env: { ...process.env, PATH: dir + ':' + process.env.PATH,
      CLAIMED: claimed, GITHUB_OUTPUT: output, GITHUB_REPOSITORY: 'me/app', GITHUB_RUN_ID: '77', GITHUB_RUN_ATTEMPT: '2' } });
    assert.equal(run.status, 0, run.stderr);
    assert.equal(readFileSync(output, 'utf8'), `needed=${needed}\n`);
  }
  for (const name of checks) assert.match(jobs[name], /^    permissions: \{ contents: read \}$/m);
  for (const name of checks.slice(1)) assert.match(jobs[name], /^    steps: \*ios-retry-steps$/m);
});

test('the iPhone compile check waits for one Mac at a time, and only looks again when none came', () => {
  const check = readFileSync('.github/workflows/ios-check.yml', 'utf8'), all = jobsOf(check);
  const names = Object.keys(all);
  assert.deepEqual(names, ['ios', 'ios-2', 'ios-3', 'ios-4']);
  assert.match(check, /^concurrency: \{ group: ios-check, cancel-in-progress: true \}$/m);
  const macs = names.map(name => all[name].match(/^    runs-on: (macos-[\w-]+)/m)[1]);
  names.forEach((name, i) => {
    assert.doesNotMatch(all[name], /matrix/);
    if (i) assert.ok(macs[i] !== macs[i - 1] && all[name].includes('\n    needs: ' + names[i - 1] + '\n') && all[name].includes('\n    steps: *steps'));
  });
  // A job that got no Mac ends without an output; one that ran always has it, however it ended.
  const search = (lasts, end, cancelled) => ran(runOf('push', {}, { all, cancelled,
    ends: Object.fromEntries(names.map((name, i) => [name, i === lasts ? end : 'cancelled'])),
    outputs: { [names[lasts]]: { started: 'success' } } }));
  assert.deepEqual(search(9), names);
  for (const end of ['success', 'failure', 'cancelled']) for (const i of [0, 1, 2, 3]) assert.deepEqual(search(i, end), names.slice(0, i + 1));
  assert.deepEqual(search(9, null, true), []);
  // A private repository pays for Macs: only when started by hand.
  assert.deepEqual(ran(runOf('push', {}, { all, isPrivate: true })), []);
  assert.deepEqual(ran(runOf('workflow_dispatch', {}, { all, isPrivate: true })), ['ios']);
});

test('a release hands its iPhone app on with its own version and commit, and that run builds exactly those', t => {
  const dir = mkdtempSync(join(tmpdir(), 'ios-own-run-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const script = (name, step) => jobs[name].split('      - name: ' + step + '\n')[1].split('        run: |\n')[1].split(/\n(?! {10}|$)/)[0].replace(/^ {10}/gm, '');
  // GitHub with four commits on main: release 1.0.5, a release that kept that version, release 1.0.10 and a later one.
  const git = (...args) => {
    const run = spawnSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@t', ...args], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    return run.stdout.trim();
  };
  const origin = join(dir, 'origin'), clone = join(dir, 'clone');
  git('init', '-q', '-b', 'main', origin);
  git('-C', origin, 'config', 'uploadpack.allowReachableSHA1InWant', 'true');
  mkdirSync(join(origin, 'app'));
  const commits = ['1.0.5', 'kept', '1.0.10', 'later'].map(name => {
    for (const file of ['app/main.dart', 'notes.md']) writeFileSync(join(origin, file), name);
    if (name === 'kept') writeFileSync(join(origin, 'app/only-kept.dart'), ''); else rmSync(join(origin, 'app/only-kept.dart'), { force: true });
    git('-C', origin, 'add', '-A');
    git('-C', origin, 'commit', '-q', '-m', name);
    if (/^1/.test(name)) git('-C', origin, 'tag', 'v' + name);
    return git('-C', origin, 'rev-parse', 'HEAD');
  });
  // gh as far as the script uses it: the claim tag, the release tags so far and starting a run, which is written down.
  writeFileSync(join(dir, 'gh'), `#!/bin/bash
case "$*" in
  *matching-refs/tags/ios-claim/77-1*) printf '%s\\n' $CLAIMS; exit "$ASKED" ;;
  *matching-refs*) printf 'refs/tags/v0.1.41 ${'b'.repeat(40)}\\nrefs/tags/v1.0.9-old ${'b'.repeat(40)}\\n'; git -C '${origin}' for-each-ref --format='%(refname) %(objectname)' refs/tags | head -n "$TAGS" ;;
  *dispatches*) printf '%s\\n' "$@" > "$CALLS"; exit "$REFUSED" ;;
esac
`, { mode: 0o755 });
  const handOn = (sha, more = {}) => {
    const calls = join(dir, 'calls'), summary = join(dir, 'summary');
    for (const file of [calls, summary]) writeFileSync(file, '');
    const run = spawnSync('bash', ['-c', script('ios-own-run', 'Start a run for the iPhone app only')], { encoding: 'utf8', env: { ...process.env,
      PATH: dir + ':' + process.env.PATH, CALLS: calls, CLAIMS: 'refs/tags/ios-claim/77-11', ASKED: '0', REFUSED: '0', TAGS: '9', SAME_VERSION: 'false', GITHUB_SHA: sha, GITHUB_REPOSITORY: 'me/app',
      GITHUB_RUN_ID: '77', GITHUB_RUN_ATTEMPT: '1', GITHUB_SERVER_URL: 'https://github.com', GITHUB_STEP_SUMMARY: summary, INTEL_MAC: 'false', SWIFT_PACKAGES: 'false',
      APPLE_VERSION: '', ...more } });
    return { status: run.status, inputs: Object.fromEntries([...readFileSync(calls, 'utf8').matchAll(/^inputs\[(\w+)\]=(.*)$/gm)].map(([, name, value]) => [name, value])),
      started: readFileSync(calls, 'utf8').includes('repos/me/app/actions/workflows/build.yml/dispatches'), summary: readFileSync(summary, 'utf8') };
  };
  assert.deepEqual(handOn(commits[2]).inputs, { ios: 'true', ios_live: 'true', ios_release: '1.0.10 ' + commits[2], ios_apple_version: '', intel_mac: 'false', swift_packages: 'false' });
  assert.equal(handOn(commits[3], { SAME_VERSION: 'true' }).inputs.ios_release, '1.0.10 ' + commits[3]);
  assert.match(handOn(commits[2], { APPLE_VERSION: '1.0.2' }).summary, /iPhone app of 1\.0\.10\. /);
  // Every input it fills in is one there is, and the run it starts takes them.
  for (const name of Object.keys(handOn(commits[2]).inputs)) assert.ok(name in defaults, name);
  assert.deepEqual(handOn(commits[2], { CLAIMS: 'refs/tags/ios-claim/77-1' }), { status: 0, inputs: {}, started: false, summary: '' });
  for (const wrong of [handOn(commits[3]), handOn(commits[2], { TAGS: '0' }), handOn(commits[2], { ASKED: '1' })]) assert.ok(wrong.status !== 0 && !wrong.started);
  const refused = handOn(commits[2], { REFUSED: '1' });
  assert.ok(refused.status !== 0 && refused.summary === '');
  // The run it starts, on main as it is by then.
  const take = release => {
    rmSync(clone, { recursive: true, force: true });
    git('clone', '-q', '--depth', '1', 'file://' + origin, clone);
    const env = join(dir, 'env');
    writeFileSync(env, '');
    const run = spawnSync('bash', ['-c', script('ios', "Live release's app code")], { cwd: clone, encoding: 'utf8', env: { ...process.env, OF_RELEASE: release, FROM_MAIN: '', GITHUB_ENV: env } });
    return { status: run.status, env: readFileSync(env, 'utf8') };
  };
  assert.deepEqual(take('1.0.5 ' + commits[1]), { status: 0, env: 'LIVE_TAG=v1.0.5\n' });
  assert.equal(git('-C', clone, 'rev-parse', 'HEAD'), commits[1]);
  assert.equal(git('-C', clone, 'status', '--porcelain'), '');
  assert.equal(readFileSync(join(clone, 'app/main.dart'), 'utf8') + existsSync(join(clone, 'app/only-kept.dart')), 'kepttrue');
  for (const wrong of ['1.0.5', '1.0.5 main', 'x ' + commits[1], '1.0.5 ' + 'c'.repeat(40)]) assert.notEqual(take(wrong).status, 0, wrong);
});

test('a build that comes out after a newer one takes nothing away from its update post', t => {
  const dir = mkdtempSync(join(tmpdir(), 'update-build-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const [out, notes] = ['update-builds.json', 'notes.md'].map(name => join(dir, name));
  const record = (platform, version, build) => {
    writeFileSync(notes, `<!-- id: ${version} -->\n## Added\n- ${version}\n`);
    const run = spawnSync('node', ['.github/update-build.mjs', out, platform, version, notes], { encoding: 'utf8', env: { ...process.env, UPDATE_BUILD: '', GITHUB_RUN_NUMBER: String(build), HOLD_UPDATE: '1' } });
    assert.equal(run.status, 0, run.stderr);
    return readFileSync(out, 'utf8');
  };
  const versions = () => Object.values(JSON.parse(readFileSync(out, 'utf8'))).map(entry => entry.version);
  record('web', '1.0.6', 2402);
  const newest = record('ios', '1.0.6', 2402);
  // Unchanged to the letter: the iPhone build then has nothing to put on the deploy branch.
  assert.equal(record('ios', '1.0.5', 2401), newest);
  assert.deepEqual(versions(), ['1.0.6', '1.0.6']);
  // The next build, another platform's older one, and the website, which has no build number.
  record('ios', '1.0.7', 2403);
  record('windows', '1.0.5', 2401);
  record('web', '1.0.5', 2401);
  assert.deepEqual(versions(), ['1.0.5', '1.0.7', '1.0.5']);
});

test('publishing the apps skips git compression in its own clone only, and still checks the split installer', () => {
  const apps = job('deploy-apps');
  const clone = apps.indexOf('clone -q --depth 1 -b "$DEPLOY_BRANCH" "$repo" out');
  const settings = apps.indexOf('git -C out config core.compression 0\n            git -C out config core.bigFileThreshold 1m\n');
  assert.ok(clone > 0 && settings > clone && settings < apps.indexOf('git add -A'));
  assert.doesNotMatch(workflow, /config --global core\.|-c core\.(compression|bigFileThreshold)/);
  assert.equal(workflow.split('core.compression').length, 2);
  assert.match(apps, /split -b 80M -d -a 3 DestinovaSetup\.exe DestinovaSetup\.exe\.part\n +cat DestinovaSetup\.exe\.part\?\?\? \| cmp - DestinovaSetup\.exe\n/);
});

test('the Windows account check runs next to the build, and nothing is published without it', () => {
  const [windows, check, apps] = ['windows', 'windows-account-check', 'deploy-apps'].map(job);
  const when = body => body.split('    runs-on:')[0].split('    needs:')[1];
  assert.ok(when(windows).includes('needs.changes.outputs.app'));
  assert.equal(when(check).trimEnd(), when(windows).trimEnd());
  assert.match(check, /if: hashFiles\('app\/test\/account_client_io_test\.dart'\) != ''\n +run: flutter test test\/account_client_io_test\.dart test\/account_connection_test\.dart/);
  assert.doesNotMatch(check, /continue-on-error/);
  assert.ok(check.includes('- *windows-app-code\n'));
  assert.ok(!windows.includes('flutter test'));
  // The scripts that patch the add-ons read where they are from what this first one's pub get writes.
  assert.match(readFileSync('.github/use-webrtc-h264.ps1', 'utf8').split('package_config.json')[0], /^flutter pub get$/m);
  assert.match(apps, /^    needs: \[.*windows-account-check.*\]$/m);
  // Tried for every result: it goes out only with a passed check, or without a Windows app.
  const condition = apps.split('    if: >-\n')[1].split('    needs:')[0].replace(/\.([\w-]+)/g, '["$1"]');
  const publishes = new Function('needs', 'inputs', 'github', 'always', 'return ' + condition.trim());
  const run = (event_name, windowsInput, results) => Boolean(publishes(
    Object.fromEntries(['deploy-site', 'android', 'windows', 'windows-account-check'].map((name, i) => [name, { result: results[i] }])),
    event_name === 'push' ? {} : { apps: true, windows: windowsInput, android: results[1] !== 'skipped' },
    { event_name, ref: 'refs/heads/main' }, () => true));
  const [ok, no, skip] = ['success', 'failure', 'skipped'];
  assert.ok(run('push', null, [ok, skip, ok, ok]));
  assert.ok(run('workflow_dispatch', true, [ok, ok, ok, ok]));
  assert.ok(run('workflow_dispatch', false, [ok, ok, skip, skip]));
  for (const bad of [no, 'cancelled']) {
    assert.ok(!run('push', null, [ok, skip, ok, bad]));
    assert.ok(!run('workflow_dispatch', true, [ok, ok, ok, bad]));
  }
  assert.ok(!run('workflow_dispatch', true, [ok, ok, ok, skip]));
  assert.ok(!run('push', null, [ok, skip, no, ok]));
});

test('phone packages come without LiveKit\'s native data-stream library, and a build with it is refused', t => {
  assert.match(readFileSync('app/pubspec.yaml', 'utf8'), /dependency_overrides:\s+livekit_ffi:\s+path: packages\/livekit_ffi\s/);
  // An older release's build still brings its own patch script.
  for (const name of ['android', 'play']) {
    assert.match(job(name), /flutter pub get\s+if \[ -f android\/livekit_arm.py \]; then python3 android\/livekit_arm.py; fi/);
    assert.match(job(name), /if: hashFiles\('app\/android\/verify_livekit_arm.py'\) != ''/);
  }
  const dir = mkdtempSync(join(tmpdir(), 'phone-package-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const check = (name, files) => {
    const path = join(dir, name);
    const made = spawnSync('python3', ['-c', 'import json, sys, zipfile\n'
      + 'with zipfile.ZipFile(sys.argv[1], "w") as z:\n  for name, text in json.loads(sys.argv[2]).items(): z.writestr(name, text)',
      path, JSON.stringify(files)], { encoding: 'utf8' });
    assert.equal(made.status, 0, made.stderr);
    return spawnSync('python3', ['app/android/verify_livekit_arm.py', path], { encoding: 'utf8' });
  };
  for (const [name, prefix] of [['app.apk', ''], ['app.aab', 'base/']]) {
    const code = { [prefix + 'lib/armeabi-v7a/libapp.so']: 'dart', [prefix + 'lib/arm64-v8a/libapp.so']: 'dart' };
    const good = check(name, code);
    assert.equal(good.status, 0, good.stderr);
    const library = check(name, { ...code, [prefix + 'lib/arm64-v8a/liblivekit_ffi.so']: 'elf' });
    assert.notEqual(library.status, 0);
    assert.match(library.stderr, /Unexpected LiveKit library: .*arm64-v8a\/liblivekit_ffi.so/);
    const bindings = check(name, { ...code, [prefix + 'lib/arm64-v8a/libapp.so']: 'x uniffi_livekit_ffi_fn y' });
    assert.notEqual(bindings.status, 0);
    assert.match(bindings.stderr, /bindings in arm64-v8a/);
    assert.notEqual(check(name, {}).status, 0);
  }
});

test('every Android app is built with the flutter_webrtc fixes, and never half of one', t => {
  for (const name of ['android', 'play']) {
    const steps = job(name);
    const packages = steps.indexOf('flutter pub get\n');
    const patch = steps.indexOf('if [ -f android/patch_webrtc.py ]; then python3 android/patch_webrtc.py\n');
    const undo = steps.indexOf('else git show "$GITHUB_SHA:app/android/patch_webrtc.py" | python3 - --undo; fi\n');
    const build = steps.search(/flutter build (apk|appbundle)/);
    assert.ok(packages > 0 && packages < patch && patch < undo && undo < build, name);
  }
  const dir = mkdtempSync(join(tmpdir(), 'webrtc-android-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const java = join(dir, 'web rtc/android/src/main/java/com/cloudwebrtc/webrtc'); // the space: its address has %20
  for (const path of [java, join(dir, 'app/.dart_tool'), join(dir, 'app/android')]) mkdirSync(path, { recursive: true });
  writeFileSync(join(dir, 'app/.dart_tool/package_config.json'),
    JSON.stringify({ packages: [{ name: 'other', rootUri: '../' }, { name: 'flutter_webrtc', rootUri: `file://${dir}/web%20rtc` }] }));
  const script = readFileSync('app/android/patch_webrtc.py', 'utf8');
  // As the workflow runs it, or from an older release's app (`git show ... | python3 -`).
  const run = (...args) => spawnSync('python3', ['-', ...args], { cwd: join(dir, 'app'), encoding: 'utf8', input: script });
  // The parts of flutter_webrtc 1.7.0's files that the fixes go by.
  const plugin = {
    'GetUserMediaImpl.java': `
        String trackId = stateProvider.getNextTrackUUID();
        mVideoCapturers.put(trackId, info);

        displayTrack = pcFactory.createVideoTrack(trackId, videoSource);

        videoCapturer.startCapture(targetWidth, targetHeight, targetFps);

        cameraEventsHandler.waitForCameraOpen();

        result.success(successResult.toMap());
    }

    private void getUserMedia() {
        result.success(successResult.toMap());
    }

    private boolean isFacing = true;

        String trackId = stateProvider.getNextTrackUUID();
        mVideoCapturers.put(trackId, info);
        mSurfaceTextureHelpers.put(trackId, surfaceTextureHelper);

    void removeVideoCapturer(String id) {
        VideoCapturerInfoEx info = mVideoCapturers.get(id);
        if (info == null) return;
    }
`,
    'CameraEventsHandler.java': `
    private CameraState state = CameraState.NEW;

    public void waitForCameraOpen() {
    }

    public void waitForCameraClosed() {
        Log.d(TAG, "CameraEventsHandler.waitForCameraClosed");
        while (state != CameraState.CLOSED && state != CameraState.ERROR) {

    public void onCameraError(String errorDescription) {
        state = CameraState.ERROR;
    }

    public void onCameraDisconnected() {
        state = CameraState.DISCONNECTED;
    }
`,
    'StateProvider.java': `
  boolean putLocalStream(String streamId, MediaStream stream);

  boolean putLocalTrack(String trackId, LocalTrack track);
`,
    'MethodCallHandlerImpl.java': `
        String trackId = call.argument("trackId");
        trackDispose(trackId);
        result.success(null);
        break;

  public void trackDispose(final String trackId) {
    LocalTrack track;
    synchronized (localTracks) {
      track = localTracks.get(trackId);
    }
    if (track == null) {
      Log.d(TAG, "trackDispose() track is null");
      return;
    }
    removeTrackForRendererById(trackId);
    track.setEnabled(false);
    if (track instanceof LocalVideoTrack) {
      getUserMediaImpl.removeVideoCapturer(trackId);
    }
    synchronized (localTracks) {
      localTracks.remove(trackId);
    }
  }
`,
  };
  const put = files => { for (const [name, text] of Object.entries(files)) writeFileSync(join(java, name), text); };
  const now = () => Object.fromEntries(Object.keys(plugin).map(name => [name, readFileSync(join(java, name), 'utf8')]));
  put(plugin);
  const first = run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const fixed = now();
  for (const name of Object.keys(plugin)) assert.notEqual(fixed[name], plugin[name], name);
  assert.match(fixed['GetUserMediaImpl.java'],
    /mVideoCapturers.put\(trackId, info\);\n        mSurfaceTextureHelpers.put\(trackId, surfaceTextureHelper\);\n\n        displayTrack = /);
  // A camera closes on a thread of its own, and the app hears it once.
  assert.match(fixed['GetUserMediaImpl.java'], /void removeVideoCapturer\(String id, Runnable closed\) \{/);
  assert.match(fixed['MethodCallHandlerImpl.java'], /trackDispose\(trackId, \(\) -> result.success\(null\)\);\n        break;/);
  assert.doesNotMatch(fixed['GetUserMediaImpl.java'], /waitForCameraOpen/);
  // And that it's on with the first picture, or that there is none.
  assert.match(fixed['GetUserMediaImpl.java'], /if \(camera.hasPicture\(\)\) \{\n +result.success\(successResult.toMap\(\)\);/);
  // Not that there is none while the library tries again: it closes the camera in between.
  assert.equal(fixed['CameraEventsHandler.java'].match(/state = CameraState.(ERROR|DISCONNECTED);\n +failed = true;/g).length, 2);
  assert.match(fixed['CameraEventsHandler.java'], /hasFailed\(\) \{\n +return failed;/);
  // What the app's own words for it go by (_cameraProblem in voice.dart).
  assert.match(fixed['GetUserMediaImpl.java'], /resultError\("getUserMedia", "The camera could not start", result\);/);
  // The package cache may still hold the last build's files.
  assert.equal(run().status, 0);
  assert.deepEqual(now(), fixed);
  // As after a fix was taken out again.
  const without = spawnSync('python3', ['-'], { cwd: join(dir, 'app'), encoding: 'utf8', input: script.replace(/^FIXES = .*$/m, 'FIXES = {}') });
  assert.equal(without.status, 0, without.stdout + without.stderr);
  assert.deepEqual(now(), plugin);
  assert.equal(run().status, 0);
  assert.deepEqual(now(), fixed);
  // An older release's app gets the plugin as it came, also when it never had the fixes.
  for (let i = 0; i < 2; i++) {
    assert.equal(run('--undo').status, 0);
    assert.deepEqual(now(), plugin);
  }
  // A new flutter_webrtc with other code stops the build, and nothing of it is changed.
  for (const name of Object.keys(plugin)) {
    for (const changed of ['', plugin[name] + plugin[name]]) {
      rmSync(java, { recursive: true });
      mkdirSync(java, { recursive: true });
      const files = { ...plugin, [name]: changed };
      put(files);
      const stopped = run();
      assert.notEqual(stopped.status, 0, name);
      assert.match(stopped.stdout, /::error::.*not once/);
      assert.deepEqual(now(), files);
    }
  }
});

test('iPhone screen frames are decoded the lighter way only where the Mac found the same picture', t => {
  const dir = mkdtempSync(join(tmpdir(), 'frame-reader-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  // Runs the real script as on a Mac, with stand-ins for the compiler (it makes the two checks) and the plugin.
  const bin = join(dir, 'bin');
  const root = join(dir, 'webrtc');
  const reader = join(root, 'ios/flutter_webrtc/Sources/flutter_webrtc/Broadcast/FlutterSocketConnectionFrameReader.m');
  for (const path of [bin, join(dir, 'app/ios'), join(dir, 'app/.dart_tool'), join(reader, '..')]) mkdirSync(path, { recursive: true });
  cpSync('app/ios/BroadcastSupport', join(dir, 'app/ios/BroadcastSupport'), { recursive: true });
  writeFileSync(join(dir, 'app/.dart_tool/package_config.json'),
    JSON.stringify({ packages: [{ name: 'flutter_webrtc', rootUri: 'file://' + root }] }));
  writeFileSync(join(bin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
  writeFileSync(join(bin, 'xcrun'), '#!/bin/bash\nout="${@: -1}"\ncode=0\n[[ "$out" == */image-test ]] && code=$IMAGE_TEST\n'
    + '[ "$code" = compile ] && exit 1\nprintf "#!/bin/sh\\nexit $code\\n" > "$out"; chmod +x "$out"\n', { mode: 0o755 });
  // The parts of flutter_webrtc 1.7.0's file that the patch goes by.
  const original = `#import <ReplayKit/ReplayKit.h>
#import "FlutterSocketConnectionFrameReader.h"
@interface Message : NSObject
@property(nonatomic, copy, nullable) void (^didComplete)(BOOL succes, Message* message);
@end
@interface FlutterSocketConnectionFrameReader () <NSStreamDelegate>
@end
@implementation FlutterSocketConnectionFrameReader {
  NSInteger _readLength;
}
- (instancetype)initWithDelegate:(__weak id<RTCVideoCapturerDelegate>)delegate {
}
- (void)readBytesFromStream:(NSInputStream*)stream {
  uint8_t buffer[_readLength];
}
- (void)didCaptureVideoFrame:(CVPixelBufferRef)pixelBuffer
  RTCVideoFrame* videoFrame = [[RTCVideoFrame alloc] initWithBuffer:[rtcPixelBuffer toI420]
}
@end
`;
  const patch = imageTest => {
    const run = spawnSync('bash', [resolve('.github/ios-webrtc-detach-fix.sh')], {
      cwd: join(dir, 'app'), encoding: 'utf8', env: { ...process.env, PATH: bin + ':' + process.env.PATH, IMAGE_TEST: imageTest },
    });
    return { run, warned: run.stdout.includes('::warning::iPhone screen sharing'), source: readFileSync(reader, 'utf8') };
  };
  writeFileSync(reader, original);
  const good = patch('0');
  assert.equal(good.run.status, 0, good.run.stderr);
  assert.equal(good.warned, false);
  assert.match(good.source, /kLightScreenFrames = YES;/);
  assert.equal(patch('0').source, good.source);
  // The package cache may still hold the last build's file.
  for (const result of ['1', 'compile']) {
    const usual = patch(result);
    assert.equal(usual.run.status, 0, usual.run.stderr);
    assert.equal(usual.warned, true);
    assert.equal(usual.source, good.source.replace('kLightScreenFrames = YES;', 'kLightScreenFrames = NO;'));
  }
  // A new flutter_webrtc whose reader works differently stops the build.
  for (const changed of [original.replace('[rtcPixelBuffer toI420]', 'rtcPixelBuffer'),
    original.replace('@implementation FlutterSocketConnectionFrameReader {', '@implementation FlutterSocketConnectionFrameReader')]) {
    writeFileSync(reader, changed);
    const review = patch('0');
    assert.notEqual(review.run.status, 0);
    assert.equal(review.source, changed);
  }
});

test('the phones\' photo picker gives a GIF as it is, unless the add-on\'s code has changed', t => {
  const dir = mkdtempSync(join(tmpdir(), 'picked gif-'));
  t.after(() => rmSync(dir, { recursive: true }));
  const addOns = {
    ios: {
      name: 'image_picker_ios', file: 'ios/image_picker_ios/Sources/image_picker_ios/ImagePickerPhotoAssetUtil.swift',
      code: `    if type == .gif, let originalImageData {
      let gifInfo = ImagePickerImageUtil.scaledGIFImage(
        originalImageData, maxWidth: maxWidth, maxHeight: maxHeight)
      return saveImage(withMetaData: metaData, gifInfo: gifInfo, suffix: suffix)
    } else {
      return saveImage(
`,
      patched: `    if type == .gif, let originalImageData {
      return createFile(originalImageData, atPath: temporaryFilePath(suffix))
    } else {
      return saveImage(
`,
    },
    android: {
      name: 'image_picker_android', file: 'android/src/main/java/io/flutter/plugins/imagepicker/ImageResizer.java',
      code: `    boolean shouldScale = maxWidth != null || maxHeight != null || imageQuality < 100;
    if (!shouldScale) {
      return imagePath;
`,
      patched: `    byte[] start = new byte[21];
    try (java.io.FileInputStream file = new java.io.FileInputStream(imagePath)) {
      file.read(start);
    } catch (IOException e) {
      // Made smaller, then.
    }
    String kind = new String(start, java.nio.charset.StandardCharsets.ISO_8859_1);
    // An extended WebP says in its flags whether it moves.
    boolean moves = kind.startsWith("GIF8") || kind.startsWith("WEBPVP8X", 8) && (start[20] & 2) != 0;
    boolean shouldScale = !moves && (maxWidth != null || maxHeight != null || imageQuality < 100);
    if (!shouldScale) {
      return imagePath;
`,
      // As the script made it when it was only for GIFs.
      earlier: `    BitmapFactory.Options kind = new BitmapFactory.Options();
    kind.inJustDecodeBounds = true;
    decodeFile(imagePath, kind);
    boolean shouldScale =
        !"image/gif".equals(kind.outMimeType)
            && (maxWidth != null || maxHeight != null || imageQuality < 100);
    if (!shouldScale) {
      return imagePath;
`,
    },
  };
  mkdirSync(join(dir, '.dart_tool'));
  const config = join(dir, '.dart_tool/package_config.json');
  const patch = platform => {
    const run = spawnSync('python3', [resolve('.github/picked-gif-as-is.py'), platform], { cwd: dir, encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    return run.stdout;
  };
  for (const [platform, { name, file, code, patched, earlier }] of Object.entries(addOns)) {
    const source = join(dir, name, file);
    mkdirSync(join(source, '..'), { recursive: true });
    writeFileSync(config, JSON.stringify({ packages: [{ name, rootUri: pathToFileURL(join(dir, name)).href }] }));
    writeFileSync(source, code);
    assert.match(patch(platform), /^Patched /);
    assert.equal(readFileSync(source, 'utf8'), patched);
    // The package cache may still hold the last build's file.
    assert.equal(patch(platform), '');
    assert.equal(readFileSync(source, 'utf8'), patched);
    if (earlier) {
      writeFileSync(source, earlier);
      assert.match(patch(platform), /^Patched /);
      assert.equal(readFileSync(source, 'utf8'), patched);
    }
    // A new version of the add-on that does it another way is built as it is, and the build says so.
    const other = code.replaceAll('originalImageData', 'data').replaceAll('imageQuality', 'quality');
    writeFileSync(source, other);
    assert.match(patch(platform), new RegExp(`^::warning::${name}'s code`));
    assert.equal(readFileSync(source, 'utf8'), other);
    writeFileSync(config, '{"packages": []}');
    assert.match(patch(platform), /^::warning::/);
  }
  // Every build of the iPhone app: here and on Codemagic, once the add-ons are there.
  const fix = /flutter pub get && \.\.\/\.github\/ios-webrtc-detach-fix\.sh[^]*?python3 \.\.\/\.github\/picked-gif-as-is\.py ios\n[^]*?flutter build ios/;
  assert.match(job('ios'), fix);
  assert.match(readFileSync('codemagic.yaml', 'utf8'), fix);
  // But not a release from before the script, which a run of its own (ios_release) builds with main's workflow.
  assert.match(job('ios'), /if: .* && hashFiles\('\.github\/picked-gif-as-is\.py'\) != ''\n +run: python3 \.\.\/\.github\/picked-gif-as-is\.py ios\n/);
  // And both of the Android one, for the site and for Google Play.
  for (const name of ['android', 'play']) {
    assert.match(job(name), /flutter pub get\n[^]*?python3 \.\.\/\.github\/picked-gif-as-is\.py android\b[^]*?flutter build (apk|appbundle)/);
  }
});

test('with PUBLIC_REPO everything the server and the apps read goes there, with its own token', t => {
  const flow = readFileSync(new URL('../.github/workflows/build.yml', import.meta.url), 'utf8');
  assert.match(flow, /PUBLISH_REPO: \$\{\{ vars\.PUBLIC_REPO \|\| github\.repository \}\}/);
  assert.doesNotMatch(flow, /x-access-token:\$\{\{ github\.token/);
  assert.doesNotMatch(flow, /gh release (view|create|upload|delete|download) [^\n]*GITHUB_REPOSITORY/);
  const steps = flow.split(/\n      - /);
  for (const s of steps.filter(s => s.includes('x-access-token:$PUBLISH_TOKEN')))
    assert.match(s, /PUBLISH_TOKEN: '\$\{\{ vars\.PUBLIC_REPO && secrets\.PUBLIC_REPO_TOKEN \|\| github\.token \}\}'/);

  // The reviewed database changes: put on the public repository's main once, and left alone when nothing changed.
  const step = steps.find(s => s.startsWith('name: Publish the reviewed database changes'));
  const script = step.split('run: |\n')[1].replace(/^ {10}/gm, '');
  const dir = mkdtempSync(join(tmpdir(), 'public-repo-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const git = (...a) => execFileSync('git', a, { encoding: 'utf8' }).trim();
  const bare = join(dir, 'me/public.git'), seed = join(dir, 'seed'), work = join(dir, 'work');
  git('init', '-q', '--bare', '-b', 'main', bare);
  git('init', '-q', '-b', 'main', seed);
  git('-C', seed, '-c', 'user.name=a', '-c', 'user.email=a@b', 'commit', '-q', '--allow-empty', '-m', 'Start');
  git('-C', seed, 'push', '-q', bare, 'main');
  mkdirSync(join(work, 'vps'), { recursive: true });
  writeFileSync(join(work, 'vps/reviewed-db.json'), '{"a":"b"}\n');
  const run = () => execFileSync('bash', ['-e', '-c', script], { cwd: work, stdio: 'pipe', env: { ...process.env,
    RUNNER_TEMP: dir, GITHUB_WORKSPACE: work, PUBLISH_TOKEN: 'x', PUBLISH_REPO: 'me/public', GIT_CONFIG_COUNT: '1',
    GIT_CONFIG_KEY_0: `url.${dir}/.insteadOf`, GIT_CONFIG_VALUE_0: 'https://x-access-token:x@github.com/' } });
  run(); run();
  assert.equal(git('-C', bare, 'show', 'main:vps/reviewed-db.json'), '{"a":"b"}');
  assert.equal(git('-C', bare, 'rev-list', '--count', 'main'), '2');
});
