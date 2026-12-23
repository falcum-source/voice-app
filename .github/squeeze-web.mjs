// The website's big files squeezed as small as they go (file.br next to each), once per build instead of lightly on
// every request: the server sends these to browsers that can open them (most), so the site loads faster. Run by the
// web job of build.yml, one file per processor core at a time:
//   UV_THREADPOOL_SIZE=$(nproc) node .github/squeeze-web.mjs app/build/web
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { brotliCompress, constants } from 'node:zlib';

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

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const squeeze = promisify(brotliCompress);
  await Promise.all(bigFiles(process.argv[2]).map(async file => {
    const data = readFileSync(file);
    const params = { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_SIZE_HINT]: data.length };
    const br = await squeeze(data, { params });
    writeFileSync(file + '.br', br);
    console.log(file, data.length, '->', br.length);
  }));
}
