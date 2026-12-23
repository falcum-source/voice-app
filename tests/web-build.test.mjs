// Checks the finished website: index.html asks for the engine, the app and the fonts by name before Flutter's own
// loader does, so a Flutter upgrade that renames one, or picks another file, has to show itself here. Run by build.yml's
// web and deploy-site jobs; by hand, from the repository root, after the "flutter build web" line there.
// WEB_BUILD: another folder. SQUEEZED=1: also the squeezed files (.github/squeeze-web.mjs).
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import vm from 'node:vm';
import { brotliDecompressSync } from 'node:zlib';
import { bigFiles } from '../.github/squeeze-web.mjs';

const dir = process.env.WEB_BUILD ?? 'app/build/web';
// Without a build here there is nothing to check; where one was asked for, it has to be there.
const skip = !process.env.WEB_BUILD && !existsSync(join(dir, 'flutter_bootstrap.js')) && `no website in ${dir}`;
const read = file => readFileSync(join(dir, file), 'utf8');
const shipped = file => assert.ok(existsSync(join(dir, file)), `${file} isn't in the website`);
const site = 'https://destinova.test/';
// The list of fonts and the fonts on it: what the app asks for before its first screen, in every browser.
const fonts = skip ? [] : ['assets/FontManifest.json',
  ...JSON.parse(read('assets/FontManifest.json')).flatMap(({ fonts }) => fonts.map(font => 'assets/' + font.asset))];
const chrome = { vendor: 'Google Inc.', userAgent: 'Mozilla/5.0 (Windows NT 10.0) Chrome/143.0.0.0 Safari/537.36' };

