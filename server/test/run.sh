#!/usr/bin/env bash
# The server's tests as `npm test` runs them, only faster: four files at a time, then the few that a busy machine can
# upset (short real-time limits, or a server that outlives its database) one by one. This is a file of its own because
# the live server's updater holds back any release that changes package.json (vps/rolling-live.mjs, classify).
set -euo pipefail
cd "$(dirname "$0")/.."
node --test --test-concurrency=4 "test/!(com|custom-status|hardening|killfeed|livekit-wait|recover-server).test.mjs"
node --test --test-concurrency=1 "test/@(com|custom-status|hardening|killfeed|livekit-wait|recover-server).test.mjs"
