#!/usr/bin/env bash
# Sets up one server (a VPS or dedicated server, Ubuntu 24.04 / 22.04 or Debian 12) that runs all of Destinova:
#   - the live site and API    destinovacall.com       (from the `deploy` branch)
#   - the test site and API    test.destinovacall.com  (from the `deploy-test` branch)
#   - the voice server         voice.destinovacall.com (LiveKit: voice, camera and screen sharing)
#   - voice on strict networks turn.destinovacall.com  (voice relayed over port 443, looks like HTTPS)
# See vps/README.md. Run it as root:
#
#   sudo bash setup.sh destinovacall.com
#
# Safe to run again at any time: it updates everything and keeps the data, keys and settings. Run it again after
# pointing another address at this server, so that address gets its HTTPS certificate.
set -euo pipefail

DOMAIN="${1:-}"
REPO="${REPO:-https://github.com/falcum-source/voice-app.git}"
abort() { printf '\n%s\n' "$*" >&2; exit 1; }
[ -n "$DOMAIN" ] || abort "Usage: sudo bash setup.sh destinovacall.com"
[ "$(id -u)" = 0 ] || abort "Run it as root: sudo bash setup.sh $DOMAIN"
command -v apt-get >/dev/null || abort "This needs Ubuntu or Debian."

LIVE="$DOMAIN"; TEST="test.$DOMAIN"; VOICE="voice.$DOMAIN"; TURN="turn.$DOMAIN"

echo "== Installing what's needed"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl git openssl ufw gnupg ca-certificates debian-keyring debian-archive-keyring \
  apt-transport-https dnsutils sqlite3 ffmpeg

# Node.js 22 (the server needs 22.13 or newer).
if ! node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a==22&&b>=13)?0:1)' 2>/dev/null; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y -q nodejs
fi

# LiveKit (voice), updated on every run.
curl -fsSL https://get.livekit.io | bash
[ -x /usr/local/bin/livekit-server ] || abort "LiveKit didn't install."

# Caddy: HTTPS for every address, certificates renewed by itself.
if ! command -v caddy >/dev/null; then
  curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q
  apt-get install -y -q caddy
fi
# Caddy's layer4 add-on lets voice relays for strict networks share port 443 with the sites (see TURN below).
# apt would put back a Caddy without it, so apt leaves Caddy alone; this script updates it instead.
# Caddy's build server is slow at times (a build can take minutes) and `caddy add-package` gives up early, so a direct
# download with retries is tried too. The new Caddy is only put in place if it really has layer4.
add_caddy_l4() {
  local out tmp bin arch
  if out="$(caddy add-package github.com/mholt/caddy-l4 2>&1)" && caddy list-modules 2>/dev/null | grep -q '^layer4$'; then return 0; fi
  echo "caddy add-package didn't work (${out##*$'\n'}); downloading Caddy with layer4 directly (can take a few minutes)..."
  bin="$(command -v caddy)"; arch="$(dpkg --print-architecture)"; tmp="$(mktemp)"
  if curl -fL --retry 4 --retry-delay 10 --retry-all-errors --connect-timeout 30 --max-time 900 -sS \
       "https://caddyserver.com/api/download?os=linux&arch=$arch&p=github.com/mholt/caddy-l4" -o "$tmp" \
     && chmod 755 "$tmp" && "$tmp" list-modules 2>/dev/null | grep -q '^layer4$'; then
    install -m 755 "$tmp" "$bin"; rm -f "$tmp"
    systemctl restart caddy 2>/dev/null || true
    return 0
  fi
  rm -f "$tmp"
  # Caddy's build server can't always build it at all; then build it here with Go (a few minutes, then removed).
  echo "Caddy's download server couldn't build it; building Caddy with layer4 on this server (a few minutes)..."
  local work go_ver
  work="$(mktemp -d)"
  go_ver="$(curl -fsSL 'https://go.dev/dl/?mode=json' | grep -o '"version": *"go[0-9.]*"' | head -1 | grep -o 'go[0-9.]*')"
  if [ -n "$go_ver" ] && curl -fsSL "https://dl.google.com/go/$go_ver.linux-$arch.tar.gz" | tar -xz -C "$work" \
     && (export PATH="$work/go/bin:$PATH" GOPATH="$work/gopath" GOCACHE="$work/cache" GOBIN="$work/bin" HOME="$work"
         go install github.com/caddyserver/xcaddy/cmd/xcaddy@latest \
         && cd "$work" && "$work/bin/xcaddy" build --with github.com/mholt/caddy-l4 --output "$work/caddy") \
     && "$work/caddy" list-modules 2>/dev/null | grep -q '^layer4$'; then
    install -m 755 "$work/caddy" "$bin"; rm -rf "$work"
    systemctl restart caddy 2>/dev/null || true
    return 0
  fi
  rm -rf "$work"; return 1
}
if caddy list-modules 2>/dev/null | grep -q '^layer4$'; then
  caddy upgrade >/dev/null 2>&1 || echo "Couldn't update Caddy just now; keeping the one installed."
