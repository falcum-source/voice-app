// Audit fixes in links.mjs: private addresses spelled as IPv4 inside IPv6 are refused, the connection goes only to
// the addresses that were checked (a name can't switch to a private one in between), and a page with a strange
// character number still gets its card.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createLinks } from '../links.mjs';

let site, port;
before(async () => {
  site = createServer((req, res) => {
    res.setHeader('content-type', 'text/html; charset=utf-8');
    res.end('<html><head><title>Odd &#99999999; title &amp; more</title></head><body></body></html>');
  });
  site.listen(0, '127.0.0.1');
  await new Promise(resolve => site.once('listening', resolve));
  port = site.address().port;
});
after(() => { site.closeAllConnections(); site.close(); });

test('IPv4 addresses inside IPv6 are checked like IPv4 ones', async () => {
  const links = createLinks({ resolve: async () => [{ address: '93.184.216.34', family: 4 }] });
  for (const url of ['http://[::ffff:127.0.0.1]/', 'http://[::ffff:7f00:1]/', 'http://[::ffff:a9fe:a9fe]/', 'http://[::ffff:10.0.0.1]:8080/',
    'http://[0:0:0:0:0:ffff:c0a8:0101]/', 'http://[::ffff:0:7f00:1]/', 'http://[::7f00:1]/', 'http://[::]/', 'http://[::1]/',
    'http://[fd00::1]/', 'http://[fe80::1]/', 'http://[fec0::1]/', 'http://[64:ff9b::7f00:1]/']) {
    await assert.rejects(links.checkUrl(url), /private/, url);
  }
  // Names that resolve to them too.
  for (const address of ['::ffff:7f00:1', '::ffff:127.0.0.1', '::ffff:169.254.169.254']) {
    const named = createLinks({ resolve: async () => [{ address, family: 6 }] });
    await assert.rejects(named.checkUrl('https://example.com/'), /private/, address);
  }
  // Public ones are fine.
  for (const url of ['http://[2606:4700::1111]/', 'http://[::ffff:93.184.216.34]/', 'http://93.184.216.34/']) {
    assert.ok(await links.checkUrl(url), url);
  }
});

test('the request connects to the checked addresses, and a name that turns private is refused', async () => {
  // Through the resolver given (here allowed to be private): proves the connection doesn't look the name up again elsewhere.
  const local = createLinks({ allowPrivate: true, resolve: async () => [{ address: '127.0.0.1', family: 4 }] });
  const card = await local.preview(`http://card.example:${port}/page`);
  assert.equal(card?.title, 'Odd &#99999999; title & more');
  // A name that answers with a public address for the check and a private one when connecting.
  let asked = 0;
  const rebinding = createLinks({ resolve: async () => (asked++ ? [{ address: '127.0.0.1', family: 4 }] : [{ address: '93.184.216.34', family: 4 }]) });
  assert.equal(await rebinding.preview('http://rebind.example:8080/page'), null);
  assert.ok(asked >= 2);
});
