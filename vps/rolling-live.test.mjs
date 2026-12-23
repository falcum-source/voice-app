import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bridgeSource, classify, switchBackend, refreshPool, retryAllowed, reviewCleared, approvalFile, reviewedOnMain,
  reviewedList, samePackages, startWatch, watchStep,
  WATCH_MS, HEALTH_FAILS, CRASH_RESTARTS, CRASH_WINDOW_MS } from './rolling-live.mjs';

test('retry limited to the tested releases and original primary', () => {
  const old = '58196939b331f92a1a821231095de7a543327565';
  const candidate = '8c4c2e57d8cdc8412d1b93080e94cb7f67e0e45f';
  const ios = 'e907301d5531cdb8283e1598081b65de2e8c4f7c';
  assert.ok(retryAllowed(old,candidate) && retryAllowed(old,ios) && retryAllowed(ios,ios));
  assert.ok(!retryAllowed(ios,candidate));
  assert.ok(!retryAllowed(old,old) && !retryAllowed(old,'unknown') && !retryAllowed('unknown',ios));
});
for (const fault of ['none','bridge','etag','conflict','changed','port']) {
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
    const result = refreshPool(() => { checks++; if (fault === 'bridge') throw Error('bridge down'); },request);
    if (fault === 'none') { await result; assert.equal(checks,2); }
    else await assert.rejects(result);
    assert.equal(writes,['none','conflict','changed'].includes(fault) ? 1 : 0);
  });
}

test('models, schema and dependencies require review, web releases stay static', () => {
  for (const file of ['package-lock.json','package.json','picture-check/model/a','db.mjs'])
    assert.equal(classify(['app.mjs',file]), 'review');
  assert.equal(classify(['web/main.dart.mjs','web/downloads/latest.json','version.json']), 'static');
  assert.equal(classify(['held-apps.json','update-builds.json']), 'static');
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
test('a database change recorded as reviewed on main goes out by itself, and only that one', async () => {
  const id = 'c'.repeat(40), other = 'd'.repeat(40);
  const answer = (body, status = 200) => async (url, options) => {
    assert.equal(url, reviewedList);
    assert.equal(options.redirect, 'error');
    return new Response(body, { status });
  };
  const list = JSON.stringify({ [id]: 'checked' });
  assert.equal(await reviewedOnMain(id, answer(list)), true);
  assert.equal(await reviewedOnMain(other, answer(list)), false);
  // Anything unclear waits: no list, not JSON, no connection, or a name every object has.
  assert.equal(await reviewedOnMain(id, answer(list, 404)), false);
  assert.equal(await reviewedOnMain(id, answer('<html>')), false);
  assert.equal(await reviewedOnMain(id, answer('null')), false);
  assert.equal(await reviewedOnMain(id, async () => { throw Error('offline'); }), false);
  assert.equal(await reviewedOnMain('toString', answer(list)), false);
});
test('the list of reviewed database changes is one the updater can read', () => {
  const list = JSON.parse(readFileSync(new URL('./reviewed-db.json', import.meta.url), 'utf8'));
  for (const [id, why] of Object.entries(list)) {
    assert.match(id, /^[0-9a-f]{40}$/);
    assert.ok(typeof why === 'string' && why.length > 20, id + ' says what was checked');
  }
});
test('only the commands in package.json may change without a review', () => {
  const file = more => JSON.stringify({ name:'server', type:'module', scripts:{ test:'a' }, dependencies:{ express:'5.2.1' }, ...more });
  assert.ok(samePackages(file(), file({ scripts:{ test:'b', start:'c' } })));
  for (const more of [{ dependencies:{ express:'5.2.2' } }, { engines:{ node:'>=30' } }, { type:'commonjs' }, { overrides:{} }])
    assert.ok(!samePackages(file(), file(more)));
});
const good = 'a'.repeat(40), bad = 'b'.repeat(40), M = 60e3;
// Runs one check a minute from the release on, with [sample](minute) giving { healthy, restarts }.
function watchFor(minutes, sample) {
  let watch = startWatch(good, bad, 0), step;
  for (let m = 1; m <= minutes; m++) {
    step = watchStep(watch, { now: m * M, ...sample(m) });
    if (step.action !== 'watch') return { ...step, minute: m };
    watch = step.watch;
  }
  return { ...step, minute: minutes };
}
test('a healthy release is watched for six hours, then left alone', () => {
  const r = watchFor(WATCH_MS / M + 5, m => ({ healthy: true, restarts: 0 }));
  assert.equal(r.action, 'done');
  assert.equal(r.minute, WATCH_MS / M);
  assert.equal(watchStep(null, { now: 0, healthy: false, restarts: 9 }).action, 'done');
});
test('repeated health failures roll back, even hours after the release', () => {
  const r = watchFor(400, m => ({ healthy: m < 200, restarts: 0 }));
  assert.equal(r.action, 'rollback');
  assert.equal(r.minute, 199 + HEALTH_FAILS);
  assert.match(r.why, /health check failed/);
});
test('a single failed check, or failures that recover, do not roll back', () => {
  const r = watchFor(120, m => ({ healthy: m % HEALTH_FAILS !== 0 && m % 7 !== 0, restarts: 0 }));
  assert.equal(r.action, 'watch');
  assert.equal(watchFor(30, m => ({ healthy: m % 10 < HEALTH_FAILS - 1 ? false : true, restarts: 0 })).action, 'watch');
});
test('unknown health (LiveKit down) neither counts nor clears failures', () => {
  const r = watchFor(60, m => ({ healthy: m <= HEALTH_FAILS - 1 ? false : null, restarts: 0 }));
  assert.equal(r.action, 'watch');
  assert.equal(r.watch.fails, HEALTH_FAILS - 1);
  const w = watchStep(r.watch, { now: 61 * M, healthy: false, restarts: 0 });
  assert.equal(w.action, 'rollback');
});
test('a crash loop rolls back; occasional restarts do not', () => {
  const loop = watchFor(400, m => ({ healthy: true, restarts: m < 300 ? 0 : (m - 300) * 2 }));
  assert.equal(loop.action, 'rollback');
  assert.match(loop.why, /crash loop/);
  assert.ok(loop.minute <= 302);
  // One restart an hour stays under CRASH_RESTARTS in any window.
  assert.equal(watchFor(WATCH_MS / M - 1, m => ({ healthy: true, restarts: Math.floor(m / 60) })).action, 'watch');
  // CRASH_RESTARTS - 1 restarts at once are not a loop.
  assert.equal(watchFor(30, m => ({ healthy: true, restarts: m > 10 ? CRASH_RESTARTS - 1 : 0 })).action, 'watch');
});
test('restarts spread wider than the window, unknown counts and a reset counter are not a loop', () => {
  const step = CRASH_WINDOW_MS / M + 1;
  assert.equal(watchFor(120, m => ({ healthy: true, restarts: Math.floor(m / step) })).action, 'watch');
  assert.equal(watchFor(60, () => ({ healthy: true, restarts: null })).action, 'watch');
  // Started by hand: NRestarts goes back to 0 and counts again from there.
  const r = watchFor(20, m => ({ healthy: true, restarts: m < 10 ? 2 : 0 }));
  assert.equal(r.action, 'watch');
  assert.deepEqual(r.watch.restarts.at(-1), [20 * M, 0]);
});
test('the watch keeps the previous good revision to go back to', () => {
  const r = watchFor(10, () => ({ healthy: false, restarts: 0 }));
  assert.equal(r.watch.good, good);
  assert.equal(r.watch.release, bad);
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
