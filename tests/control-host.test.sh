#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
cleanup() {
    rm -f "${TEST_DIR}/ssh" "${TEST_DIR}/scp" "${TEST_DIR}/ssh.log" "${TEST_DIR}/scp.log"
    rmdir "${TEST_DIR}"
}
trap cleanup EXIT

cat > "${TEST_DIR}/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/ssh.log"
case "${*: -1}" in
    'hostname -s') printf '%s\n' 'aether-pod-1' ;;
    'printf %s "$HOME"') printf '%s' '/home/pi' ;;
    *setup.sh*) exit "${SETUP_EXIT:-0}" ;;
esac
EOF
cat > "${TEST_DIR}/scp" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "${TEST_DIR}/scp.log"
exit 0
EOF
chmod +x "${TEST_DIR}/ssh" "${TEST_DIR}/scp"
export TEST_DIR
export PATH="${TEST_DIR}:${PATH}"

bash "${REPO_DIR}/scripts/control-host.sh" --host test-pi
[[ "$(tail -n 1 "${TEST_DIR}/ssh.log")" == "-tt test-pi '/home/pi/aether-space-scripts/setup.sh'" ]]
for include in setup-disable-wifi-powersave setup-persistent-journal setup-dymo-labelwriter-450 setup-cups-certificate setup-media-storage setup-samba setup-lyrion; do
    grep -Fxq "${REPO_DIR}/scripts/includes/${include}.sh" "${TEST_DIR}/scp.log"
done
grep -Fxq "${REPO_DIR}/scripts/replace-cups-cert.sh" "${TEST_DIR}/scp.log"
grep -Fxq "${REPO_DIR}/scripts/includes/setup-lyrion-plugins.py" "${TEST_DIR}/scp.log"

bash "${REPO_DIR}/scripts/control-host.sh" --host test-pi --dry-run
[[ "$(tail -n 1 "${TEST_DIR}/ssh.log")" == "-tt test-pi DRY_RUN=true '/home/pi/aether-space-scripts/setup.sh'" ]]

if SETUP_EXIT=23 bash "${REPO_DIR}/scripts/control-host.sh" --host test-pi; then
    echo "Expected a remote setup failure to propagate" >&2
    exit 1
else
    [[ "$?" == 23 ]]
fi
