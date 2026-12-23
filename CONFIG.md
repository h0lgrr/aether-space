# Configuration

Setup options are defined in `scripts/configs/config.default.env` and can be
overridden by hostname-specific files in the same directory. The values in
these files are sourced as Bash; only edit them if you trust their contents.

## Contents

- [Config loading and precedence](#config-loading-and-precedence)
- [Setup options](#setup-options)
- [Host and device settings](#host-and-device-settings)
- [Local host discovery](#local-host-discovery)
- [Operational notes](#operational-notes)

## Config loading and precedence

Setup loads the default file first, followed by matching host configs from
least to most specific. For a hostname such as `aether-pod-living`, the
matching files are `config.aether.env`, `config.aether-pod.env`, and
`config.aether-pod-living.env`, in that order. Later values override earlier
ones. Thus a family config such as `config.aether-pod.env` is inherited by
longer hyphen-separated hostnames.

`control-host.sh` copies only the default config and config files matching the
target's hostname hierarchy. Changes to a host config take effect the next
time setup runs on that Pi.

## Setup options

Boolean options accept `true` or `false`. Defaults are shown below.

| Option | Default | Effect when enabled |
| --- | --- | --- |
| `SETUP_DISABLE_WIFI_POWERSAVE` | `true` | Installs `iw`, manages the global NetworkManager power-save setting, and disables power saving immediately on Wi-Fi interfaces. |
| `SETUP_PERSISTENT_JOURNAL` | `false` | Enables persistent systemd journal storage with a 100 MiB size target. |
| `SETUP_DYMO_LABELWRITER_450` | `false` | Installs CUPS, the DYMO driver, and Avahi; configures and shares the USB LabelWriter 450. |
| `SETUP_CUPS_CERTIFICATE` | `false` | Creates or renews a setup-managed CUPS certificate; CUPS must already be installed. |
| `SETUP_MEDIA_STORAGE` | `false` | Mounts the configured ext4 filesystem at `/srv/media` and creates the two media directories. |
| `SETUP_SAMBA` | `false` | Shares the two media directories over authenticated, writable SMB. Requires media storage. |
| `SETUP_LYRION` | `false` | Installs Lyrion Music Server and enables Material Skin and ShairTunes2W. Requires media storage. |
| `SETUP_SQUEEZELITE` | `false` | Installs and configures the Squeezelite player. |

Setting an option to `false` on a later run has these effects:

- **Wi-Fi:** immediately enables power saving and removes the managed
  `powersave.conf` only if its contents exactly match the generated file.
  Other files and symlinks remain. NetworkManager connection-level settings can
  override the immediate change after reconnecting.
- **Persistent journal:** switches the setup-managed configuration to volatile
  storage and restarts journald. Existing persistent logs are retained.
- **DYMO:** pauses the setup-managed queue without deleting jobs or uninstalling
  packages. Printer sharing, remote administration, and `lpadmin` membership
  remain enabled. Queues configured before setup tracked ownership are left
  unchanged.
- **CUPS certificate:** stops managing it; the certificate, private key, and
  ownership record remain.
- **Media storage:** disables the managed mount for future boots but leaves a
  current mount, files, and mount unit in place.
- **Samba:** stops and disables the managed `smbd` service. Its configuration,
  SMB accounts, and media are retained; unmanaged Samba services are untouched.
- **Lyrion:** stops and disables the managed server, retaining packages,
  settings, plugins, and media. Disable Lyrion before disabling its media mount.
- **Squeezelite:** stops and disables the managed player, retaining its package
  and settings.

## Host and device settings

| Setting | Default | Purpose |
| --- | --- | --- |
| `MEDIA_DISK_UUID` | Empty | ext4 filesystem UUID to mount at `/srv/media`; required when media storage or Lyrion is enabled. |
| `CUPS_CERTIFICATE_ADOPT_SHA256` | Empty | Independently verified SHA-256 fingerprint for adopting an existing unmanaged CUPS certificate once. Remove it after adoption. |
| `SQUEEZELITE_SERVER` | Empty | Lyrion server address for the player, typically `aether-cast.${DNS_DOMAIN}`. |
| `SQUEEZELITE_AUDIO_CARD` | Empty | Explicit ALSA card selection; bypasses automatic card selection. |
| `SQUEEZELITE_USB_ID` | Empty | Explicit USB audio device selection; bypasses automatic device selection. |
| `SQUEEZELITE_MIXER` | Empty | Hardware playback volume control, optionally followed by a channel number. Set explicitly if hardware detection finds zero or multiple controls. |
| `USB_AUDIO_INITIAL_VOLUME` | `25` | Hardware playback volume (0–100) set when setup runs. The pod config sets this to `100`. |
| `DRY_RUN` | `false` | Enables dry-run mode when set to `true`; an explicit environment value, including `control-host.sh --dry-run`, takes precedence over config files. |

The default host overrides in this repository are:

- `config.aether-cast.env`: enables persistent journaling, media storage,
  Samba, and Lyrion, and sets `MEDIA_DISK_UUID`.
- `config.aether-pod.env`: enables Squeezelite, points it at AetherCast, and
  sets the initial hardware volume to 100%.
- `config.aether-print.env`: enables the DYMO printer and leaves setup-managed
  certificate management disabled.
- `config.holger.env`: enables dry-run mode.

## Local host discovery

These settings control `select-host.sh` and are normally changed only when
the local network changes:

| Setting | Default | Purpose |
| --- | --- | --- |
| `HOST_PREFIX` | `aether` | Reverse-DNS hostname prefix to discover. |
| `DNS_DOMAIN` | `fritz.box` | Local DNS domain used to match and construct hostnames. |
| `NETWORK_PREFIX` | `192.168.178` | First three octets of the scanned `/24` subnet. |
| `NETWORK_HOST_FIRST` / `NETWORK_HOST_LAST` | `1` / `254` | Last-octet range to scan; both must be within 1–254. |
| `DNS_QUERY_PARALLELISM` | `4` | Concurrent reverse-DNS lookups. |
| `DNS_QUERY_TIMEOUT` / `DNS_QUERY_ATTEMPTS` | `1` / `1` | `dig` timeout and retry count. |

## Operational notes

- Setup does not automatically upgrade an existing Lyrion package. Older
  Logitech Media Server packages require manual migration.
- Lyrion starts only when the expected media filesystem is mounted. Add
  `/srv/media/media.holgernauen.de` and `/srv/media/media.local` as music
  directories in the Lyrion library settings.
- Squeezelite normally detects exactly one USB sound card and playback device.
  Setup fails if this is ambiguous. Hardware volume is set each time setup
  runs, may change during playback, and is not enforced after reboot unless
  setup runs again. Lyrion separately controls software playback volume.
- A persistent journal target of 100 MiB is approximate: active files can
  temporarily exceed it. Existing logs cannot be recovered; after reboot,
  `journalctl --list-boots` can show previous boots.
- An existing NetworkManager powersave file is left unchanged and should be
  checked manually. Per-connection settings can override the global default.
- Setup-managed CUPS certificates are checked on each setup run and renewed
  when 30 days or less remain. There is no renewal timer. Renewal backs up the
  old certificate; clients must trust the renewed certificate again. Setup
  refuses to replace an untracked certificate or one changed outside setup.
  Certificate management is independent of the DYMO option and requires CUPS
  to already be installed.
  To adopt an existing certificate, set
  `CUPS_CERTIFICATE_ADOPT_SHA256` to its independently verified fingerprint
  for one run, then remove the setting.
- Media storage is mounted by a systemd mount unit. Setup creates
  `media.holgernauen.de` and `media.local` on the mounted disk and refuses to
  cover a non-empty mountpoint, replace an unmanaged unit, or adopt an
  already-mounted filesystem without its managed unit. The unmounted
  `/srv/media` directory is root-owned so an absent disk cannot silently
  receive files on the system card. A missing disk can make the mount fail
  without preventing the Pi from booting.
- Samba uses the setup user's existing Unix account and its filesystem
  permissions. If the user has no Samba account, setup prompts for an SMB
  password in an interactive terminal; existing SMB passwords remain unchanged.
  See [OPERATIONS.md](./OPERATIONS.md#access-media-over-smb) for details.
  The service requires the configured media filesystem at startup and stops
  when the managed mount unit stops. Setup refuses to overwrite an existing
  unmanaged Samba installation or configuration. Each setup run restarts the
  managed Samba service, interrupting active SMB connections.
- Lyrion Music Server 9.1.1 is installed from the official ARM package after
  checking its pinned SHA-256; Material Skin and ShairTunes2W are enabled
  through its plugin manager. An existing Lyrion package stays at its current
  version. Lyrion is configured to start only when its expected media
  filesystem is mounted.
