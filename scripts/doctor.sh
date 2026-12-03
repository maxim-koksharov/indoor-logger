#!/usr/bin/env bash
#
# Full host-side environment check for the ESP8266 development container.
#
# Usage:
#   ./scripts/doctor.sh
#
set -uo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

FAILURES=0
SERIAL_GROUP=""

for group in dialout uucp; do
    if getent group "${group}" >/dev/null 2>&1; then
        SERIAL_GROUP="${group}"
        break
    fi
done

ok() {
    printf '  \033[1;32m[ok]\033[0m   %s\n' "$*"
}

bad() {
    printf '  \033[1;31m[FAIL]\033[0m %s\n' "$*"
    FAILURES=$((FAILURES + 1))
}

warning() {
    printf '  \033[1;33m[warn]\033[0m %s\n' "$*"
}

printf '\n\033[1mHost\033[0m\n'

if command -v podman >/dev/null 2>&1; then
    ok "$(podman --version)"

    if [ "$(podman info --format '{{.Host.Security.Rootless}}')" = "true" ]; then
        ok "Podman is running rootless"
    else
        warning "Podman is not running rootless; keep-id mapping may be unnecessary"
    fi
else
    bad "podman is not installed"
fi

if command -v "${COMPOSE_BIN}" >/dev/null 2>&1; then
    ok "$("${COMPOSE_BIN}" --version 2>/dev/null | head -n 1)"
else
    bad "${COMPOSE_BIN} is not installed"
fi

if podman image exists "${IMAGE_NAME}" 2>/dev/null; then
    ok "image ${IMAGE_NAME} is present"
else
    bad "image ${IMAGE_NAME} is missing; run: ./scripts/dev.sh build"
fi

if [ "${HOST_UID}" = "$(id -u)" ]; then
    ok "HOST_UID matches the current user (${HOST_UID})"
else
    warning "HOST_UID ${HOST_UID} differs from current uid $(id -u)"
fi

if [ -n "${SERIAL_GROUP}" ]; then
    if id -nG | tr ' ' '\n' | grep -qx "${SERIAL_GROUP}"; then
        ok "user is a member of ${SERIAL_GROUP}"
    else
        warning \
            "user is not in ${SERIAL_GROUP}; run sudo usermod -aG ${SERIAL_GROUP} \"${USER:-$(id -un)}\" and start a new login session, or configure the project udev rules"
    fi
else
    warning "neither dialout nor uucp group exists on this host"
fi

printf '\n\033[1mHardware\033[0m\n'
"${REPO_ROOT}/scripts/hardware.sh" || bad "hardware detection failed"

check_access() {
    local name="$1"
    local node="$2"

    if [ -z "${node}" ]; then
        return 0
    fi

    if [ ! -e "${node}" ]; then
        warning "${name}: ${node} not found"
        return 0
    fi

    if [ -w "${node}" ]; then
        ok "${name}: ${node} ($(stat -c '%A %U:%G' "${node}"))"
    else
        bad \
            "${name}: ${node} is not writable ($(stat -c '%A %U:%G' "${node"}")); fix host serial permissions"
    fi
}

for node in /dev/ttyUSB* /dev/ttyACM*; do
    [ -e "${node}" ] || continue

    props="$(udevadm info --query=property --name="${node}" 2>/dev/null || true)"
    case "${props}" in
        *ID_VENDOR_ID=0403*ID_MODEL_ID=6001*|*ID_VENDOR_ID=1a86*ID_MODEL_ID=7523*|*ID_VENDOR_ID=1a86*ID_MODEL_ID=5523*|*ID_VENDOR_ID=10c4*ID_MODEL_ID=ea60*)
            check_access "ESP UART " "${node}"
            ;;
    esac
done

printf '\n\033[1mProject files\033[0m\n'
required_files=(
    Dockerfile
    compose.yml
    docker-entrypoint.sh
    scripts/lib.sh
    scripts/build.sh
    scripts/flash.sh
    scripts/monitor.sh
    scripts/chip-info.sh
    AGENTS.md
)
for file in "${required_files[@]}"; do
    if [ -e "${file}" ]; then
        ok "${file}"
    else
        bad "${file} is missing"
    fi
done

if [ -f wifi.env ]; then
    ok "wifi.env is present (contents not checked)"
else
    warning "wifi.env is missing; firmware will use Kconfig defaults"
fi

if podman image exists "${IMAGE_NAME}" 2>/dev/null; then
    printf '\n\033[1mBind-mount ownership\033[0m\n'
    probe=".doctor-probe-$$"

    if compose run --rm dev bash -lc ": > /workspace/${probe}" >/dev/null 2>&1; then
        owner="$(stat -c '%u:%g' "${REPO_ROOT}/${probe}" 2>/dev/null || echo unknown)"

        rm -f "${REPO_ROOT}/${probe}"

        if [ "${owner}" = "$(id -u):$(id -g)" ]; then
            ok "container-created files belong to ${HOST_UID}:${HOST_GID}"
        else
            bad "container-created files belong to ${owner}, expected ${HOST_UID}:${HOST_GID}"
        fi
    else
        bad "could not create an ownership probe file in /workspace"
    fi

    printf '\n\033[1mContainer\033[0m\n'
    compose run --rm dev bash /workspace/scripts/doctor-container.sh ||
        FAILURES=$((FAILURES + 1))
fi

printf '\n'

if [ "${FAILURES}" -eq 0 ]; then
    printf '\033[1;32mEnvironment is ready\033[0m\n\n'
    exit 0
fi

printf '\033[1;31m%s check(s) failed\033[0m\n\n' "${FAILURES}"
exit 1
