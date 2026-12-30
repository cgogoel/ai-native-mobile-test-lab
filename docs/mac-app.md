# Mac app

Test Lab is a Mac app for setting up a box, running tests on its phones, and checking
whether a scanner's findings about your app are real.

The logic is covered by tests against a simulated box. Tests with real phones are newer, so expect rough edges.

## Install it

macOS 14 or later. Download `Test-Lab.zip` from the
[latest release](https://github.com/cgogoel/ai-native-mobile-test-lab/releases/latest), open it, and move Test Lab to
Applications. If macOS says it can't check the app, open **System Settings > Privacy & Security** and choose **Open Anyway**.

Or build it yourself, with Xcode installed. This puts it in Applications too:

```bash
bash mac-app/make-app.sh --install
```

### Updating it

Test Lab looks for a new release once a day and says so in the sidebar. **Update and Restart** installs it, and your settings,
runs and skills stay. **Test Lab > Check for Updates…** looks right away.

An update is only installed if it's signed with the key that belongs to the copy you have. It's downloaded from this repo's
releases, and nothing about you is sent. macOS may ask again whether Test Lab can use its saved passwords and your local network.

To look around without a box, choose **Try with a Simulated Box**. When macOS asks,
allow access to your local network, or the app can't reach the box.

## Set up a box

On **Status**, enter the box's address and your user name on it. The app works out
where it is:

- **No key yet:** it offers to set up this Mac's SSH key in Terminal.
- **Only Ubuntu:** it runs the installer in Terminal.
- **Installed:** Check Setup lists what's done and what's left, and each step runs in
  the app. Nothing already done is repeated.

Your password on the box is kept in memory, or in the keychain if you choose to save it.
The app uses your account for setup and the lab account, which has no sudo, for tests.

## Keep the box up to date

The box card on the Status page says whether the box has the latest version from GitHub. It checks when you
connect, and then once an hour. Press Update to install the new version: you see what's new first, and the
installer's output while it runs. When it's done, the app reconnects by itself, so tests use the new software.

- You can't update while a test is running or a phone is capturing.
- Phones, captures, sign-ins and settings are kept. Changes you made to the repo's copy on the box are set
  aside in git, not lost, and an agent instruction file you've edited is left alone.
- Closing the app doesn't stop an update that has started.
- This updates the box only. The app [updates itself](#updating-it).

On the box itself, `lab-setup --version` shows the same check and `lab-setup --do update` the same update.

## Run a test

Before each test the app checks the phone settings that interrupt one: screen timeout,
screen lock, battery saver, airplane mode, Wi-Fi and mobile data. On Android it fixes what
it can and says what it changed. **Phone Settings** in a phone's Actions menu shows the
current values, and the steps for anything you have to change by hand. That's everything
on an iPhone, including Auto-Lock, which the box can't read.

For a test a model runs, you can type what it should do, choose a [skill](#skills), or both.

**Traffic capture** records what an app sends while you, or a model, use the phone.

**Finding validation** starts from a scanner's report. SARIF and MobSF's JSON are read
exactly. For another tool's JSON or CSV, the app looks for a list of issues and works out
which columns hold the title, severity and so on, so check the result.

1. Import the report, or drop it on the page. Before anything is added you can filter it by
   the fields it has, such as severity, category, exploitable, confidence, CVSS, CWE, country
   and the compliance standards it lists. Only what the filters leave and you've ticked is
   added. To bring in more later, import the same file again.
2. The app matches issue types to checks by CWE and wording. A model can sort the rest,
   but only into the checks below. It gets one entry per issue type, not one per finding.
   For exact matching by your scanner's own rule IDs, load a [rule list](rule-lists.md).
   Its output shows in a separate window with a Stop button. Stopping keeps what's done.
3. The same filters work on the findings you added. Turn everything they show on or off at
   once.
4. The app is used under capture, and each finding gets an outcome with its evidence:
   validated, partial, not reproduced, inconclusive, or not tested. **Partial** means part of
   it was shown but not the flaw itself: another app can open the screen a path finding is in,
   or the app uses plain HTTP with that host but not that address.

Checks that need an open screen run twice when the first try shows nothing: once at the start,
and again after the app has been used, because many apps do little until their welcome screens
are done.

The app decides outcomes from the capture, not from what the model says. Finding nothing
is "inconclusive" when the traffic in question never happened.

Tests carry on in the background on **Running Tests**, one per phone at a time.

In **Results**, **Run Again** repeats a test with the same phone, prompt, findings and options.
**Uninstall the app afterwards** removes the app and its data once the files are saved. On Android
the box first keeps a copy of the app in `~/lab/apps` (not its data) and puts it back when it's
needed. An iPhone app has to be installed again by hand. The box also copies an Android app there
to read its settings, and keeps the last ten .ipa files you installed.

Runs are kept in `~/Library/Application Support/TestLab/Runs`, one folder each, with the
capture files, scanner reports, summary and the full session.


### Split apps

Many Android apps come as several APKs: a base, and parts for one processor, screen density, language or feature.
**Install File…** takes them in two ways:

- One `.xapk`, `.apks` or `.apkm` file
- All the app's `.apk` files, chosen together

The box asks the phone what it is, and installs the base, the part for its processor, the closest screen density, and
all languages and features. If a file holds builds for several Android versions, it picks the newest one the phone can use.
What a part is for comes from its manifest, not its file name.

- Expansion files (`.obb`) in an `.xapk` are copied too. The copy the box keeps for **Uninstall the app afterwards** doesn't
  include them, so for such an app, install the file again instead.
- The parts have to be complete and signed by the same maker, or Android refuses them.
- Old `.apkm` files are encrypted and can't be read.

## Skills

The **Skills** page keeps instructions you use again and again. Import a `SKILL.md`, a skill folder, or a `.skill`
or `.zip` file, or write one there. Choose whether it's offered for tests, for [attack paths](attack-paths.md#have-a-model-write-them), or both.

- Text files in the folder go to the model with it. Programs don't: the model has the lab's tools and nothing
  that runs scripts. The page lists what's left out.
- A skill can't lift the lab's limits: those are in the lab software, and in instructions that come first.
- Importing one with the same name replaces it.
- Skills are kept on your Mac, in `~/Library/Application Support/TestLab/Skills`, not in this repo or on the box.

## Models

**Claude** runs on the box. You can choose a different Claude model for traffic captures, finding validation, sorting
findings, writing attack paths and test summaries, where you start each one or all together under **Models…** on the
Status page:

- Opus, Sonnet, Haiku and Fable mean the newest of each that the box's Claude Code knows. To stay on one version,
  add its full name there.
- Mythos is limited to organizations Anthropic has verified. Fable can use paid usage credits.
- **Try Them** asks each chosen model a short question, to see whether the account on the box may use it.
- A test says which model answered. Claude's safeguards can hand a request to another model, and the output says so.
- Run Again uses the model the test used the first time.
- Every test and generated report says what it took: time, tokens read and written, list price and tool calls.

No model gets anything from earlier work. Claude Code runs without its memory, `CLAUDE.md` files, settings, hooks,
skills or saved sessions. To compare models, see [Studies](studies.md).

Any server that speaks the OpenAI chat format, such as LM Studio or Ollama, can be added
on the Status page. The app passes its tool calls to the box.

**bot.dev** serves a model picked for your Mac's memory ([bot.dev/local](https://bot.dev/local)). Once its `botdev`
command is installed, the app can load and unload it:

- **Load Model…** shows what `botdev run` would do, including any download, before you press Load.
- **Unload** stops it and frees the memory. It's also unloaded when you quit the app.
- A model you started in a Terminal window works too, but has to be stopped there with Control-C.
- After loading, the app asks the model for one harmless tool call. If it doesn't make it, it may not be able to
  use a phone.
- To use another port, change the address under **Edit…**.

## Limits it keeps

- **It only observes.** Each check is a fixed procedure that shows whether a weakness is
  there. Nothing captured (keys, tokens, passwords) is ever used against a server.
- **A model can't write or run exploit code.** It gets the lab's phone tools and nothing
  else: no shell, files or web access, and it can't start or stop a capture. It can repeat
  a check with other parameters. A weakness that no check covers is reported as not
  tested, for a person to look at.
- **Cleanup doesn't depend on the model.** The app starts and stops the capture itself.

The rule against using what's captured is an instruction to the model plus the lack of
any tool made for it. A model that can use a phone can still type into it, so use test
accounts, and watch the run.

## Checks

| Check | Works now | What the box still needs |
|---|---|---|
| Unencrypted traffic | Yes | |
| Missing certificate pinning | Yes. On Android, showing that pinning *works* needs a rooted phone with the lab's certificate in the system store. Without that, apps refuse it anyway, so it comes out inconclusive | |
| Accepts an invalid certificate | Before the real test, starts the app for 40 seconds with a certificate no phone trusts, and lists what still connects | Code that only runs later in the app |
| Exposed component (IPC) | Android. A receiver is only sent something when "Change replies and craft input" is on, the app is watched with its dangerous calls stopped, and the box has read the receiver's code and found nothing in it that changes data, contacts a server or can't be followed. Otherwise the result says why not | |
| Deep link handling | Android. Shows that another app can open the link, with a screenshot for a person to judge | |
| Sensitive data in storage | Rooted Android. Says which databases and settings files are plain, and which hold the phone's identifiers or the lab's text | |
| Sensitive data in logs | Android. Looks for the phone's identifiers and the lab's text in what the app logged | |
| App settings | Read from the installed app's own files: plain HTTP allowed, added certificates trusted, old OS versions, permissions, links, file sharing folders, touches while covered, private keys, manifest entries. On an iPhone, its Info.plist and entitlements | iPhone build flags and file searches need the .ipa, so install the app with Test Lab |
| Intent redirect | Android. The probe hands the app's exposed screen an intent that points back at the probe | |
| Hard-coded secret | Finds the value in the installed app's files. It never tries the value, so this is at most "partial" | On an iPhone, the .ipa |
| Weak cryptography in use | By watching the app run: rooted Android, or an iPhone build signed for development | |
| Private data leaving the app | Android. Looks for the phone's own identifiers, location and account name in the traffic, plain or hashed | Data an app encrypts itself |
| Server contacted | Compares the address in the finding with the ones the phone connected to, and on Android says which app it was | |
| Keychain and file protection | iPhone, from the .ipa: which settings the app can use | Which items use them: that needs a jailbroken iPhone |
| Seen while the app runs | Rooted Android. Watches cryptography, web pages, intents, files, databases, commands and code loading, and matches them to the flagged code. A LABTEST marker that gets there shows that outside data does | Native code, other than how it asks for memory |
| Biometric sign-in | Whether a finger or face unlocks a key, or only gives the app a "yes" that can be faked on the phone, and whether a newly added finger works too. Rooted Android, or an iPhone build signed for development | |
| Screens and text fields | Rooted Android: which screens can be captured or show in the app switcher, and which of them ask for something private. Which private-looking fields the keyboard learns from (iPhone too) or autofill gets | Fields built with Compose or in web pages |
| Debuggable build, backup allowed | Android | |
| Readable raw connection | Finds connections that aren't HTTP, and says whether what's sent on them can be read | |
| Addresses from plain HTTP | Finds addresses that arrived unencrypted and that the phone then used, and says when an ordinary lookup gave the same one | |
| Code named by a server's reply | Finds downloaded code, the earlier reply that gave its address, and whether that reply also gave the hash meant to protect it | |
| Runs downloaded code | Rooted Android. Reads which files the app runs as code, restarts it, reads again, and matches them to the downloads | |
| Page script reaching app functions | With "Change replies and craft input" on: a test page lists the functions it can see. On a watched app, every page that gets them is listed by its address, so one that arrives over plain HTTP stands out | |
| Script in an opened document | Android, with "Change replies and craft input" on: the probe hands over a harmless document: a web page, SVG, text, spreadsheet, Word or PDF file | Scripts a PDF viewer would run itself |

The Android checks marked above, and screen recording, need the lab software from
December 22, 2026 or later, and App settings, Intent redirect and Hard-coded secret from December 28. Run `bootstrap.sh` on the box again to get it. The app checks what the
box supports and says so if something's missing.

## Apps that refuse the lab's certificate

An app that pins its certificates won't talk to a server with the lab in between, so it may not load, or show empty
screens. What the lab does about that:

1. The refusal is recorded. It's the evidence for certificate pinning.
2. From the next connection on, that one host is let through encrypted, exactly as the app and the server send it.
   Everything else is still read. A host counts as refusing after one clear refusal, or two silent hang-ups.
3. Test Lab starts the app once more, so it begins with working connections.

A host that was read at any point in the capture is never let through by itself, because something on the phone does
accept the certificate there. You can still choose it.

While a test runs, **Connections** at the top lists what refused, and lets you change it: let one host through, read it
again, or let everything through. That last one answers whether the lab is why an app fails: if it still doesn't work,
the cause is something else. Models have the same choice through `pass_through`.

- What's let through can't be read, changed or checked. The analysis says which hosts those were (`refusals`), and
  from the size of the packets whether the app went on to use them (`worked`).
- When testing with a certificate no phone trusts, nothing is let through, since what refuses it is the question.
- On Android, most apps only accept the lab's certificate if it's in the *system* store of a rooted phone. The phone's
  settings on the Status page say whether it is.
- From a terminal: `CAPTURECTL_PASS=off capturectl start ...` turns this off.

## Stopping changes on servers

**Stop changes on servers** is on for every test unless you turn it off. The box looks at each request before it goes out. One
that would delete, buy, pay, move money, cancel, sign up, change an account or publish something never leaves the box:
the app gets an error instead. What was stopped is noted in the test and listed in the analysis (`blocked`), without its contents.

It goes by the kind of request (`DELETE`), the words in its address (`/checkout`), and the names of GraphQL changes. So it can
miss one with an unusual name, or stop a harmless one. Signing in and loading go on as usual, and so do the phone's own services.

## Whose traffic it is

A capture covers the whole phone. On Android the box also reads the phone's own list of open connections a few times a
second, which says which app each belongs to. A verdict about a host then only counts the app under test: if another app
opened the connection, the result names it and stays inconclusive. A download service, browser or Google Play services can
be acting for the app, so that's worth a look. Very short connections can be missed, and count as unknown.

## Watching an iPhone app

iOS only lets something look inside an app that's **signed for development**, so this is for your own builds. No jailbreak is needed:

1. Export the build with a development certificate (not App Store, TestFlight or ad hoc), and install it with **Install File…**.
2. Turn on Developer Mode on the iPhone.
3. Test it as usual. The box restarts the app with its watching script (`mcp/trace-ios.js`) when a finding needs it.

It sees cryptography, the keychain, files, settings, databases, the clipboard, web pages and the functions they get, links to
other apps, sign-in with a finger or face, and text fields the keyboard learns from. It doesn't stop any calls, so nothing
dangerous is tried there. If iOS refuses, the app is started normally and those findings stay open.

## What watching the app means

`mcp/trace.js` is one fixed script, run with Frida. It lets ordinary calls go on unchanged and writes down the kind of
call, what's weak about it and which class made it, never values or keys. An app that closes when it notices Frida
is started normally instead, and those findings stay open.

For findings about native memory, `mcp/native.js` is added. It only touches the app's own libraries.

The phone's identifiers are read from the phone, compared in memory, and not saved. `private.json` says what kind of
data was found where.

### Calls that are stopped

Some findings say an app could reset the phone, send a text, call, install or remove apps, or change settings. Those
are tested by stopping the call: the script notes that the app went for it, and with what, and returns before Android
does anything. The app sees it fail. If a value the lab planted is in the call, outside data decides what it does.

There are two locks. The script stops the calls in the app, and joins the app's other processes as they appear. Android itself is also set to refuse the
app texts, calls, installs, removals and changes to settings, Wi-Fi, contacts and the call log, in all of its
processes and without Frida. The app's own switches are put back when the capture stops.

If a call that matters can't be stopped, or the app is a device administrator, the box refuses to start that way, and
the model is told not to try anything dangerous.

Before the first such test on a phone, the box checks that stopping works there. The lab's own probe app makes eight of
these calls: a text, a call, a removal, a restart, a setting, a system property, Wi-Fi and the message store. It holds
no permission for any of them, so they'd fail anyway. If one isn't seen being stopped, no dangerous test starts. The
check is repeated when the phone's Android version, Frida or the script changes.

What this doesn't cover: native code, and the first seconds of an app's other processes, for the calls Android has no
switch for. Android refuses ordinary apps most of those by itself. Use a test phone with no
SIM and nothing on it you'd miss.

### Made-up personal data

For findings about contacts, calls or text messages, the box adds one of each to the rooted phone, with numbers kept
for fiction (202-555-01xx), lets the app read them, and looks for them in its traffic, log and files. They're removed,
and the permissions taken back, when the capture stops.

## Attack paths

The Attack Paths page takes an attack path report and tests whether each path really works. See
[attack-paths.md](attack-paths.md).

## The probe app

IPC checks run from **Test Lab Probe**, a small Android app with no special permissions, so
what it can reach, any app can. The box builds it from [`probe/`](../probe) and installs it
the first time it's needed. adb's own shell has extra rights, so it wouldn't prove anything.

What it can do is fixed: list what an app exposes, open a screen or link, connect to a
service, send a broadcast, read from a content provider, and hand a screen an intent that points
at the probe's own landing screen. If that screen opens, the app started something another app
chose. The intent can't point anywhere else. What varies is passed in each
time: the component, action, address and up to 10 simple values. So most follow-up tests need no
change to the app. A new kind of test is a new operation in `Probe.java`, for a person to
review, then `bootstrap.sh` again.

- It never inserts, updates or deletes, and it has no network permission.
- lab-mcp only points it at the app the current run is about.
- What comes back is saved in the run's `probe` folder. The model is told what was reached,
  such as column names and row counts, not the values.
- "Validated" means the component can be reached. It doesn't say how serious that is.

### Behind a permission

Some exposed components ask for a permission. Whether that keeps other apps out depends on how the permission was defined, so
the box tries it: first from the probe app, which has no permissions, then from a second one built to ask for exactly that permission.

| How it's defined | What happens |
|---|---|
| `normal` | Android gives it to any app that asks. If the second try gets in, the permission keeps nobody out |
| `dangerous` | The box allows it, as a person would by tapping Allow. That condition is part of the result |
| By nothing on the phone, often a typo or an app that isn't installed | The second probe defines it itself, as any app could |
| `signature` | Only apps from the same developer or the system can hold it. Nothing is tried, and it counts as working |

- Only permissions defined by apps are tried, never Android's or Google's own.
- Content providers are only read. A receiver still gets nothing unless its code was read and found harmless.
- The second probe is removed right after each try. If it stayed, Android could refuse to install the app that really defines the permission.

## Other gaps on the box

| Feature | Today | Needed |
|---|---|---|
| Smooth live view | About one picture a second | A scrcpy stream for Android, WebDriverAgent's video stream for iPhone |
| Installing from a file | An APK, a [split app](#split-apps), or an IPA signed for that iPhone | App bundles (`.aab`): export APKs from one first |
| Installing from a store | Opens the page; you tap Install | No dependable automatic way. The phone needs a store account. App Store files are encrypted, so findings about code need your own build |
| Telling an app's traffic from the phone's | On Android, by the app that opened each connection. On an iPhone, by host name | iOS doesn't say which app a connection belongs to |
| Mac asleep, or app closed, during a run | The app keeps the Mac from idling to sleep, and with a local model a dropped connection is picked up again. Closing the lid or the app leaves the capture running until stopped | A job runner on the box that finishes the run, and a time limit |
| Two clients on one phone | A second capture is refused | One lock per phone for the whole run |
| Blocking changes to servers | [Stopped at the box](#stopping-changes-on-servers), by the kind of request and its address | Connections that are let through unread can't be looked at |

## Code

`mac-app/Sources/LabKit` has all the logic and builds on Linux too. `TestLab` is the
SwiftUI layer.

```bash
cd mac-app && swift test
```

### Publishing a release

A version tag builds the app on GitHub, tests it, and publishes it (`.github/workflows/release.yml`).

1. Once: run `bash mac-app/new-update-key.sh` on a Mac and commit `mac-app/update-key.pub`. The private half becomes the
   repository secret `TL_UPDATE_KEY`. If it's ever lost, everyone has to install the next version by hand.
2. Put the new number in `mac-app/VERSION`, write what's new in `docs/releases/<version>.md`, commit and push.
3. `git tag v1.2.3 && git push origin v1.2.3`

With an Apple Developer account, add the secrets `APPLE_CERTIFICATE` (a Developer ID Application certificate as a .p12, in
base64), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD`. The app is then notarized, and
macOS opens it without a warning.

The app needs no extra service on the box: setup is
[`lab-setup` in JSON mode](setup-protocol.md), tests are `lab-mcp`, and both run over SSH.
