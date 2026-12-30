#!/bin/bash
# Makes the key that signs updates of Test Lab. Once, on a Mac, by whoever publishes the releases.
# The private half goes to the repository's Actions secrets and isn't written to disk. The public half goes into
# update-key.pub, which every build carries. Copies already installed only accept updates signed with their key, so
# don't make a new one unless the old one is lost: then everyone has to install the next version by hand.
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname) == Darwin ]] || { echo "Run this on a Mac." >&2; exit 1; }
if [[ -s update-key.pub && ${1:-} != --replace ]]; then
  echo "There's a key already (update-key.pub). Use --replace only if its private half is lost." >&2; exit 1
fi
keys=$(swift update-key.swift new)
private=$(sed -n 1p <<<"$keys"); public=$(sed -n 2p <<<"$keys")
[[ ${#private} -eq 44 && ${#public} -eq 44 ]] || { echo "The key couldn't be made." >&2; exit 1; }
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  printf '%s' "$private" | gh secret set TL_UPDATE_KEY
  echo "The private half is now the repository secret TL_UPDATE_KEY."
else
  printf '%s' "$private" | pbcopy
  url=$(git remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#; s#\.git$##')
  echo "The private half is on your clipboard. On the page that opens, add a secret named TL_UPDATE_KEY and paste it."
  echo "Treat it like a password: whoever has it can sign updates."
  open "$url/settings/secrets/actions/new"
  read -rp "Press Return once it's saved. The clipboard is then cleared. "
  printf '' | pbcopy
fi
echo "$public" > update-key.pub
echo "Now commit mac-app/update-key.pub."
