#!/usr/bin/env bash
# bootstrap.sh - turn a clean Ubuntu Server install into an AI-driven mobile
# test lab. Safe to run again: each step checks what's already there.
#
#   git clone https://github.com/cgogoel/ai-native-mobile-test-lab.git
#   cd ai-native-mobile-test-lab && bash bootstrap.sh
#
# Run as your normal admin user (it uses sudo). With no options in a terminal, it
# shows a menu of them first. Options:
#   --lab-user NAME   user the agents run as (default: claude)
#   --tailscale       install Tailscale and bring it up (prints a login link)
#   --http            also serve the lab MCP server over HTTP on the Tailscale IP
#   --resize-disk     grow the root LVM volume to use the whole disk
#                     (Ubuntu's installer often leaves most of it unused)
#   --wifi-ap         turn a USB Wi-Fi adapter into an isolated access point for
#                     the phones (full PCAP for any phone, no VPN on the phone)
#   --no-menu         don't ask; install the basics only
#   --upgrade-tools   upgrade adb, Frida, objection, mitmproxy and pymobiledevice3
#                     if already installed (then push a matching frida-server, and
#                     update adb on the Mac)
#
# Some steps need you: signing in to Claude, and approvals on the phones. When this
# finishes, run lab-setup, which walks you through them.

set -Eeuo pipefail
trap 'echo; echo "bootstrap.sh stopped at line $LINENO: $BASH_COMMAND" >&2; echo "Fix the problem above (often the network) and run it again: it is safe to rerun." >&2' ERR

REPO_URL="https://github.com/cgogoel/ai-native-mobile-test-lab.git"
LAB_USER=claude
WANT_TAILSCALE=0
WANT_HTTP=0
WANT_RESIZE=0
WANT_AP=0
WANT_UPGRADE=0
MCP_PORT=8765
ARGS=("$@")

while (($#)); do
  case $1 in
    --lab-user) LAB_USER=${2:?}; shift ;;
    --tailscale) WANT_TAILSCALE=1 ;;
    --http) WANT_HTTP=1 ;;
    --resize-disk) WANT_RESIZE=1 ;;
    --wifi-ap) WANT_AP=1 ;;
    --upgrade-tools) WANT_UPGRADE=1 ;;
    --no-menu) ;;
    -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

# Piped from curl? Clone the repo and run the real copy.
SELF="${BASH_SOURCE[0]:-}"
REPO="$(cd "$(dirname "${SELF:-.}")" 2>/dev/null && pwd)" || REPO=$PWD
if [[ ! -f $REPO/mcp/server.py ]]; then
  command -v git >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y -qq git; }
  CLONE="$HOME/ai-native-mobile-test-lab"
  [[ -d $CLONE/.git ]] || git clone "$REPO_URL" "$CLONE"
  exec bash "$CLONE/bootstrap.sh" ${ARGS[@]+"${ARGS[@]}"}
fi

ADMIN=$(id -un)
LAB_HOME="/home/$LAB_USER"
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
# From the lab user's home: it can't read yours, which is where this script runs.
as_lab() { sudo -u "$LAB_USER" -H bash -lc "cd ~ && $1"; }

[[ $ADMIN != root ]] || { echo "Run as your admin user, not root (it uses sudo)." >&2; exit 1; }
[[ $ADMIN != "$LAB_USER" ]] || { echo "Run as your admin user, not the lab user." >&2; exit 1; }
sudo -v

