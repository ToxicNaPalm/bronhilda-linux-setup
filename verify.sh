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

# True if an installed Ubuntu or vendor package put this file here.
from_package() {
  local p
  # Escape * ? [ ] \ so a file with such a name cannot pass as a packaged one.
  p="$(printf '%s' "$1" | sed 's/[][*?\\]/\\&/g')"
  dpkg-query -S "$p" > /dev/null 2>&1 || dpkg-query -S "${p#/usr}" > /dev/null 2>&1
}

# Real home folders, one per line.
homes() { getent passwd | cut -d: -f6 | sort -u | while read -r h; do sudo test -d "$h" && echo "$h"; done; }

check_sources() {
  local files bad f
  files="$(find -L /etc/apt/sources.list /etc/apt/sources.list.d -type f 2>/dev/null)"
  while read -r f; do
    [[ -n "$f" ]] || continue
    printf '%s\n' "- $f"
    grep -vE '^[[:space:]]*(#|$)' "$f" | sed 's/^/    /'
  done <<< "$files"

  # Settings that make Ubuntu accept software without a valid signature.
  bad="$(find -L /etc/apt/sources.list /etc/apt/sources.list.d -type f -exec \
    grep -HiE '^[^#]*(trusted|allow-insecure|allow-weak|allow-downgrade-to-insecure)[[:space:]]*[+-]?[:=][[:space:]]*(yes|true|1|on)' {} + 2>/dev/null)"
  bad+="${bad:+$'\n'}$(apt-config dump 2>/dev/null | grep -iE '(AllowUnauthenticated|AllowInsecureRepositories|AllowWeakRepositories|AllowDowngradeToInsecureRepositories) "(1|true|yes|on)"|Verify-(Peer|Host) "(0|false|no|off)"')"
  if [[ -n "$bad" ]]; then
    result PROBLEM "Signature or identity checks are turned off here:"; printf '%s\n' "$bad"
  else
    result OK "No source skips signature checks"
  fi

  bad="$(find -L /etc/apt/sources.list /etc/apt/sources.list.d -type f -exec grep -HE '^[^#]*http://' {} + 2>/dev/null \
    | grep -vE 'http://([a-z0-9-]+\.)*ubuntu\.com(/|[[:space:]]|$)')"
  if [[ -n "$bad" ]]; then
    result PROBLEM "Unencrypted source outside ubuntu.com:"; printf '%s\n' "$bad"
  else
    result OK "No unencrypted source outside ubuntu.com"
  fi

  # A key here is trusted for every source, not just one.
  while read -r f; do
    [[ -n "$f" ]] || continue
    from_package "$f" || result PROBLEM "Added key trusted for every source: $f"
  done < <(find -L /etc/apt/trusted.gpg /etc/apt/trusted.gpg.d -type f 2>/dev/null)
}

check_schedules() {
  local f found
  echo "Timers:"
  systemctl list-timers --all --no-pager
  systemctl --user list-timers --all --no-pager

  echo "Scheduled job files that no package installed:"
  found=0
  while read -r f; do
    [[ -n "$f" ]] || continue
    if from_package "$f"; then continue; fi
    found=1
    result NOTE "$f"
    sudo grep -vE '^[[:space:]]*(#|$)' "$f" | sed 's/^/    /'
  done < <(sudo find /etc/crontab /etc/anacrontab /etc/cron.d /etc/cron.hourly /etc/cron.daily \
    /etc/cron.weekly /etc/cron.monthly /etc/cron.yearly /var/spool/cron ! -type d ! -name .SEQ 2>/dev/null)
  [[ "$found" == 1 ]] || echo "none"

  # A packaged file can be edited, so compare with the package's own copy.
  echo "Packaged schedule or service files that were changed after installation:"
  sudo dpkg --verify 2>/dev/null | grep -E ' /(etc/(cron|anacron|systemd)|usr/lib/systemd)' || echo "none"

  # Service and timer files, following links to the real file. Names starting with
  # snap are normally made by Ubuntu's own snap system, but they are listed
  # because any file can use that name.
  echo "Service and timer files that no package installed:"
  found=0
  while read -r f; do
    [[ -n "$f" && "$f" != /dev/null ]] || continue
    if from_package "$f"; then continue; fi
    found=1
    result NOTE "$f"
    sudo grep -hE '^[[:space:]]*(Exec[A-Za-z]*|OnCalendar|On[A-Za-z]*Sec)[[:space:]]*=' "$f" | sed 's/^/    /'
  done < <({ find /etc/systemd /usr/lib/systemd /usr/local/lib/systemd /run/systemd/system \
      /run/systemd/transient ! -type d 2>/dev/null
    homes | while read -r h; do sudo find "$h/.config/systemd" "$h/.local/share/systemd" ! -type d 2>/dev/null; done; } \
    | grep -E '\.(service|timer|socket|path|conf)$' \
    | while read -r f; do sudo readlink -f -- "$f"; done | sort -u)
  [[ "$found" == 1 ]] || echo "none"
}