// Opens the page in a made-up browser: the script in index.html's head, then Flutter's loader up to where it starts
// the app, then the fonts as the app asks for them. [without]: what the browser doesn't have. [validate]: what it says
// about the small WebAssembly programs the loader tries it with. [network]: the answer to a request. [fontsTaken]:
// false for an app that never asks for its fonts.
async function open({ vendor, userAgent, without = [], validate = () => true, network = () => ({ ok: true }), fontsTaken = true }) {
  const page = { fetched: [], imported: [], preloaded: [], scripts: [], answers: [], stopped: [], listeners: {}, started: false };
  const path = url => String(url).replace(site, '');
  const load = async ({ instantiateWasm }) => {
    await new Promise(done => instantiateWasm({}, done));
    return { wasmExports: {}, wasmMemory: {} };
  };
  const compileStreaming = async answer => {
    page.answers.push(await answer);
    return { instantiate: async () => ({ invokeMain: () => { page.started = true; } }) };
  };
  const window = {
    navigator: { vendor, userAgent },
    document: {
      baseURI: site,
      createElement: tag => ({ tag, getContext: () => without.includes('WebGL') ? null : {} }),
      head: { append: made => (made.tag === 'link' ? page.preloaded : page.scripts).push(path(made.href ?? made.src)) },
    },
    addEventListener: (name, run) => { page.listeners[name] = run; },
    fetch: async (url, { signal } = {}) => {
      page.fetched.push(path(url));
      signal?.addEventListener('abort', () => page.stopped.push(path(url)));
      return network(path(url));
    },
    ImageDecoder: class {},
    Intl: { v8BreakIterator: class {}, Segmenter: class {} },
    WebAssembly: {
      validate: (program, options) => validate(JSON.stringify([...program, options])),
      compileStreaming,
      instantiate: async () => ({}),
    },
    // Stands in for import(): the engine, or the app's own module.
    imported: async url => { page.imported.push(path(url)); return { default: load, compileStreaming }; },
    URL, AbortController, setTimeout, clearTimeout, console: { ...console, warn() {}, debug() {} },
  };
  for (const name of without) { delete window[name]; delete window.Intl[name]; }
  window.window = window;
  const fetch = window.fetch;
  vm.runInNewContext(read('index.html').split('</head>')[0].match(/<script>([\s\S]+?)<\/script>/)[1], window);
  page.early = [...page.fetched, ...page.preloaded].sort();
  vm.runInNewContext(read('flutter_bootstrap.js').replace(/\bimport\(/g, 'imported('), window);
  for (let i = 0; i < 20; i++) await new Promise(setImmediate);
  // As Flutter's engine does it: by their address in the site, without the site's own.
  if (fontsTaken) for (const file of fonts) page.answers.push(await window.fetch(file));
  page.asked = [...new Set([...page.fetched, ...page.imported, ...page.scripts])].sort();
  page.isPutBack = () => window.fetch === fetch;
  return page;
}

// Every way a Chrome can answer the loader's tries, one after the other: what the page did, and with which answers.
async function* chromes() {
  const programs = [];
  for (let answers = 0; answers < 2 ** Math.max(1, programs.length); answers++) {
    const validate = program => {
      if (!programs.includes(program)) programs.push(program);
      return Boolean(answers >> programs.indexOf(program) & 1);
    };
    yield [await open({ ...chrome, validate }), validate];
  }
}
// Today's Chrome: the one the loader gives the WebAssembly build.
async function current() {
  for await (const [page, validate] of chromes()) if (page.asked.includes('main.dart.wasm')) return { ...chrome, validate };
  assert.fail('No browser gets the WebAssembly build');
}

test('the list of fonts and the fonts are asked for early in every browser, once each', { skip }, async () => {
  for (const browser of [chrome, { vendor: '', userAgent: 'Mozilla/5.0 (X11; Linux x86_64; rv:146.0) Gecko/20100101 Firefox/146.0' }]) {
    const page = await open({ ...browser, validate: () => false });
    assert.deepEqual(page.early, [...fonts].sort());
    assert.deepEqual(page.fetched.filter(file => file.startsWith('assets/')).sort(), [...fonts].sort());
    assert.ok(page.answers.length && page.answers.every(answer => answer?.ok));
    assert.deepEqual(page.stopped, []);
    page.early.forEach(shipped);
  }
  // Not with a link: Safari asks for those a second time.
  const linked = [...read('index.html').matchAll(/<link rel="preload" href="([^"]+)"/g)].map(m => m[1]);
  linked.forEach(shipped);
  assert.deepEqual(linked.filter(file => fonts.includes(file)), []);
});

test('the engine and the app are asked for early, once each, and only where the loader wants them', { skip }, async () => {
  const wanted = ['canvaskit/skwasm.js', 'canvaskit/skwasm.wasm', 'main.dart.mjs', 'main.dart.wasm'];
  let got = 0;
  for await (const [page] of chromes()) {
    const wasm = page.asked.includes('main.dart.wasm');
    assert.deepEqual(page.early, [...fonts, ...wasm ? wanted : []].sort());
    if (wasm) {
      got++;
      assert.deepEqual([...page.fetched, ...page.imported].sort(), [...fonts, ...wanted].sort());
      assert.deepEqual(page.preloaded.sort(), page.imported.sort());
      assert.ok(page.started);
    }
    assert.ok(page.isPutBack());
    page.asked.forEach(shipped);
  }
  assert.equal(got, 1);
});

test('browsers with the larger engine or the JavaScript build ask only for the fonts early', { skip }, async () => {
  const today = await current();
  const others = {
    Firefox: { ...today, vendor: '', userAgent: 'Mozilla/5.0 (X11; Linux x86_64; rv:146.0) Gecko/20100101 Firefox/146.0' },
    Safari: { ...today, vendor: 'Apple Computer, Inc.', userAgent: 'Mozilla/5.0 (Macintosh) Version/26.0 Safari/605.1.15' },
    'Chrome over http': { ...today, without: ['ImageDecoder'] },
    'Chrome without v8BreakIterator': { ...today, without: ['v8BreakIterator'] },
    'Chrome without Segmenter': { ...today, without: ['Segmenter'] },
  };
  for (const [name, browser] of Object.entries(others)) {
    const page = await open(browser);
    assert.deepEqual(page.early, [...fonts].sort(), name);
    assert.ok(page.asked.some(file => /^main\.dart\./.test(file)) && page.isPutBack(), name);
    page.asked.forEach(shipped);
  }
});

test('a file that failed early is asked for again', { skip }, async () => {
  const today = await current();
  for (const failed of [() => ({ ok: false, status: 502 }), () => { throw new TypeError('Failed to fetch'); }]) {
    const seen = new Set();
    const network = file => seen.has(file) ? { ok: true } : (seen.add(file), failed());
    const page = await open({ ...today, network });
    const files = ['canvaskit/skwasm.wasm', 'main.dart.wasm', ...fonts];
    assert.deepEqual(page.fetched.sort(), [...files, ...files].sort());
    assert.deepEqual(page.answers, files.map(() => ({ ok: true })));
    assert.ok(page.started && page.isPutBack());
  }
});

test('without WebGL, or when they were never taken, the early files are stopped', { skip }, async () => {
  const today = await current();
  const page = await open({ ...today, without: ['WebGL'] });
  assert.deepEqual(page.scripts, ['main.dart.js']);
  assert.deepEqual(page.stopped.sort(), ['canvaskit/skwasm.wasm', 'main.dart.wasm']);
  assert.ok(page.isPutBack());
  page.asked.forEach(shipped);
  const never = await open({ ...today, fontsTaken: false });
  assert.ok(!never.isPutBack());
  never.listeners['flutter-first-frame']();
  assert.deepEqual(never.stopped.sort(), [...fonts].sort());
  assert.ok(never.isPutBack());
  // And the ones the loader takes never are.
  const usual = await open(today);
  usual.listeners['flutter-first-frame']();
  assert.deepEqual(usual.stopped, []);
});

test('every big file is there squeezed too, and opens to the same', { skip: skip || !process.env.SQUEEZED && 'not squeezed here' }, () => {
  const files = bigFiles(dir);
  for (const file of ['main.dart.wasm', 'main.dart.js', 'canvaskit/skwasm.wasm']) assert.ok(files.includes(join(dir, file)), file);
  for (const file of files) {
    assert.ok(existsSync(file + '.br'), `${file} isn't squeezed`);
    assert.ok(brotliDecompressSync(readFileSync(file + '.br')).equals(readFileSync(file)), `${file}.br is another file`);
  }
});