# ------------------------------------------------------------------ options menu
if ((${#ARGS[@]} == 0)) && [[ -t 0 && -t 1 ]] && command -v whiptail >/dev/null; then
  shopt -s nullglob
  UPLINK=$(ip -o -4 route show default | awk '!n {print $5; n = 1}')
  HAS_WIFI=OFF
  for d in /sys/class/net/*/wireless; do
    [[ $(basename "$(dirname "$d")") == "$UPLINK" ]] || HAS_WIFI=ON
  done
  shopt -u nullglob
  FREE_GB=$(sudo vgs --noheadings --units g --nosuffix -o vg_free 2>/dev/null | awk '{s += $1} END {printf "%d", s}' || true)
  HAS_FREE=OFF
  ((${FREE_GB:-0} < 2)) || HAS_FREE=ON
  if ! PICKED=$(whiptail --title "Mobile test lab" --checklist \
      "This installs the lab on this machine (10-20 minutes).\n\nChoose extras with Space, then press Enter:" 17 76 4 \
      disk "Use the whole disk (${FREE_GB:-0} GB is unused)" "$HAS_FREE" \
      tailscale "Reach the box from anywhere (free Tailscale account)" ON \
      wifi "Wi-Fi access point for the phones (USB adapter)" "$HAS_WIFI" \
      http "Let apps connect by URL (over Tailscale only)" OFF \
      3>&1 1>&2 2>&3); then
    echo "Cancelled. Nothing was changed."
    exit 0
  fi
  [[ $PICKED != *disk* ]] || WANT_RESIZE=1
  [[ $PICKED != *tailscale* ]] || WANT_TAILSCALE=1
  [[ $PICKED != *wifi* ]] || WANT_AP=1
  [[ $PICKED != *http* ]] || { WANT_HTTP=1; WANT_TAILSCALE=1; }
fi

# ------------------------------------------------------------------ checks
step "Checking the system"
# shellcheck disable=SC1091
. /etc/os-release
if [[ ${ID:-} != ubuntu ]]; then
  echo "This script targets Ubuntu Server (found ${PRETTY_NAME:-unknown})." >&2; exit 1
fi
note "$PRETTY_NAME, $(uname -m)"
[[ $(uname -m) == x86_64 || $(uname -m) == aarch64 ]] || { echo "Unsupported CPU" >&2; exit 1; }

if ((WANT_RESIZE)); then
  step "Growing the root volume"
  ROOT_DEV=$(findmnt -no SOURCE /)
  if sudo lvs "$ROOT_DEV" >/dev/null 2>&1; then
    VG=$(sudo lvs --noheadings -o vg_name "$ROOT_DEV" | tr -d ' ')
    FREE=$(sudo vgs --noheadings --units g -o vg_free "$VG" | tr -d ' g')
    if awk "BEGIN{exit !($FREE > 1)}"; then
      sudo lvextend -r -l +100%FREE "$ROOT_DEV"
    else
      note "nothing to grow"
    fi
  else
    note "root isn't on LVM; skipping"
  fi
  df -h / | tail -1 | awk '{print "   root: " $2 " total, " $4 " free"}'
fi

# ------------------------------------------------------------------ packages
step "Installing packages"
echo "wireshark-common wireshark-common/install-setuid boolean false" | sudo debconf-set-selections
sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  git curl wget unzip jq tmux htop build-essential usbutils net-tools ufw \
  python3-venv python3-pip pipx \
  usbmuxd libimobiledevice-utils ideviceinstaller \
  tshark uhubctl qrencode whiptail ffmpeg >/dev/null
note "done"

step "Keeping the box awake"
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null 2>&1
note "sleep and suspend disabled"

# ------------------------------------------------------------------ lab user
step "Lab user: $LAB_USER"
if ! id "$LAB_USER" >/dev/null 2>&1; then
  sudo adduser --disabled-password --gecos "" "$LAB_USER" >/dev/null
  note "created"
else
  note "exists"
fi
sudo usermod -aG plugdev "$LAB_USER"
sudo loginctl enable-linger "$LAB_USER"
# pymobiledevice3 writes into the sudo caller's home when SUDO_USER is set.
if ! sudo grep -q 'unset SUDO_USER' "$LAB_HOME/.profile" 2>/dev/null; then
  echo 'unset SUDO_USER SUDO_UID SUDO_GID SUDO_COMMAND' | sudo -u "$LAB_USER" tee -a "$LAB_HOME/.profile" >/dev/null
fi
sudo -u "$LAB_USER" mkdir -p "$LAB_HOME/.local/bin"

# SSH access for the lab user (phone-screen, LM Studio and other clients on your Mac).
if [[ -f $HOME/.ssh/authorized_keys ]] && ! sudo test -f "$LAB_HOME/.ssh/authorized_keys"; then
  sudo install -d -m 700 -o "$LAB_USER" -g "$LAB_USER" "$LAB_HOME/.ssh"
  sudo install -m 600 -o "$LAB_USER" -g "$LAB_USER" "$HOME/.ssh/authorized_keys" "$LAB_HOME/.ssh/authorized_keys"
  note "copied your SSH keys so your Mac can log in as $LAB_USER"
fi

# ------------------------------------------------------------------ Android
step "Android tools"
# Kept as is on a rerun: phone-screen needs the same adb version on the Mac.
if ((!WANT_UPGRADE)) && command -v adb >/dev/null && command -v fastboot >/dev/null; then
  :
elif [[ $(uname -m) == x86_64 ]]; then
  TMP=$(mktemp -d)
  wget -q -O "$TMP/pt.zip" https://dl.google.com/android/repository/platform-tools-latest-linux.zip
  sudo rm -rf /opt/platform-tools
  sudo unzip -q -o "$TMP/pt.zip" -d /opt
  sudo ln -sf /opt/platform-tools/adb /usr/local/bin/adb
  sudo ln -sf /opt/platform-tools/fastboot /usr/local/bin/fastboot
  rm -rf "$TMP"
else
  # Google only publishes x86_64 builds for Linux; use Ubuntu's on ARM.
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq adb fastboot >/dev/null
  note "using Ubuntu's adb (Google has no ARM Linux build); phone-screen needs the same version on the Mac"
fi
sudo install -m 644 "$REPO/system/51-android-lab.rules" /etc/udev/rules.d/51-android-lab.rules
sudo udevadm control --reload-rules && sudo udevadm trigger
note "$(adb version | sed -n '1p')"

# ------------------------------------------------------------------ Python tools
step "Frida, objection, mitmproxy, pymobiledevice3 (for $LAB_USER)"
# uv comes from PyPI, in its own root-owned environment. The tools are pinned to a
# uv-managed Python 3.13: pymobiledevice3's dependencies don't resolve on the 3.14
# that Ubuntu 26.04 ships.
TOOL_PY=3.13
[[ -x /opt/lab-uv/bin/python ]] || sudo python3 -m venv /opt/lab-uv
sudo /opt/lab-uv/bin/pip install -q --upgrade pip uv
sudo ln -sf /opt/lab-uv/bin/uv /usr/local/bin/uv
for t in frida-tools:frida objection:objection mitmproxy:mitmdump pymobiledevice3:pymobiledevice3; do
  pkg=${t%%:*}; cmd=${t##*:}
  if ((WANT_UPGRADE)) || ! sudo test -x "$LAB_HOME/.local/bin/$cmd"; then
    note "installing $pkg"
    as_lab "/usr/local/bin/uv tool install -q --upgrade --python $TOOL_PY $pkg"
  fi
done
note "frida $(as_lab 'frida --version') (frida-server on the phone must be the same version)"
# For looking inside your own iPhone builds without a jailbreak. It has to be the same version too
FRIDA_V=$(as_lab 'frida --version' | tr -dc '0-9.')
if ! as_lab "test \"\$(cat ~/.cache/frida/gadget-ios.version 2>/dev/null)\" = '$FRIDA_V' && test -s ~/.cache/frida/gadget-ios.dylib"; then
  if as_lab "mkdir -p ~/.cache/frida && cd ~/.cache/frida && curl -fsSL -o gadget-ios.gz https://github.com/frida/frida/releases/download/$FRIDA_V/frida-gadget-$FRIDA_V-ios-universal.dylib.gz && gunzip -c gadget-ios.gz > gadget-ios.dylib && echo '$FRIDA_V' > gadget-ios.version"; then
    note "Frida's iPhone helper downloaded"
  else
    note "couldn't get Frida's iPhone helper, so iPhone apps can't be watched from inside"
  fi
fi

step "iOS developer tunnel (root service)"
# A separate root-owned copy, so root never runs code the lab user can modify.
if ((WANT_UPGRADE)) || ! sudo test -x /usr/local/sbin/pymobiledevice3; then
  sudo env UV_TOOL_DIR=/opt/uv-tools UV_TOOL_BIN_DIR=/usr/local/sbin UV_PYTHON_INSTALL_DIR=/opt/uv-python \
    /usr/local/bin/uv tool install -q --upgrade --python "$TOOL_PY" pymobiledevice3
fi
sudo install -m 644 "$REPO/system/ios-tunneld.service" /etc/systemd/system/ios-tunneld.service
sudo systemctl daemon-reload
sudo systemctl enable --now ios-tunneld >/dev/null 2>&1
note "ios-tunneld: $(systemctl is-active ios-tunneld)"

# ------------------------------------------------------------------ lab scripts
step "Lab scripts"
sudo install -m 755 "$REPO/scripts/phonectl" /usr/local/bin/phonectl
sudo install -m 755 "$REPO/scripts/capturectl" /usr/local/bin/capturectl
sudo install -m 755 "$REPO/scripts/build-android-tcpdump.sh" /usr/local/bin/build-android-tcpdump
sudo install -m 755 "$REPO/scripts/lab-setup" /usr/local/bin/lab-setup
# lab-setup runs these as root later, so it uses root-owned copies
sudo install -d -m 755 /usr/local/share/mobile-test-lab
sudo install -m 755 "$REPO/scripts/setup-wifi-ap.sh" "$REPO/scripts/lab-ap-ctl" /usr/local/share/mobile-test-lab/
if sudo test -f /etc/lab/ap.env; then   # the access point is set up: keep its helper current
  sudo install -m 755 "$REPO/scripts/lab-ap-ctl" /usr/local/sbin/lab-ap-ctl
  C=/usr/local/sbin/lab-ap-ctl
  echo "$LAB_USER ALL=(root) NOPASSWD: $C start *, $C stop *, $C repair *, $C status" | sudo tee /etc/sudoers.d/lab-ap-ctl >/dev/null
  sudo chmod 440 /etc/sudoers.d/lab-ap-ctl
  sudo visudo -cf /etc/sudoers.d/lab-ap-ctl >/dev/null
fi
echo "LAB_USER=$LAB_USER" | sudo tee /etc/default/mobile-test-lab >/dev/null
echo "$LAB_USER ALL=(root) NOPASSWD: /usr/sbin/uhubctl" | sudo tee /etc/sudoers.d/lab-uhubctl >/dev/null
sudo chmod 440 /etc/sudoers.d/lab-uhubctl
sudo visudo -cf /etc/sudoers.d/lab-uhubctl >/dev/null
if [[ -f /etc/apparmor.d/tshark ]]; then
  sudo install -m 644 "$REPO/system/apparmor-tshark.local" /etc/apparmor.d/local/tshark
  sudo apparmor_parser -r /etc/apparmor.d/tshark
  note "tshark AppArmor exception for ~/lab"
fi
note "lab-setup, phonectl, capturectl, build-android-tcpdump"

step "Probe app for Android"
# Checks what other apps on the phone can reach. Built here from source; the lab works without it.
if sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
     aapt apksigner zipalign dalvik-exchange android-sdk-platform-23 default-jdk-headless >/dev/null 2>&1 &&
   sudo bash "$REPO/scripts/build-probe" "$REPO/probe" /usr/local/share/mobile-test-lab/probe.apk /etc/mobile-test-lab-probe.p12 >/dev/null 2>&1; then
  note "built"
else
  note "couldn't be built, so the IPC, deep link, debuggable and backup checks won't be available"
fi

step "Lab MCP server"
sudo install -d -m 755 /opt/lab-mcp
sudo install -m 644 "$REPO/mcp/server.py" "$REPO/mcp/appfacts.py" "$REPO/mcp/appcode.py" "$REPO/mcp/handoffs.py" "$REPO/mcp/alter.py" "$REPO/mcp/observe.py" "$REPO/mcp/splits.py" "$REPO/mcp/passthrough.py" "$REPO/mcp/owners.py" "$REPO/mcp/shield.py" "$REPO/mcp/permit.py" "$REPO/mcp/trace.js" "$REPO/mcp/trace-ios.js" "$REPO/mcp/native.js" /opt/lab-mcp/
[[ -x /opt/lab-mcp/venv/bin/python ]] || sudo python3 -m venv /opt/lab-mcp/venv
sudo /opt/lab-mcp/venv/bin/pip install -q --upgrade pip
sudo /opt/lab-mcp/venv/bin/pip install -q -r "$REPO/mcp/requirements.txt"
printf '#!/bin/sh\nexec /opt/lab-mcp/venv/bin/python /opt/lab-mcp/server.py "$@"\n' | sudo tee /usr/local/bin/lab-mcp >/dev/null
sudo chmod 755 /usr/local/bin/lab-mcp
sudo -u "$LAB_USER" -H /usr/local/bin/lab-mcp --help >/dev/null
note "lab-mcp installed (root-owned, so agents can't edit its rules)"

# ------------------------------------------------------------------ lab folder
step "Lab folder: $LAB_HOME/lab"
L="$LAB_HOME/lab"
sudo -u "$LAB_USER" mkdir -p "$L/captures" "$L/.claude"
copy_if_missing() {  # src dest
  if ! sudo test -e "$2"; then
    sudo install -m 644 -o "$LAB_USER" -g "$LAB_USER" "$1" "$2"
    note "added $(basename "$2")"
  fi
}
# The agents' instructions. An older version from this repo is replaced by the new one; one you've
# changed yourself is left alone.
keep_current() {  # src dest
  copy_if_missing "$REPO/$1" "$2"
  sudo cmp -s "$REPO/$1" "$2" && return 0
  local have c
  have=$(sudo cat "$2" | git hash-object --stdin 2>/dev/null) || return 0
  for c in $(git -C "$REPO" log --format=%H -- "$1" 2>/dev/null); do
    if [[ $(git -C "$REPO" rev-parse -q --verify "$c:$1" 2>/dev/null) == "$have" ]]; then
      sudo install -m 644 -o "$LAB_USER" -g "$LAB_USER" "$REPO/$1" "$2"
      note "updated $(basename "$2")"
      return 0
    fi
  done
  note "$(basename "$2") has your own changes, so it wasn't updated (the new one is $REPO/$1)"
}
keep_current lab/CLAUDE.md "$L/CLAUDE.md"
keep_current lab/.claude/settings.json "$L/.claude/settings.json"
keep_current lab/.mcp.json "$L/.mcp.json"
keep_current lab/gitignore "$L/.gitignore"
copy_if_missing "$REPO/lab/devices.conf.example" "$L/devices.conf"
copy_if_missing "$REPO/lab/capture.conf.example" "$L/capture.conf"
as_lab "git config --global user.name >/dev/null || git config --global user.name 'lab-agent'"
as_lab "git config --global user.email >/dev/null || git config --global user.email 'lab-agent@localhost'"
as_lab "cd ~/lab && { [ -d .git ] || git init -q; } && git add CLAUDE.md .claude/settings.json .mcp.json .gitignore && { git diff --cached --quiet || git commit -qm 'Lab setup'; }"
note "committed (sessions each get their own copy of the committed lab)"

# ------------------------------------------------------------------ Claude Code
step "Claude Code (for $LAB_USER)"
if ! sudo test -x "$LAB_HOME/.local/bin/claude"; then
  as_lab 'curl -fsSL https://claude.ai/install.sh | bash' >/dev/null
fi
note "$(as_lab 'claude --version' 2>/dev/null || echo 'installed')"
sed "s/@LAB_USER@/$LAB_USER/g" "$REPO/system/claude-rc.service" | sudo tee /etc/systemd/system/claude-rc.service >/dev/null
sudo systemctl daemon-reload
note "claude-rc.service installed (lab-setup turns it on after you sign in)"

# ------------------------------------------------------------------ network
if ((WANT_TAILSCALE)); then
  step "Tailscale"
  command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
  if ! tailscale status >/dev/null 2>&1; then
    sudo tailscale up
  fi
  note "$(tailscale ip -4 | head -1)"
fi

step "Firewall"
sudo ufw allow OpenSSH >/dev/null
# The network of the default route's interface (not the lab AP's or a phone's USB link)
WAN_IF=$(ip -o -4 route show default | awk '!found {print $5; found = 1}')
LAN=""
[[ -z $WAN_IF ]] || LAN=$(ip -o -4 route show dev "$WAN_IF" scope link | awk '$1 ~ /\// && !found {print $1; found = 1}')
if [[ -n $LAN ]]; then
  sudo ufw allow from "$LAN" to any port 51820:51829 proto udp >/dev/null
  note "WireGuard capture ports 51820-51829/udp open to $LAN"
fi
if ip link show tailscale0 >/dev/null 2>&1; then
  sudo ufw allow in on tailscale0 >/dev/null
  note "all traffic allowed from your tailnet"
fi
sudo ufw --force enable >/dev/null
note "ufw enabled"

if ((WANT_HTTP)); then
  step "Lab MCP over HTTP"
  TS_IP=$(tailscale ip -4 2>/dev/null | head -1 || true)
  if [[ -z $TS_IP ]]; then
    note "no Tailscale IP - rerun with --tailscale; skipping"
  else
    sudo -u "$LAB_USER" -H /usr/local/bin/lab-mcp --new-token >/dev/null
    sed -e "s/@LAB_USER@/$LAB_USER/g" -e "s/@HOST@/$TS_IP/g" -e "s/@PORT@/$MCP_PORT/g" \
      "$REPO/system/lab-mcp-http.service" | sudo tee /etc/systemd/system/lab-mcp-http.service >/dev/null
    sudo systemctl daemon-reload
    sudo systemctl enable --now lab-mcp-http >/dev/null 2>&1
    note "http://$TS_IP:$MCP_PORT/mcp  (token: sudo -u $LAB_USER cat $LAB_HOME/.config/lab-mcp/token)"
  fi
fi

if ((WANT_AP)); then
  step "Wi-Fi access point"
  sudo bash "$REPO/scripts/setup-wifi-ap.sh" --lab-user "$LAB_USER"
fi

# ------------------------------------------------------------------ version
# Written last, so it only names a version that was installed completely. lab-setup --version reads it.
if COMMIT=$(git -C "$REPO" rev-parse HEAD 2>/dev/null); then
  MODIFIED=false
  [[ -z $(git -C "$REPO" status --porcelain --untracked-files=no) ]] || MODIFIED=true
  jq -n --arg c "$COMMIT" --arg d "$(git -C "$REPO" log -1 --format=%cs)" --arg r "$REPO" --argjson m "$MODIFIED" \
    '{commit: $c, date: $d, repo: $r, modified: $m}' | sudo tee /usr/local/share/mobile-test-lab/version.json >/dev/null
  step "Installed version ${COMMIT:0:7}"
else
  sudo rm -f /usr/local/share/mobile-test-lab/version.json
fi

# ------------------------------------------------------------------ what's next
cat <<EOF

$(printf '\033[1m')The automated part is done.$(printf '\033[0m')

Next, run:

  lab-setup

It walks you through the rest: signing in to Claude, adding your phones, and
checking that captures work. Stop whenever you like; it picks up where you left off.
EOF
