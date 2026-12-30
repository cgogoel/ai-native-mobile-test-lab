# Troubleshooting

Problems hit while building this lab, and their fixes.

**Root filesystem is only 100G on a bigger disk.** Ubuntu's installer leaves
the rest of the LVM volume group unused. `bash bootstrap.sh --resize-disk`, or
`sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`.

**`sudo -iu claude <command>` breaks things.** `sudo -i` flattens the
command: empty arguments (`--tunnel ''`) vanish and `\` line continuations
and heredocs fall apart. Open the shell first (`sudo -iu claude`) and run
commands inside it.

**pymobiledevice3: `Permission denied: '/home/<you>/.local/share/pymobiledevice3'`.**
It stores data in the sudo caller's home when `SUDO_USER` is set.
bootstrap.sh adds `unset SUDO_USER ...` to the lab user's `.profile`; use a
login shell (`sudo -iu claude`).

**A phone doesn't show in `adb devices`.** `adb kill-server; adb devices`
(an adb server started before the udev rules keeps stale permissions). Then
cable and port. Only run adb as the lab user: each user gets its own adb
server, and two servers fight over the phones.

**tshark: "You don't have permission to read the file".** Ubuntu's AppArmor
profile for tshark blocks `~/lab`. bootstrap.sh installs
`/etc/apparmor.d/local/tshark`; check with
`sudo dmesg | grep -i 'apparmor.*shark'`.

**device.pcap "isn't a capture file" / "damaged".** tcpdump status lines got
into the stream (older capturectl). Current capturectl discards them on the
phone. To repair an old file, remove lines matching `tcpdump: ...\n` and cut
everything before the pcap header (`d4 c3 b2 a1`).

**Claude asks for permission on every step.** A chained command (`a && b`,
`a | b`) is only auto-approved if every part is allowed. The lab's
`settings.json` allows the read-only helpers, and `CLAUDE.md` asks for one
command per call. Sessions read settings when they start: open a new one.

**Changes to `CLAUDE.md` or settings don't show up in sessions.** Remote
Control's worktree mode gives each session a copy of the *committed* lab.
Commit your changes.

**`/tmp/<file>: Permission denied` as the lab user.** Another user owns a file
of that name in `/tmp`. Use `mktemp`.

**An app doesn't load, or shows empty screens, while a capture runs.** It may be refusing the lab's certificate. Close it
and open it again: hosts that refuse are let through unread from their next connection on. If it still fails, press
**Connections** in the running test and turn on **Let everything through**, then restart the app. If that works, the lab was
the cause: turn it off again and let through only the hosts the app needs. If it doesn't, look elsewhere (sign-in, region,
root detection). If *every* app refuses on a rooted phone, check **Lab certificate in the system store** in the phone's settings
on the Status page.

**`capturectl start` says the port is busy.** mitmweb is still running.

**The iPhone has no internet.** Its WireGuard tunnel is on but nothing is
capturing. Switch the tunnel off.

**`reset_app` refuses an app.** The server protects lab tooling and core
system apps (Magisk, WireGuard, Settings, Play services, launchers...). The
list is `PROTECTED_APPS` in `mcp/server.py`.

**LM Studio can't start the server.** Run the `ssh -T -o BatchMode=yes ...`
check from docs/mac-setup.md. It must print nothing and exit 0: no
passphrase prompt, no host-key question.

**hostapd starts and stops straight away.** Ubuntu's `hostapd@.service` is
bound to the network device named after the `@` and reads
`/etc/hostapd/<that name>.conf`, so the instance must be `hostapd@labap0`.
setup-wifi-ap.sh does this. If 5 GHz still fails, try `--channel 40` or
`--channel 6` (2.4 GHz).

**A phone on the lab Wi-Fi gets a different IP.** It's using a new random
MAC. Set its private-MAC option for `lab-test` to "per network" (not "every
time") and update its `dhcp-host` line in `/etc/lab/ap-hosts.conf`.

**A phone keeps trying to join the lab Wi-Fi and never gets on.** Look at
`journalctl -u hostapd@labap0 --since -5min`. If the phone is "authenticated" again and
again but never "associated", the adapter's driver is stuck (seen with mt76x2u). Starting a
capture on an Android phone notices this and reloads the driver. By hand:
`sudo lab-ap-ctl repair <phone-ip>`. It drops every phone on the lab Wi-Fi for a few
seconds, so it refuses while anything is being captured. Restarting hostapd isn't enough.

**`capturectl` says lab-ap-ctl isn't available.** As the lab user, run
`sudo -n /usr/local/sbin/lab-ap-ctl status; echo $?`. A password prompt means
the sudoers entry is missing (rerun setup-wifi-ap.sh); exit 0 means it's fine.

**Screenshots fail or come out unreadable on a phone with two screens** (flip
phones with a cover screen). Android's `screencap` prints a "Multiple displays
were found" warning into the image stream. lab-mcp captures the built-in display
(`HWC display 0`) explicitly. By hand: `adb shell dumpsys SurfaceFlinger
--display-id`, then `adb exec-out screencap -d <id> -p > shot.png`. Keep flip
phones open during tests.

**`ui_tree` shows a browser page as a single "Web View".** Chrome doesn't expose
page content there. Use `web_page`, `web_links` and `web_click`, which read
the page through Chrome's DevTools connection over adb (USB debugging on, no
root needed).

**A local model describes screens it hasn't seen.** Check it can actually see
images (paste a photo into a chat and ask), and use a vision model for
screenshot-based navigation. For web pages, the `web_` tools need no vision.
