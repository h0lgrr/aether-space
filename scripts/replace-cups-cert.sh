#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == --help && "$#" -eq 1 ]]; then
    echo 'Usage: sudo bash replace-cups-cert.sh HOSTNAME EXPECTED-SHA256-FINGERPRINT'
    echo 'Replace an existing CUPS certificate after checking its fingerprint; retain a private backup.'
    echo '       sudo bash replace-cups-cert.sh --ensure HOSTNAME [ADOPTION-FINGERPRINT]'
    echo 'Create or renew a setup-managed certificate, or adopt an existing matching certificate.'
    exit 0
fi
mode=replace
if [[ "${1:-}" == --ensure ]]; then
    mode=ensure
    shift
    if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
        echo 'Error: provide the CUPS hostname and an optional adoption fingerprint.' >&2
        exit 2
    fi
elif [[ "$#" -ne 2 ]]; then
    echo 'Error: provide the CUPS hostname and the current SHA-256 fingerprint.' >&2
    exit 2
fi
if [[ "$(id -u)" != 0 ]]; then
    echo 'Error: run this script as root on the CUPS server.' >&2
    exit 1
fi

hostname="$1"
expected=$(printf '%s' "${2:-}" | tr -d ':' | tr '[:lower:]' '[:upper:]')
if [[ ! "${hostname}" =~ ^[[:alnum:]][[:alnum:].-]*$ || ${#hostname} -gt 64 ||
      ( -n "${expected}" && ! "${expected}" =~ ^[0-9A-F]{64}$ ) ||
      ( "${mode}" == replace && -z "${expected}" ) ]]; then
    echo 'Error: invalid hostname or SHA-256 fingerprint.' >&2
    exit 2
fi

config=/etc/cups/cups-files.conf
store=/etc/cups/ssl
if [[ ! -f "${config}" || -L "${store}" ]]; then
    echo 'Error: the standard CUPS configuration or certificate directory is unavailable.' >&2
    exit 1
fi
configured_store=$(awk 'tolower($1) == "serverkeychain" { print $2 }' "${config}")
if [[ -n "${configured_store}" && "${configured_store}" != "${store}" ]]; then
    echo 'Error: a non-default CUPS ServerKeychain is configured; no files were changed.' >&2
    exit 1
fi
if [[ ! -d "${store}" ]]; then
    if [[ "${mode}" != ensure || -e "${store}" ]]; then
        echo 'Error: the standard CUPS certificate directory is unavailable.' >&2
        exit 1
    fi
    mkdir -m 700 "${store}"
fi

certificate="${store}/${hostname}.crt"
key="${store}/${hostname}.key"
state="${store}/.aether-managed-${hostname}.sha256"
if [[ -L "${certificate}" || -L "${key}" || -L "${state}" ||
      ( -e "${certificate}" && ! -f "${certificate}" ) ||
      ( -e "${key}" && ! -f "${key}" ) ||
      ( -e "${state}" && ! -f "${state}" ) ]]; then
    echo 'Error: CUPS certificate, key and state must be regular files, not symlinks.' >&2
    exit 1
fi
has_certificate=false
managed=false
if [[ -e "${certificate}" && -e "${key}" ]]; then
    has_certificate=true
elif [[ -e "${certificate}" || -e "${key}" || -e "${state}" || "${mode}" == replace ]]; then
    echo 'Error: the existing CUPS certificate and private key are incomplete or missing.' >&2
    exit 1
fi
if [[ "${has_certificate}" == true ]]; then
    current=$(openssl x509 -in "${certificate}" -noout -sha256 -fingerprint)
    current=${current#*=}
    current=$(printf '%s' "${current}" | tr -d ':' | tr '[:lower:]' '[:upper:]')
    if [[ -e "${state}" ]]; then
        recorded=$(< "${state}")
        if [[ ! "${recorded}" =~ ^[0-9A-F]{64}$ || "${current}" != "${recorded}" ]]; then
            echo 'Error: the managed CUPS certificate changed outside setup; no files were changed.' >&2
            exit 1
        fi
        managed=true
    fi
    if [[ "${mode}" == replace && "${current}" != "${expected}" ]]; then
        echo 'Error: the existing certificate fingerprint differs; no files were changed.' >&2
        exit 1
    fi
    if [[ "${mode}" == ensure && "${managed}" == false ]]; then
        if [[ -z "${expected}" || "${current}" != "${expected}" ]]; then
            echo 'Error: existing CUPS certificate is unmanaged; provide its verified fingerprint to adopt it.' >&2
            exit 1
        fi
        umask 077
        printf '%s\n' "${current}" > "${state}"
        managed=true
        echo 'Adopted the existing CUPS certificate without replacing it.'
    fi
    if [[ "${mode}" == ensure ]] && openssl x509 -in "${certificate}" -checkend 2592000 -noout; then
        echo 'Managed CUPS certificate is valid for more than 30 days; no replacement needed.'
        exit 0
    fi
fi

umask 077
work=$(mktemp -d "${store}/.aether-cert.XXXXXXXX")
backup=""
restore=false
cleanup() {
    local status=$?
    trap - EXIT
    if [[ "${restore}" == true ]]; then
        if [[ "${has_certificate}" == true ]]; then
            if cp -p "${backup}/certificate.crt" "${certificate}" &&
               cp -p "${backup}/private.key" "${key}" &&
               systemctl restart cups; then
                echo 'Previous CUPS certificate and key restored.' >&2
            else
                printf 'Error: automatic rollback failed; restore the certificate and key from %s.\n' "${backup}" >&2
            fi
        else
            if rm -f "${certificate}" "${key}" && systemctl restart cups; then
                echo 'Incomplete CUPS certificate installation removed.' >&2
            else
                echo 'Error: automatic rollback of the new certificate failed.' >&2
            fi
        fi
    fi
    rm -f "${work}/openssl.cnf" "${work}/certificate.crt" "${work}/private.key" "${work}/state"
    rmdir "${work}"
    exit "${status}"
}
trap cleanup EXIT

cat > "${work}/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = extensions
prompt = no
[dn]
CN = ${hostname}
[extensions]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:${hostname}
EOF
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 397 \
    -config "${work}/openssl.cnf" -keyout "${work}/private.key" \
    -out "${work}/certificate.crt"
openssl verify -check_ss_sig -CAfile "${work}/certificate.crt" "${work}/certificate.crt"
chmod 600 "${work}/private.key"
chmod 644 "${work}/certificate.crt"

if [[ "${has_certificate}" == true ]]; then
    backup=$(mktemp -d "${store}/.aether-backup.XXXXXXXX")
    cp -p "${certificate}" "${backup}/certificate.crt"
    cp -p "${key}" "${backup}/private.key"
fi
new_fingerprint=$(openssl x509 -in "${work}/certificate.crt" -noout -sha256 -fingerprint)
new_fingerprint=${new_fingerprint#*=}
new_fingerprint=$(printf '%s' "${new_fingerprint}" | tr -d ':' | tr '[:lower:]' '[:upper:]')
if [[ "${mode}" == ensure || "${managed}" == true ]]; then
    printf '%s\n' "${new_fingerprint}" > "${work}/state"
fi
restore=true
mv -f "${work}/private.key" "${key}"
mv -f "${work}/certificate.crt" "${certificate}"
systemctl restart cups
if [[ "${mode}" == ensure || "${managed}" == true ]]; then
    mv -f "${work}/state" "${state}"
fi
restore=false

if [[ "${has_certificate}" == true ]]; then
    printf 'Previous certificate and private key saved in %s.\n' "${backup}"
fi
openssl x509 -in "${certificate}" -noout -subject -dates -sha256 -fingerprint
echo 'CUPS restarted. Clients must verify and trust the new certificate again.'
