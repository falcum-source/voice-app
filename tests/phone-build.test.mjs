// Run from the repository root before pushing or dispatching Build.
// Optional PHONE_BUILD_REV checks the exact tree being pushed instead of the workspace.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';

const rev = process.env.PHONE_BUILD_REV;
const dir = '.github/workflows';
const git = (...args) => execFileSync('git', args, { encoding: 'utf8' });
const files = rev ? git('ls-tree','--name-only',rev + ':' + dir).trim().split('\n') : readdirSync(dir);
const workflows = Object.fromEntries(files.filter(f => /\.ya?ml$/i.test(f)).map(f => {
  const path = dir + '/' + f;
  return [f, (rev ? git('show',rev + ':' + path) : readFileSync(path,'utf8')).replaceAll('\r','')];
}));
const build = workflows['build.yml'];
const diagnostics = new Set(['asc-key-check.yml','ios-check.yml','libwebrtc.yml']);
function verify(all) {
  for (const [file, text] of Object.entries(all)) {
    if (file === 'build.yml' || diagnostics.has(file)) continue;
    assert.ok(!/(?:iphone|ios|android|mobile|phone|testflight|(?:^|[-_])apk)/i.test(file) &&
      !/flutter\s+build\s+(ios|ipa|apk|appbundle)|xcodebuild|gradlew.*(?:assemble|bundle)|app-store-connect\s+publish|runs-on:\s*macos|app\/(?:ios|android)\/|build\.yml\/dispatches|gh workflow run.*build/i.test(text),
      'Use Build for phone checks and releases. Unexpected workflow ' + file);
  }
  const source = all['build.yml'].replace(/^ *#.*$/gm, '');
  assert.match(source, /^name: Build$/m);
  assert.match(source, /^  workflow_dispatch:\n    inputs:/m);
  assert.match(source, /^      phone_check:\n.*\n        type: boolean\n        default: false/m);
  assert.match(source, /node --test tests\/phone-build\.test\.mjs/);
  const job = name => {
    const body = source.split('\n  ' + name + ':\n')[1]?.split(/\n  [\w-]+:\s*\n/)[0];
    assert.ok(body, 'Missing Build job ' + name);
    return body;
  };
  const ios = job('ios');
  const android = job('android');
  for (const body of [ios, android]) assert.match(body, /needs: phone-policy\s+if: .*inputs\.phone_check/);
  const matrix = ios.match(/mac: .*fromJSON\(inputs\.intel_mac && '([^']+)' \|\| '([^']+)'\)/);
  assert.ok(matrix, 'Preserve the Intel override and default Mac matrix');
  assert.deepEqual(JSON.parse(matrix[1]), ['macos-15-intel']);
  assert.deepEqual(JSON.parse(matrix[2]).sort(), ['macos-15','macos-15-intel','macos-26','macos-latest']);
  assert.match(ios, /runs-on: \$\{\{ matrix\.mac \}\}/);
  assert.match(ios, /fail-fast: false/);
  assert.match(ios, /id: claim[\s\S]+ios-claim\/\$GITHUB_RUN_ID-\$GITHUB_RUN_ATTEMPT[\s\S]+if gh api -X POST .*git\/refs.*refs\/tags\/\$tag[\s\S]+won=true[\s\S]+elif gh api .*git\/ref\/tags\/\$tag[\s\S]+exit 0/);
  const steps = ios.split(/^      - /m).slice(1);
  assert.ok(steps.length > 4 && steps[0].includes('id: claim'));
  for (const step of steps.slice(1)) {
    assert.match(step, /^        if: .*steps\.claim\.outputs\.won == 'true'/m, 'Every iOS build step must require the claim');
  }
  assert.match(ios, /env\.ASC_KEY_ID == ''[^\n]*\n        run: flutter build ios --release --no-codesign/);
  assert.match(ios, /Sign and upload to App Store Connect\n        if: .*env\.ASC_KEY_ID != ''/);
  for (const key of ['ASC_KEY_ID','ASC_ISSUER_ID','ASC_KEY','TEAM_ID']) {
    assert.ok(ios.includes(key + ': '+'$'+'{{ !inputs.phone_check && secrets.'), 'Verify without signing secrets');
  }
  assert.match(android, /Signing key\n        if: .*&&\s*!inputs\.phone_check/);
  assert.match(android, /upload-artifact@v4\n        if: inputs\.phone_check != true/);
  // A round that looks for a Mac again, like the paid Mac, is the ios job once more: its Macs, claim, steps and secrets.
  assert.ok(/strategy: &ios-macs\n/.test(ios) && /env: &ios-env\n/.test(ios) && /steps: &ios-steps\n/.test(ios));
  const rounds = [...source.matchAll(/^  (ios-\d+):$/gm)].map(match => match[1]);
  for (const name of [...rounds,'ios-paid']) {
    assert.match(job(name), /^    runs-on: \$\{\{ matrix\.mac \}\}$/m);
    assert.match(job(name), /^    env: \*ios-env\n    steps: \*ios-steps$/m, name + ' must run the iOS steps');
  }
  for (const name of rounds) assert.match(job(name), /^    strategy: \*ios-macs$/m, name + ' must wait for the same Macs');
  assert.match(job('ios-paid'), /mac: \['\$\{\{ vars\.IOS_PAID_MAC \}\}'\]/);
  for (const name of ['deploy-site','deploy-apps','tag-release','ios-fallback']) {
    assert.match(job(name), /!inputs\.phone_check|inputs\.phone_check != true/);
  }
}

test('standard Build owns phone verification, signing and the first-free-Mac claim', () => verify(workflows));
test('reject a second phone workflow including a renamed bypass', () => {
  for (const file of ['check-phone.yml','helper.yaml']) {
    assert.throws(() => verify({...workflows, [file]:'jobs:\n  candidate:\n    steps:\n      - run: flutter build ipa'}), /Unexpected workflow/);
  }
  verify({...workflows,'docs.yml':'name: Docs\njobs:\n  lint:\n    runs-on: ubuntu-latest'});
});
test('reject single-runner, missing claim, missing runner and signing regressions', () => {
  for (const [before, after] of [
    ['runs-on: $'+'{{ matrix.mac }}','runs-on: macos-latest'],
    ['"macos-26",',''],
    ['if gh api -X POST','if true || gh api -X POST'],
    ["if: steps.claim.outputs.won == 'true'","if: always()"],
    ['!inputs.phone_check && secrets.APPSTORE_KEY_ID','secrets.APPSTORE_KEY_ID'],
    ['strategy: *ios-macs','strategy: { matrix: { mac: [macos-latest] } }'],
    ['steps: *ios-steps','steps:\n      - run: flutter build ipa'],
  ]) {
    const changed = build.replace(before, after);
    assert.notEqual(changed,build);
    assert.throws(() => verify({...workflows,'build.yml':changed}));
  }
});

test('automatic TEST downloads require their website and API deployment to succeed', () => {
  const publish = build.split('\n  deploy-apps:\n')[1].split('    needs:')[0];
  assert.match(publish,/needs\.deploy-site\.result == 'success' \|\| \(github\.event_name == 'workflow_dispatch' && \(needs\.deploy-site\.result == 'cancelled'/);
});
