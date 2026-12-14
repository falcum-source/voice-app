# 1. Server performance

## What changed

- Sending a mention now looks up each distinct handle through the existing case-insensitive username index. A second index restricts matches to current members. The original exact displayed-name comparison, blocking and channel visibility checks still apply.
- Searches filtered by sender resolve IDs and handles once, then use the existing channel and sender index. Former members' messages remain searchable. Literal substring matching, visibility, filtering and pagination are unchanged.
- Presence changes now fetch affected server IDs and deduplicated friend and DM participants in two queries. A user with 200 conversations previously needed 203 queries. Group detail loads active mutes in one query.
- Room lists reuse permission checks within one viewer's synchronous listing. The response reads permissions again after waiting for LiveKit. DM summaries and group notification titles reuse member rows.
- Push notifications parse settings, build the payload and record the unread target once per recipient. Delivery and failure handling still run for each signed-in device.

## Measurements

Local Node 24 and in-memory SQLite, comparing against commit `c58c6c6`. Each row shows the median of 13 calls from one run. The old and new queries returned matching IDs. Other tests ran concurrently, so elapsed times vary substantially. These measurements cover the individual lookups, excluding network, message rendering and actual push delivery.

| Lookup | Dataset | Before | After |
| --- | --- | ---: | ---: |
| Two distinct handles | 10,000 members with unique base names | 70.79 ms | 0.022 ms |
| DM presence recipients | 200 two-person DMs | 13.05 ms | 0.62 ms |
| One sender by name | 50,000 messages in one channel, five matching messages | 102.62 ms | 0.39 ms |

## Scope and next checks

No new index, migration or Rust binary is required. SQLite already performs the indexed work in native code. Sending account settings, membership and device records to Rust would add copies while the remaining work involves SQL and Apple network requests. Free-text searches without a sender still use SQLite substring checks. A full-text index would need separate parity testing for literal punctuation, short terms and private message exclusions.

The regression cases in `server/test/push.test.mjs` and `server/test/unread-performance.test.mjs` cover multiple devices, a nonmember, similar names, restricted join permissions and revocation between listings. Run `npm test` from `server/` for the full suite.

All 31 focused tests across 12 server test files passed, including push, search, chat, rooms and role permissions.

## Integrated test run

287 passed and six optional integration checks skipped. The skips cover LiveKit, image moderation and invite-card rendering. The first run exposed a missing permission snapshot on the stream status route. After the fix, all ten custom-status tests and the full server suite passed.
