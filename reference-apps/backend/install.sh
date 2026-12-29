#!/usr/bin/env bash
# install.sh <site folder> [domain] - runs Marlpost's servers on the test box, for phones in a capture only.
# install.sh --remove               - takes them off again.
#
# They answer on 198.18.77.1, an address kept for lab use that never leaves the box. The names under
# marlpost.example are added to /etc/hosts, which mitmproxy and the lab Wi-Fi use for the phones.
# mitmproxy is told to trust the servers' own certificate authority, next to the usual ones.
# Run it as the box's admin user. LAB_USER is the user that captures (default: claude).
set -euo pipefail
LAB_USER=${LAB_USER:-claude} DIR=/opt/marlpost IP=198.18.77.1
HOME_DIR=$(getent passwd "$LAB_USER" | cut -d: -f6)
[[ -n $HOME_DIR ]] || { echo "There's no user $LAB_USER. Set LAB_USER." >&2; exit 1; }
strip() { sudo sed -i '/# marlpost reference app$/d' "$1"; }

if [[ ${1:-} == --remove ]]; then
  sudo systemctl disable --now marlpost 2>/dev/null || true
  strip /etc/hosts
  for d in .mitmproxy .mitmproxy-untrusted; do ! sudo test -f "$HOME_DIR/$d/config.yaml" || strip "$HOME_DIR/$d/config.yaml"; done
  if systemctl is-active --quiet dnsmasq; then sudo systemctl restart dnsmasq; fi
  echo "Marlpost's servers are off. Their files are still in $DIR."
  exit 0
fi
[[ $# -ge 1 && -d $1/m ]] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd) SITE=$(cd "$1" && pwd) DOMAIN=${2:-marlpost.example}
[[ $DOMAIN =~ ^[a-z0-9.-]+$ ]] || { echo "That isn't a domain name." >&2; exit 2; }

echo "== Packages"
sudo apt-get install -y -qq python3-cryptography openssl >/dev/null

echo "== Files and certificates"
getent passwd marlpost >/dev/null || sudo useradd --system --user-group --home-dir "$DIR" --shell /usr/sbin/nologin marlpost
sudo install -d -m 755 "$DIR" "$DIR/site" "$DIR/site/m"
sudo install -m 644 "$SITE"/m/* "$DIR/site/m/"
sudo install -m 644 "$HERE/server.py" "$DIR/server.py"
NAMES=(api cfg help metrics offers push static www)
if [[ ! -f $DIR/server.pem || $(cat "$DIR/domain" 2>/dev/null) != "$DOMAIN" ]]; then
  T=$(mktemp -d)
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Marlpost lab CA" -keyout "$T/ca.key" -out "$T/ca.pem" -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign" 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=$DOMAIN" -keyout "$T/server.key" -out "$T/server.csr" 2>/dev/null
  printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$(printf "DNS:%s.$DOMAIN," "${NAMES[@]}" | sed 's/,$//')" >"$T/ext"
  openssl x509 -req -in "$T/server.csr" -CA "$T/ca.pem" -CAkey "$T/ca.key" -CAcreateserial -days 3650 -extfile "$T/ext" -out "$T/server.pem" 2>/dev/null
  # The authority's key isn't kept, so nothing else can ever be signed with it
  sudo install -m 644 "$T/ca.pem" "$T/server.pem" "$DIR/"
  sudo install -m 640 -g marlpost "$T/server.key" "$DIR/server.key"
  echo "$DOMAIN" | sudo tee "$DIR/domain" >/dev/null
fi

echo "== Service"
sudo tee /etc/systemd/system/marlpost.service >/dev/null <<U
[Unit]
Description=Marlpost reference app servers
After=network.target
[Service]
ExecStartPre=+/bin/sh -c 'ip addr replace $IP/32 dev lo'
ExecStart=/usr/bin/python3 -u $DIR/server.py $IP $DIR/site $DIR/server.pem $DIR/server.key $DOMAIN
ExecStopPost=+/bin/sh -c 'ip addr del $IP/32 dev lo || true'
User=marlpost
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
Restart=on-failure
[Install]
WantedBy=multi-user.target
U
sudo systemctl daemon-reload
sudo systemctl enable marlpost >/dev/null 2>&1
sudo systemctl restart marlpost

echo "== Names"
strip /etc/hosts
printf "$IP %s # marlpost reference app\n" "$(printf "%s.$DOMAIN " "${NAMES[@]}")" | sudo tee -a /etc/hosts >/dev/null
if systemctl is-active --quiet dnsmasq; then sudo systemctl restart dnsmasq; fi
# Phones on the lab Wi-Fi reach the update channel directly
if command -v ufw >/dev/null && [[ $(sudo ufw status) == *"Status: active"* ]]; then sudo ufw allow to "$IP" proto tcp comment 'marlpost' >/dev/null; fi

echo "== mitmproxy"
MITM=$(sudo -u "$LAB_USER" bash -lc 'readlink -f "$(command -v mitmdump)"')
CERTS=$(sudo -u "$LAB_USER" "$(dirname "$MITM")/python" -c 'import certifi; print(certifi.where())')
sudo cat "$CERTS" "$DIR/ca.pem" | sudo tee "$DIR/trusted.pem" >/dev/null
for d in .mitmproxy .mitmproxy-untrusted; do
  f=$HOME_DIR/$d/config.yaml
  sudo -u "$LAB_USER" mkdir -p "$HOME_DIR/$d"
  sudo -u "$LAB_USER" touch "$f"
  strip "$f"
  if sudo grep -q '^ssl_verify_upstream_trusted_ca:' "$f"; then echo "   $f already sets ssl_verify_upstream_trusted_ca. Add $DIR/ca.pem to that file yourself."; continue; fi
  echo "ssl_verify_upstream_trusted_ca: $DIR/trusted.pem # marlpost reference app" | sudo -u "$LAB_USER" tee -a "$f" >/dev/null
done

echo "== Check"
sleep 2
curl -fsS -m 10 "http://cfg.$DOMAIN/v2/config" >/dev/null && echo "   configuration: ok"
curl -fsS -m 10 --cacert "$DIR/ca.pem" "https://www.$DOMAIN/" >/dev/null && echo "   https: ok"
timeout 5 bash -c "exec 3<>/dev/tcp/push.$DOMAIN/5222; echo '{}' >&3; head -1 <&3" >/dev/null && echo "   update channel: ok"
echo "Done. Start a capture, then open Marlpost on the phone."
