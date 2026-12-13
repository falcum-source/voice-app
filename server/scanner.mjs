// Checks pictures for sexual content before they go up: profile pictures, and pictures in server channels and in DMs
// that aren't end-to-end encrypted yet (encrypted ones can't be seen by the server; reports cover those).
//
// It uses nsfwjs, an open-source picture classifier that runs here on the server (nothing is sent anywhere else), on
// TensorFlow (native when @tensorflow/tfjs-node is installed: about 0.05 s a picture; else plain JavaScript, about
// 1 s) in a thread of its own (scanner-worker.mjs), so it never holds up the rest of the server; one picture at a time.
// It tells apart drawings, neutral pictures, "sexy" ones, porn and hentai. Animated GIFs are checked at their first, middle and last frame.
//
// Its packages are optional: if they aren't installed (or fail to load), pictures go up unchecked and the server logs
// it once. Off unless SCAN_PICTURES=1. Videos are checked from a few of their frames (see media.mjs).
//
// When the Rust copy is there (picture-check/: a small Rust program, built by the build workflow), it's used instead of
// TensorFlow, with a better model: Marqo's nsfw-image-detection-384 (a small ViT, Apache licence), which only says how
// likely a picture is NSFW. nsfwjs's model refused plenty of harmless pictures (abstract art, a hamster, portraits);
// this one scores those low. Pictures are read and shrunk here, by sharp (384 x 384, the middle of the picture, as the
// model was trained); the program only runs the model. Without it (or sharp), the TensorFlow thread below runs
// (nsfwjs). The program also runs nsfwjs's model (nsfw_mobilenet_v2.onnx, the same scores as TensorFlow) on each frame
// beside the ViT one: a frame is only flagged as far as both agree, as the ViT model scores harmless anime high.
import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { Worker } from 'node:worker_threads';

// nsfwjs's scores (the TensorFlow thread):
const BLOCK = 0.8; // porn + hentai at least this: refused
const REVIEW = 0.4; // porn + hentai at least this, or "sexy" at least REVIEW_SEXY: let through, and reported for review
const REVIEW_SEXY = 0.85;

/** Scores a picture: { explicit, sexy, verdict: 'ok' | 'review' | 'block' }. */
export function verdictOf(scores) {
  const explicit = (scores.Porn ?? 0) + (scores.Hentai ?? 0);
  const sexy = scores.Sexy ?? 0;
  const verdict = explicit >= BLOCK ? 'block' : explicit >= REVIEW || sexy >= REVIEW_SEXY ? 'review' : 'ok';
  return { explicit: Math.round(explicit * 100) / 100, sexy: Math.round(sexy * 100) / 100, verdict };
}

// The ViT model's NSFW score (it was trained with label smoothing, so a sure call is about 0.95, not 1):
const VIT_BLOCK = 0.85;
const VIT_REVIEW = 0.7;

/** The same for the ViT model's NSFW score: `sexy` is always 0 (it has no such class). */
export function verdictOfNsfw(nsfw) {
  const verdict = nsfw >= VIT_BLOCK ? 'block' : nsfw >= VIT_REVIEW ? 'review' : 'ok';
  return { explicit: Math.round(nsfw * 100) / 100, sexy: 0, verdict, nsfwOnly: true };
}

const MODELS = {
  vit: { file: 'nsfw_vit_tiny_384.onnx', side: 384, fit: 'cover', kernel: 'cubic', verdict: ([nsfw]) => verdictOfNsfw(nsfw) },
  mobilenet: { file: 'nsfw_mobilenet_v2.onnx', side: 224, fit: 'fill', kernel: 'lanczos3',
    verdict: values => verdictOf(Object.fromEntries(['Drawing', 'Hentai', 'Neutral', 'Porn', 'Sexy'].map((name, i) => [name, values[i]]))) },
};

/**
 * The Rust program and its model, if they're there: next to the server (deploy) or built in picture-check/target.
 * `kind`: 'vit' (used by the server) or 'mobilenet' (nsfwjs's, for the test that compares it with TensorFlow).
 */
export function findPictureCheck(kind = 'vit') {
  const at = path => fileURLToPath(new URL(path, import.meta.url));
  const model = at(`./picture-check/model/${MODELS[kind].file}`);
  const bin = [at('./picture-check/picture-check'), at('./picture-check/target/release/picture-check')].find(existsSync);
  return bin && existsSync(model) ? { bin, model, kind } : null;
}

