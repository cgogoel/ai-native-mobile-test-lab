# AI-native mobile test lab

Turn a small always-on Linux box into a mobile app test lab that AI agents
can drive: Claude Code (from your phone or browser via Remote Control), a
local model in LM Studio, or any other MCP client.

Plug in Android phones and an iPhone, and an agent can power them on,
reset and launch apps, tap through screens on both platforms, record every request the phone
makes (decrypted HTTPS, HAR, and an on-phone PCAP), and write up what it
found.

```
  Claude (phone/web) ──Remote Control──┐
  LM Studio / MCP client ──SSH or HTTP─┤
                                       ▼
                    ┌────────── test box (Ubuntu) ──────────┐
                    │ lab-mcp  (tools + safety rules)       │
                    │ phonectl · capturectl · adb · frida   │
                    │ pymobiledevice3 · mitmproxy · tshark  │
                    └───────┬───────────────────┬───────────┘
                         USB│                   │lab Wi-Fi AP or WireGuard
                    Android phones, iPhone ─────┘ → mitmproxy → internet
```

## What a run looks like

> Use the lab tools to run a traffic test on the pixel: app
> com.android.chrome, reset it first. Open example.com, then wikipedia.org,
> take a screenshot, then analyse the run and write the summary.

The agent calls `run_traffic_test`, which starts the phone, clears the app,
starts the capture, taps through the app's first-run screens (recorded, so
pre-consent traffic shows up), runs the steps, then always stops the
capture and the phone. Each run gets a folder:

```
~/lab/captures/20261221-123155-pixel-chrome-mcp/
  traffic.har     decrypted HTTP(S)
  flows.mitm      full mitmproxy flows
  device.pcap     the phone's packets (on the box's Wi-Fi AP, or on the phone)
  sslkeys.log     TLS keys to decrypt device.pcap in Wireshark
  steps.json      what was done and when
  screens/        screenshots
  device.log      the phone's own log (Android logcat, iPhone system log)
  app.log         just the app's part of it (Android)
  screen.mp4      video of the screen, if asked for
  probe/          what the probe app could reach (Android)
  facts/          what the installed app declares
  permissions.json  permissions the app used or was refused (Android)
  summary.md      the agent's write-up
```

Want something to test? [reference-apps](reference-apps/README.md) has an Android and an iPhone app with
weaknesses built in on purpose, and servers for them.

## Quick start

