#!/usr/bin/env bash
# Flash an app to its device.
#
# Usage: scripts/flash.sh client|server

set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

usage() {
    echo "Usage: $0 <client|server>" >&2
    exit 1
}

[ $# -eq 1 ] || usage
APP="$1"

PORT="$(resolve_serial_port "${APP}")" || {
    echo "No serial device found for ${APP}. Connect the board or set CLIENT_PORT/SERVER_PORT." >&2
    exit 1
}

APP_DIR="${REPO_ROOT}/apps/${APP}"

: "${IDF_PATH:?IDF_PATH must be set (export IDF_PATH=/opt/esp8266/ESP8266_RTOS_SDK)}"

(cd "${APP_DIR}" && idf.py -p "${PORT}" flash)
