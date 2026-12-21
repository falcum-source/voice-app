# Destinova QA checklist

## Regression checks

- [x] V1. A temporary LiveKit failure could mark a room as empty. A failed lookup now stays unknown and retries on the next read. Other rooms keep their results.
- [x] V2. The idle timer could announce a departure after a failed removal. It now retries on the next check without resetting the deadline.
- [x] V3. The admin dashboard could miss active rooms. The server checks participants when a room count is zero or missing.
- [x] T1. The audio comparison could pass missing or invalid samples. It now rejects both.

## Selected work

- [x] B1. Queued microphone switches behind startup and guarded against late publication after leaving. The Chrome test uses delayed test tracks. Check the real microphone indicator on hardware before release.
- [x] B2. Applied noise settings before publication and after the filter loads. Verify that the last setting wins in Chrome.
- [ ] B3. Reapply listening, microphone state and output after reconnect. Run the browser test with a local LiveKit instance, then verify two-way audio during a Wi-Fi to cellular handoff.
- [ ] B4. Android media mode and iPhone mixing configuration tests passed. Check real volume, routing and background audio with a game on both platforms. On iPhone, use headphones for full-volume mode. Speaker mode keeps echo cancellation and can lower other audio.
- [ ] B5. With optional dependencies installed, check LiveKit occupancy, both invite cards and agreement between Rust and TensorFlow image checks.
- [x] B6. Four simultaneous uploads received distinct IDs. Range reads worked before and after queued compression. The test now checks size without repeatedly downloading each video.
- [x] B7. Failed and rejected voice removals return a retryable error. A successful retry returns success.
- [ ] B8. Play a game in a two-person call on iPhone and Android. Switch from headphones to speaker and back. Check that the other person hears only your voice. Share your screen with Share sound on. They should hear the game without hearing themselves. Muting your mic should leave the game audible. Turning Share sound off should silence the game. Turn it back on and stop sharing from the system controls. Check that the game stops immediately. Try leaving during share startup and check for stray sound in the next room.
- [ ] B9. On both an iPhone and an Android phone, compare 15 minutes watching the same high-motion 1440p60 Windows share on the old and new builds. Start each run cool and unplugged, with the same brightness, network and room temperature. Use Settings → Performance to record the received size, fps, dropped frames, freezes and thermal state where available. Auto should keep motion smooth at up to 720p. Try Full, rotate and zoom, then switch to the mini player and system picture-in-picture. Check video stops behind a locked screen without interrupting voice or shared audio, then resumes on return. Check mute and stop watching. Repeat as the sharer, including an iPad in both orientations if available.
- [ ] B10. Compare [mobile voice calls](optimizations/15-mobile-calls.md#device-verification) with the old and new defaults on iPhone 17, iPad Pro 2020 and Android. Check 30 minutes of conversation with the screen on and locked, quiet speech, speaker and Bluetooth, and muting while sharing sound. Confirm the saved noise engine returns after cooling. Record thermal state and battery use under the same conditions.
- [ ] F9. Server settings → Onboarding. Managers set the welcome (title, text, colour, last button), rules, questions whose answers give roles (no roles with permissions), and up to three public "Start here" channels, preview and save. Someone joining goes through it and can't write until they finish; members can change their answers from the server menu. Servers that had the old welcome screen get onboarding with its greeting and rules.

## Critical Ops ranked voice experiment

- Open **Settings → Accessibility**. Confirm that `/search` and `/crosshair` start off and are hidden in chat. Manually typing a disabled command should keep it private. Enable each separately, check that only opted-in users get crosshair previews, and switch accounts on the same device to check that the settings are separate.
- On the test site, owners, admins and people selected for **Critical Ops ranked voice test** can also opt into **Ranked voice test**. No call should start from enabling the switch. With search enabled, use `/search player name` → **Ranked voice test** during a ranked match. The check uses the existing server API key and shows whether v2 returned completed results, no ranked results, or an unknown result. It never uses history or a public name to admit anyone to voice.
- With search off, select **Join voice test → Join simulated match** on two test accounts. Real microphone audio can reach other testers. After both have waited at least ten seconds, check mute and deafen in the shared call. Expect standby after 90 seconds, with a break of at least 30 seconds before another round. Leave early and check that the last peer returns to standby. Turning the voice switch off should immediately cancel waiting or end the call.
- Compare 15 minutes of standby with idle Destinova on Android and iPhone under the same conditions. Record battery and temperature. Verify no capture indicator, LiveKit connection, or game API checks while waiting. Check recovery after the OS suspends a backgrounded app. A timed-out session must require rejoining.
- Real matchmaking still requires a trusted way to link accounts and a live ranked feed with match ID, team and expiry. Live custom game events don't establish ranked membership.

## Running the checks

- From the repository root, start a local LiveKit development instance with `livekit-server --dev --bind 127.0.0.1`, then run `bash tests/voice-reconnect.sh` with Chrome available.
- With the same local LiveKit instance, run `node tests/ranked-voice.mjs` to exercise two voice clients in Chrome. It uses a temporary in-memory site and requires working local WebRTC.
- From `app/`, run `flutter test test/game_audio_test.dart test/iphone_voice_route_test.dart test/phone_screen_sound_test.dart test/voice_listening_test.dart test/welcome_screen_test.dart`.
- From `server/`, run `npm test`. The image checks require optional npm packages and the release build of `picture-check`. The video checks require FFmpeg.

## Suggested additions in priority order

- [ ] F1. Pre-call audio check with private playback, input and output selection, and a clipping warning.
- [ ] F2. One-tap ready check for voice rooms with a live count and a short countdown.
- [ ] F3. Scheduled gaming sessions with local times, RSVPs, reminders and a direct room link.

## Go Live ideas for a future chat

Proposed features only. Start with highlights and the recap. Check existing replay controls in app/lib/ui/stream_out_view.dart and session state in app/lib/stream_out.dart before building.

- [ ] Bookmark moments during a stream and export timestamps relative to stream start.
- [ ] Show duration, bookmarks and stream performance after stopping.
- [ ] Show connection health, bitrate and actionable warnings during a stream.
- [ ] Add a customizable Starting Soon countdown.
- [ ] Add streamer mode to hide sensitive in-app notifications and personal details.
- [ ] Let viewers send animated reactions with host controls.
- [ ] Let viewers vote in live polls.

Consider grouping these controls in a Live Studio dashboard.
