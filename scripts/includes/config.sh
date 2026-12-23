loadConfig() {

    # Path to the default configuration file
    DEFAULT_CONFIG="${SCRIPT_DIR}/configs/config.default.env"

    # Determine short hostname (e.g., "homeserver" instead of "homeserver.local")
    CURRENT_HOST="$(hostname -s)"

    # Generate a list of potential host-specific configuration files based on the hostname hierarchy
    HOST_PART="${CURRENT_HOST}"
    HOST_CONFIGS=()
    while true; do
        HOST_CONFIGS+=("${SCRIPT_DIR}/configs/config.${HOST_PART}.env")
        if [[ "${HOST_PART}" != *-* ]]; then
            break
        fi
        HOST_PART="${HOST_PART%-*}"
    done

    # Load the default configuration file if it exists
    if [[ -f "${DEFAULT_CONFIG}" ]]; then
        echo "Load config: ${DEFAULT_CONFIG}" >&2
        source "${DEFAULT_CONFIG}"
    fi

    # Load the host-specific configuration files in reverse order of specificity
    HOST_CONFIG_FOUND=false
    for ((i=${#HOST_CONFIGS[@]} - 1; i >= 0; i--)); do
        if [[ -f "${HOST_CONFIGS[i]}" ]]; then
            echo "Load config: ${HOST_CONFIGS[i]}" >&2
            source "${HOST_CONFIGS[i]}"
            HOST_CONFIG_FOUND=true
        fi
    done
    if [[ "${HOST_CONFIG_FOUND}" == false ]]; then
        echo "Warning: No host config found for ${CURRENT_HOST}!" >&2
    fi

    if [[ "${ENV_DRY_RUN_SET}" == true ]]; then
        DRY_RUN="${ENV_DRY_RUN}"
    fi

}
