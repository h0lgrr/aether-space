setupLyrion() {
    local marker="/var/lib/aether-space/lyrion-music-server"
    local dropin="/etc/systemd/system/lyrionmusicserver.service.d/90-aether-media.conf"
    local dropin_marker="# Managed by aether-space: Lyrion media dependency"

    case "${SETUP_LYRION}" in
        true|false) ;;
        *) echo 'Error: SETUP_LYRION must be true or false.' >&2; exit 1 ;;
    esac
    if [[ "${SETUP_LYRION}" == false ]]; then
        if [[ -f "${marker}" && ! -L "${marker}" ]]; then
            run sudo systemctl disable --now lyrionmusicserver.service
            echo 'Managed Lyrion service disabled; packages, settings and media are retained.'
        else
            echo 'No managed Lyrion service to disable.'
        fi
        return
    fi
    if [[ "${SETUP_MEDIA_STORAGE}" != true ]]; then
        echo 'Error: Lyrion requires SETUP_MEDIA_STORAGE=true.' >&2
        exit 1
    fi
    if [[ ! "${MEDIA_DISK_UUID}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        echo 'Error: MEDIA_DISK_UUID must be an ext4 filesystem UUID.' >&2
        exit 1
    fi
    if [[ -L "${dropin}" || ( -e "${dropin}" && ! -f "${dropin}" ) ]]; then
        echo 'Error: the Lyrion systemd override is not a regular file.' >&2
        exit 1
    fi
    if [[ -f "${dropin}" ]] && ! grep -Fxq "${dropin_marker}" "${dropin}"; then
        echo 'Error: an unmanaged Lyrion override already exists; it was left unchanged.' >&2
        exit 1
    fi
    if [[ "${DRY_RUN}" == true ]]; then
        echo '[DRY-RUN] Would verify the media mount, install Lyrion if missing and enable Material Skin and ShairTunes2W.'
        return
    fi

    local disk_uuid packages arch installed=false dropin_changed=false dropin_result plugin_result
    disk_uuid=$(printf '%s' "${MEDIA_DISK_UUID}" | tr '[:upper:]' '[:lower:]')
    if ! findmnt -rn --source "UUID=${disk_uuid}" --mountpoint /srv/media >/dev/null; then
        echo 'Error: the expected media filesystem is not mounted at /srv/media.' >&2
        exit 1
    fi
    for command_name in dpkg-query dpkg curl sha256sum python3; do
        if ! command -v "${command_name}" >/dev/null 2>&1; then
            printf 'Error: required command not found: %s\n' "${command_name}" >&2
            exit 1
        fi
    done
    arch=$(dpkg --print-architecture)
    if [[ "${arch}" != arm64 ]]; then
        printf 'Error: automatic Lyrion installation is only configured for arm64, not %s.\n' "${arch}" >&2
        exit 1
    fi
    packages=$(dpkg-query -W -f='${db:Status-Status} ${binary:Package}\n')
    if grep -Fxq 'installed lyrionmusicserver' <<< "${packages}"; then
        installed=true
    else
        local legacy
        for legacy in logitechmediaserver squeezeboxserver slimserver slimp3 squeezecenter; do
            if grep -Fxq "installed ${legacy}" <<< "${packages}"; then
                printf 'Error: legacy package %s is installed; migration requires manual review.\n' "${legacy}" >&2
                exit 1
            fi
        done
        if [[ -e /usr/sbin/squeezeboxserver ]]; then
            echo 'Error: an unmanaged squeezeboxserver installation exists; it was left unchanged.' >&2
            exit 1
        fi
    fi

    dropin_result=$(
        local temp_unit
        temp_unit=$(mktemp) || exit 1
        trap 'rm -f "${temp_unit}"' EXIT
        if ! printf '%s\n' \
            "${dropin_marker}" \
            '[Unit]' \
            'BindsTo=srv-media.mount' \
            'After=srv-media.mount' \
            'ConditionPathIsMountPoint=/srv/media' \
            '' \
            '[Service]' \
            "ExecStartPre=/usr/bin/findmnt --noheadings --output TARGET --source UUID=${disk_uuid} --mountpoint /srv/media" \
            > "${temp_unit}"; then
            echo 'Error: could not prepare the Lyrion mount dependency.' >&2
            exit 1
        fi
        if cmp -s "${temp_unit}" "${dropin}"; then
            echo unchanged
            exit 0
        fi
        if ! sudo install -D -m 0644 "${temp_unit}" "${dropin}" ||
           ! sudo systemctl daemon-reload; then
            echo 'Error: could not configure the Lyrion mount dependency.' >&2
            exit 1
        fi
        echo changed
    )
    case "${dropin_result}" in
        changed) dropin_changed=true ;;
        unchanged) ;;
        *) echo 'Error: unexpected result while configuring the Lyrion mount dependency.' >&2; exit 1 ;;
    esac

    if [[ "${installed}" == false ]]; then
        (
            local temp_dir package checksum
            temp_dir=$(mktemp -d)
            trap 'rm -f "${temp_dir}/lyrionmusicserver.deb"; rmdir "${temp_dir}"' EXIT
            chmod 0755 "${temp_dir}"
            package="${temp_dir}/lyrionmusicserver.deb"
            checksum="3237ec9a2d514ea9cc1e0044ad4233af87cdad05851ee9df481f3e507a4ce2b5"
            curl -fsSL 'https://downloads.lms-community.org/LyrionMusicServer_v9.1.1/lyrionmusicserver_9.1.1_arm.deb' -o "${package}"
            printf '%s  %s\n' "${checksum}" "${package}" | sha256sum -c -
            chmod 0644 "${package}"
            sudo apt install -y "${package}"
        )
    fi
    sudo install -d -m 0755 /var/lib/aether-space
    sudo touch "${marker}"
    sudo systemctl enable --now lyrionmusicserver.service
    if [[ "${installed}" == true && "${dropin_changed}" == true ]]; then
        sudo systemctl restart lyrionmusicserver.service
    fi

    local attempt
    for ((attempt=0; attempt<60; attempt++)); do
        if curl -fsS --max-time 2 http://127.0.0.1:9000/ >/dev/null 2>&1; then
            break
        fi
        sleep 1
    done
    if [[ "${attempt}" -eq 60 ]]; then
        echo 'Error: Lyrion did not become available on localhost:9000.' >&2
        exit 1
    fi
    plugin_result=$(python3 "${SCRIPT_DIR}/includes/setup-lyrion-plugins.py" apply)
    case "${plugin_result}" in
        changed)
            sudo systemctl restart lyrionmusicserver.service
            for ((attempt=0; attempt<60; attempt++)); do
                if curl -fsS --max-time 2 http://127.0.0.1:9000/ >/dev/null 2>&1; then
                    break
                fi
                sleep 1
            done
            if [[ "${attempt}" -eq 60 ]]; then
                echo 'Error: Lyrion did not become available after the plugin restart.' >&2
                exit 1
            fi
            ;;
        unchanged) ;;
        *) echo 'Error: unexpected result from the Lyrion plugin manager.' >&2; exit 1 ;;
    esac
    python3 "${SCRIPT_DIR}/includes/setup-lyrion-plugins.py" verify
    echo 'Lyrion is available on port 9000. Configure the two media directories in its library settings.'
}
