#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "${TEST_DIR}"' EXIT
mkdir "${TEST_DIR}/bin"
sed -e "s|/srv/media|${TEST_DIR}/media|g" \
    -e "s|/etc/systemd/system/srv-media.mount|${TEST_DIR}/srv-media.mount|" \
    "${REPO_DIR}/scripts/includes/setup-media-storage.sh" > "${TEST_DIR}/storage.sh"
cat > "${TEST_DIR}/driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
source "${TEST_DIR}/storage.sh"
SETUP_MEDIA_STORAGE="${SETUP_MEDIA_STORAGE:-true}"
MEDIA_DISK_UUID="${MEDIA_DISK_UUID:-6bd1e6f6-3d09-44a2-b4ef-3ea17c822448}"
DRY_RUN="${DRY_RUN:-false}"
run() { if [[ "${DRY_RUN}" == true ]]; then printf '%s\n' '[DRY-RUN]'; else "$@"; fi; }
setupMediaStorage
EOF
cat > "${TEST_DIR}/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/sudo.log"
case "$1" in
    blkid)
        if [[ "$2" == -U ]]; then
            [[ "${MOCK_MISSING:-false}" != true ]] || exit 1
            echo /dev/fake1
        else
            echo "${MOCK_FS:-ext4}"
        fi
        ;;
    find) shift; exec find "$@" ;;
    install)
        if [[ "$2" == -d ]]; then
            for arg in "$@"; do dest="$arg"; done
            mkdir -p "${dest}"
        else
            cp "$4" "$5"
        fi
        ;;
    systemctl)
        if [[ "$2" == enable ]]; then
            touch "${TEST_DIR}/mounted"
        fi
        ;;
    -u) shift 2; "$@" ;;
    *) echo "Unexpected sudo command: $*" >&2; exit 1 ;;
esac
EOF
cat > "${TEST_DIR}/bin/mountpoint" <<'EOF'
#!/usr/bin/env bash
[[ -e "${TEST_DIR}/mounted" ]]
EOF
cat > "${TEST_DIR}/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
echo "${MOCK_UUID:-6bd1e6f6-3d09-44a2-b4ef-3ea17c822448}"
EOF
chmod +x "${TEST_DIR}/bin/"*
export TEST_DIR
export PATH="${TEST_DIR}/bin:${PATH}"

DRY_RUN=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" && ! -e "${TEST_DIR}/media" ]]
grep -Fq 'Would verify ext4 UUID' "${TEST_DIR}/output"

if MEDIA_DISK_UUID=invalid bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected invalid UUID to fail' >&2
    exit 1
fi
if MOCK_MISSING=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a missing disk to fail' >&2
    exit 1
fi
if MOCK_FS=exfat bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a non-ext4 disk to fail' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/srv-media.mount" ]]

mkdir "${TEST_DIR}/media"
touch "${TEST_DIR}/media/existing"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a nonempty unmounted directory to be protected' >&2
    exit 1
fi
[[ -f "${TEST_DIR}/media/existing" && ! -e "${TEST_DIR}/srv-media.mount" ]]
rm -f "${TEST_DIR}/media/existing"

printf 'User-managed unit\n' > "${TEST_DIR}/srv-media.mount"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected an unmanaged systemd unit to be protected' >&2
    exit 1
fi
grep -Fxq 'User-managed unit' "${TEST_DIR}/srv-media.mount"
rm -f "${TEST_DIR}/srv-media.mount"

touch "${TEST_DIR}/mounted"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a pre-existing unmanaged mount to be protected' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/srv-media.mount" ]]
rm -f "${TEST_DIR}/mounted"

bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'What=/dev/disk/by-uuid/6bd1e6f6-3d09-44a2-b4ef-3ea17c822448' "${TEST_DIR}/srv-media.mount"
[[ -d "${TEST_DIR}/media/media.holgernauen.de" && -d "${TEST_DIR}/media/media.local" ]]
touch "${TEST_DIR}/media/media.local/existing"
rm -f "${TEST_DIR}/sudo.log"
bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ -f "${TEST_DIR}/media/media.local/existing" ]]
if grep -Fxq 'systemctl daemon-reload' "${TEST_DIR}/sudo.log"; then
    echo 'An unchanged mount unit must not be reinstalled' >&2
    exit 1
fi
if MOCK_UUID=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa bash "${TEST_DIR}/driver" \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a different mounted filesystem to be rejected' >&2
    exit 1
fi
SETUP_MEDIA_STORAGE=false bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'systemctl disable srv-media.mount' "${TEST_DIR}/sudo.log"
[[ -f "${TEST_DIR}/media/media.local/existing" && -f "${TEST_DIR}/srv-media.mount" ]]
