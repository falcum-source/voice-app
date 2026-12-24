// node --test tests/web-background.test.mjs (Node 22+). app/web/background.js in a made-up page.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../app/web/background.js', import.meta.url), 'utf8');

function page() {
  const window = new EventTarget();
  const document = new EventTarget();
  document.visibilityState = 'visible';
  vm.runInNewContext(script, { window, document, addEventListener: window.addEventListener.bind(window) });
  // What Flutter's engine does with these (its app_lifecycle_state.dart): the last one heard counts.
  const flutter = { state: 'resumed' };
  window.addEventListener('blur', () => { flutter.state = 'inactive'; });
  window.addEventListener('focus', () => { flutter.state = 'resumed'; });
  document.addEventListener('visibilitychange', () => {
    flutter.state = document.visibilityState === 'visible' ? 'resumed' : 'hidden';
  });
  return {
    flutter,
    keyboard: has => window.dispatchEvent(new Event(has ? 'focus' : 'blur')),
    seen(is) {
      document.visibilityState = is ? 'visible' : 'hidden';
      document.dispatchEvent(new Event('visibilitychange'));
    },
  };
}

test('a tab behind another one is hidden, in whichever order the browser says so', () => {
  const { flutter, keyboard, seen } = page();
  keyboard(false);
  assert.equal(flutter.state, 'inactive', 'another window beside it: still in view');
  seen(false);
  assert.equal(flutter.state, 'hidden');
  seen(true);
  keyboard(true);
  assert.equal(flutter.state, 'resumed');

  seen(false);
  keyboard(false);
  assert.equal(flutter.state, 'hidden');
  keyboard(true);
  seen(true);
  assert.equal(flutter.state, 'resumed');
  keyboard(false);
  assert.equal(flutter.state, 'inactive');
});

test('background.js is there before the app starts', () => {
  const index = readFileSync(new URL('../app/web/index.html', import.meta.url), 'utf8');
  const [ours, flutter] = ['background.js', 'flutter_bootstrap.js'].map(file => index.indexOf(`<script src="${file}"`));
  assert.ok(ours > 0 && ours < flutter);
  assert.doesNotMatch(index.slice(ours, index.indexOf('>', ours)), /async|defer/);
});
