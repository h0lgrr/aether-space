setupCupsCertificate() {
    case "${SETUP_CUPS_CERTIFICATE}" in
        false)
            echo 'CUPS certificate management is disabled; existing certificates are unchanged.'
            return
            ;;
        true) ;;
        *)
            echo 'Error: SETUP_CUPS_CERTIFICATE must be true or false.' >&2
            exit 1
            ;;
    esac

    local cups_hostname="${CURRENT_HOST}.${DNS_DOMAIN}"
    if [[ ! "${cups_hostname}" =~ ^[[:alnum:]][[:alnum:].-]*$ || ${#cups_hostname} -gt 64 ]]; then
        echo 'Error: invalid hostname or DNS domain for the CUPS certificate.' >&2
        exit 1
    fi
    run sudo bash "${SCRIPT_DIR}/replace-cups-cert.sh" --ensure \
        "${cups_hostname}" "${CUPS_CERTIFICATE_ADOPT_SHA256}"
}
