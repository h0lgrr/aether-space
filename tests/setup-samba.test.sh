#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
cleanup() {
    rm -f "${TEST_DIR}/bin/sudo" "${TEST_DIR}/bin/findmnt" \
        "${TEST_DIR}/bin/dpkg-query" "${TEST_DIR}/samba.sh" "${TEST_DIR}/driver" \
        "${TEST_DIR}/smb.conf" "${TEST_DIR}/dropin.conf" "${TEST_DIR}/sudo.log" \
        "${TEST_DIR}/output" "${TEST_DIR}/smbpasswd-attempted" "${TEST_DIR}/media/media.local/file"
    rmdir "${TEST_DIR}/media/media.local" "${TEST_DIR}/media/media.holgernauen.de" \
        "${TEST_DIR}/media" "${TEST_DIR}/bin" "${TEST_DIR}"
}
trap cleanup EXIT
mkdir -p "${TEST_DIR}/bin" "${TEST_DIR}/media/media.local" "${TEST_DIR}/media/media.holgernauen.de"
sed -e "s|/etc/samba/smb.conf|${TEST_DIR}/smb.conf|g" \
    -e "s|/etc/systemd/system/smbd.service.d/90-aether-media.conf|${TEST_DIR}/dropin.conf|g" \
    -e "s|/srv/media|${TEST_DIR}/media|g" \
    "${REPO_DIR}/scripts/includes/setup-samba.sh" > "${TEST_DIR}/samba.sh"
cat > "${TEST_DIR}/driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
source "${TEST_DIR}/samba.sh"
SETUP_SAMBA="${SETUP_SAMBA:-true}"
SETUP_MEDIA_STORAGE="${SETUP_MEDIA_STORAGE:-true}"
MEDIA_DISK_UUID="${MEDIA_DISK_UUID:-6bd1e6f6-3d09-44a2-b4ef-3ea17c822448}"
DRY_RUN="${DRY_RUN:-false}"
SUDO_USER=pi
run() { if [[ "${DRY_RUN}" == true ]]; then echo '[DRY-RUN]'; else "$@"; fi; }
setupSamba
EOF
cat > "${TEST_DIR}/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/sudo.log"
case "$1" in
    -u) [[ "${MOCK_UNWRITABLE:-false}" != true ]] ;;
    apt) printf 'package default configuration\n' > "${TEST_DIR}/smb.conf" ;;
    testparm) [[ "${MOCK_BAD_CONFIG:-false}" != true ]] ;;
    install) cp "$5" "$6" ;;
    pdbedit)
        [[ "${MOCK_PDBEDIT_FAIL:-false}" != true ]] || exit 1
        if [[ "${MOCK_ACCOUNT_APPEARS:-false}" == true && -f "${TEST_DIR}/smbpasswd-attempted" ]]; then
            echo 'pi:1000:Pi User'
            exit 0
        fi
        printf '%s\n' "${MOCK_ACCOUNTS-pi:1000:Pi User}"
        ;;
    smbpasswd)
        if [[ "${MOCK_SMBPASSWD_FAIL_ONCE:-false}" == true && ! -f "${TEST_DIR}/smbpasswd-attempted" ]]; then
            touch "${TEST_DIR}/smbpasswd-attempted"
            exit 1
        fi
        [[ "${MOCK_SMBPASSWD_FAIL:-false}" != true ]]
        ;;
    systemctl)
        [[ "${MOCK_SERVICE_FAILURE:-false}" != true ]] || exit 1
        if [[ "$2" == is-active ]]; then
            [[ "${MOCK_INACTIVE:-false}" != true ]]
        fi
        ;;
    *) printf 'Unexpected sudo command: %s\n' "$*" >&2; exit 1 ;;
esac
EOF
cat > "${TEST_DIR}/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
[[ "${MOCK_MOUNT_MISSING:-false}" != true ]]
EOF
cat > "${TEST_DIR}/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_PACKAGES:-installed example}"
EOF
chmod +x "${TEST_DIR}/bin/"*
export TEST_DIR PATH="${TEST_DIR}/bin:${PATH}"

