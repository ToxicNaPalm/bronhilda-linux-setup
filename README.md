# Linux drive setup

Sets up a fresh Ubuntu 26.04 LTS drive for local AI work and Steam games. The
Windows drive stays as it is.

| File | What it does |
|---|---|
| `setup.sh` | Updates, firewall, NVIDIA driver, Docker, Steam, Tailscale, SSH, audit tools. Installs nothing from Anthropic |
| `verify.sh` | Reports the finished setup. Changes no settings |
| `models.sh` | Downloads public models from their publisher's page and checks each file |
| `optional-claude.sh` | Only if wanted: Claude Code in a restricted account |
| `REVIEW-PROMPT.md` | Prompt for having another company's model review these files |

**Who wrote this:** Claude (an Anthropic model) wrote these files on the Windows
PC. Claude never runs on the new drive unless `optional-claude.sh` is run. That
only helps if someone else checks the files first, so do the review below.

## 1. Review, before installing anything
1. On GitHub, open the repository's commit list, open the newest commit, and
   copy its **full 40-character ID**. Do not rely on the first 7 characters:
   someone could deliberately make a different version that shares them.
2. Give another company's model the prompt in `REVIEW-PROMPT.md` and a link to
   that exact version, with the full ID in place of `FULL-ID`. It needs no
   GitHub access:
   `https://github.com/ToxicNaPalm/bronhilda-linux-setup/tree/FULL-ID`
3. Settle anything it finds. Any change to the files creates a new ID, and the
   new version needs its own review.
4. Look up the reviewed ID on a second device, such as a phone, and keep a copy
   away from the Windows PC. It is what you check against in part 3.

## 2. Install Ubuntu
1. Back up anything on Windows you cannot lose. If BitLocker or device
   encryption is on, save the recovery key somewhere other than this computer.
2. Download Ubuntu 26.04 LTS Desktop from ubuntu.com. Check its SHA256 against
   the value Ubuntu publishes, then write it to a USB stick.
3. Turn the computer off and unplug it. Fit the 2 TB SSD. **Safest: take the
   4 TB Windows SSD out until Ubuntu is installed.** The installer then cannot
   touch it.
4. If the Windows drive stays in, choose the 2 TB drive in the installer by its
   size. Stop if the installer shows anything about erasing the 4 TB drive.
5. Decide on encryption when asked. It protects your files if the drive is
   stolen, but someone must type the passphrase at every restart, which gets in
   the way of restarting it remotely.
6. Leave Secure Boot on. Put the Windows drive back afterwards and pick a system
   from the motherboard's boot menu.

## 3. Run the setup
1. Open a terminal on Ubuntu and download the reviewed version, using the full ID
   you kept:

```
sudo apt update
sudo apt install git
git clone https://github.com/ToxicNaPalm/bronhilda-linux-setup.git
cd bronhilda-linux-setup
git checkout --detach FULL-ID
git rev-parse HEAD
git status --short
```

2. `git rev-parse HEAD` must print exactly the ID you kept, and
   `git status --short` must print nothing. If either is different, or the
   checkout fails, stop. A "detached HEAD" message is normal. This proves you
   have the reviewed files. It does not prove the review was right.
3. Run the steps one at a time:

```
bash setup.sh check
bash setup.sh system
bash setup.sh gpu
```

Restart, then:

```
bash setup.sh docker
bash setup.sh steam
bash setup.sh tailscale
bash setup.sh ssh
bash setup.sh audit
bash verify.sh
```

Run `sudo tailscale up` and sign in before the `ssh` step.

The `ssh` step lets your other devices log in over Tailscale. It needs a key and
refuses passwords. It asks for the other device's **public** key. To make one on
a laptop, run `ssh-keygen -t ed25519`, give it a passphrase, and copy the line in
the file ending in `.pub`. Never copy the other file. Compare the fingerprint the
step shows with the one `ssh-keygen` showed on the laptop.

Tailscale signs a device out after a set time (180 days by default). To avoid
losing remote access, turn off key expiry for this computer in Tailscale's admin
page. The tradeoff is that its sign-in then never runs out by itself.

Put `DRY_RUN=1` in front of any `setup.sh` step to see what it would do without
changing anything.

## 4. Check the result
- Look for `PROBLEM` lines in the verify report, and read each `NOTE`. A clean
  report is not proof: malware with admin rights could hide from it.
- Run `sudo lynis audit system` for an independent audit.
- Read the report, then give it to the outside reviewer too.

## 5. Models, when you want them
`bash models.sh` lists them. Only public models are included, each pinned to one
version and checked against the SHA256 its publisher shows. Nothing comes from
the Windows drive, and personal files or LoRAs do not belong in this repository.
Copy those over privately if you want them. `models.sh` only downloads files; the
program that runs them is not part of this setup yet.

The models are Unsloth's compressed versions, not files from the original makers
(Meta and Qwen). A matching checksum proves you got Unsloth's file. It does not
prove how the model behaves.

## What has and has not been tested
- Tested on 2026-12-30 in dry-run mode on Ubuntu 26.04 inside Windows: every
  step runs, the three signing keys match, a wrong key stops the script, and
  `verify.sh` completes.
- `models.sh`: every link and size was checked, and a small test file confirmed
  that a wrong checksum is refused. The full models were not downloaded.
- The SSH rules were tested with real logins in a throwaway container (Ubuntu
  22.04): the right key from a Tailscale address got in. A wrong key, another
  account, root, and addresses outside Tailscale's ranges were refused. The
  firewall and Tailscale were stand-ins.
- The software source, scheduled job and login checks in `verify.sh` caught every
  problem planted in that container, and gave no false alarms before planting.
- **Not tested:** a real installation on this hardware. The driver, GPU access in
  Docker, the firewall rule for SSH, and Steam's 32-bit packages will first run for real on the new drive.

## Not included
The program that runs the models, dsh and ComfyUI. Add them after this base has
been checked, so each one can be reviewed separately.
