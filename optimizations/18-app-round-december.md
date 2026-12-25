# 18. The whole app: start, memory, movement, calls, server and builds

A round over everything on December 22 to 24, 2026. Every change is a commit of its own with what was measured in its message, so each can be looked up and taken back alone. "Before" is the version right before that change.

Nearly all of it was measured on Linux: compiled app code, Flutter's test engine, Impeller and Skia drawing in software, Chromium, Wine for the Windows video code and Swift with stand-ins for the iPhone's. The counts are exact, the times are from a busy machine. How much of it can be seen or felt on a phone is only known from a phone. Settings → Performance now records how evenly things moved and what was opening when they didn't.

## Opening pages, dialogs and menus

Widgets built in the first frame, the one that starts to move, in Flutter's test engine:

| What opens | Before | After |
| --- | ---: | ---: |
| A page over a chat, phone | 887 | 189 |
| A dialog over a chat, phone | 826 | 128 |
| A menu over a chat, phone | 822 | 124 |
| A dialog over a chat, PC | 1173 | 157 |
| Settings, PC | 1586 | 570 |
| Hiding the member list, PC | 1872 | 430 |

- A chat, Members and Friends make only the rows on screen before they slide in. The rows past the edge follow once the page stands still (`RowsAhead`).
- An animation starts at its beginning when its first frame is late (`steady_starts.dart`). At 120 Hz with 45 ms to build, a page used to show at 51 percent in its first picture. Now it shows 11, 22, 33.
- What the server says while something slides waits until it stands still, 400 ms at most (`calm.dart`).
- Names, cards, typing dots and spinners share one beat that counts the screen's refreshes (`SlowClock`). A name, dots and a spinner together: 60 to 30 frames a second at 60 Hz.
- Chrome answers a frame at once, with the time of the refresh before, while nothing else moves. There the beat and the GIFs go by the clock.
- On Windows the server rail, the channels and the member list are kept as one picture each while they stand still (`StillPanel`): 98 to 38 draws a frame at 1920x1080.

## A message, a status, a mention

| What happens | Before | After |
| --- | ---: | ---: |
| Messages built when one comes in, PC | 21.8 | 1 |
| Parts of a message with only words | 99 | 69 |
| Widgets built for one event in a call, 500 members | 4532 | 1732 |
| Widgets built for one event in a room of 20 | 1176 | 364 |
| Download for a mention elsewhere, 300 members | 42,464 bytes | 2,128 bytes |
| Download for the check after a change, 300 members | 42,462 bytes | 0 |

## Starting and updating

| | Before | After |
| --- | ---: | ---: |
| Server open after the start, 40 ms round trip | 639 to 733 ms | 168 to 181 ms |
| Website, first frame, Chromium with a kept profile | 2412 ms | 2037 ms |
| Your DMs after the start, phone on Home, 80 ms round trip | 632 ms | 395 ms |
| New messages of the chat a computer opens by itself, same | 601 ms | 362 ms |
| Android update, download | 59 MB | 19 to 22 MB |
| FFmpeg in the Windows app | 93 MB | 3.4 MB |

On phones the voice engine starts once the app has opened, not before its first screen. How long that holds up a real phone isn't known.

## Memory and pictures

| | Before | After |
| --- | ---: | ---: |
| Held after turning a 720p camera on and off 6 times in a call, Chromium | 374 MB | 48 MB |
| Held after 15 shares of 1080p in one call, the Windows app's video library | 1587 MB | 11 MB |
| Left behind by 500 connection reports, Windows (a call asks for one all the time) | 4.4 MB | 0.1 MB |
| Choosing a GIF of 100 frames of 1080x1080 on an iPhone | 471 MB | 0 MB |
| Cropping that GIF for a banner | 239 MB | 29 MB |
| Growth after 40 GIFs of 2.5 MB scrolled past | 232 MB | 29 MB |
| Six pictures in a chat, download on a phone | 9,536 KB | 1,533 KB |
| Six favourite GIFs in the picker, download | 64,353 KB | 13,533 KB |
| All nine paintings as small samples | 68.7 MB | 19.2 MB |

The first two hold once the call has been quiet for a moment. While people talk, up to three ended videos stay (about 150 MB of cameras, 300 MB of 1080p shares), because letting one go cuts into every voice for as long as its encoder takes to shut down.

## Calls and streams

- Watched video on Windows goes from the decoder's memory straight to a picture: 5.45 to 0.90 ms of processor time a frame at 1440p.
- Noise removal on Windows: 0.31 to 0.14 ms for each 10 ms of sound (measured on Linux).
- A camera shown small arrives at 0.70 Mbps instead of about 2 from an iPhone. Cameras nobody can see stop after 20 seconds.
- A camera that failed, or was still starting when you left, went on filming on Android, Windows and the website: in 123 of 300 random runs, now in none of 1,200.
- Muting while a call reconnects with your camera on, Chrome with a real voice server: you were heard for another 351 to 561 ms, now 90 to 199 ms, as with any mute. After such a reconnect two microphones could be open.
- Android: turning a camera on, off or round held the whole app still until it answered (about half a second with a pretend camera, for good when another app had taken it). Now it goes on.
- An iPhone's shared screen that nobody watches makes no pictures. It made 20 to 30 a second.

