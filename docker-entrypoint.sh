#!/bin/bash
#
# ESP8266 development container entrypoint.
#
# The container runs as the host user through rootless Podman's keep-id
# namespace. This script must not use sudo, chown, or switch users.
#
set -euo pipefail

export IDF_PATH="${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}"
export ESP8266_SDK_PATH="${ESP8266_SDK_PATH:-${IDF_PATH}}"
export ESP8266_TOOLCHAIN="${ESP8266_TOOLCHAIN:-/opt/esp8266/xtensa-lx106-elf}"
export CCACHE_DIR="${CCACHE_DIR:-${HOME}/.ccache}"

export PATH="${ESP8266_TOOLCHAIN}/bin:${IDF_PATH}/tools:/opt/esp8266/venv/bin:${PATH}"

# Git may see the repository and SDK as owned by another UID inside the
# user namespace. These exceptions only affect the container's global config.
git config --global --add safe.directory /workspace >/dev/null 2>&1 || true
git config --global --add safe.directory "${IDF_PATH}" >/dev/null 2>&1 || true
git config --global --add safe.directory "${ESP8266_TOOLCHAIN}" >/dev/null 2>&1 || true

# Directories that may live on named volumes or bind mounts.
mkdir -p \
    "/tmp/opencode-work" \
    "${CCACHE_DIR}" \
    "${HOME}/.cache" \
    "${HOME}/.config/opencode" \
    "${HOME}/.local/share/opencode" \
    "${HOME}/.local/state/opencode" \
    >/dev/null 2>&1 || true

# The OpenCode directories are named volumes. A volume that was created from an
# image with root owned directories inside cannot be written by the container
# user, and the client fails with a permission error. Report it in a readable
# way instead of a stack trace. The check is skipped for root, the update
# script runs as root and reports its own problems.
#
# The volume names use the project name of compose.yml as a prefix.
PROJECT_NAME="indoor-logger"

if [ "$(id -u)" -ne 0 ]; then
    for dir in \
        "${HOME}/.config/opencode" \
        "${HOME}/.local/share/opencode" \
        "${HOME}/.local/state/opencode"; do
        if [ -d "${dir}" ] && [ ! -w "${dir}" ]; then
            printf 'WARNING: %s is not writable by the container user.\n' "${dir}" >&2
            printf 'Remove the volume on the host and start the container again:\n' >&2
            printf '  podman volume rm %s_%s\n' \
                "${PROJECT_NAME}" "$(basename "${dir}")" >&2
        fi
    done
fi

cd /workspace

exec "$@"
