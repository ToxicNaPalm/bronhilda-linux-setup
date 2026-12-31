#!/usr/bin/env bash
# Sets up a fresh Ubuntu 26.04 LTS desktop for local AI work and Steam games.
#
#   ./setup.sh              list the steps
#   ./setup.sh system       run one step (it asks before changing anything)
#   DRY_RUN=1 ./setup.sh system   print what a step would do, change nothing
#
# This script never partitions, formats or mounts a drive, never handles a
# password or token, and does not install any Anthropic software. (That is a
# separate, optional file: optional-claude.sh.) The ssh step asks for a public
# key, which is not a secret.
set -euo pipefail

DRY_RUN="${DRY_RUN:-0}"

# Signing keys of the only two software sources added here that are not Ubuntu
# itself. If a downloaded key does not match, the script stops.
NVIDIA_KEY_FPR="C95B321B61E88C1809C4F759DDCAE044F796ECB0"
TAILSCALE_KEY_FPR="2596A99EAAB33821893C0A79458CA832957F5868"

say()  { printf '\n%s\n' "$*"; }
die()  { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

# Print each command, then run it (unless this is a dry run).
run() {
  printf '  +'; printf ' %q' "$@"; printf '\n'
  if [[ "$DRY_RUN" != 1 ]]; then "$@"; fi
}

confirm() {
  if [[ "$DRY_RUN" == 1 ]]; then return 0; fi
  local reply
  read -r -p "$1 Type yes to continue: " reply
  [[ "$reply" == yes ]] || die "Nothing was changed."
}

# Write stdin to a root-owned file, showing the contents first.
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

# Download a signing key and install it only if it holds exactly one key and
# that key's fingerprint is the expected one.
install_key() {
  local url="$1" expected="$2" dest="$3" tmp found
  tmp="$(mktemp -d)"
  curl -fsSL --proto '=https' "$url" -o "$tmp/key"
  found="$(gpg --homedir "$tmp" --show-keys --with-colons "$tmp/key" 2>/dev/null \
    | awk -F: '$1=="pub"{want=1; next} $1=="fpr" && want{print $10; want=0}')"
  if [[ "$found" != "$expected" ]]; then
    rm -rf "$tmp"
    die "The key from $url does not match. Expected $expected, got: ${found:-nothing}"
  fi
  printf '  key matches: %s\n' "$expected"
  gpg --homedir "$tmp" --dearmor < "$tmp/key" > "$tmp/key.gpg" 2>/dev/null \
    || cp "$tmp/key" "$tmp/key.gpg"
  run sudo install -m 0644 "$tmp/key.gpg" "$dest"
  rm -rf "$tmp"
}

guard() {
  [[ "$EUID" -ne 0 ]] || die "Run this as your normal user, not with sudo."
  [[ -z "${WSL_DISTRO_NAME:-}" && ! -e /run/WSL ]] \
    || [[ "$DRY_RUN" == 1 ]] || die "This is Ubuntu inside Windows (WSL), not the new drive."
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 26.04 ]] \
    || die "Written for Ubuntu 26.04. This is ${PRETTY_NAME:-unknown}."
}

step_check() {
  say "This system: $PRETTY_NAME"
  say "Drives in this computer:"
  lsblk -d -o NAME,SIZE,MODEL
  say "Ubuntu is running from:"
  findmnt -no SOURCE /
  say "Parent drives of that location:"
  lsblk -sno NAME,TYPE,SIZE,MODEL "$(findmnt -no SOURCE /)" || true
  say "Check that the drive above is the new 2 TB SSD. Nothing was changed."
}

step_system() {
  confirm "Update Ubuntu, turn on automatic security updates, and block incoming connections."
  run sudo dpkg --add-architecture i386     # Steam and older games are 32-bit
  run sudo add-apt-repository -y universe
  run sudo add-apt-repository -y multiverse
  run sudo apt-get update
  run sudo apt-get upgrade -y
  run sudo apt-get install -y ufw unattended-upgrades curl gnupg ca-certificates
  write_file /etc/apt/apt.conf.d/20auto-upgrades <<'CONF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
CONF
  run sudo ufw default deny incoming
  run sudo ufw default allow outgoing
  run sudo ufw --force enable
  run chmod 0750 "$HOME"                    # other accounts cannot read your files
}

