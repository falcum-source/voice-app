#!/usr/bin/env bash
# Tells the MAIN server to trust the relay for Russia (vps/relay.sh): that relay, and nobody else, may say which
# address a visitor really has. Run it on the main server as root:
#
#   sudo bash relay-origin.sh <the relay's IP>     (sudo bash relay-origin.sh off  to stop)
#
# Changes only that part of /etc/caddy/Caddyfile, checks it before using it, and puts the old one back if it isn't
# right. Caddy reloads, so the apps reconnect to the site for a moment; calls carry on. setup.sh keeps the relay
# (/etc/destinova/relay-ip).
#
# It also closes port 7881 (voice over TCP, for networks without UDP) for new connections. That port goes straight to
# this server, past the relay: in Russia voice hops onto it and freezes for seconds at a time. Without it, voice
# without UDP takes turn.<domain>:443 at once, which does go through the relay. That is so for everyone, not only in
# Russia, so the port is only closed once turn.<domain>:443 has answered here.
set -euo pipefail
abort() { printf '\n%s\n' "$*" >&2; exit 1; }
CADDYFILE="${CADDYFILE:-/etc/caddy/Caddyfile}"
RELAY_FILE="${RELAY_FILE:-/etc/destinova/relay-ip}"

RELAY="${1:-}"
[ "$RELAY" = off ] || [[ "$RELAY" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || abort "Usage: sudo bash relay-origin.sh <the relay's IP> (or: off)"
[ -f "$CADDYFILE" ] || abort "No $CADDYFILE here: run this on the main server."

new="$(mktemp)"; trap 'rm -f "$new"' EXIT
# Takes an earlier relay out, then puts this one first in the :443 listener (before the voice relay part, which needs
# the visitor's address too).
awk -v relay="$RELAY" '
  /# relay:begin/ { skip = 1 }
  !skip { print }
  /# relay:end/ { skip = 0; next }
  !skip && relay != "off" && /^[ \t]*listener_wrappers[ \t]*\{/ && !done {
    print "      # relay:begin (vps/relay-origin.sh)"
    print "      proxy_protocol {"
    print "        timeout 5s"
    print "        allow " relay "/32"
    print "        fallback_policy skip"
    print "      }"
    print "      # relay:end"
    done = 1
  }
' "$CADDYFILE" > "$new"
if [ "$RELAY" != off ] && ! grep -q '# relay:begin' "$new"; then
  abort "This Caddyfile has no part for voice on strict networks (listener_wrappers), which voice through the relay needs. Point turn.<domain> at this server and run setup.sh first. Nothing was changed."
fi
caddy validate --config "$new" --adapter caddyfile >/dev/null 2>&1 || abort "Caddy didn't accept the change; nothing was changed."
[ "${ONLY_FILE:-0}" = 1 ] && { cat "$new" > "$CADDYFILE"; exit 0; }

cp -p "$CADDYFILE" "$CADDYFILE.before-relay"
cat "$new" > "$CADDYFILE"
if ! systemctl reload caddy; then
  cat "$CADDYFILE.before-relay" > "$CADDYFILE"
  systemctl reload caddy || systemctl restart caddy
  abort "Caddy couldn't use the change; the old settings are back."
fi
# Asks the voice relay on 443 for a relay without signing in: a working one answers with its realm, "livekit".
turn_answers() {
  local turn answer; turn="$(awk '/@turn tls sni/ { print $4; exit }' "$CADDYFILE")"
  [ -n "$turn" ] || return 1
  answer="$({ printf '\x00\x03\x00\x08\x21\x12\xa4\x42destinova-ok\x00\x19\x00\x04\x11\x00\x00\x00'; sleep 3; } \
    | timeout 10 openssl s_client -quiet -servername "$turn" -connect 127.0.0.1:443 2>/dev/null | tr -cd 'a-z' || true)"
  [[ "$answer" == *livekit* ]]
}
voice_port() { # allow or reject
  ufw delete allow 7881/tcp >/dev/null 2>&1 || true
  ufw delete reject 7881/tcp >/dev/null 2>&1 || true
  ufw "$1" 7881/tcp >/dev/null || echo "Couldn't change port 7881 in the firewall; do it by hand: ufw $1 7881/tcp"
}
if [ "$RELAY" = off ]; then voice_port allow
elif sleep 2; turn_answers; then voice_port reject
else echo "Voice over 443 (turn.<domain>) didn't answer, so port 7881 stays open: voice in Russia can stall. Check livekit and caddy, then run this again."; fi
if [ "$RELAY" = off ]; then rm -f "$RELAY_FILE"; echo "Done. No relay is trusted any more."
else echo "$RELAY" > "$RELAY_FILE"; echo "Done. This server now takes visitors from the relay at $RELAY."; fi
