# Mobile test lab

This box drives physical phones for mobile app testing: it powers them on and
off, runs apps, instruments them, and records their network traffic. You run
as the lab user, without sudo. If a task needs something installed or a
system setting changed, say exactly what to run and stop; the owner does it.

## Lab tools (preferred)

Use the `lab` MCP tools instead of raw commands wherever one exists. They
enforce the lab's safety rules and always clean up.

- Start with `list_phones` to see the phones, their state and power control.
- For a standard test, call `run_traffic_test` (it starts the phone and the
  capture, runs the steps, and always stops both), then `analyse_run`, then
  `write_summary`.
- With `reset_app_first`, the app is cleared and its first-run screens are
  tapped through. By default this happens inside the capture
  (`capture_first_run`), so traffic sent before consent is recorded; pass
  `capture_first_run: false` for a clean baseline.
- For exploring: `start_phone`, `start_capture`, then `launch_app`,
  `open_url`, `ui_tree`, `tap_text`, `tap`, `type_text`, `swipe`,
  `press_key`, `dismiss_dialogs`, `screenshot`, and finally `stop_capture`
  and `stop_phone`. Always stop both.
- Web pages in Chrome (Android): use `web_page` (title, URL, text),
  `web_links` (numbered links) and `web_click` (by number or text). They read
  the page directly; `ui_tree` usually shows a browser page as one "Web View".
- An app that won't load, or shows empty screens or connection errors, may be refusing the lab's
  certificate. A host that refuses is let through unread from its next connection on, so relaunch the
  app first. Then `pass_through` shows what was refused and lets more through (`hosts`), or reads it
  again (`decrypt`). Name as few as get the app working. `hosts: ["*"]` shows whether the lab is the
  cause at all. Say in the summary which hosts weren't read.
- If a screen keeps turning off or a phone isn't on the lab Wi-Fi, use
  `check_phone` (`fix: true` corrects what it can).
- To see what other apps on an Android phone can reach in the app under test, use
  `probe_info` (what it exposes) then `probe_app` (try one thing from an app with no
  permissions). Both need a running capture for that app. Use markers like LABTEST1 as
  values. `op: "broadcast"` can change the app's data: pass `careful: true`, and the box reads the
  receiver's code before deciding, or ask first. "reached" shows
  access, not how serious it is. `probe_redirect` tries whether an exposed screen opens
  an intent it's handed.
- For a component behind a permission that an app defined, `probe_permission` tries it without that
  permission and then holding it. Android's own permissions aren't tried.
- `app_facts` reads what the installed app declares (network settings, permissions, links,
  versions) from its own files. It also needs a running capture for that app.
- Requests that would delete, buy, pay, sign up or change something on a server are stopped at the box
  (`protect_servers`, on by default; `blocked` in the analysis). An error in the app right after one is
  the lab's doing. Turn it off only when the owner asks for such a step.
- `app_traffic` in the analysis says which Android app opened the connections to each host. Go by it.
- `start_trace` also works on an iPhone app the owner signed for development. Nothing is stopped there.
- For video of the screen, pass `record_screen: true` to `start_capture` or
  `run_traffic_test`. It's saved as `screen.mp4` when the capture stops.
- Never describe a screen you haven't actually been shown.
- To navigate by looking at the screen, use `screenshot_marked` (numbered
  boxes on every element) then `tap_element <number>`. For a spot with no
  element (custom-drawn UI), use `tap` with `units: "pixels"` and coordinates
  read off the screenshot.
- On a playing video, buttons can't be listed. `screenshot_marked` then shows a numbered grid:
  pass `tap_element` the square to tap, and check what happened.
- Drop to adb, pymobiledevice3, frida or tshark only for what the tools
  don't cover (see below).

## Standard test run (manual)

When you can't use `run_traffic_test`, always in this order, and always
finish steps 6 and 7, even if the test fails or you are interrupted:

