#!/usr/bin/env bash
#
# Update all tools inside the development container.
#
# The script runs inside the container as root and is called by
# scripts/update-container-tools.sh. It updates:
#
#   * the Ubuntu packages;
#   * the Python packages of the SDK virtual environment;
#   * the ESP8266 RTOS SDK checkout;
#   * the OpenCode binary.
#
# The Xtensa toolchain is not updated here. Its version is fixed by the
# ESP8266 RTOS SDK v3.4 and a new toolchain requires a new image.
#
# The script must not write into the OpenCode volumes as root. The container
# user is not allowed to change the owner of such files, so a root owned file
# in the volume would block the OpenCode client. The OpenCode step therefore
# uses a scratch HOME.
#
set -uo pipefail

export DEBIAN_FRONTEND=noninteractive

SKIP_APT=0
SKIP_PIP=0
SKIP_SDK=0
SKIP_OPENCODE=0
CHECK_ONLY=0

for arg in "$@"; do
    case "${arg}" in
        --skip-apt) SKIP_APT=1 ;;
        --skip-pip) SKIP_PIP=1 ;;
        --skip-sdk) SKIP_SDK=1 ;;
        --skip-opencode) SKIP_OPENCODE=1 ;;
        --check) CHECK_ONLY=1 ;;
        *)
            printf 'unknown option: %s\n' "${arg}" >&2
            exit 1
            ;;
    esac
done

SDK_PATH="${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}"
VENV_BIN="/opt/esp8266/venv/bin"
DOCKERFILE="/workspace/Dockerfile"
SCRATCH_HOME="/tmp/opencode-scratch"

info() {
    printf '\033[1;34m==>\033[0m %s\n' "$*"
}

warn() {
    printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2
}

# Read a pinned version from the ARG lines of the Dockerfile, so the pins have
# a single source of truth.
dockerfile_arg() {
    local name="$1"

    sed -n "s/^ARG ${name}=\(.*\)$/\1/p" "${DOCKERFILE}" 2>/dev/null | head -n 1
}

# Run a command with a scratch home. The OpenCode client stores its data in
# the XDG directories of the environment, and those directories are named
# volumes that root cannot write.
scratch_env() {
    HOME="${SCRATCH_HOME}" \
    XDG_DATA_HOME="${SCRATCH_HOME}/data" \
    XDG_STATE_HOME="${SCRATCH_HOME}/state" \
    XDG_CONFIG_HOME="${SCRATCH_HOME}/config" \
    XDG_CACHE_HOME="${SCRATCH_HOME}/cache" \
        "$@"
}

versions() {
    printf '  xtensa-lx106-elf-gcc : %s\n' \
        "$(xtensa-lx106-elf-gcc --version 2>/dev/null | head -n 1 || echo unknown)"
    printf '  ESP8266 RTOS SDK     : %s\n' \
        "$(git -C "${SDK_PATH}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    printf '  opencode             : %s\n' \
        "$(scratch_env opencode --version 2>/dev/null | head -n 1 || echo unknown)"
    printf '  python               : %s\n' \
        "$("${VENV_BIN}/python" --version 2>&1 || echo unknown)"
}

printf '\n\033[1mVersions before the update\033[0m\n'
rm -rf "${SCRATCH_HOME}"
mkdir -p "${SCRATCH_HOME}"
versions
printf '\n'

if [ "${CHECK_ONLY}" = 1 ]; then
    info "Check only, nothing was changed"
    exit 0
fi

# ---------------------------------------------------------------------------
# Ubuntu packages
# ---------------------------------------------------------------------------
if [ "${SKIP_APT}" = 0 ]; then
    info "Updating the Ubuntu packages"
    apt-get update -qq || warn "apt-get update failed"
    apt-get upgrade -y || warn "apt-get upgrade failed"
    apt-get clean || true
else
    info "Skipping the Ubuntu packages"
fi