step_gpu() {
  confirm "Install the NVIDIA driver Ubuntu recommends for this card."
  run sudo apt-get install -y ubuntu-drivers-common
  run sudo ubuntu-drivers install
  say "Restart the computer, then run: nvidia-smi"
}

step_docker() {
  command -v nvidia-smi > /dev/null || [[ "$DRY_RUN" == 1 ]] \
    || die "Run the gpu step and restart first."
  [[ ! -e /etc/docker/daemon.json ]] || [[ "$DRY_RUN" == 1 ]] \
    || die "/etc/docker/daemon.json already exists. Not overwriting it."
  confirm "Install Docker from Ubuntu, plus NVIDIA's add-on that lets containers use the GPU."
  # Written before Docker first starts. A container port is reachable only from
  # this computer unless you ask otherwise. This matters because ports Docker
  # opens bypass the ufw firewall.
  run sudo install -d -m 0755 /etc/docker
  write_file /etc/docker/daemon.json <<'CONF'
{
  "ip": "127.0.0.1",
  "default-network-opts": {
    "bridge": {
      "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1"
    }
  }
}
CONF
  run sudo apt-get install -y docker.io docker-compose-v2 docker-buildx
  install_key https://nvidia.github.io/libnvidia-container/gpgkey \
    "$NVIDIA_KEY_FPR" /usr/share/keyrings/nvidia-container-toolkit.gpg
  write_file /etc/apt/sources.list.d/nvidia-container-toolkit.list <<'CONF'
deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit.gpg] https://nvidia.github.io/libnvidia-container/stable/deb/$(ARCH) /
CONF
  run sudo apt-get update
  run sudo apt-get install -y nvidia-container-toolkit
  run sudo nvidia-ctk runtime configure --runtime=docker
  run sudo systemctl restart docker
  say "Use 'sudo docker ...'. Your account is deliberately not in the docker group,"
  say "because anyone in that group can take full control of the computer."
}

step_steam() {
  local gl
  confirm "Install Steam and the 32-bit graphics files that games need."
  gl="$(dpkg-query -W -f '${db:Status-Status} ${Package}\n' 'libnvidia-gl-*' 2>/dev/null \
    | awk '$1=="installed"{print $2; exit}' || true)"
  if [[ -n "$gl" ]]; then
    run sudo apt-get install -y "${gl}:i386"
  elif [[ "$DRY_RUN" == 1 ]]; then
    say "(would also install the 32-bit version of the NVIDIA graphics library)"
  else
    die "No NVIDIA driver found. Run the gpu step first."
  fi
  run sudo apt-get install -y steam-installer steam-devices
  say "Open Steam and sign in yourself. Under Settings > Compatibility, make sure"
  say "Windows games are allowed to run through Proton."
}

step_tailscale() {
  confirm "Install Tailscale from Tailscale's own software source."
  install_key https://pkgs.tailscale.com/stable/ubuntu/resolute.noarmor.gpg \
    "$TAILSCALE_KEY_FPR" /usr/share/keyrings/tailscale-archive-keyring.gpg
  write_file /etc/apt/sources.list.d/tailscale.list <<'CONF'
deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/ubuntu resolute main
CONF
  run sudo apt-get update
  run sudo apt-get install -y tailscale
  say "To connect, run this yourself and sign in: sudo tailscale up"
  say "Tailscale traffic is controlled by your Tailscale access rules, not by ufw."
}

