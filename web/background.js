// The website's tab while nobody looks at it, and its sounds while none of them plays.
(() => {
  // A tab that goes behind another one is hidden and no longer has the keyboard, and the browser may say so in either
  // order. Flutter goes by what it heard last: told about the keyboard last, it took the tab for one still in view, and
  // the app never heard that nobody sees it. So a hidden page doesn't pass that on. Back in view, Flutter hears so.
  addEventListener('blur', event => {
    if (event.target === window && document.visibilityState === 'hidden') event.stopImmediatePropagation();
  }, true);

  // The chimes, the ringtone, each soundboard sound and the voice messages have a Web Audio engine of their own (the
  // audioplayers plugin makes them), and from its first sound on every one of them went on working in silence, hundreds
  // of times a second, for as long as the page was open. Now one with nothing to play rests two seconds later and goes
  // on the moment something plays: the sound waits for its engine, so its start isn't lost. None is ever closed.
  const Engine = window.AudioContext;
  if (!Engine || !rests(navigator)) return;
  const engines = new WeakMap();
  const connect = Engine.prototype.createMediaElementSource;
  Engine.prototype.createMediaElementSource = function (sound) {
    const engine = this;
    const now = engines.get(engine) ?? { playing: new Set(), timer: 0 };
    engines.set(engine, now);
    const quiet = () => {
      now.playing.delete(sound);
      clearTimeout(now.timer);
      if (now.playing.size) return;
      now.timer = setTimeout(() => {
        if (engine.state === 'running') engine.suspend().catch(() => {});
      }, 2000);
    };
    sound.addEventListener('play', () => {
      now.playing.add(sound);
      clearTimeout(now.timer);
      // Asked for also when it says it's running: a rest asked for a moment ago may not have happened yet.
      if (engine.state !== 'closed') engine.resume().catch(() => {});
    });
    for (const over of ['pause', 'ended', 'emptied', 'error']) sound.addEventListener(over, quiet);
    quiet();
    return connect.apply(engine, arguments);
  };

  // Where it was listened to: Chrome, Edge and the like, and Firefox, on a computer. Safari and phones have more rules
  // about sound that starts without a tap. (playCallSound in track_volume_web.dart goes by the same.)
  function rests({ vendor, userAgent }) {
    return (vendor === 'Google Inc.' || /Firefox\//.test(userAgent)) && !/Android/.test(userAgent);
  }
})();
