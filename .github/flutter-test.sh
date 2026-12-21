#!/usr/bin/env bash
# The first Linux Flutter test downloads LiveKit's native library. Retry only
# a transient HTTP failure from that hook, before the tests start.
set -euo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3; do
  if flutter test "$@" 2>&1 | tee "$log"; then exit 0; else status=$?; fi
  if [[ $attempt == 3 ]] || ! grep -Eq 'Failed to download (checksum for )?https://github\.com/livekit/rust-sdks/releases/download/livekit-ffi/[^ ]+: HTTP (408|429|5[0-9]{2})' "$log"; then
    exit "$status"
  fi
  echo "::warning::LiveKit download failed on attempt $attempt. Retrying."
  sleep $((attempt * 3))
done
