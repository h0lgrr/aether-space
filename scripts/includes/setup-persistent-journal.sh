setupPersistentJournal() {
    case "${SETUP_PERSISTENT_JOURNAL}" in
        true|false) ;;
        *)
            echo 'Error: SETUP_PERSISTENT_JOURNAL must be true or false.' >&2
            exit 1
            ;;
    esac

    local journal_config_dir="/etc/systemd/journald.conf.d"
    local journal_config="${journal_config_dir}/80-aether-persistent.conf"
    if [[ "${SETUP_PERSISTENT_JOURNAL}" == false ]]; then
        if [[ -e "${journal_config}" ]]; then
            run sudo sh -c 'umask 022; printf "[Journal]\nStorage=volatile\n" > "$1"' _ "${journal_config}"
            run sudo systemctl restart systemd-journald
        fi
        return
    fi
    run sudo mkdir -p "${journal_config_dir}"
    run sudo sh -c 'umask 022; printf "[Journal]\nStorage=persistent\nSystemMaxUse=100M\n" > "$1"' \
        _ "${journal_config}"
    run sudo systemctl restart systemd-journald
    run sudo journalctl --flush
}
