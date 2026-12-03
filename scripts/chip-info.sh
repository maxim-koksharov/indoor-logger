#!/usr/bin/env bash
#
# Read ESP8266 chip and flash information.
#
# Usage:
#   ./scripts/chip-info.sh [client|server]
#
# The command enters download mode on the selected board.
#
set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

APP="${1:-client}"
: "${IDF_PATH:=/opt/esp8266/ESP8266_RTOS_SDK}"

PORT="$(resolve_serial_port "${APP}")" || {
    echo "No serial device found for ${APP}." >&2
    echo "Connect the board or set CLIENT_PORT/SERVER_PORT." >&2
    exit 1
}

ESPTOOL="${IDF_PATH}/components/esptool_py/esptool/esptool.py"
PYTHON="${IDF_PATH}/venv/bin/python"

if [ ! -f "${ESPTOOL}" ]; then
    ESPTOOL="$(command -v esptool.py 2>/dev/null || true)"

    if [ -z "${ESPTOOL}" ]; then
        echo "esptool.py was not found in the ESP8266 SDK environment." >&2
        exit 1
    fi
fi

if [ ! -x "${PYTHON}" ]; then
    PYTHON="$(command -v python3)"
fi

printf '==> %s: %s\n' "${APP}" "${PORT}"
printf '\n==> chip_id\n'
"${PYTHON}" "${ESPTOOL}" --port "${PORT}" chip_id

printf '\n==> flash_id\n'
"${PYTHON}" "${ESPTOOL}" --port "${PORT}" flash_id