You need a small x86_64 or arm64 box, a powered USB hub, and test phones.
[Hardware](#hardware) lists what this lab was built with.

1. Install **Ubuntu Server** (26.04 LTS or 24.04 LTS) with OpenSSH.
2. On the box:
   ```bash
   git clone https://github.com/cgogoel/ai-native-mobile-test-lab.git
   cd ai-native-mobile-test-lab
   bash bootstrap.sh
   lab-setup
   ```
   `bootstrap.sh` asks which extras you want, then installs everything.
   `lab-setup` walks you through what needs a person: signing in to Claude,
   adding each phone, and checking that its HTTPS is decrypted.
3. Set up your Mac ([docs/mac-setup.md](docs/mac-setup.md)).

To update later, press Update on the Mac app's Status page, or run `lab-setup --do update` on the box.

bootstrap.sh is safe to re-run. To skip its menu, pass options (or `--no-menu`): `--lab-user NAME`, `--tailscale`,
`--http` (MCP over HTTP on the Tailscale IP), `--resize-disk`, `--upgrade-tools`, `--wifi-ap`
(isolated access point for the phones; needs a USB Wi-Fi adapter with AP
mode, e.g. ALFA AWUS036ACM).

Rooting a phone (optional) and iPhone taps (WebDriverAgent) aren't in
`lab-setup`; [docs/phone-setup.md](docs/phone-setup.md) covers both, and has the
manual version of every phone step.

## Hardware

This is the setup the lab was built and tested on. Other hardware should work if it meets the last column.

| Part | Used here | What matters |
|---|---|---|
| Box | Dell OptiPlex 3060 Micro, 16 GB, Ubuntu Server 26.04 LTS | Any small x86_64 or arm64 computer that can stay on |
| USB hub | VirtualHere USB3 4-port hub | Powered, and able to switch each port: on uhubctl's [compatible list](https://github.com/mvp/uhubctl#compatible-usb-hubs). Without that, phones are parked instead of turned off |
| Wi-Fi access point | ALFA AWUS036ACM (MT7612U), plugged into the box | A USB adapter with access point mode and a driver in the Linux kernel. Optional: without it, phones are captured over WireGuard |
| Android, rooted | Google Pixel 4a, Android 13 | Root is needed to watch an app run and to read its files |
| Android, not rooted | Motorola Razr+ (2023) | USB debugging |
| iPhone | iPhone SE (2nd generation), iOS 18 | Developer Mode. Taps need WebDriverAgent, which needs a Mac with Xcode |
| Computer | A Mac with Apple silicon | For the Mac app (macOS 14 or later), building WebDriverAgent, and local models. The box works without one |

Each phone has its own port on the hub, so the box can turn one on without the others.

## What's in the box

| Path | What it is |
|---|---|
| `bootstrap.sh` | One-command setup for a clean Ubuntu Server |
| `scripts/lab-setup` | Guided setup for Claude, the access point and phones, in the terminal or driven by a program |
| `mcp/server.py` | **lab-mcp**: the MCP server every agent uses (stdio or HTTP) |
| `scripts/phonectl` | Power phones on/off (hard via uhubctl, or soft "park"), screenshots, Frida |
| `scripts/capturectl` | Per-phone capture runs: mitmproxy + PCAP, in access-point or WireGuard mode |
| `scripts/setup-wifi-ap.sh`, `scripts/lab-ap-ctl` | Isolated Wi-Fi access point for the phones, and the root helper captures use |
| `mcp/appfacts.py`, `appcode.py`, `handoffs.py`, `observe.py`, `alter.py`, `trace.js` | Reading an app's files and code, working out hand-offs from a recording, finding private data, changing replies, and watching an app run |
| `probe/`, `scripts/build-probe` | The Android probe app, built on the box from source. See [docs/mac-app.md](docs/mac-app.md#the-probe-app) |
| `scripts/build-android-tcpdump.sh` | Static arm64 tcpdump for rooted Android |
| `lab/` | The agents' workspace template: `CLAUDE.md`, permissions, MCP config, phone configs |
| `system/` | udev rules, systemd units, AppArmor fix |
| `mac-app/` | Mac app (early version): set up the box, run captures, check scanner findings, and have models write attack paths. See [docs/mac-app.md](docs/mac-app.md), and [docs/studies.md](docs/studies.md) for comparing models and scanners |
| `client/` | Mac side: `phone-screen` (scrcpy over SSH), `wda-resign` (renews WebDriverAgent's signing), LM Studio MCP config |
| `docs/` | Phone setup, Mac setup, troubleshooting, and the protocol for driving `lab-setup` from an app |

### lab-mcp tools

`list_phones`, `start_phone`, `stop_phone`, `start_frida`, `start_capture`,
`stop_capture`, `capture_status`, `launch_app`, `stop_app`, `reset_app`,
`list_apps`, `open_url`, `screenshot` (returned as an image),
`ui_tree`, `screenshot_marked` + `tap_element` (numbered boxes on the
screenshot, so a model navigates by number, not coordinates), `tap`,
`tap_text`, `type_text`, `press_key`, `swipe`,
`dismiss_dialogs` (declines permission prompts), `start_wda`, `reset_safari`,
`web_page`, `web_links`, `web_click` (read and follow links on the page open in Chrome on
Android, without needing to see the screen), `wait`, `list_runs`, `analyse_run` (all of it, or one part: `altered`, `hosts` or `trace`; hosts with the pages that referred them; client- vs
server-side TLS failures), `read_run_file`,
`write_summary`, `check_phone` (finds and fixes settings that interrupt tests, like the screen timeout), `probe_info` + `probe_app` (Android: what other apps can reach in the app
under test, tried from an app with no permissions), `probe_redirect` (Android: does the app open whatever another app hands it),
`app_facts` (what the installed app declares, read from its own files), `app_file_overview`, `app_file_code`, `app_file_search` and `app_file_read` (the same for an app file
that isn't installed, with its Android code), and `run_traffic_test` (a whole test in one call, which
local models handle far more reliably than long tool chains).

## Safety model

- Agents run as an unprivileged `claude` user. Its only sudo rights are
  `uhubctl` (USB port power) and the access point's `lab-ap-ctl` helper.
- lab-mcp has **no "run a command" tool**. Its rules are code, not prompts,
  so they hold for any model: only http(s) URLs, phone names from the config,
  file access limited to the captures folder, no resetting lab tooling or
  system apps, and captures and phones always stopped at the end of a test.
- lab-mcp and the iOS tunnel service are installed root-owned, so the agents
  that use them can't edit them.
- Claude Code's permissions (`lab/.claude/settings.json`) block `fastboot`
  and `sudo`. Allowing all of `adb` is a deliberate trade-off for exploration;
  remove it if you'd rather approve those commands.
- Nothing listens on the network except SSH, the WireGuard capture ports
  (LAN only), and optionally lab-mcp HTTP (Tailscale only, bearer token).
- Phones on the lab access point reach the internet but not your home
  network or each other. Captures use a root helper that the lab user can
  only run with validated arguments.
- Captures contain whatever the phones send, including credentials. They
  stay on the box; `CLAUDE.md` tells agents to describe sensitive values
  rather than copy them.

## Limits

- **iPhone:** taps and typing need WebDriverAgent, built and signed once on a
  Mac (re-signed every 7 days with a free Apple ID, yearly with a paid one)
  and the phone in access-point mode. Without it the agent asks you to tap.
  iOS can't clear an app's data without reinstalling it (Safari can be reset
  through Settings with `reset_safari`). On a stock iPhone,
  apps that pin certificates stay encrypted.
- **Stock Android:** most apps ignore user-installed CAs, so their HTTPS
  stays encrypted (the PCAP is still complete in access-point mode). Root one
  phone for full visibility.
- **Captures are device-wide:** background OS traffic is reported separately
  but not attributed per app.
- **Hard power-off** needs a USB hub that uhubctl can switch
  ([compatible list](https://github.com/mvp/uhubctl)); otherwise phones are
  parked. `lab-setup --do power <name>` finds the port and proves the phone comes
  back. An iPhone doesn't need a jailbreak for this, but it can't have a passcode.
- Local models handle `run_traffic_test` well; open-ended investigation
  (reading unfamiliar UIs, writing Frida hooks) works best with Claude.

## Responsible use

Test apps you own or are authorized to assess, on devices you control.
Intercepting traffic from others' devices or accounts may be illegal where
you are.

## Roadmap

- Mac companion app (manage the box and phones, start and watch tests)
- `--json` output for phonectl/capturectl
- Per-app traffic attribution on rooted Android

## License

MIT. See [LICENSE](LICENSE).
