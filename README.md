# Destinova

Voice chat for gamers that **doesn't silence your game**. Join a voice room with friends on your phone and your
game's own sound keeps playing at full volume, which is what Parallel used to do. It runs on Android, iPhone,
Windows and in any browser, and they can all talk to each other.

## How it works

| Part | Folder | What it does |
| --- | --- | --- |
| App | `app/` | One Flutter codebase for Android, iPhone, Windows, Mac and the web. |
| Server | `server/` | Accounts, groups, invite codes, voice rooms, blocking, reports. Also serves the web version. |
| Voice | LiveKit | Carries the live audio. LiveKit Cloud for now, your own rented server later; only three settings change. |

**Game audio mode** (`app/lib/audio_mode.dart`, on by default):

- **Android:** voice plays as normal media instead of a phone call, and the app doesn't take audio focus from the game.
- **iPhone:** the app shares the speaker with other apps, and Apple's call processing, which lowers them, is turned off.
- **Trade-off:** without the phone's call echo cancelling, headphones are recommended, or friends may hear your game.
- **While gaming:** voice keeps running with the app in the background (Android shows a small "In voice" notification).

**Safety, which app stores require for public chat apps:**

- Sign-up asks people to accept the community rules and confirm they are 13 or older.
- Anyone can block someone, which mutes them for that person, or report them.
- Group owners can remove or ban members, and invite codes can be replaced.
- People can delete their own account inside the app.
- Reports go to the accounts listed in `ADMIN_EMAILS` (`GET /api/admin/reports`).

## Running it

Server (Node 22.13 or newer):

```bash
cd server
npm install
cp .env.example .env   # fill in the LiveKit settings
node --env-file=.env server.mjs
```

App:

```bash
cd app
flutter build web                                              # the browser version, served by the server
flutter build apk --dart-define=API_URL=https://your-server    # Android
flutter build windows --dart-define=API_URL=https://your-server
```

Every push to `main` builds the Android app (`Destinova.apk`), the Windows installer (`DestinovaSetup.exe`) and the web
version on GitHub (Actions → Build → Artifacts).
The iPhone app is built on demand (see below).

### iPhone

The iPhone app is built on demand: **Actions → Build → Run workflow**, tick **"Also build the iPhone app"**, run it on `main`.
Once the Apple keys below are saved, that build is signed and sent to TestFlight. Testers install it from the TestFlight
app and get each new build automatically. Without the keys it makes an unsigned `Destinova.ipa` instead (Artifacts →
**destinova-iphone**), which [Sideloadly](https://sideloadly.io) can put on your own phone with a free Apple ID.

**One-time setup, after the Apple Developer account ($99/year) is approved:**

1. [App Store Connect](https://appstoreconnect.apple.com) → **Apps → +  → New App**: platform iOS, name Destinova,
   bundle ID `com.falcum.destinova` (register it under Certificates, Identifiers & Profiles → Identifiers if it is not
   in the list), any SKU.
2. **Users and Access → Integrations → App Store Connect API → Team Keys → +**, access **Admin** (needed so the build
   can create the signing certificate). Download the `.p8` file (it can only be downloaded once) and note the Key ID
   and the Issuer ID shown above the list.
3. Find your Team ID at [developer.apple.com/account](https://developer.apple.com/account) → Membership details.
4. On GitHub: **Settings → Secrets and variables → Actions**:
   - Secrets: `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, and `APP_STORE_CONNECT_KEY` (the whole text of the `.p8` file).
   - Variables: `APPLE_TEAM_ID`.
5. Run the workflow with the iPhone box ticked. After Apple processes the build (usually 5 to 30 minutes) it appears in
   App Store Connect → TestFlight. Add yourself under **Internal Testing** and install it with the TestFlight app.

The app tells Apple it uses only standard encryption (HTTPS and the voice connection), so TestFlight doesn't ask about
export compliance for every build. Before the App Store release you still need the privacy policy, screenshots and
the age rating questions in App Store Connect.

## Tests

- `cd server && npm test`: the API (sign-up, groups, invites, bans, blocks, reports, account deletion, voice passes).
  It also checks that LiveKit accepts the server's passes when a local LiveKit dev server is running.
- `node tests/voice-e2e.cjs`: two real browsers sign up, meet in a voice room and must actually hear each other.
  It also checks deafen and leave. It needs the server (with the web build) on port 8090 and LiveKit reachable.

## Still to do before a public release

- **Hosting:** the server keeps its database and daily backups in `DATA_DIR`, which defaults to `~/.destinova`. That folder is outside the deploy folder, the same setup the dashboard uses on Hostinger.
- **Store accounts:** Google Play ($25 once) and Apple Developer ($99/year). Apple builds come from GitHub's Mac machines and install through TestFlight (setup under "iPhone" above).
- **Android release key:** release builds are currently signed with a debug key, which is fine for testing but not for the Play Store.
- **Legal pages:** a privacy policy and terms of use are needed for both stores.
- **Password reset:** this needs an email-sending service.
