ENV_DRY_RUN_SET=false
getDryRunFromEnv() {
    if [[ ${DRY_RUN+x} ]]; then
        case "${DRY_RUN}" in
            true|false) ENV_DRY_RUN="${DRY_RUN}" ;;
            *) echo "Error: DRY_RUN must be true or false." >&2; exit 1 ;;
        esac
        ENV_DRY_RUN_SET=true
    fi
}

setDryRunFromEnv() {
    if [[ "${ENV_DRY_RUN_SET}" == true ]]; then
        DRY_RUN="${ENV_DRY_RUN}"
    fi
}

start() {
    getDryRunFromEnv
    loadConfig
    setDryRunFromEnv
    if [[ "${DRY_RUN}" == true ]]; then
        echo "[DRY-RUN] === READ-ONLY / DRY-RUN MODE ACTIVE ==="
    fi
}

run() {
    if [[ "$DRY_RUN" == true ]]; then
        printf '[DRY-RUN] '
        printf '%q ' "$@"
        printf '\n'
    else
        "$@"
    fi
}