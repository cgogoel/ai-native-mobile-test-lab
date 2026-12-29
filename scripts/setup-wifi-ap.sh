#!/usr/bin/env bash
# setup-wifi-ap.sh - turn a USB Wi-Fi adapter into an isolated access point for
# the lab phones. Safe to run again.
#
#   sudo bash setup-wifi-ap.sh [--mac AA:BB:..] [--ssid NAME] [--country US]
#                              [--channel 36] [--subnet 10.77.0] [--lab-user claude]
#
# Sets up:
#   labap0         the adapter, renamed by MAC (systemd .link), at <subnet>.1/24
#   hostapd@labap0 WPA2 access point (5 GHz by default), clients isolated
#   dnsmasq        DHCP + DNS for the AP only, DNS queries logged
#   lab-ap-nat     NAT to the internet, nftables table "lab_ap"
#   ufw rules      phones reach the internet and the box's DHCP/DNS, not your LAN
#   lab-ap-ctl     root helper capturectl uses for AP captures (sudoers entry)
#
# The passphrase is generated once and kept in /etc/lab/ap.env.

set -euo pipefail

MAC=""
SSID="lab-test"
COUNTRY="US"
CHANNEL=36
SUBNET="10.77.0"
IFACE=labap0
LAB_USER=claude

while (($#)); do
  case $1 in
    --mac) MAC=${2:?}; shift ;;
    --ssid) SSID=${2:?}; shift ;;
    --country) COUNTRY=${2:?}; shift ;;
    --channel) CHANNEL=${2:?}; shift ;;
    --subnet) SUBNET=${2:?}; shift ;;
    --lab-user) LAB_USER=${2:?}; shift ;;
    -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }

say "Packages"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq hostapd dnsmasq iw nftables >/dev/null
# Ubuntu enables a dnsmasq that listens everywhere; ours is limited to the AP below.

say "Adapter"
if [[ -z $MAC ]]; then
  if [[ -e /sys/class/net/$IFACE ]]; then
    MAC=$(cat /sys/class/net/$IFACE/address)
  else
    # First wireless interface that isn't the box's own internet connection
    UPLINK=$(ip -o -4 route show default | awk '!n {print $5; n = 1}')
    shopt -s nullglob
    for d in /sys/class/net/*/wireless; do
      n=$(basename "$(dirname "$d")")
      [[ $n != "$UPLINK" ]] || continue
      MAC=$(cat "/sys/class/net/$n/address"); break
    done
  fi
fi
[[ -n $MAC ]] || { echo "no Wi-Fi adapter found (plug it in, or pass --mac)" >&2; exit 1; }
echo "   adapter MAC $MAC -> $IFACE"

cat >/etc/systemd/network/10-labap.link <<EOF
[Match]
MACAddress=$MAC

[Link]
Name=$IFACE
EOF
cat >/etc/systemd/network/20-labap.network <<EOF
[Match]
Name=$IFACE

[Network]
Address=$SUBNET.1/24
ConfigureWithoutCarrier=yes
LinkLocalAddressing=no
IPv6AcceptRA=no
EOF

# Rename now if needed (the .link file handles it on every boot/replug).
CUR=$(grep -il "^$MAC$" /sys/class/net/*/address 2>/dev/null | head -1 | xargs -r dirname | xargs -r basename || true)
if [[ -n $CUR && $CUR != "$IFACE" ]]; then
  ip link set "$CUR" down
  ip link set "$CUR" name "$IFACE"
fi
ip link set "$IFACE" up || true
networkctl reload >/dev/null 2>&1 || true
networkctl reconfigure "$IFACE" >/dev/null 2>&1 || true

say "Regulatory domain: $COUNTRY"
iw reg set "$COUNTRY" || true

