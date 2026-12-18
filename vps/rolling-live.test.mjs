import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bridgeSource, classify, switchBackend, refreshPool, retryAllowed, reviewCleared, approvalFile, releaseType, additiveMigration } from './rolling-live.mjs';

test('retry limited to the tested releases and original primary', () => {
  const old = '58196939b331f92a1a821231095de7a543327565';
  const candidate = '8c4c2e57d8cdc8412d1b93080e94cb7f67e0e45f';
  const ios = 'e907301d5531cdb8283e1598081b65de2e8c4f7c';
  assert.ok(retryAllowed(old,candidate) && retryAllowed(old,ios) && retryAllowed(ios,ios));
  assert.ok(!retryAllowed(ios,candidate));
  assert.ok(!retryAllowed(old,old) && !retryAllowed(old,'unknown') && !retryAllowed('unknown',ios));
});
for (const fault of ['none','voice','unknown','bridge','etag','conflict','changed','port']) {
  test('refresh proxy pool, condition ' + fault, async () => {
    let writes = 0, checks = 0;
    const body = JSON.stringify({servers:{proxy:{dial:fault === 'port' ? '127.0.0.1:8081' : '127.0.0.1:8080'}}});
    const request = async (url,opt) => {
      assert.equal(url,'http://127.0.0.1:2019/config/apps/http');
      assert.equal(opt.redirect,'error');
      assert.equal(opt.headers.Origin,'http://127.0.0.1:2019');
      if (!opt.method) return new Response(body,{headers:fault === 'etag' ? {} :
        {etag:writes && fault === 'changed' ? '"new"' : '"existing"'}});
      assert.equal(opt.method,'PATCH');
      assert.equal(opt.headers['If-Match'],'"existing"');
      assert.equal(opt.headers['Cache-Control'],'must-revalidate');
      assert.equal(opt.body,body);
      writes++;
      return new Response(null,{status:fault === 'conflict' ? 412 : 200});
    };
    const result = refreshPool(() => {
      if (fault === 'unknown') throw Error('unavailable');
      return fault !== 'voice';
    },() => { checks++; if (fault === 'bridge') throw Error('bridge down'); },request);
    if (fault === 'none') { await result; assert.equal(checks,2); }
    else await assert.rejects(result);
    assert.equal(writes,['none','conflict','changed'].includes(fault) ? 1 : 0);
  });
}

test('models, schema and dependencies require review, web releases stay static', () => {
  for (const file of ['package-lock.json','package.json','picture-check/model/a','db.mjs'])
    assert.equal(classify(['app.mjs',file]), 'review');
  assert.equal(classify(['web/main.dart.mjs','web/downloads/latest.json','version.json']), 'static');
  assert.equal(classify(['web/index.html','chat.mjs']), 'backend');
});
test('a review release goes out only once that exact revision is approved', () => {
  const rev = 'a'.repeat(40), other = 'b'.repeat(40);
  const approved = p => p === approvalFile(rev);
  assert.ok(reviewCleared('backend', rev, () => false) && reviewCleared('static', rev, () => false));
  assert.ok(!reviewCleared('review', rev, () => false));
  assert.ok(reviewCleared('review', rev, approved));
  assert.ok(!reviewCleared('review', other, approved));
  assert.ok(!reviewCleared('review', '../x', () => true));
});
test('reviewed database pair only clears the database check', () => {
  const old = '0d0d931de98d1d1cf2d94234010d27f3d008a7cc';
  const next = 'cb62c88322c8455c47acffd8f13a2a5edf786e04';
  const git = (cmd, ref) => ref.split(':')[0];
  const files = ['db.mjs','app.mjs'];
  assert.equal(releaseType(files, old, next, git), 'backend');
  for (const extra of ['package-lock.json','node_modules/lib','picture-check/model']) {
    assert.equal(releaseType([...files, extra], old, next, git), 'review');
  }
  assert.equal(releaseType(files, next, old, git), 'review');
  assert.equal(releaseType(files, old, 'other', git), 'review');
});
test('only guarded nullable additions alongside existing migrations pass automatically', () => {
  const first = "  if (!db.prepare('PRAGMA table_info(users)').all().some(c => c.name === 'kind')) db.exec('ALTER TABLE users ADD COLUMN kind TEXT');";
  const extra = first.replaceAll('kind','nickname');
  const before = first + '\nreturn db;';
  const after = first + '\n' + extra + '\nreturn db;';
  assert.ok(additiveMigration(before, after));
  assert.ok(!additiveMigration(before.replaceAll('users','rooms'),after.replaceAll('users','rooms')));
  const git = (cmd, ref) => ref.startsWith('a:') ? before : after;
  assert.equal(releaseType(['db.mjs'], 'a', 'b', git), 'backend');
  for (const change of [extra.replace('TEXT','TEXT NOT NULL'), extra.replace('nickname','wrong'),
    extra.replace('TABLE users','TABLE rooms'),extra + ' db.exec("DROP TABLE users");']) {
    assert.ok(!additiveMigration(before,after.replace(extra,change)));
  }
  assert.ok(!additiveMigration(after,before));
  assert.ok(!additiveMigration(before,after.replace('return db;','')));
});
test('standby binds only on loopback, refuses an unknown startup contract', () => {
  const source = readFileSync(new URL('../server/server.mjs',import.meta.url),'utf8');
  const copy = bridgeSource(source,'a'.repeat(40));
  assert.ok(copy.includes("app.listen(port, '127.0.0.1'"));
  assert.ok(!copy.includes('startBackups(db, dataDir);'));
  assert.throws(() => bridgeSource(source.replace('app.listen','other.listen'),'a'.repeat(40)));
});
for (const fail of ['none','start','redirect','drain','activate','verify','rollback','restore','finish']) {
  test('handoff with fault at ' + fail, async () => {
    let active = 'old', ready = false, routed = false, drained = false;
    const calls = [];
    function point(name) {
      calls.push(name);
      if ((fail === name && calls.indexOf(name) === calls.length - 1) ||
          (fail === 'rollback' && name === 'verify')) throw Error('fault at '+name);
    }
    const ops = {
      start() { point('start'); ready = true; },
      redirect() { assert.ok(ready); routed = true; point('redirect'); },
      drain() { assert.ok(routed); point('drain'); drained = true; },
      activate() { assert.ok(drained && routed); active = 'new'; point('activate'); },
      verify() { assert.ok(routed); point('verify'); },
      rollback() { assert.ok(ready && routed); point('rollback'); active = 'old'; },
      restore() { point('restore'); routed = false; },
      finish() { assert.ok(!routed); point('finish'); ready = false; },
    };
    if (fail === 'none') await switchBackend(ops);
    else await assert.rejects(switchBackend(ops), /fault at/);
    if (['start','redirect','drain'].includes(fail)) assert.ok(!calls.includes('activate'));
    if (['start','redirect','drain','activate','verify'].includes(fail)) {
      assert.equal(active,'old'); assert.ok(!routed && !ready);
    }
    if (['rollback','restore'].includes(fail)) assert.ok(ready && routed && !calls.includes('finish'));
    if (fail === 'none') {
      assert.deepEqual(calls,['start','redirect','drain','activate','verify','restore','finish']);
      assert.equal(active,'new'); assert.ok(!ready && !routed);
    }
  });
}

