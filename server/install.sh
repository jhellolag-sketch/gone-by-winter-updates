#!/bin/bash
# Gone by Winter: sets up the online server on a fresh Ubuntu or Debian machine, and keeps it up to date.
# Copyright 2026 EVIL KING STUDIO. All rights reserved.      use:  bash install.sh <key> [address of your own, like play.example.com]
set -euo pipefail; export DEBIAN_FRONTEND=noninteractive HOME="${HOME:-/root}"; cd /root
KEY="${1:?The key is missing}"; NAME="${2:-}"; FROM="https://raw.githubusercontent.com/jhellolag-sketch/gone-by-winter-updates/main/server"; H=/opt/gonebywinter
[ "$(id -u)" = 0 ] || { echo "Run this as root"; exit 1; }
echo "1/5 Getting the tools"; for i in 1 2 3 4 5 6; do apt-get update -q && break || sleep 10; done
apt-get install -qy -o DPkg::Lock::Timeout=300 curl openssl ca-certificates gnupg ufw cron tar unattended-upgrades apt-transport-https >/dev/null
if ! node -v 2>/dev/null | grep -qE '^v(2[2-9]|[3-9][0-9])'; then curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null; apt-get install -qy -o DPkg::Lock::Timeout=300 nodejs >/dev/null; fi
if ! command -v caddy >/dev/null; then curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg; curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list; chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list; apt-get update -q; apt-get install -qy -o DPkg::Lock::Timeout=300 caddy >/dev/null; fi
if [ -z "$NAME" ]; then IP=$(curl -4fsS https://api.ipify.org || hostname -I | awk '{print $1}'); NAME="${IP//./-}.sslip.io"; fi
echo "2/5 Making a home for it"; id gbw >/dev/null 2>&1 || useradd --system --home $H --shell /usr/sbin/nologin gbw; mkdir -p $H/data; chown gbw:gbw $H/data; chmod 700 $H/data
umask 077; printf '%s' "$KEY" > $H/pack.key; umask 022; cat > $H/sign.pub <<'PUB'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAjOFT2EmIHQQYB/7reVmmhEBmuHV2mw3XmxEwQNELc4M=
-----END PUBLIC KEY-----
PUB
cat > $H/env <<E
PORT=8080
BIND=127.0.0.1
PROXY=1
DATA=$H/data
GAME=$H/app/game
WEB=$H/app/web
MAX=60
HOSTS=$NAME
E
cat > $H/update.sh <<'U'
#!/bin/bash
# looks for a newer version, checks that it really comes from the studio, and swaps it in
set -euo pipefail; H=/opt/gonebywinter; FROM=@FROM@; T=$(mktemp -d); trap 'rm -rf $T' EXIT; cd $T
curl -fsS "$FROM/server.txt?$(date +%s)" -o server.txt; curl -fsS "$FROM/server.sig?$(date +%s)" -o server.sig; openssl pkeyutl -verify -pubin -inkey $H/sign.pub -rawin -in server.txt -sigfile server.sig >/dev/null
read -r V SUM < server.txt; [ "$V" = "$(cat $H/app/version 2>/dev/null || true)" ] && exit 0; [[ "$V" =~ ^[A-Za-z0-9._-]+$ ]]
OLD=$(cat $H/app/version 2>/dev/null || echo 0); [ "$(printf '%s\n%s\n' "$OLD" "$V" | sort -V | tail -1)" = "$V" ] || { echo "older than what runs here"; exit 1; }
curl -fsS "$FROM/server.pack?$V" -o server.pack; echo "$SUM  server.pack" | sha256sum -c - >/dev/null; mkdir new; openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in server.pack -pass file:$H/pack.key | tar -xz -C new
(cd new && npm ci --omit=dev --ignore-scripts --silent); chown -R root:root new; chmod -R a+rX new; rm -rf $H/app.old; [ -d $H/app ] && mv $H/app $H/app.old; mv new $H/app; systemctl restart gonebywinter 2>/dev/null || true; sleep 6
if systemctl is-enabled gonebywinter >/dev/null 2>&1 && ! curl -fsS http://127.0.0.1:8080/status >/dev/null; then echo "the new one does not start, going back"; rm -rf $H/app.bad; mv $H/app $H/app.bad; mv $H/app.old $H/app; systemctl restart gonebywinter; exit 1; fi; echo "now at $V"
U
sed -i "s#@FROM@#$FROM#" $H/update.sh; chmod 755 $H/update.sh; echo "3/5 Fetching the game"; $H/update.sh
cat > /etc/systemd/system/gonebywinter.service <<E
[Unit]
Description=Gone by Winter online server
After=network-online.target
Wants=network-online.target
[Service]
User=gbw
EnvironmentFile=$H/env
WorkingDirectory=$H/app
ExecStart=/usr/bin/node --max-old-space-size=2048 server.js
Restart=always
RestartSec=2
TimeoutStopSec=20
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
InaccessiblePaths=$H/pack.key
ReadWritePaths=$H/data
[Install]
WantedBy=multi-user.target
E
cat > /etc/systemd/system/gbw-update.service <<E
[Unit]
Description=Look for a new version of Gone by Winter
[Service]
Type=oneshot
ExecStart=$H/update.sh
E
cat > /etc/systemd/system/gbw-update.timer <<E
[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
E
cat > /etc/cron.daily/gbw-backup <<E
#!/bin/sh
mkdir -p $H/backup && chmod 700 $H/backup && cp $H/data/world.json $H/backup/world-\$(date +%F).json 2>/dev/null; ls -1t $H/backup/world-*.json 2>/dev/null | tail -n +15 | xargs -r rm -f
E
chmod 755 /etc/cron.daily/gbw-backup
echo "4/5 Opening the door"; cat > /etc/caddy/Caddyfile <<E
${NAME//,/, } {
	reverse_proxy 127.0.0.1:8080 {
		header_up X-Forwarded-For {remote_host}
	}
}
E
ufw allow 22/tcp >/dev/null; ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; ufw --force enable >/dev/null; dpkg-reconfigure -f noninteractive unattended-upgrades >/dev/null 2>&1 || true
systemctl daemon-reload; systemctl enable --now gonebywinter gbw-update.timer >/dev/null 2>&1; systemctl restart gonebywinter caddy
echo "5/5 Trying it"; sleep 5; curl -fsS http://127.0.0.1:8080/status && echo; echo; echo "Done. The game is at:  https://${NAME%%,*}"
