# Destinova

Voice chat for gamers that **doesn't silence your game**. Join a voice room with friends on your phone and your
game's own sound keeps playing at full volume, which is what Parallel used to do. It runs on Android, iPhone,
Windows and in any browser, and they can all talk to each other.

See [Security and rollout](SECURITY.md) for two-factor sign-in, store review credentials, backups and iPhone preview checks.

## How it works

| Part | Folder | What it does |
| --- | --- | --- |
| App | `app/` | One Flutter codebase for Android, iPhone, Windows, Mac and the web. |
| Server | `server/` | Accounts, servers, invite codes, voice rooms, text channels, DMs, blocking, reports. Also serves the web version. |
| Voice | LiveKit | Carries the live audio. LiveKit Cloud, or your own on the same server as everything else (`vps/`); only three settings change. |

**Game audio mode** (`app/lib/audio_mode.dart`, on by default):

- **Android:** voice plays as normal media instead of a phone call, and the app doesn't take audio focus from the game.
- **iPhone:** the app shares the speaker with other apps, and Apple's call processing, which lowers them, is turned off.
- **Trade-off:** without the phone's call echo cancelling, headphones are recommended, or friends may hear your game.
- **While gaming:** voice keeps running with the app in the background (Android shows a small "In voice" notification).

**Servers, DMs and group chats:**

- A **server** is what you create and invite people to with a code: voice rooms plus text channels. Whoever created it
  is its **owner** (marked with a star) and is the only one who can manage it: rooms, channels, the invite code,
  removing or banning members, deleting it.
- **Direct messages** live on Home, next to Friends. Message a friend or anyone you share a server with.
- **Group chats** are DMs with up to 10 friends, with an optional name. The person who made one can rename it and remove
  people; anyone can add friends or leave (the longest member takes over if the creator leaves).
