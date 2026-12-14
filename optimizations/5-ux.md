# 5. User experience

## Changes

- Chat now saves reading positions for up to 32 channels on this device. Positions are scoped by server address and account and cleared at sign-out. Only IDs, a sequence number and offsets are stored. Preference writes are batched every two seconds and flushed on backgrounding.
- Restoration first loads older pages if needed. When the saved message is near the original offset, chat adjusts for changes in row height and nearby arrivals. Manual scrolling, search and switching channels take priority over a pending jump.
- The full-screen photo gallery waits 150 ms for navigation to settle before preloading a neighbor. It waits for the selected photo, skips hidden and thermally stressed devices, releases distant images from its own cache and retries failed speculative fetches on demand.
- A reconnect notice sits over the chat so the conversation stays in place. Interruptions under half a second produce no notice. Other errors still appear immediately.
- Decorative effects reduce to at most 20 updates per second when six of 24 frames exceed 16.7 ms on the build or raster thread, or iOS reports a warm device. They return to normal after 96 frames with at most two misses and normal temperature. Serious heat still pauses effects. User input and scrolling keep their normal timing.

## Checks and limitations

Run `flutter test --no-pub test/chat_places_test.dart test/ios_power_test.dart` from `app/`. Tests cover preference isolation, corrupt data, bounded history, sign-out, transient reconnects, preloading and effect rate selection.

After a large amount of new activity or a deleted message the saved row may be outside the built viewport. In that case the saved pixel offset is approximate. An abrupt force-quit may lose the last two seconds of scroll updates. Gallery downloads already in flight can finish. Battery use and frame pacing need real-device testing.
