# Destinova's own voice server

Voice runs on LiveKit. Until now that's LiveKit Cloud, whose plans cap how many people and minutes you get. This folder
puts LiveKit on a VPS you rent instead: no per-minute limits, and one machine holds far more people. The Destinova
server and the apps don't change; only the three `LIVEKIT_` settings in Hostinger do.

## How big a VPS

Voice is light (audio only, about 30–50 kbit/s per person per stream). Roughly, for people talking at the same time:

| VPS | About |
| --- | --- |
| 2 CPU, 4 GB RAM (e.g. Hostinger KVM 2) | a few hundred people in voice at once |
| 4 CPU, 8 GB RAM (e.g. Hostinger KVM 4) | 500–1,000 |

Screen sharing uses much more than voice. Pick a VPS near most of your users (Europe or US), with plenty of
bandwidth (Hostinger's KVM plans include several TB a month).

## Setting it up (about 10 minutes)

1. Rent a VPS with **Ubuntu 24.04** (Ubuntu 22.04 or Debian 12 work too).
2. At your domain's DNS (Hostinger → Domains → DNS), add an **A record**: name `voice`, pointing at the VPS's IP.
   That makes `voice.destinovacall.com`.
3. Log in to the VPS (Hostinger's browser terminal, or `ssh root@<the VPS IP>`) and run:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/falcum-source/voice-app/main/voice-server/setup.sh -o setup.sh
   ```

   ```bash
   sudo bash setup.sh voice.destinovacall.com
   ```

4. At the end it prints three settings. In Hostinger, put them on the **test site** first (`test.destinovacall.com`),
   restart it, and try voice there. When it works, put the same three on the live site.
5. If the VPS company has a firewall in its panel, open the same ports there: TCP 80, 443, 7881 and UDP 3478,
   50000–60000.

`https://voice.destinovacall.com` answering `OK` means it's running.

## Keeping it up to date

Run `sudo bash setup.sh voice.destinovacall.com` again: it updates LiveKit and keeps the same keys. Logs:
`journalctl -u livekit -f`.

## Good to know

- People in a voice room when you switch the settings stay on the old one until they rejoin.
- The test and live sites can share this one voice server (room names never clash). The admin page's "in voice" count
  then counts both.
- Networks that block UDP fall back to TCP 7881. A few very strict networks (some schools and offices) only allow
  port 443; LiveKit Cloud handled those and this setup doesn't yet.
- To go back to LiveKit Cloud, put the old three settings back.
