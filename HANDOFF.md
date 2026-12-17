# Call audio handoff for listening tests

The integration branch is `audio/reconciled` in [falcum-source/voice-app](https://github.com/falcum-source/voice-app). Keep it separate from production. No merge, release or deployment is authorized. Pause audio tuning until the user reports listening results.

- The source checkpoint is `fe9d75163e7077a31b113be41dfc41ee75a392f7`. The handoff commit adds only this document. To reproduce the checkpoint without disturbing other work, use `git worktree add --detach ../voice-audio-checkpoint fe9d75163e7077a31b113be41dfc41ee75a392f7` after fetching the branch.
- The pre-change comparison is GitHub main at `76bc4e9172b916084ba1b449c5d2f9c55955f1b7`. All 53 saved files were reconciled. Twelve already matched the new base and 41 needed review. The 21 source commits changed 51 paths. The branch retains the newer native Rust engine, Android package, session and device handling, and screen sharing.
- The defaults use speech-sensitive gain and Normal suppression. A short opening sound and echo guard protect speaker calls. Headphones skip the speaker wait. The two-second fallback remains available if protection is unconfirmed. On a fresh 8 or 16 kHz iPhone headset call, RNNoise carries speech while the standard model warms up. Settings remain adjustable.
- The automated checks covered Flutter analysis and 668 tests, 395 server tests, local browser calls, native microphone and mute simulations, and Android. The final Android run passed 13 tests with zero lint errors and 25 warnings. The final shared cleanup harness passed 11 tests. The release Rust tests with bundled models passed ten unit tests and one integration test. These Linux checks do not replace Xcode, Visual Studio, real device drivers or listening tests.
- Known limits include very soft words under hiss, abrupt room sounds, taps and platform-specific Bluetooth routing. The optimized iPhone simulation opened on 65 of 72 selected difficult fresh-start clips. All 88 background-only clips stayed closed. Strong met the extra tap reduction target in 85 of 135 trials. One additional 16 kHz comparison favored Speed over Lighter. Measured processing lag excludes the live network and hardware.

**Next step** — Use the exact branch revision for private Windows, iOS and Android test builds against a non-production service. Start with a quiet iPhone speaker call, then repeat with a Bluetooth headset. Compare with the pre-change revision on the same devices.

## Listening checklist

Use two devices in separate rooms and a private test call. Keep the default settings first. Repeat in both directions on Windows, iPhone and Android.

- [ ] **Microphone quality** — Speak normally and then loudly. Listen for clipping, muffling, pumping or echo. Confirm mute and push-to-talk release cut the mic.
- [ ] **Background noise** — Join and unmute beside a fan. Speak immediately, pause, then turn the fan down. Listen for hiss, opening sounds or sudden silence.
- [ ] **Quiet speech** — On iPhone, say a soft first word, pause and speak softly again. Compare a fresh launch with a second call. Check the first and last syllables.
- [ ] **Latency** — Count alternately, then try quick interruptions. Note any delay on join or unmute separately from the delay during steady conversation.
- [ ] **Keyboard sounds** — Type and tap the screen during pauses and while talking. Compare Normal and Strong. Check that T, K and S sounds survive.
- [ ] **Overlapping speech** — Talk at the same time for five seconds. Check whether each person can hear both voices without dropouts or echo.
- [ ] **Bluetooth** — Connect, disconnect and reconnect a headset mid-call. Switch to speaker and back. Check the active mic, volume and the first word on every route. Hang up and check the next call.

For each issue, note both device models, OS versions, headset, network, call mode, who heard it, and the shortest steps that reproduce it. Record only with consent.
