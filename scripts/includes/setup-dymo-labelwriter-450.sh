setupDymoLabelwriter450() {
    case "${SETUP_DYMO_LABELWRITER_450}" in
        true|false) ;;
        *)
            echo 'Error: SETUP_DYMO_LABELWRITER_450 must be true or false.' >&2
            exit 1
            ;;
    esac

    local state_dir="/var/lib/aether-space"
    local printer_state="${state_dir}/dymo-labelwriter-450"
    if [[ "${SETUP_DYMO_LABELWRITER_450}" == false ]]; then
        if [[ -e "${printer_state}" ]]; then
            if [[ "${DRY_RUN}" == true ]]; then
                echo '[DRY-RUN] Would pause the managed DYMO printer queue if it exists.'
            else
                local printer_queues
                run sudo systemctl is-active --quiet cups
                printer_queues=$(sudo lpstat -e)
                if printf '%s\n' "${printer_queues}" | grep -Fxiq 'DYMO_LabelWriter_450'; then
                    run sudo cupsdisable -r 'Disabled by aether-space setup' DYMO_LabelWriter_450
                else
                    echo 'Managed DYMO printer queue not found; nothing to pause.'
                fi
            fi
        else
            echo 'No managed DYMO printer state found; untracked queues are left unchanged.'
        fi
        return
    fi

    run sudo apt install -y cups printer-driver-dymo avahi-daemon
    run sudo systemctl enable --now cups avahi-daemon

    if [[ "${DRY_RUN}" == true ]]; then
        echo '[DRY-RUN] Would detect the DYMO LabelWriter 450 and configure its CUPS queue.'
    else
        local printer_devices printer_uris printer_models printer_driver
        printer_devices=$(sudo lpinfo --include-schemes usb -v)
        printer_uris=$(printf '%s\n' "${printer_devices}" |
            awk 'tolower($2) ~ /^usb:\/\/dymo\/labelwriter%20450(\?|$)/ { print $2 }')
        if [[ -z "${printer_uris}" || "${printer_uris}" == *$'\n'* ]]; then
            echo 'Error: expected exactly one USB DYMO LabelWriter 450; check its connection and power.' >&2
            exit 1
        fi

        run sudo mkdir -p "${state_dir}"
        run sudo touch "${printer_state}"
        if sudo lpstat -v DYMO_LabelWriter_450 >/dev/null 2>&1; then
            run sudo lpadmin -p DYMO_LabelWriter_450 -E -v "${printer_uris}" \
                -o printer-is-shared=true
        else
            printer_models=$(sudo lpinfo -m)
            printer_driver=$(printf '%s\n' "${printer_models}" |
                awk '$1 ~ /(^|[\/:])lw450[.]ppd([.]gz)?$/ { print $1 }')
            if [[ -z "${printer_driver}" || "${printer_driver}" == *$'\n'* ]]; then
                echo 'Error: could not identify exactly one DYMO LabelWriter 450 CUPS driver.' >&2
                exit 1
            fi
            run sudo lpadmin -p DYMO_LabelWriter_450 -E -v "${printer_uris}" \
                -m "${printer_driver}" -D 'DYMO LabelWriter 450' -o printer-is-shared=true
        fi
    fi

    local cups_alias="${CURRENT_HOST}.${DNS_DOMAIN}"
    if [[ ! "${cups_alias}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
        echo 'Error: invalid hostname or DNS domain for the CUPS web interface.' >&2
        exit 1
    fi

    local admin_user
    admin_user="${SUDO_USER:-$(id -un)}"
    run sudo usermod -a -G lpadmin "${admin_user}"

    if [[ "${DRY_RUN}" == true ]]; then
        printf '[DRY-RUN] Would preserve CUPS server aliases and add %s.\n' "${cups_alias}"
        run sudo cupsctl --share-printers --no-remote-any --remote-admin WebInterface=yes
    else
        local cups_aliases
        cups_aliases=$(sudo awk 'tolower($1) == "serveralias" {
            for (i = 2; i <= NF && $i !~ /^#/; i++) printf "%s ", $i
        }' /etc/cups/cupsd.conf)
        cups_aliases="${cups_aliases% }"
        case " ${cups_aliases} " in
            *" ${cups_alias} "*) ;;
            *) cups_aliases="${cups_aliases:+${cups_aliases} }${cups_alias}" ;;
        esac
        run sudo cupsctl --share-printers --no-remote-any --remote-admin \
            WebInterface=yes "ServerAlias=${cups_aliases}"
    fi
}
