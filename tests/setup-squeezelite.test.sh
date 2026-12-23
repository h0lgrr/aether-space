#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
cleanup() {
    rm -f "${TEST_DIR}/setup.sh" "${TEST_DIR}/driver" "${TEST_DIR}/bin/sudo" \
        "${TEST_DIR}/bin/dpkg-query" "${TEST_DIR}/bin/amixer" "${TEST_DIR}/bin/systemctl" \
        "${TEST_DIR}/proc/Audio/usbid" "${TEST_DIR}/etc/squeezelite" "${TEST_DIR}/etc/squeezelite.service" \
        "${TEST_DIR}/proc/card1/usbid" "${TEST_DIR}/proc/card1/id" "${TEST_DIR}/proc/card2/usbid" \
        "${TEST_DIR}/state/squeezelite" "${TEST_DIR}/installed" "${TEST_DIR}/started" "${TEST_DIR}/calls" \
        "${TEST_DIR}/output"
    if [[ -d "${TEST_DIR}/proc/card1/pcm3p" ]]; then rmdir "${TEST_DIR}/proc/card1/pcm3p"; fi
    rmdir "${TEST_DIR}/proc/card1/pcm2p" "${TEST_DIR}/proc/card1" "${TEST_DIR}/proc/card2" \
        "${TEST_DIR}/proc/Audio" "${TEST_DIR}/proc" "${TEST_DIR}/bin" \
        "${TEST_DIR}/etc" "${TEST_DIR}/state" "${TEST_DIR}"
}
trap cleanup EXIT
mkdir -p "${TEST_DIR}/bin" "${TEST_DIR}/proc/Audio" "${TEST_DIR}/proc/card1/pcm2p" \
    "${TEST_DIR}/proc/card2" "${TEST_DIR}/etc" "${TEST_DIR}/state"
printf '001f:0b23\n' > "${TEST_DIR}/proc/Audio/usbid"
printf '001f:0b23\n' > "${TEST_DIR}/proc/card1/usbid"
printf 'Audio\n' > "${TEST_DIR}/proc/card1/id"
sed -e "s|/var/lib/aether-space|${TEST_DIR}/state|g" \
    -e "s|/etc/default/squeezelite|${TEST_DIR}/etc/squeezelite|g" \
    -e "s|/etc/systemd/system/squeezelite.service|${TEST_DIR}/etc/squeezelite.service|g" \
    -e "s|/proc/asound/|${TEST_DIR}/proc/|g" \
    "${REPO_DIR}/scripts/includes/setup-squeezelite.sh" > "${TEST_DIR}/setup.sh"
cat > "${TEST_DIR}/driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
source "${TEST_DIR}/setup.sh"
CURRENT_HOST=aether-pod-teufel
SETUP_SQUEEZELITE="${SETUP_SQUEEZELITE:-true}"
SQUEEZELITE_SERVER=aether-cast.speedport.ip
SQUEEZELITE_AUDIO_CARD="${SQUEEZELITE_AUDIO_CARD-Audio}"
SQUEEZELITE_USB_ID="${SQUEEZELITE_USB_ID-001f:0b23}"
SQUEEZELITE_MIXER="${SQUEEZELITE_MIXER-Headset}"
USB_AUDIO_INITIAL_VOLUME="${USB_AUDIO_INITIAL_VOLUME:-25}"
DRY_RUN="${DRY_RUN:-false}"
run() { if [[ "${DRY_RUN}" == true ]]; then echo '[DRY-RUN]'; else "$@"; fi; }
setupSqueezelite
EOF
cat > "${TEST_DIR}/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/calls"
case "$1" in
    amixer) [[ "${FAIL_SET_VOLUME:-false}" != true ]] ;;
    apt)
        printf '# package default\n' > "${TEST_DIR}/etc/squeezelite"
        touch "${TEST_DIR}/installed"
        ;;
    install)
        if [[ "$2" != -d ]]; then cp "$4" "$5"; fi
        ;;
    touch) shift; touch "$@" ;;
    systemctl) if [[ "$*" == 'systemctl enable --now squeezelite.service' ]]; then touch "${TEST_DIR}/started"; fi ;;
    *) exit 1 ;;
esac
EOF
cat > "${TEST_DIR}/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
if [[ -e "${TEST_DIR}/installed" ]]; then
    echo 'installed squeezelite'
fi
EOF
cat > "${TEST_DIR}/bin/amixer" <<'EOF'
#!/usr/bin/env bash
case "${MOCK_MIXERS:-one}" in
    fail) exit 1 ;;
    none) echo "Simple mixer control 'Mic',0"; echo '  Capabilities: cvolume' ;;
    *)
        echo "Simple mixer control 'PCM',0"
        echo '  Capabilities: pvolume pswitch'
        if [[ "${MOCK_MIXERS:-one}" == multiple ]]; then
            echo "Simple mixer control 'Speaker',1"
            echo '  Capabilities: pvolume'
        fi
        ;;
esac
EOF
cat > "${TEST_DIR}/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == 'is-active --quiet squeezelite.service' && -e "${TEST_DIR}/started" ]]
EOF
chmod +x "${TEST_DIR}/bin/"*
export TEST_DIR PATH="${TEST_DIR}/bin:${PATH}"

