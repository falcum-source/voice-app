import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createCatalog } from '../card-catalog.mjs';
import { shopPage } from '../shop-page.mjs';

test('public shop follows the current catalog without opening the account shop', async t => {
  const db = openDatabase(':memory:');
  const now = () => 1000;
  const server = createApp({ db, liveKit: liveKit({}), shop: { now }, legal: { email: 'help@example.com' } }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const response = await fetch(base + '/shop');
  assert.equal(response.status, 200);
  assert.match(response.headers.get('content-type'), /text\/html/);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const html = await response.text();
  for (const part of ['Sakura', '€0.99', 'Glow pack', '€2.99', '€3.99', '30 days', '1440p', 'Streamer',
    'Checkout disabled', 'full refund', 'mailto:help@example.com', 'href="/support"', 'href="/terms"', 'href="/privacy"'])
    assert.ok(html.includes(part), part);
  assert.doesNotMatch(html, /<form|<button|\/api\/|stripe\.com|paypal\.com/);
  assert.doesNotMatch(html, /Every paid style|Membership|id="supporter"/);
  const withSupporter = shopPage(createCatalog({ db, now }).view(), now(), '', true);
  assert.match(withSupporter, /id="supporter"[\s\S]*€29\.99[\s\S]*Supporter badge[\s\S]*100 members/);
  assert.equal((await fetch(base + '/api/shop')).status, 401);

  createCatalog({ db, now }).edit(data => {
    data.styles = {
      'blue-hour': { status: 'paid', price: 156, from: now() },
      secret: { status: 'hidden' }, tester: { status: 'beta' }, retired: { status: 'off' },
      later: { status: 'paid', from: now() + 1 }, ended: { status: 'paid', until: now() },
      seasonal: { status: 'seasonal', until: now() + 1 }, basic: { status: 'free' },
    };
    const pack = { id: 'one', name: 'Sky & <stars>', price: 321, versions: [
      { at: 0, styles: ['retired'] }, { at: now(), styles: ['blue-hour'] },
    ] };
    data.bundles = [pack, { ...pack, id: 'two', name: 'Removed', removed: true },
      { ...pack, id: 'three', name: 'Expired', until: now() },
      { ...pack, id: 'four', name: 'Private', versions: [{ at: 0, styles: ['secret'] }] }];
  });
  const updated = await (await fetch(base + '/shop')).text();
  assert.match(updated, /Blue hour[\s\S]*€1\.56/);
  assert.match(updated, /Sky &amp; &lt;stars&gt;[\s\S]*€3\.21[\s\S]*Blue hour/);
  assert.doesNotMatch(updated, /Sakura|secret|tester|retired|later|ended|seasonal|basic|Removed|Expired|Private/i);
});