DRY_RUN=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" && ! -e "${TEST_DIR}/smb.conf" ]]
grep -Fq 'Would verify the media mount' "${TEST_DIR}/output"

for scenario in 'SETUP_MEDIA_STORAGE=false' 'MEDIA_DISK_UUID=invalid' \
    'MOCK_MOUNT_MISSING=true' 'MOCK_UNWRITABLE=true' 'MOCK_PACKAGES=installed samba'; do
    if env "${scenario}" bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
        printf 'Expected setup to reject %s\n' "${scenario}" >&2
        exit 1
    fi
    [[ ! -e "${TEST_DIR}/smb.conf" ]]
done

printf 'unmanaged configuration\n' > "${TEST_DIR}/smb.conf"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected unmanaged Samba configuration to be protected' >&2
    exit 1
fi
grep -Fxq 'unmanaged configuration' "${TEST_DIR}/smb.conf"
SETUP_SAMBA=false bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
if [[ -f "${TEST_DIR}/sudo.log" ]] && grep -Fq 'disable --now smbd.service' "${TEST_DIR}/sudo.log"; then
    echo 'Unmanaged Samba must not be disabled' >&2
    exit 1
fi
rm -f "${TEST_DIR}/smb.conf" "${TEST_DIR}/sudo.log"

bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq '# Managed by aether-space: Samba media shares' "${TEST_DIR}/smb.conf"
grep -Fxq '[media.holgernauen.de]' "${TEST_DIR}/smb.conf"
grep -Fxq '[media.local]' "${TEST_DIR}/smb.conf"
[[ "$(grep -c '^    valid users = pi$' "${TEST_DIR}/smb.conf")" == 2 ]]
[[ "$(grep -c '^    guest ok = no$' "${TEST_DIR}/smb.conf")" == 2 ]]
[[ "$(grep -c '^    read only = no$' "${TEST_DIR}/smb.conf")" == 2 ]]
grep -Fxq 'BindsTo=srv-media.mount' "${TEST_DIR}/dropin.conf"
grep -Fxq "ExecStartPre=/usr/bin/findmnt --noheadings --output TARGET --source UUID=6bd1e6f6-3d09-44a2-b4ef-3ea17c822448 --mountpoint ${TEST_DIR}/media" "${TEST_DIR}/dropin.conf"
grep -Fxq 'systemctl restart smbd.service' "${TEST_DIR}/sudo.log"

rm -f "${TEST_DIR}/sudo.log"
MOCK_PACKAGES='installed samba' bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
if grep -Eq '^apt |^install ' "${TEST_DIR}/sudo.log"; then
    echo 'An unchanged managed setup must not reinstall Samba or its configuration' >&2
    exit 1
fi
if grep -Fq 'smbpasswd' "${TEST_DIR}/sudo.log"; then
    echo 'Existing Samba passwords must not be changed' >&2
    exit 1
fi

rm -f "${TEST_DIR}/sudo.log"
MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='Pi:1000:Pi User' \
    bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
if grep -Fq 'smbpasswd' "${TEST_DIR}/sudo.log"; then
    echo 'Existing Samba accounts must be matched case-insensitively' >&2
    exit 1
fi

rm -f "${TEST_DIR}/sudo.log"
if MOCK_PACKAGES='installed samba' MOCK_PDBEDIT_FAIL=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected Samba account listing failure to stop setup' >&2
    exit 1
fi
grep -Fq 'could not list Samba accounts' "${TEST_DIR}/output"
if grep -Fq 'smbpasswd' "${TEST_DIR}/sudo.log"; then
    echo 'Account listing failure must not change passwords' >&2
    exit 1
fi

rm -f "${TEST_DIR}/sudo.log"
if MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='pi-other:1001:Other User' \
    bash "${TEST_DIR}/driver" < /dev/null > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a missing account without a terminal to fail' >&2
    exit 1
