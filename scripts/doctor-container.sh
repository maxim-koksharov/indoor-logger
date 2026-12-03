#!/usr/bin/env bash
#
# Checks executed inside the ESP8266 development container.
#
set -uo pipefail

FAILURES=0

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

check_cmd() {
    local name="$1"

    if command -v "${name}" >/dev/null 2>&1; then
        ok "${name} ($(command -v "${name}"))"
    else
        bad "${name} is not installed"
    fi
}

check_path() {
    local name="$1"
    local path="$2"

    if [ -e "${path}" ]; then
        ok "${name}: ${path}"
    else
        bad "${name} is missing: ${path}"
    fi
}

printf '\n\033[1mIdentity and workspace\033[0m\n'
printf '  uid=%s gid=%s home=%s\n' "$(id -u)" "$(id -g)" "${HOME}"

if [ "$(id -u)" -eq 0 ]; then
    bad "the container is running as root"
else
    ok "the container runs as an unprivileged user"
fi

if [ -w /workspace ] && : > "/workspace/.doctor-probe-$$" 2>/dev/null; then
    rm -f "/workspace/.doctor-probe-$$"
    ok "/workspace is writable"
else
    rm -f "/workspace/.doctor-probe-$$" 2>/dev/null || true
    bad "/workspace is not writable"
fi

printf '\n\033[1mToolchain and tools\033[0m\n'
for tool in \
    xtensa-lx106-elf-gcc \
    xtensa-lx106-elf-gdb \
    cmake \
    ninja \
    make \
    ccache \
    git \
    idf.py \
    python3 \
    picocom \
    opencode; do
    check_cmd "${tool}"
done

if command -v xtensa-lx106-elf-gcc >/dev/null 2>&1; then
    printf '  %s\n' "$(xtensa-lx106-elf-gcc --version | head -n 1 2>/dev/null || true)"
fi

if command -v idf.py >/dev/null 2>&1; then
    printf '  %s\n' "$(command -v idf.py)"
fi

if [ -d "${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}/.git" ]; then
    printf '  ESP8266 RTOS SDK %s\n' \
        "$(git -C "${IDF_PATH}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
fi

if command -v opencode >/dev/null 2>&1; then
    printf '  %s\n' "$(opencode --version 2>/dev/null | head -n 1)"
fi

printf '\n\033[1mSDK and project\033[0m\n'
check_path "ESP8266 RTOS SDK" "${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}"
check_path "SDK tools" "${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}/tools/idf.py"
check_path "esptool.py" "${IDF_PATH:-/opt/esp8266/ESP8266_RTOS_SDK}/components/esptool_py/esptool/esptool.py"
check_path "partition generator" "/workspace/cmake/generate_partitions.py"
check_path "WiFi config loader" "/workspace/cmake/wifi_config.cmake"
check_path "client application" "/workspace/apps/client/main"
check_path "server application" "/workspace/apps/server/main"

if [ -f /workspace/wifi.env ]; then
    ok "wifi.env is mounted (contents not checked)"
else
    warning "wifi.env is missing; firmware will use Kconfig defaults"
fi

printf '\n\033[1mDevices\033[0m\n'
for device in "${CLIENT_PORT:-/dev/esp-client}" "${SERVER_PORT:-/dev/esp-server}" \
              /dev/ttyUSB0 /dev/ttyUSB1; do
    if [ ! -e "${device}" ]; then
        warning "${device} is not present"
        continue
    fi

    if [ -r "${device}" ] && [ -w "${device}" ]; then
        ok "${device} is readable and writable"
    else
        warning "${device} is present but not readable/writable"
    fi
done

printf '\n\033[1mOpenCode\033[0m\n'
if command -v opencode >/dev/null 2>&1; then
    if opencode auth list >/dev/null 2>&1; then
        opencode auth list 2>/dev/null | sed 's/^/  /'
    else
        warning "opencode auth list failed; run ./scripts/opencode-auth-sync.sh"
    fi
else
    bad "opencode is not installed"
fi

for dir in "${HOME}/.config/opencode" "${HOME}/.local/share/opencode" "${HOME}/.local/state/opencode"; do
    if [ -d "${dir}" ] && [ -w "${dir}" ]; then
        ok "${dir} is writable"
    else
        bad "${dir} is not writable"
    fi
done

printf '\n'

if [ "${FAILURES}" -eq 0 ]; then
    printf '\033[1;32mAll container checks passed\033[0m\n\n'
    exit 0
fi

printf '\033[1;31m%s container check(s) failed\033[0m\n\n' "${FAILURES}"
exit 1
