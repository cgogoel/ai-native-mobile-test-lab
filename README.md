# AI-native mobile test lab

Find out which mobile app findings are real, by having an AI model try them on a real phone.

## The problem

Scanners produce long lists of findings, and AI models write attack paths that sound convincing. Neither shows what
happens on a phone. A flagged weakness can sit in code that never runs, or behind a protection that Android, iOS or the
app already has. An attack path needs every weakness on it to be real, **and** each one to lead to the next.

Checking that by hand takes an analyst, a phone, a proxy and a crafted input for every single step. So teams end up
fixing things that don't matter, or missing the few that do.

This lab does those checks live. A small always-on Linux box runs real phones, and a model works through the findings:
it uses the app, changes network replies, tries the app from outside and reads what happened. The lab decides each
outcome from what it recorded, not from what the model says.

```mermaid
flowchart LR
  A[Scanner output<br/>or the app itself] --> B[Attack paths<br/>written by a model, or imported]
  A --> C[Findings]
  B --> D[Live tests<br/>on a real phone]
  C --> D
  D --> E[Verdicts<br/>with evidence]
  E --> F[Which paths<br/>really work]
```

It works with Claude, with a local model in LM Studio, Ollama or bot.dev, and with any other MCP client.

## What it does

| | |
|---|---|
| **[Validate attack paths](#attack-paths)** | Import a report or have a model write one, test every weakness and every step between them, and see which paths hold from start to finish |
| **[Validate findings](#finding-validation)** | Bring a scanner's report, choose what to test, and get an outcome with evidence for each finding |
| **[Change network replies](#how-a-path-is-validated)** | The model picks a reply to change on its way to the phone, such as a page, a value or a code update |
| **[Try the app from outside](#how-a-path-is-validated)** | A probe app shows what any other app on the phone could reach |
| **Watch the app run** | See the cryptography, web pages, files and downloaded code an app uses (rooted Android) |
| **Record traffic** | Decrypted HTTPS, HAR and PCAP, with the app's screen and logs |
| **[Compare models and scanners](docs/studies.md)** | Run the same task over several models and inputs, and measure what each finds, misses, makes up and costs |

**[Download Test Lab for Mac](https://github.com/cgogoel/ai-native-mobile-test-lab/releases/latest)**. It updates itself from then on.

The [Mac app](docs/mac-app.md), Test Lab, does all of this without a terminal. It also sets up the box, shows its health and
phones, keeps it up to date, and keeps your results and [skills](docs/mac-app.md#skills). The box works without it, from any MCP client.

## Attack paths

An attack path runs from an outside position, such as someone on the network or another app on the phone, to something
worth having. The **Attack Paths** page tests it piece by piece:

1. **Get the paths.** Import a report (JSON or Markdown), or press **Generate…** and have a model write one from
   scanner files (SARIF, MobSF, HAR, PCAP, SBOM, CSV), an app file, or both. Weaknesses whose evidence isn't in what the
   model was given are named, because models make things up.
2. **Choose what to test.** **Test All Pieces** takes the whole report, **Test This Path** one path. Every weakness and
   every hand-off between two weaknesses becomes a check of its own.
3. **Run it.** Pick the phone, and whether you or a model uses it. You can add instructions of your own.
4. **Read the graph.** Each piece gets its outcome, reason and evidence files. A thick red line is a path that works from
   start to finish. Green shows where a path stops.

**Use a Past Test** checks pieces against a recording you already have, without the phone. More in
[docs/attack-paths.md](docs/attack-paths.md).

## How a path is validated

A model decides what to try, and adjusts when something doesn't work. The kinds of test are fixed in the lab's code,
and use harmless markers instead of attack code.

```mermaid
flowchart LR
  M[Model<br/>picks the next try]
  M --> N[Change a<br/>network reply] --> R
  M --> P[Probe app,<br/>from outside] --> R
  M --> F[Decoy file or<br/>test document] --> R
  M --> W[Watch the<br/>app run] --> R
  R[Recording<br/>traffic, logs,<br/>loaded code] --> V[Verdict<br/>set by fixed rules]
  R -. what happened .-> M
```

| Step | What happens | What it shows |
|---|---|---|
| **Probe app** (Android) | A small separate app with no special permissions opens the app's screens and links, connects to its services, and reads what it shares | If the probe can reach it, any app on the phone can |
| **Redirect test** (Android) | The probe hands an open screen something that points back at the probe | The app opens whatever another app chooses |
| **Changed reply** | The box changes one value, page or message on its way to the phone | The app trusts that reply |
| **Changed code update** | A file the app downloads is served with other bytes but **the same code**, and the reply's hash is updated to match. The box then reads what the app is running (rooted Android) | The app runs an update without checking who made it |
| **Test page** | A page the box answers for lists the app functions it can see, and calls none | Pages from elsewhere reach the app's own functions |
| **Test document** (Android) | The probe hands over a document with a small script that reports that it ran | A viewer runs scripts from another app's file |
| **Decoy file** (rooted Android) | A marker file is put in the app's private storage, and crafted input is aimed at it | Private files can be read, without reading a real one |
| **Watching** (rooted Android) | Risky calls are noted while the app is used, and whether a marker got there | Outside data reaches a file, query, command or web page |
| **Blocked actions** (rooted Android) | Calls that would reset the phone, send texts, call, install or change settings are noted, then stopped | The app would have done it. Nothing happens |

The lab never changes a request to a server, and never uses a captured key, token or password.

### What the outcomes mean

| | |
|---|---|
| **Validated** | The recording shows it |
| **Partial** | Part of it was shown, but not the flaw itself |
| **Not reproduced** | It was tried, and didn't hold |
| **Inconclusive** | The recording can't settle it, for example because that code never ran |
| **Not tested** | There's no automatic check for it yet. You can decide it yourself, and it's marked as yours |

A path counts as valid only when every weakness and every hand-off on it is validated. The attacker's starting position is assumed.

## Finding validation

Import SARIF, MobSF's JSON, or another tool's JSON or CSV on the **New Test** page, several files at once if you like.

- **Filter first.** By severity, category, CVSS, CWE, compliance standard, or any other field the report has.
- **Matched to checks.** By CWE and wording, by a model, or exactly by your scanner's rule IDs with a [rule list](docs/rule-lists.md).
- **More than 20 kinds of check.** Among them unencrypted traffic, certificate pinning, exposed components, links, stored
  data, logs, hard-coded secrets, cryptography, web pages and downloaded code. [What each one can and can't show](docs/mac-app.md#checks).

## Something to try it on

[reference-apps](reference-apps/README.md) has **Marlpost**, an invented parcel app for Android and iPhone, with its own servers and
weaknesses built in on purpose. Each app has four goals and several routes to each. Exactly one route per goal works, and the rest look right but
stop somewhere. The cases follow OWASP MASWE and NIAP.

In one recorded run on the Android app, Claude worked through a report of 34 checks in 8 minutes, start to finish, with
nobody at the phone. It proved two of the four goals from end to end. That report was written from the app's answer
key, so it shows how the lab works, not how well a model finds paths.

## How it fits together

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

An agent can power phones on, reset and launch apps, tap through screens on Android and iPhone, record every request
the phone makes, and write up what it found.

### What a run looks like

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
  altered.jsonl   what the lab changed, if anything
  loaded/         the code files the app was running (rooted Android)
  summary.md      the agent's write-up
```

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
| `mcp/permit.py` | Builds a probe app that holds one permission, to test what that permission protects |
| `mcp/shield.py` | Stops requests that would change something on a server |
| `mcp/owners.py` | Notes which app each of an Android phone's connections belongs to |
| `mcp/trace-ios.js` | Watches an iPhone app that's signed for development |
| `mcp/passthrough.py` | Lets connections that refuse the lab's certificate through unread, so the app keeps working |
| `mcp/splits.py` | Installs a split Android app, with the parts that phone needs |
| `mcp/appfacts.py`, `appcode.py`, `handoffs.py`, `observe.py`, `alter.py`, `trace.js` | Reading an app's files and code, working out hand-offs from a recording, finding private data, changing replies, and watching an app run |
| `probe/`, `scripts/build-probe` | The Android probe app, built on the box from source. See [docs/mac-app.md](docs/mac-app.md#the-probe-app) |
| `scripts/build-android-tcpdump.sh` | Static arm64 tcpdump for rooted Android |
| `lab/` | The agents' workspace template: `CLAUDE.md`, permissions, MCP config, phone configs |
| `system/` | udev rules, systemd units, AppArmor fix |
| `mac-app/` | Test Lab, the Mac app: set up and update the box, validate findings and attack paths, have models write paths, and run studies. See [docs/mac-app.md](docs/mac-app.md), and [docs/studies.md](docs/studies.md) for comparing models and scanners |
| `client/` | Mac side: `phone-screen` (scrcpy over SSH), `wda-resign` (renews WebDriverAgent's signing), LM Studio MCP config |
| `reference-apps/` | Marlpost for Android and iPhone, and its servers. See [reference-apps/README.md](reference-apps/README.md) |
| `docs/` | Attack paths, rule lists, studies, phone setup, Mac setup, troubleshooting, and the protocol for driving `lab-setup` from an app |

### lab-mcp tools

| For | Tools |
|---|---|
| Phones | `list_phones`, `start_phone`, `stop_phone`, `check_phone` (finds and fixes settings that interrupt tests), `start_wda`, `start_frida` |
| Captures | `start_capture`, `stop_capture`, `capture_status`, `run_traffic_test` (a whole test in one call, which local models handle far more reliably than long tool chains) |
| Apps | `list_apps`, `launch_app`, `stop_app`, `reset_app`, `reset_safari`, `ensure_app`, `uninstall_app`, `open_url` |
| The screen | `screenshot`, `ui_tree`, `screenshot_marked` + `tap_element` (numbered boxes, so a model picks a number instead of coordinates), `tap`, `tap_text`, `type_text`, `press_key`, `swipe`, `dismiss_dialogs` (declines permission prompts), `wait` |
| Pages in Chrome (Android) | `web_page`, `web_links`, `web_click` |
| Trying the app from outside (Android) | `probe_info`, `probe_app`, `probe_permission`, `probe_redirect`, `probe_document` |
| Apps that refuse the certificate | `pass_through` |
| Changing replies and planting markers | `alter_replies`, `test_page`, `plant_file`, `plant_entries` |
| Watching the app (rooted Android) | `start_trace`, `loaded_code` |
| Reading the app | `app_facts` (what the installed app declares), and for an app file `app_file_overview`, `app_file_code`, `app_file_search`, `app_file_read` |
| Results | `list_runs`, `analyse_run` (all of it, or one part: `altered`, `hosts` or `trace`), `read_run_file`, `write_summary` |

## Safety model

- Agents run as an unprivileged `claude` user. Its only sudo rights are
  `uhubctl` (USB port power) and the access point's `lab-ap-ctl` helper.
- lab-mcp has **no "run a command" tool**. Its rules are code, not prompts,
  so they hold for any model: only http(s) URLs, phone names from the config,
  file access limited to the captures folder, no resetting lab tooling or
  system apps, and captures and phones always stopped at the end of a test.
- Tests use harmless markers, not working attack code. The kinds of changed reply and probe are fixed, and a model
  can't add one. A run in which something was changed is marked, with a list of every change.
- Before a test of anything dangerous, the box proves on that phone that such calls are really stopped, and refuses to
  start the test if they aren't. Use a test phone with no SIM. [How that works](docs/mac-app.md#calls-that-are-stopped).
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
- **Validation goes furthest on a rooted Android phone.** The probe app and changed replies work on any Android phone whose
  traffic can be read. Reading which code an app runs, decoy files and watching need root. On an iPhone, traffic and links can be
  tested, and a build of your own that's signed for development can be watched while it runs.
- **Some hand-offs have no automatic check yet.** They stay "not tested" until a person decides.
- **Captures are device-wide.** On Android the analysis says which app opened each connection. On an iPhone it can only go by host name.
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

- Automatic checks for the hand-offs that don't have one yet
- `--json` output for phonectl/capturectl
- Per-app traffic attribution on rooted Android

## License

MIT. See [LICENSE](LICENSE).
