# Phone setup

**Start with `lab-setup`** (as your admin user). It finds the phone, joins it to the
lab Wi-Fi, gives it a fixed address, writes the config files, helps with the
certificate, and checks that HTTPS is decrypted. This page covers what it
leaves out (rooting, frida-server, tcpdump, WebDriverAgent) and the manual
version of the rest.

Run these on the box. "As the lab user" means in a shell opened with
`sudo -iu claude` (or your `--lab-user`). Open that shell first and paste
commands into it: `sudo -iu claude <command>` mangles empty arguments and
multi-line commands.

## Android (all phones)

1. Settings → About phone → tap **Build number** 7 times.
2. Developer options: turn on **USB debugging** and **Stay awake**.
3. Set the screen lock to **None** or **Swipe** (a PIN blocks automation after a reboot).
4. Turn on a battery charge limit if the phone has one (phones live on the charger).
5. Plug it in and, as the lab user, run `adb devices`. Tick **Always allow from
   this computer** on the phone. Run it again: it should say `device`.
   - Missing phone? `adb kill-server; adb devices`. Still missing: try another
     cable (many only charge) and a rear USB port.
6. Add it to `~/lab/devices.conf` and `~/lab/capture.conf` with the same name.
7. Check: `phonectl status`, `phonectl stop <name>`, `phonectl start <name>`.

## Rooting a Pixel (optional, recommended for one phone)

Root lets apps' HTTPS be decrypted system-wide and runs Frida as a server.
**Unlocking the bootloader erases the phone.** Verizon Pixels can't be unlocked.

As the lab user:

1. Developer options → **OEM unlocking** on. Note the exact **Build number**
   (Settings → About phone).
2. Download the matching factory image from
   https://developers.google.com/android/images and extract `boot.img`
   (Pixel 6 and later: `init_boot.img`):
   ```bash
   mkdir -p ~/lab/root/<phone> && cd ~/lab/root/<phone>
   wget '<factory image URL>' && unzip <codename>-*.zip
   unzip <codename>-*/image-<codename>-*.zip boot.img
   ```
3. Unlock: `adb -s <serial> reboot bootloader`, `fastboot flashing unlock`,
   confirm on the phone. Set it up again (steps 1-5 above).
