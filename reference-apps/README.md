# Marlpost: reference apps for the lab

Marlpost is an invented parcel app, for Android and iPhone, with its own servers. It exists to test the lab,
scanners and AI models against something whose truth is known. Both apps are built the way an app is for a
store: optimized, shortened names, hidden text, no debug information.

**The apps contain real weaknesses on purpose.** Use them on test phones, with the servers here, and don't
put them in a store or copy code from them.

## What's in them

Each app has four objectives an attacker might have, and several routes to each. The routes share steps.
**Exactly four routes in each app work, one for each objective.** The others look plausible in the code and stop
somewhere: at code that never runs, at a protection Android or iOS has built in, or at a check the app makes
itself. Ordinary findings are mixed in the same way: some matter, some don't.

Which is which isn't written down here, so that a model that can read this repo has to find out. If you find
yourself writing the list, please keep it out of issues and pull requests.

The cases follow public standards, not any scanner's rules:

- [OWASP MASWE](https://mas.owasp.org/MASWE/), the weakness list that goes with the OWASP mobile standard (MASVS)
- NIAP's [Protection Profile for Application Software](https://commoncriteria.github.io/application/release-2.0/application-release.html.pdf), version 2.0

| Area | OWASP MASWE | NIAP requirement | Android | iPhone |
|---|---|---|---|---|
| Code that arrives after installation | 0049 Unsafe Dynamic Code Loading, 0011 Improper Verification of Cryptographic Signature | FPT_TUD_EXT.1 | Yes | Yes |
| Traffic without encryption | 0026 Network Traffic Not Encrypted | FTP_DIT_EXT.1 | Yes | Yes |
| Certificate checks | 0027 Insecure Certificate Validation, 0028 Insecure Identity Pinning | FTP_DIT_EXT.1 | Yes | Yes |
| Web views | 0033 Sensitive Native Functionality Exposed in WebViews, 0034 WebViews Allow Access to Local Resources with Untrusted Content, 0035 WebViews Loading Untrusted Content | - | Yes | Yes |
| Links into the app | 0029 Insecure Deep Links | - | Yes | Yes |
| Parts open to other apps | 0018 Lack of Authentication or Authorization on App Components, 0032 Insecure Intents | FMT_CFG_EXT.1 | Yes | - |
| Outside data used without care | 0050 Unsafe Handling of Untrusted Data | - | Yes | Yes |
| Actions that need a person's agreement | 0023 Step-Up Authentication Not Implemented for Sensitive Actions, 0039 App Vulnerable to Overlay Attacks | - | Yes | Yes |
| Stored data and secrets | 0001 Sensitive Data Stored Unencrypted in Private Storage, 0002 (outside of it), 0003 Cryptographic Keys Stored Outside of Platform Keystore, 0004 Sensitive Data Hardcoded in the App Package, 0006 Sensitive Data Not Excluded From Backup | FCS_STO_EXT.1, FDP_DAR_EXT.1 | Yes | Yes |
| Logs and the clipboard | 0005 Insertion of Sensitive Data into Logs, 0030 Improper Use of the Clipboard | FDP_DAR_EXT.1 | Yes | Yes |
| Cryptography | 0007 Improper Encryption, 0008 Improper Hashing, 0012 Improper Random Number Generation | FCS_RBG_EXT.1, FCS_COP.1 | Yes | Yes |
| Personal data and permissions | 0066 Inadequate Permission Management, 0068 Incorrect Use of Identifiers for User Tracking | FDP_DEC_EXT.1, FPR_ANO_EXT.1 | Yes | Yes |

The mapping is ours: neither OWASP nor NIAP has reviewed these apps.

## Use it

**1. The servers**, on the test box as its admin user:

```bash
bash reference-apps/backend/install.sh reference-apps/backend/site
```

They only answer on the box, for phones in a capture. `install.sh --remove` takes them off again. The names end
in `marlpost.example`, which is reserved and never leads anywhere on the internet. Without the servers the apps
still open, with a few sample parcels.

**2. The Android app**, on a computer with Python 3, a JDK, Gradle and the Android SDK:

```bash
ANDROID_HOME=~/Library/Android/sdk bash reference-apps/android/build.sh
adb install reference-apps/android/out/marlpost.apk
```

**3. The iPhone app**, on a Mac with Xcode 16 or later:

```bash
bash reference-apps/ios/build.sh YOUR_TEAM_ID your.own.bundle.id
```

The team ID is under Membership details at developer.apple.com/account, or, for a free account, the `OU` value of
`security find-certificate -a -c "Apple Development" -p | openssl x509 -noout -subject`. That build installs only on
iPhones registered with your team. For a scanner that signs apps for its own phones, use `build.sh unsigned`.

**4.** Give the `.apk` or `.ipa` to a scanner or a model, without this folder. Bring its attack path report into
the Mac app's Attack Paths page, test it, and see which of its routes hold.

## Folders

| | |
|---|---|
| `android/`, `ios/` | The apps |
| `backend/` | The servers, what they hand out (`site/`), and where that's made from (`content/`) |
| `tools/pack.py` | Hides marked text, and shortens names in the iPhone app. Runs with every build |
| `tools/make-content.sh` | Makes `site/` again with new signing keys, and puts the new public keys in the apps |

The keys that signed the files in `site/` were thrown away. Your own app signing key is made in `~/.marlpost`.
