// Use proxy-injected authorization or separate host-bound network secrets. Never
// accept URLs from reports or write raw diagnostic text to disk or stdout.
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { pathToFileURL } from 'node:url';

const run = promisify(execFile);
const hosts = { live: 'destinovacall.com', test: 'test.destinovacall.com' };
const path = '/api/admin/performance-reports';

// Keep credentials off the command line. Never forward a key to another domain,
// even on a redirect. An empty header leaves proxy-injected auth alone.
export function reportHeader(site, env) {
  if (!Object.hasOwn(hosts, site)) throw Error('Invalid site');
  const key = site === 'live' ? env.DESTINOVA_LIVE_KEY : env.DESTINOVA_TEST_KEY;
  if (!key) return '';
  if (/[\r\n\0]/.test(key)) throw Error('Invalid credential');
  return 'Authorization: Bearer ' + key + '\n';
}

async function read(site, suffix) {
  const header = reportHeader(site, process.env);
  const env = { ...process.env };
  delete env.DESTINOVA_LIVE_KEY;
  delete env.DESTINOVA_TEST_KEY;
  const request = run('curl', ['-q', '--silent', '--show-error', '--fail', '--max-time', '25',
    ...(header ? ['--header', '@-'] : []),
    '--max-filesize', '4194304', '--write-out', '\\n%{http_code}', 'https://' + hosts[site] + path + suffix],
    { maxBuffer: 4194400, env });
  request.child.stdin?.on('error', () => request.child.kill());
  request.child.stdin?.end(header);
  const { stdout } = await request;
  if (!stdout.endsWith('\n200')) throw Error('Unexpected HTTP response');
  return stdout.slice(0, -4);
}

export function metrics(text) {
  const values = {};
  for (const [name, pattern] of [
    ['cpuPercent', /^  App processor \(whole processor = 100%, as Task Manager\): (\d+)% average/m],
    ['memoryMB', /^  (?:App memory|Private RAM \(Task Manager\)): (\d+) MB average/m],
    ['drawsPerSecond', /^  Frames drawn: (\d+) a second average/m],
    ['hotPercent', /^  Device heat: hottest (?:normal|warm|hot|very hot); (\d+)% of readings hot/m],
    ['gpu3dPercent', /^  App graphics card, 3D: (\d+)% average/m],
    ['encoderPercent', /^  App graphics card, VideoEncode: (\d+)% average/m],
    ['decoderPercent', /^  App graphics card, VideoDecode: (\d+)% average/m],
  ]) {
    const match = pattern.exec(text);
    if (match) values[name] = Number(match[1]);
  }
  return values;
}

export async function collect(site, since, get = read) {
  if (!Object.hasOwn(hosts, site) || !Number.isFinite(since)) throw Error('Invalid site or date');
  const { reports } = JSON.parse(await get(site, ''));
  const output = [];
  for (const row of reports) {
    if (row.finished !== true || !/^[a-f0-9]{16,64}$/.test(row.id) || !(Date.parse(row.updatedAt) > since)) continue;
    if (process.env.PERF_AUTHOR && row.author !== process.env.PERF_AUTHOR) continue;
    const item = { site, id: row.id, updatedAt: new Date(row.updatedAt).toISOString(),
      platform: /^(ios|windows|android|web|macos|linux)$/i.test(row.platform) ? row.platform : 'other',
      version: /^[0-9][0-9.a-z+-]{0,39}$/i.test(row.appVersion) ? row.appVersion : 'unknown' };
    try {
      item.metrics = metrics(await get(site, '/' + row.id));
    } catch {
      item.unavailable = true;
    }
    output.push(item);
    if (output.length === 30) break;
  }
  return output;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const since = process.argv[2] ? Date.parse(process.argv[2]) : Date.now() - 24 * 3600000;
  for (const site of (process.env.PERF_SITE ? [process.env.PERF_SITE] : Object.keys(hosts))) {
    if (!Object.hasOwn(hosts, site)) throw Error('PERF_SITE must be test or live');
    try {
      const reports = await collect(site, since);
      console.log(JSON.stringify({ site, reports }));
      if (reports.some(r => r.unavailable)) process.exitCode = 1;
    } catch {
      console.error(site + ': report access unavailable. Check network access, authorization and date.');
      process.exitCode = 1;
    }
  }
}