// One copy of the Rust program running one model: run(pixels) gives its scores (null when it stopped).
function modelProcess({ bin, model, kind }, { log }) {
  let child = null;
  let starting = null;
  const start = () => starting ??= (async () => {
    const c = spawn(bin, [model, String(MODELS[kind].side)], { stdio: ['pipe', 'pipe', 'pipe'] });
    const lines = [];
    const waiting = [];
    let rest = '';
    const gone = () => {
      if (child?.c === c) child = null;
      starting = null;
      for (const wait of waiting.splice(0)) wait(null);
    };
    c.stdout.setEncoding('utf8');
    c.stdout.on('data', data => {
      rest += data;
      for (let i; (i = rest.indexOf('\n')) >= 0; rest = rest.slice(i + 1)) {
        const line = rest.slice(0, i);
        const wait = waiting.shift();
        if (wait) wait(line); else lines.push(line);
      }
    });
    c.stderr.on('data', data => log.error?.('The picture check:', String(data).trim()));
    c.on('error', gone);
    c.on('exit', gone);
    c.stdin.on('error', () => {});
    c.unref();
    for (const s of [c.stdin, c.stdout, c.stderr]) s.unref?.();
    const next = () => lines.length ? Promise.resolve(lines.shift()) : new Promise(resolve => waiting.push(resolve));
    child = { c, next };
    if ((await next()) !== 'ready') throw new Error('the Rust picture check didn’t start');
    return child;
  })().catch(error => { starting = null; throw error; });
  return {
    start,
    async run(pixels) {
      const { c, next } = await start();
      c.stdin.write(pixels);
      const line = await next();
      return line == null ? null : line.split(' ').map(Number);
    },
    kill: () => child?.c.kill(),
  };
}

const SEVERITY = { ok: 0, review: 1, block: 2 };
// Which of two results is worse (a picture's frames: the worst counts).
const worse = (a, b) => {
  if (!a || !b) return a ?? b;
  const by = SEVERITY[b.verdict] - SEVERITY[a.verdict] || (b.explicit + b.sexy / 2) - (a.explicit + a.sexy / 2);
  return by > 0 ? b : a;
};

// The Rust program, one picture at a time: ask() answers like the TensorFlow thread does ({ backend } for 'load', the
// worst frame's verdict for 'check', null when it fails or takes too long; a model that can't start calls off()).
// [second]: nsfwjs's model, run on each frame too. A frame is only flagged as far as both models agree (the milder
// verdict of the two): the ViT model scores plenty of harmless drawings and anime high (a smiling anime girl at
// 0.94), where nsfwjs's model, which tells drawings from hentai, scores them near 0. Explicit pictures, drawn or not,
// score high on both.
function rustAsker(main, { log, off, second = null }) {
  const models = [main, second].filter(Boolean).map(spec => ({ spec, process: modelProcess(spec, { log }) }));
  let sharp = null;
  const start = async () => {
    sharp ??= (await import('sharp')).default;
    for (const m of models) await m.process.start();
  };

  const classify = async bytes => {
    await start();
    let pages;
    try {
      pages = Math.max(1, (await sharp(bytes, { animated: true }).metadata()).pages ?? 1);
    } catch {
      return null; // not a picture sharp can read: just that picture
    }
    let worst = null;
    for (const page of [...new Set([0, Math.floor(pages / 2), pages - 1])]) {
      let frame = null;
      for (const { spec, process } of models) {
        const { side, fit, kernel, verdict } = MODELS[spec.kind];
        const { data } = await sharp(bytes, { page }).resize(side, side, { fit, kernel }).removeAlpha().raw()
          .toBuffer({ resolveWithObject: true });
        const values = await process.run(data);
        if (values == null) return null;
        const result = verdict(values);
        // The first model's scores are the ones shown; the second can only make the verdict milder.
        frame = !frame ? result
          : SEVERITY[result.verdict] < SEVERITY[frame.verdict] ? { ...frame, verdict: result.verdict } : frame;
      }
      worst = worse(worst, frame);
    }
    return worst;
  };

  return {
    ask: (kind, bytes, ms) => new Promise(resolve => {
      const timer = setTimeout(() => {
        log.error?.('The picture check took too long; that picture went through unchecked.');
        for (const m of models) m.process.kill();
        resolve(null);
      }, ms);
      const done = result => { clearTimeout(timer); resolve(result); };
      if (kind === 'load') {
        start().then(() => done({ backend: 'rust' }), error => { done(null); off(error.message); });
      } else {
        classify(Buffer.from(bytes)).then(done, () => done(null));
      }
    }),
    close: () => { for (const m of models) m.process.kill(); },
  };
}

