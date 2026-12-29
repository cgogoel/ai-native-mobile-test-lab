# Driving lab-setup from a program

Every step of `lab-setup` can be run by another program, such as a desktop app, over
SSH. The steps and checks are the same code as the terminal version.

```bash
ssh testbox lab-setup --status --json
ssh testbox lab-setup --do add-android --json
```

Connect as the **admin user**, not the lab user: setup needs sudo, which the lab
user doesn't have. Don't request a terminal (no `ssh -t`). For running tests rather
than setting up, use lab-mcp instead.

## Actions

| `--do` | What it does |
|---|---|
| `claude` | Signs in to Claude and turns on Remote Control |
| `access-point` | Sets up the lab Wi-Fi, or shows its QR code if it's running |
| `add-android`, `add-iphone` | Adds a phone, start to finish |
| `certificate NAME` | Installs the certificate, then tests |
| `test NAME` | Proves HTTPS is decrypted |
| `power NAME` | Finds the phone's port on a switchable hub, then switches it off and on to prove it comes back. Takes about 4 minutes |
| `remove NAME` | Takes a phone out of the config |
| `update` | Installs the latest version from GitHub. Once started it runs to the end, even if you disconnect |

`lab-setup --version --json` prints one `version` event and asks for nothing: `state` (`current`,
`behind`, `diverged`, `modified`, `unknown`, `unreachable`), `installed` and `latest` (commits, with
`installed_date` and `latest_date`), `behind` (how many commits), `changes` (their titles) and, when
there's no answer, `message`. `current` with `behind` above 0 means the newer commits only change
the Mac app or the docs.

Run one action per connection. Read `--status --json` before and after each one: it's
always taken from the system itself, so it's the source of truth.

## Messages from lab-setup

One JSON object per line on stdout. Ignore events and fields you don't know. An
action ends with `done`; `--status` ends with `status` (check its `protocol`, now 1).

| `event` | Fields | Show it as |
|---|---|---|
| `heading`, `say`, `hint` | `text` | Text. A `hint` says what a wait is stuck on |
| `notice` | `text` | A result or warning worth noticing |
| `steps` | `title`, `steps` | Numbered instructions |
| `qr` | `purpose` (`wifi`, `wireguard`, `url`), `data`, `fallback` | A QR code of `data`. It can hold a passphrase or key: don't log it |
| `log` | `text` | Installer output |
| `waiting` | `text`, `skippable` | A spinner, with Cancel (or Skip if `skippable`) |
| `waited` | `ok` | The wait ended |
| `ask` | `id`, `kind`, and more | A question, see below |
| `done` | `ok`; if false, `reason` (`cancelled`, `failed`, `error`, `not_authorized`), `message`; for tests, `result` | The end |

Test results are `ok`, `untrusted` (the phone refuses the certificate), `other`
(traffic, but not the test page) or `nothing`.

## Answers

One JSON object per line on stdin: `{"id": 3, "answer": true}`.

| `kind` | Extra fields | `answer` |
|---|---|---|
| `continue` | `text` | `true` |
| `confirm` | `text`, `yes`, `no` (button labels) | `true` or `false` |
| `choice` | `text`, `options` (`id`, `label`) | an option's `id` |
| `text` | `text`, `default` | a string |
| `password` | `text`, `retry` | the admin user's sudo password. Asked up to 3 times, and only if sudo needs it |
| `terminal` | `user`, `command` | `true`, once the command has finished |

For `terminal`, open a real terminal, run `ssh -t <user>@<box> <command>`, and answer
when it exits. Claude's sign-in needs this.

Send `{"cancel": true}` to go back at any question or wait. If the wait is
`skippable`, that only ends the wait and setup continues. Closing the connection
cancels too, and stops any capture the step had started.

## Passwords

Keep the sudo password in memory or the system keychain, and send it only as an
answer. lab-setup passes it to `sudo` and doesn't store or log it. For `update` it keeps it in memory
until the installer has asked.
