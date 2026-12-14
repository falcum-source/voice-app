# 7. Attachment uploads and recovery

## Changes

- Chat attachments of at least 2 MiB use up to three concurrent 512 KiB chunks over pooled connections. Networks with a connection size cap retain 8,000-byte chunks over fresh connections. Small ordinary uploads keep their direct path.
- Network exceptions, timeouts and HTTP 408, 502, 503 or 504 on chunk transfer or initialization trigger up to three retries with backoff. The final request that creates the attachment is sent once. A duplicate chunk with the same hash is acknowledged without rewriting the file. Changed duplicates and overlapping writes are rejected.
- Selecting the same public attachment in the same channel and sign-in can recover an interrupted upload, including after an app restart. The server offers only the contiguous prefix. The client verifies SHA-256 hashes for every skipped block. A size, header and trailer match alone cannot cause a different file to be reused. Server upload IDs rotate on resume so stale workers can no longer write.
- Temporary files use owner-only permissions. Upload ownership is tied to a hash of the current authorization value. Logging out removes the sign-in's partial files. Sessions expire after an hour without progress. The server rechecks the normal channel permissions, file size, type and content checks on finalization.
- Chat encryption still happens before splitting. No private message text, attachment body, encryption nonce or file path is saved for recovery. Automatic retries during a send reuse the same wire bytes. A freshly encrypted private attachment has a new nonce, so a manual retry or restart sends it from the beginning.

## Verification

Six server tests passed with `node --test test/pieces.test.mjs` from `server/`. They include exact byte checks, permission isolation, stale workers, repeated pieces, incomplete uploads, logout and normal media validation. Focused Dart analysis was clean. Flutter regression coverage lives in `app/test/upload_session_test.dart`.

## Limits

A server process restart loses its in-memory upload index. Only the contiguous verified prefix is reused, and switching between ordinary and capped networks changes the piece size. A lost final response can leave an unattached file for normal cleanup. The app does not automatically re-open files from disk or send attachments without the user's action after a restart. No live network throughput or battery benchmark has been performed.