else
  add_caddy_l4 || echo "Couldn't add Caddy's layer4 add-on just now (Caddy's build server may be down); run this script again later."
fi
if caddy list-modules 2>/dev/null | grep -q '^layer4$'; then apt-mark hold caddy >/dev/null; HAVE_L4=1; else HAVE_L4=0; fi

id destinova >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin destinova
id livekit >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin livekit
mkdir -p /etc/destinova /srv/destinova /var/lib/destinova/live /var/lib/destinova/test
chown destinova:destinova /var/lib/destinova/live /var/lib/destinova/test
chmod 700 /var/lib/destinova/live /var/lib/destinova/test

# Which addresses point at this server (Caddy can only get certificates for those).
MY_IP="$(curl -fsS4 https://api.ipify.org || true)"
points_here() { [ -n "$MY_IP" ] && [ "$(dig +short A "$1" | tail -n1)" = "$MY_IP" ]; }

echo "== Voice server (LiveKit)"
LK_CONF=/etc/livekit.yaml
# Voice for strict networks (only port 443 open, e.g. some offices, schools and countries): a relay at
# turn.<domain>:443 that looks like an ordinary HTTPS site. Caddy takes the encryption off and hands it to LiveKit's
# relay on 5349 (local only, not opened in the firewall). Needs the `turn` address to point here and the layer4 add-on.
if [ "$HAVE_L4" = 1 ] && points_here "$TURN"; then TURN_TLS=1; else TURN_TLS=0; fi
if [ -f "$LK_CONF" ] && grep -q '^keys:' "$LK_CONF"; then
  KEY_LINE="$(sed -n '/^keys:/{n;p}' "$LK_CONF")"
  LK_KEY="$(echo "$KEY_LINE" | sed -E 's/^ *([^:]+):.*/\1/')"
  LK_SECRET="$(echo "$KEY_LINE" | sed -E 's/^ *[^:]+: *//')"
else
  LK_KEY="API$(openssl rand -hex 6)"
  LK_SECRET="$(openssl rand -hex 24)"
fi
write_livekit_conf() {
local turn_tls=""
[ "$TURN_TLS" = 1 ] && turn_tls="  # Relays over port 443 for networks that allow nothing else (through Caddy, see the Caddyfile).
  domain: $TURN
  tls_port: 5349
  external_tls: true
  proxy_protocol: true"
cat > "$LK_CONF" <<EOF
# Destinova's voice server. Written by vps/setup.sh; running it again rewrites this (keeping the keys).
port: 7880
logging:
  level: info
rtc:
  # Voice and video travel over UDP on these ports; 7881 (TCP) is the fallback for networks that block UDP.
  tcp_port: 7881
  port_range_start: 50000
  port_range_end: 60000
  use_external_ip: true
turn:
  # Relays for people behind strict routers (UDP 3478).
  enabled: true
  udp_port: 3478
${turn_tls:-  domain: $VOICE}
room:
  empty_timeout: 300
  # A shared screen's sound plays in step with its picture: viewers get both as one stream (the apps name it
  # "screen"; see app/lib/screen_sound_room.dart). Without it the sound ran ahead of the picture.
  sync_streams: true
  # LiveKit's own list, plus H.265 (not on by default): without it a screen shared in H.265 went out in VP8 on the
  # sharer's processor instead.
  enabled_codecs:
    - mime: audio/opus
    - mime: audio/red
    - mime: video/VP8
    - mime: video/H264
    - mime: video/VP9
    - mime: video/AV1
    - mime: video/H265
    - mime: video/rtx
keys:
  $LK_KEY: $LK_SECRET
webhook:
  # Tells both sites the moment someone joins or leaves voice (or starts or stops sharing), so everyone's list is
  # right at once, also after a crash or a closed tab (POST /api/livekit/webhook in server/app.mjs).
  api_key: $LK_KEY
  urls:
    - http://127.0.0.1:8080/api/livekit/webhook
    - http://127.0.0.1:8081/api/livekit/webhook
EOF
chown root:livekit "$LK_CONF"; chmod 640 "$LK_CONF"
}
write_livekit_conf