### When the connection drops in the middle of something

Orders made up on purpose to hit the wrong moment, against a pretend voice server. Each fault was in 1.0.4 too. The first one had become more frequent by an earlier change of this round.

| What went wrong | Before | After |
| --- | ---: | ---: |
| Unmuted as the call reconnects, and nobody hears you for the rest of the call | 45 of 450 | 0 (in 8 the app says after 20 s that the microphone couldn't be sent) |
| The next microphone silent after one that was refused or lost | 17 of 23 | 4 |
| Undeafened as the connection drops, and you hear nobody | 6 of 320 | 0 |
| Another screen shared during a reconnect: a dead picture, or the share ended | 13 of 50 | 5 (ended) |
| Another camera went live than the one picked | 41 of 180 | 2 (that camera itself failed to open) |
| The browser's microphone left recording after a moderator's mute | 34 of 104 | 0 |
| A shared screen without its sound, reset right after Go live (Chrome, real voice server) | 4 of 4 | 0 of 5, back after 20 s |
| Silent after 15 quick room changes during a reconnect (Chrome, real voice server) | 6 | 1 |

In 400 random calls 89 went wrong at some moment and 20 stayed wrong before, 59 and 9 now. None of this was tried on a real phone or with the Windows app.

Known and left: LiveKit waits 20 s for an answer that can't come any more, and holds what you send next behind it, also in the next call. When a moderator unmutes and mutes someone again within 0.4 s, that person's browser can record for up to 20 s although nobody hears it. Several quick shares on Android can leave the screen sharing notification behind.

## The website's tab when nobody looks at it

A tab behind another one, in Chromium, after 20 seconds. Firefox was tried for the sound engines only, Safari and phone browsers keep what they had.

| | Before | After |
| --- | ---: | ---: |
| The stream you watch and a camera, received in a call | about 1,140 kbit/s | 0 |
| The whole browser after a call, hidden tab | 2.52 % of a core, 405 wake-ups a second | 0.21 %, 12 |
| Textures kept for drawing | 356 | 33 |

The stream's sound goes on, and the picture is back 0.6 to 0.7 seconds after you return. A stream in the browser's own small window goes on too.

## Answers that come in another order

Two answers from the server can overtake each other. Each of these was played in a fixed order with a pretend server, and each was in 1.0.4 too, not made by this round:

| What stayed wrong | 1.0.4 | Now |
| --- | ---: | ---: |
| Someone's older status in the open server | over 2 minutes | 0 |
| The dot of a channel you had read and left | 25 s | 0 |
| The second of two people blocked shortly after each other shown as not blocked | over 2 minutes | 0 |
| An older status in your DMs and friends | 14 s | 0 |
| A DM you had read and left counted again | 8 s | 0 |
| The unread number of a DM you opened and left before its new messages came, gone although nobody saw them | until someone wrote there again | 0 |
| Friends and the friend request number old after one lost request | until the Friends page was opened | up to 50 s |
| A status chosen while the app was still asking who you are, put back on your own screen | until the next start | 0 |

One gap is left: a friend change in the well under a second between your friends' list and the first answer about calls after signing in is only seen with the next change. Closing it needs the server to send its friends mark with `/api/friends`.

`home_random_test.dart` plays random orders of messages, taps and answers and compares the result with an app opened just then. `--dart-define=NET=400` gives it a slow connection, `--dart-define=LOG=true` prints what happened.

## Server

| | Before | After |
| --- | ---: | ---: |
| 100 apps back after an update, pages sent in 9 seconds | 1,291 to 1,526 | 100 |
| The first page for them, median | 1.9 s | 16 ms |
| Processor time for a message seen by 20, 1,500 readers | 448 to 637 ms | 351 to 354 ms |
| A moving invite card, 1080x1080 | 68.6 s | 26.2 s |
| A 10 s 1080p60 clip for guess the rank, ffmpeg | 94 s | 52 s |

`vps/README.md`, "Sending more at once", has a setting that has to be pasted on the server by hand.

## Builds

A push that builds the website, the server and the Windows test app took 8.4 minutes (the middle of 33 on December 22) and takes 5 to 5.5, with more tests than before. The app's tests run on five machines, shared out by the times in `.github/app-test-parts.mjs`. The Windows app itself went from 217 to 128 seconds: its C++ projects compile side by side, and a test build only compiles what changed (`.github/same-sources.ps1`). A release compiles everything. When a new test file takes 20 seconds or more, add its time there.

## When changing this code

- A message row is kept while what it was made from stays the same. Anything new it reads from elsewhere belongs in `around` or `madeOf` in `_messageList` (`chat_view.dart`).
- A chat's page is kept too. What it reads from the app without listening belongs in `ChatSurroundings` (`home_screen.dart`). In `ChatView` use `_onTop` and `_page`: `ModalRoute.of(context)` signs the whole chat up for everything that opens over it.
- New fields of a channel or a member belong in `Group.sameInChat`. After changing a `Group` in place, call `changedHere()`.
- Heroes don't fly in this app (`HeroControllerScope.none`), which saves a search through both pages.
- `StillPanel` can't go around a `BackdropFilter` or `BlendMode.plus`.
- The app has Flutter's own texts in its eight languages only. A ninth goes in `l10n/flutter_texts.dart`.
- The touching letters listed in `_MembersViewState` belong to the Inter font. Measure them again if the font is replaced.
- When a page starts to open slowly, count the widgets built in its first frame in a widget test. That is where most of the time went.
- What `_newTheme` in `theme.dart` reads and can change belongs in the list in `buildTheme()`. What a member row reads belongs in `from` in `_MembersViewState.build`, or in `shows` or `_mayLack`.
- On phones nothing may touch flutter_webrtc or LiveKit's `Hardware` before the app has opened: the first call starts the voice engine on the thread that draws. What needs it at once calls `wantAudioEngine()`. The two `voice_engine_start` tests watch over it.
- Every camera goes through `_startCamera`, `_closeCamera` and `_changeCamera` in `voice.dart`, because LiveKit only stops what it lists as sent. Not through `setCameraEnabled`.
- The same goes for the microphone and a shared screen: the app keeps what it opened in `_mic`, `_camera`, `_screen` and `_screenSound`, and closes it through `_closeTrack`, `_closeCamera` or `_closeScreen`. While a call reconnects, what LiveKit doesn't list isn't gone: it may be on its way again.
- What you send goes out through `_send` in `voice.dart` (microphone, camera, screen and its sound), never straight through LiveKit's `publish...`. A track that couldn't be sent leaves its place in the connection, and the voice server gives that place to the next one, which nobody then hears or sees. `_send` takes the place out and lets the next one wait for the answer. Its `wanted` has to be false as soon as you muted, stopped, left or were muted by a moderator. An iPhone's screen is sent by LiveKit itself, so `_dropLostScreens` looks after that one.
- Nothing may tell what you send apart by `senderId`: in the website's real builds it is "0" for every one. Only the test compiler gives real ones. Go by the track itself.
- A video's place in the connection is stopped in `_freeEndedVideos` only: never the connection's first place (nobody would hear you any more), and only with a voice server from 1.14.0 on. WebRTC lets no voice through while the video's encoder shuts down, for as long as the phone, graphics card or browser takes. So one goes at a time, after two looks a second apart that found nobody speaking and no stream's sound (`_mayFreeVideo`), and a single one not before the stream you watch or share is over. Until then up to three stay (about 50 MB for a camera, 100 MB for a 1080p screen); a fourth makes one go at once. Nothing may await `_freeEndedVideos`.
- Add-ons are changed while building: `app/android/patch_webrtc.py`, `.github/ios-webrtc-detach-fix.sh`, `.github/picked-gif-as-is.py`, `.github/lighter-replies.ps1`. After updating flutter_webrtc or image_picker, look for their warnings in the build. In the Android camera code CLOSED is not a failure: the library may still be trying again.
- What the Windows build changes in an add-on must be noted by `.github/same-sources.ps1`, whose list of folders names flutter_webrtc and pasteboard. A script that changes a third add-on has to add it there, or old code can stay in the test app.
- A chosen picture file is read through `readPicture` in `pictures.dart`, not with `readAsBytes`: a GIF over the limit is refused by its length. Profile pictures, banners and emojis are the exception: they are cropped first, so a GIF of 29 MB can end up small enough, and are read whole on purpose.
- A GIF comes from a phone's photos as it was chosen, so whatever takes one needs its own size limit and may not unpack all of its frames.
- `app/windows/CMakeLists.txt` says that two add-ons wait for the video player's download. A new add-on that downloads headers needs the same.
- An answer about the open server goes in through `_groupCame`, what a change of yours answers through `setGroup`. A call that gives a `Group` back makes it with `_groupFrom` or `_groupFromBytes`, so that it gets its turn. An answer that is left out must not be what the app goes on following the server from, and one that says the same as the last still counts for the order. A list that can be asked for twice at once needs a ticket, as `loadBlocked` has.
- Whether a DM counts as read when you leave it goes by `ChannelChat.readUpTo`. Whatever changes a DM's number while a chat beside the page closes has to call `notifyListeners` itself, as nothing else redraws then.
- What is asked for once as the app opens, or once because the server says it changed, goes through `_loadOnce` or `_loadLater`, so that a lost request is asked again.
- `MemoryTrim.siteAway` says that nobody sees the website's tab, `MemoryTrim.hidden` says it for the apps. It comes after the last hidden frame, the drawing's cache is emptied before it.
- `app/web/background.js` puts the sound engines of the audio players to rest and never closes one. It and `playCallSound` in `track_volume_web.dart` go by the same check of the browser: change them together.
