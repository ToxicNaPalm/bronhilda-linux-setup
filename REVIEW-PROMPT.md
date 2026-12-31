# Prompt for an outside reviewer

Give the reviewer the link to the exact version, as described in part 1 of
`README.md`, or attach `setup.sh`, `models.sh`, `optional-claude.sh`, `verify.sh`
and `README.md` from that version. Then paste:

> These scripts will set up a new Ubuntu 26.04 LTS desktop with an NVIDIA RTX
> 3090. An AI model made by Anthropic wrote them, and I want an independent
> review before I run them. I am not a security professional, so explain
> findings in plain language. Do not assume the comments are accurate: check
> what the code does.
>
> 1. List every outside server the scripts contact and every software source and
>    signing key they add. Check each key fingerprint against the vendor's own
>    documentation, and tell me which ones you could not confirm.
> 2. Is there anything that sends data out, creates a hidden or lasting way in,
>    weakens security, or could affect another drive?
> 3. Does `setup.sh` install anything from Anthropic?
> 4. Can the "agent" account in `optional-claude.sh` gain admin rights, reach
>    Docker, or read my home folder? What can it still reach?
> 5. Does `verify.sh` change anything? What could it miss or report wrongly?
>    Does its report contain anything I should remove before sharing it?
> 6. Does `models.sh` download only from the publisher pages it names? Compare
>    each checksum with the one on that page. Does it refuse a file that differs?
> 7. Can anyone reach the SSH login set up by `setup.sh` from outside Tailscale,
>    without a key, or as root? Is there any moment during setup when they could?
> 8. What would you change? Separate "must fix before running" from "nice to
>    have", and quote the exact line for each finding.

After installing, start a new chat with the reviewer and attach the verify report.
Read the report first and remove anything you do not want to share.
