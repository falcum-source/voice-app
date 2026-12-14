// Run with node test/server-load.mjs. A disposable WAL database, no network.
// Guard against moving the year-long scan back to the main event loop or
// scanning raw samples for every chart under concurrent load.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDatabase } from '../db.mjs';
import { createGrowth } from '../growth.mjs';

const dir = mkdtempSync(join(tmpdir(), 'growth-load-'));
const db = openDatabase(dir);
let t = Date.parse('2026-12-12T10:00:00Z');
const growth = createGrowth({ db, now: () => t, online: () => 99, tickMs: 0, ticksPerRow: 1 });
try {
  db.exec(`WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM seq WHERE i<115200)
    INSERT INTO stats_samples SELECT ${t}-i*300000,5,10,20,3,7,2 FROM seq`);
  let ticks = 0;
  const timer = setInterval(() => { ticks++; }, 5);
  const start = performance.now();
  let first;
  try { first = await growth.historyAsync('365d'); } finally { clearInterval(timer); }
  const cold = performance.now() - start;
  assert.ok(ticks > 0, 'main thread must keep processing timers while the chart loads');
  assert.equal(first.summary.now.onlinePeak, 20);
  assert.deepEqual(first, growth.history('365d'));
  const burst = performance.now();
  const requests = 12;
  const charts = await Promise.all(Array.from({ length: requests }, () => growth.historyAsync('365d')));
  const elapsed = performance.now() - burst;
  for (const chart of charts) assert.deepEqual(chart, first);
  // Generous relative limit, independent of host clock speed and CPU count.
  assert.ok(elapsed < cold * requests / 2, 'repeated charts should reuse sample aggregates');
  t += 300000;
  await growth.tick();
  const changed = await growth.historyAsync('365d');
  assert.equal(changed.summary.now.onlinePeak, 99);
  console.log(`115200 samples, cold ${cold.toFixed(1)} ms, ${ticks} timer callbacks, ${requests} concurrent warm charts ${elapsed.toFixed(1)} ms`);
} finally {
  await growth.stop();
  db.close();
  rmSync(dir, { recursive: true, force: true });
}
