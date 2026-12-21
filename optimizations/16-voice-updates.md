# 16. Voice room updates

A single room now goes straight to LiveKit's participant list. Larger lists still ask which rooms are running first, including rooms that report zero participants. Overlapping readers share discovery and can finish as soon as their own rooms answer. A timed-out sidebar request leaves the lookup running for the next reader. The cache drops its oldest answers when full and keeps the existing freshness limits.

A call event uses one result for the participant list, screen share cleanup and call duration. Hanging up checks that chat. Startup cleanup reads all of the account's room and chat IDs in one SQLite query and checks its own calls. The 15-second sweep still covers missed events across the site. Failed reads leave the call and its stream open for a later check.

When a mute or join wakes several open views, responses ready together share one member directory. It is discarded in a microtask before the next I/O turn. Each viewer still gets their own room permissions, and anyone sharing a screen or using blocks or restrictions gets their presence rendered separately for each viewer. Applying display names and fonts now copies only changed parts of the response.

## Local measurements

The [benchmark](../tools/benchmark-voice.mjs) compares `1933c400` with these changes using Node 24.22.3 on one Linux machine. Each value is the median of three runs of that statistic. The middle pair ran in reverse order. Times in milliseconds include the whole workload named on each row.

| Workload | Median before | Median after | p90 before | p90 after |
| --- | ---: | ---: | ---: | ---: |
| 40 concurrent reads of one occupied room | 27.81 | 14.80 | 30.87 | 16.86 |
| 40 concurrent lists of 400 uncached rooms, one occupied | 32.73 | 32.91 | 35.53 | 35.28 |
| 100 cached lists of 400 rooms | 4.50 | 2.47 | 5.82 | 3.25 |
| Leave one of 24 active calls | 1.24 | 1.31 | 1.51 | 2.95 |
| Startup cleanup across 100 servers, 400 rooms and one active DM | 4.24 | 3.33 | 5.30 | 4.54 |
| Mute change with eight views open and 3,000 members | 143.50 | 54.92 | 196.52 | 75.42 |

The first three rows use the LiveKit adapter against a loopback service with 12 ms of delay per response. A single room took one request instead of two. Uncached large lists still took two requests and showed no consistent timing gain. One new run's p90 reached 81 ms.

The last three rows use the HTTP API, in-memory SQLite, and an immediate voice service stub. They include JSON decoding. The hangup checked one call instead of 24, although elapsed time with the stub was slightly higher and the p90 varied. Startup used three SQL statements instead of 104. The mute update read the directory once instead of eight times. The eight pending requests used the same signed-in account. [Tests with different accounts](../server/test/voice-load.test.mjs) check visibility separately.

Run `node tools/benchmark-voice.mjs server` from the repository root, then point the same script at the baseline checkout's server directory with matching dependencies. Each workload uses three warmups and 15 samples, or nine for the eight-view case. Run `npm test` from `server/` for the regression suite.

Two headless Chromium clients also joined a local LiveKit 1.14.1 server with room passes from the API. A synthetic tone reached the receiver, stopped on mute and resumed on unmute. The other listener stayed connected through a leave and rejoin. These checks cover server work and local transport. They do not measure conversational delay, microphone quality, device heat or performance on a mobile network.
