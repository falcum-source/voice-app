# 6. Server load and responsiveness

## Main thread and data handling

For a file-backed server, admin history reads now use a single worker with a read-only SQLite connection. Each chart reads a consistent WAL snapshot. Rust aggregates the samples in that worker. The worker starts on demand and shuts down after a minute idle, releasing its heap, database handle and WebAssembly memory. In-memory test databases retain the synchronous path because a separate connection cannot see them.

Performance reports now use asynchronous gzip and WebCrypto AES-GCM outside the write transaction. Existing encrypted reports remain readable. Revisions of the same report run in arrival order, with a second ownership and session check before writing. A server with 64 outstanding uploads or more than 32 MiB of pending report text returns HTTP 503 for excess uploads. The previous per-report 4 MiB limit still applies. Retention runs when adding a report, avoiding a scan on each update.

## Incremental work and invalidation

- Display names and fonts load once. Edits replace only the changed handle. Renames and account deletion discard old entries.
- New platform usage grants only the user's matching roles. Joining a server fills only that member's platform roles. Enabling platform roles still backfills existing members.
- Sample recording, daily totals and hourly retention commit together. Failed flushes preserve the unsaved accumulation for retry. Daily totals skip unchanged writes and refresh after activity, voice use, account deletion or Belgian midnight.
- The sample cache stores up to two sets of aggregate results per range. Recorder writes and pruning invalidate it. Changing time windows recheck the first and last indexed samples. Signups, accounts and message counts are queried fresh. External edits to historical samples outside the recorder require a reader restart if both bounds remain the same.

## Checks

From `server/`, run `node test/server-load.mjs` for the automatic load regression check. It builds a disposable WAL database with 115,200 five-minute samples, compares a worker result to the synchronous implementation, verifies timers still fire, requests 12 concurrent warm charts, and checks that a new sample invalidates the cached peak. It fails on mismatched answers, a blocked timer or excessive relative warm time.

In the last local run, the cold year chart took 674 ms including worker startup, 79 main-thread timer callbacks ran during that read, and 12 concurrent warm charts finished in 101 ms total. These are local workloads under variable CPU contention. They do not measure production HTTP latency, many simultaneous voice calls or real traffic. A cold read still incurs SQLite and memory costs, and activity rollups still run on the writer connection.

All 18 focused tests passed across growth, names, platform roles and performance reports. They include concurrent uploads by competing owners, authentication tag tampering, legacy report decoding, handle reuse, same-timestamp sample replacement and unchanged daily write counts.