# ---------------------------------------------------------------------------
# Python packages of the SDK virtual environment
# ---------------------------------------------------------------------------
if [ "${SKIP_PIP}" = 0 ]; then
    info "Updating the Python packages of ${VENV_BIN}"

    PIP_VERSION="$(dockerfile_arg PIP_VERSION)"
    SETUPTOOLS_VERSION="$(dockerfile_arg SETUPTOOLS_VERSION)"
    WHEEL_VERSION="$(dockerfile_arg WHEEL_VERSION)"
    CLICK_VERSION="$(dockerfile_arg CLICK_VERSION)"

    if [ -n "${PIP_VERSION}" ]; then
        "${VENV_BIN}/pip" install --no-cache-dir --upgrade "pip==${PIP_VERSION}" || true
    fi

    if [ -f "${SDK_PATH}/requirements.txt" ]; then
        "${VENV_BIN}/pip" install --no-cache-dir --upgrade -r "${SDK_PATH}/requirements.txt" ||
            warn "upgrading the SDK requirements failed"
    fi

    # The SDK v3.4 tools still use pkg_resources, so setuptools must stay below
    # the version that removed it. setuptools 82.0.0 and newer ship no
    # pkg_resources at all, which breaks every idf.py call.
    if [ -n "${SETUPTOOLS_VERSION}" ]; then
        "${VENV_BIN}/pip" install --no-cache-dir --upgrade "setuptools==${SETUPTOOLS_VERSION}" ||
            warn "restoring setuptools ${SETUPTOOLS_VERSION} failed"
    fi

    # click 9.0.0 removes click.MultiCommand, the base class of the SDK idf.py.
    if [ -n "${CLICK_VERSION}" ]; then
        "${VENV_BIN}/pip" install --no-cache-dir --upgrade "click==${CLICK_VERSION}" ||
            warn "restoring click ${CLICK_VERSION} failed"
    fi

    if [ -n "${WHEEL_VERSION}" ]; then
        "${VENV_BIN}/pip" install --no-cache-dir --upgrade "wheel==${WHEEL_VERSION}" || true
    fi

    # The requirements upgrade pulls a setuptools that no longer ships
    # pkg_resources before the pin is restored. A broken environment must not
    # be saved as an image, so report it as a hard failure.
    if ! "${VENV_BIN}/python" -c "import pkg_resources" >/dev/null 2>&1; then
        warn "pkg_resources is missing after the update, the SDK tools would not work"
        exit 1
    fi
else
    info "Skipping the Python packages"
fi

# ---------------------------------------------------------------------------
# ESP8266 RTOS SDK
# ---------------------------------------------------------------------------
if [ "${SKIP_SDK}" = 0 ]; then
    info "Updating the ESP8266 RTOS SDK checkout"

    if [ -d "${SDK_PATH}/.git" ]; then
        git -C "${SDK_PATH}" pull --ff-only || warn "git pull failed in ${SDK_PATH}"
        git -C "${SDK_PATH}" submodule update --init --recursive || true
    else
        warn "${SDK_PATH} is not a git checkout"
    fi

    warn \
        "the Dockerfile pins the SDK to a fixed commit; ./scripts/dev.sh build restores the pinned version"
else
    info "Skipping the ESP8266 RTOS SDK"
fi

# ---------------------------------------------------------------------------
# OpenCode
# ---------------------------------------------------------------------------
if [ "${SKIP_OPENCODE}" = 0 ]; then
    info "Updating OpenCode"

    # A scratch home keeps the OpenCode volumes untouched. The client user is
    # not allowed to change the owner of root owned files.
    rm -rf "${SCRATCH_HOME}"
    mkdir -p "${SCRATCH_HOME}"

    # The client is installed from the release archive, so the curl method
    # matches the installation in the Dockerfile.
    if scratch_env opencode upgrade --method "${OPENCODE_UPGRADE_METHOD:-curl}"; then
        # The curl method installs the client into the home directory. The
        # image keeps it in /usr/local/bin.
        upgraded="${SCRATCH_HOME}/.opencode/bin/opencode"

        if [ -x "${upgraded}" ]; then
            install -m 0755 "${upgraded}" /usr/local/bin/opencode
            info "Installed $(scratch_env opencode --version 2>/dev/null | head -n 1)"
        else
            warn "the upgrade did not produce a new binary"
        fi
    else
        warn "opencode upgrade failed, the installed version is kept"
    fi

    rm -rf "${SCRATCH_HOME}"
else
    info "Skipping OpenCode"
fi

printf '\n\033[1mVersions after the update\033[0m\n'
versions
printf '\n'