step_ssh() {
  local key found me ssh_dir
  me="$(id -un)"; ssh_dir="$HOME/.ssh"
  if [[ "$DRY_RUN" != 1 ]]; then
    command -v tailscale > /dev/null || die "Run the tailscale step first."
    [[ "$(sudo ufw status)" == "Status: active"* ]] || die "The firewall is off. Run the system step first."
  fi
  # Safe to run again, for example to add a second device's key.
  confirm "Turn on SSH login for $me, from your Tailscale devices only, with a key and no password."

  # 1. The public key of the device you will connect from.
  if [[ "$DRY_RUN" == 1 ]]; then
    say "(would ask for your other device's public key and add it to $ssh_dir/authorized_keys)"
  else
    say "Paste the PUBLIC key from the device you will connect from (one line):"
    read -r key
    [[ "$key" =~ ^(ssh-ed25519|sk-ssh-ed25519@openssh\.com|ecdsa-sha2-nistp256|ssh-rsa)\ [A-Za-z0-9+/=]+(\ .*)?$ ]] \
      || die "That is not a public key line. Never paste a private key."
    found="$(ssh-keygen -lf - <<< "$key")" || die "That key could not be read."
    say "Fingerprint: $found"
    confirm "Does this match the fingerprint shown on the other device?"
    run install -d -m 0700 "$ssh_dir"
    printf '  + add the key to %s\n' "$ssh_dir/authorized_keys"
    # The leading newline protects an existing file that does not end with one.
    grep -qxF -- "$key" "$ssh_dir/authorized_keys" 2>/dev/null \
      || printf '\n%s\n' "$key" >> "$ssh_dir/authorized_keys"
    chmod 0600 "$ssh_dir/authorized_keys"
  fi

  # 2. The rules, written before the SSH server is installed so it never runs
  # without them. The two address ranges are the ones Tailscale uses. The first
  # setting SSH reads wins, and 00- makes this file the first.
  run sudo install -d -m 0755 /etc/ssh/sshd_config.d
  write_file /etc/ssh/sshd_config.d/00-tailscale-only.conf <<CONF
AllowUsers $me@100.64.0.0/10 $me@fd7a:115c:a1e0::/48
AuthenticationMethods publickey
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
X11Forwarding no
CONF
  run sudo apt-get install -y openssh-server

  # 3. The firewall already blocks everything incoming. This opens SSH on the
  # Tailscale connection and nowhere else.
  run sudo ufw allow in on tailscale0 to any port 22 proto tcp

  # 4. Stop if the rules are not the ones in effect.
  run sudo install -d -m 0755 /run/sshd
  run sudo sshd -t
  if [[ "$DRY_RUN" != 1 ]]; then
    found="$(sudo sshd -T)"
    if ! grep -qix 'passwordauthentication no' <<< "$found" \
      || ! grep -qix 'permitrootlogin no' <<< "$found" \
      || ! grep -qix 'authenticationmethods publickey' <<< "$found" \
      || ! grep -qiF "allowusers $me@100.64.0.0/10" <<< "$found"; then
      sudo systemctl disable --now ssh.socket ssh.service || true
      die "The SSH rules did not take effect, so SSH was turned off."
    fi
  fi
  run sudo systemctl enable ssh.service
  run sudo systemctl restart ssh.service
  say "Test it from the other device: ssh $me@THIS-COMPUTERS-TAILSCALE-NAME"
  say "Then turn Tailscale off on that device and try again. It should fail."
}

step_audit() {
  confirm "Install Lynis (security audit) and OpenSnitch (asks about outgoing connections)."
  run sudo apt-get install -y lynis opensnitch python3-opensnitch-ui
  say "Run the audit with: sudo lynis audit system"
  say "Open OpenSnitch from the app menu to see which programs connect out."
}

usage() {
  cat <<'TXT'
Run these one at a time, in this order:
  ./setup.sh check       show which drive Ubuntu is on (changes nothing)
  ./setup.sh system      updates, automatic security updates, firewall
  ./setup.sh gpu         NVIDIA driver, then restart
  ./setup.sh docker      Docker with GPU access
  ./setup.sh steam       Steam
  ./setup.sh tailscale   private remote access
  ./setup.sh ssh         remote login, over Tailscale only
  ./setup.sh audit       tools for checking the result
Then: ./verify.sh
TXT
}

case "${1:-}" in
  check|system|gpu|docker|steam|tailscale|ssh|audit) guard; "step_$1" ;;
  *) usage ;;
esac
