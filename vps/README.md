# Destinova on its own server

One server runs everything: the live site and API (`destinovacall.com`), the test site (`test.destinovacall.com`)
and voice, camera and screen sharing (LiveKit, `voice.destinovacall.com`). Nothing is hosted on Hostinger or
LiveKit Cloud any more, so there are no limits on requests at once and no per-GB billing for voice.

GitHub Actions publishes `deploy-test` from `main` and `deploy` for releases. The VPS checks once a minute.
The live host has a systemd override for [rolling API updates](rolling-live.mjs). The test site still uses
the updater in `setup.sh`. A push to `main` does not replace the live updater or release a production build.

## Ticket credentials

The managed sites use `/var/lib/destinova/live` and `/var/lib/destinova/test`. Each generates its own
private `.ticket-keys` directory on first startup with ticket access enabled. Only `tickets.key` is a
bearer credential. Provision it privately in the corresponding host's network secret. The live reader
uses `DESTINOVA_LIVE_KEY` and the test reader uses `DESTINOVA_TEST_KEY`. Never copy one to both hosts.

The separate `reports.key` stays on the server. Keep an access-controlled backup of the keys separate
from the database. A database backup alone cannot restore access to reports. Do not delete the key
directory, publish it, or put it under the web root. The live and test processes share a Unix account.

On these two sites the legacy `TICKETS_KEY` setting enables the feature and derives a decryption-only
fallback for old reports. It cannot authorize API requests. Two minutes after startup the primary
process attempts to re-encrypt old reports, checking each replacement before an atomic update.
Keep the legacy setting available for recovery of older backups. Clearing it disables ticket access.
Other installations retain their existing environment-based credentials.

The health endpoint's `X-Destinova-Ticket-Auth: site-v2` marker indicates the managed site keys loaded.
It contains no secret material. When rolling back application changes, retain the credential module
and its wiring in both `server.mjs` and `app.mjs`. An older release without that wiring could accept
the retired key again.

## Live API updates

The override runs the installed copy in `/usr/local/lib/destinova` under a lock. Every release goes out on the
first check after it's published (within a minute), whoever is in voice: LiveKit is a separate service that updates
never restart, so calls carry on, and apps only reconnect to the API for a moment.
Changes to `db.mjs`, npm dependencies or picture models need compatibility review. Check other migrations
and in-memory state before publishing since two API processes can overlap briefly against one SQLite database.

The updater warms a loopback standby, verifies its health and redirects new Caddy connections to it.
It then sends the old API `SIGUSR2` (only if its `/api/health` has `X-Destinova-Update-Notice: 1`; an older
server would die of it): the server answers every waiting request at once, tells the apps a server update is
starting (they show "Updating Destinova…" until they reach the server again, at most 90 seconds) and closes its
connections for a minute, so Caddy's next requests reach the standby.
If the old upstream pool stays busy, it gracefully reloads Caddy with its unchanged HTTP configuration.
A reload can close WebSockets. The updater waits for established connections
to drain before restarting the primary. It checks the new primary before returning traffic. A failed
activation attempts rollback behind the standby. A failed handoff holds that revision for investigation.

After a backend release it keeps watching for 6 hours (`/var/lib/destinova-rollout/watch.json`), once a minute:
if `/api/health` fails 5 checks in a row (not counted while LiveKit itself is down), or systemd restarts the API
3 times within 15 minutes (`NRestarts`, a crash loop), it checks out the previous good revision, restarts the API
(after the same update notice) and holds the bad one with `failed-<sha>`, so it isn't put out again; a newer
release goes out as usual. Every release and rollback is noted in `/var/lib/destinova-rollout/releases.log`.
To put a held revision out anyway, delete its `failed-<sha>` file; the next check deploys it.

Check the current state without changing the route or printing environment settings.

```sh
git -C /srv/destinova/live rev-parse --short=12 HEAD
systemctl is-active destinova@live destinova-roll-bridge livekit caddy
journalctl -u destinova-update.service -n 40 --no-pager -o cat
tail /var/lib/destinova-rollout/releases.log
```

A release that changes `db.mjs` stops with "needs compatibility review" until the change is recorded as checked. Nobody
has to be at the server for that: once the schema change is checked as safe while old and new copies overlap (e.g. only
a new nullable column, table or index) and the version before still runs on the changed database (a rollback), add git's
id of the file (`git hash-object server/db.mjs`) with what was checked to [reviewed-db.json](reviewed-db.json) on `main`.
The updater reads that list from GitHub at each check, so it also lets out a release that is already waiting. A live
release whose `db.mjs` isn't on it fails in Build before anything is published. On the server itself, one exact release
can still be approved by hand:

