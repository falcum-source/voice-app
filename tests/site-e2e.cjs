// Public site and loading-screen checks for a locally served web build.
// Run with the same Playwright install and BASE as voice-e2e.cjs.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const base = new URL(process.env.BASE || 'http://127.0.0.1:8090').origin;

async function pages(browser) {
  const page = await browser.newPage({ reducedMotion: 'reduce' });
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  for (const signedIn of [false, true]) {
    if (signedIn) {
      await page.addScriptTag({ url: base + '/secrets.js' });
      await page.evaluate(() => window.destinovaSecrets.save('token', 'synthetic-test'));
    }
    for (const path of ['/', '/download', '/features']) {
      await page.goto(base + path);
      if (signedIn) await page.locator('#open', { hasText: 'Open app' }).waitFor();
      assert.equal(await page.locator('#open').textContent(), signedIn ? 'Open app' : 'Sign in');
      const broken = await page.locator('a[href^="#"]').evaluateAll(links =>
        links.map(a => a.hash).filter(hash => !document.getElementById(hash.slice(1))));
      assert.deepEqual(broken, []);
      for (const width of [1440, 960, 820, 600, 390, 320, 280]) {
        await page.setViewportSize({ width, height: 720 });
        const overflow = await page.evaluate(() => document.scrollingElement.scrollWidth - innerWidth);
        assert.equal(overflow, 0, path + ' overflows at ' + width + 'px');
      }
    }
  }
  for (const reducedMotion of ['reduce', 'no-preference']) {
    await page.emulateMedia({ reducedMotion });
    await page.reload();
    const controls = page.locator('.modes');
    assert.equal(await controls.count(), 3);
    for (const control of await controls.all()) {
      const buttons = control.getByRole('button');
      for (const index of [1, 0, 1]) {
        const button = buttons.nth(index);
        await button.click();
        assert.equal(await button.getAttribute('aria-pressed'), 'true');
        assert.equal(await buttons.nth(1 - index).getAttribute('aria-pressed'), 'false');
        const panel = control.locator('..').locator('.mode.on');
        assert.equal(await panel.getAttribute('data-mode'), await button.getAttribute('data-mode'));
        assert.ok(await panel.isVisible());
      }
    }
  }
  const how = page.getByRole('button', { name: /Noise suppression/ }).first();
  const dialog = page.getByRole('dialog');
  await how.press('Enter');
  await dialog.waitFor();
  assert.ok(await dialog.getByRole('heading', { name: /Noise suppression/i }).isVisible());
  await page.goBack();
  await dialog.waitFor({ state: 'hidden' });
  await how.press('Space');
  await dialog.waitFor();
  await page.keyboard.press('Escape');
  await dialog.waitFor({ state: 'hidden' });
  assert.deepEqual(errors, []);
  await page.close();
  console.log('PASS Public pages, narrow screens, anchors and rapid preview switches');
}

async function startup(browser) {
  const page = await browser.newPage();
  let requests = 0;
  // Simulate a failed loader, a slow second attempt and finally the app's first frame.
  await page.route('**/flutter_bootstrap.js', route => ++requests === 1
    ? route.abort()
    : route.fulfill({ contentType: 'application/javascript', body: '/* still loading */' }));
  await page.clock.install();
  await page.goto(base + '/app');
  const retry = page.getByRole('button', { name: 'Try again' });
  await retry.waitFor();
  assert.ok(await page.getByText('Couldn’t load Destinova.', { exact: false }).isVisible());
  await Promise.all([page.waitForNavigation(), retry.click()]);
  assert.equal(requests, 2);
  assert.equal(await retry.isVisible(), false);
  await page.clock.fastForward(12500);
  assert.ok(await retry.isVisible());
  await page.evaluate(() => dispatchEvent(new Event('flutter-first-frame')));
  await page.clock.fastForward(500);
  assert.equal(await page.locator('#loading').count(), 0);
  await page.close();

  const noScript = await browser.newPage({ javaScriptEnabled: false });
  await noScript.goto(base + '/app');
  assert.ok(await noScript.getByRole('link', { name: 'download the app' }).isVisible());
  await noScript.close();
  console.log('PASS Failed and slow startup, retry, first frame and JavaScript disabled');
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.CHROME_EXECUTABLE || undefined });
  try {
    await pages(browser);
    await startup(browser);
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
