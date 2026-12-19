# 13. Search, chat and refresh costs

These measurements compare `143a2d4c` with the performance changes on the same Linux host using Node 24.22.3, Flutter 3.50.2 and headless Chromium. Measurements preceded the separate audio changes in `7b2185f2`. Each pair shows **before → after in milliseconds**. They measure individual operations on synthetic data. A real user's wait also depends on the network, hardware and workload.

## Server

| Operation | 1,000 messages | 200,000 messages | 500,000 messages | 500,000 messages, p90 |
| --- | ---: | ---: | ---: | ---: |
| A common word | 2.17 → 2.02 | 99.17 → 2.26 | 238.20 → 2.10 | 263.59 → 2.60 |
| One frequent sender | 2.18 → 2.29 | 93.31 → 2.27 | 228.15 → 2.34 | 277.44 → 2.95 |
| A word in every 50th message | 1.64 → 1.54 | 30.10 → 3.18 | 69.69 → 3.25 | 73.68 → 4.59 |
| No matching messages | 1.50 → 1.49 | 25.95 → 21.64 | 61.44 → 51.90 | 65.32 → 57.36 |
| Three pins | 1.36 → 1.29 | 14.47 → 1.24 | 35.07 → 0.99 | 38.64 → 1.51 |

The [server benchmark](../tools/benchmark-server.mjs) signs into a local server with an in-memory SQLite database. It measures the request through JSON decoding and excludes setup. It checks row order and, for searches, the pagination flag after each sample. Each workload uses four warmups and 13 samples. The table shows the median of three run medians and, in the last column, the median of the runs’ 90th percentiles. The second run tested the new code first.

Common search in a 500,000-message channel was about 113× faster. History size and the frequency of matches matter. In a 1,000-message channel the difference for the same query was 0.15 ms, and a sender search took 0.11 ms longer. The fixture uses a single sender. A real server can have gaps between messages in a given channel.

Search now visits disjoint sequence ranges starting at the newest entry in the allowed channels. It stops after 51 visible matches and returns up to 50. The first range covers 1,024 sequence numbers, the next extends to 16,384, and the final one reaches the oldest entries. A miss can still scan the whole history. Blocks, hidden rows, platform restrictions and the other visibility predicates apply before each limit. Encrypted messages stay out of server search.

The new partial SQLite index contains only active pins. Opening an existing database builds it once without rewriting messages. On a separate file with 500,000 messages and three active pins, opening took 5.4 ms before, 35.2 ms during the upgrade and 3.9 ms on reopening. The file grew by one 4 KiB page. The first open can take longer on a larger database or slower disk.

## Shared Flutter client

| Operation | Dart VM | JavaScript | WebAssembly |
| --- | ---: | ---: | ---: |
| New arrival, short chat | 22.37 → 22.92 | 64.10 → 61.70 | 16.55 → 12.49 |
| Read receipt, short chat | 13.68 → 1.51 | 50.10 → 6.40 | 11.81 → 1.91 |
| Mention per key, 50 members | 0.07 → 0.03 | 0.19 → 0.12 | 0.14 → 0.08 |
| New arrival, long chat | 24.29 → 17.67 | 73.90 → 56.50 | 17.96 → 12.01 |
| Read receipt, long chat | 18.98 → 1.21 | 62.30 → 6.70 | 14.84 → 1.84 |
| Mention per key, 3,000 members | 2.72 → 0.17 | 5.41 → 0.40 | 3.22 → 0.31 |
| Server details, validated | 4.19 → 0.20 | 14.40 → 1.06 | 23.65 → 0.94 |
| Server details, full response | 5.84 → 1.42 | 14.34 → 3.84 | 25.00 → 2.25 |
| Inbox, validated | 0.72 → 0.19 | 2.86 → 0.66 | 2.06 → 0.90 |
| Friends, validated | 0.60 → 0.20 | 2.22 → 0.74 | 2.24 → 1.05 |

The Dart VM column uses the median of three run medians with the order reversed on the second run. Browser columns use one paired run per runtime. Short-chat arrivals on the Dart VM took 0.55 ms longer at the median. The 90th percentile moved from 25.12 to 27.86 ms. In two additional arrival-only runs the change went the other way, so there is no clear short-chat gain on the VM. The larger history and receipt-only updates show more consistent savings. Compare changes within each column, since the test runtimes have different overhead.

The [chat benchmark](../app/test/chat_bench.dart) applies a decoded 50-message page to a mounted chat and pumps one frame. It takes 31 samples after 21 warmups, measuring arrivals first to avoid warming up the old message list on receipt changes. Each arrival appends one message. Receipts alternate between sent and read on the final message. The short chat starts with 50 messages and 50 members. The longer history starts with 20,000 messages and 3,000 members. Mention timing covers the synchronous input listener per character in `@player20`, averaged across the handle, with seven warmups and 21 samples. These tests exclude network, decoding the chat response and GPU presentation.

The [refresh benchmark](../app/test/poll_bench.dart) uses in-process HTTP fixtures. Each measurement covers five refreshes, divided by five, for 21 samples after six warmups. The response body for a validated refresh of 200 DMs drops from 87,943 bytes to zero. For 500 friends it drops from 58,080 to zero. The 3,000-member server details already had conditional requests. Reusing the member models saves parsing on a match. Servers and proxies that send a full identical response still work.

The client always checks access with the server. It keeps one snapshot each for the sidebar, the most recent server and the friends list. Each of these has a 512 KiB response limit. The inbox retains the existing single response and opened previews. Sign-out or memory pressure clears the snapshots. A receipt change updates the delivery label and open reader list independently. New messages reuse the older timeline index and visible rows measure their available width together.

## Reproducing the comparison

Copy the three linked benchmark files from this revision into the same paths in a separate checkout of `143a2d4c` for the baseline. Install each revision’s dependencies with its lockfiles and run each command separately on an idle host. Start in the repository root.

```sh
for size in 1000 200000 500000; do
  for job in common sender occasional absent pins; do
    node tools/benchmark-server.mjs server "$size" "$job"
  done
done
cd app
flutter test --no-pub -r expanded --concurrency=1 test/chat_bench.dart test/poll_bench.dart
flutter test --no-pub -r expanded --platform chrome test/chat_bench.dart test/poll_bench.dart
flutter test --no-pub -r expanded --platform chrome --wasm test/chat_bench.dart test/poll_bench.dart
```

For device results, compare the same chat and server on the same Windows, Android and iOS hardware. Check frame pacing, memory after repeated navigation and power use during a call. Flutter test timings cannot establish those results.