```sh
node /usr/local/lib/destinova/rolling-live.mjs approve
```

To run a check by hand at once, under the same lock as the timer (`now` does the same as `update`; it's kept from
when backend releases waited for a quiet time in voice):

```sh
flock /run/destinova-rollout.lock node /usr/local/lib/destinova/rolling-live.mjs update
```

The sites and LiveKit restart by themselves after a crash, without the default limit that makes systemd give up
after a few quick failures (`StartLimitIntervalSec=0`, in setup.sh). On a server set up before that, once:

```sh
for u in livekit destinova@; do mkdir -p /etc/systemd/system/$u.service.d
  printf '[Unit]\nStartLimitIntervalSec=0\n' > /etc/systemd/system/$u.service.d/90-keep-restarting.conf; done
systemctl daemon-reload
```

Changed packages (`package.json`, `package-lock.json`) and models can't be approved either way: the rollout runs no
`npm install`. A `package.json` in which only the commands (`scripts`) changed goes out like any other file.

## Keeping the source private (PUBLIC_REPO)

The server fetches `deploy` / `deploy-test`, `vps/reviewed-db.json` and the apps' downloads from
`github.com/falcum-source/voice-app` without signing in. For the source to be private, that name has to belong to a
public repository with only those, and the source to one with another name. In the source repository, set the variable
`PUBLIC_REPO` (`falcum-source/voice-app`) and the secret `PUBLIC_REPO_TOKEN` (a fine-grained token for that repository
only, Contents: read and write): build.yml then publishes there. Without the variable it publishes to its own
repository. `main` there needs one commit before the first run, and both deploy branches and the release that
`latest.json` and `held-apps.json` point at have to be copied over first. The server's own code on the deploy branches stays readable.
The scripts below that are fetched from `main` have to be copied there too before they're used on a server.

The updater doesn't update itself. After a change to `rolling-live.mjs`, put it on the server once:

```sh
cd /usr/local/lib/destinova && curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/rolling-live.mjs -o new.mjs && node --check new.mjs && mv new.mjs rolling-live.mjs && echo "Updater installed"
```

The test site gives way to the live one when both want the processor or the disk (`CPUWeight=20` against 100, in
setup.sh). On a server set up before that, once, the first line below: it works at once, restarts nothing and stays
after a reboot. Don't run setup.sh again for it: that restarts LiveKit, which drops everyone out of their calls.

```sh
systemctl set-property destinova@test.service CPUWeight=20 IOWeight=20
systemctl show destinova@test destinova@live -p Id -p CPUWeight -p IOWeight
```

To undo it: `systemctl set-property destinova@test.service CPUWeight= IOWeight=`.

In normal operation the bridge is inactive. If it is serving traffic, leave it running until the primary
is healthy. Avoid running the old live updater by hand since that bypasses draining. The install and
retry commands in this copy are pinned to the original rollout revisions. Review the host, units, port
mapping and expected revisions before installing on another host. Run `node --test vps/rolling-live.test.mjs`
from the repository root after changing the updater.

## Which server

Aimed at about 10,000 members (500–1,000 online at the busiest, a few hundred in voice):

- **Hetzner Cloud CCX33**: 8 dedicated CPUs, 32 GB, 240 GB disk, 30 TB traffic a month (about €1 per TB after).
  Turn on Hetzner's backups (+20%) for a daily copy of the whole server.
- Cheaper for the same power, without one-click backups: a dedicated server from Hetzner's Server Auction (unlimited
  traffic).

Dedicated CPUs matter for voice: shared ones make it crackle when the neighbours are busy.

## Setting it up

1. Rent the server with **Ubuntu 24.04**, and note its IP.
2. At your domain's DNS (Hostinger → Domains → DNS), add A records **`voice`** and **`turn`** → the server's IP.
   Leave the others where they are for now.
