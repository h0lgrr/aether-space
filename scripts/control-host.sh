#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_DIRECTORY_NAME="aether-space-scripts"

show_help() {
    cat <<'EOF'
Usage: ./scripts/control-host.sh [--host HOST] [--dry-run] [--help]

Select a Raspberry Pi, copy its setup scripts to the target, and run setup.sh.
Without --host, select-host.sh prompts for a target.

The target's SSH alias is used as-is, so user and key settings come from
~/.ssh/config. The setup files are copied with scp to:

  ~/aether-space-scripts

Only the default config and config files matching the target's hostname are
copied. setup.sh is made executable and then run directly over SSH.
The setup SSH session allocates a terminal for sudo password prompts; run this
script from a terminal if the target requires a password.

Options:
  --host HOST  Use this SSH alias instead of prompting
  --dry-run    Pass DRY_RUN=true to the remote setup script
  -h, --help   Show this help and exit
EOF
}

show_usage_error() {
    printf 'Usage: ./scripts/control-host.sh [--host HOST] [--dry-run] [--help]\n' >&2
}

target_host=""
dry_run=false
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --host)
            if [[ "$#" -lt 2 || -n "${target_host}" ]]; then
                show_usage_error
                exit 2
            fi
            target_host="$2"
            shift 2
            ;;
        --dry-run)
            dry_run=true
            shift
            ;;
        -h|--help)
            if [[ "$#" -ne 1 ]]; then
                show_usage_error
                exit 2
            fi
            show_help
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "$1" >&2
            show_usage_error
            exit 2
            ;;
    esac
done

if [[ -z "${target_host}" ]]; then
    if ! target_host=$("${SCRIPT_DIR}/select-host.sh"); then
        printf 'Host selection failed or was cancelled.\n' >&2
        exit 1
    fi
fi

if [[ ! "${target_host}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
    printf 'Error: invalid SSH host alias: %s\n' "${target_host}" >&2
    exit 2
fi

for command_name in ssh scp; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        printf 'Error: required command not found: %s\n' "${command_name}" >&2
        exit 1
    fi
done

remote_hostname=$(ssh "${target_host}" 'hostname -s')
if [[ ! "${remote_hostname}" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
    printf 'Error: invalid hostname returned by %s: %s\n' "${target_host}" "${remote_hostname}" >&2
    exit 1
fi

remote_home=$(ssh "${target_host}" 'printf %s "$HOME"')
if [[ "${remote_home}" != /* || "${remote_home}" == *[![:alnum:]_./-]* ]]; then
    printf 'Error: unexpected home directory returned by %s.\n' "${target_host}" >&2
    exit 1
fi

remote_directory="${remote_home%/}/${REMOTE_DIRECTORY_NAME}"
ssh "${target_host}" "mkdir -p '${remote_directory}/includes' '${remote_directory}/configs'"

scp "${SCRIPT_DIR}/setup.sh" "${SCRIPT_DIR}/replace-cups-cert.sh" "${target_host}:${remote_directory}/"
for include_file in "${SCRIPT_DIR}"/includes/*.sh "${SCRIPT_DIR}"/includes/*.py; do
    scp "${include_file}" "${target_host}:${remote_directory}/includes/"
done
scp "${SCRIPT_DIR}/configs/config.default.env" "${target_host}:${remote_directory}/configs/"

host_part="${remote_hostname}"
while true; do
    host_config="${SCRIPT_DIR}/configs/config.${host_part}.env"
    if [[ -f "${host_config}" ]]; then
        scp "${host_config}" "${target_host}:${remote_directory}/configs/"
    fi

    if [[ "${host_part}" != *-* ]]; then
        break
    fi
    host_part="${host_part%-*}"
done

ssh "${target_host}" "chmod +x '${remote_directory}/setup.sh'"
if [[ "${dry_run}" == true ]]; then
    ssh -tt "${target_host}" "DRY_RUN=true '${remote_directory}/setup.sh'"
else
    ssh -tt "${target_host}" "'${remote_directory}/setup.sh'"
fi