say "Access point"
install -d -m 700 /etc/lab
if [[ ! -f /etc/lab/ap.env ]]; then
  PASS=$(python3 -c "import secrets; a='ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'; print(''.join(secrets.choice(a) for _ in range(20)))")
  printf 'AP_SSID=%s\nAP_PASSPHRASE=%s\nAP_SUBNET=%s\nAP_IFACE=%s\n' "$SSID" "$PASS" "$SUBNET" "$IFACE" >/etc/lab/ap.env
  chmod 600 /etc/lab/ap.env
fi
grep -q '^LAB_USER=' /etc/lab/ap.env || echo "LAB_USER=$LAB_USER" >>/etc/lab/ap.env
# shellcheck disable=SC1091
. /etc/lab/ap.env

if (( CHANNEL > 14 )); then
  BAND="hw_mode=a
ieee80211n=1
ieee80211ac=1
ht_capab=[HT40+][SHORT-GI-20][SHORT-GI-40]"
else
  BAND="hw_mode=g
ieee80211n=1
ht_capab=[SHORT-GI-20]"
fi

cat >/etc/hostapd/$IFACE.conf <<EOF
interface=$IFACE
driver=nl80211
ssid=$AP_SSID
country_code=$COUNTRY
ieee80211d=1
channel=$CHANNEL
$BAND
wmm_enabled=1
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=$AP_PASSPHRASE
# Phones can't reach each other
ap_isolate=1
EOF
chmod 600 "/etc/hostapd/$IFACE.conf"
# Ubuntu's hostapd@.service is bound to the network device named after "@",
# and reads /etc/hostapd/<that name>.conf.
if [[ -f /etc/hostapd/lab.conf ]]; then
  systemctl disable --now hostapd@lab.service >/dev/null 2>&1 || true
  rm -f /etc/hostapd/lab.conf
fi
systemctl unmask "hostapd@$IFACE.service" >/dev/null 2>&1 || true
systemctl enable "hostapd@$IFACE.service" >/dev/null 2>&1
systemctl restart "hostapd@$IFACE.service"
sleep 5
systemctl is-active --quiet "hostapd@$IFACE.service" || {
  journalctl -u "hostapd@$IFACE" -n 20 --no-pager >&2
  echo "hostapd failed to start - see above" >&2; exit 1
}
echo "   hostapd running on channel $CHANNEL"

say "DHCP and DNS (dnsmasq, AP only)"
cat >/etc/dnsmasq.d/lab-ap.conf <<EOF
# Lab access point only: don't touch the host's own DNS (systemd-resolved).
interface=$IFACE
bind-dynamic
except-interface=lo
no-resolv
server=1.1.1.1
server=9.9.9.9
dhcp-range=$SUBNET.100,$SUBNET.199,12h
dhcp-option=option:router,$SUBNET.1
dhcp-option=option:dns-server,$SUBNET.1
dhcp-authoritative
# Fixed addresses per phone: dhcp-host=<mac>,<name>,$SUBNET.<n>
conf-file=/etc/lab/ap-hosts.conf
log-queries
log-dhcp
log-facility=/var/log/dnsmasq-lab.log
EOF
touch /etc/lab/ap-hosts.conf
# Ubuntu's stock dnsmasq config binds every interface; limit it to ours.
if ! grep -q '^conf-dir=/etc/dnsmasq.d' /etc/dnsmasq.conf 2>/dev/null && ! grep -q 'CONFIG_DIR' /etc/default/dnsmasq 2>/dev/null; then
  echo 'conf-dir=/etc/dnsmasq.d/,*.conf' >>/etc/dnsmasq.conf
fi
if grep -q '^#\?DNSMASQ_EXCEPT' /etc/default/dnsmasq 2>/dev/null; then
  sed -i 's/^#\?DNSMASQ_EXCEPT=.*/DNSMASQ_EXCEPT="lo"/' /etc/default/dnsmasq
fi
systemctl enable dnsmasq >/dev/null 2>&1
systemctl restart dnsmasq
sleep 1
systemctl is-active --quiet dnsmasq || { journalctl -u dnsmasq -n 20 --no-pager >&2; echo "dnsmasq failed" >&2; exit 1; }
echo "   DHCP $SUBNET.100-199, DNS log /var/log/dnsmasq-lab.log"

