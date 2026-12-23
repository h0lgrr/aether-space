setupDisableWifiPowersave() {
    local power_save_mode power_save_config="/etc/NetworkManager/conf.d/powersave.conf"
    local wifi_devices wifi_interfaces interface cmp_status

    case "${SETUP_DISABLE_WIFI_POWERSAVE}" in
        true) power_save_mode=off ;;
        false) power_save_mode=on ;;
        *)
            echo 'Error: SETUP_DISABLE_WIFI_POWERSAVE must be true or false.' >&2
            exit 1
            ;;
    esac

    run sudo apt install -y iw
    if [[ "${DRY_RUN}" != true ]]; then
        wifi_devices=$(sudo iw dev)
        wifi_interfaces=$(printf '%s\n' "${wifi_devices}" | awk '$1 == "Interface" { print $2 }')
        if [[ -z "${wifi_interfaces}" && "${SETUP_DISABLE_WIFI_POWERSAVE}" == true ]]; then
            echo 'Error: no Wi-Fi interfaces found; power saving could not be disabled immediately.' >&2
            exit 1
        fi
    fi

    if [[ "${SETUP_DISABLE_WIFI_POWERSAVE}" == true ]]; then
        if [[ ! -e "${power_save_config}" && ! -L "${power_save_config}" ]]; then
            run sudo sh -c 'set -C; umask 077; printf "[connection]\nwifi.powersave = 2\n" > "$1"' _ "${power_save_config}"
        else
            printf 'Existing %s left unchanged; verify that it disables Wi-Fi power saving.\n' "${power_save_config}"
        fi
        run sudo nmcli general reload conf
    elif [[ -L "${power_save_config}" ]]; then
        printf 'Warning: %s is a symlink and was left unchanged; check Wi-Fi settings manually.\n' "${power_save_config}" >&2
    elif [[ -e "${power_save_config}" ]]; then
        if [[ "${DRY_RUN}" == true ]]; then
            printf '[DRY-RUN] Would remove %s only if it matches the setup-generated content, then reload NetworkManager.\n' "${power_save_config}"
        elif sudo cmp -s "${power_save_config}" - <<'EOF'
[connection]
wifi.powersave = 2
EOF
        then
            run sudo rm -- "${power_save_config}"
            run sudo nmcli general reload conf
        else
            cmp_status=$?
            if [[ "${cmp_status}" -ne 1 ]]; then
                printf 'Error: could not compare %s (status %s).\n' "${power_save_config}" "${cmp_status}" >&2
                exit 1
            fi
            printf 'Warning: %s differs from the setup-generated file and was left unchanged.\n' "${power_save_config}" >&2
        fi
    fi

    if [[ "${DRY_RUN}" == true ]]; then
        printf '[DRY-RUN] Would set Wi-Fi power saving to %s on each interface using iw.\n' "${power_save_mode}"
    elif [[ -z "${wifi_interfaces}" ]]; then
        echo 'Warning: no Wi-Fi interfaces found; power saving could not be enabled immediately.' >&2
    else
        while IFS= read -r interface; do
            run sudo iw dev "${interface}" set power_save "${power_save_mode}"
        done <<< "${wifi_interfaces}"
    fi
}
