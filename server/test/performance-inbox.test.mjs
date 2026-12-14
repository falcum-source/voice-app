import { test } from 'node:test';
import assert from 'node:assert/strict';
import { collect, reportHeader } from '../../tools/performance-inbox.mjs';

test('inbox reads finished reports from the fixed site and returns only performance measurements', async () => {
  const row = { id: 'a'.repeat(32), author: process.env.PERF_AUTHOR || 'alice', finished: true, updatedAt: '2026-12-14T12:00:00Z',
    platform: 'iOS', appVersion: '0.1.32', report: 'https://other.invalid/private' };
  const requests = [];
  const output = await collect('live', Date.parse('2026-12-14'), async (site, suffix) => {
    requests.push([site, suffix]);
    if (!suffix) return JSON.stringify({ reports: [row, { ...row, finished: false }, { ...row, id: '../tickets' },
      { ...row, updatedAt: '2026-12-13' }] });
    return 'Private notes\n  App processor (whole processor = 100%, as Task Manager): 9% average, 25% highest\n' +
      '  Device heat: hottest very hot; 15% of readings hot or hotter\n  Frames drawn: 48 a second average, 60 highest';
  });
  assert.deepEqual(requests, [['live', ''], ['live', '/' + row.id]]);
  assert.deepEqual(output[0].metrics, { cpuPercent: 9, drawsPerSecond: 48, hotPercent: 15 });
  assert.equal('author' in output[0], false);
  assert.ok(!JSON.stringify(output).includes('Private notes'));
});

test('the inbox keeps each site’s credential separate and supports proxy injection', () => {
  const env = { DESTINOVA_LIVE_KEY: 'live-example', DESTINOVA_TEST_KEY: 'test-example' };
  assert.equal(reportHeader('live', env), 'Authorization: Bearer live-example\n');
  assert.equal(reportHeader('test', env), 'Authorization: Bearer test-example\n');
  assert.equal(reportHeader('test', { DESTINOVA_LIVE_KEY: 'live-example' }), '');
  assert.equal(reportHeader('live', {}), '');
  assert.throws(() => reportHeader('live', { DESTINOVA_LIVE_KEY: 'bad\nheader' }));
  assert.throws(() => reportHeader('other', env));
});
