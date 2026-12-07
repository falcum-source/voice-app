// Starts the API (and the browser version, once built) on PORT.
// Settings come from environment variables; see .env.example.
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createApp } from './app.mjs';
import { openDatabase, startBackups } from './db.mjs';
import { liveKit } from './livekit.mjs';

const env = process.env;
// Kept outside the deployment folder by default, so a redeploy never wipes accounts and groups.
const dataDir = env.DATA_DIR || join(homedir(), '.partyline');
const db = openDatabase(dataDir);
startBackups(db, dataDir);
const app = createApp({
  db,
  liveKit: liveKit({ url: env.LIVEKIT_URL, apiKey: env.LIVEKIT_API_KEY, apiSecret: env.LIVEKIT_API_SECRET }),
  webDir: env.WEB_DIR || fileURLToPath(new URL('../app/build/web', import.meta.url)),
  adminEmails: (env.ADMIN_EMAILS ?? '').split(',').map(e => e.trim().toLowerCase()).filter(Boolean),
  trustProxy: env.TRUST_PROXY === '1',
});
const port = Number(env.PORT) || 8080;
app.listen(port, () => console.log(`Partyline server on http://localhost:${port}`));
