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
import { Worker } from 'node:worker_threads';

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

/**
 * A picture checker: `check(bytes)` gives { explicit, sexy, verdict }, or null when checking isn't available (the
 * picture is then let through). The model runs in a worker thread (scanner-worker.mjs), one picture at a time.
 */
export function pictureScanner({ enabled = true, log = console, timeoutMs = 30e3 } = {}) {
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
  const loading = () => ask('load', null, 5 * 60e3).then(result => {
    if (!result) return off('the model didn’t load');
    ready = true;
    if (result.backend !== backend) {
      backend = result.backend;
      if (backend !== 'tensorflow') log.log?.('Picture checking uses the slower JavaScript version (@tensorflow/tfjs-node isn’t installed).');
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
        return enabled ? ask('check', bytes, timeoutMs) : null;
      });
      queue = run.catch(() => {});
      return run.catch(() => null);
    },
    /** Stops the thread (tests). */
    close() { worker?.terminate(); },
  };
}