3. Log in (`ssh root@<IP>`) and run:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/setup.sh -o setup.sh
   ```

   ```bash
   sudo bash setup.sh destinovacall.com
   ```

4. Fill in the empty settings in `/etc/destinova/live.env` and `/etc/destinova/test.env` (copy them from each site's
   environment settings in Hostinger; the LiveKit ones are already filled in), with `nano /etc/destinova/live.env`.

## Moving a site over (test first, then live)

Each takes a few minutes, during which that site is down. Do the test site first, try it, then the live one.

1. Lower the DNS record's TTL to 5 minutes in Hostinger a day before, so the switch is quick.
2. Point the address at the new server: for the test site the A record **`test`**, for the live one the record for
   **`@`** (and `www`).
3. In Hostinger, **stop** that site's Node.js app, then download its database from the file manager: in the data
   folder (`.destinova` for live, `.destinova-test` for test), `destinova.db` and, if it's there,
   `destinova.db-wal`.
4. Copy them to the new server, e.g. from your PC: `scp destinova.db* root@<IP>:/root/`
5. On the server:

   ```bash
   destinova-import test /root/destinova.db
   ```

   (`live` for the live site). It shows the number of accounts when done.
6. Run `sudo bash setup.sh destinovacall.com` again, so the address gets its HTTPS certificate.

The apps don't need an update: they use the same addresses.

## Looking after it

- Status: `systemctl status destinova@live destinova@test livekit caddy`
- Logs: `journalctl -u destinova@live -f` (or `destinova@test`, `livekit`, `caddy`)
- After editing a site's settings: `systemctl restart destinova@live`
- The voice server tells both sites the moment someone joins or leaves voice (the `webhook` part of
  `/etc/livekit.yaml`, written by `setup.sh`), so everyone's list is right at once. Without it the sites still work:
  they hear it from the apps and look every 25 seconds. A change to `/etc/livekit.yaml` needs
  `systemctl restart livekit`, which drops everyone in voice for a moment (their apps reconnect).
- Updating the server's software: `apt upgrade`, and run `setup.sh` again (updates LiveKit and Caddy too; keeps
  everything). apt leaves Caddy alone (it's held), because Caddy here has an add-on apt's copy doesn't.
- Videos sent in chats are files in `/var/lib/destinova/<site>/media` (not in the database or its daily copies;
  Hetzner's backups copy them). ffmpeg makes them smaller after they're uploaded (`COMPRESS_VIDEOS=0` in a site's
  settings turns that off).
- The database makes its own daily copy in `/var/lib/destinova/<site>/backups` (14 kept). Hetzner's backups copy the
  whole server.
- Bringing back an account deleted for good (its 7 closed days are over, and someone emails): use the newest copy
  from before they deleted it. It puts back the account, the servers it owned with everyone in them, and its messages
  elsewhere, and changes nothing anyone else did since. Look first, then stop the site, apply, and start it:
  ```bash
  cd /srv/destinova/live
  sudo -u destinova node tools/restore-account.mjs /var/lib/destinova/live/backups/destinova-YYYY-MM-DD.sqlite /var/lib/destinova/live/destinova.db NAME
  systemctl stop destinova@live
  sudo -u destinova node tools/restore-account.mjs /var/lib/destinova/live/backups/destinova-YYYY-MM-DD.sqlite /var/lib/destinova/live/destinova.db NAME --apply
  systemctl start destinova@live
  ```
  Videos sent in its servers are files, swept an hour after the deletion: only Hetzner's server backups have them.

## Sending more at once

`destinova-network` (written by `setup.sh`, run every minute by the updater's timer) lets the server send 30 packets
instead of 10 on a new connection or after a pause, evenly spaced (`fq`), so most pictures and longer answers arrive a
round trip or more sooner. It only changes how the server's own traffic goes out, and does nothing once it's set.
The same lines teach the test site's updater not to squeeze the app downloads again, twice for every new test app.

**On a server set up before that**, paste this once as root, instead of running `setup.sh` again (that restarts
LiveKit). Nothing restarts and nobody is disconnected; it takes effect within a minute. It stops at the first thing
that isn't right, and ends with "Done":

```sh
(set -e
network=$(curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/setup.sh |
  sed -n '/^cat > .usr.local.bin.destinova-network /,/^EOF$/p' | sed '1d;$d')
printf '%s\n' "$network" | grep -q 'initcwnd 30'
printf '%s\n' "$network" | sh -n
printf '%s\n' "$network" > /usr/local/bin/destinova-network
chmod 755 /usr/local/bin/destinova-network
mkdir -p /etc/systemd/system/destinova-update.service.d
printf '[Service]\nExecStartPre=-/usr/local/bin/destinova-network\n' > /etc/systemd/system/destinova-update.service.d/70-network.conf
systemctl daemon-reload
if ! grep -q bigFileThreshold /usr/local/bin/destinova-update; then
  cp /usr/local/bin/destinova-update /usr/local/bin/destinova-update.before
  sed -e 's/^git fetch -q/git -c fetch.unpackLimit=1 -c core.bigFileThreshold=1m fetch -q/' \
      -e 's/ gc -q --prune=now/ -c core.bigFileThreshold=1m gc -q --prune=now/' \
    /usr/local/bin/destinova-update.before > /usr/local/bin/destinova-update.new
  [ "$(grep -c bigFileThreshold=1m /usr/local/bin/destinova-update.new)" = 2 ]
  bash -n /usr/local/bin/destinova-update.new
  chmod 755 /usr/local/bin/destinova-update.new
  mv /usr/local/bin/destinova-update.new /usr/local/bin/destinova-update
fi
echo Done)
```

To see that it works, a minute later: the first line should end with `initcwnd 30`, the second should start with
`qdisc fq`. On a busy evening `dropped` and `flows_plimit` should be 0 there (voice isn't held up):

```sh
ip -4 route show default
tc -s qdisc show dev "$(ip -4 route show default | sed -n '1s/.* dev \([^ ]*\).*/\1/p')" root
```

**To undo it** (nobody is disconnected by this either; if `setup.sh` was run since, first take the `ExecStartPre` line
out of `/etc/systemd/system/destinova-update.service`, and leave out the last line here):

```sh
rm -f /etc/systemd/system/destinova-update.service.d/70-network.conf
systemctl daemon-reload
ip -4 route change $(ip -4 route show default | sed -n '1s/ initcwnd 30//p')
tc qdisc del dev "$(ip -4 route show default | sed -n '1s/.* dev \([^ ]*\).*/\1/p')" root
mv /usr/local/bin/destinova-update.before /usr/local/bin/destinova-update
```

## Relay for Russia

Networks in Russia cut connections to many foreign server companies, ours (Hetzner) included, after about 16 KB:
signing in may work, but pictures, updates and voice hang. The way around it is a second, small server at a company
that isn't cut there. DNS gives that server's address to people in Russia and the main server's to everyone else, so
installed apps and the website need no update. The relay ([relay.sh](relay.sh)) hands the encrypted connections on
without opening them: no certificates, keys or data are on it. If it's down, only people in Russia notice.

1. **Rent the relay**: the smallest Ubuntu 24.04 server with its own IPv4 address is enough. Which companies are cut
   changes, and nobody publishes a reliable list, so rent by the hour or month and do step 4 before anything else
   depends on it. Not Hetzner, OVH, DigitalOcean or Cloudflare. Screen sharing goes through it too when UDP is
   blocked (3.6 GB an hour per viewer), so look at the traffic it includes.
2. **On the main server**, with the relay's IP. The apps reconnect to the site for a moment; calls carry on:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/relay-origin.sh -o relay-origin.sh
   ```

   ```bash
   sudo bash relay-origin.sh <relay IP>
   ```

   It also closes port 7881, for everyone: people whose network blocks UDP then get voice over 443 (`turn`). `sudo
   bash relay-origin.sh off` undoes all of it.
