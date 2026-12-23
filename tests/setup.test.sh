#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
cleanup() {
    rm -f "${TEST_DIR}/setup.sh" "${TEST_DIR}/sudo" "${TEST_DIR}/hostname" \
        "${TEST_DIR}/sbin/iw" "${TEST_DIR}/sbin/lpinfo" "${TEST_DIR}/sbin/lpstat" \
        "${TEST_DIR}/sudo.log" "${TEST_DIR}/output" "${TEST_DIR}/powersave.conf" "${TEST_DIR}/wifi-link-target" \
        "${TEST_DIR}/cupsd.conf" \
        "${TEST_DIR}/includes/all.sh" "${TEST_DIR}/includes/config.sh" \
        "${TEST_DIR}/includes/tools.sh" "${TEST_DIR}/includes/setup-disable-wifi-powersave.sh" \
        "${TEST_DIR}/includes/setup-persistent-journal.sh" \
        "${TEST_DIR}/includes/setup-dymo-labelwriter-450.sh" "${TEST_DIR}/includes/setup-cups-certificate.sh" \
        "${TEST_DIR}/includes/setup-media-storage.sh" \
        "${TEST_DIR}/includes/setup-samba.sh" \
        "${TEST_DIR}/includes/setup-lyrion.sh" \
        "${TEST_DIR}/includes/setup-squeezelite.sh" \
        "${TEST_DIR}/configs/config.default.env" "${TEST_DIR}/configs/config.other.env" \
        "${TEST_DIR}/configs/config.aether-print.env" "${TEST_DIR}/configs/config.aether-print-child.env" \
        "${TEST_DIR}/configs/config.print.tmp" \
        "${TEST_DIR}/state/dymo-labelwriter-450" \
        "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf"
    if [[ -d "${TEST_DIR}/journald.conf.d" ]]; then
        rmdir "${TEST_DIR}/journald.conf.d"
    fi
    if [[ -d "${TEST_DIR}/state" ]]; then
        rmdir "${TEST_DIR}/state"
    fi
    rmdir "${TEST_DIR}/includes" "${TEST_DIR}/configs" "${TEST_DIR}/sbin" "${TEST_DIR}"
}
trap cleanup EXIT
mkdir "${TEST_DIR}/includes" "${TEST_DIR}/configs" "${TEST_DIR}/sbin"
cp "${REPO_DIR}/scripts/includes/"*.sh "${TEST_DIR}/includes/"
sed 's/^DNS_DOMAIN=.*/DNS_DOMAIN="speedport.ip"/' \
    "${REPO_DIR}/scripts/configs/config.default.env" > "${TEST_DIR}/configs/config.default.env"
printf '%s\n' 'SETUP_PERSISTENT_JOURNAL=true' 'SETUP_DYMO_LABELWRITER_450=false' \
    'SETUP_CUPS_CERTIFICATE=false' > "${TEST_DIR}/configs/config.aether-print.env"
cp "${REPO_DIR}/scripts/setup.sh" "${TEST_DIR}/setup.sh"
sed "s|/etc/NetworkManager/conf.d/powersave.conf|${TEST_DIR}/powersave.conf|" \
    "${REPO_DIR}/scripts/includes/setup-disable-wifi-powersave.sh" \
    > "${TEST_DIR}/includes/setup-disable-wifi-powersave.sh"
sed "s|/etc/systemd/journald.conf.d|${TEST_DIR}/journald.conf.d|" \
    "${REPO_DIR}/scripts/includes/setup-persistent-journal.sh" \
    > "${TEST_DIR}/includes/setup-persistent-journal.sh"
sed -e "s|/var/lib/aether-space|${TEST_DIR}/state|" \
    -e "s|/etc/cups/cupsd.conf|${TEST_DIR}/cupsd.conf|" \
    "${REPO_DIR}/scripts/includes/setup-dymo-labelwriter-450.sh" \
    > "${TEST_DIR}/includes/setup-dymo-labelwriter-450.sh"
printf '%s\n' 'ServerAlias previous.local # existing alias' 'ServerAlias legacy.local' > "${TEST_DIR}/cupsd.conf"

