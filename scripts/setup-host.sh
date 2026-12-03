#!/usr/bin/env bash
#
# One-time host setup for ESP8266 USB-UART adapters.
#
# Usage:
#   sudo ./scripts/setup-host.sh [TARGET_USER]
#
# The script creates udev rules for the supported FT232, CH340/CH341 and
# CP2102 adapters. On immutable systems it also creates a sysusers entry so the
# serial-group membership survives a system update or reboot.
#
set -euo pipefail

TARGET_USER="${1:-${SUDO_USER:-${USER:-}}}"
RULES_FILE="/etc/udev/rules.d/60-indoor-logger.rules"
SYSUSERS_FILE="/etc/sysusers.d/99-indoor-logger.conf"

if [ "$(id -u)" -ne 0 ]; then
    echo "This script needs root. Re-run with: sudo $0 ${TARGET_USER}" >&2
    exit 1
fi

if [ -z "${TARGET_USER}" ] || ! id "${TARGET_USER}" >/dev/null 2>&1; then
    echo "Unknown target user: ${TARGET_USER:-<empty>}" >&2
    exit 1
fi

SERIAL_GROUP=""
for group in uucp dialout; do
    if getent group "${group}" >/dev/null 2>&1; then
        SERIAL_GROUP="${group}"
        break
    fi
done

if [ -z "${SERIAL_GROUP}" ]; then
    echo "Neither the uucp nor dialout group exists on this host." >&2
    exit 1
fi

echo "==> Creating ${RULES_FILE} for group ${SERIAL_GROUP}"
if [ -f "${RULES_FILE}" ]; then
    cp -n "${RULES_FILE}" "${RULES_FILE}.bak" 2>/dev/null || true
fi

cat > "${RULES_FILE}" <<EOF
# ESP8266 development boards used by indoor-logger.
# The rules apply to common Wemos D1 Mini USB-UART adapters.
KERNEL=="ttyUSB[0-9]*", SUBSYSTEM=="tty", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6001", GROUP="${SERIAL_GROUP}", MODE="0660"
KERNEL=="ttyUSB[0-9]*", SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="7523", GROUP="${SERIAL_GROUP}", MODE="0660"
KERNEL=="ttyUSB[0-9]*", SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="5523", GROUP="${SERIAL_GROUP}", MODE="0660"
KERNEL=="ttyUSB[0-9]*", SUBSYSTEM=="tty", ATTRS{idVendor}=="10c4", ATTRS{idProduct}=="ea60", GROUP="${SERIAL_GROUP}", MODE="0660"
EOF

sed 's/^/      /' "${RULES_FILE}"

echo "==> Persisting ${TARGET_USER} membership in ${SERIAL_GROUP}"
mkdir -p "$(dirname "${SYSUSERS_FILE}")"
cat > "${SYSUSERS_FILE}" <<EOF
m ${TARGET_USER} ${SERIAL_GROUP}
EOF

sed 's/^/      /' "${SYSUSERS_FILE}"

if command -v systemd-sysusers >/dev/null 2>&1; then
    systemd-sysusers
fi

echo "==> Reloading udev rules"
udevadm control --reload-rules
udevadm trigger --subsystem-match=tty >/dev/null 2>&1 || true
udevadm trigger --subsystem-match=usb >/dev/null 2>&1 || true

echo "==> Verification"
if id -nG "${TARGET_USER}" | tr ' ' '\n' | grep -qx "${SERIAL_GROUP}"; then
    echo "      ${TARGET_USER} is a member of ${SERIAL_GROUP}"
else
    echo "      ${TARGET_USER} is not in ${SERIAL_GROUP} yet; reboot if systemd-sysusers did not apply it" >&2
fi

for device in /dev/ttyUSB*; do
    [ -e "${device}" ] || continue

    ids=""
    if command -v udevadm >/dev/null 2>&1; then
        ids="$(
            udevadm info --query=property --name="${device}" 2>/dev/null |
                sed -n \
                    -e 's/^ID_VENDOR_ID=/vendor=/p' \
                    -e 's/^ID_MODEL_ID=/product=/p' |
                tr '\n' ' '
        )"
    fi

    case "${ids}" in
        *0403*6001*|*1a86*7523*|*1a86*5523*|*10c4*ea60*)
            printf '      %-18s %s  %s\n' \
                "${device}" "$(stat -c '%A %U:%G' "${device}")" "${ids}"
            ;;
    esac
done

cat <<EOF

Done.

Current shell sessions may not see the new group membership. Log out and back
in, or reboot, then plug the boards in again and run:

    ./scripts/doctor.sh
EOF