3. **On the relay**:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/vps/relay.sh -o relay.sh
   ```

   ```bash
   sudo bash relay.sh 5.222.104.119 destinovacall.com
   ```

   It ends with a check of every address.
4. **Have someone in Russia try it, without a VPN**, before touching the DNS. In a Windows Command Prompt, first
   without and then with the relay:

   ```bat
   curl.exe -o NUL -m 20 https://destinovacall.com/api/probe
   ```

   ```bat
   curl.exe -o NUL -m 20 --resolve destinovacall.com:443:<relay IP> https://destinovacall.com/api/probe
   ```

   The second must get all 49152 bytes. If it stalls, that company is cut too: rent elsewhere (steps 2 and 3 again).
   Then the real app: they add this line to `C:\Windows\System32\drivers\etc\hosts` (Notepad as administrator),
   restart Destinova, and try pictures, a call and a screen share. They take the line out afterwards.

   ```text
   <relay IP> destinovacall.com www.destinovacall.com test.destinovacall.com voice.destinovacall.com turn.destinovacall.com
   ```
5. **DNS**: Hostinger's can't answer by country, so the domain's DNS moves to one that can, such as Gcore Managed DNS
   (check its current plan; the free one had one by-country record per domain, which is enough like this):
   - Copy **every** record from Hostinger first, email included (MX, and the SPF, DKIM and DMARC TXT records), or
     email stops. If DNSSEC is on, turn it off a day earlier.
   - `@` is the by-country record: Russia → the relay's IP; everyone else (the default) → `5.222.104.119`.
   - `www`, `test`, `voice` and `turn` are CNAMEs to `destinovacall.com`, so they follow it.
   - Compare the new DNS server's answers with the old ones, then change the domain's nameservers at Hostinger.

To stop: make `@` answer `5.222.104.119` for everyone, wait an hour, then `relay-origin.sh off` on the main server.

People in Russia who use a foreign DNS service that hides their country get the main server's address, as before the
relay. Voice still goes straight to the main server where UDP works; the relay carries it only where UDP doesn't.

## Good to know

- Ports used: TCP 80, 443, 7881; UDP 443, 3478, 50000–60000. If the server company has a firewall in its panel,
  open them there too.
- Networks that block UDP fall back to TCP 7881 (closed when there is a relay for Russia, see above). Very strict networks that only allow port 443 (some offices,
  schools and countries) use a voice relay at `turn.destinovacall.com:443`, which looks like an ordinary HTTPS site.
  It needs the `turn` A record to point at the server and `setup.sh` run again; the apps need no update. Caddy
  passes those connections to LiveKit (Caddy's layer4 add-on, installed by `setup.sh`). If Caddy can't take it,
  `setup.sh` leaves the relay out and the sites run as before.
- Screen sharing is what uses the traffic: about 3.6 GB an hour per viewer at 1080p 60 fps (viewers watching small
  get a smaller copy). Voice is about 70 MB an hour per listener.
- iPhone push notifications (Apple's push key, see `server/push.mjs`): copy the `.p8` file to the server
  (`scp AuthKey_XXXX.p8 root@<server>:/etc/destinova/apns.p8`, then `chown root:destinova /etc/destinova/apns.p8`
  and `chmod 640 /etc/destinova/apns.p8`), add `APNS_KEY_ID=`, `APNS_TEAM_ID=` and
  `APNS_KEY_FILE=/etc/destinova/apns.p8` to `live.env` (and `test.env` if wanted), and restart that site.
- Twitch channels people link (Settings → Privacy & safety): whether they're live is asked from Twitch's own API
  with a Twitch app's keys. Make the app at dev.twitch.tv → Your Console → Register Your Application (any name,
  redirect URL `http://localhost`, category "Application Integration", client type "Confidential"), then add
  `TWITCH_CLIENT_ID=` and `TWITCH_CLIENT_SECRET=` (Manage → New Secret) to `test.env` and `live.env` and restart that
  site. Without them the channels' public pages are read instead (see `server/live-channels.mjs`).
