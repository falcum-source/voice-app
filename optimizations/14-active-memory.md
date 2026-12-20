# 14. Active chat memory and update costs

The original media cache limits and eviction rules from `be702987` are restored. The measurements below cover data in a mounted Flutter timeline. The engine, rendering surfaces, sound, video and other native allocations contribute separately to total resident memory.

## Live Dart objects

[Before](https://github.com/falcum-source/voice-app/actions/runs/50613724469) and [after](https://github.com/falcum-source/voice-app/actions/runs/50615116296) used Flutter 3.50.2 on hosted Linux runners. Both runs used the same [benchmark](../app/test/history_bench.dart) and original media settings. It decodes pages of 50 plain text messages from five senders, mounts the real reversed timeline with fixed-height rows and compares the live Dart heap to the same timeline with no messages. Only the test process asks the VM to collect before each sample.

| Mounted chat | Before, build 2173 | After, build 2175 | Decrease |
| --- | ---: | ---: | ---: |
| 5,000 messages | 3,245,088 bytes | 1,765,152 bytes | 45.6% |
| 20,000 messages | 12,360,704 bytes | 6,391,408 bytes | 48.3% |
| One plain message object, excluding its referenced objects | 256 bytes | 112 bytes | 56.3% |

After clearing the timeline the VM reported zero live message objects in both runs. Object size depends on the platform and runtime. The separate [typing test](../app/test/chat_performance_test.dart) measured the resident memory of the entire debug test process at 396.2 MiB before the changes and 400.0 MiB after them. Those two runs do not establish an overall RAM reduction.

In build 2175 the [page replacement test](../app/test/message_history_test.dart) measured a median of 295 µs for the flat list and 31 µs for the shared blocks. Each sample updates the last 50 of 20,000 rows and finds the unchanged prefix. This comparison uses ten warmups and 31 alternating paired samples on the same runner. It excludes the first conversion to blocks, networking, decoding and drawing.

The measurements compare `f6aa866e` and `cb304f2a`. A follow-up [run on `d52be3ce`](https://github.com/falcum-source/voice-app/actions/runs/50616205399) also covers large member lists, unread divider changes and multiple pending sends. For 3,000 members with two common role IDs, loading each member independently held 1,505,840 bytes above the empty baseline. The server directory parser held 1,125,584 bytes with all 3,000 members present, a 25.3% decrease. The role lists remain independently editable.

Browser timer resolution can exceed the time for a single page update. The browser test therefore times 32 updates per sample and reports the median per update. It keeps both timings informational and checks the updated rows regardless of elapsed time.

## Why memory and work decrease

* Plain messages pack their flags into one integer. Editing a message, attaching a file or creating a poll allocates the extra fields when needed. Equal sender strings can share storage within one page. Member role IDs and presence strings also share storage within each server response.
* Day boundaries use the UTC offset at each message. This avoids populating calendar component lists on every timestamp stored in the VM. Timestamps on screen still use normal date formatting.
* New pages share complete blocks of 128 older rows after the prefix reaches 512 messages. Replacements retain no links to earlier lists. The timeline checks shared blocks by identity and compares the remaining rows individually. The unread line uses the existing position map, so clearing it keeps the index.
* Closing a chat drops the old history while in-flight requests finish. Pending posts still complete. Tests cover late confirmations, concurrent sends, local row keys and out-of-order replies.
* Windows defers the three cue players and three soundboard slots until needed. Alerts, ringing and voice cues stay independent. The soundboard can still overlap three sounds. Phones retain startup initialization to preserve call audio routing.

## Reproduce

From `app/` with the locked dependencies installed, run the profiler separately from the other tests.

```sh
flutter test --no-pub --enable-vmservice -r expanded test/history_bench.dart
flutter test --no-pub -r expanded test/message_history_test.dart test/chat_timeline_test.dart test/chat_unread_test.dart test/mention_suggestions_test.dart test/sound_player_test.dart
```

For device comparisons use the same release configuration, account, channel, window size and call workload. Record the platform RAM counter in Settings → Performance before opening a chat, during scrolling and typing, and during a call. On Windows use the private working set for resident private RAM. Commit and GPU memory are separate counters. Check the first sound after launch, first call, overlapping soundboard clips, video playback and channel switching on hardware. The test process cannot establish a 10 MiB whole-app budget.