/**
 * A picture checker: `check(bytes)` gives { explicit, sexy, verdict }, or null when checking isn't available (the
 * picture is then let through). The model runs in a worker thread (scanner-worker.mjs), one picture at a time.
 */
// [second]: nsfwjs's model in the Rust program, run alongside the ViT one (see rustAsker), when it's there.
export function pictureScanner({ enabled = true, log = console, timeoutMs = 30e3, rust = findPictureCheck(),
  second = rust?.kind === 'vit' ? findPictureCheck('mobilenet') : null } = {}) {
  let worker = null;
  let ready = false; // the model has loaded
  let backend = null; // 'tensorflow' (native, fast) or 'cpu'
  let queue = Promise.resolve();
  let warming = null;
  let nextId = 0;
  const waiting = new Map();
  const off = message => {
    if (!enabled) return;
    enabled = false;
    log.error?.('Picture checking is off, it couldn’t start:', message);
    worker?.terminate();
    rustCheck?.close();
  };
  const start = () => {
    if (worker) return worker;
    worker = new Worker(new URL('./scanner-worker.mjs', import.meta.url));
    worker.unref();
    worker.on('message', ({ id, result, error, broken }) => {
      const wait = waiting.get(id);
      waiting.delete(id);
      if (!wait) return;
      if (broken) off(error);
      wait(error ? null : result);
    });
    const gone = error => {
      worker = null;
      ready = false;
      warming = null;
      for (const wait of waiting.values()) wait(null);
      waiting.clear();
      if (error) log.error?.('The picture check stopped:', error.message);
    };
    worker.on('error', gone);
    worker.on('exit', () => gone());
    return worker;
  };
  // Asks the worker; null when it fails or takes too long (then it's restarted for the next picture).
  const ask = (kind, bytes, ms) => new Promise(resolve => {
    const id = ++nextId;
    let timer;
    waiting.set(id, result => { clearTimeout(timer); resolve(result); });
    timer = setTimeout(() => {
      if (!waiting.delete(id)) return;
      log.error?.('The picture check took too long; that picture went through unchecked.');
      worker?.terminate();
      resolve(null);
    }, ms);
    try {
      const w = start();
      if (kind === 'load') return w.postMessage({ id, kind });
      const copy = new Uint8Array(bytes); // its own memory, handed over to the thread
      w.postMessage({ id, kind, bytes: copy }, [copy.buffer]);
    } catch (error) {
      waiting.get(id)?.(null);
      off(error.message);
    }
  });
  const rustCheck = rust ? rustAsker(rust, { log, off: message => off(message), second }) : null;
  const askAny = (kind, bytes, ms) => rustCheck ? rustCheck.ask(kind, bytes, ms) : ask(kind, bytes, ms);
  const loading = () => askAny('load', null, 5 * 60e3).then(result => {
    if (!result) return off('the model didn’t load');
    ready = true;
    if (result.backend !== backend) {
      backend = result.backend;
      if (backend === 'cpu') log.log?.('Picture checking uses the slower JavaScript version (@tensorflow/tfjs-node isn’t installed).');
    }
  });
  return {
    get enabled() { return enabled; },
    /** true: working; false: off or couldn't start; 'loading': still starting. */
    get status() { return !enabled ? false : ready ? true : 'loading'; },
    get backend() { return backend; },
    /** Loads the model now rather than at the first picture, so a missing package shows up in /api/health at once. */
    async warm() {
      if (!enabled) return;
      await (warming ??= loading());
    },
    async check(bytes) {
      if (!enabled) return null;
      const run = queue.then(async () => {
        if (!ready) await (warming ??= loading());
        return enabled ? askAny('check', bytes, timeoutMs) : null;
      });
      queue = run.catch(() => {});
      return run.catch(() => null);
    },
    /** Stops the thread (tests). */
    close() { worker?.terminate(); rustCheck?.close(); },
  };
}
