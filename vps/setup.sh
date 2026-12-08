#!/usr/bin/env bash
# Sets up one server (a VPS or dedicated server, Ubuntu 24.04 / 22.04 or Debian 12) that runs all of Destinova:
#   - the live site and API    destinovacall.com       (from the `deploy` branch)
#   - the test site and API    test.destinovacall.com  (from the `deploy-test` branch)
#   - the voice server         voice.destinovacall.com (LiveKit: voice, camera and screen sharing)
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

LIVE="$DOMAIN"; TEST="test.$DOMAIN"; VOICE="voice.$DOMAIN"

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

id destinova >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin destinova
id livekit >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin livekit
mkdir -p /etc/destinova /srv/destinova /var/lib/destinova/live /var/lib/destinova/test
chown destinova:destinova /var/lib/destinova/live /var/lib/destinova/test
chmod 750 /var/lib/destinova/live /var/lib/destinova/test

echo "== Voice server (LiveKit)"
LK_CONF=/etc/livekit.yaml
if [ -f "$LK_CONF" ] && grep -q '^keys:' "$LK_CONF"; then
  KEY_LINE="$(sed -n '/^keys:/{n;p}' "$LK_CONF")"
  LK_KEY="$(echo "$KEY_LINE" | sed -E 's/^ *([^:]+):.*/\1/')"
  LK_SECRET="$(echo "$KEY_LINE" | sed -E 's/^ *[^:]+: *//')"
else
  LK_KEY="API$(openssl rand -hex 6)"
  LK_SECRET="$(openssl rand -hex 24)"
fi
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
  domain: $VOICE
  udp_port: 3478
room:
  empty_timeout: 300
keys:
  $LK_KEY: $LK_SECRET
EOF
chown root:livekit "$LK_CONF"; chmod 640 "$LK_CONF"

cat > /etc/systemd/system/livekit.service <<EOF
[Unit]
Description=LiveKit voice server (Destinova)
After=network-online.target
Wants=network-online.target

[Service]
User=livekit
ExecStart=/usr/local/bin/livekit-server --config $LK_CONF
Restart=always
RestartSec=3
LimitNOFILE=500000

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/sysctl.d/90-destinova.conf <<EOF
# Bigger network buffers, as LiveKit recommends for many people at once.
net.core.rmem_max = 5000000
net.core.wmem_max = 5000000
EOF
sysctl -q --system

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
LEGAL_EMAIL=
LEGAL_NAME=
LEGAL_ADDRESS=
SMTP_HOST=
SMTP_PORT=
SMTP_USER=
SMTP_PASS=
MAIL_FROM=
GIPHY_API_KEY=
TICKETS_KEY=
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
git fetch -q --depth 1 origin "$branch"
[ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ] && [ -d node_modules ] && exit 0
changed="$(git diff --name-only HEAD FETCH_HEAD || echo all)"
git reset -q --hard FETCH_HEAD
if [ ! -d node_modules ] || echo "$changed" | grep -qE '^(all|package(-lock)?\.json)$'; then
  npm install --omit=dev --no-audit --no-fund --loglevel=error
fi
# Old copies of the site add up: keep only this one.
git reflog expire --expire=now --all && git gc -q --prune=now || true
if echo "$changed" | grep -qE '^(all|.*\.mjs|package(-lock)?\.json)$' || ! systemctl is-active --quiet "destinova@$site"; then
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

[Service]
User=destinova
WorkingDirectory=/srv/destinova/%i
EnvironmentFile=/etc/destinova/%i.env
ExecStart=/usr/bin/node server.mjs
Restart=always
RestartSec=2
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/destinova-update.service <<'EOF'
[Unit]
Description=Update the Destinova sites from GitHub

[Service]
Type=oneshot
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
sqlite3 "$dir/destinova.db" 'PRAGMA integrity_check;' | head -n 3
systemctl start "destinova@$site"
echo "Imported. Accounts: $(sqlite3 "$dir/destinova.db" 'SELECT COUNT(*) FROM users;')"
EOF
chmod 755 /usr/local/bin/destinova-import

echo "== HTTPS"
# Only addresses that already point here are added (Caddy can't get a certificate for the others). Run this
# script again after moving an address.
MY_IP="$(curl -fsS4 https://api.ipify.org || true)"
points_here() { [ -n "$MY_IP" ] && [ "$(dig +short A "$1" | tail -n1)" = "$MY_IP" ]; }
{
  echo "# Written by vps/setup.sh; running it again rewrites this."
  echo "{"
  echo "  servers {"
  echo "    timeouts {"
  echo "      idle 5m"
  echo "    }"
  echo "  }"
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
add_site "$TEST" 127.0.0.1:8081
add_site "$LIVE" 127.0.0.1:8080
if points_here "www.$LIVE"; then printf '\nwww.%s {\n  redir https://%s{uri} permanent\n}\n' "$LIVE" "$LIVE" >> /etc/caddy/Caddyfile; fi

echo "== Firewall"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 443/udp >/dev/null
ufw allow 7881/tcp >/dev/null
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