cat > /etc/systemd/system/livekit.service <<EOF
[Unit]
Description=LiveKit voice server (Destinova)
After=network-online.target
Wants=network-online.target
# Never give up restarting (systemd stops after 5 quick failures by default, which could leave it down overnight).
StartLimitIntervalSec=0

[Service]
User=livekit
ExecStart=/usr/local/bin/livekit-server --config $LK_CONF
Restart=always
RestartSec=3
LimitNOFILE=500000
# Voice goes first: the sites, updates and video compression on this machine wait for it, so they can't cause
# lag spikes in calls.
Nice=-10
CPUWeight=1000
IOWeight=1000

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/sysctl.d/90-destinova.conf <<EOF
# Bigger network buffers, as LiveKit recommends for many people at once.
net.core.rmem_max = 5000000
net.core.wmem_max = 5000000
EOF
sysctl -q --system

# Linux sends 10 packets (about 14 KB) on a new connection, or on one that was quiet for a moment, and then waits for the
# phone's answer before it sends more, so pictures and longer answers took one to three round trips extra. Most fit in
# 30. Only together with fq, which spreads them out instead of sending all 30 at once; flow_limit is raised so a screen
# share's biggest frames (LiveKit's UDP, which fq doesn't slow down) fit in its queue. Without
# tcp_slow_start_after_idle=0: that gained little more and held up voice next to a download.
cat > /usr/local/bin/destinova-network <<'EOF'
#!/bin/sh
# Sends more at once on new and quiet connections, evenly spaced (vps/README.md, "Sending more at once": how to undo it).
# Run every minute by destinova-update.timer: changes nothing once it's set, and sets it again after a reboot or when
# the network was set up anew. Without fq the server keeps Linux's 10 packets.
dev=$(ip -4 route show default | sed -n '1s/.* dev \([^ ]*\).*/\1/p')
[ -n "$dev" ] || exit 0
case "$(tc qdisc show dev "$dev" root)" in
  "qdisc fq "*) ;; # (not fq_codel)
  *) tc qdisc replace dev "$dev" root fq flow_limit 1000 || exit 0 ;;
esac
ip -4 route show default | while read -r route; do
  case " $route " in
    *" initcwnd "*) ;;
    # Changed, never taken away: if this fails, the route stays as it is. In words, as ip printed it.
    *" dev $dev "*) ip -4 route change $route initcwnd 30 || true ;;
  esac
done
exit 0
EOF
chmod 755 /usr/local/bin/destinova-network

