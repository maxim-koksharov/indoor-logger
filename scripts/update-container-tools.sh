#!/usr/bin/env bash
#
# Update all tools inside the development container.
#
# Usage:
#   ./scripts/update-container-tools.sh                # update and save the image
#   ./scripts/update-container-tools.sh --check        # report the versions only
#   ./scripts/update-container-tools.sh --no-commit    # update without saving
#   ./scripts/update-container-tools.sh --tag NAME     # save under another tag
#
# The script updates the Ubuntu packages, the Python packages of the SDK
# virtual environment, the ESP8266 RTOS SDK checkout and the OpenCode binary
# inside the container. The result is saved as a new image, so the next start
# of the container uses the updated tools.
#
# The update is not reproducible from the Dockerfile. Running
# ./scripts/dev.sh build rebuilds the image from the Dockerfile and restores
# the pinned versions.
#
set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

CHECK_ONLY=0
COMMIT=1
TAG="${IMAGE_NAME}"
STEPS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --no-commit)
            COMMIT=0
            shift
            ;;
        --tag)
            TAG="${2:-}"
            [ -n "${TAG}" ] || fail "--tag needs a value"
            shift 2
            ;;
        --skip-apt|--skip-pip|--skip-sdk|--skip-opencode)
            STEPS+=("$1")
            shift
            ;;
        -h|--help)
            sed -n '2,10p' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        *)
            fail "unknown option: $1"
            ;;
    esac
done

ensure_host_paths

if ! podman image exists "${IMAGE_NAME}" 2>/dev/null; then
    info "Building ${IMAGE_NAME}"
    compose build builder
fi

container_name="indoor-logger-update-$$"
status=0

step_args=()
if [ "${CHECK_ONLY}" = 1 ]; then
    step_args+=(--check)
fi
step_args+=("${STEPS[@]+"${STEPS[@]}"}")

info "Updating the tools inside the container"
compose run --name "${container_name}" -u root dev \
    bash /workspace/scripts/update-container-steps.sh \
    "${step_args[@]}" || status=$?

if [ "${status}" -ne 0 ]; then
    warn "the update finished with exit code ${status}"
fi

if [ "${COMMIT}" = 0 ] || [ "${CHECK_ONLY}" = 1 ]; then
    podman rm "${container_name}" >/dev/null 2>&1 || true

    if [ "${CHECK_ONLY}" = 1 ]; then
        info "Check only, the image was not changed"
    else
        info "The image was not changed"
    fi

    exit "${status}"
fi

if [ "${status}" -ne 0 ]; then
    podman rm "${container_name}" >/dev/null 2>&1 || true
    fail "the update failed, the image was not changed"
fi

# Keep the previous image, so the update can be undone.
base_tag="${IMAGE_NAME%%:*}:base"

if ! podman image exists "${base_tag}" 2>/dev/null; then
    podman tag "${IMAGE_NAME}" "${base_tag}"
    info "Saved the previous image as ${base_tag}"
fi

podman commit "${container_name}" "${TAG}" >/dev/null
podman rm "${container_name}" >/dev/null 2>&1 || true

info "The updated image is ${TAG}"
info "The previous image is kept as ${base_tag}"
info "Run ./scripts/dev.sh build to restore the versions pinned in the Dockerfile"