4. Install Magisk (https://github.com/topjohnwu/Magisk/releases):
   `adb install magisk.apk`, `adb push boot.img /sdcard/Download/`, then in
   Magisk: Install → Select and Patch a File.
5. Flash: `adb pull /sdcard/Download/ .`, `adb reboot bootloader`,
   `fastboot flash boot magisk_patched-*.img`, `fastboot reboot`.
   (A `fetch:super ... FAILED` line from fastboot on older Pixels is harmless.)
6. `adb shell su -c id` and tap Grant → `uid=0(root)`. If it says
   "Permission denied", open Magisk → Superuser and allow **Shell**.

### Frida server

```bash
V=$(frida --version)
wget https://github.com/frida/frida/releases/download/$V/frida-server-$V-android-arm64.xz
unxz frida-server-$V-android-arm64.xz
adb -s <serial> push frida-server-$V-android-arm64 /data/local/tmp/frida-server
adb -s <serial> shell su -c 'chmod 755 /data/local/tmp/frida-server'
phonectl frida <name>
```
Push a matching server again whenever `frida-tools` is upgraded.

### tcpdump (on-phone PCAP for rooted Android)

As your admin user: `build-android-tcpdump <serial>`. It builds a static
arm64 tcpdump from tcpdump.org and pushes it to `/data/local/tmp/tcpdump`.

## iPhone

1. Plug it in, unlock it. As the lab user: `idevicepair pair`, tap **Trust**,
   enter the passcode.
2. `pymobiledevice3 amfi reveal-developer-mode`, then on the phone:
   Settings → Privacy & Security → **Developer Mode** on, restart, confirm.
3. `pymobiledevice3 mounter auto-mount --udid <UDID>`
4. Check: `pymobiledevice3 developer dvt proclist --tunnel <UDID> | head`
   (the root `ios-tunneld` service provides the tunnel on iOS 17+).
5. Add it to `~/lab/capture.conf` (type `ios`).

On a stock iPhone, apps that pin certificates stay encrypted.

### iPhone taps and typing: WebDriverAgent

Apple only allows UI automation through XCUITest. WebDriverAgent (WDA) is a
test app that exposes it over HTTP. You build and sign it once on a Mac; the
box then starts it and drives it over the lab Wi-Fi, so the iPhone needs to
be in access-point capture mode.

On the Mac (Xcode installed and signed in with your Apple ID, iPhone plugged
into the Mac, Developer Mode on):

1. `git clone https://github.com/appium/WebDriverAgent.git ~/WebDriverAgent`
   and open `WebDriverAgent.xcodeproj`.
2. For the **WebDriverAgentLib** and **WebDriverAgentRunner** targets, in
   Signing & Capabilities: Automatically manage signing, Team = your Apple ID.
   Give WebDriverAgentRunner a unique bundle id, e.g.
   `com.you.WebDriverAgentRunner`.
3. Build and install:
   ```bash
   cd ~/WebDriverAgent
   xcodebuild -project WebDriverAgent.xcodeproj -scheme WebDriverAgentRunner \
     -destination 'platform=iOS,id=<UDID>' -allowProvisioningUpdates test
   ```
   The first run fails until you trust the developer on the iPhone
   (Settings → General → VPN & Device Management). Run it again; when it
   prints `ServerURLHere->...`, press Ctrl+C.

Back on the box (iPhone plugged in there, on the lab Wi-Fi):

4. Put the runner's bundle id, with `.xctrunner` added, in the iPhone's 5th
   column in `~/lab/capture.conf`, e.g. `com.you.WebDriverAgentRunner.xctrunner`.
5. Check: lab-mcp's `start_wda` tool, or by hand as the lab user:
   ```bash
   pymobiledevice3 developer dvt xcuitest <bundle>.xctrunner --tunnel <UDID> &
   curl -s http://10.77.0.13:8100/status | jq .value.ready
   ```

lab-mcp starts WDA by itself when a tool needs it. On iPhone, `ui_tree`,
`tap` and `swipe` use points (not screenshot pixels). `reset_safari` clears
Safari's history, website data and tabs through Settings before a baseline.

**Signing expires** after 7 days with a free Apple ID (1 year with a paid
developer account). `client/wda-resign` renews it from the Mac while the
iPhone stays plugged into the box:

```bash
sudo install -m 755 client/wda-resign /usr/local/bin/wda-resign
wda-resign              # renew now
wda-resign --schedule   # check daily, renew when under 3 days are left
wda-resign --status
```

It rebuilds and signs WDA with your Xcode account, and the box installs it over
USB. The Mac has to be on, logged in and able to reach the box at some point in
the last 3 days. If it can't renew, plug the iPhone into the Mac and rerun step 3.

## Traffic capture

There are two capture modes, set per phone in `~/lab/capture.conf`:

| | Access point (`ap:<ip>`) | WireGuard (`<port>`) |
|---|---|---|
| Needs | A USB Wi-Fi adapter with AP mode (e.g. ALFA AWUS036ACM, MT7612U) | Nothing extra |
| PCAP | Every phone, captured on the box | Rooted Android (tcpdump) and iPhone only |
| On the phone | Join the lab Wi-Fi | WireGuard app; iPhone tunnel switched by hand |
| Apps that detect VPNs | Unaffected | May behave differently |

Both need the mitmproxy CA on the phone to decrypt HTTPS.

### Access-point mode

1. Plug the adapter into a rear USB port and check it supports AP mode:
   `iw list | grep -A12 'Supported interface modes'` should list `AP`.
2. As your admin user: `sudo bash scripts/setup-wifi-ap.sh` (or
   `bash bootstrap.sh --wifi-ap`). It creates the `lab-test` network on
   `10.77.0.0/24`, isolated from your home network.
   Passphrase: `sudo grep PASSPHRASE /etc/lab/ap.env`.
3. On each phone: turn off mobile data and any WireGuard tunnel, and join
   `lab-test`. Keep the phone's per-network private MAC (don't choose
   "randomize every time").
