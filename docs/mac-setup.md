# Mac setup

## SSH

Use your SSH key, and let macOS keep its passphrase in the Keychain.
`~/.ssh/config`:

```
Host *
  AddKeysToAgent yes
  UseKeychain yes
  IdentityFile ~/.ssh/id_ed25519

Host testbox
  HostName <box Tailscale IP or LAN IP>
  User <your admin user>

Host testbox-claude
  HostName <box Tailscale IP or LAN IP>
  User claude
```

Run `ssh-add --apple-use-keychain ~/.ssh/id_ed25519` once. With Tailscale,
the box's `100.x` IP works at home and away and doesn't change.

bootstrap.sh copies your admin user's `authorized_keys` to the lab user, so
`ssh testbox-claude` works if you could already log in as yourself.

## Seeing the phones: phone-screen

```bash
brew install scrcpy
brew install --cask android-platform-tools
sudo install -m 755 client/phone-screen /usr/local/bin/phone-screen
phone-screen list
phone-screen pixel --start     # power on and open its screen
phone-screen close             # drop the tunnel when done
```

It tunnels the box's adb server to your Mac. Keep adb up to date on both
sides: if the versions differ, it refuses to run (otherwise the Mac's adb
would shut down the box's).

## Local models: LM Studio

LM Studio starts the lab MCP server over SSH. Check SSH works without a
prompt first:

```bash
ssh -T -o BatchMode=yes testbox-claude /usr/local/bin/lab-mcp --help >/dev/null && echo ok
```

In LM Studio: Program tab (right sidebar) → Install → **Edit mcp.json**, and
add the server from `client/lmstudio-mcp.json`:

```json
{
  "mcpServers": {
    "lab": {
      "command": "/usr/bin/ssh",
      "args": ["-T", "-o", "BatchMode=yes", "testbox-claude", "/usr/local/bin/lab-mcp"]
    }
  }
}
```

Load a model with tool-use support and give it at least 16k context (the
tool definitions are large). Start with "List the lab's phones", then:

> Use the lab tools: run_traffic_test on the pixel, app com.android.chrome,
> reset it first, label chrome-local. Steps: open https://example.com, wait 5
> seconds, open https://www.wikipedia.org, wait 5 seconds, screenshot. Then
> analyse the run.

The same `command`/`args` entry works in other MCP clients that launch servers
(Claude Desktop, Claude Code, Jan, Goose, Cline, ...).

## Clients that connect by URL

Run `bash bootstrap.sh --tailscale --http` on the box. The server then listens on
`http://<box Tailscale IP>:8765/mcp` and requires
`Authorization: Bearer <token>`; the token is in
`/home/claude/.config/lab-mcp/token` on the box. It's only reachable from
your tailnet.

## Claude from your phone

After the Remote Control sign-in step in the bootstrap checklist, open the
Claude app or claude.ai/code and pick the box's environment. Each session
gets its own copy of `~/lab`, with the lab tools and `CLAUDE.md`.
