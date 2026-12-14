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
- [x] F9. Server settings → Welcome screen. Managers can enable a greeting, add rules, recommend up to three public channels, preview and save. Joining by link or code shows the greeting on new membership. Reopening an invite as a member skips it.

## Running the checks

- From the repository root, start a local LiveKit development instance with `livekit-server --dev --bind 127.0.0.1`, then run `bash tests/voice-reconnect.sh` with Chrome available.
- From `app/`, run `flutter test test/game_audio_test.dart test/welcome_screen_test.dart`.
- From `server/`, run `npm test`. The image checks require optional npm packages and the release build of `picture-check`. The video checks require FFmpeg.

## Suggested additions in priority order

- [ ] F1. Pre-call audio check with private playback, input and output selection, and a clipping warning.
- [ ] F2. One-tap ready check for voice rooms with a live count and a short countdown.
- [ ] F3. Scheduled gaming sessions with local times, RSVPs, reminders and a direct room link.