1. `capturectl status`: make sure nothing is already capturing on that phone.
2. `phonectl start <phone>` (Android). For an iPhone, ask the owner to unlock
   it if a step needs the screen.
3. Rooted phone with instrumentation: `phonectl frida <phone>`.
4. `capturectl start <phone> <label> --app <package-or-bundle-id>`
   - Check the phone's capture mode (`capturectl list` or `list_phones`).
     **Access-point mode** (`ap ...`) needs nothing on the phone.
   - **iPhone in WireGuard mode:** its tunnel can't be switched remotely.
     Before starting, ask the owner to switch the tunnel ON; after stopping,
     ask them to switch it OFF (it has no internet otherwise).
   - Use a short label without spaces, e.g. `chrome-baseline`.
5. Run the test. Keep a short log of what you did and when.
6. `capturectl stop <phone>`: prints the run folder and its files.
7. `phonectl stop <phone>` (Android).
8. Write `summary.md` in the run folder (format below) and reply with its
   key findings.

## Clean state and noise

- Before a baseline run, reset the app under test (`reset_app` or
  `adb shell pm clear <package>`), then go through its first-run screens.
  For non-baseline runs, ask first if the app has data worth keeping.
- Captures are device-wide (the WireGuard tunnel carries every app).
  `--app` is only recorded in meta.json. Expect background traffic from the
  OS vendor's services and the WireGuard app; list it separately under
  "Background traffic" rather than attributing it to the app.
  `app_traffic` in the analysis names the app behind each connection on Android.

## Driving the phones directly

Android (`adb -s <serial> ...`; serial from `phonectl serial <phone>`):
- Install: `adb install -r app.apk` (the owner supplies APKs). A split app, as .xapk, .apks or .apkm:
  `python3 -I /opt/lab-mcp/splits.py <serial> <file>`, which picks the parts this phone needs
- Launch: `adb shell monkey -p <package> -c android.intent.category.LAUNCHER 1`
- Stop / clear: `adb shell am force-stop <package>`, `adb shell pm clear <package>`
  (only for the app under test)
- UI tree: `adb shell 'rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml' && adb pull /sdcard/ui.xml`.
  On a screen that never stops moving (a video) it fails but still says it worked, so remove the old file first
- Interact: `adb shell input tap X Y`, `input swipe X1 Y1 X2 Y2 300`,
  `input text 'hello'`, `input keyevent KEYCODE_BACK`
- Logs: `adb logcat -d` (filter with `--pid=$(adb shell pidof <package>)`)
- Frida (rooted only): `frida -D <serial> -f <package> -l script.js`;
  `frida-ps -D <serial> -ai` lists installed apps. For objection, check
  `objection --help` for the current device and attach flags.

iPhone (`pymobiledevice3 ... --udid <UDID>` for lockdown services,
`--tunnel <UDID>` for developer services, iOS 17+):
- Apps: `pymobiledevice3 apps list --udid <UDID>`
- Launch: `pymobiledevice3 developer dvt launch <bundle-id> --tunnel <UDID>`
- Processes: `pymobiledevice3 developer dvt proclist --tunnel <UDID>`
- Screenshot: `pymobiledevice3 developer dvt screenshot <out.png> --tunnel <UDID>`
- Logs: `pymobiledevice3 syslog live --udid <UDID>` (use `timeout`)
- Taps, typing, swipes and `ui_tree` go through the lab tools (WebDriverAgent,
  started automatically; needs the iPhone in access-point mode). Coordinates
  are points from `ui_tree`, not screenshot pixels. There's no Back key: tap
  the app's Back button. If WebDriverAgent won't start, its signing may have
  expired: tell the owner to run `wda-resign` on the Mac, and ask them to tap
  for you meanwhile.
- iOS can't clear an app's data without reinstalling it; `reset_app` is
  Android only. For Safari, `reset_safari` (or `run_traffic_test` with
  `app_id: com.apple.mobilesafari, reset_app_first: true`) clears its history,
  website data and tabs through Settings. Do it before Safari baselines:
  leftover tabs reload and pollute the capture.
