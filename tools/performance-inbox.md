# Reading Windows performance recordings

Run `PERF_SITE=test node tools/performance-inbox.mjs` for the Windows test app.
Use `PERF_SITE=live` for release builds. Omitting the site checks both.
The reader returns measurements for up to 30 finished recordings updated
in the last day. Pass an ISO date as the first argument to change the cutoff.
Set `PERF_AUTHOR` to an exact account name to limit which reports are fetched.

Allow HTTPS to the selected host in the published environment. Use the existing
proxy that adds bearer authorization, or bind the site's current ticket bearer
as a network secret scoped to that host only. See [VPS ticket credentials](../vps/README.md#ticket-credentials).

| Site | Host | Network secret variable |
| --- | --- | --- |
| test | test.destinovacall.com | DESTINOVA_TEST_KEY |
| live | destinovacall.com | DESTINOVA_LIVE_KEY |

The reader adds the Bearer prefix. Keep these credentials in the secure
environment settings. They also grant ticket administration access.
Never paste keys into chat or commit them. The VPS uses separate keys for
report encryption. Only the ticket bearer belongs in the reader.
