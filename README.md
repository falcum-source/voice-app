# Partyline (working name)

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

Every push to `main` builds the Android, Windows and web versions on GitHub (Actions → Build → Artifacts).
The iPhone build is checked on demand (Run workflow → "Also check the iPhone build").

## Tests

- `cd server && npm test`: the API (sign-up, groups, invites, bans, blocks, reports, account deletion, voice passes).
  It also checks that LiveKit accepts the server's passes when a local LiveKit dev server is running.
- `node tests/voice-e2e.cjs`: two real browsers sign up, meet in a voice room and must actually hear each other.
  It also checks deafen and leave. It needs the server (with the web build) on port 8090 and LiveKit reachable.

## Still to do before a public release

- **Real name and icon:** "Partyline" is a placeholder, and the app id is `com.falcum.partyline`.
- **Hosting:** the server keeps its database and daily backups in `DATA_DIR`, which defaults to `~/.partyline`. That folder is outside the deploy folder, the same setup the dashboard uses on Hostinger.
- **Store accounts:** Google Play ($25 once) and Apple Developer ($99/year). Apple builds come from GitHub's Mac machines and install through TestFlight.
- **Android release key:** release builds are currently signed with a debug key, which is fine for testing but not for the Play Store.
- **Legal pages:** a privacy policy and terms of use are needed for both stores.
- **Password reset:** this needs an email-sending service.