import { publishWindows } from './rolling-live.mjs';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('Windows feed and notes can advance while a mixed backend release waits', t => {
  const cwd = mkdtempSync(join(tmpdir(),'windows-live-'));
  t.after(() => rmSync(cwd,{recursive:true,force:true}));
  const git = (...args) => execFileSync('git',['-c','user.name=test','-c','user.email=test@localhost',...args],
    {cwd,encoding:'utf8'}).trim();
  git('init','-q');
  const feed = 'web/downloads/latest.json', notes = 'update-builds.json';
  mkdirSync(join(cwd,'web/downloads'), {recursive:true});
  const read = path => JSON.parse(readFileSync(join(cwd,path),'utf8'));
  const save = (path, data) => writeFileSync(join(cwd,path),JSON.stringify(data));
  function release(build,name,local=false) {
    const url = local ? 'downloads/DestinovaSetup.exe' :
      'https://github.com/falcum-source/voice-app/releases/download/v' + name + '/DestinovaSetup.exe';
    save(feed,{version:'0.1.'+build,build,name,windows:{url,sha256:'a'.repeat(64)},android:{build}});
    save(notes,{windows:{version:name,build,id:name,text:'notes'},ios:{build},web:{build}});
    for (const path of ['db.mjs','web/index.html','app.mjs']) save(path,build);
    git('add','.');
    git('commit','-qm',name);
    return git('rev-parse','HEAD');
  }
  const live = release(2097,'0.1.38'), next = release(2118,'0.1.40'), local = release(2120,'0.1.41',true);
  git('checkout','-q','--detach',live);
  assert.equal(publishWindows(live,local,cwd),live);
  const staged = publishWindows(live,next,cwd);
  assert.equal(git('diff','--name-only',live,staged),notes+'\n'+feed);
  assert.equal(git('status','--porcelain'),'');
  assert.equal(read(feed).build,2118);
  assert.equal(read(feed).android.build,2097);
  assert.equal(read(notes).windows.build,2118);
  assert.equal(read(notes).ios.build,2097);
  assert.equal(read(notes).web.build,2097);
  assert.equal(publishWindows(staged,next,cwd),staged);
  assert.equal(publishWindows(staged,live,cwd),staged);
  git('checkout','-q','--detach',next);
  assert.equal(read('db.mjs'),2118);
  git('checkout','-q','--detach',staged);
  assert.equal(read('db.mjs'),2097);
  assert.equal(read(feed).build,2118);
});
