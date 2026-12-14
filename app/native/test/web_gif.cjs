// Run the Dart web binding in Node with a same-origin file response.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
globalThis.self = globalThis.window = globalThis;
let requests = 0;
globalThis.fetch = async url => {
  assert.equal(url, 'gif-palette-v1.wasm');
  requests++;
  if (process.argv[3] === 'fallback') return new Response(null, {status: 404});
  return new Response(fs.readFileSync(path.join(__dirname, '../../web', url)));
};
const file = process.argv[2];
if (file.endsWith('.js')) {
  require(file);
} else {
  (async () => {
    const dart = await import(pathToFileURL(file + '.mjs'));
    const app = await dart.compile(fs.readFileSync(file + '.wasm'));
    const instance = await app.instantiate({});
    instance.invokeMain();
  })();
}
process.on('beforeExit', () => assert.equal(requests, 1));