- **Profile cards:** tap or click anyone (a member, a friend, a message's avatar or name) to see their card: when they
  joined, mutual servers and friends, and buttons to message, add or remove them as a friend, block or report, and,
  for the owner, remove or ban them from the server.

**Text channels** (`server/chat.mjs`, `app/lib/ui/chat_view.dart`): each server has text channels next to its voice
rooms (new servers start with `#general`; the owner adds, renames and deletes them). DMs and group chats use the same
texting. Texting works like the dashboard's
family chat:

- **Hold a message** on a phone (or right-click it on a computer): the chat blurs, the message lifts out, the six
  reactions (❤️ 👍 😂 😮 😢 🙏) spring up above it and Reply, Copy, Edit and Delete appear below. With a mouse, a small
  bar beside each message does the same.
- **Reactions:** one per person, shown as a badge on the bubble's corner; tap it to see who reacted.
- **Seen:** under your newest message it says Sent, then "Seen by …" (or "Seen by everyone").
- **Typing:** "ana is typing" with bouncing dots. In a server, a new message just puts a dot beside its channel (and on the server); only messages that @mention you or reply to you get a red count. DMs and group chats count every new message.
- **Replies, editing, deleting** for everyone (your own; owners can delete anyone's) or only for you. Blocked people's
  messages are hidden.
- **Pictures:** the + beside the message box sends up to 10 at a time (the words go with the first). They can also be
  pasted (Ctrl+V a copied picture, or picture files copied in Explorer) or dragged onto the chat, and on Android a
  keyboard's picture or GIF goes in too. Copied words still paste as words. Big photos are made smaller first; GIFs
  stay animated. Tap one to see it full size. Pictures are kept in the database, 6 MB at most.
- **@mentions** in servers and group chats: typing @ lists the people there, whoever is typing or messaged most recently
  first (↑ ↓ and Enter or Tab pick one on a computer). Mentions show in green, and messages that mention you stand out.
- **Moderation commands** in a server's channels: `/kick @name`, `/ban @name`, `/mute @name 10m` (or 2h, 1d; up to
  28 days), `/unmute @name`, `/unban @name` (suggests who's banned) and `/clear 20` (the newest messages, up to 100). Typing `/` lists only the ones your roles
  allow (Kick, Ban, Mute members, Manage messages); for anyone else a `/` message is just a message. Someone muted can
  read and listen, but can't write, react or talk in that server until it ends, even if they leave and come back.
  Profile cards also have Mute… / Unmute, and server settings lists who's muted (Muted) and banned (Bans) with buttons
  to let them back.
- **Microphones on Windows, iOS and Android** start with Normal noise suppression and automatic volume.
  The app raises quiet speech after noise removal and backs off in pauses. iPhones allow up to 15 dB of
  automatic boost, other devices up to 12 dB. The app leaves the system microphone level alone.
  In iOS call mode and when using a Bluetooth headset mic, Apple handles echo and noise together
  to maintain call playback volume. Turning off app noise suppression keeps that device processing on.
  Adjust these controls under **Settings → Voice & audio → Microphone**. **Restore recommended settings**
  keeps the selected devices and the values saved under Custom.
- **Starting a call** plays the full join chime in Auto mode. On speakers, the mic waits for the echo to
  fade and Auto shortens the unmute and undeafen sounds. Headphones skip the echo wait. Choose Full or Off under
  **Mic opening sounds**. If playback or the startup filter is unconfirmed, a two-second safety guard remains.
  On a fresh iPhone call with an 8 or 16 kHz headset, Standard and normal suppression, RNNoise carries speech
  while the Standard model learns the room. It can take over in a pause after the first 800 ms.
- **Noise removal** defaults to Speed (RNNoise) on iPhone, iPad and Android, and Standard on Windows.
  Saved choices are kept. During a call, phones temporarily use Speed when the system reports that the
  device is warm. A minute at normal temperature restores the selected model. Phone calls also reduce
  decorative animation and limit video quality as heat rises. Suppression stays off if you turned it off.
  Windows and Android use Speed while downloading a DeepFilterNet model
  for the first time. iOS bundles both models. If processing regularly falls behind, the app can use Speed
  until the microphone reopens. Turning off noise suppression also pauses automatic volume.
- **Browser calls** use RNNoise and a speech gate in `app/web/noise/`. The gate can open on speech after the
  join sound. The browser keeps the two-second guard when suppression is off or the filter is unavailable.
  Automatic volume is optional and off by default on the web.
- **Status:** a dot on people's pictures (members, DMs, friends, profile cards): green online, red do not disturb,
  grey offline. Press your name at the bottom left to choose; "Offline" makes you look offline while you keep using
  the app. Anyone whose app hasn't been in touch for a minute shows as offline.
- New messages show at once: the app asks for a channel's news and the server answers as soon as something changes.

**End-to-end encryption** (`app/lib/e2ee.dart`): direct messages and group chats (their words, replies, edits,
pictures and the DM list's previews) are encrypted on the device, so the server, the host and anyone with a copy of the
database only see scrambled bytes. Server text channels and voice are not.

- Each person has a key pair (X25519). Its private half is kept on the server only locked with a key made from their
  password on their device (PBKDF2-SHA256), so signing in on any device unlocks it. The server never sees that key.
- Each conversation has its own key (AES-256-GCM), a copy locked for each member. A new version is made when its people
  change, so someone added doesn't get older messages, and someone who left doesn't get newer ones.
- A conversation is encrypted once everyone in it has a key (has signed in on a version with encryption); until then it
  works as before, and the chat says it isn't encrypted yet. Encrypted ones show a lock beside their name. Someone
  signed in from before is asked for their password once in the chat.
- A forgotten password: the reset clears the key pair, so messages encrypted before can't be opened on that account.
- Older apps get "🔒 Encrypted message. Update Destinova to read it." instead (the app sends `x-e2ee: 1`).
- Still visible to the server: who is in a conversation, when messages are sent, reactions, read marks, and the web
  addresses the app asks link previews for. The website's code comes from the server, so this protects against a
  leaked or stolen database and the host, not against a server that has itself been taken over.

**Privacy and the law** (`server/legal.mjs`): the privacy policy (`/privacy`) and terms of use (`/terms`) are pages on
the website, linked from sign-up, sign-in and Settings → Privacy & safety. Set `LEGAL_EMAIL` in `.env` (a mailbox on
the site's domain, such as privacy@destinovacall.com, not a personal one); until then the pages show it missing in red.
`LEGAL_NAME` (a business or project name; "Destinova" when empty), `LEGAL_ADDRESS` and `LEGAL_NUMBER` (an enterprise number,
such as a Belgian KBO/BCE number, which Belgian law asks a business's site to show) are optional. Sign-up records when
the terms were accepted, and Settings → Privacy & safety → Download your data gives everything the server has about
you as a JSON file (GDPR right of access).

**Safety, which app stores require for public chat apps:**

- Sign-up asks people to accept the community rules and confirm they are 13 or older.
- Anyone can block someone, which mutes them for that person, or report them.
- Server owners can remove or ban members, and invite codes can be replaced.
- People can delete their own account inside the app.
- Anyone can report a message (hold or right-click it) or a person. A report keeps a copy of the message and picture,
  so deleting it hides nothing; in an encrypted chat the reporter's app sends what it showed them.
- Moderation (`server/moderation.mjs`): the accounts in `ADMIN_EMAILS` get an email about each report and see them in
  Settings → Moderation, where they can remove the message, suspend the account (1, 7 or 30 days) or ban it, or dismiss
  the report. Suspended people are signed out and told why, until when and where to appeal. Reporters see the outcome.
- Picture check (`server/scanner.mjs`): profile pictures, server icons, emoji, and pictures, picture files and videos
  (a few frames each, with ffmpeg) that aren't end-to-end encrypted are checked on the server with the open-source
  Marqo ViT and nsfwjs MobileNetV2 models in Rust. Without the Rust program, a worker runs MobileNetV2
  locally using WebAssembly, with JavaScript as a fallback. In server channels, any that look sexual
  (clearly or borderline) are removed, and the sender can appeal (the admins accept it, so it can be sent, or keep it
  removed; see `server/moderation.mjs`). Elsewhere clearly sexual ones are refused; borderline ones go through and are
  reported. It needs the optional packages `npm install` adds; if they can't load, pictures
  go through unchecked. `/api/health` shows `pictureCheck: true` once it has loaded (`"loading"` for the first
  seconds after a start, `false` if it couldn't). `SCAN_PICTURES=1` turns it on (the default from `vps/setup.sh`),
  `SCAN_PICTURES=0` off. Encrypted pictures and videos can't be checked: those rely on reports.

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
The iPhone build is checked on demand (Run workflow → "Also check the iPhone build").

## Rust components

See the [app-wide migration review](app/RUST_AUDIT.md) for remaining candidates and platform boundaries.

Flutter owns the screens, rendering, plugin callbacks and platform I/O. The
[shared app core](app/native/core) handles rich Markdown, message ordering, optimistic poll
counts, server folders, live refresh selection, JPEG dimensions, desktop pixel conversion, installed font matching,
animated GIF resizing and palette mapping,
emoji bounds, cache eviction, voice waveforms, packet loss and stream health. Dart counts unread messages and finds the
first unread in one pass over live objects. It also checks fixed media signatures directly
to avoid copying data across the bridge. Downloads and file deletion run outside Rust.

The [Dart bridge](app/lib/core) calls the same Rust functions through native FFI on Windows,
arm64 Android and iOS, or [app-core.wasm](app/web/app-core.wasm) in the browser. The existing
Dart implementations cover other builds and browser startup. The versioned interface allocates
each request separately, copies the result before freeing it and never retains Dart pointers.
When adding an operation, keep existing operation numbers and result layouts stable.

The native microphone cleanup and sound chain live in [app/native/dfn/src](app/native/dfn/src).
The existing DeepFilterNet builds link them on Windows, arm64 Android and iPhone.
Windows and Android builds without that library keep their original audio processors.
The platform code owns audio devices, threading and model loading. RNNoise uses the bundled C library.

On iPhone, [screen_echo.rs](app/native/dfn/src/screen_echo.rs) removes call playback from ReplayKit
audio before mixing it into the outgoing microphone track. The same Rust resampler writes microphone
audio for broadcasts. If LiveKit reports a remote speaker and the playback reference is missing, the
screen mix pauses temporarily. The microphone still follows the user's mute setting.

The browser runs the Rust chain and gate in AudioWorklets, with JavaScript fallbacks.
Node loads [server/core.wasm](server/core.wasm) for media signatures and durations, invite frame timing,
growth chart statistics, XP and Linux counters. Keep that file beside the server modules when packaging the server.
The WebAssembly files are included so running the app and server needs no extra Rust installation.

After changing [app/native/core](app/native/core), [server/core](server/core), [worklet.rs](app/native/worklet.rs) or the shared
[microphone chain](app/native/dfn/src/mic_chain.rs), rebuild from the repository root on Linux.
CI checks all three binaries against their sources with Rust 1.90.0.

```sh
rustup toolchain install 1.90.0 --profile minimal --target wasm32-unknown-unknown
RUSTUP_TOOLCHAIN=1.90.0 bash server/core/build.sh
RUSTUP_TOOLCHAIN=1.90.0 bash app/native/build-worklet.sh
RUSTUP_TOOLCHAIN=1.90.0 bash app/native/build-core.sh
```

## Tests

- From `app/`, run `flutter pub get` and `bash native/test/core.sh` on Linux with Rust,
  Flutter and Node 24. This exercises the native bridge, Dart compiled to JavaScript and
  WebAssembly, 20,000 Markdown comparisons and Flutter integration tests. Run `flutter test`
  separately for the Dart fallback on Linux.
  On GitHub five machines share the work: `core.sh 2/5` runs the second machine's part.

- Run `bash app/native/test/cleanup_rs.sh` and `bash app/native/test/run_rs.sh` on Linux with
  Rust, C and C++ compilers to compare native samples without downloading the DeepFilterNet models.
- Run `bash app/native/test/run_echo.sh --mix` to test the iPhone audio interface on Linux.
  Omit `--mix` to run 13 more scenarios with synthesized speech (requires FFmpeg with flite).
  For an iPhone check, share with sound and mute the streamer. A viewer should hear game audio
  without hearing their own voice returned. Repeat after changing outputs and restarting the share.
- Run `node app/native/test/worklet.cjs` to compare browser processors with their fallbacks.
- Run `node --test tests/web-mic.test.mjs` for the microphone worklets. From `app/`, use
  `flutter test test/mic_startup_test.dart test/mic_publication_test.dart test/mic_defaults_test.dart test/phone_audio_test.dart`
  for capture, mute, route changes and first-run settings.
- Run `node --test tests/web-background.test.mjs` for what the website's page does by itself while its tab is out of view
  or none of its sounds plays.
- Run `node --test tests/web-build.test.mjs` after building the website in `app/build/web` (the `flutter build web` line in
  `.github/workflows/build.yml`): the files `index.html` asks for early are the ones Flutter's loader takes.
- For real speech, follow `app/native/test/run_cleanup.cpp` to test a 48 kHz mono voice recording
  with the selected model at both 48 kHz and 16 kHz. Keep private recordings outside the repo.

- `cd server && npm test`: the API (sign-up, servers, invites, bans, blocks, reports, account deletion, voice passes,
  text channels and messages, DMs, group chats and profiles).
  It also checks that LiveKit accepts the server's passes when a local LiveKit dev server is running.
  `bash server/test/run.sh` runs the same files faster: four at a time, then the few that a busy machine can upset (named in it)
  one by one. Keep `server/package.json` as it is unless a package changes: the live server's updater doesn't take a
  release that changes it by itself (`vps/README.md`).
- `node tests/voice-e2e.cjs`: two real browsers sign up, meet in a voice room and must actually hear each other.
  It also checks deafen and leave. It needs the server (with the web build) on port 8090 and LiveKit reachable.

## Still to do before a public release

- **Hosting:** the server keeps its database and daily backups in `DATA_DIR`, which defaults to `~/.destinova`. That folder is outside the deploy folder, the same setup the dashboard uses on Hostinger.
- **Test site:** every push to main goes to the unlisted test site (`test.destinovacall.com`, branch `deploy-test`);
  the live site (`destinovacall.com`, branch `deploy`) and the live apps only update on a release (Actions → Build →
  Run workflow → tick "release", and "apps" for the apps too). Test apps can be built without "release": they are a separate app
  ("Destinova Test", installed next to the normal one) that talks to
  the test server. Hostinger setup for the test site: a second Node.js website for `test.destinovacall.com`, deployed
  from the `deploy-test` branch, with the same environment settings as the live one except its own `DATA_DIR` (so
  test data never mixes with real accounts), and `ACCOUNTS_FROM=https://destinovacall.com` so the admins (`ADMIN_EMAILS`) can sign in there
  with their live account (the live site checks the password, then the same account is made on the test site;
  nothing else comes over). Everyone else makes a separate account on the test site.
- **Store accounts:** Google Play ($25 once) and Apple Developer ($99/year). Apple builds come from GitHub's Mac machines and install through TestFlight.
- **Android release key:** release builds are currently signed with a debug key, which is fine for testing but not for the Play Store.
- **Legal pages:** done (`/privacy`, `/terms`), once `LEGAL_EMAIL` is set. Have them
  checked by someone who knows the law where you live before a public release.
- **Password reset:** this needs an email-sending service.