cat > "${TEST_DIR}/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/sudo.log"
case "$1" in
    sh|mkdir|rm|touch|cmp|awk|iw|lpinfo|lpstat) PATH="${TEST_DIR}/sbin:${PATH}" "$@" ;;
    bash) [[ "${FAIL_CERT:-false}" != true ]] ;;
    journalctl) [[ "${FAIL_FLUSH:-false}" != true ]] ;;
    systemctl)
        if [[ "$*" == 'systemctl restart systemd-journald' ]]; then
            [[ "${FAIL_RESTART:-false}" != true ]]
        fi
        ;;
esac
EOF
cat > "${TEST_DIR}/hostname" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${TEST_HOST:-other}"
EOF
cat > "${TEST_DIR}/sbin/iw" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "dev" ]]; then
    if [[ "${FAIL_DISCOVERY:-false}" == true ]]; then
        exit 1
    fi
    if [[ "${NO_WIFI:-false}" != true ]]; then
        printf 'phy#0\n\tInterface wlan0\nphy#1\n\tInterface wlan1\n'
    fi
elif [[ "${FAIL_IW:-false}" == true ]]; then
    exit 1
fi
EOF
cat > "${TEST_DIR}/sbin/lpinfo" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == '--include-schemes usb -v' ]]; then
    case "${MOCK_USB:-one}" in
        one) echo 'direct usb://DYMO/LabelWriter%20450?serial=123' ;;
        multiple)
            echo 'direct usb://DYMO/LabelWriter%20450?serial=123'
            echo 'direct usb://DYMO/LabelWriter%20450?serial=456'
            ;;
        turbo) echo 'direct usb://DYMO/LabelWriter%20450%20Turbo?serial=123' ;;
    esac
elif [[ "$*" == '-m' && "${MOCK_DRIVER:-present}" == present ]]; then
    echo 'dymo:0/cups/model/lw450.ppd DYMO LabelWriter 450'
fi
EOF
cat > "${TEST_DIR}/sbin/lpstat" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == '-e' ]]; then
    if [[ "${QUEUE_EXISTS:-false}" == true ]]; then
        echo DYMO_LabelWriter_450
    fi
    exit 0
fi
[[ "${QUEUE_EXISTS:-false}" == true ]]
EOF
chmod +x "${TEST_DIR}/sudo" "${TEST_DIR}/hostname" "${TEST_DIR}/sbin/iw" \
    "${TEST_DIR}/sbin/lpinfo" "${TEST_DIR}/sbin/lpstat"
export TEST_DIR
export PATH="${TEST_DIR}:${PATH}"

DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/powersave.conf" && ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq 'Would set Wi-Fi power saving to off' "${TEST_DIR}/output"

bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/powersave.conf")" == $'[connection]\nwifi.powersave = 2' ]]
grep -Fxq 'nmcli general reload conf' "${TEST_DIR}/sudo.log"
grep -Fxq 'apt install -y iw' "${TEST_DIR}/sudo.log"
grep -Fxq 'iw dev' "${TEST_DIR}/sudo.log"
grep -Fxq 'iw dev wlan0 set power_save off' "${TEST_DIR}/sudo.log"
grep -Fxq 'iw dev wlan1 set power_save off' "${TEST_DIR}/sudo.log"
if grep -Fq 'printer-driver-dymo' "${TEST_DIR}/sudo.log"; then
    echo 'Printer packages must not be installed on other hosts' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/journald.conf.d" ]]

printf '%s\n' 'existing settings' > "${TEST_DIR}/powersave.conf"
bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/powersave.conf")" == 'existing settings' ]]
grep -Fq 'left unchanged' "${TEST_DIR}/output"

if NO_WIFI=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail when no Wi-Fi interfaces are found' >&2
    exit 1
fi
grep -Fq 'no Wi-Fi interfaces found' "${TEST_DIR}/output"

if FAIL_IW=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail when disabling power saving fails' >&2
    exit 1
fi

if FAIL_DISCOVERY=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail when Wi-Fi discovery fails' >&2
    exit 1
fi

printf '%s\n' 'SETUP_DISABLE_WIFI_POWERSAVE=false' > "${TEST_DIR}/configs/config.other.env"
rm -f "${TEST_DIR}/sudo.log"
DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" && "$(cat "${TEST_DIR}/powersave.conf")" == 'existing settings' ]]
grep -Fq 'Would set Wi-Fi power saving to on' "${TEST_DIR}/output"

bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1
[[ "$(cat "${TEST_DIR}/powersave.conf")" == 'existing settings' ]]
grep -Fq 'differs from the setup-generated file' "${TEST_DIR}/output"
grep -Fxq 'iw dev wlan0 set power_save on' "${TEST_DIR}/sudo.log"
grep -Fxq 'iw dev wlan1 set power_save on' "${TEST_DIR}/sudo.log"

printf '[connection]\nwifi.powersave = 2\n' > "${TEST_DIR}/powersave.conf"
rm -f "${TEST_DIR}/sudo.log"
bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
if [[ -e "${TEST_DIR}/powersave.conf" ]]; then
    echo 'Expected matching Wi-Fi configuration to be removed' >&2
    exit 1
fi
grep -Fxq 'nmcli general reload conf' "${TEST_DIR}/sudo.log"
grep -Fxq 'iw dev wlan0 set power_save on' "${TEST_DIR}/sudo.log"

printf '[connection]\nwifi.powersave = 2\n' > "${TEST_DIR}/wifi-link-target"
ln -s "${TEST_DIR}/wifi-link-target" "${TEST_DIR}/powersave.conf"
NO_WIFI=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1
[[ -L "${TEST_DIR}/powersave.conf" && -f "${TEST_DIR}/wifi-link-target" ]]
grep -Fq 'is a symlink and was left unchanged' "${TEST_DIR}/output"
grep -Fq 'no Wi-Fi interfaces found' "${TEST_DIR}/output"
rm -f "${TEST_DIR}/powersave.conf"

printf '%s\n' 'SETUP_DISABLE_WIFI_POWERSAVE=invalid' > "${TEST_DIR}/configs/config.other.env"
if bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to reject an invalid Wi-Fi option' >&2
    exit 1
fi
grep -Fq 'SETUP_DISABLE_WIFI_POWERSAVE must be true or false' "${TEST_DIR}/output"
rm -f "${TEST_DIR}/configs/config.other.env"

rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" && ! -e "${TEST_DIR}/journald.conf.d" ]]
grep -Fq 'sudo systemctl restart systemd-journald' "${TEST_DIR}/output"
grep -Fq 'sudo journalctl --flush' "${TEST_DIR}/output"
if grep -Fq 'printer-driver-dymo' "${TEST_DIR}/output"; then
    echo 'Printer setup must be disabled in the host configuration' >&2
    exit 1
fi
TEST_HOST=aether-print-child DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fq 'sudo systemctl restart systemd-journald' "${TEST_DIR}/output"
if grep -Fq 'printer-driver-dymo' "${TEST_DIR}/output"; then
    echo 'Child must inherit the disabled printer setting' >&2
    exit 1
fi

TEST_HOST=aether-print bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf")" == \
   $'[Journal]\nStorage=persistent\nSystemMaxUse=100M' ]]
grep -Fxq 'systemctl restart systemd-journald' "${TEST_DIR}/sudo.log"
grep -Fxq 'journalctl --flush' "${TEST_DIR}/sudo.log"
if grep -Fq 'printer-driver-dymo' "${TEST_DIR}/sudo.log"; then
    echo 'Printer setup must remain disabled on aether-print' >&2
    exit 1
fi

if TEST_HOST=aether-print FAIL_FLUSH=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail if journal flushing fails' >&2
    exit 1
fi
if TEST_HOST=aether-print FAIL_RESTART=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail if journald cannot restart' >&2
    exit 1
fi

sed 's/SETUP_PERSISTENT_JOURNAL=true/SETUP_PERSISTENT_JOURNAL=false/' \
    "${TEST_DIR}/configs/config.aether-print.env" > "${TEST_DIR}/configs/config.print.tmp"
mv "${TEST_DIR}/configs/config.print.tmp" "${TEST_DIR}/configs/config.aether-print.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq 'Storage=volatile' "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf")" == \
   $'[Journal]\nStorage=persistent\nSystemMaxUse=100M' ]]
TEST_HOST=aether-print bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf")" == \
   $'[Journal]\nStorage=volatile' ]]
