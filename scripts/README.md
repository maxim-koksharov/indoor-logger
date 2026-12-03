# Project scripts

These scripts manage the rootless Podman development environment, ESP8266
builds, flashing, serial monitoring, and hardware detection.

Unless a command says otherwise, run it from the repository root. Commands that
call `idf.py`, `esptool.py`, or the Xtensa compiler run inside the container.
Use the host launcher for those commands:

```bash
./scripts/dev.sh ./scripts/build.sh client
./scripts/dev.sh bash -lc './scripts/build.sh server'
```

## Execution context

| Context | Scripts |
|---|---|
| Host | `dev.sh`, `doctor.sh`, `hardware.sh`, `setup-host.sh`, `update-tools.sh` |
| Container | `build.sh`, `chip-info.sh`, `doctor-container.sh`, `flash.sh`, `monitor.sh` |
| Shared library | `lib.sh` |

## Quick reference

| Script | Purpose |
|---|---|
| `dev.sh` | Build the image when needed, detect hardware, and start OpenCode or another container command |
| `build.sh` | Two-pass build wrapper for `client` or `server` |
| `chip-info.sh` | Read ESP8266 chip and flash information |
| `dev.sh build` | Build or refresh the development image |
| `dev.sh doctor` | Run host and container diagnostics |
| `doctor-container.sh` | Verify tools, SDK, project layout, devices, and OpenCode inside the container |
| `doctor.sh` | Verify Podman, Compose, image state, permissions, and hardware on the host |
| `flash.sh` | Flash `client` or `server` using its detected serial device |
| `hardware.sh` | Generate the connected-device Compose override |
| `monitor.sh` | Monitor client/server UART output |
| `setup-host.sh` | Configure udev access for supported ESP8266 serial adapters |
| `update-tools.sh` | Update pinned SDK/OpenCode versions and rebuild the image |

## Shared configuration

`lib.sh` is sourced by the other scripts. It optionally loads `.env.local` from
the repository root and exports its settings.

| Variable | Default | Used for |
|---|---|---|
| `COMPOSE_BIN` | `podman-compose` | Compose executable on the host |
| `IMAGE_NAME` | `indoor-logger-dev:latest` | Development image name |
| `HOST_UID` | Current host UID | Container identity and image build |
| `HOST_GID` | Current host GID | Container identity and image build |
| `HOST_USER` | `developer` | User created inside the image |
| `CLIENT_PORT` | `/dev/esp-client`, fallback `/dev/ttyUSB0` | Client serial device in the container |
| `SERVER_PORT` | `/dev/esp-server`, fallback `/dev/ttyUSB1` | Server serial device in the container |
| `ESP_SERIAL_IDS` | FT232, CH340/CH341, CP2102 IDs | Devices treated as ESP8266 adapters |

The generated hardware file is `.runtime/compose.hardware.yml`. It is created on
every `dev.sh` invocation and must not be edited manually.

## Host-side scripts

### `dev.sh`

```bash
./scripts/dev.sh
./scripts/dev.sh bash
./scripts/dev.sh bash -lc './scripts/build.sh server'
./scripts/dev.sh ./scripts/build.sh client
./scripts/dev.sh build
./scripts/dev.sh doctor
```

Behavior:

- builds the image automatically if it is missing;
- refreshes the USB hardware override;
- starts `opencode` when no command is supplied;
- otherwise passes the requested command to the container entrypoint.

Launcher options:

| Option | Effect |
|---|---|
| `build` | Build or refresh the image and exit |
| `doctor` | Run `scripts/doctor.sh` |
| `--build` | Force an image rebuild before running the requested command |
| `--no-build` | Never build automatically |
| `--` | Stop launcher-option parsing |

### `doctor.sh`

Runs host checks, regenerates hardware configuration, verifies ownership through
a temporary `/workspace/.doctor-probe-*` file, and then invokes
`doctor-container.sh`. It does not build a missing image automatically; the check
reports that action as required.

### `hardware.sh`

Detects supported USB-UART adapters through `udevadm`, sorted by device number:

- FTDI FT232 `0403:6001`;
- WCH CH340/CH341 `1a86:7523` and `1a86:5523`;
- Silicon Labs CP2102 `10c4:ea60`.

The first detected adapter is exposed as `/dev/esp-client`, the second as
`/dev/esp-server`. Their original `/dev/ttyUSB*` paths are also passed through.
Unconnected adapters are omitted, so the container starts with one or two boards.

Use explicit host overrides when boards must not depend on enumeration order:

```bash
ESP_CLIENT_HOST=/dev/ttyUSB0 ESP_SERVER_HOST=/dev/ttyUSB1 ./scripts/hardware.sh
```

### `setup-host.sh`

One-time host configuration requiring root:

```bash
sudo ./scripts/setup-host.sh [TARGET_USER]
```

The script:

- writes `/etc/udev/rules.d/60-indoor-logger.rules` for supported ESP8266
  adapters, assigning them to the distribution's serial group;
- creates a persistent sysusers entry for that group membership;
- reloads udev and verifies the detected devices.

On an immutable system such as Bazzite, a normal `usermod` may disappear after an
update or reboot, so the sysusers entry is used. Start a new login session before
relying on group membership.

### `update-tools.sh`

Checks and updates the image pins:

```bash
./scripts/update-tools.sh --check
./scripts/update-tools.sh
./scripts/update-tools.sh --no-rebuild
```

| Option | Effect |
|---|---|
| `--check` | Report versions without changing files or building |
| `--no-rebuild` | Update pins but skip rebuilding |
| `-h`, `--help` | Show usage |

`GITHUB_TOKEN` is optional and avoids GitHub API rate limiting. The script edits
these `ARG` lines in `Dockerfile`:

- `ESP_SDK_REF`
- `ESP_SDK_COMMIT`
- `OPENCODE_VERSION`
- `OPENCODE_SHA256`

The Xtensa toolchain remains pinned to the version supported by ESP8266 RTOS SDK
v3.4; the script verifies its archive availability.

## Container scripts

### `build.sh`

```bash
./scripts/build.sh client [idf.py-args...]
./scripts/build.sh server [idf.py-args...]
```

Runs the project's two-pass partition/build wrapper and produces:

```text
apps/<app>/build/<app>.bin
```

### `flash.sh`

```bash
./scripts/flash.sh client
./scripts/flash.sh server
```

Uses `CLIENT_PORT`/`SERVER_PORT` and falls back to `/dev/ttyUSB0` and
`/dev/ttyUSB1`. This command modifies the selected board's flash.

### `monitor.sh`

```bash
./scripts/monitor.sh client
./scripts/monitor.sh server
BAUD=74880 ./scripts/monitor.sh server
```

Uses `picocom` when attached to a terminal and a line-buffered serial fallback
when output is piped. Normal application logs use `115200`; bootloader logs use
`74880`. Stop with Ctrl+C.

### `chip-info.sh`

```bash
./scripts/chip-info.sh client
./scripts/chip-info.sh server
```

Runs the SDK's `esptool.py chip_id` and `flash_id`. The board is placed in
download mode.

### `doctor-container.sh`

Checks the container identity and writable workspace, Xtensa compiler and GDB,
CMake/Ninja/make/ccache, SDK Python tools, project layout, serial-device access,
and OpenCode authentication state.