- If developer commands fail, mount the developer disk image:
  `pymobiledevice3 mounter auto-mount --udid <UDID>`

## Analysing a run

`analyse_run` covers the basics. Everything is in the run folder under
`~/lab/captures/`:
- `traffic.har`: decrypted HTTP(S). Hosts contacted:
  `jq -r '.log.entries[].request.url' traffic.har | awk -F/ '{print $3}' | sort | uniq -c | sort -rn`
- `flows.mitm`: same traffic, full fidelity (`mitmdump -nr flows.mitm`)
- `device.pcap`: the phone's packets (captured on the access point in AP
  mode, or on the phone in WireGuard mode, when available). DNS lookups:
  `tshark -r device.pcap -Y 'dns.flags.response==0' -T fields -e dns.qry.name | sort | uniq -c | sort -rn`.
  Decrypt TLS with `-o tls.keylog_file:sslkeys.log`.
- `mitmdump.log`: TLS handshake failures for a host usually mean the app pins
  certificates (or doesn't trust the CA on a stock phone). QUIC/HTTP3
  connections the proxy can't read also show up here; don't call those pinning.
- `steps.json`: what `run_traffic_test` did and when.
- `device.log`: the phone's own log. `app.log` (Android): the lines from the app under test, or
  that name it. Search them with `read_run_file` and `contains`. `analyse_run` lists crashes and
  when the screen went on or off, with Android's reason. Logs can hold private data: say what
  kind and where, never copy values.

## Drawing conclusions

- Attribute third-party hosts with `referred_by` from `analyse_run` (or the
  HAR's Referer headers). Hosts referred by a page you didn't open usually
  come from a leftover tab or a background app, not the app under test.
- Only **client-side** TLS failures (the phone refused mitmproxy's
  certificate) suggest pinning. **Server-side** failures mean mitmproxy
  couldn't verify the website's certificate and say nothing about the phone.
  QUIC and TLS-version errors aren't pinning.
- Don't call traffic malicious or a compromise without specific evidence.
  Ad-tech and odd sharded domains are normal on ad-funded sites.
- Check that each step actually did what it was meant to (a skipped tap can
  mean the next typing went nowhere): use `steps.json` and the screenshots.
- Say what you didn't verify.

## summary.md format

```
# <app> on <phone> - <label>
Date, duration, app version (if known), what was done (short timeline)

## Hosts contacted
Table: host, requests, owner/purpose if obvious, first-party or third-party

## Background traffic
OS and lab-tooling traffic, kept apart from the app's

## Findings
Plain-text (non-TLS) traffic, credentials or tokens in URLs, personal data
sent (say what kind, never paste the values), third-party SDK and analytics
endpoints, hosts that failed TLS (possible pinning), anything unexpected

## Files
List of the run's files
```

## How to run commands

- One simple command per call where you can. Avoid `cd ... &&` chains: use
  full paths instead.
- Read files with the Read tool, not `cat`. Write `summary.md` and other
  files with the Write tool (or `write_summary`), not shell heredocs.
- For analysis longer than a short `jq`/`tshark` line, write a Python script
  into the run folder and run it with `python3 <path>`, so it's saved with
  the run.

## Rules

- Never run `fastboot`, flash, unlock, wipe or factory-reset anything, and
  never run `phonectl setup-autoboot`. Never reboot into the bootloader or
  recovery.
- Never uninstall or change Magisk, WireGuard, the mitmproxy CA, Magisk
  modules, frida-server, screen-lock settings or accounts on the phones.
- Only clear data or uninstall the app under test.
- Captures can hold credentials and personal data. Keep them on this box. In
  replies and summaries, describe sensitive values ("an auth token in a query
  string") instead of copying them.
- Never leave a capture running or a phone powered on after a run.
- `mitmweb` must not be running during captures (port conflict). If a
  capture says a port is busy, tell the owner.
- Don't commit anything under `captures/`.
