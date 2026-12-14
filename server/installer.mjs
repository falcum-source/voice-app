// The test installer can exceed GitHub's 100 MiB per-file limit. Serve the
// verified deployment parts as one download without buffering the installer
// in RAM, modifying the checkout or breaking browser download resumption.
import { createReadStream } from 'node:fs';
import { readdir, stat } from 'node:fs/promises';
import { join } from 'node:path';
import { pipeline } from 'node:stream/promises';

export function installerRoute(app, webDir) {
  const folder = join(webDir, 'downloads');
  app.get('/downloads/DestinovaSetup.exe', async (req, res, next) => {
    let names;
    try {
      names = (await readdir(folder)).filter(name => /^DestinovaSetup\.exe\.part\d{3}$/.test(name)).sort();
    } catch (e) {
      if (e.code === 'ENOENT') return next();
      throw e;
    }
    if (!names.length) return next(); // express.static handles ordinary installers.
    const parts = await Promise.all(names.map(async name => {
      const file = join(folder, name);
      return { file, size: (await stat(file)).size };
    }));
    const total = parts.reduce((sum, part) => sum + part.size, 0);
    res.set({ 'Accept-Ranges': 'bytes', 'Cache-Control': 'no-cache' });
    // With no matching validator, If-Range always needs a fresh full download.
    const ranges = req.get('if-range') ? undefined : req.range(total);
    if (ranges === -1) return res.status(416).set('Content-Range', 'bytes */' + total).end();
    const partial = ranges?.type === 'bytes' && ranges.length === 1;
    const { start, end } = partial ? ranges[0] : { start: 0, end: total - 1 };
    if (partial) res.status(206).set('Content-Range', `bytes ${start}-${end}/${total}`);
    res.attachment('DestinovaSetup.exe').set('Content-Length', String(end - start + 1));
    if (req.method === 'HEAD') return res.end();
    async function* bytes() {
      let offset = 0;
      for (const { file, size } of parts) {
        if (offset > end) break;
        if (offset + size > start) {
          yield* createReadStream(file, { start: Math.max(0, start - offset), end: Math.min(size - 1, end - offset) });
        }
        offset += size;
      }
    }
    try { await pipeline(bytes(), res); } catch (e) { if (!res.destroyed) throw e; }
  });
}
