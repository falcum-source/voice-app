# 7. Message delivery and recovery

A pending message retains its original random send tag through retries. The server stores that tag with the message and checks channel access before looking for duplicates. A repeated request from the same user in the same channel returns the original message without another insert or notification. The SQLite migration adds a nullable column and a partial unique index. Allow for the index build when first starting on a large database.

Once the server advertises retry support, the app can save up to 64 prepared requests in preferences. It encrypts each record with AES-GCM using a session-derived key. This protection depends on the security of the login token. The request keeps the original DM ciphertext and completed upload IDs. See [upload recovery](7-uploads.md) for partially transferred files.

A successful refresh of the open channel can replay outstanding requests for that sign-in and server within 24 hours. After a restart, reopen the channel to resume. Logout clears the queue. Cancellation cannot recall a request already received by the server. Persistence is best effort if storage fails or the queue is full. Older servers retain manual retry. Backgrounding also flushes pending draft changes.

The sidebar and recent group polls can send conditional requests. Only a matching HTTP 304 reuses a stored response. Switching sign-ins clears both entries. This saves transfer when the server supports validators. The server still processes the request.

Tests cover server restart, tag isolation, lost responses, duplicate replay attempts, logout, malformed records and conditional polling. See [regression checks](12-regression.md).