say "Routing and NAT"
echo 'net.ipv4.ip_forward=1' >/etc/sysctl.d/60-lab-ap.conf
sysctl -q -p /etc/sysctl.d/60-lab-ap.conf
WAN=$(ip -o -4 route show default | awk '{print $5; exit}')
LAN=$(ip -o -f inet route show dev "$WAN" scope link | awk '{print $1; exit}')
[[ -n $WAN ]] || { echo "no default route" >&2; exit 1; }
cat >/etc/lab/ap.nft <<EOF
# Lab AP NAT. capturectl adds per-phone redirects to the "capture" chain.
table inet lab_ap
delete table inet lab_ap
table inet lab_ap {
  chain capture {
  }
  chain capture_filter {
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname "$IFACE" jump capture_filter
  }
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "$IFACE" jump capture
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr $SUBNET.0/24 oifname "$WAN" masquerade
  }
}
EOF
cat >/etc/systemd/system/lab-ap-nat.service <<'EOF'
[Unit]
Description=Lab AP NAT rules
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/lab/ap.nft
ExecStop=/usr/sbin/nft delete table inet lab_ap

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable lab-ap-nat >/dev/null 2>&1
systemctl restart lab-ap-nat
echo "   NAT $SUBNET.0/24 -> $WAN"

say "Firewall"
if command -v ufw >/dev/null && [[ $(ufw status) == *'Status: active'* ]]; then
  ufw allow in on "$IFACE" to any port 67 proto udp comment 'lab AP DHCP' >/dev/null
  ufw allow in on "$IFACE" to any port 53 comment 'lab AP DNS' >/dev/null
  ufw allow in on "$IFACE" to any port 8100:8299 proto tcp comment 'lab AP mitmproxy' >/dev/null
  # Keep phones off the home network, then let them out to the internet.
  # (Rules are inserted at the top so the deny is checked first.)
  ufw route insert 1 allow in on "$IFACE" out on "$WAN" comment 'lab AP internet' >/dev/null 2>&1 \
    || ufw route allow in on "$IFACE" out on "$WAN" comment 'lab AP internet' >/dev/null
  if [[ -n $LAN ]]; then
    ufw route insert 1 deny in on "$IFACE" out on "$WAN" to "$LAN" comment 'lab AP: no home LAN' >/dev/null
  fi
  echo "   phones -> internet allowed${LAN:+, -> $LAN blocked}"
else
  echo "   ufw not active; skipping (phones could reach your LAN)"
fi

say "Capture helper"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f $HERE/lab-ap-ctl ]]; then
  install -m 755 "$HERE/lab-ap-ctl" /usr/local/sbin/lab-ap-ctl
  echo "$LAB_USER ALL=(root) NOPASSWD: /usr/local/sbin/lab-ap-ctl start *, /usr/local/sbin/lab-ap-ctl stop *, /usr/local/sbin/lab-ap-ctl repair *, /usr/local/sbin/lab-ap-ctl status" >/etc/sudoers.d/lab-ap-ctl
  chmod 440 /etc/sudoers.d/lab-ap-ctl
  visudo -cf /etc/sudoers.d/lab-ap-ctl >/dev/null
  echo "   lab-ap-ctl installed; $LAB_USER may run start/stop/repair/status"
else
  echo "   lab-ap-ctl not found next to this script; AP captures won't work"
fi

cat <<EOF

Access point ready.
  SSID:        $AP_SSID
  Passphrase:  sudo grep PASSPHRASE /etc/lab/ap.env
  Subnet:      $SUBNET.0/24 (box is $SUBNET.1)
  DNS log:     /var/log/dnsmasq-lab.log
Connect a phone, then: sudo tail -f /var/log/dnsmasq-lab.log
EOF