- Spotify ("Listening on Spotify", Settings → Privacy & safety → Activity): make an app at
  developer.spotify.com/dashboard (any name; API "Web API"; redirect URIs `https://destinovacall.com/spotify-auth`
  and `https://test.destinovacall.com/spotify-auth`), then add `SPOTIFY_CLIENT_ID=` and `SPOTIFY_CLIENT_SECRET=` to
  `test.env` and `live.env` and restart that site. While the app is in Spotify's development mode, only the Spotify
  accounts added under its User Management can link (see `server/spotify.mjs`).

## Stripe Checkout for Windows and the browser

1. In a Stripe sandbox, add a **snapshot** webhook endpoint for your account at
   `https://test.destinovacall.com/api/shop/stripe`. Subscribe to
   `checkout.session.completed` and `charge.refunded`.
2. In the protected test service environment (`/etc/destinova/test.env`), set
   `STRIPE_SECRET_KEY` to a sandbox key with Checkout Sessions write access and
   `STRIPE_WEBHOOK_SECRET` to that endpoint's signing secret. Keep both out of
   Git, client builds, chat and logs. Restart the test service after configuration.
3. On test, as the owner set Settings → Admin → Feature switches → Card payments via Stripe to **Owner, admins and chosen people**. Open Settings → Shop, choose a paid item and select Stripe if prompted. Confirm **Stripe test mode** before proceeding.
   Try cancelling first, then pay with Stripe's test card 4242 4242 4242 4242,
   a future expiry and any three-digit CVC. Check webhook delivery in Stripe and
   verify the purchase in the other client signed into the same test account.
   Resend the event to check that Supporter or Streamer time is granted only once.
   Fully refund a test purchase in Stripe to verify removal. The shop's test
   reset button only clears simulated purchases and claims.
4. No catalog sync is needed. The checkout uses the current EUR price in cents
   (minimum 50 cents) and the bundle contents at checkout creation. Supporter
   and Streamer are separate 30-day purchases. Only card payments are enabled. Partial refunds
   keep access. Check disputes manually in Stripe.

Without matching keys the existing simulated test purchases remain available.
Test uses ACCOUNTS_FROM or SHOP_TEST=1 and refuses live keys. For a separately
approved live rollout use a separate live endpoint on destinovacall.com and
matching live credentials in live.env. Configuring payments does not launch the
shop or change account visibility.
