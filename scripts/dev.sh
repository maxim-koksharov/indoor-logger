#!/usr/bin/env bash
#
# Start the ESP8266 development container.
#
# Usage:
#   ./scripts/dev.sh                     # OpenCode in /workspace
#   ./scripts/dev.sh bash                # shell
#   ./scripts/dev.sh bash -lc '<command>'
#   ./scripts/dev.sh build               # build/update the container image
#   ./scripts/dev.sh doctor              # host + container checks
#   ./scripts/dev.sh ./scripts/build.sh client
#   ./scripts/dev.sh --build [command]   # rebuild image, then run command
#   ./scripts/dev.sh --no-build [cmd...] # never build automatically
#
set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

BUILD="${INDOOR_LOGGER_BUILD:-auto}"
ACTION="run"
COMMAND=()

if [ "$#" -gt 0 ] && [ "$1" = "build" ]; then
    ACTION="build"
    shift
elif [ "$#" -gt 0 ] && [ "$1" = "doctor" ]; then
    ACTION="doctor"
    shift
fi

while [ "$#" -gt 0 ]; do
    case "$1" in
        --build)
            BUILD=yes
            shift
            ;;
        --no-build)
            BUILD=no
            shift
            ;;
        -h|--help)
            sed -n '2,14p' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        --)
            shift
            COMMAND=("$@")
            break
            ;;
        *)
            COMMAND=("$@")
            break
            ;;
    esac
done

ensure_host_paths

if [ "${BUILD}" != no ] &&
   { [ "${BUILD}" = yes ] || [ "${ACTION}" = build ] ||
     ! podman image exists "${IMAGE_NAME}" 2>/dev/null; }; then
    info "Building ${IMAGE_NAME}"
    compose build builder
fi

if [ "${ACTION}" = build ]; then
    exit 0
fi

if [ "${ACTION}" = doctor ]; then
    if [ "${#COMMAND[@]}" -eq 0 ]; then
        exec "${REPO_ROOT}/scripts/doctor.sh"
    fi
    exec "${REPO_ROOT}/scripts/doctor.sh" "${COMMAND[@]}"
fi

"${REPO_ROOT}/scripts/hardware.sh"

if [ "${#COMMAND[@]}" -eq 0 ]; then
    # The directory argument keeps the project path of every session inside the
    # container equal to /workspace. Sessions created on the host use the host
    # path and cannot be resolved inside the container.
    COMMAND=(opencode "${CONTAINER_WORKSPACE}")
fi

# The container keeps its OpenCode data in its own volumes, so the credentials
# have to be copied from the host once.
if [ "${COMMAND[0]}" = "opencode" ] && ! container_has_auth; then
    "${REPO_ROOT}/scripts/opencode-auth-sync.sh"
fi

compose run --rm dev "${COMMAND[@]}"