fi
grep -Fq 'interactive terminal is required' "${TEST_DIR}/output"
if grep -Fq 'smbpasswd' "${TEST_DIR}/sudo.log"; then
    echo 'A missing terminal must not invoke smbpasswd' >&2
    exit 1
fi

run_with_terminal() {
    python3 -c '
import os
import pty
import subprocess
import sys
master, slave = pty.openpty()
try:
    os.write(master, (os.environ.get("MOCK_REPLY", "n") + "\n").encode())
    result = subprocess.run(["bash", sys.argv[1]], stdin=slave)
finally:
    os.close(slave)
    os.close(master)
sys.exit(result.returncode)
' "${TEST_DIR}/driver"
}
rm -f "${TEST_DIR}/sudo.log"
MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='pi-other:1001:Other User' \
    run_with_terminal > "${TEST_DIR}/output" 2>&1
grep -Fxq 'smbpasswd -a pi' "${TEST_DIR}/sudo.log"
grep -Fq 'Create an SMB password for pi' "${TEST_DIR}/output"

rm -f "${TEST_DIR}/sudo.log"
if MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='' MOCK_SMBPASSWD_FAIL=true \
    run_with_terminal > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected password creation failure to stop setup' >&2
    exit 1
fi
grep -Fq 'failed to create the Samba account' "${TEST_DIR}/output"
grep -Fq 'Samba account setup aborted' "${TEST_DIR}/output"
if grep -Fq 'systemctl restart smbd.service' "${TEST_DIR}/sudo.log"; then
    echo 'Password creation failure must not restart Samba' >&2
    exit 1
fi

rm -f "${TEST_DIR}/sudo.log" "${TEST_DIR}/smbpasswd-attempted"
MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='' MOCK_SMBPASSWD_FAIL_ONCE=true MOCK_REPLY=y \
    run_with_terminal > "${TEST_DIR}/output" 2>&1
[[ "$(grep -c '^smbpasswd -a pi$' "${TEST_DIR}/sudo.log")" == 2 ]]
[[ "$(grep -c '^pdbedit -L$' "${TEST_DIR}/sudo.log")" == 2 ]]
grep -Fq 'Try again?' "${TEST_DIR}/output"
grep -Fxq 'systemctl restart smbd.service' "${TEST_DIR}/sudo.log"

rm -f "${TEST_DIR}/sudo.log" "${TEST_DIR}/smbpasswd-attempted"
if MOCK_PACKAGES='installed samba' MOCK_ACCOUNTS='' MOCK_SMBPASSWD_FAIL_ONCE=true \
    MOCK_ACCOUNT_APPEARS=true MOCK_REPLY=y run_with_terminal > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected an account appearing after failure to stop setup' >&2
    exit 1
fi
[[ "$(grep -c '^smbpasswd -a pi$' "${TEST_DIR}/sudo.log")" == 1 ]]
grep -Fq 'account appeared after the failed attempt' "${TEST_DIR}/output"

touch "${TEST_DIR}/media/media.local/file"
SETUP_SAMBA=false bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'systemctl disable --now smbd.service' "${TEST_DIR}/sudo.log"
[[ -f "${TEST_DIR}/media/media.local/file" && -f "${TEST_DIR}/smb.conf" ]]

rm -f "${TEST_DIR}/sudo.log"
if MOCK_PACKAGES='installed samba' MOCK_BAD_CONFIG=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected invalid Samba configuration to fail validation' >&2
    exit 1
fi
if grep -Fq 'systemctl restart smbd.service' "${TEST_DIR}/sudo.log"; then
    echo 'Invalid configuration must not restart Samba' >&2
    exit 1
fi
if MOCK_PACKAGES='installed samba' MOCK_INACTIVE=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected inactive Samba service to fail setup' >&2
    exit 1
fi
grep -Fq 'Samba did not become active' "${TEST_DIR}/output"
