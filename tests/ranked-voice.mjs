// With a local livekit-server --dev --bind 127.0.0.1, run node tests/ranked-voice.mjs.
// Only a fresh in-memory test site and two disposable sign-ins are used.
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createApp } from '../server/app.mjs';
import { openDatabase } from '../server/db.mjs';
import { liveKit } from '../server/livekit.mjs';

const kit = liveKit({ url: 'ws://127.0.0.1:7880', apiKey: 'devkey', apiSecret: 'secret' });
if (await kit.status() !== 'ok') throw new Error('Start LiveKit in dev mode on localhost first.');
const app = createApp({ db: openDatabase(':memory:'), liveKit: kit, accountsFrom: 'https://example.invalid',
  mail: { ready: false, trustTestOwners: true }, adminEmails: ['alice@example.com', 'bobby@example.com'] });
const server = createServer((req, res) => {
  const origin = req.headers.origin;
  if (!/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin)) { res.writeHead(403).end(); return; }
  res.setHeader('Access-Control-Allow-Origin', origin);
  res.setHeader('Access-Control-Allow-Headers', req.headers['access-control-request-headers'] ?? 'authorization,content-type');
  if (req.method === 'OPTIONS') res.writeHead(204).end();
  else app(req, res);
}).listen(0, '127.0.0.1');
await once(server, 'listening');
const child = spawn('flutter', ['test', '--no-pub', '--platform', 'chrome', '-r', 'expanded',
  '--dart-define=RANKED_TEST_PORT=' + server.address().port, 'test/ranked_voice_browser_test.dart'],
{ cwd: new URL('../app/', import.meta.url), stdio: 'inherit' });
const [code] = await once(child, 'exit');
server.close();
process.exitCode = code ?? 1;