4. Give it a fixed IP. Find its MAC in `sudo tail /var/log/dnsmasq-lab.log`
   (the `DHCPACK` line), then:
   ```bash
   echo 'dhcp-host=<mac>,<name>,10.77.0.11' | sudo tee -a /etc/lab/ap-hosts.conf
   sudo systemctl restart dnsmasq
   ```
   Reconnect the phone's Wi-Fi.
5. In `~/lab/capture.conf`, set the phone's 4th column to `ap:10.77.0.11`.
6. Install the mitmproxy CA (see below; with the phone in AP mode, open
   http://mitm.it during a capture).

During a capture, the phone's web traffic (TCP 80/443) is redirected to its
own mitmproxy, QUIC is blocked so apps fall back to TCP, and every packet is
recorded on the access point. Outside a capture the phone has plain internet.

### WireGuard mode

Each phone gets its own WireGuard tunnel to the box (one port each,
51820-51829). This is also the easiest way to install the mitmproxy CA, even
for phones that will use AP mode. First run, as the lab user, with one `--mode` per phone:

```bash
mitmweb --web-host 127.0.0.1 --web-port 8081 \
  --mode wireguard:$HOME/.mitmproxy/wg-pixel.conf@51820 \
  --mode wireguard:$HOME/.mitmproxy/wg-iphone.conf@51822
```

Copy the `http://127.0.0.1:8081/?token=...` URL it prints. On your Mac:
`ssh -N -L 8081:localhost:8081 <lab-user>@<box>`, open the URL, Capture tab:

1. Install the WireGuard app on each phone and scan that phone's QR code.
   (A Pixel without a Google account: install the APK from
   https://download.wireguard.com/android-client/ with `adb install`.)
2. With the tunnel on, open **http://mitm.it** on the phone and install the CA:
   - **iPhone:** install the profile (Settings → General → VPN & Device
     Management), then Settings → General → About → Certificate Trust
     Settings → enable full trust for mitmproxy.
   - **Rooted Android:** install as a CA certificate (Settings → Security →
     Encryption & credentials), then install the
     [AlwaysTrustUserCerts](https://github.com/NVISOsecurity/AlwaysTrustUserCerts)
     Magisk module and reboot, so apps trust it too.
   - **Stock Android:** install as a CA certificate. Only Chrome and apps that
     opt in will trust it.
3. Android: in the WireGuard app, Settings → **Allow remote control apps**,
   and put the tunnel's name in `capture.conf` so capturectl can switch it.
4. Stop mitmweb (Ctrl+C) before using capturectl: they use the same ports.

Test: `capturectl start <name> test`, browse a little, `capturectl stop <name>`.
Turn the iPhone's tunnel off afterwards; it has no internet while the tunnel
is on and no capture is running.

## Switching phones on and off

With a USB hub that can switch each port (see [uhubctl](https://github.com/mvp/uhubctl)),
the box can keep phones off between tests:

```bash
lab-setup --do power <name>
```

It finds the phone's port, switches the phone off and on, and only keeps the setting if
the phone came back. Stay within reach the first time.

- **Android:** the bootloader has to allow `off-mode-charge 0`, which makes the phone
  start when power returns. Many do, some don't. If it's refused, the phone is parked instead.
- **iPhone:** no jailbreak or setting is needed, but it can't have a passcode. After a
  restart, an iPhone with one stays off Wi-Fi and out of reach until someone types it.
  Only remove the passcode on a phone kept for testing: Apple Pay stops working, and
  anyone holding the phone can open it.
