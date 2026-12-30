#!/usr/bin/env bash
# OPTIONAL. Skip this file and nothing made by Anthropic goes on this drive.
#
# Installs the Claude Code command-line tool for one restricted account named
# "agent". That account has no admin rights, no Docker access, and cannot read
# your home folder. No desktop app, no browser extension.
#
#   DRY_RUN=1 ./optional-claude.sh    print what it would do, change nothing
set -euo pipefail

DRY_RUN="${DRY_RUN:-0}"
# Published at https://code.claude.com/docs/en/setup
KEY_FPR="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"

die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
run() {
  printf '  +'; printf ' %q' "$@"; printf '\n'
  if [[ "$DRY_RUN" != 1 ]]; then "$@"; fi
}
write_file() {
  local path="$1" content
  content="$(cat)"
  printf '  + write %s\n' "$path"
  printf '%s\n' "$content" | sed 's/^/      | /'
  if [[ "$DRY_RUN" != 1 ]]; then
    printf '%s\n' "$content" | sudo tee "$path" > /dev/null
    sudo chmod 0644 "$path"
  fi
}

[[ "$EUID" -ne 0 ]] || die "Run this as your normal user, not with sudo."
[[ -z "${WSL_DISTRO_NAME:-}" && ! -e /run/WSL ]] || [[ "$DRY_RUN" == 1 ]] \
  || die "This is Ubuntu inside Windows (WSL), not the new drive."

if [[ "$DRY_RUN" != 1 ]]; then
  read -r -p "Install Claude Code for a restricted 'agent' account. Type yes to continue: " reply
  [[ "$reply" == yes ]] || die "Nothing was changed."
fi

# 1. The restricted account. It has no password, so nobody can log in to it directly.
if ! id agent > /dev/null 2>&1; then
  run sudo adduser --disabled-password --gecos "" agent
fi
run sudo chmod 0750 /home/agent
run chmod 0750 "$HOME"
if [[ "$DRY_RUN" != 1 ]] && id -nG agent | tr ' ' '\n' | grep -qxE 'sudo|admin|docker|lxd|libvirt|adm'; then
  die "The agent account is in a privileged group. Remove it before continuing."
fi

# 2. The rules. Only an administrator can edit this file.
run sudo install -d -m 0755 /etc/claude-code
write_file /etc/claude-code/managed-settings.json <<'CONF'
{
  "permissions": {
    "disableBypassPermissionsMode": "disable",
    "disableAutoMode": "disable",
    "blockReadsOutsideWorkingDirectories": true
  },
  "disableAutoMode": "disable",
  "sandbox": {
    "enabled": true,
    "failIfUnavailable": true,
    "allowUnsandboxedCommands": false,
    "network": {
      "allowedDomains": [],
      "strictAllowlist": true,
      "allowManagedDomainsOnly": true
    }
  },
  "env": {
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"
  }
}
CONF

# 3. The program, from Anthropic's software source, only if its key matches.
run sudo apt-get install -y bubblewrap socat curl gnupg
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --proto '=https' https://downloads.claude.ai/keys/claude-code.asc -o "$tmp/key"
found="$(gpg --homedir "$tmp" --show-keys --with-colons "$tmp/key" 2>/dev/null \
  | awk -F: '$1=="pub"{want=1; next} $1=="fpr" && want{print $10; want=0}')"
[[ "$found" == "$KEY_FPR" ]] || die "Anthropic's key does not match. Got: ${found:-nothing}"
printf '  key matches: %s\n' "$KEY_FPR"
run sudo install -d -m 0755 /etc/apt/keyrings
run sudo install -m 0644 "$tmp/key" /etc/apt/keyrings/claude-code.asc
write_file /etc/apt/sources.list.d/claude-code.list <<'CONF'
deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main
CONF
run sudo apt-get update
run sudo apt-get install -y claude-code

cat <<'TXT'

Done. To use it:
  sudo -iu agent
  mkdir -p ~/work && cd ~/work && claude
Inside Claude Code, run /status and /sandbox to confirm the rules are active.

What this does NOT do:
  - Prompts and the files Claude reads still go to Anthropic.
  - The agent account can still reach the internet and local services such as a
    local model server. The sandbox limits commands, but Anthropic says it is
    not a security boundary. Use a virtual machine if you need one.

To remove it (the second command deletes the agent account's files):
  sudo apt-get purge claude-code
  sudo deluser --remove-home agent
TXT