echo "== The sites"
# Settings for each site. Written once; after that they're yours to edit (then: systemctl restart destinova@live).
write_env() { # site port extra-lines
  local file="/etc/destinova/$1.env"
  if [ -f "$file" ]; then echo "Keeping $file"; return; fi
  cat > "$file" <<EOF
# Destinova $1 site. Edit, then: systemctl restart destinova@$1
PORT=$2
DATA_DIR=/var/lib/destinova/$1
TRUST_PROXY=1
LIVEKIT_URL=wss://$VOICE
LIVEKIT_API_KEY=$LK_KEY
LIVEKIT_API_SECRET=$LK_SECRET
$3
# Copy these from the site's environment settings in Hostinger:
ADMIN_EMAILS=
# See SECURITY.md before enabling admin enforcement or store review sign-ins.
REQUIRE_ADMIN_2FA=0
SECURITY_ALERT_EMAIL=
APPLE_REVIEW_HASH=
MICROSOFT_REVIEW_HASH=
GOOGLE_REVIEW_HASH=
# Without SECURITY_KEY the service generates security.key in DATA_DIR. Back it up separately.
LEGAL_EMAIL=
LEGAL_NAME=
LEGAL_ADDRESS=
LEGAL_NUMBER=
SMTP_HOST=
# 587: Hetzner blocks outgoing port 465.
SMTP_PORT=587
SMTP_USER=
SMTP_PASS=
MAIL_FROM=
GIPHY_API_KEY=
# Critical Ops API token for /search (made in the game's settings).
COPS_API_KEY=
# A Twitch app's keys (dev.twitch.tv → Your Console → Register Your Application), to ask Twitch whether linked
# channels are live. Without them the channels' public pages are read.
TWITCH_CLIENT_ID=
TWITCH_CLIENT_SECRET=
# A Spotify app's keys (developer.spotify.com/dashboard), for "Listening on Spotify". Its redirect URIs:
# https://destinovacall.com/spotify-auth and https://test.destinovacall.com/spotify-auth.
SPOTIFY_CLIENT_ID=
SPOTIFY_CLIENT_SECRET=
TICKETS_KEY=
# iPhone push notifications: Apple's push key (.p8 copied to /etc/destinova/apns.p8, see vps/README.md).
APNS_KEY_ID=
APNS_TEAM_ID=
APNS_KEY_FILE=/etc/destinova/apns.p8
# Checks pictures and videos for sexual content (0 turns it off).
SCAN_PICTURES=1
EOF
  chown root:destinova "$file"; chmod 640 "$file"
}
write_env live 8080 ""
write_env test 8081 "ACCOUNTS_FROM=https://$LIVE"

cat > /usr/local/bin/destinova-update <<'EOF'
#!/usr/bin/env bash
# Brings a site (live or test) up to date with its deploy branch, which GitHub Actions publishes. Run every minute
# by destinova-update.timer. Restarts the site only when its server code changed (not for new app downloads).
set -euo pipefail
site="$1"; dir="/srv/destinova/$site"
branch=$([ "$site" = live ] && echo deploy || echo deploy-test)
cd "$dir"
# The app downloads are compressed already: kept as they come (unpackLimit: in one pack, not as loose files that gc
# then packs again), instead of squeezing over 100 MB twice for nothing with every new app.
git -c fetch.unpackLimit=1 -c core.bigFileThreshold=1m fetch -q --depth 1 origin "$branch"
[ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ] && [ -d node_modules ] && exit 0
changed="$(git diff --name-only HEAD FETCH_HEAD || echo all)"
git reset -q --hard FETCH_HEAD
if [ ! -d node_modules ] || echo "$changed" | grep -qE '^(all|package(-lock)?\.json)$'; then
  npm install --omit=dev --no-audit --no-fund --loglevel=error
fi
# Old copies of the site add up: keep only this one.
git reflog expire --expire=now --all && git -c pack.threads=1 -c core.bigFileThreshold=1m gc -q --prune=now || true
if echo "$changed" | grep -qE '^(all|.*\.mjs|package(-lock)?\.json)$' || ! systemctl is-active --quiet "destinova@$site"; then
  # Tells the apps a server update is starting ("Updating Destinova…"), only if the running server says it handles
  # SIGUSR2 (an older one would die of it; see vps/README.md).
  port=$([ "$site" = live ] && echo 8080 || echo 8081)
  if curl -q --noproxy '*' -fsSI --max-time 4 "http://127.0.0.1:$port/api/health" 2>/dev/null \
      | grep -qi '^x-destinova-update-notice: 1'; then
    systemctl kill --kill-whom=main -s SIGUSR2 "destinova@$site" && sleep 2 || true
  fi
  systemctl restart "destinova@$site"
  echo "destinova $site: updated to $(git rev-parse --short HEAD) and restarted"
else
  echo "destinova $site: updated to $(git rev-parse --short HEAD)"
fi
EOF
chmod 755 /usr/local/bin/destinova-update

