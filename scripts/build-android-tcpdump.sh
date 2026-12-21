#!/usr/bin/env bash
# build-android-tcpdump.sh - build a static arm64 tcpdump for a rooted Android
# phone, from the official tcpdump.org release tarballs, and optionally push it.
#
# Run on the box as your admin user (it installs build packages with sudo):
#   ./build-android-tcpdump.sh                 # build only
#   ./build-android-tcpdump.sh <adb-serial>    # build and push to the phone
#
# Output: ~/android-tcpdump/tcpdump  (copied to /data/local/tmp/tcpdump on push)

set -euo pipefail

LIBPCAP_VER="${LIBPCAP_VER:-1.10.5}"
TCPDUMP_VER="${TCPDUMP_VER:-4.99.5}"
WORK="${WORK:-$HOME/android-tcpdump}"
HOST=aarch64-linux-gnu
LAB_USER="${LAB_USER:-claude}"

sudo apt-get install -y gcc-aarch64-linux-gnu make flex bison wget xz-utils

mkdir -p "$WORK" && cd "$WORK"
for f in "libpcap-$LIBPCAP_VER.tar.xz" "tcpdump-$TCPDUMP_VER.tar.xz"; do
  [[ -f $f ]] || wget "https://www.tcpdump.org/release/$f"
done
rm -rf "libpcap-$LIBPCAP_VER" "tcpdump-$TCPDUMP_VER" prefix
tar xf "libpcap-$LIBPCAP_VER.tar.xz"
tar xf "tcpdump-$TCPDUMP_VER.tar.xz"

(
  cd "libpcap-$LIBPCAP_VER"
  CC=$HOST-gcc ./configure --host=$HOST --prefix="$WORK/prefix" \
    --disable-shared --disable-usb --disable-netmap --disable-bluetooth \
    --disable-dbus --disable-rdma --without-libnl
  make -j"$(nproc)"
  make install
)

(
  cd "tcpdump-$TCPDUMP_VER"
  CC=$HOST-gcc CFLAGS="-I$WORK/prefix/include" LDFLAGS="-L$WORK/prefix/lib -static" \
    ./configure --host=$HOST --without-crypto --without-cap-ng --without-smi
  make -j"$(nproc)"
  $HOST-strip tcpdump
  cp tcpdump "$WORK/tcpdump"
)

file "$WORK/tcpdump"

if [[ -n ${1:-} ]]; then
  SERIAL=$1
  # adb runs as the lab user on this box
  sudo install -m 644 "$WORK/tcpdump" /tmp/tcpdump-android
  sudo -iu "$LAB_USER" adb -s "$SERIAL" push /tmp/tcpdump-android /data/local/tmp/tcpdump
  sudo -iu "$LAB_USER" adb -s "$SERIAL" shell su -c "chmod 755 /data/local/tmp/tcpdump"
  sudo -iu "$LAB_USER" adb -s "$SERIAL" shell su -c "/data/local/tmp/tcpdump --version"
fi