DRY_RUN=true bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/calls" ]]
grep -Fq 'hardware volume to 25%' "${TEST_DIR}/output"

if USB_AUDIO_INITIAL_VOLUME=101 bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected an invalid USB audio volume to be rejected' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/calls" ]]

rm "${TEST_DIR}/proc/card1/usbid"
if SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected no USB sound card to be rejected' >&2
    exit 1
fi
grep -Fq 'expected exactly one USB sound card; found 0' "${TEST_DIR}/output"
printf '001f:0b23\n' > "${TEST_DIR}/proc/card1/usbid"
printf '1234:5678\n' > "${TEST_DIR}/proc/card2/usbid"
if SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected multiple USB sound cards to be rejected' >&2
    exit 1
fi
grep -Fq 'expected exactly one USB sound card; found 2' "${TEST_DIR}/output"
rm "${TEST_DIR}/proc/card2/usbid"
rmdir "${TEST_DIR}/proc/card1/pcm2p"
if SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a card without playback devices to be rejected' >&2
    exit 1
fi
grep -Fq 'expected exactly one USB playback device; found 0' "${TEST_DIR}/output"
mkdir "${TEST_DIR}/proc/card1/pcm2p" "${TEST_DIR}/proc/card1/pcm3p"
if SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected multiple playback devices to be rejected' >&2
    exit 1
fi
grep -Fq 'expected exactly one USB playback device; found 2' "${TEST_DIR}/output"
rmdir "${TEST_DIR}/proc/card1/pcm3p"
for mixers in none multiple fail; do
    if MOCK_MIXERS="${mixers}" SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= \
        bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
        echo "Expected ${mixers} mixer controls to be rejected" >&2
        exit 1
    fi
done
[[ ! -e "${TEST_DIR}/calls" ]]

printf 'ffff:ffff\n' > "${TEST_DIR}/proc/Audio/usbid"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a different USB adapter to be rejected' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/calls" ]]
printf '001f:0b23\n' > "${TEST_DIR}/proc/Audio/usbid"

printf 'user configuration\n' > "${TEST_DIR}/etc/squeezelite"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected unmanaged configuration to be rejected' >&2
    exit 1
fi
[[ "$(cat "${TEST_DIR}/etc/squeezelite")" == 'user configuration' ]]
rm "${TEST_DIR}/etc/squeezelite"

bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'amixer -c Audio set Headset playback 25%' "${TEST_DIR}/calls"
grep -Fxq 'apt install -y squeezelite' "${TEST_DIR}/calls"
grep -Fxq 'systemctl daemon-reload' "${TEST_DIR}/calls"
grep -Fxq 'ExecStart=/usr/bin/squeezelite -n aether-pod-teufel -o plughw:CARD=Audio,DEV=0 -s aether-cast.speedport.ip' "${TEST_DIR}/etc/squeezelite.service"

rm "${TEST_DIR}/calls"
USB_AUDIO_INITIAL_VOLUME=42 bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'amixer -c Audio set Headset playback 42%' "${TEST_DIR}/calls"
if grep -Eq 'apt install|systemctl restart' "${TEST_DIR}/calls"; then
    echo 'An unchanged player must not reinstall or restart' >&2
    exit 1
fi

printf 'changed outside setup\n' > "${TEST_DIR}/etc/squeezelite.service"
if bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected modified unmanaged configuration to be rejected' >&2
    exit 1
fi
[[ "$(cat "${TEST_DIR}/etc/squeezelite.service")" == 'changed outside setup' ]]
SETUP_SQUEEZELITE=false bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'systemctl disable --now squeezelite.service' "${TEST_DIR}/calls"

rm "${TEST_DIR}/state/squeezelite" "${TEST_DIR}/etc/squeezelite" \
    "${TEST_DIR}/etc/squeezelite.service" "${TEST_DIR}/installed" "${TEST_DIR}/started" "${TEST_DIR}/calls"
SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'amixer -c Audio set PCM,0 playback 25%' "${TEST_DIR}/calls"
grep -Fxq 'ExecStart=/usr/bin/squeezelite -n aether-pod-teufel -o plughw:CARD=Audio,DEV=2 -s aether-cast.speedport.ip' "${TEST_DIR}/etc/squeezelite.service"
rm "${TEST_DIR}/calls"
SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= bash "${TEST_DIR}/driver" > "${TEST_DIR}/output"
grep -Fxq 'amixer -c Audio set PCM,0 playback 25%' "${TEST_DIR}/calls"
if grep -Eq 'apt install|systemctl restart' "${TEST_DIR}/calls"; then
    echo 'An unchanged automatically detected player must not reinstall or restart' >&2
    exit 1
fi
rm "${TEST_DIR}/calls"
if MOCK_MIXERS=none SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= \
    bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected missing mixer on a managed player to be rejected' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/calls" ]]
if FAIL_SET_VOLUME=true SQUEEZELITE_AUDIO_CARD= SQUEEZELITE_USB_ID= SQUEEZELITE_MIXER= \
    bash "${TEST_DIR}/driver" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a volume-setting failure to stop setup' >&2
    exit 1
fi
