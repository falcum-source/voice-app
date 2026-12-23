// The website's big files squeezed as small as they go (file.br next to each), once per build instead of lightly on
// every request: the server sends these to browsers that can open them (most), so the site loads faster. Run by the
// web job of build.yml, one file per processor core at a time:
//   UV_THREADPOOL_SIZE=$(nproc) node .github/squeeze-web.mjs app/build/web
// SQUEEZE_CACHE: a folder to keep the squeezed copies of Flutter's own engines in, by their content. They're more than
// half of the work and the same in every build with the same Flutter. The app's own files are always squeezed.
import { createHash } from 'node:crypto';
import { mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { brotliCompress, brotliDecompressSync, constants } from 'node:zlib';

// The biggest first: the app itself takes longest, and everything waited for it when it started last (by name).
export function bigFiles(dir) {
  return readdirSync(dir, { withFileTypes: true, recursive: true })
    .filter(e => e.isFile() && /\.(wasm|m?js|json|otf|ttf)$/.test(e.name))
    .map(e => join(e.parentPath, e.name))
    .map(file => ({ file, size: statSync(file).size }))
    .filter(({ size }) => size >= 1024)
    .sort((a, b) => b.size - a.size)
    .map(({ file }) => file);
}

// The kept copy of [data], or null without one. One that no longer opens to the same is as good as none.
function kept(copy, data) {
  try {
    const br = readFileSync(copy);
    return brotliDecompressSync(br).equals(data) ? br : null;
  } catch { return null; }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const squeeze = promisify(brotliCompress);
  const [dir, cache] = [process.argv[2], process.env.SQUEEZE_CACHE];
  if (cache) mkdirSync(cache, { recursive: true });
  await Promise.all(bigFiles(dir).map(async file => {
    const data = readFileSync(file);
    const engine = cache && relative(dir, file).startsWith('canvaskit' + sep);
    const copy = engine && join(cache, createHash('sha256').update(data).digest('hex') + '.br');
    let br = engine && kept(copy, data);
    const again = br ? ' (kept)' : '';
    if (!br) {
      const params = { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_SIZE_HINT]: data.length };
      br = await squeeze(data, { params });
      if (engine) {
        // Whole or not at all, should this be stopped halfway.
        writeFileSync(copy + '.new', br);
        renameSync(copy + '.new', copy);
      }
    }
    writeFileSync(file + '.br', br);
    console.log(file, data.length, '->', br.length + again);
  }));
}
