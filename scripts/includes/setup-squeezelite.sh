setupSqueezelite() {
    local marker="/var/lib/aether-space/squeezelite"
    local unit="/etc/systemd/system/squeezelite.service"
    local header="# Managed by aether-space: Squeezelite player"

    case "${SETUP_SQUEEZELITE}" in
        true|false) ;;
        *) echo 'Error: SETUP_SQUEEZELITE must be true or false.' >&2; exit 1 ;;
    esac
    if [[ "${SETUP_SQUEEZELITE}" == false ]]; then
        if [[ -f "${marker}" && ! -L "${marker}" ]]; then
            run sudo systemctl disable --now squeezelite.service
            echo 'Managed Squeezelite player disabled; package and settings are retained.'
        fi
        return
    fi

    if [[ ! "${CURRENT_HOST}" =~ ^[[:alnum:]][[:alnum:].-]*$ ||
          ! "${SQUEEZELITE_SERVER}" =~ ^[[:alnum:]][[:alnum:].-]*$ ||
          ( -n "${SQUEEZELITE_AUDIO_CARD}" && ! "${SQUEEZELITE_AUDIO_CARD}" =~ ^[[:alnum:]_-]+$ ) ||
          ( -n "${SQUEEZELITE_USB_ID}" && ! "${SQUEEZELITE_USB_ID}" =~ ^[[:xdigit:]]{4}:[[:xdigit:]]{4}$ ) ||
          ( -z "${SQUEEZELITE_AUDIO_CARD}" && -n "${SQUEEZELITE_USB_ID}" ) ||
          ( -n "${SQUEEZELITE_MIXER}" && ! "${SQUEEZELITE_MIXER}" =~ ^[[:alnum:]_.\ -]+(,[0-9]+)?$ ) ||
          ! "${USB_AUDIO_INITIAL_VOLUME}" =~ ^([0-9]|[1-9][0-9]|100)$ ]]; then
        echo 'Error: invalid Squeezelite player configuration.' >&2
        exit 1
    fi
    if [[ "${DRY_RUN}" == true ]]; then
        echo "[DRY-RUN] Would detect or verify USB audio, install Squeezelite and configure ${CURRENT_HOST} for ${SQUEEZELITE_SERVER}."
        echo "[DRY-RUN] Would set the playback hardware volume to ${USB_AUDIO_INITIAL_VOLUME}%."
        return
    fi

    local packages installed=false managed=false usb_id
    local audio_card="${SQUEEZELITE_AUDIO_CARD}" mixer="${SQUEEZELITE_MIXER}" audio_device=0
    local card_path path card_count=0 device_count=0
    if [[ -L "${marker}" || ( -e "${marker}" && ! -f "${marker}" ) ||
          -L "${unit}" || ( -e "${unit}" && ! -f "${unit}" ) ]]; then
        echo 'Error: Squeezelite state or service is not a regular file.' >&2
        exit 1
    fi
    packages=$(dpkg-query -W -f='${db:Status-Status} ${binary:Package}\n')
    if grep -Fxq 'installed squeezelite' <<< "${packages}"; then
        installed=true
    fi
    if [[ -f "${marker}" ]]; then
        managed=true
    elif [[ "${installed}" == true || -e "${unit}" || -e /etc/default/squeezelite ]]; then
        echo 'Error: an unmanaged Squeezelite installation or configuration exists; it was left unchanged.' >&2
        exit 1
    fi
    if [[ -f "${unit}" && "$(head -n 1 "${unit}")" != "${header}" ]]; then
        echo 'Error: unmanaged Squeezelite service was left unchanged.' >&2
        exit 1
    fi

    if [[ -z "${audio_card}" ]]; then
        for path in /proc/asound/card[0-9]*; do
            [[ "${path##*/}" =~ ^card[0-9]+$ && -r "${path}/usbid" ]] || continue
            card_path="${path}"
            ((card_count+=1))
        done
        if [[ "${card_count}" -ne 1 ]]; then
            printf 'Error: expected exactly one USB sound card; found %s.\n' "${card_count}" >&2
            exit 1
        fi
        if [[ ! -r "${card_path}/id" ]]; then
            echo 'Error: the USB sound card has no readable ALSA card ID.' >&2
            exit 1
        fi
        audio_card=$(< "${card_path}/id")
        if [[ ! "${audio_card}" =~ ^[[:alnum:]_-]+$ ]]; then
            echo 'Error: the USB sound card has an invalid ALSA card ID.' >&2
            exit 1
        fi
        for path in "${card_path}"/pcm[0-9]*p; do
            [[ -d "${path}" && "${path##*/}" =~ ^pcm([0-9]+)p$ ]] || continue
            audio_device="${BASH_REMATCH[1]}"
            ((device_count+=1))
        done
        if [[ "${device_count}" -ne 1 ]]; then
            printf 'Error: expected exactly one USB playback device; found %s.\n' "${device_count}" >&2
            exit 1
        fi
        printf 'Detected USB audio card %s, playback device %s.\n' "${audio_card}" "${audio_device}"
    fi
    if [[ ! -r "/proc/asound/${audio_card}/usbid" ]]; then
        echo 'Error: the configured USB audio card is not present.' >&2
        exit 1
    fi
    usb_id=$(tr '[:upper:]' '[:lower:]' < "/proc/asound/${audio_card}/usbid")
    if [[ -n "${SQUEEZELITE_USB_ID}" && "${usb_id}" != "$(printf '%s' "${SQUEEZELITE_USB_ID}" | tr '[:upper:]' '[:lower:]')" ]]; then
        printf 'Error: USB audio card has ID %s, expected %s.\n' "${usb_id}" "${SQUEEZELITE_USB_ID}" >&2
        exit 1
    fi
    if ! command -v amixer >/dev/null 2>&1; then
        echo 'Error: amixer is required to set the USB audio volume.' >&2
        exit 1
    fi
    if [[ -z "${mixer}" ]]; then
        local mixer_contents line mixer_name="" mixer_index="" mixer_count=0
        local mixer_header="^Simple mixer control '([^']+)',([0-9]+)$"
        if ! mixer_contents=$(LC_ALL=C amixer -c "${audio_card}" scontents); then
            echo 'Error: could not read USB audio mixer controls.' >&2
            exit 1
        fi
        while IFS= read -r line; do
            if [[ "${line}" =~ ${mixer_header} ]]; then
                mixer_name="${BASH_REMATCH[1]}"
                mixer_index="${BASH_REMATCH[2]}"
            elif [[ -n "${mixer_name}" && "${line}" =~ (^|[[:space:]])pvolume($|[[:space:]]) ]]; then
                mixer="${mixer_name},${mixer_index}"
                ((mixer_count+=1))
                mixer_name=""
            fi
        done <<< "${mixer_contents}"
        if [[ "${mixer_count}" -ne 1 ]]; then
            printf 'Error: expected exactly one hardware playback volume control; found %s. Configure SQUEEZELITE_MIXER explicitly.\n' "${mixer_count}" >&2
            exit 1
        fi
    fi
    sudo amixer -c "${audio_card}" set "${mixer}" playback "${USB_AUDIO_INITIAL_VOLUME}%"
    if [[ "${managed}" == false ]]; then
        sudo install -d -m 0755 /var/lib/aether-space
        sudo touch "${marker}"
        managed=true
    fi
    local unit_changed=false temp_unit
    temp_unit=$(mktemp)
    if ! printf '%s\n' \
        "${header}" \
        '[Unit]' \
        'Description=Aether Squeezelite player' \
        'Wants=network-online.target' \
        'After=network-online.target sound.target' \
        '' \
        '[Service]' \
        "ExecStart=/usr/bin/squeezelite -n ${CURRENT_HOST} -o plughw:CARD=${audio_card},DEV=${audio_device} -s ${SQUEEZELITE_SERVER}" \
        'Restart=on-failure' \
        'RestartSec=5' \
        '' \
        '[Install]' \
        'WantedBy=multi-user.target' > "${temp_unit}"; then
        rm -f "${temp_unit}"
        echo 'Error: could not prepare Squeezelite service.' >&2
        exit 1
    fi
    if ! cmp -s "${temp_unit}" "${unit}"; then
        if ! sudo install -m 0644 "${temp_unit}" "${unit}"; then
            rm -f "${temp_unit}"
            echo 'Error: could not install Squeezelite service.' >&2
            exit 1
        fi
        unit_changed=true
    fi
    rm -f "${temp_unit}"
    if [[ "${unit_changed}" == true ]]; then
        sudo systemctl daemon-reload
    fi
    if [[ "${installed}" == false ]]; then
        sudo apt install -y squeezelite
    fi
    if [[ "${unit_changed}" == true ]] && systemctl is-active --quiet squeezelite.service; then
        sudo systemctl restart squeezelite.service
    fi
    sudo systemctl enable --now squeezelite.service
    systemctl is-active --quiet squeezelite.service
    echo "Squeezelite player ${CURRENT_HOST} is active; confirm its connection in Lyrion."
}
