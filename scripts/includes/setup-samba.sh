setupSamba() {
    local config="/etc/samba/smb.conf"
    local dropin="/etc/systemd/system/smbd.service.d/90-aether-media.conf"
    local config_marker="# Managed by aether-space: Samba media shares"
    local dropin_marker="# Managed by aether-space: Samba media dependency"

    case "${SETUP_SAMBA}" in
        true|false) ;;
        *) echo 'Error: SETUP_SAMBA must be true or false.' >&2; exit 1 ;;
    esac

    if [[ "${SETUP_SAMBA}" == false ]]; then
        if [[ ! -L "${config}" && -f "${config}" && "$(head -n 1 "${config}")" == "${config_marker}" &&
              ! -L "${dropin}" && -f "${dropin}" && "$(head -n 1 "${dropin}")" == "${dropin_marker}" ]]; then
            run sudo systemctl disable --now smbd.service
            echo 'Managed Samba service disabled; configuration, accounts and media are retained.'
        else
            echo 'No managed Samba service to disable; existing services are unchanged.'
        fi
        return
    fi

    if [[ -L "${config}" || ( -e "${config}" && ! -f "${config}" ) ||
          -L "${dropin}" || ( -e "${dropin}" && ! -f "${dropin}" ) ]]; then
        echo 'Error: Samba configuration and service override must be regular files.' >&2
        exit 1
    fi
    if [[ "${SETUP_MEDIA_STORAGE}" != true ]]; then
        echo 'Error: Samba media shares require SETUP_MEDIA_STORAGE=true.' >&2
        exit 1
    fi
    if [[ ! "${MEDIA_DISK_UUID}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        echo 'Error: MEDIA_DISK_UUID must be an ext4 filesystem UUID.' >&2
        exit 1
    fi
    if [[ -f "${dropin}" && "$(head -n 1 "${dropin}")" != "${dropin_marker}" ]]; then
        echo 'Error: unmanaged Samba service override was left unchanged.' >&2
        exit 1
    fi
    if [[ -f "${config}" && "$(head -n 1 "${config}")" != "${config_marker}" ]]; then
        echo 'Error: unmanaged Samba configuration was left unchanged.' >&2
        exit 1
    fi
    if [[ "${DRY_RUN}" == true ]]; then
        echo '[DRY-RUN] Would verify the media mount, install Samba and configure two authenticated media shares.'
        echo '[DRY-RUN] Would prompt for an SMB password only if the setup user has no Samba account.'
        return
    fi

    local disk_uuid admin_user directory packages installed=false
    disk_uuid=$(printf '%s' "${MEDIA_DISK_UUID}" | tr '[:upper:]' '[:lower:]')
    admin_user="${SUDO_USER:-$(id -un)}"
    if [[ ! "${admin_user}" =~ ^[a-z_][a-z0-9_-]*[$]?$ || "${admin_user}" == root ]]; then
        echo 'Error: the setup user must be a non-root local account with a valid Unix username.' >&2
        exit 1
    fi
    if ! findmnt -rn --source "UUID=${disk_uuid}" --mountpoint /srv/media >/dev/null; then
        echo 'Error: the expected media filesystem is not mounted at /srv/media.' >&2
        exit 1
    fi
    for directory in /srv/media/media.holgernauen.de /srv/media/media.local; do
        if [[ -L "${directory}" || ! -d "${directory}" ]] ||
           ! sudo -u "${admin_user}" test -w "${directory}"; then
            printf 'Error: %s must be a regular directory writable by %s.\n' "${directory}" "${admin_user}" >&2
            exit 1
        fi
    done
    packages=$(dpkg-query -W -f='${db:Status-Status} ${binary:Package}\n')
    if grep -Fxq 'installed samba' <<< "${packages}"; then
        installed=true
    fi
    if [[ "${installed}" == true && ! -f "${config}" ]]; then
        echo 'Error: Samba is already installed without a managed configuration; review it manually.' >&2
        exit 1
    fi
    if [[ "${installed}" == false ]]; then
        sudo apt install -y samba
        sudo systemctl stop smbd.service
    fi

    (
        local temp_config temp_dropin
        temp_config=$(mktemp)
        temp_dropin=$(mktemp)
        trap 'rm -f "${temp_config}" "${temp_dropin}"' EXIT
        cat > "${temp_config}" <<EOF
${config_marker}
[global]
    server role = standalone server
    server min protocol = SMB2
    map to guest = Never
    load printers = no
    disable spoolss = yes

[media.holgernauen.de]
    path = /srv/media/media.holgernauen.de
    valid users = ${admin_user}
    guest ok = no
    read only = no
    create mask = 0644
    directory mask = 0755

[media.local]
    path = /srv/media/media.local
    valid users = ${admin_user}
    guest ok = no
    read only = no
    create mask = 0644
    directory mask = 0755
EOF
        cat > "${temp_dropin}" <<EOF
${dropin_marker}
[Unit]
BindsTo=srv-media.mount
After=srv-media.mount
ConditionPathIsMountPoint=/srv/media

[Service]
ExecStartPre=/usr/bin/findmnt --noheadings --output TARGET --source UUID=${disk_uuid} --mountpoint /srv/media
EOF
        sudo testparm -s "${temp_config}" >/dev/null
        if ! cmp -s "${temp_dropin}" "${dropin}"; then
            sudo install -D -m 0644 "${temp_dropin}" "${dropin}"
        fi
        if ! cmp -s "${temp_config}" "${config}"; then
            sudo install -D -m 0644 "${temp_config}" "${config}"
        fi
    )

    local samba_accounts account_line account_name account_exists attempted=false retry
    while true; do
        account_exists=false
        if ! samba_accounts=$(sudo pdbedit -L); then
            echo 'Error: could not list Samba accounts; cannot safely create or retry the account.' >&2
            exit 1
        fi
        while IFS= read -r account_line; do
            [[ "${account_line}" == *:* ]] || continue
            account_name=$(printf '%s' "${account_line%%:*}" | LC_ALL=C tr '[:upper:]' '[:lower:]')
            if [[ "${account_name}" == "${admin_user}" ]]; then
                account_exists=true
                break
            fi
        done <<< "${samba_accounts}"
        if [[ "${account_exists}" == true ]]; then
            if [[ "${attempted}" == true ]]; then
                echo 'Error: the Samba account appeared after the failed attempt; check it before rerunning setup.' >&2
                exit 1
            fi
            printf 'Existing Samba account for %s retained; its password was not changed.\n' "${admin_user}"
            break
        fi
        if [[ ! -t 0 ]]; then
            printf 'Error: an interactive terminal is required to create the Samba account for %s.\n' "${admin_user}" >&2
            exit 1
        fi
        printf 'Create an SMB password for %s (this does not change the Unix password).\n' "${admin_user}"
        if sudo smbpasswd -a "${admin_user}"; then
            break
        fi
        attempted=true
        echo 'Error: failed to create the Samba account.' >&2
        printf 'Try again? [y/N] ' >&2
        if ! IFS= read -r retry; then
            echo 'Error: no response; Samba account setup aborted.' >&2
            exit 1
        fi
        case "${retry}" in
            y|Y|yes|YES) ;;
            *) echo 'Samba account setup aborted; rerun setup to try again.' >&2; exit 1 ;;
        esac
    done

    # Reload and restart even when the configuration is unchanged, so a
    # previously interrupted setup cannot leave an older service active.
    sudo systemctl daemon-reload
    sudo systemctl enable smbd.service
    sudo systemctl restart smbd.service
    if ! sudo systemctl is-active --quiet smbd.service; then
        echo 'Error: Samba did not become active; check the media mount and smbd service.' >&2
        exit 1
    fi
    printf 'Samba shares are active for %s.\n' "${admin_user}"
}
