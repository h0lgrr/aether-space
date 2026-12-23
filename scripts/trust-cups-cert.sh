#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

show_help() {
    cat <<'EOF'
Usage: bash ./scripts/trust-cups-cert.sh [--host HOST] [--chromium-compatible] [--dry-run] [--help]

Retrieve the CUPS server certificate through SSH, verify its hostname and
validity, and optionally trust it in the Mac login keychain. The SSH host key
must already be known. Without --host, select a target.

Options:
  --host HOST            Use this SSH alias instead of prompting
  --chromium-compatible  Trust this certificate for SSL without restricting
                         the trust setting to a hostname
  --dry-run              Verify and display the certificate without changing trust
  -h, --help             Show this help and exit
EOF
}

target_host=""
dry_run=false
chromium_compatible=false
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --host)
            if [[ "$#" -lt 2 || -n "${target_host}" || -z "$2" ]]; then
                show_help >&2
                exit 2
            fi
            target_host="$2"
            shift 2
            ;;
        --dry-run)
            dry_run=true
            shift
            ;;
        --chromium-compatible)
            chromium_compatible=true
            shift
            ;;
        -h|--help)
            if [[ "$#" -ne 1 ]]; then
                show_help >&2
                exit 2
            fi
            show_help
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "$1" >&2
            show_help >&2
            exit 2
            ;;
    esac
done

if [[ "$(uname -s)" != Darwin ]]; then
    echo 'Error: this script requires macOS.' >&2
    exit 1
fi

for command_name in ssh openssl security awk grep; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        printf 'Error: required command not found: %s\n' "${command_name}" >&2
        exit 1
    fi
done

source "${SCRIPT_DIR}/includes/all.sh"
loadConfig

if [[ -z "${target_host}" ]]; then
    if ! target_host=$("${SCRIPT_DIR}/select-host.sh"); then
        echo 'Host selection failed or was cancelled.' >&2
        exit 1
    fi
fi
if [[ ! "${target_host}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
    printf 'Error: invalid SSH host alias: %s\n' "${target_host}" >&2
    exit 2
fi

remote_hostname=$(ssh -n -o StrictHostKeyChecking=yes "${target_host}" 'hostname -s')
cups_hostname="${remote_hostname}.${DNS_DOMAIN}"
if [[ ! "${remote_hostname}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ||
      ! "${DNS_DOMAIN}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ||
      ! "${cups_hostname}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
    echo 'Error: invalid target hostname or DNS domain.' >&2
    exit 1
fi

if ! resolved_addresses=$(ssh -n -o StrictHostKeyChecking=yes "${target_host}" \
    "getent ahostsv4 '${cups_hostname}'"); then
    printf 'Error: could not resolve %s on the SSH host.\n' "${cups_hostname}" >&2
    exit 1
fi
if ! local_addresses=$(ssh -n -o StrictHostKeyChecking=yes "${target_host}" \
    'ip -o -4 addr show scope global'); then
    echo 'Error: could not determine the SSH host network addresses.' >&2
    exit 1
fi
local_addresses=$(printf '%s\n' "${local_addresses}" | awk '
    { for (i = 1; i <= NF; i++) if ($i == "inet") { split($(i+1), address, "/"); print address[1] } }
')
target_address=""
while read -r address _; do
    if [[ "${address}" =~ ^[0-9]+(\.[0-9]+){3}$ ]] &&
        printf '%s\n' "${local_addresses}" | grep -Fxq -- "${address}"; then
        target_address="${address}"
        break
    fi
done <<< "${resolved_addresses}"
if [[ -z "${target_address}" ]]; then
    printf 'Error: %s does not resolve to a local IPv4 address of the SSH host; no trust was added.\n' "${cups_hostname}" >&2
    exit 1
fi

umask 077
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/aether-cups-cert.XXXXXX")
transcript="${temp_dir}/tls.txt"
certificate="${temp_dir}/certificate.pem"
cleanup() {
    rm -f "${transcript}" "${certificate}"
    rmdir "${temp_dir}"
}
trap cleanup EXIT

if ! ssh -n -o StrictHostKeyChecking=yes "${target_host}" \
    "openssl s_client -connect '${target_address}:631' -servername '${cups_hostname}' -showcerts < /dev/null" > "${transcript}"; then
    echo 'Error: could not retrieve the CUPS certificate through SSH.' >&2
    exit 1
fi
awk '
    /^-----BEGIN CERTIFICATE-----$/ { printing = 1 }
    printing { print }
    /^-----END CERTIFICATE-----$/ && printing { exit }
' "${transcript}" > "${certificate}"

if ! openssl x509 -in "${certificate}" -noout -subject -issuer -dates -sha256 -fingerprint; then
    echo 'Error: CUPS did not provide a valid certificate.' >&2
    exit 1
fi
if ! openssl verify -check_ss_sig -CAfile "${certificate}" "${certificate}"; then
    echo 'Error: the CUPS certificate is not a valid self-signed certificate.' >&2
    exit 1
fi
if ! security verify-cert -c "${certificate}" -r "${certificate}" -p ssl -n "${cups_hostname}" -N -L; then
    printf 'Error: macOS TLS verification failed for %s; no trust was added.\n' "${cups_hostname}" >&2
    exit 1
fi

printf 'Verified CUPS certificate for %s at %s through SSH host %s.\n' "${cups_hostname}" "${target_address}" "${target_host}"
if [[ "${chromium_compatible}" == true ]]; then
    echo 'Chromium-compatible trust applies to this certificate for SSL without a hostname restriction in the keychain.'
else
    printf 'Trust will be restricted to SSL for %s in the keychain.\n' "${cups_hostname}"
fi
if [[ "${dry_run}" == true ]]; then
    echo '[DRY-RUN] No keychain trust was changed.'
    exit 0
fi

printf 'Add this SSL trust for the certificate in your login keychain? [y/N] '
if ! IFS= read -r answer; then
    echo 'Error: confirmation could not be read; no trust was added.' >&2
    exit 1
fi
if [[ "${answer}" != y && "${answer}" != Y ]]; then
    echo 'No trust was added.'
    exit 1
fi

keychain=$(security login-keychain | sed -E 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
if [[ -z "${keychain}" ]]; then
    echo 'Error: could not determine the login keychain.' >&2
    exit 1
fi
trust_args=(-r trustRoot -p ssl)
if [[ "${chromium_compatible}" != true ]]; then
    trust_args+=(-s "${cups_hostname}")
fi
security add-trusted-cert "${trust_args[@]}" -k "${keychain}" "${certificate}"
if [[ "${chromium_compatible}" == true ]]; then
    printf 'Trusted the CUPS certificate for SSL without a hostname restriction in %s.\n' "${keychain}"
else
    printf 'Trusted the CUPS certificate for %s in %s.\n' "${cups_hostname}" "${keychain}"
fi
