// node --test tests/web-background.test.mjs (Node 22+). app/web/background.js in a made-up page.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../app/web/background.js', import.meta.url), 'utf8');

const chrome = {
  vendor: 'Google Inc.',
  userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
};

function page({ navigator = chrome, AudioContext, clock = {} } = {}) {
  const window = Object.assign(new EventTarget(), { AudioContext });
  const document = new EventTarget();
  document.visibilityState = 'visible';
  vm.runInNewContext(script, {
    window, document, navigator, addEventListener: window.addEventListener.bind(window), WeakMap, Set, ...clock,
  });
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

// A page with sounds in it, on a clock of its own. An engine does what it's told a moment later, as a browser's does.
function sounds(navigator) {
  let now = 0, id = 0;
  const waiting = new Map();
  const clock = {
    setTimeout(run, ms) { waiting.set(++id, { run, at: now + ms }); return id; },
    clearTimeout(timer) { waiting.delete(timer); },
  };
  class AudioContext {
    state = 'running';
    log = [];
    set(state) {
      this.log.push(state);
      if (this.state === 'closed') return Promise.reject(new Error('closed'));
      clock.setTimeout(() => { if (this.state !== 'closed') this.state = state; }, 5);
      return Promise.resolve();
    }
    suspend() { return this.set('suspended'); }
    resume() { return this.set('running'); }
    close() { this.state = 'closed'; }
    createMediaElementSource(sound) { return { engine: this, sound }; }
  }
  const it = page({ navigator, AudioContext, clock });
  return {
    ...it,
    AudioContext,
    // [ms] go by: the timers due then run, in their order.
    pass(ms) {
      const until = now + ms;
      for (;;) {
        const [next] = [...waiting].filter(([, { at }]) => at <= until).sort((a, b) => a[1].at - b[1].at || a[0] - b[0]);
        if (!next) break;
        waiting.delete(next[0]);
        now = next[1].at;
        next[1].run();
      }
      now = until;
    },
    sound(engine) {
      const sound = new EventTarget();
      const source = engine.createMediaElementSource(sound);
      assert.deepEqual(source, { engine, sound }, 'the browser still connects it');
      return name => sound.dispatchEvent(new Event(name));
    },
  };
}

test('a sound\'s engine rests two seconds after the last sound, and goes on with the next', () => {
  const { AudioContext, pass, sound } = sounds();
  const engine = new AudioContext();
  const first = sound(engine);
  first('play');
  pass(60000);
  assert.equal(engine.state, 'running', 'a ringtone, or a long voice message');
  first('pause');
  first('ended');
  pass(1990);
  assert.equal(engine.state, 'running');
  pass(20);
  assert.equal(engine.state, 'suspended');
  first('play');
  pass(5);
  assert.equal(engine.state, 'running');
  // A new sound takes the old one's place: the old one's end comes after the new one's start.
  const second = sound(engine);
  second('play');
  first('pause');
  first('emptied');
  first('error');
  pass(60000);
  assert.equal(engine.state, 'running');
  second('ended');
  pass(1500);
  second('play');
  pass(1500);
  assert.equal(engine.state, 'running');
  second('ended');
  pass(2010);
  assert.equal(engine.state, 'suspended');
  // Each player has its own.
  const other = new AudioContext();
  sound(other)('play');
  pass(5000);
  assert.deepEqual([engine.state, other.state], ['suspended', 'running']);
});

test('an engine rests however its last sound came to an end', () => {
  // Stopped or paused, played to its end, taken away for another file, or one that can't be played.
  for (const over of ['pause', 'ended', 'emptied', 'error']) {
    const { AudioContext, pass, sound } = sounds();
    const engine = new AudioContext();
    const one = sound(engine);
    one('play');
    pass(3000);
    assert.equal(engine.state, 'running');
    one(over);
    pass(2010);
    assert.equal(engine.state, 'suspended', over);
  }
});

test('a sound that starts at the very moment its engine is put to rest is heard', () => {
  for (const after of [1999, 2000, 2001, 2003, 2005, 2006]) {
    const { AudioContext, pass, sound } = sounds();
    const engine = new AudioContext();
    const chime = sound(engine);
    chime('play');
    chime('ended');
    pass(after);
    chime('play');
    pass(10);
    assert.equal(engine.state, 'running', `${after} ms after the last one`);
    pass(60000);
    assert.equal(engine.state, 'running');
  }
});

test('an engine that got ready but never played rests too, and a closed one is left alone', () => {
  const { AudioContext, pass, sound } = sounds();
  const engine = new AudioContext();
  const chime = sound(engine);
  pass(2010);
  assert.equal(engine.state, 'suspended');
  engine.close();
  const before = engine.log.length;
  chime('play');
  chime('pause');
  pass(5000);
  assert.equal(engine.log.length, before);
  assert.equal(engine.state, 'closed');
  // One the browser hasn't let start yet (nobody clicked) is the browser's to start.
  const held = new AudioContext();
  held.state = 'suspended';
  sound(held);
  pass(5000);
  assert.deepEqual(held.log, []);
});

test('Safari and phones keep their engines as they were, and a browser without them opens the page', () => {
  const apple = 'Apple Computer, Inc.', google = 'Google Inc.';
  const rests = (vendor, userAgent) => {
    const { AudioContext, pass, sound } = sounds({ vendor, userAgent });
    const engine = new AudioContext();
    const chime = sound(engine);
    chime('play');
    chime('ended');
    pass(60000);
    if (engine.state === 'running') assert.deepEqual(engine.log, []);
    return engine.state === 'suspended';
  };
  assert.ok(rests(google, chrome.userAgent));
  assert.ok(rests(google, chrome.userAgent + ' Edg/143.0.0.0'));
  assert.ok(rests('', 'Mozilla/5.0 (X11; Linux x86_64; rv:150.0) Gecko/20100101 Firefox/150.0'));
  assert.ok(!rests(apple, 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15'));
  assert.ok(!rests(apple, 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/143.0.0.0 Mobile/15E148 Safari/604.1'));
  assert.ok(!rests(google, 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36'));
  assert.ok(!rests('', 'Mozilla/5.0 (Android 15; Mobile; rv:150.0) Gecko/150.0 Firefox/150.0'));
  const { flutter, seen } = page();
  seen(false);
  assert.equal(flutter.state, 'hidden');
});

test('background.js is there before the app starts', () => {
  const index = readFileSync(new URL('../app/web/index.html', import.meta.url), 'utf8');
  const [ours, flutter] = ['background.js', 'flutter_bootstrap.js'].map(file => index.indexOf(`<script src="${file}"`));
  assert.ok(ours > 0 && ours < flutter);
  assert.doesNotMatch(index.slice(ours, index.indexOf('>', ours)), /async|defer/);
});
