import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bridgeSource, classify, switchBackend, refreshPool, retryAllowed, reviewCleared, approvalFile, voiceWaitOver, VOICE_WAIT_MS,
  MAX_WAIT_MS, HISTORY_MS, noteVoice, quietProfile, quietEnough } from './rolling-live.mjs';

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
test('busy voice holds an update back for a limited time only', () => {
  assert.ok(!voiceWaitOver(1000, 1000 + VOICE_WAIT_MS - 1));
  assert.ok(voiceWaitOver(1000, 1000 + VOICE_WAIT_MS));
  assert.ok(!voiceWaitOver(NaN, Date.now()));
});
// Three days of history: about 20 people in voice, except 2 at 04:00 UTC.
const H = 3600e3, day0 = Date.UTC(2026, 11, 1);
function busyDays(days = 3) {
  let h = {};
  for (let t = day0; t < day0 + days * 24 * H; t += 10 * 60e3)
    h = noteVoice(h, new Date(t).getUTCHours() === 4 ? 2 : 20, t);
  return h;
}
test('voice history keeps two weeks of hourly averages and skips unknown counts', () => {
  let h = noteVoice({}, 3, day0);
  h = noteVoice(h, 5, day0 + 60e3);
  h = noteVoice(h, null, day0 + 120e3);
  assert.deepEqual(h, { [day0]: [8, 2] });
  h = noteVoice(h, 1, day0 + HISTORY_MS);
  assert.deepEqual(Object.keys(h), [String(day0 + HISTORY_MS)]);
  assert.deepEqual(noteVoice({ x: 'bad', [day0]: [1, NaN] }, null, day0), {});
  assert.equal(quietProfile(busyDays(2)), null);
  const profile = quietProfile(busyDays());
  assert.equal(profile[4], 2);
  assert.equal(profile[12], 20);
});
test('a busy server updates at its quietest time, never waits for nobody', () => {
  const history = busyDays(), start = day0 + 3 * 24 * H + 12 * H; // noon, busy
  const at = (ms, people) => quietEnough({ firstSeen:start, now:start + ms, people, history });
  assert.equal(at(0, 20).go, false);
  assert.equal(at(2 * H, 20).go, false); // past the 30 minutes: with history it waits for the quiet hour
  assert.equal(at(16 * H, 9).go, true); // 04:00 UTC the next day
  assert.equal(at(16 * H, null).go, false); // voice unknown
  assert.equal(at(3 * H, 2).go, true); // as quiet as the quietest hour, any time
  assert.equal(at(MAX_WAIT_MS, 50).go, true);
  assert.equal(at(MAX_WAIT_MS, null).go, true);
  assert.equal(quietEnough({ firstSeen:NaN, now:start, people:0, history }).go, false);
});
test('without enough history a busy server still updates within 30 minutes', () => {
  const at = ms => quietEnough({ firstSeen:1000, now:1000 + ms, people:30, history:{} }).go;
  assert.ok(!at(VOICE_WAIT_MS - 1) && at(VOICE_WAIT_MS));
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