grep -Fxq 'systemctl restart systemd-journald' "${TEST_DIR}/sudo.log"
if grep -Fxq 'journalctl --flush' "${TEST_DIR}/sudo.log"; then
    echo 'Disabled journaling must not flush logs into persistent storage' >&2
    exit 1
fi
printf '%s\n' 'SETUP_PERSISTENT_JOURNAL=true' 'SETUP_DYMO_LABELWRITER_450=false' \
    'SETUP_CUPS_CERTIFICATE=false' > "${TEST_DIR}/configs/config.aether-print.env"
TEST_HOST=aether-print bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf")" == \
   $'[Journal]\nStorage=persistent\nSystemMaxUse=100M' ]]

sed 's/SETUP_DYMO_LABELWRITER_450=false/SETUP_DYMO_LABELWRITER_450=true/' \
    "${TEST_DIR}/configs/config.aether-print.env" > "${TEST_DIR}/configs/config.print.tmp"
mv "${TEST_DIR}/configs/config.print.tmp" "${TEST_DIR}/configs/config.aether-print.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq 'sudo apt install -y cups printer-driver-dymo avahi-daemon' "${TEST_DIR}/output"
grep -Fq 'Would detect the DYMO LabelWriter 450' "${TEST_DIR}/output"

TEST_HOST=aether-print bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'apt install -y cups printer-driver-dymo avahi-daemon' "${TEST_DIR}/sudo.log"
grep -Fxq 'systemctl enable --now cups avahi-daemon' "${TEST_DIR}/sudo.log"
grep -Fxq 'lpadmin -p DYMO_LabelWriter_450 -E -v usb://DYMO/LabelWriter%20450?serial=123 -m dymo:0/cups/model/lw450.ppd -D DYMO LabelWriter 450 -o printer-is-shared=true' "${TEST_DIR}/sudo.log"
grep -Fxq "usermod -a -G lpadmin ${SUDO_USER:-$(id -un)}" "${TEST_DIR}/sudo.log"
grep -Fxq 'cupsctl --share-printers --no-remote-any --remote-admin WebInterface=yes ServerAlias=previous.local legacy.local aether-print.speedport.ip' "${TEST_DIR}/sudo.log"

rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print QUEUE_EXISTS=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'lpadmin -p DYMO_LabelWriter_450 -E -v usb://DYMO/LabelWriter%20450?serial=123 -o printer-is-shared=true' "${TEST_DIR}/sudo.log"
if grep -Fxq 'lpinfo -m' "${TEST_DIR}/sudo.log"; then
    echo 'Existing printer settings must not be replaced' >&2
    exit 1
fi

for usb in none multiple turbo; do
    if TEST_HOST=aether-print MOCK_USB="${usb}" bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
        echo "Expected setup to reject USB devices: ${usb}" >&2
        exit 1
    fi
    grep -Fq 'expected exactly one USB DYMO LabelWriter 450' "${TEST_DIR}/output"
done
if TEST_HOST=aether-print MOCK_DRIVER=missing bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail without the DYMO driver' >&2
    exit 1
fi
grep -Fq 'could not identify exactly one DYMO LabelWriter 450 CUPS driver' "${TEST_DIR}/output"

sed 's/SETUP_DYMO_LABELWRITER_450=true/SETUP_DYMO_LABELWRITER_450=false/' \
    "${TEST_DIR}/configs/config.aether-print.env" > "${TEST_DIR}/configs/config.print.tmp"
mv "${TEST_DIR}/configs/config.print.tmp" "${TEST_DIR}/configs/config.aether-print.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print QUEUE_EXISTS=true DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq 'Would pause the managed DYMO printer queue' "${TEST_DIR}/output"
TEST_HOST=aether-print QUEUE_EXISTS=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'cupsdisable -r Disabled by aether-space setup DYMO_LabelWriter_450' "${TEST_DIR}/sudo.log"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print QUEUE_EXISTS=false bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fq 'Managed DYMO printer queue not found' "${TEST_DIR}/output"
if grep -Fq 'cupsdisable' "${TEST_DIR}/sudo.log"; then
    echo 'A missing printer queue must not be paused' >&2
    exit 1
fi

