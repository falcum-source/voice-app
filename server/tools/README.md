# Checking a reported Destinova secret

Use a trusted private terminal and an authorized, current database or a consistent SQLite snapshot. A copy made without the write-ahead log while the server is running may miss recent changes. Keep the database on the trusted host.

From the server directory, with Node 22.13 or newer, run

```sh
node tools/check-exposure.mjs /path/to/destinova.db
```

Paste the reported value only at the hidden prompt. Keep it out of command arguments, logs, tickets and screenshots. The tool opens the database read-only. It prints only match flags. It does not contact the service or decrypt messages.

| Result | Meaning and response |
| --- | --- |
| matchesPrivateKey | The supplied bytes derive a registered X25519 public key. Treat the corresponding private key as exposed. Pause sensitive chat, contain affected devices and sessions, and plan key replacement. Password reset discards the old wrapped private key and can make old messages unreadable. |
| matchesPublicKey | The value equals a public key shared with chat participants. A public key alone does not establish exposure of its private half. |
| matchesStoredSession | The token hash exists. The session may have expired. Revoke affected sessions, including the current session if copied. |
| matchesServerKey | The exact string matches a stored server secret. Arrange server-side rotation and invalidate dependent links. |
| All false | No match in this snapshot. Deleted sessions, historical keys, individual link signatures, conversation secrets and credentials outside this database are not ruled out. |

Check the environment where the report originated. The test and production databases are separate. Do not send a database or any private keys to a chat for verification.

After the updated server and app are deployed, **Your account → Sign out everywhere** revokes account sessions with password confirmation. It preserves the account key and cannot invalidate a private key already copied elsewhere. Update every device to migrate old local preferences. If migration fails, the app warns at sign-in and keeps the remaining old records for retry. Browser storage cannot protect against code already running with the site's privileges.
