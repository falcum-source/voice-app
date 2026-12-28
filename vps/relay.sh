#!/usr/bin/env bash
# Sets up a relay: a second, small server (Ubuntu 24.04 / 22.04 or Debian 12) that passes Destinova's traffic on to the
# main server, for places where connections to the main server's provider are cut after a few KB (Russia).
# See "Relay for Russia" in vps/README.md. Run it on the RELAY as root:
#
#   sudo bash relay.sh <main server's IP> destinovacall.com
#
# It only looks at which address a connection is for and hands the encrypted connection on: it has no certificates,
# keys, accounts or messages, and passes nothing on for any other site. The main server must know the relay first
# (vps/relay-origin.sh there). Safe to run again. `bash relay.sh config <IP> <domain>` only prints the settings.
set -euo pipefail
abort() { printf '\n%s\n' "$*" >&2; exit 1; }

ONLY_CONFIG=0
if [ "${1:-}" = config ]; then ONLY_CONFIG=1; shift; fi
ORIGIN="${1:-}"; DOMAIN="${2:-}"
[[ "$ORIGIN" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ && "$DOMAIN" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] \
  || abort "Usage: sudo bash relay.sh <main server's IP> destinovacall.com"
HOSTS="$DOMAIN www.$DOMAIN test.$DOMAIN voice.$DOMAIN turn.$DOMAIN"

config() {
cat <<EOF
# Destinova's relay. Written by vps/relay.sh; running it again rewrites this.
global
  log /dev/log local0 notice
  user haproxy
  group haproxy
  maxconn 20000

defaults
  mode tcp
  timeout connect 10s
  timeout client 5m
  timeout server 5m
  # Voice and the live updates keep one connection open for hours.
  timeout tunnel 2h
  timeout client-fin 30s
  option clitcpka
  option srvtcpka

frontend https
  bind :443
  tcp-request inspect-delay 5s
  acl ours req.ssl_sni -i $HOSTS
  tcp-request content accept if { req.ssl_hello_type 1 } ours
  tcp-request content reject
  default_backend main_https

backend main_https
  # send-proxy-v2 tells the main server the visitor's own address (sign-in limits count per address).
  server main $ORIGIN:443 send-proxy-v2

# Plain http:// only ever gets sent on to https://.
frontend http
  mode http
  bind :80
  timeout http-request 10s
  acl ours hdr(host),field(1,:) -i $HOSTS
  http-request deny unless ours
  http-request redirect scheme https code 301
EOF
}
if [ "$ONLY_CONFIG" = 1 ]; then config; exit 0; fi

[ "$(id -u)" = 0 ] || abort "Run it as root: sudo bash relay.sh $ORIGIN $DOMAIN"
command -v apt-get >/dev/null || abort "This needs Ubuntu or Debian."
MY_IP="$(curl -fsS4 --max-time 15 https://api.ipify.org || true)"
[ "$MY_IP" != "$ORIGIN" ] || abort "This is the main server. Run this on the relay instead."

echo "== Installing what's needed"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q haproxy ufw curl ca-certificates unattended-upgrades

echo "== The relay"
new="$(mktemp)"; config > "$new"
haproxy -c -f "$new" >/dev/null || abort "HAProxy didn't accept the settings; nothing was changed."
install -m 644 "$new" /etc/haproxy/haproxy.cfg; rm -f "$new"
cat > /etc/sysctl.d/90-destinova-relay.conf <<EOF
# Faster over long distances and lossy lines.
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
modprobe tcp_bbr 2>/dev/null || true
sysctl -q --system || true

echo "== Firewall"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null

systemctl enable haproxy >/dev/null 2>&1
systemctl restart haproxy
sleep 1
systemctl is-active --quiet haproxy || { journalctl -u haproxy -n 30 --no-pager; abort "The relay didn't start (its log is above)."; }

echo "== Checking it"
failed=0
# time_appconnect is above 0 only once the encrypted connection to that address is up, with its real certificate.
# (turn isn't a web page, so there's no answer to wait for there.)
for host in "$DOMAIN" "test.$DOMAIN" "voice.$DOMAIN" "turn.$DOMAIN"; do
  took="$(curl -s -o /dev/null --max-time 20 --resolve "$host:443:127.0.0.1" -w '%{time_appconnect}' "https://$host/api/health" || true)"
  if [[ "$took" =~ [1-9] ]]; then echo "  $host works through this relay"
  else echo "  $host does NOT work through this relay"; failed=1; fi
done
[ "$failed" = 0 ] || abort "Has the main server been told about this relay? On the main server: sudo bash relay-origin.sh ${MY_IP:-<this IP>}"
echo
echo "Done. Next: have someone in Russia try it (vps/README.md), then send Russia's visitors to ${MY_IP:-this IP} in the DNS."
