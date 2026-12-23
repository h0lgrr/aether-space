#!/usr/bin/env bash
set -euo pipefail

show_help() {
    cat <<'EOF'
Usage: ./scripts/select-host.sh [--help]

Discover Raspberry Pis whose reverse-DNS names match the configured host
prefix and DNS domain, then interactively select one.

The selected short hostname is written to stdout. The menu and diagnostic
messages are written to stderr, so the result can be captured:

  HOST=$(./scripts/select-host.sh)
  ssh "$HOST"

Network settings are loaded from scripts/configs/config.default.env and can
be overridden by matching host-specific config files. The default scan covers
the configured host range in the configured /24 network.

Options:
  -h, --help  Show this help and exit
EOF
}

case "${1:-}" in
    -h|--help)
        if [[ "$#" -ne 1 ]]; then
            show_help >&2
            exit 2
        fi
        show_help
        exit 0
        ;;
    "")
        ;;
    *)
        printf 'Unknown argument: %s\n' "$1" >&2
        show_help >&2
        exit 2
        ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/includes/all.sh"
loadConfig

for command_name in dig xargs; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        printf 'Error: required command not found: %s\n' "${command_name}" >&2
        exit 1
    fi
done

required_config=(
    HOST_PREFIX
    DNS_DOMAIN
    NETWORK_PREFIX
    NETWORK_HOST_FIRST
    NETWORK_HOST_LAST
    DNS_QUERY_PARALLELISM
    DNS_QUERY_TIMEOUT
    DNS_QUERY_ATTEMPTS
)
for variable_name in "${required_config[@]}"; do
    if [[ -z "${!variable_name:-}" ]]; then
        printf 'Error: %s is not set in the configuration.\n' "${variable_name}" >&2
        exit 1
    fi
done

if [[ ! "${NETWORK_PREFIX}" =~ ^([0-9]{1,3}\.){2}[0-9]{1,3}$ ]] ||
    ! [[ "${NETWORK_HOST_FIRST}" =~ ^[1-9][0-9]*$ ]] ||
    ! [[ "${NETWORK_HOST_LAST}" =~ ^[1-9][0-9]*$ ]] ||
    ! [[ "${DNS_QUERY_PARALLELISM}" =~ ^[1-9][0-9]*$ ]] ||
    ! [[ "${DNS_QUERY_TIMEOUT}" =~ ^[1-9][0-9]*$ ]] ||
    ! [[ "${DNS_QUERY_ATTEMPTS}" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Error: invalid network discovery settings in the configuration.\n' >&2
    exit 1
fi

IFS=. read -r octet1 octet2 octet3 <<< "${NETWORK_PREFIX}"
for octet in "${octet1}" "${octet2}" "${octet3}"; do
    if (( 10#${octet} > 255 )); then
        printf 'Error: invalid network prefix in the configuration.\n' >&2
        exit 1
    fi
done

if (( NETWORK_HOST_FIRST < 1 || NETWORK_HOST_LAST > 254 || NETWORK_HOST_FIRST > NETWORK_HOST_LAST )); then
    printf 'Error: network host range must be between 1 and 254.\n' >&2
    exit 1
fi

host_results=$(
    for ((last_octet = NETWORK_HOST_FIRST; last_octet <= NETWORK_HOST_LAST; last_octet++)); do
        printf '%s.%s\n' "${NETWORK_PREFIX}" "${last_octet}"
    done |
        xargs -P "${DNS_QUERY_PARALLELISM}" -I '{}' bash -c '
            ip="$1"
            host_prefix="$2"
            dns_domain="$3"
            query_timeout="$4"
            query_attempts="$5"
            dig +time="${query_timeout}" +tries="${query_attempts}" +short -x "${ip}" |
                while IFS= read -r ptr; do
                    ptr="${ptr%.}"
                    if [[ "${ptr}" == "${host_prefix}"*."${dns_domain}" ]]; then
                        suffix=".${dns_domain}"
                        printf "%s\t%s\n" "${ptr%"${suffix}"}" "${ip}"
                    fi
                done
        ' _ '{}' "${HOST_PREFIX}" "${DNS_DOMAIN}" "${DNS_QUERY_TIMEOUT}" "${DNS_QUERY_ATTEMPTS}" |
        sort -u
)

hosts=()
while IFS=$'\t' read -r host ip; do
    [[ -n "${host}" ]] && hosts+=("${host}"$'\t'"${ip}")
done <<< "${host_results}"

if [[ "${#hosts[@]}" -eq 0 ]]; then
    printf 'No %s*.%s hosts found in DNS for %s.0/24.\n' \
        "${HOST_PREFIX}" "${DNS_DOMAIN}" "${NETWORK_PREFIX}" >&2
    printf 'Check the network prefix and reverse-DNS entries.\n' >&2
    exit 1
fi

printf 'Discovered hosts:\n' >&2
for index in "${!hosts[@]}"; do
    IFS=$'\t' read -r host ip <<< "${hosts[index]}"
    printf '  %d) %-30s %s\n' "$((index + 1))" "${host}" "${ip}" >&2
done

while true; do
    printf 'Select a host (1-%d, q to cancel): ' "${#hosts[@]}" >&2
    IFS= read -r selection

    if [[ "${selection}" == q || "${selection}" == Q ]]; then
        exit 1
    fi

    if [[ "${selection}" =~ ^[0-9]+$ ]] &&
        (( selection >= 1 && selection <= ${#hosts[@]} )); then
        IFS=$'\t' read -r host _ <<< "${hosts[selection - 1]}"
        printf '%s\n' "${host}"
        exit 0
    fi

    printf 'Invalid selection.\n' >&2
done
