// Starts the API (and the browser version, once built) on PORT.
// Settings come from environment variables; see .env.example.
import { existsSync, readFileSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { storeProviders } from './store-products.mjs';
import { googlePlay } from './google-play.mjs';
import { paypalConfig } from './paypal.mjs';
import { stripeConfig } from './stripe.mjs';
import { fileURLToPath } from 'node:url';
import { createGifs } from './gifs.mjs';
import { createCops } from './cops.mjs';
import { createSpotify } from './spotify.mjs';
import { createLiveChannels } from './live-channels.mjs';
import { createApp } from './app.mjs';
import { ticketSettings } from './ticket-secrets.mjs';
import { openDatabase, startBackups } from './db.mjs';
import { liveKit } from './livekit.mjs';
import { machineStats } from './machine.mjs';
import { mailer } from './mail.mjs';
import { fcmSender } from './fcm.mjs';
import { apnsSender } from './push.mjs';
import { pictureScanner } from './scanner.mjs';
import { reviewAccounts } from './review-account.mjs';
import { securityAlerts, securityKey } from './security.mjs';
import { hasProfanity } from './word-filter.mjs';

process.umask(0o077);
const env = process.env;
// Kept outside the deployment folder by default, so a redeploy never wipes accounts and groups.
// `~/…` means the home folder (handy on hosts where you don't see the full path, e.g. DATA_DIR=~/.destinova-test).
const dataDir = (env.DATA_DIR || join(homedir(), '.destinova')).replace(/^~(?=\/|$)/, homedir());
const db = openDatabase(dataDir);
startBackups(db, dataDir);
// Loaded once the server is up, so /api/health says at once whether it works.
// Off unless SCAN_PICTURES=1 (see scanner.mjs). It runs in a thread of its own, so it doesn't slow the server down.
const scanner = pictureScanner({ enabled: env.SCAN_PICTURES === '1' });
// The update notes, posted once in every updates channel (see chat.mjs shareUpdate). The deploy keeps
// update-builds.json: for each platform (web, windows, android, ios) whose build has gone out, the notes it went out
// with ({ id, version, text }); each gets its own post once its build is done. Read again every minute, as app builds
// are added to it after the site. Without that file (running from the repository), update-notes/web.md as one post:
// it starts with <!-- id: ... --> (a new id is a new post), and version.json says the version.
const PLATFORMS = ['web', 'windows', 'android', 'ios'];
function readUpdateNotes() {
  try {
    const builds = JSON.parse(readFileSync(new URL('./update-builds.json', import.meta.url), 'utf8'));
    return PLATFORMS.filter(p => builds?.[p]?.id && builds[p].text).map(p => ({ ...builds[p], platform: p }));
  } catch (error) {
    if (error.code !== 'ENOENT') { console.error('update-builds.json:', error.message); return []; }
  }
  try {
    const file = readFileSync(new URL('./update-notes/web.md', import.meta.url), 'utf8');
    const id = /^\s*<!--\s*id:\s*(.+?)\s*-->/.exec(file)?.[1];
    const text = file.replace(/^\s*<!--[\s\S]*?-->/, '').trim();
    let version = null;
    try { version = JSON.parse(readFileSync(new URL('./version.json', import.meta.url), 'utf8')).version ?? null; } catch {}
    return id && text ? { id, version, text } : null;
  } catch {
    return null;
  }
}

// held-apps.json: the newest live Windows and Android builds, held for the owners, admins and chosen people until an
// owner greenlights them (see releases.mjs). Written by the deploy (build.yml deploy-apps) on the live site only; read
// again when it changes. Without it nothing is held.
let heldFile = { at: -1, json: null };
function readHeldApps() {
  const file = new URL('./held-apps.json', import.meta.url);
  let at;
  try { at = statSync(file).mtimeMs; } catch { return null; }
  if (at !== heldFile.at) {
    let json = null;
    try { json = JSON.parse(readFileSync(file, 'utf8')); } catch (error) { console.error('held-apps.json:', error.message); }
    heldFile = { at, json };
  }
  return heldFile.json;
}

let apns = null; // iPhone push notifications through Apple; null: off (see below)
const mail = mailer(env);
const app = createApp({
  securityKey: securityKey(dataDir, env.SECURITY_KEY, db),
  securityAlert: securityAlerts({ mail, to: env.SECURITY_ALERT_EMAIL?.trim() }),
  requireAdminFactor: env.REQUIRE_ADMIN_2FA === '1',
  db,
  // Trimmed: a stray space or line break pasted with a key makes LiveKit reject every pass.
  liveKit: liveKit({ url: env.LIVEKIT_URL?.trim(), apiKey: env.LIVEKIT_API_KEY?.trim(), apiSecret: env.LIVEKIT_API_SECRET?.trim() }),
  // In the ready-to-run copy on the deploy branch the browser version sits next to the server, in ./web.
  mail,
  webDir: env.WEB_DIR || [new URL('./web', import.meta.url), new URL('../app/build/web', import.meta.url)]
    .map(url => fileURLToPath(url)).find(dir => existsSync(dir)),
  // Who runs the service, for the privacy policy and terms of use (/privacy, /terms).
  legal: { name: env.LEGAL_NAME?.trim(), address: env.LEGAL_ADDRESS?.trim(), number: env.LEGAL_NUMBER?.trim(), email: env.LEGAL_EMAIL?.trim() },
  adminEmails: (env.ADMIN_EMAILS ?? '').split(',').map(e => e.trim().toLowerCase()).filter(Boolean),
  trustProxy: env.TRUST_PROXY === '1',
  // On the test site: the live site's address, so people can sign in there with their live account (see app.mjs).
  accountsFrom: env.ACCOUNTS_FROM?.trim() || null,
  // Test pilot. SHA-256 of the requested lower-case username including its discriminator.
  // COM belongs only to the account with the owner's email (sha256 of it in lower case), on test and live.
  comOwnerEmailHash: 'e6766bb128f603afc903b1a9e2b0dd3e3df024f179ed8c7bc20bb0c231b9859a',
  // Join as a guest: on for the test site (it has ACCOUNTS_FROM) unless GUESTS=0; GUESTS=1 turns it on anywhere.
  guests: env.GUESTS?.trim() ? env.GUESTS.trim() === '1' : Boolean(env.ACCOUNTS_FROM?.trim()),
  // Checks pictures and videos for sexual content before they're shown (see scanner.mjs); only with SCAN_PICTURES=1.
  scanner,
  updateNotes: readUpdateNotes,
  heldApps: readHeldApps,
  // Everyone is put in this server (an invite code or link) for now; AUTO_JOIN_INVITE= (empty) turns it off.
  autoJoinInvite: env.AUTO_JOIN_INVITE ?? 'DESTINOVA',
  // The accounts app reviewers sign in with (Apple's, Microsoft's, Google's), the only ones made without an email (see
  // review-account.mjs).
  reviewAccount: reviewAccounts(env),
  // The GIF picker searches GIPHY with this key (see gifs.mjs); without it the picker says GIFs aren't set up.
  gifs: createGifs({ apiKey: env.GIPHY_API_KEY?.trim() || null }),
  // /search looks up Critical Ops players with this token (see cops.mjs); without it the old token-free API is tried.
  cops: createCops({ apiKey: env.COPS_API_KEY?.trim() || null }),
  // Whether linked Twitch channels are live is asked from Twitch's own API with a Twitch app's keys (made at
  // dev.twitch.tv, see live-channels.mjs); without them the channels' public pages are read.
  liveChannels: createLiveChannels({ twitchClientId: env.TWITCH_CLIENT_ID?.trim() || null, twitchClientSecret: env.TWITCH_CLIENT_SECRET?.trim() || null }),
  // "Listening on Spotify": a Spotify app's keys (made at developer.spotify.com/dashboard, with
  // https://<site>/spotify-auth as a redirect URI; see spotify.mjs). Without them, linking Spotify says it isn't set up.
  spotify: createSpotify({ clientId: env.SPOTIFY_CLIENT_ID?.trim() || null, clientSecret: env.SPOTIFY_CLIENT_SECRET?.trim() || null }),
  // Lets Claude read the tickets (GET /api/admin/tickets with this key); off without it.
  ...ticketSettings(dataDir, env.TICKETS_KEY),
  // Signing in with Streamlabs on the phone (the app's alerts): the secret of Destinova's Streamlabs app.
  streamlabs: env.STREAMLABS_CLIENT_SECRET?.trim()
    ? { clientId: env.STREAMLABS_CLIENT_ID?.trim() || undefined, secret: env.STREAMLABS_CLIENT_SECRET.trim() }
    : null,
  // Videos sent in chats (see media.mjs), made smaller with ffmpeg unless COMPRESS_VIDEOS=0.
  mediaDir: join(dataDir, 'media'),
  compressVideos: env.COMPRESS_VIDEOS !== '0',
  // How the machine is doing, for Statistics: traffic this month against the host's allowance (TRAFFIC_LIMIT_TB,
  // 20 TB on Hetzner's CCX13), speed, CPU, memory, disk (see machine.mjs).
  machine: machineStats({ dataDir, trafficLimitTB: Number(env.TRAFFIC_LIMIT_TB) || 20 }),
  // The owners get a push and an email when the disk or the month's traffic gets full (see size-alerts.mjs): on the live
  // site only (the test site shares its machine), unless SIZE_ALERTS=1 or 0.
  sizeAlerts: env.SIZE_ALERTS?.trim() ? env.SIZE_ALERTS.trim() === '1' : !env.ACCOUNTS_FROM?.trim(),
  // iPhone push notifications through Apple (see push.mjs): the key made on Apple's developer site (Keys → APNs).
  fcm: fcmSender(env.FCM_SERVICE_ACCOUNT_FILE),
  apns: apns = apnsSender({ keyId: env.APNS_KEY_ID, teamId: env.APNS_TEAM_ID, key: env.APNS_KEY, keyFile: env.APNS_KEY_FILE,
    topic: env.APNS_TOPIC?.trim() || undefined }),
  // Invite and friend links open the apps (see app-links.mjs). Android: the SHA-256 fingerprint of the key the APK is
  // signed with (comma-separated for more than one); the Android build also leaves it in downloads/ by itself.
  // iPhone: the Apple team ID (APNS_TEAM_ID's is the same team).
  androidCerts: (env.ANDROID_CERT_SHA256 ?? '').split(',').map(s => s.trim()).filter(Boolean),
  appleTeamId: env.APPLE_TEAM_ID?.trim() || env.APNS_TEAM_ID?.trim() || null,
  // The shop (see shop.mjs): on unless SHOP=0, but only admins see it until it's launched for everyone: by an admin's
  // switch in the app (Settings → Admins → Shop, kept in the database) or SHOP_EVERYONE=1, either one. The app review accounts
  // (Apple, Google, Microsoft) see the shop while `review` is on: on since Dec 20, 2026, the owner's yes, for the iPhone
  // 1.0.1 submission with its in-app purchases. Turn it back off only at the owner's word. SHOP_REVIEW is ignored. Test purchases (no money) only on the test site (it has
  // ACCOUNTS_FROM), or with SHOP_TEST=1.
  shop: {
    enabled: env.SHOP?.trim() !== '0',
    everyone: env.SHOP_EVERYONE?.trim() === '1',
    review: true,
    stripe: stripeConfig(env),
    paypal: paypalConfig(env),
    play: googlePlay(env),
    providers: storeProviders(env),
    testMode: env.SHOP_TEST?.trim() ? env.SHOP_TEST.trim() === '1' : Boolean(env.ACCOUNTS_FROM?.trim()),
  },
});
// Identify the running performance-sensitive modules, even when the checkout
// has moved on. Hash only source files, once at startup, never configuration.
const backend = createHash('sha256');
for (const name of ['app.mjs', 'chat.mjs', 'media.mjs', 'scanner.mjs']) {
  backend.update(readFileSync(new URL(name, import.meta.url)));
}
app.locals.backendId = backend.digest('hex').slice(0, 16);
// The live updater (vps/rolling-live.mjs) sends SIGUSR2 just before this copy stops for an update: the apps are told,
// and show "Updating Destinova…" until they reach the new copy.
process.on('SIGUSR2', () => {
  console.log('Server update starting: telling the apps.');
  app.locals.serverUpdating?.();
});
// The swearing filter's pattern is made ready before anyone is let in (about a tenth of a second), instead of holding
// everyone up at the first messages it reads: once for plain text and once for text with emoji or Turkish letters.
for (const text of ['Hello there', 'Hello again', 'Merhaba şu 🎵']) hasProfanity(text);
const port = Number(env.PORT) || 8080;
app.listen(port, () => {
  // Wait for the primary to settle. The rollout bridge must never rewrite
  // saved reports in case a failed activation returns to the previous API.
  if (app.locals.rekeyReports && (port === 8080 || port === 8081)) {
    setTimeout(() => app.locals.rekeyReports()
      .then(count => console.log('Performance reports re-encrypted:', count))
      .catch(() => console.error('Report re-encryption deferred until next start')), 120000).unref();
  }
  console.log(`Destinova server on http://localhost:${port}`);
  console.log(apns ? 'iPhone push notifications are on.'
    : 'iPhone push notifications are off: APNS_KEY_ID, APNS_TEAM_ID and APNS_KEY_FILE (or APNS_KEY) are not all set.');
  scanner.warm().then(() => scanner.enabled && console.log(`Picture checking is on (${{ rust: 'Rust', wasm: 'WebAssembly' }[scanner.backend] ?? 'JavaScript'}).`));
});
