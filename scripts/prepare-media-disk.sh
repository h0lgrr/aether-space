#!/usr/bin/env bash
set -euo pipefail

show_help() {
    cat <<'EOF'
Usage: sudo bash prepare-media-disk.sh [--dry-run] /dev/sdX

Explicitly erase one unmounted USB disk and create one GPT/ext4 partition.
This destroys ALL data and partitions on the selected disk.
The normal setup script never runs this command.
EOF
}

dry_run=false
if [[ "${1:-}" == --help && "$#" -eq 1 ]]; then
    show_help
    exit 0
fi
if [[ "${1:-}" == --dry-run ]]; then
    dry_run=true
    shift
fi
if [[ "$#" -ne 1 || ! "$1" =~ ^/dev/sd[a-z]+$ ]]; then
    show_help >&2
    exit 2
fi
if [[ "$(id -u)" != 0 ]]; then
    echo 'Error: run this script as root on the target Pi.' >&2
    exit 1
fi
device="$1"
for command_name in lsblk parted mkfs.ext4 udevadm blkid; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        printf 'Error: required command not found: %s\n' "${command_name}" >&2
        exit 1
    fi
done

check_disk() {
    if [[ ! -b "${device}" ]] ||
       [[ "$(lsblk -dnro TYPE "${device}")" != disk ]] ||
       [[ "$(lsblk -dnro TRAN "${device}")" != usb ]]; then
        echo 'Error: the selected device must be a USB block disk.' >&2
        return 1
    fi
    local mounts
    mounts=$(lsblk -nrpo MOUNTPOINTS "${device}")
    if [[ -n "${mounts//[[:space:]]/}" ]]; then
        echo 'Error: the disk or one of its descendants is mounted or in use as swap.' >&2
        return 1
    fi
}

check_disk
identity=$(lsblk -dnro MAJ:MIN,SIZE,MODEL,SERIAL,TRAN "${device}")
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,FSTYPE,UUID,MOUNTPOINTS "${device}"
if [[ "${dry_run}" == true ]]; then
    echo '[DRY-RUN] No partitions or filesystems were changed.'
    exit 0
fi

printf 'ALL data on %s will be erased. Type "FORMAT %s" to continue: ' "${device}" "${device}"
if ! IFS= read -r answer || [[ "${answer}" != "FORMAT ${device}" ]]; then
    echo 'Cancelled; no disk changes were made.' >&2
    exit 1
fi
check_disk
if [[ "$(lsblk -dnro MAJ:MIN,SIZE,MODEL,SERIAL,TRAN "${device}")" != "${identity}" ]]; then
    echo 'Error: the disk identity changed while waiting for confirmation.' >&2
    exit 1
fi

parted --script "${device}" mklabel gpt mkpart primary ext4 1MiB 100%
udevadm settle
partitions=$(lsblk -nrpo NAME,TYPE "${device}" | awk '$2 == "part" { print $1 }')
if [[ -z "${partitions}" || "${partitions}" == *$'\n'* || ! -b "${partitions}" ]]; then
    echo 'Error: expected exactly one new partition; no filesystem was created.' >&2
    exit 1
fi
mkfs.ext4 -m 0 -L aether-media "${partitions}"
uuid=$(blkid -s UUID -o value "${partitions}")
if [[ ! "${uuid}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
    echo 'Error: could not read the new ext4 UUID.' >&2
    exit 1
fi
printf 'Created ext4 filesystem on %s.\nUUID=%s\n' "${partitions}" "${uuid}"
echo 'Keep the UUID for the persistent mount configuration.'
