// Checks pictures for sexual content before they go up: profile pictures, and pictures in server channels and in DMs
// that aren't end-to-end encrypted yet (encrypted ones can't be seen by the server; reports cover those).
//
// It uses nsfwjs, an open-source picture classifier that runs here on the server (nothing is sent anywhere else), on
// TensorFlow's plain JavaScript backend: about a second per picture, one at a time. It tells apart drawings, neutral
// pictures, "sexy" ones, porn and hentai. Animated GIFs are checked at their first, middle and last frame.
//
// Its packages are optional: if they aren't installed (or fail to load), pictures go up unchecked and the server logs
// it once. Off unless SCAN_PICTURES=1 (it slowed the whole server down on the current hosting).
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
 * picture is then let through).
 */
export function pictureScanner({ enabled = true, log = console } = {}) {
  let loaded = null;
  let ready = false; // the model has loaded
  let queue = Promise.resolve();
  const load = async () => {
    const tf = await import('@tensorflow/tfjs');
    const nsfw = await import('nsfwjs');
    const sharp = (await import('sharp')).default;
    await tf.setBackend('cpu');
    const model = await nsfw.load('MobileNetV2');
    ready = true;
    return { tf, sharp, model };
  };
  async function classify(bytes) {
    const { tf, sharp, model } = await (loaded ??= load());
    const pages = Math.max(1, (await sharp(bytes, { animated: true }).metadata()).pages ?? 1);
    const frames = [...new Set([0, Math.floor(pages / 2), pages - 1])];
    let worst = null;
    for (const page of frames) {
      const { data, info } = await sharp(bytes, { page }).resize(224, 224, { fit: 'fill' }).removeAlpha().raw()
        .toBuffer({ resolveWithObject: true });
      const tensor = tf.tensor3d(new Uint8Array(data), [info.height, info.width, 3], 'int32');
      try {
        const scores = Object.fromEntries((await model.classify(tensor, 5)).map(p => [p.className, p.probability]));
        const result = verdictOf(scores);
        if (!worst || result.explicit + result.sexy / 2 > worst.explicit + worst.sexy / 2) worst = result;
      } finally {
        tensor.dispose();
      }
    }
    return worst;
  }
  return {
    get enabled() { return enabled; },
    /** true: working; false: off or couldn't start; 'loading': still starting. */
    get status() { return !enabled ? false : ready ? true : 'loading'; },
    /** Loads the model now rather than at the first picture, so a missing package shows up in /api/health at once. */
    async warm() {
      if (!enabled) return;
      try {
        await (loaded ??= load());
      } catch (error) {
        enabled = false;
        log.error?.('Picture checking is off, it couldn’t start:', error.message);
      }
    },
    async check(bytes) {
      if (!enabled) return null;
      const run = queue.then(() => classify(bytes));
      queue = run.catch(() => {});
      try {
        return await run;
      } catch (error) {
        // Not installed or couldn't start: pictures go up unchecked from now on. One bad picture: just that one.
        if (!(await loaded?.then(() => true, () => false))) {
          enabled = false;
          log.error?.('Picture checking is off, it couldn’t start:', error.message);
        }
        return null;
      }
    },
  };
}
