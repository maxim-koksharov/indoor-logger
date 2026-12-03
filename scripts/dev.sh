#!/usr/bin/env bash
#
# Start the ESP8266 development container.
#
# Usage:
#   ./scripts/dev.sh                     # OpenCode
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
            sed -n '2,16p' "${BASH_SOURCE[0]}"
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
    COMMAND=(opencode)
fi

compose run --rm dev "${COMMAND[@]}"
