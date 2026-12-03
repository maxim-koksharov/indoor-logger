#!/usr/bin/env bash
#
# Shared helpers for indoor-logger development scripts.
#
# This file is sourced rather than executed.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME_DIR="${REPO_ROOT}/.runtime"
HARDWARE_OVERRIDE="${RUNTIME_DIR}/compose.hardware.yml"
COMPOSE_BIN="${COMPOSE_BIN:-podman-compose}"
IMAGE_NAME="${IMAGE_NAME:-indoor-logger-dev:latest}"
ENV_LOCAL="${REPO_ROOT}/.env.local"

# Load local developer settings without committing them to the repository.
load_env() {
    if [ -f "${ENV_LOCAL}" ]; then
        set -a
        # shellcheck source=/dev/null
        . "${ENV_LOCAL}"
        set +a
    fi

    export HOST_UID="${HOST_UID:-$(id -u)}"
    export HOST_GID="${HOST_GID:-$(id -g)}"
    export HOST_USER="${HOST_USER:-developer}"

    export CLIENT_PORT="${CLIENT_PORT:-/dev/esp-client}"
    export SERVER_PORT="${SERVER_PORT:-/dev/esp-server}"
}

compose() {
    local -a files=(-f "${REPO_ROOT}/compose.yml")

    if [ -f "${HARDWARE_OVERRIDE}" ]; then
        files+=(-f "${HARDWARE_OVERRIDE}")
    fi

    (cd "${REPO_ROOT}" && "${COMPOSE_BIN}" "${files[@]}" "$@")
}

resolve_serial_port() {
    local app="$1"
    local preferred
    local fallback
    local candidate

    case "${app}" in
        client)
            preferred="${CLIENT_PORT:-/dev/esp-client}"
            fallback="/dev/ttyUSB0"
            ;;
        server)
            preferred="${SERVER_PORT:-/dev/esp-server}"
            fallback="/dev/ttyUSB1"
            ;;
        *)
            return 1
            ;;
    esac

    for candidate in "${preferred}" "${fallback}"; do
        if [ -e "${candidate}" ]; then
            printf '%s\n' "${candidate}"
            return 0
        fi
    done

    return 1
}

info() {
    printf '\033[1;34m==>\033[0m %s\n' "$*"
}

warn() {
    printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2
}

fail() {
    printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2
    exit 1
}
