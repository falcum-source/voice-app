import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bridgeSource, classify, switchBackend } from './rolling-live.mjs';

test('models, schema and dependencies require review, web releases stay static', () => {
  for (const file of ['package-lock.json','package.json','picture-check/model/a','db.mjs'])
    assert.equal(classify(['app.mjs',file]), 'review');
  assert.equal(classify(['web/main.dart.mjs','web/downloads/latest.json','version.json']), 'static');
  assert.equal(classify(['web/index.html','chat.mjs']), 'backend');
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
