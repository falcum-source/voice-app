#!/usr/bin/env bash
# Sets up Destinova's own voice server (LiveKit) on a fresh Ubuntu or Debian VPS, in place of LiveKit Cloud.
# See voice-server/README.md. Run it as root on the VPS, with the address that points at it:
#
#   sudo bash setup.sh voice.destinovacall.com
#
# Running it again updates LiveKit and keeps the same keys, so the Destinova servers keep working.
set -euo pipefail

DOMAIN="${1:-}"
abort() { printf '\n%s\n' "$*" >&2; exit 1; }
[ -n "$DOMAIN" ] || abort "Usage: sudo bash setup.sh voice.example.com (the address that points at this VPS)"
[ "$(id -u)" = 0 ] || abort "Run it as root: sudo bash setup.sh $DOMAIN"
command -v apt-get >/dev/null || abort "This needs Ubuntu or Debian."

echo "== Installing what's needed"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl openssl ufw gnupg debian-keyring debian-archive-keyring apt-transport-https dnsutils

# The address must point here before Caddy can get its HTTPS certificate.
MY_IP="$(curl -fsS4 https://api.ipify.org || true)"
DNS_IP="$(dig +short A "$DOMAIN" | tail -n1)"
if [ -n "$MY_IP" ] && [ "$DNS_IP" != "$MY_IP" ]; then
  echo "WARNING: $DOMAIN points at '${DNS_IP:-nothing}', but this VPS is $MY_IP."
  echo "         Add an A record for $DOMAIN -> $MY_IP at your domain's DNS; HTTPS starts working once it does."
fi

echo "== Installing LiveKit (the voice server)"
curl -fsSL https://get.livekit.io | bash
LIVEKIT_BIN=/usr/local/bin/livekit-server
[ -x "$LIVEKIT_BIN" ] || abort "LiveKit didn't install."

echo "== Installing Caddy (HTTPS in front of LiveKit)"
if ! command -v caddy >/dev/null; then
  curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q
  apt-get install -y -q caddy
fi

echo "== Writing the settings"
id livekit >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin livekit
mkdir -p /etc/livekit
CONF=/etc/livekit/livekit.yaml
# Keep the keys from an earlier run: the Destinova servers already use them.
if [ -f "$CONF" ] && grep -q '^keys:' "$CONF"; then
  KEY_LINE="$(sed -n '/^keys:/{n;p}' "$CONF")"
  API_KEY="$(echo "$KEY_LINE" | sed -E 's/^ *([^:]+):.*/\1/')"
  API_SECRET="$(echo "$KEY_LINE" | sed -E 's/^ *[^:]+: *//')"
else
  API_KEY="API$(openssl rand -hex 6)"
  API_SECRET="$(openssl rand -hex 24)"
fi

cat > "$CONF" <<EOF
# Destinova's voice server. Written by voice-server/setup.sh; running it again rewrites this (keeping the keys).
port: 7880
logging:
  level: info
rtc:
  # Voice travels over UDP on these ports; 7881 (TCP) is the fallback for networks that block UDP.
  tcp_port: 7881
  port_range_start: 50000
  port_range_end: 60000
  use_external_ip: true
turn:
  # Relays voice for people behind strict routers (UDP 3478).
  enabled: true
  domain: $DOMAIN
  udp_port: 3478
room:
  # A room nobody joins goes away after 5 minutes.
  empty_timeout: 300
keys:
  $API_KEY: $API_SECRET
EOF
chown root:livekit "$CONF"
chmod 640 "$CONF"

cat > /etc/systemd/system/livekit.service <<EOF
[Unit]
Description=LiveKit voice server (Destinova)
After=network-online.target
Wants=network-online.target

[Service]
User=livekit
ExecStart=$LIVEKIT_BIN --config $CONF
Restart=always
RestartSec=3
LimitNOFILE=500000

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/caddy/Caddyfile <<EOF
# Destinova's voice server: HTTPS (and the apps' secure WebSocket) in front of LiveKit.
$DOMAIN {
  reverse_proxy 127.0.0.1:7880
}
EOF

# Bigger network buffers, as LiveKit recommends for many people at once.
cat > /etc/sysctl.d/90-livekit.conf <<EOF
net.core.rmem_max = 5000000
net.core.wmem_max = 5000000
EOF
sysctl -q --system

echo "== Opening the firewall"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 7881/tcp >/dev/null
ufw allow 3478/udp >/dev/null
ufw allow 50000:60000/udp >/dev/null
ufw --force enable >/dev/null

echo "== Starting"
systemctl daemon-reload
systemctl enable livekit >/dev/null 2>&1
systemctl restart livekit
systemctl enable caddy >/dev/null 2>&1
systemctl restart caddy
sleep 3
systemctl is-active --quiet livekit || { journalctl -u livekit -n 30 --no-pager; abort "LiveKit didn't start (its log is above)."; }

cat <<EOF

Done. The voice server runs at wss://$DOMAIN

In Hostinger, set these three on the Destinova website (test site first) and restart it:

  LIVEKIT_URL=wss://$DOMAIN
  LIVEKIT_API_KEY=$API_KEY
  LIVEKIT_API_SECRET=$API_SECRET

If your VPS company has its own firewall in its panel, open the same ports there:
  TCP 80, 443, 7881   UDP 3478, 50000-60000

Check it: https://$DOMAIN should answer "OK" (it can take a minute for HTTPS to start).
EOF
