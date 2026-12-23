setupMediaStorage() {
    local mountpoint="/srv/media"
    local unit_file="/etc/systemd/system/srv-media.mount"
    local marker="# Managed by aether-space: media storage"

    case "${SETUP_MEDIA_STORAGE}" in
        true|false) ;;
        *)
            echo 'Error: SETUP_MEDIA_STORAGE must be true or false.' >&2
            exit 1
            ;;
    esac

    if [[ -L "${unit_file}" || ( -e "${unit_file}" && ! -f "${unit_file}" ) ]]; then
        echo 'Error: the media mount unit is not a regular file; it was left unchanged.' >&2
        exit 1
    fi
    if [[ "${SETUP_MEDIA_STORAGE}" == false ]]; then
        if [[ -f "${unit_file}" ]] && grep -Fxq "${marker}" "${unit_file}"; then
            run sudo systemctl disable srv-media.mount
            echo 'Media mount disabled for future boots; any active mount and its contents are retained.'
        else
            echo 'No managed media mount to disable; existing mounts are unchanged.'
        fi
        return
    fi

    if [[ ! "${MEDIA_DISK_UUID}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        echo 'Error: MEDIA_DISK_UUID must be an ext4 filesystem UUID.' >&2
        exit 1
    fi
    if [[ -f "${unit_file}" ]] && ! grep -Fxq "${marker}" "${unit_file}"; then
        echo 'Error: an unmanaged media mount unit already exists; it was left unchanged.' >&2
        exit 1
    fi
    if [[ "${DRY_RUN}" == true ]]; then
        printf '[DRY-RUN] Would verify ext4 UUID %s, enable %s and create the media directories.\n' \
            "${MEDIA_DISK_UUID}" "${unit_file}"
        return
    fi

    local device filesystem current_uuid disk_uuid admin_user admin_group contents
    disk_uuid=$(printf '%s' "${MEDIA_DISK_UUID}" | tr '[:upper:]' '[:lower:]')
    if ! device=$(sudo blkid -U "${disk_uuid}") || [[ -z "${device}" ]]; then
        printf 'Error: no filesystem found with UUID %s.\n' "${MEDIA_DISK_UUID}" >&2
        exit 1
    fi
    if ! filesystem=$(sudo blkid -s TYPE -o value "${device}"); then
        printf 'Error: could not determine the filesystem type for %s.\n' "${device}" >&2
        exit 1
    fi
    if [[ "${filesystem}" != ext4 ]]; then
        printf 'Error: filesystem with UUID %s is not ext4.\n' "${MEDIA_DISK_UUID}" >&2
        exit 1
    fi
    if [[ -L "${mountpoint}" || ( -e "${mountpoint}" && ! -d "${mountpoint}" ) ]]; then
        echo 'Error: the media mountpoint is not a regular directory.' >&2
        exit 1
    fi
    if mountpoint -q "${mountpoint}"; then
        current_uuid=$(findmnt -rn -o UUID --mountpoint "${mountpoint}")
        current_uuid=$(printf '%s' "${current_uuid}" | tr '[:upper:]' '[:lower:]')
        if [[ "${current_uuid}" != "${disk_uuid}" ]]; then
            echo 'Error: a different filesystem is already mounted at /srv/media.' >&2
            exit 1
        fi
        if [[ ! -f "${unit_file}" ]]; then
            echo 'Error: an unmanaged filesystem is already mounted at /srv/media; unmount it before setup.' >&2
            exit 1
        fi
    else
        if [[ -d "${mountpoint}" ]]; then
            if ! contents=$(sudo find "${mountpoint}" -mindepth 1 -maxdepth 1 -print -quit); then
                echo 'Error: could not inspect the unmounted media directory.' >&2
                exit 1
            fi
            if [[ -n "${contents}" ]]; then
                echo 'Error: /srv/media contains files and is not mounted; refusing to hide them.' >&2
                exit 1
            fi
        fi
        sudo install -d -o root -g root -m 0755 "${mountpoint}"
    fi

    (
        local temp_unit
        temp_unit=$(mktemp)
        trap 'rm -f "${temp_unit}"' EXIT
        cat > "${temp_unit}" <<EOF
${marker}
[Unit]
Description=Aether media disk

[Mount]
What=/dev/disk/by-uuid/${disk_uuid}
Where=${mountpoint}
Type=ext4
Options=defaults

[Install]
WantedBy=multi-user.target
EOF
        if ! cmp -s "${temp_unit}" "${unit_file}"; then
            sudo install -m 0644 "${temp_unit}" "${unit_file}"
            sudo systemctl daemon-reload
        fi
    )
    sudo systemctl enable --now srv-media.mount
    if ! mountpoint -q "${mountpoint}"; then
        echo 'Error: media filesystem is not mounted; no directories were created.' >&2
        exit 1
    fi
    current_uuid=$(findmnt -rn -o UUID --mountpoint "${mountpoint}")
    current_uuid=$(printf '%s' "${current_uuid}" | tr '[:upper:]' '[:lower:]')
    if [[ "${current_uuid}" != "${disk_uuid}" ]]; then
        echo 'Error: mounted media filesystem has an unexpected UUID.' >&2
        exit 1
    fi

    admin_user="${SUDO_USER:-$(id -un)}"
    admin_group=$(id -gn "${admin_user}")
    local directory
    for directory in "${mountpoint}/media.holgernauen.de" "${mountpoint}/media.local"; do
        if [[ -L "${directory}" || ( -e "${directory}" && ! -d "${directory}" ) ]]; then
            printf 'Error: %s is not a regular directory.\n' "${directory}" >&2
            exit 1
        fi
        if [[ ! -d "${directory}" ]]; then
            sudo install -d -o "${admin_user}" -g "${admin_group}" -m 0755 "${directory}"
        fi
        if ! sudo -u "${admin_user}" test -w "${directory}"; then
            printf 'Error: %s is not writable by %s.\n' "${directory}" "${admin_user}" >&2
            exit 1
        fi
    done
    printf 'Media disk %s is mounted at %s.\n' "${MEDIA_DISK_UUID}" "${mountpoint}"
}