check_logins() {
  local h f lines prints any=0 conf
  while read -r h; do
    for f in "$h/.ssh/authorized_keys" "$h/.ssh/authorized_keys2"; do
      sudo test -s "$f" || continue
      any=1
      lines="$(sudo grep -cvE '^[[:space:]]*(#|$)' "$f")"
      # Key comments often hold a name or email, so only the fingerprint is shown.
      prints="$(sudo ssh-keygen -lf "$f" 2>/dev/null | awk '{print "    " $2, $NF}')"
      result NOTE "$lines login key(s) in $f. Each one should be a device you recognise:"
      printf '%s\n' "$prints"
      [[ "$(grep -c . <<< "$prints")" == "$lines" ]] || result PROBLEM "A line in $f could not be read as a key"
      if sudo grep -qE '^[^#]*(command|environment)="' "$f"; then
        result PROBLEM "A key in $f runs a set command or changes settings"
      fi
      [[ "$h" != /root ]] || result PROBLEM "The root account has a login key"
    done
  done < <(homes)
  [[ "$any" == 1 ]] || result OK "No login keys"

  if ! command -v sshd > /dev/null && [[ ! -x /usr/sbin/sshd ]]; then
    result OK "The SSH server is not installed"
    return
  fi
  if ! conf="$(sudo /usr/sbin/sshd -T 2>&1)"; then
    result PROBLEM "The SSH settings could not be read:"; printf '%s\n' "$conf"
    return
  fi
  grep -iE '^(port|listenaddress|allowusers|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|authenticationmethods|authorizedkeysfile|authorizedkeyscommand|trustedusercakeys) ' <<< "$conf"
  if grep -qix 'passwordauthentication no' <<< "$conf" \
    && grep -qix 'kbdinteractiveauthentication no' <<< "$conf" \
    && grep -qix 'permitrootlogin no' <<< "$conf"; then
    result OK "SSH needs a key and refuses the root account"
  else
    result PROBLEM "SSH allows passwords or the root account"
  fi
  # Every allowed user must be tied to one of Tailscale's two address ranges.
  if grep -qi '^allowusers ' <<< "$conf" \
    && ! grep -i '^allowusers ' <<< "$conf" | sed 's/^[^ ]* //' | tr ' ' '\n' \
      | grep -qvE '^[^@*?!]+@(100\.64\.0\.0/10|fd7a:115c:a1e0::/48)$'; then
    result OK "SSH accepts only Tailscale addresses"
  else
    result PROBLEM "SSH is not limited to Tailscale addresses"
  fi
  if ! grep -qix 'authorizedkeysfile .ssh/authorized_keys .ssh/authorized_keys2' <<< "$conf" \
    || ! grep -qix 'authorizedkeyscommand none' <<< "$conf" \
    || ! grep -qix 'trustedusercakeys none' <<< "$conf"; then
    result PROBLEM "SSH also accepts keys from an unusual place (see the settings above)"
  fi
  if sudo grep -rhiE '^[[:space:]]*Match[[:space:]]' /etc/ssh/sshd_config /etc/ssh/sshd_config.d 2>/dev/null; then
    result PROBLEM "The SSH settings have an exception (Match) that the checks above do not cover"
  fi
  if sudo ufw status | grep -E '^(22|22/tcp|OpenSSH|Anywhere)( \(v6\))? +ALLOW'; then
    result PROBLEM "The firewall opens SSH to more than Tailscale"
  fi
}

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
  check_sources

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

  section "Scheduled jobs"
  check_schedules

  section "Remote login (SSH) and login keys"
  check_logins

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
