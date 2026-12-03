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

# The project directory on the host. It is mounted at CONTAINER_WORKSPACE in
# the container, so every tool inside the container works with the same
# absolute path.
PROJECT_DIR="${REPO_ROOT}"
CONTAINER_WORKSPACE="/workspace"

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

    # Home directory of the current user on the host. The environment may not
    # provide it, for example in a minimal service context.
    if [ -z "${HOST_HOME:-}" ]; then
        HOST_HOME="${HOME:-}"
    fi
    if [ -z "${HOST_HOME}" ] || [ ! -d "${HOST_HOME}" ]; then
        HOST_HOME="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)"
    fi
    if [ -z "${HOST_HOME}" ] || [ ! -d "${HOST_HOME}" ]; then
        HOST_HOME="$(cd "${REPO_ROOT}" && pwd)"
    fi
    export HOST_HOME

    export PROJECT_DIR CONTAINER_WORKSPACE
}

# Verify that every path the container needs on the host is present. Podman
# refuses to bind mount a missing source and reports it as a host filesystem
# error, so the check happens before the container is started.
ensure_host_paths() {
    if [ ! -d "${PROJECT_DIR}" ]; then
        fail "project directory not found on the host: ${PROJECT_DIR}"
    fi

    if [ ! -r "${PROJECT_DIR}" ]; then
        fail "project directory is not readable: ${PROJECT_DIR}"
    fi

    if ! command -v podman >/dev/null 2>&1; then
        fail "podman is not installed on the host"
    fi

    if ! command -v "${COMPOSE_BIN}" >/dev/null 2>&1; then
        fail "${COMPOSE_BIN} is not installed on the host"
    fi

    mkdir -p "${RUNTIME_DIR}" || fail "cannot create ${RUNTIME_DIR}"
}

# Report the OpenCode credentials stored in the container. The output of
# "opencode auth list" contains the word "stored" for a saved credential.
container_auth_list() {
    compose run --rm -T dev opencode auth list 2>/dev/null || true
}

container_has_auth() {
    container_auth_list | grep -q 'stored'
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
