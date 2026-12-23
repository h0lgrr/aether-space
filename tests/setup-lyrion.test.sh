#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "${TEST_DIR}"' EXIT
mkdir "${TEST_DIR}/bin"
sed -e "s|/var/lib/aether-space|${TEST_DIR}/state|g" \
    -e "s|/etc/systemd/system/lyrionmusicserver.service.d/90-aether-media.conf|${TEST_DIR}/lyrion/90-aether-media.conf|" \
    -e "s|/usr/sbin/squeezeboxserver|${TEST_DIR}/unmanaged-server|" \
    "${REPO_DIR}/scripts/includes/setup-lyrion.sh" > "${TEST_DIR}/lyrion.sh"
cat > "${TEST_DIR}/driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
source "${TEST_DIR}/lyrion.sh"
SCRIPT_DIR="${TEST_DIR}"
SETUP_LYRION="${SETUP_LYRION:-true}"
SETUP_MEDIA_STORAGE="${SETUP_MEDIA_STORAGE:-true}"
MEDIA_DISK_UUID="6bd1e6f6-3d09-44a2-b4ef-3ea17c822448"
DRY_RUN="${DRY_RUN:-false}"
run() { if [[ "${DRY_RUN}" == true ]]; then echo '[DRY-RUN]'; else "$@"; fi; }
setupLyrion
EOF
cat > "${TEST_DIR}/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/sudo.log"
case "$1" in
    install)
        if [[ "$2" == -d ]]; then
            for arg in "$@"; do dest="$arg"; done
            mkdir -p "${dest}"
        else
            mkdir -p "$(dirname "$6")"
            cp "$5" "$6"
        fi
        ;;
    touch) shift; touch "$@" ;;
    systemctl) [[ "${MOCK_SYSTEMCTL_FAIL:-false}" != true ]] ;;
    apt) [[ "${MOCK_APT_FAIL:-false}" != true ]] ;;
    *) echo "Unexpected sudo command: $*" >&2; exit 1 ;;
esac
EOF
cat > "${TEST_DIR}/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
[[ "${MOCK_MOUNT_MISSING:-false}" != true ]]
EOF
cat > "${TEST_DIR}/bin/dpkg" <<'EOF'
#!/usr/bin/env bash
echo "${MOCK_ARCH:-arm64}"
EOF
cat > "${TEST_DIR}/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_PACKAGES:-installed example}"
EOF
cat > "${TEST_DIR}/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == -fsSL ]]; then
    printf 'fake package' > "$4"
else
    [[ "${MOCK_SERVER_DOWN:-false}" != true ]]
fi
EOF
cat > "${TEST_DIR}/bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
[[ "${MOCK_BAD_CHECKSUM:-false}" != true ]]
EOF
cat > "${TEST_DIR}/bin/python3" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/python.log"
if [[ "$2" == apply ]]; then
    [[ "${MOCK_PLUGIN_FAIL:-false}" != true ]] || exit 1
    echo "${MOCK_PLUGIN_RESULT:-changed}"
fi
EOF
chmod +x "${TEST_DIR}/bin/"*
export TEST_DIR
export PATH="${TEST_DIR}/bin:${PATH}"

DRY_RUN=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq 'Would verify the media mount' "${TEST_DIR}/output"
if MOCK_MOUNT_MISSING=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected an absent media mount to stop Lyrion setup' >&2
    exit 1
fi
if MOCK_PACKAGES='installed logitechmediaserver' bash "${TEST_DIR}/driver" \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a legacy LMS package to require manual migration' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/lyrion/90-aether-media.conf" ]]

if MOCK_BAD_CHECKSUM=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a bad package checksum to stop installation' >&2
    exit 1
fi
if grep -Fq 'apt install' "${TEST_DIR}/sudo.log"; then
    echo 'The package must not be installed after a checksum failure' >&2
    exit 1
fi

bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ "$(head -n 1 "${TEST_DIR}/lyrion/90-aether-media.conf")" == \
   '# Managed by aether-space: Lyrion media dependency' ]]
grep -Fxq 'BindsTo=srv-media.mount' "${TEST_DIR}/lyrion/90-aether-media.conf"
grep -Fxq 'ConditionPathIsMountPoint=/srv/media' "${TEST_DIR}/lyrion/90-aether-media.conf"
grep -Fxq 'ExecStartPre=/usr/bin/findmnt --noheadings --output TARGET --source UUID=6bd1e6f6-3d09-44a2-b4ef-3ea17c822448 --mountpoint /srv/media' "${TEST_DIR}/lyrion/90-aether-media.conf"
grep -Fq 'apt install -y ' "${TEST_DIR}/sudo.log"
grep -Fxq 'systemctl restart lyrionmusicserver.service' "${TEST_DIR}/sudo.log"
grep -Fq 'setup-lyrion-plugins.py verify' "${TEST_DIR}/python.log"
[[ -f "${TEST_DIR}/state/lyrion-music-server" ]]

rm -f "${TEST_DIR}/sudo.log"
MOCK_PACKAGES='installed lyrionmusicserver' MOCK_PLUGIN_RESULT=unchanged \
    bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
if grep -Eq 'apt install|systemctl restart|systemctl daemon-reload' "${TEST_DIR}/sudo.log"; then
    echo 'An unchanged Lyrion setup must not reinstall or restart' >&2
    exit 1
fi
SETUP_LYRION=false bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'systemctl disable --now lyrionmusicserver.service' "${TEST_DIR}/sudo.log"
[[ -f "${TEST_DIR}/state/lyrion-music-server" ]]
