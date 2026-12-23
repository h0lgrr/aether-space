# Operations

This guide covers routine commands and manual maintenance. Setup behavior and
its configuration options are documented in [CONFIG.md](./CONFIG.md).

## Contents

- [Configure a Raspberry Pi](#configure-a-raspberry-pi)
- [Prepare a media disk](#prepare-a-media-disk)
- [DYMO printer](#dymo-printer)
- [CUPS certificate on macOS](#cups-certificate-on-macos)
- [Access media over SMB](#access-media-over-smb)
- [Synchronize media with rclone](#synchronize-media-with-rclone)

## Configure a Raspberry Pi

Run the control script from a Mac terminal. Without `--host`, it discovers Pis
from reverse DNS and prompts for a target:

```bash
./scripts/control-host.sh
```

Or provide an SSH alias from `~/.ssh/config`:

```bash
./scripts/control-host.sh --host aether-cast
```

The script copies `setup.sh`, its includes, the default config, and matching
host configs to `~/aether-space-scripts` on the Pi, then runs setup through an
interactive SSH session. Run it from a terminal so you can enter the Pi's sudo
password if prompted. Review `--help` for the optional `--dry-run` mode.

The host discovery scan is configured in `scripts/configs/config.default.env`.
It requires `dig` and `xargs`; SSH and SCP must be available for control.

## Prepare a media disk

This is a separate, destructive operation; normal setup never formats disks.
`control-host.sh` does not copy this script to the Pi. Run it from a checkout
on the Pi, or copy `scripts/prepare-media-disk.sh` there first. Identify the
intended USB disk and inspect it:

```bash
sudo bash scripts/prepare-media-disk.sh --dry-run /dev/sdX
```

Check the device path, model, serial number, size, and mount status in the
output. The real command erases every partition and all data on that disk.
It requires typing `FORMAT /dev/sdX` to confirm, and refuses disks that are
mounted or in use as swap.

```bash
sudo bash scripts/prepare-media-disk.sh /dev/sdX
```

The script creates a GPT disk with one ext4 partition and prints its UUID.
Record that UUID as `MEDIA_DISK_UUID` in the appropriate host config; the
script does not mount the filesystem.

## DYMO printer

With `SETUP_DYMO_LABELWRITER_450=true`, connect and power on the printer before
running setup. On macOS, add the advertised **DYMO LabelWriter 450** in
**System Settings > Printers & Scanners**, then select the appropriate label
size when printing. No test label is printed automatically.

If discovery is unavailable, the queue URL is
`ipp://aether-print.speedport.ip:631/printers/DYMO_LabelWriter_450`. The CUPS
web interface is at `http://aether-print.speedport.ip:631/`. CUPS enables its
web interface and remote administration for the local subnet; use it only on
a trusted network. Administration requires the Pi user's credentials.

## CUPS certificate on macOS

To inspect and verify the CUPS certificate without changing macOS trust:

```bash
bash scripts/trust-cups-cert.sh --host aether-print --dry-run
```

Without `--dry-run`, the script asks before adding trust to the login keychain.
It requires a previously trusted SSH host key and rejects expired, mismatched,
non-self-signed, or macOS-policy-invalid certificates. Compare the displayed
SHA-256 fingerprint with the certificate shown by the browser before trusting
it. Hostname-scoped trust applies to `aether-print.speedport.ip`, not its IP
address; verify and trust a renewed certificate again. The script also rejects
server certificates whose lifetime exceeds macOS's 825-day TLS policy.

Chromium-based browsers ignore hostname-scoped macOS trust settings. To trust
the certificate for SSL in those browsers, use `--chromium-compatible`; this
removes the hostname restriction from the keychain trust setting. Clients
must still validate the certificate against the requested hostname.

If macOS rejects a CUPS certificate because of its lifetime, the manual
replacement command is available on the Pi:

```bash
sudo bash ~/aether-space-scripts/replace-cups-cert.sh \
  HOSTNAME EXPECTED-SHA256-FINGERPRINT
```

It verifies the current fingerprint, backs up the old certificate and private
key in a root-only directory under `/etc/cups/ssl`, creates a 397-day
certificate, and restarts CUPS. It only supports the default CUPS certificate
directory and a regular certificate/key pair. Verify and trust the new
fingerprint again on every client. This manual command does not schedule
renewal; for setup-managed renewal, see [CONFIG.md](./CONFIG.md).

## Access media over SMB

The AetherCast setup enables two writable SMB shares, `media.holgernauen.de`
and `media.local`, for the Unix user that runs setup. Use SMB only on a trusted
network; do not expose the service to the internet. Existing Unix file and
directory permissions still apply, and guest access is disabled.

Run setup from a Mac terminal:

```bash
./scripts/control-host.sh --host aether-cast
```

If the setup user has no Samba account, setup prompts for a new SMB password.
It is not stored in the project configuration and does not change the Unix
password. Existing Samba accounts and their passwords are left unchanged.
If account creation fails, for example because the two password entries differ,
setup offers to retry or abort. An interactive terminal is required when the
account must be created. To
change the SMB password later, connect to the Pi and run
`sudo smbpasswd PI_USER` with the actual Pi username.

On the Mac, choose **Finder > Go > Connect to Server** and connect separately:

```text
smb://aether-cast.fritz.box/media.holgernauen.de
smb://aether-cast.fritz.box/media.local
```

Use the Pi username and SMB password, not a guest login. Replace `fritz.box`
with the configured local DNS domain if needed. Changes and deletions in the
Finder affect the Pi directly; a share is not a backup. Eject both shares in
Finder before disconnecting. A setup rerun restarts Samba and disconnects
active clients.

## Synchronize media with rclone

The existing `aether-cast` SSH alias and its verified host key can be reused
without changing the rclone configuration. First verify the mounted destination
and run a dry run:

```bash
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes aether-cast \
  'systemctl is-active --quiet srv-media.mount && findmnt -rn --source "$(systemctl show -p What --value srv-media.mount)" --mountpoint /srv/media && test -w /srv/media/media.holgernauen.de' &&
rclone sync 'PP4T:/media.holgernauen.de' \
  ':sftp,ssh="ssh -o BatchMode=yes -o StrictHostKeyChecking=yes aether-cast",shell_type=unix,known_hosts_file="~/.ssh/known_hosts":/srv/media/media.holgernauen.de' \
  --dry-run --progress
```

Review the output, then repeat with `--interactive` instead of `--dry-run` to
approve changes. **`rclone sync` deletes destination files absent from the
source**; an empty source can delete the entire destination directory. Use a
separate source and destination `/srv/media/media.local` for the other media
directory. Synchronization is not a backup.
