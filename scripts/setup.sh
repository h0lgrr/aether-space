#!/usr/bin/env bash
set -euo pipefail

show_help() {
    cat <<'EOF'
Usage: ./scripts/setup.sh [--help]

Prepare the Raspberry Pi this script is running on:
  - configure sudo to run without a password
  - update and upgrade installed packages
  - install vim
  - optionally disable Wi-Fi power saving without rebooting
  - optionally enable persistent systemd journal storage
  - optionally configure a shared DYMO LabelWriter 450
  - optionally manage a CUPS TLS certificate
  - optionally mount the media storage disk
  - optionally share the media directories over SMB
  - optionally install Lyrion Music Server and its plugins
  - optionally configure a Squeezelite player

Run this script on the target Raspberry Pi.

Configuration:
  scripts/configs/config.default.env is loaded first, followed by any matching
  host-specific config files. More specific host configs override defaults.
  The DRY_RUN environment variable overrides config-file values:

    DRY_RUN=true ./scripts/setup.sh

Options:
  -h, --help  Show this help and exit
EOF
}

case "${1:-}" in
    -h|--help)
        if [[ "$#" -ne 1 ]]; then
            show_help >&2
            exit 2
        fi
        show_help
        exit 0
        ;;
    "")
        ;;
    *)
        printf 'Unknown argument: %s\n' "$1" >&2
        show_help >&2
        exit 2
        ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ALL_INCLUDES="${SCRIPT_DIR}/includes/all.sh"
source "${ALL_INCLUDES}"
source "${SCRIPT_DIR}/includes/setup-disable-wifi-powersave.sh"
source "${SCRIPT_DIR}/includes/setup-persistent-journal.sh"
source "${SCRIPT_DIR}/includes/setup-dymo-labelwriter-450.sh"
source "${SCRIPT_DIR}/includes/setup-cups-certificate.sh"
source "${SCRIPT_DIR}/includes/setup-media-storage.sh"
source "${SCRIPT_DIR}/includes/setup-samba.sh"
source "${SCRIPT_DIR}/includes/setup-lyrion.sh"
source "${SCRIPT_DIR}/includes/setup-squeezelite.sh"

start

# Disable password prompt for sudo
run sudo raspi-config nonint do_sudo_pass 1

# Update system
run sudo apt update
run sudo apt upgrade -y

# Setup basic tools
run sudo apt install -y vim

setupDisableWifiPowersave
setupPersistentJournal
setupDymoLabelwriter450
setupCupsCertificate
setupMediaStorage
setupSamba
setupLyrion
setupSqueezelite

run echo "Setup done!"

