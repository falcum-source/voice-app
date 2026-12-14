const fs = require('node:fs');
const {pathToFileURL} = require('node:url');
const script = require.resolve('../../web/app-core.js');
globalThis.window = globalThis;
globalThis.document = {currentScript: {src: pathToFileURL(script).href}};
globalThis.fetch = async url => new Response(fs.readFileSync(url));
const ready = new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error('WebAssembly did not load')), 5000);
  Object.defineProperty(globalThis, 'destinovaAppV1', {
    configurable: true,
    set(value) {
      Object.defineProperty(globalThis, 'destinovaAppV1', { value });
      clearTimeout(timer);
      resolve();
    },
  });
});
require(script);
ready.then(async () => {
  const script = process.argv[2];
  if (script.endsWith('.mjs')) {
    const {compile} = await import(pathToFileURL(script));
    const app = await compile(fs.readFileSync(script.replace(/\.mjs$/, '.wasm')));
    (await app.instantiate({})).invokeMain();
  } else {
    require(script);
  }
});
