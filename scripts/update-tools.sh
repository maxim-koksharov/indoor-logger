#!/usr/bin/env bash
#
# Update pinned versions in the ESP8266 development image.
#
# Usage:
#   ./scripts/update-tools.sh              # update pins and rebuild
#   ./scripts/update-tools.sh --check      # only report changes
#   ./scripts/update-tools.sh --no-rebuild # update pins, do not build
#
# The script changes only the Dockerfile ARG pins, so review the result with:
#   git diff Dockerfile
#
set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

DOCKERFILE="${REPO_ROOT}/Dockerfile"
GITHUB_API="https://api.github.com"
OPENCODE_REPO="anomalyco/opencode"
ESP_SDK_REPO="espressif/ESP8266_RTOS_SDK"

CHECK_ONLY=0
REBUILD=1

while [ "$#" -gt 0 ]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --no-rebuild)
            REBUILD=0
            shift
            ;;
        -h|--help)
            sed -n '2,13p' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        *)
            fail "unknown option: $1"
            ;;
    esac
done

curl_get() {
    curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 --max-time 120 "$@"
}

github_get() {
    local path="$1"

    if [ -n "${GITHUB_TOKEN:-}" ]; then
        curl_get -H "Authorization: Bearer ${GITHUB_TOKEN}" "${GITHUB_API}${path}"
    else
        curl_get "${GITHUB_API}${path}"
    fi
}

dockerfile_arg() {
    local name="$1"

    sed -n "s/^ARG ${name}=\(.*\)$/\1/p" "${DOCKERFILE}"
}

set_dockerfile_arg() {
    local name="$1"
    local value="$2"

    sed -i "s|^ARG ${name}=.*$|ARG ${name}=${value}|" "${DOCKERFILE}"
}

CURRENT_SDK_REF="$(dockerfile_arg ESP_SDK_REF)"
CURRENT_SDK_COMMIT="$(dockerfile_arg ESP_SDK_COMMIT)"
CURRENT_OPENCODE_VERSION="$(dockerfile_arg OPENCODE_VERSION)"
CURRENT_OPENCODE_SHA256="$(dockerfile_arg OPENCODE_SHA256)"
XTENSA_URL="$(dockerfile_arg ESP_TOOLCHAIN_URL)"

info "Current pins: SDK ${CURRENT_SDK_REF}@${CURRENT_SDK_COMMIT:0:8}, OpenCode ${CURRENT_OPENCODE_VERSION}"

NEW_SDK_COMMIT="$(
    github_get "/repos/${ESP_SDK_REPO}/commits/${CURRENT_SDK_REF}" |
        grep -oE '"sha": "[0-9a-f]{40}"' |
        head -n 1 |
        grep -oE '[0-9a-f]{40}'
)"
if [ -z "${NEW_SDK_COMMIT}" ]; then
    fail "cannot read the head commit of ${ESP_SDK_REPO}@${CURRENT_SDK_REF}"
fi

NEW_OPENCODE_VERSION="$(
    github_get "/repos/${OPENCODE_REPO}/releases?per_page=100" |
        grep -oE '"tag_name": "v[0-9]+\.[0-9]+\.[0-9]+"' |
        grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' |
        sed 's/^v//' |
        sort -V |
        tail -n 1
)"
if [ -z "${NEW_OPENCODE_VERSION}" ]; then
    fail "cannot read the releases of ${OPENCODE_REPO}"
fi

NEW_OPENCODE_SHA256="$(
    curl_get \
        "https://github.com/${OPENCODE_REPO}/releases/download/v${NEW_OPENCODE_VERSION}/SHA256SUMS" |
        awk '/opencode-linux-x64\.tar\.gz$/ {print $1; exit}'
)"
if [ -z "${NEW_OPENCODE_SHA256}" ]; then
    fail "no published checksum for opencode v${NEW_OPENCODE_VERSION} (linux-x64)"
fi

XTENSA_CODE="$(
    curl -sIL -o /dev/null -w '%{http_code}' \
        --retry 2 --connect-timeout 20 --max-time 60 "${XTENSA_URL}" 2>/dev/null || true
)"
XTENSA_CODE="$(printf '%s' "${XTENSA_CODE}" | grep -oE '[0-9]{3}' | tail -n 1 || true)"

report() {
    local label="$1"
    local current="$2"
    local latest="$3"

    if [ "${current}" = "${latest}" ]; then
        printf '  \033[1;32m[ok]\033[0m   %-18s %s\n' "${label}" "${current}"
    else
        printf '  \033[1;33m[new]\033[0m   %-18s %s -> %s\n' "${label}" "${current}" "${latest}"
    fi
}

printf '\n'
report "ESP8266 SDK" "${CURRENT_SDK_COMMIT:0:8}" "${NEW_SDK_COMMIT:0:8}"
report "OpenCode" "${CURRENT_OPENCODE_VERSION}" "${NEW_OPENCODE_VERSION}"
if [ "${XTENSA_CODE}" = "200" ]; then
    printf '  \033[1;32m[ok]\033[0m   %-18s xtensa-lx106-elf-gcc 8.4.0\n' "Xtensa toolchain"
else
    printf '  \033[1;31m[FAIL]\033[0m %-18s HTTP %s\n' "Xtensa toolchain" "${XTENSA_CODE:-000}"
fi
printf '\n'

if [ "${CHECK_ONLY}" = 1 ]; then
    info "Check only; no files were changed"
    exit 0
fi

CHANGED=0

if [ "${CURRENT_SDK_COMMIT}" != "${NEW_SDK_COMMIT}" ]; then
    set_dockerfile_arg ESP_SDK_COMMIT "${NEW_SDK_COMMIT}"
    CHANGED=1
fi

if [ "${CURRENT_OPENCODE_VERSION}" != "${NEW_OPENCODE_VERSION}" ]; then
    set_dockerfile_arg OPENCODE_VERSION "${NEW_OPENCODE_VERSION}"
    set_dockerfile_arg OPENCODE_SHA256 "${NEW_OPENCODE_SHA256}"
    CHANGED=1
fi

if [ "${CHANGED}" -eq 0 ]; then
    info "All pins are already up to date"
else
    info "Updated Dockerfile pins:"

    if git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git -C "${REPO_ROOT}" diff -- "${DOCKERFILE}"
    else
        grep -nE '^ARG (ESP_SDK|OPENCODE)' "${DOCKERFILE}"
    fi
fi

if [ "${REBUILD}" -eq 0 ]; then
    info "Skipping image rebuild (--no-rebuild)"
    exit 0
fi

info "Rebuilding ${IMAGE_NAME}"
compose build builder

info "Versions in the rebuilt image:"
# idf.py of the ESP8266 RTOS SDK v3.4 has no --version option, so the SDK
# version is read from the Git checkout and the ESP-IDF version header. Every
# probe is guarded: one broken tool must not abort the report.
compose run --rm dev bash -c '
    set -u
    sdk="${IDF_PATH}"
    idf_version="$(awk "/^#define ESP_IDF_VERSION_(MAJOR|MINOR|PATCH)/ {printf \"%s%s\", sep, \$3; sep=\".\"}" \
        "${sdk}/components/esp8266/include/esp_idf_version.h" 2>/dev/null || true)"
    printf "ESP8266 RTOS SDK : %s (ESP-IDF %s)\n" \
        "$(git -C "${sdk}" rev-parse --short HEAD 2>/dev/null || echo unknown)" \
        "${idf_version:-unknown}"
    xtensa-lx106-elf-gcc --version 2>/dev/null | head -n 1 || true
    opencode --version 2>/dev/null | head -n 1 || true
'

info "Done"