for site in live test; do
  branch=$([ "$site" = live ] && echo deploy || echo deploy-test)
  if [ ! -d "/srv/destinova/$site/.git" ]; then
    git clone -q --depth 1 -b "$branch" "$REPO" "/srv/destinova/$site"
  fi
done

cat > /etc/systemd/system/destinova@.service <<'EOF'
[Unit]
Description=Destinova %i site
After=network-online.target livekit.service
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
User=destinova
UMask=0077
WorkingDirectory=/srv/destinova/%i
EnvironmentFile=/etc/destinova/%i.env
ExecStart=/usr/bin/node server.mjs
Restart=always
RestartSec=2
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
EOF

# The test site gives way to the live one: each service gets its own share of the processor and the disk, so the low
# priority a site makes videos smaller at only counts within that site. The test site still gets all that live leaves.
mkdir -p /etc/systemd/system/destinova@test.service.d
cat > /etc/systemd/system/destinova@test.service.d/50-gives-way.conf <<'EOF'
[Service]
CPUWeight=20
IOWeight=20
EOF

cat > /etc/systemd/system/destinova-update.service <<'EOF'
[Unit]
Description=Update the Destinova sites from GitHub

[Service]
Type=oneshot
# In the background (each update unpacks and repacks the app downloads): voice keeps the CPU and disk it needs.
Nice=19
CPUWeight=10
IOSchedulingClass=idle
IOWeight=10
ExecStartPre=-/usr/local/bin/destinova-network
ExecStart=/usr/local/bin/destinova-update test
ExecStart=/usr/local/bin/destinova-update live
EOF

cat > /etc/systemd/system/destinova-update.timer <<'EOF'
[Unit]
Description=Update the Destinova sites from GitHub every minute

[Timer]
OnBootSec=30
OnUnitActiveSec=60

[Install]
WantedBy=timers.target
EOF

# Moving a site's data from Hostinger: destinova-import live /root/destinova.db (see vps/README.md).
cat > /usr/local/bin/destinova-import <<'EOF'
#!/usr/bin/env bash
# Puts a database from the old host in place of a site's: destinova-import live|test /path/to/destinova.db
# (a destinova.db-wal next to it is taken too). The site's current database is kept as destinova.db.before-import.
set -euo pipefail
site="${1:?live or test}"; file="${2:?the destinova.db file}"
[ "$site" = live ] || [ "$site" = test ] || { echo "live or test"; exit 1; }
[ -f "$file" ] || { echo "No file $file"; exit 1; }
dir="/var/lib/destinova/$site"
systemctl stop "destinova@$site"
if [ -f "$dir/destinova.db" ]; then
  mv -f "$dir/destinova.db" "$dir/destinova.db.before-import"
  rm -f "$dir/destinova.db-wal" "$dir/destinova.db-shm"
fi
cp "$file" "$dir/destinova.db"
[ -f "$file-wal" ] && cp "$file-wal" "$dir/destinova.db-wal"
chown destinova:destinova "$dir"/destinova.db*
chmod 600 "$dir"/destinova.db*
sqlite3 "$dir/destinova.db" 'PRAGMA integrity_check;' | head -n 3
systemctl start "destinova@$site"
echo "Imported. Accounts: $(sqlite3 "$dir/destinova.db" 'SELECT COUNT(*) FROM users;')"
EOF
chmod 755 /usr/local/bin/destinova-import

