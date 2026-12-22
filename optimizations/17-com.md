# 17. COM Missions and matchmaking

The Missions drawer starts its request on hover or touch down. A second open within four seconds can use the same result. A new match result, a rating change, or a change to the player's card invalidates it. The snapshot belongs to one session and server. Every claim and equip still goes to the server.

The drawer slides at its final width. The lineup pauses behind it, and the selected preview starts animating when the slide completes. The five small previews each paint one frame of the original artwork. The mission list, History and Leaderboards build rows as they approach the viewport.

## What the server keeps

- Each player's mission totals, current win streak, distinct maps and winning modes advance with new game results. An existing backlog is read on demand in batches of 512, with a turn of the event loop and a new access check between batches. SQLite invalidates that player's checkpoint when history changes out of order. The original history and permanent style entitlements remain authoritative. The history index now supports both chronological replay and reverse chronological pages.
- Lobby counts, dashboard totals, failed searches and cleanup deadlines are local to the SQLite connection. Roster changes, rating edits and membership changes invalidate the affected entries within the transaction. External commits clear the cached entries. Rank counts exclude former members. Access checks, invites, profiles, penalties and match details are read for each requester.
- [Rust](../server/core/com.rs) selects whole parties by the highest Elo in each, and balances teams by everyone's own. For a party size of N, each team has room for at most `floor(team size / N)` such parties. Once enough nearer parties of that size have been considered to reach this limit on both teams, another adds no new way to fill seats. The search needs at most 40 candidates per anchor across both directions of the rating scale. The server still chooses a random side for each team.

## Local measurements

Run `node tools/benchmark-com.mjs` from the repository root. Pass another checkout's server directory as the first argument to run the same workloads there. Both directories need matching dependencies. The [benchmark](../tools/benchmark-com.mjs) uses loopback HTTP, an in-memory SQLite database and synthetic players. The last two measurements call the matcher directly.

These are medians in milliseconds on one Linux machine with Node 24.22.3, compared with `c6481954`. Each column takes the middle result of three runs, reversing the order in the second pair. The first read starts with 10,000 existing games and no checkpoint. Other rows discard three warmups per run. The profile includes records in all three modes. The dashboard row measures repeated reads of the same date range.

| Workload | Before, ms | After, ms |
| --- | ---: | ---: |
| First Missions read with 10,000 existing games | 37.60 | 26.48 |
| Rebuild after an edit to an old game | 33.57 | 22.14 |
| Repeat Missions read | 31.71 | 0.97 |
| Append one game and read Missions | 30.13 | 1.05 |
| Idle lobby with 600 players queued | 1.30 | 0.92 |
| Leaderboard with 10,000 ranked players | 22.50 | 1.79 |
| Profile with 30,000 ratings across the three modes | 60.30 | 3.47 |
| Dashboard with 10,000 players and games | 17.77 | 1.17 |
| Queue heartbeat with 200 trios and one solo | 11.15 | 1.28 |
| Search among 200 incompatible trios | 7.337 | 0.088 |
| Balance ten solo players for 5v5 | 0.053 | 0.015 |

In a Flutter widget test with all five rewards, counting calls to `_paintCom` over 34 frames after tapping Missions gave 204 before and 23 after at both 320 × 740 and 1540 × 1020. The next 30 frames took 180 and 30 calls respectively. Frames advanced by 16,667 microseconds each. These counts measure drawing work. Device frame times, network delay, the external game host and disk latency can still affect what a player experiences.
