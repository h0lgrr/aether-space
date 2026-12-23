#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
cleanup() {
    rm -f "${TEST_DIR}/configs/config.default.env" \
        "${TEST_DIR}/configs/config.aether.env" \
        "${TEST_DIR}/configs/config.aether-beacon.env" \
        "${TEST_DIR}/configs/config.aether-beacon-pod3.env" \
        "${TEST_DIR}/configs/config.aether-beacon-pod30.env"
    rmdir "${TEST_DIR}/configs" "${TEST_DIR}"
}
trap cleanup EXIT
mkdir "${TEST_DIR}/configs"

printf '%s\n' 'VALUE=default' 'DEFAULT_ONLY=yes' 'DRY_RUN=false' > "${TEST_DIR}/configs/config.default.env"
printf '%s\n' 'VALUE=aether' 'GENERAL_ONLY=yes' 'DRY_RUN=true' > "${TEST_DIR}/configs/config.aether.env"
printf '%s\n' 'VALUE=beacon' 'BEACON_ONLY=yes' > "${TEST_DIR}/configs/config.aether-beacon.env"
printf '%s\n' 'VALUE=pod3' 'DRY_RUN=false' > "${TEST_DIR}/configs/config.aether-beacon-pod3.env"
printf '%s\n' 'VALUE=wrong' > "${TEST_DIR}/configs/config.aether-beacon-pod30.env"

hostname() { printf '%s\n' "${TEST_HOST}"; }
SCRIPT_DIR="${TEST_DIR}"
unset DRY_RUN
source "${REPO_DIR}/scripts/includes/config.sh"
source "${REPO_DIR}/scripts/includes/tools.sh"

(
    TEST_HOST=aether-beacon-pod3
    start
    [[ "${VALUE}" == pod3 && "${DRY_RUN}" == false && "${DEFAULT_ONLY}" == yes &&
       "${GENERAL_ONLY}" == yes && "${BEACON_ONLY}" == yes ]]
)
(
    TEST_HOST=aether-beacon-pod4
    start
    [[ "${VALUE}" == beacon && "${DRY_RUN}" == true && "${GENERAL_ONLY}" == yes ]]
)
(
    TEST_HOST=other
    start
    [[ "${VALUE}" == default && "${DEFAULT_ONLY}" == yes ]]
)
(
    TEST_HOST=aether-beacon-pod3
    DRY_RUN=true
    start
    [[ "${DRY_RUN}" == true && "${VALUE}" == pod3 ]]
)
(
    TEST_HOST=aether-beacon-pod4
    DRY_RUN=false
    start
    [[ "${DRY_RUN}" == false && "${VALUE}" == beacon ]]
)
for invalid_value in '' invalid; do
    if (
        TEST_HOST=aether
        DRY_RUN="${invalid_value}"
        start
    ); then
        echo "Expected invalid DRY_RUN to fail" >&2
        exit 1
    fi
done
(
    SCRIPT_DIR="${REPO_DIR}/scripts"
    TEST_HOST=aether-cast
    unset DRY_RUN
    start
    [[ "${SETUP_SAMBA}" == true && "${SETUP_MEDIA_STORAGE}" == true ]]
)
(
    SCRIPT_DIR="${REPO_DIR}/scripts"
    TEST_HOST=aether-pod-crxe400
    unset DRY_RUN
    start
    [[ "${SETUP_SQUEEZELITE}" == true && "${SQUEEZELITE_SERVER}" == "aether-cast.${DNS_DOMAIN}" &&
       -z "${SQUEEZELITE_AUDIO_CARD}" && -z "${SQUEEZELITE_USB_ID}" && -z "${SQUEEZELITE_MIXER}" ]]
)
(
    SCRIPT_DIR="${REPO_DIR}/scripts"
    TEST_HOST=aether-pod-teufel
    unset DRY_RUN
    start
    [[ "${SETUP_SQUEEZELITE}" == true && "${SQUEEZELITE_SERVER}" == "aether-cast.${DNS_DOMAIN}" &&
       -z "${SQUEEZELITE_AUDIO_CARD}" && -z "${SQUEEZELITE_USB_ID}" && -z "${SQUEEZELITE_MIXER}" ]]
)