echo "== HTTPS"
# Only addresses that already point here are added (Caddy can't get a certificate for the others). Run this
# script again after moving an address.
# The relay for Russia, if there is one (vps/relay-origin.sh writes this file, and the same lines).
relay_part() {
  local relay; relay="$(cat /etc/destinova/relay-ip 2>/dev/null || true)"
  [[ "$relay" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 0
  cat <<EOF
      # relay:begin (vps/relay-origin.sh)
      proxy_protocol {
        timeout 5s
        allow $relay/32
        fallback_policy skip
      }
      # relay:end
EOF
}
# idle: a phone that left the app gets a packet every 15 s, which wakes its radio, for as long as its unused connection
# is kept. The apps use one again for 15 s at most, and what they wait for comes within 25 s, so a minute is enough.
write_caddyfile() {
{
  echo "# Written by vps/setup.sh; running it again rewrites this."
  echo "{"
  echo "  servers {"
  echo "    timeouts {"
  echo "      idle 1m"
  echo "    }"
  echo "  }"
  if [ "$TURN_TLS" = 1 ]; then
    cat <<EOF
  servers :443 {
    timeouts {
      idle 1m
    }
    # Connections for $TURN are voice relays, not web pages: take the encryption off and pass them to
    # LiveKit's relay (with the sender's address). Everything else goes on to the sites as usual.
    listener_wrappers {
$(relay_part)
      layer4 {
        @turn tls sni $TURN
        route @turn {
          tls
          proxy {
            proxy_protocol v2
            upstream tcp/127.0.0.1:5349
          }
        }
      }
      tls
    }
  }
EOF
  fi
  echo "}"
} > /etc/caddy/Caddyfile
SERVED=(); WAITING=()
add_site() { # address upstream
  if points_here "$1"; then
    printf '\n%s {\n  encode zstd gzip\n  reverse_proxy %s\n}\n' "$1" "$2" >> /etc/caddy/Caddyfile
    SERVED+=("$1")
  else
    WAITING+=("$1")
  fi
}
add_site "$VOICE" 127.0.0.1:7880
if [ "$TURN_TLS" = 1 ]; then
  # Gets the relay address its certificate (a browser opening it sees nothing).
  printf '\n%s {\n  respond 404\n}\n' "$TURN" >> /etc/caddy/Caddyfile
  SERVED+=("$TURN (voice on strict networks)")
elif ! points_here "$TURN"; then
  WAITING+=("$TURN")
fi
add_site "$TEST" 127.0.0.1:8081
add_site "$LIVE" 127.0.0.1:8080
if points_here "www.$LIVE"; then printf '\nwww.%s {\n  redir https://%s{uri} permanent\n}\n' "$LIVE" "$LIVE" >> /etc/caddy/Caddyfile; fi
}
write_caddyfile
# If Caddy doesn't take the relay part, leave it out rather than take the sites down.
if [ "$TURN_TLS" = 1 ] && ! caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
  echo "Caddy didn't accept the voice relay for strict networks; leaving it out for now."
  TURN_TLS=0; write_livekit_conf; write_caddyfile
fi

echo "== Firewall"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 443/udp >/dev/null
# With a relay for Russia, voice without UDP goes over 443 instead (see vps/relay-origin.sh).
if [ -s /etc/destinova/relay-ip ] && [ "$TURN_TLS" = 1 ]; then ufw delete allow 7881/tcp >/dev/null 2>&1 || true; ufw reject 7881/tcp >/dev/null
else ufw allow 7881/tcp >/dev/null; fi
ufw allow 3478/udp >/dev/null
ufw allow 50000:60000/udp >/dev/null
ufw --force enable >/dev/null

echo "== Starting"
systemctl daemon-reload
systemctl enable --now livekit >/dev/null 2>&1; systemctl restart livekit
/usr/local/bin/destinova-update test
/usr/local/bin/destinova-update live
systemctl enable destinova@live destinova@test destinova-update.timer >/dev/null 2>&1
systemctl start destinova-update.timer
systemctl enable caddy >/dev/null 2>&1; systemctl restart caddy
sleep 3
for unit in livekit destinova@live destinova@test caddy; do
  systemctl is-active --quiet "$unit" || { journalctl -u "$unit" -n 30 --no-pager; abort "$unit didn't start (its log is above)."; }
done

echo
echo "Done. Everything is running on this server ($MY_IP)."
[ ${#SERVED[@]} -gt 0 ] && echo "Served here with HTTPS: ${SERVED[*]}"
if [ ${#WAITING[@]} -gt 0 ]; then
  echo "Not pointing here yet: ${WAITING[*]}"
  echo "  At your domain's DNS, set an A record for each to $MY_IP, then run this script again."
fi
echo
echo "Settings for each site: /etc/destinova/live.env and /etc/destinova/test.env"
echo "  (fill in the empty ones from Hostinger, then: systemctl restart destinova@live destinova@test)"
echo "Moving a site's data from Hostinger: see vps/README.md (destinova-import)."
