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
| Android update, download | 59 MB | 19 to 22 MB |
| FFmpeg in the Windows app | 93 MB | 3.4 MB |

## Memory and pictures

| | Before | After |
| --- | ---: | ---: |
| Growth after 40 GIFs of 2.5 MB scrolled past | 232 MB | 29 MB |
| Six pictures in a chat, download on a phone | 9,536 KB | 1,533 KB |
| Six favourite GIFs in the picker, download | 64,353 KB | 13,533 KB |
| All nine paintings as small samples | 68.7 MB | 19.2 MB |

## Calls and streams

- Watched video on Windows goes from the decoder's memory straight to a picture: 5.45 to 0.90 ms of processor time a frame at 1440p.
- Noise removal on Windows: 0.31 to 0.14 ms for each 10 ms of sound (measured on Linux).
- A camera shown small arrives at 0.70 Mbps instead of about 2 from an iPhone. Cameras nobody can see stop after 20 seconds.
- An iPhone's shared screen that nobody watches makes no pictures. It made 20 to 30 a second.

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

A push that builds the website, the server and the Windows test app took 8.4 minutes (the middle of 33 on December 22) and takes 6.3 (the middle of the last 8), with more tests than before. The app's tests run on five machines, shared out by the times in `.github/app-test-parts.mjs`. When a new test file takes 20 seconds or more, add its time there.

## When changing this code

- A message row is kept while what it was made from stays the same. Anything new it reads from elsewhere belongs in `around` or `madeOf` in `_messageList` (`chat_view.dart`).
- A chat's page is kept too. What it reads from the app without listening belongs in `ChatSurroundings` (`home_screen.dart`). In `ChatView` use `_onTop` and `_page`: `ModalRoute.of(context)` signs the whole chat up for everything that opens over it.
- New fields of a channel or a member belong in `Group.sameInChat`. After changing a `Group` in place, call `changedHere()`.
- Heroes don't fly in this app (`HeroControllerScope.none`), which saves a search through both pages.
- `StillPanel` can't go around a `BackdropFilter` or `BlendMode.plus`.
- The app has Flutter's own texts in its eight languages only. A ninth goes in `l10n/flutter_texts.dart`.
- The touching letters listed in `_MembersViewState` belong to the Inter font. Measure them again if the font is replaced.
- When a page starts to open slowly, count the widgets built in its first frame in a widget test. That is where most of the time went.
