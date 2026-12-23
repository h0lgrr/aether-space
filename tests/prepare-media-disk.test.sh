#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "${TEST_DIR}"' EXIT
mkdir "${TEST_DIR}/bin"
touch "${TEST_DIR}/fake-disk" "${TEST_DIR}/fake-partition"
sed -e 's|-b "${device}"|-e "${TEST_DIR}/fake-disk"|' \
    -e 's|-b "${partitions}"|-e "${TEST_DIR}/fake-partition"|' \
    "${REPO_DIR}/scripts/prepare-media-disk.sh" > "${TEST_DIR}/prepare.sh"
cat > "${TEST_DIR}/bin/id" <<'EOF'
#!/usr/bin/env bash
echo 0
EOF
cat > "${TEST_DIR}/bin/lsblk" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    '-dnro TYPE /dev/sda') echo disk ;;
    '-dnro TRAN /dev/sda') echo "${MOCK_TRAN:-usb}" ;;
    '-nrpo MOUNTPOINTS /dev/sda') [[ "${MOCK_MOUNTED:-false}" != true ]] || echo /mounted ;;
    '-dnro MAJ:MIN,SIZE,MODEL,SERIAL,TRAN /dev/sda')
        if [[ "${MOCK_CHANGED:-false}" == true && -e "${TEST_DIR}/identity-seen" ]]; then
            echo '8:0 4T different serial usb'
        else
            echo '8:0 4T Toshiba serial usb'
        fi
        touch "${TEST_DIR}/identity-seen"
        ;;
    '-nrpo NAME,TYPE /dev/sda') printf '/dev/sda disk\n/dev/sda1 part\n' ;;
    '-o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,FSTYPE,UUID,MOUNTPOINTS /dev/sda')
        echo '/dev/sda 4T Toshiba serial usb'
        ;;
    *) echo "Unexpected lsblk invocation: $*" >&2; exit 1 ;;
esac
EOF
for command_name in parted mkfs.ext4 udevadm; do
    cat > "${TEST_DIR}/bin/${command_name}" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$0")" "$*" >> "${TEST_DIR}/operations"
EOF
done
cat > "${TEST_DIR}/bin/blkid" <<'EOF'
#!/usr/bin/env bash
echo 'e409b39a-3529-4c70-8b16-f8df74eb2fc7'
EOF
chmod +x "${TEST_DIR}/bin/"*
export TEST_DIR
export PATH="${TEST_DIR}/bin:${PATH}"

bash "${TEST_DIR}/prepare.sh" --dry-run /dev/sda > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/operations" ]]
grep -Fq 'No partitions or filesystems were changed' "${TEST_DIR}/output"

if printf 'no\n' | bash "${TEST_DIR}/prepare.sh" /dev/sda > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected confirmation refusal to stop formatting' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/operations" ]]

if MOCK_MOUNTED=true bash "${TEST_DIR}/prepare.sh" --dry-run /dev/sda > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a mounted disk to be rejected' >&2
    exit 1
fi
if MOCK_TRAN=sata bash "${TEST_DIR}/prepare.sh" --dry-run /dev/sda > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a non-USB disk to be rejected' >&2
    exit 1
fi
rm -f "${TEST_DIR}/identity-seen"
if printf 'FORMAT /dev/sda\n' | MOCK_CHANGED=true bash "${TEST_DIR}/prepare.sh" /dev/sda \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a changed disk identity to stop formatting' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/operations" ]]

printf 'FORMAT /dev/sda\n' | bash "${TEST_DIR}/prepare.sh" /dev/sda > "${TEST_DIR}/output"
grep -Fxq 'parted --script /dev/sda mklabel gpt mkpart primary ext4 1MiB 100%' "${TEST_DIR}/operations"
grep -Fxq 'mkfs.ext4 -m 0 -L aether-media /dev/sda1' "${TEST_DIR}/operations"
grep -Fxq 'UUID=e409b39a-3529-4c70-8b16-f8df74eb2fc7' "${TEST_DIR}/output"
