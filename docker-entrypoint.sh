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

cd /workspace

exec "$@"
