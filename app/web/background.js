// The website's tab while nobody looks at it.
(() => {
  // A tab that goes behind another one is hidden and no longer has the keyboard, and the browser may say so in either
  // order. Flutter goes by what it heard last: told about the keyboard last, it took the tab for one still in view, and
  // the app never heard that nobody sees it. So a hidden page doesn't pass that on. Back in view, Flutter hears so.
  addEventListener('blur', event => {
    if (event.target === window && document.visibilityState === 'hidden') event.stopImmediatePropagation();
  }, true);
})();
