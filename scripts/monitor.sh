#!/usr/bin/env bash
#
# Monitor an ESP8266 serial console from inside the container.
#
# Usage:
#   ./scripts/monitor.sh [client|server]
#
# Variables:
#   CLIENT_PORT      default client device (fallback /dev/ttyUSB0)
#   SERVER_PORT      default server device (fallback /dev/ttyUSB1)
#   BAUD             monitor baud rate, default 115200
#                    Use BAUD=74880 when capturing the bootloader log.
#   DURATION         optional number of seconds to capture and exit
#
set -euo pipefail

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

APP="${1:-client}"
BAUD="${BAUD:-115200}"

PORT="$(resolve_serial_port "${APP}")" || {
    echo "No serial device found for ${APP}." >&2
    echo "Connect the board or set CLIENT_PORT/SERVER_PORT." >&2
    exit 1
}

DURATION="${DURATION:-}"

if command -v picocom >/dev/null 2>&1 && [ -t 0 ] && [ -t 1 ]; then
    # DTR/RTS stay low so opening the port does not reset the board.
    picocom_args=(
        --baud "${BAUD}"
        --flow n
        --imap lfcrlf
        --lower-dtr
        --lower-rts
        --noreset
    )

    if [ -n "${DURATION}" ]; then
        picocom_args+=(--exit-idle "${DURATION}")
    fi

    exec picocom "${picocom_args[@]}" "${PORT}"
fi

# Non-interactive fallback: preserve line buffering when output is piped.
stty -F "${PORT}" "${BAUD}" raw -echo -echoe -echok
echo "Connected to ${APP} on ${PORT} at ${BAUD} baud. Press Ctrl+C to stop."

if [ -n "${DURATION}" ]; then
    exec timeout --foreground "${DURATION}" stdbuf -oL -eL cat "${PORT}"
fi

exec stdbuf -oL -eL cat "${PORT}"
