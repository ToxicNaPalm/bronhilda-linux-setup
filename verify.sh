#!/usr/bin/env bash
# Reports how this computer is set up. It changes no settings; the only thing
# it writes is its own report file. It uses sudo only to read protected details.
#
# Your username and computer name are replaced in the report, but read it
# before sharing it with anyone.
set -uo pipefail

out="verify-report-$(date +%Y%m%d-%H%M).txt"
section() { printf '\n== %s\n' "$*"; }
result()  { printf '%-7s %s\n' "$1" "$2"; }

report() {
  section "System"
  grep PRETTY_NAME /etc/os-release
  printf 'Root file system: %s\n' "$(findmnt -no SOURCE,FSTYPE /)"
  lsblk -o NAME,TYPE,SIZE,MODEL,MOUNTPOINTS

  section "Encryption"
  if lsblk -sno TYPE "$(findmnt -no SOURCE /)" 2>/dev/null | grep -qw crypt; then
    result OK "This drive is encrypted"
  else
    result NOTE "This drive is not encrypted"
  fi

  section "Windows drive"
  if findmnt -rno FSTYPE | grep -qE '^(ntfs|ntfs3|fuseblk)$'; then
    result NOTE "A Windows-format drive is mounted, so programs here may read it"
  else
    result OK "No Windows-format drive is mounted"
  fi

  section "Secure Boot"
  mokutil --sb-state 2>&1 || true

  section "Firewall"
  if sudo ufw status | grep -q '^Status: active'; then
    result OK "Firewall is on"
  else
    result PROBLEM "Firewall is off"
  fi
  sudo ufw status verbose

  section "Programs accepting connections from other devices"
  sudo ss -Htulnp | awk '$5 !~ /^(127\.|\[::1\])/' || true

  section "Automatic security updates"
  if apt-config dump | grep -q 'APT::Periodic::Unattended-Upgrade "1"'; then
    result OK "On"
  else
    result PROBLEM "Off"
  fi

  section "Software sources (anything not ubuntu.com was added)"
  grep -rhE '^(deb |URIs:)' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | sort -u

  section "Accounts with admin power"
  getent group sudo docker lxd libvirt
  if [[ -n "$(getent group docker | cut -d: -f4)" ]]; then
    result PROBLEM "Someone is in the docker group, which equals full admin access"
  else
    result OK "Nobody is in the docker group"
  fi
  section "Accounts that can run admin commands without a password"
  sudo grep -rhE '^[^#]*NOPASSWD' /etc/sudoers /etc/sudoers.d 2>/dev/null || echo "none"

  section "Things that start by themselves"
  systemctl list-unit-files --type=service --state=enabled --no-legend | awk '{print $1}'
  systemctl --user list-unit-files --type=service --state=enabled --no-legend | awk '{print $1}'
  ls "$HOME/.config/autostart" 2>/dev/null

  section "Docker"
  if command -v docker > /dev/null; then
    sudo cat /etc/docker/daemon.json
    sudo docker ps --format '{{.Names}}  {{.Ports}}'
  else
    echo "not installed"
  fi

  section "Graphics card"
  if command -v nvidia-smi > /dev/null; then
    nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader
  else
    echo "driver not installed"
  fi

  section "Anthropic software"
  if command -v claude > /dev/null || id agent > /dev/null 2>&1; then
    dpkg-query -W 'claude*' 2>/dev/null
    printf 'agent account groups: %s\n' "$(id -nG agent 2>/dev/null || echo none)"
    cat /etc/claude-code/managed-settings.json 2>/dev/null || result PROBLEM "No rules file found"
  else
    result OK "No claude command and no agent account"
  fi
  # Browser bridge files: the subject of the 2026 "spyware" reports.
  bridges="$(sudo find /home /root /etc /opt /usr -xdev -name 'com.anthropic*' 2>/dev/null)"
  if [[ -n "$bridges" ]]; then
    result PROBLEM "Browser bridge files found:"; printf '%s\n' "$bridges"
  else
    result OK "No Anthropic browser bridge files"
  fi
}

sudo -v || exit 1
report 2>&1 | sed -e "s/\b$(id -un)\b/USER/g" -e "s/\b$(hostname)\b/COMPUTER/g" | tee "$out"
printf '\nSaved to %s\n' "$out"