sed 's/SETUP_DYMO_LABELWRITER_450=false/SETUP_DYMO_LABELWRITER_450=true/' \
    "${TEST_DIR}/configs/config.aether-print.env" > "${TEST_DIR}/configs/config.print.tmp"
mv "${TEST_DIR}/configs/config.print.tmp" "${TEST_DIR}/configs/config.aether-print.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print QUEUE_EXISTS=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'lpadmin -p DYMO_LabelWriter_450 -E -v usb://DYMO/LabelWriter%20450?serial=123 -o printer-is-shared=true' "${TEST_DIR}/sudo.log"

rm -f "${TEST_DIR}/state/dymo-labelwriter-450" "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print-child bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'systemctl restart systemd-journald' "${TEST_DIR}/sudo.log"
grep -Fxq 'apt install -y cups printer-driver-dymo avahi-daemon' "${TEST_DIR}/sudo.log"

printf '%s\n' 'SETUP_PERSISTENT_JOURNAL=false' 'SETUP_DYMO_LABELWRITER_450=false' \
    > "${TEST_DIR}/configs/config.aether-print-child.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=aether-print-child QUEUE_EXISTS=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ "$(cat "${TEST_DIR}/journald.conf.d/80-aether-persistent.conf")" == \
   $'[Journal]\nStorage=volatile' ]]
grep -Fxq 'cupsdisable -r Disabled by aether-space setup DYMO_LabelWriter_450' "${TEST_DIR}/sudo.log"
if grep -Fq 'printer-driver-dymo' "${TEST_DIR}/sudo.log"; then
    echo 'Child config must override the inherited printer setting' >&2
    exit 1
fi

printf '%s\n' 'SETUP_PERSISTENT_JOURNAL=true' 'SETUP_DYMO_LABELWRITER_450=true' \
    > "${TEST_DIR}/configs/config.other.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'systemctl restart systemd-journald' "${TEST_DIR}/sudo.log"
grep -Fxq 'apt install -y cups printer-driver-dymo avahi-daemon' "${TEST_DIR}/sudo.log"
grep -Fxq 'cupsctl --share-printers --no-remote-any --remote-admin WebInterface=yes ServerAlias=previous.local legacy.local other.speedport.ip' "${TEST_DIR}/sudo.log"

printf '%s\n' 'ServerAlias previous.local other.speedport.ip' > "${TEST_DIR}/cupsd.conf"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq 'cupsctl --share-printers --no-remote-any --remote-admin WebInterface=yes ServerAlias=previous.local other.speedport.ip' "${TEST_DIR}/sudo.log"

rm -f "${TEST_DIR}/cupsd.conf"
if TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to fail if CUPS aliases cannot be read' >&2
    exit 1
fi

printf '%s\n' 'SETUP_DYMO_LABELWRITER_450=true' 'DNS_DOMAIN="invalid domain"' \
    > "${TEST_DIR}/configs/config.other.env"
if TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to reject an invalid CUPS hostname' >&2
    exit 1
fi
grep -Fq 'invalid hostname or DNS domain' "${TEST_DIR}/output"

printf '%s\n' 'SETUP_CUPS_CERTIFICATE=true' \
    'CUPS_CERTIFICATE_ADOPT_SHA256="AA:BB"' > "${TEST_DIR}/configs/config.other.env"
rm -f "${TEST_DIR}/sudo.log"
TEST_HOST=other DRY_RUN=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/sudo.log" ]]
grep -Fq -- '--ensure other.speedport.ip AA:BB' "${TEST_DIR}/output"
TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output"
grep -Fxq "bash ${TEST_DIR}/replace-cups-cert.sh --ensure other.speedport.ip AA:BB" "${TEST_DIR}/sudo.log"
if TEST_HOST=other FAIL_CERT=true bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected CUPS certificate management failure to stop setup' >&2
    exit 1
fi

printf '%s\n' 'SETUP_CUPS_CERTIFICATE=invalid' > "${TEST_DIR}/configs/config.other.env"
if TEST_HOST=other bash "${TEST_DIR}/setup.sh" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected setup to reject an invalid CUPS certificate option' >&2
    exit 1
fi
grep -Fq 'SETUP_CUPS_CERTIFICATE must be true or false' "${TEST_DIR}/output"
