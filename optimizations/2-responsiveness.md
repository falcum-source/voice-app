# 2. App responsiveness

## Changes

- The app restores the last desktop DM using the list already loading at startup. It retries if that DM is missing. Server startup prioritizes opening the selected channel over prefetching other servers.
- Opening a server shares a pending lookup with prefetch and the forward dialog within the same sign-in session. Its first response now supplies the starting mark for live updates. Previously opening an uncached server immediately triggered a second request for the entire server. Cached servers still show immediately and refresh in the background.
- A channel switch can restart the live poll without restarting a pending call or server refresh. The next poll waits for existing responses. Each replacement subscription gets independent state.
- When only typing or the live mark changes, the typing row and open mention suggestions can update while message bubbles and media players stay mounted. The app skips the history merge and disk cache rewrite. Read receipts, edits and changes to other page data still refresh history.
- The app retains full details for up to eight servers on phones and 24 on larger platforms. The current server and voice call's server stay available. Server summaries stay available for all servers. A server outside the cache requires a fresh lookup. Background prefetch stops at the limit and pauses on phones in the background.
- After 20 seconds in the mobile background, decoded chat snapshots are released alongside cached images. Pending writes and persisted history are kept.

## Verification

Run from `app/` with `flutter test --no-pub test/live_restore_test.dart test/chat_unread_test.dart test/ux_performance_test.dart`. The tests cover shared requests, session changes, live subscriptions, retaining the mounted history across remote typing, and applying subsequent message edits. The existing last-page cache remains limited to 40 messages per chat and 20 persisted chats.

No new message text or member information is persisted. Time to first useful frame, resident memory and battery impact still need measurement on phones and representative large servers.
