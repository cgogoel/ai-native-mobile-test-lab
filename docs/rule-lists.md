# Rule lists

Test Lab normally matches a finding to a check by its CWE and wording. Words can mislead, so if
your scanner gives each kind of issue a fixed rule ID, a **rule list** settles it: a small file
that says which check each rule gets.

On the findings page, choose **Rules > Load Rule List…**. The list is copied to
`~/Library/Application Support/TestLab/rules.json` and used for every report from then on, for
findings already on the page, and when you run an old test again. It never leaves the Mac. **Rules
> Remove** goes back to matching by words.

A scanner's rule catalog may not be yours to publish. Keep your list out of this repo
(`*-rules.json` is ignored by git).

```json
{
  "name": "My scanner",
  "rules": [
    { "rule": "android/cleartext-setting", "check": "appFact", "fact": "cleartextAllowed" },
    { "rule": "android/min-os",            "check": "appFact", "fact": "oldOS", "limit": 31 },
    { "rule": "android/intent-redirect",   "check": "intentRedirect" },
    { "rule": "info/uses-camera",          "check": "none" },
    { "rule": "shared/logging", "tool": "engine-a", "check": "logs" }
  ]
}
```

| Field | Meaning |
|---|---|
| `rule` | The rule's ID, exactly as the report spells it |
| `tool` | Only for this tool's findings. Leave it out if the ID is enough |
| `check` | One of the names below, or `none` if there's nothing to test. A name this version doesn't know shows as "Not built yet" |
| `fact` | With `appFact`: which one |
| `watch` | With `trace`: the call to look for, such as `cipher:ecb`, `sql` or `file:external`. Newer ones are `screen:not_secure`, `screen:recents`, `field:learned`, `field:autofill`, `biometric:no_key`, `biometric:new_prints`, `keychain:always` and `keychain:leaves_phone`. `mac-app/Sources/LabKit/Trace.swift` lists them all. With `privateData`: the kind of data, such as `contact`, or `contact:http` when only unencrypted traffic counts |
| `limit` | With `oldOS`: the oldest version that's fine, as an Android API level or an iOS version |

**Checks:** `cleartext`, `notPinned`, `weakTLS`, `exportedComponent`, `intentRedirect`, `deepLink`,
`storage`, `logs`, `hardcodedSecret`, `weakCrypto`, `debuggable`, `backup`, `appFact`,
`rawSocket`, `httpAddress`, `codeDownload`, `codeLoaded`, `bridge`, `testDocument`,
`privateData`, `trace`, `contacted`

**Facts**

- Both: `cleartextAllowed`, `oldOS`, `privateKey`, `missingPermission`, `unusedPermission`
- Android: `userCertificates`, `unverifiedLinks`, `filePaths`, `coveredTouches`,
  `unknownPermission`, `guardPermission`, `taskHijacking`, `taskReparenting`,
  `protectedBroadcast`, `secretCodes`, `manifestEntry` (the entry is there), `manifestMissing`,
  `manifestRepeated`, `exportedEntry`
- iPhone: `fileSharing`, `debugBuild`, `randomAddresses`, `stackProtection`, `referenceCounting`,
  `dataProtection`, `privateFrameworks`
