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
| Host | `dev.sh`, `doctor.sh`, `hardware.sh`, `opencode-auth-sync.sh`, `setup-host.sh`, `update-container-tools.sh`, `update-tools.sh` |
| Container | `build.sh`, `chip-info.sh`, `doctor-container.sh`, `flash.sh`, `monitor.sh`, `update-container-steps.sh` |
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
| `opencode-auth-sync.sh` | Copy the OpenCode credentials from the host into the container |
| `setup-host.sh` | Configure udev access for supported ESP8266 serial adapters |
| `update-container-tools.sh` | Update all tools inside the container and save the result as an image |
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
| `HOST_HOME` | `$HOME`, otherwise the passwd entry | Home directory of the developer on the host |
| `PROJECT_DIR` | Repository root | Project directory on the host, mounted at `/workspace` |
| `CLIENT_PORT` | `/dev/esp-client`, fallback `/dev/ttyUSB0` | Client serial device in the container |
| `SERVER_PORT` | `/dev/esp-server`, fallback `/dev/ttyUSB1` | Server serial device in the container |
| `ESP_SERIAL_IDS` | FT232, CH340/CH341, CP2102 IDs | Devices treated as ESP8266 adapters |

The generated hardware file is `.runtime/compose.hardware.yml`. It is created on
every `dev.sh` invocation and must not be edited manually.

## OpenCode in the container

The container keeps its OpenCode data in named volumes:

| Volume | Mounted at | Content |
|---|---|---|
| `opencode-config` | `/home/developer/.config/opencode` | Configuration and UI preferences |
| `opencode-data` | `/home/developer/.local/share/opencode` | Session database and logs |
| `opencode-state` | `/home/developer/.local/state/opencode` | Pointer to the background service |
| `opencode-cache` | `/home/developer/.cache` | Client cache |

The host and the container must not share these directories:

- the state directory holds the pointer to the background OpenCode service, and
  a shared pointer makes both instances replace the registration of the other
  one and shut each other down;
- the data directory holds the session database, and every session stores the
  absolute project path of the machine that created it (`/run/media/...` on the
  host, `/workspace` in the container), so a session created on one side cannot
  be resolved on the other side.

Because of that, the credentials are copied into the container by
`opencode-auth-sync.sh`, and the sessions of the host and of the container are
separate.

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
- checks the host paths the container needs and reports a readable error
  instead of a Podman mount failure;
- refreshes the USB hardware override;
- starts `opencode /workspace` when no command is supplied, so every session
  inside the container uses the container path of the project;
- copies the OpenCode credentials into the container when they are missing;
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

### `opencode-auth-sync.sh`

Copies the OpenCode authorisation from the host into the container:

```bash
./scripts/opencode-auth-sync.sh
./scripts/opencode-auth-sync.sh --check
./scripts/opencode-auth-sync.sh --force
```

| Option | Effect |
|---|---|
| `--check` | Report the state of the container without changing it |
| `--force` | Import the credentials even when the container already has them |
| `-h`, `--help` | Show usage |

The credentials are streamed through stdin, they never touch a file, an
environment variable or the command line:

```text
opencode auth export opencode  ->  opencode auth import --standalone
```

Only the `opencode` integration is exported, never all providers. The UI
preferences (`cli.json`) are copied as well, the service pointer
(`service.json`) is not: it must stay private to the container.

`dev.sh` calls the script automatically when the container has no credentials.

### `update-container-tools.sh`

Updates all tools inside the container:

```bash
./scripts/update-container-tools.sh
./scripts/update-container-tools.sh --check
./scripts/update-container-tools.sh --no-commit
./scripts/update-container-tools.sh --tag indoor-logger-dev:updated
```

| Option | Effect |
|---|---|
| `--check` | Report the versions inside the container without changing anything |
| `--no-commit` | Update the container but do not save the result |
| `--tag` | Save the updated image under another tag |
| `--skip-apt` | Skip the Ubuntu packages |
| `--skip-pip` | Skip the Python packages |
| `--skip-sdk` | Skip the ESP8266 RTOS SDK |
| `--skip-opencode` | Skip OpenCode |
| `-h`, `--help` | Show usage |

The script runs a container as root and updates:

- the Ubuntu packages with `apt-get upgrade`;
- the Python packages of the SDK virtual environment, the pinned versions of
  `pip`, `setuptools`, `wheel` and `click` are restored afterwards, because the
  SDK v3.4 tools still need `pkg_resources` and `click.MultiCommand`; the update
  fails when `pkg_resources` cannot be imported afterwards, so a broken
  environment is never saved as an image;
- the ESP8266 RTOS SDK checkout with `git pull --ff-only`;
- the OpenCode binary with `opencode upgrade --method curl`.

The result is saved as an image with `podman commit`, and the previous image
is kept as `indoor-logger-dev:base`. The update is not reproducible from the
Dockerfile: `./scripts/dev.sh build` rebuilds the image and restores the pinned
versions.

The Xtensa toolchain is not updated by this script. Its version is fixed by the
ESP8266 RTOS SDK v3.4 and a new toolchain requires a new image.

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

After the rebuild the script reports the versions inside the image. The
ESP8266 RTOS SDK is reported as its Git commit and the ESP-IDF version from
`components/esp8266/include/esp_idf_version.h`: the `idf.py` of the SDK v3.4
has no `--version` option, unlike ESP-IDF v4.x.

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
