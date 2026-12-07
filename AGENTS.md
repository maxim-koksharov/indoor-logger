# AGENTS.md

## Project overview

ESP8266 embedded firmware monorepo (ESP8266 RTOS SDK / ESP-IDF style) with:
- **Shared components**: SSD1306 OLED display driver, ENS160+AHT21 sensor drivers, WiFi manager, fonts
- **Server app** (16MB ESP8266): STA WiFi (primary + backup with RSSI-based selection), HTTP REST API, web dashboard, data aggregation, timezone handling, per-client basic mode, CSV export
- **Client app** (4MB/16MB ESP8266): OLED display, sensor readings, local storage, light sleep, WiFi data sync to server

**WiFi Mode:** Both devices connect to your home router (STA-only). No AP mode.

**Credentials:** WiFi SSID/password and an optional fallback server IP are read from `/workspace/wifi.env` at build time via `cmake/wifi_config.cmake` (see Configuration below).

C code only. All FreeRTOS and ESP SDK headers must be wrapped in `extern "C" {}` when included from C++ files.

## Development environment

**All development runs inside a rootless Podman container** based on `ubuntu:22.04` (image: `indoor-logger-dev:latest`).

- Container image is built from `Dockerfile` at the project root and uses `docker-entrypoint.sh`
- `compose.yml` defines the runtime: bind-mounts the project and uses named volumes for the OpenCode data of the container
- `scripts/lib.sh` provides shared host/container configuration and reads the optional gitignored `.env.local`
- `scripts/dev.sh` refreshes `.runtime/compose.hardware.yml`; only currently connected, supported ESP8266 serial adapters are passed through
- Project directory is mounted at `/workspace` by the absolute host path (`PROJECT_DIR`), so the project path is the same everywhere
- SDK is located at `/opt/esp8266/ESP8266_RTOS_SDK`
- Xtensa toolchain is located at `/opt/esp8266/xtensa-lx106-elf/bin`
- SDK Python and `esptool` are located at `/opt/esp8266/venv/bin`
- Two USB serial adapters are normally used:
  - first detected adapter → `/dev/esp-client` (**Client**: Wemos D1 Mini + OLED + ENS160/AHT21)
  - second detected adapter → `/dev/esp-server` (**Server**: Wemos D1 Mini, 16MB flash)
- The stable names are aliases; original `/dev/ttyUSB*` paths are also passed through and remain fallbacks
- Enumeration order is not guaranteed. Set `ESP_CLIENT_HOST` and `ESP_SERVER_HOST` in `.env.local` when the host devices must be pinned
- Container uses `userns_mode: keep-id`; files created under `/workspace` keep host ownership
- The OpenCode data of the container lives in the named volumes `opencode-config`, `opencode-data`, `opencode-state` and `opencode-cache`. The host directories are **not** mounted: a shared state directory makes the host and the container replace the background service registration of each other, and the shared session database stores absolute project paths that only exist on the machine that created the session
- The credentials are copied into the container by `./scripts/opencode-auth-sync.sh`; `dev.sh` calls it automatically when the container has none
- The sessions of the host and of the container are separate

### WiFi credentials file

Create `/workspace/wifi.env` (gitignored) before building:

```bash
WIFI_SSID=MyHomeWiFi
WIFI_PASS=MyPassword
WIFI_SSID_2=MyBackupWiFi
WIFI_PASS_2=MyBackupPassword
SERVER_IP=192.168.1.100
```

`WIFI_SSID` and `WIFI_PASS` are used by both apps. `WIFI_SSID_2` / `WIFI_PASS_2` are optional second networks; when set, both apps use RSSI-based dual-STA selection (see Server WiFi STA mode below). `SERVER_IP` is an optional fallback used by the client when UDP broadcast discovery is blocked by the router.

### Run commands (from project root on the host)

| Action | Command |
|---|---|
| Build image (first time, or after Dockerfile change) | `./scripts/dev.sh build` |
| Environment health check (host + container) | `./scripts/dev.sh doctor` |
| Interactive shell | `./scripts/dev.sh bash` |
| OpenCode TUI | `./scripts/dev.sh` |
| Build client | `./scripts/dev.sh ./scripts/build.sh client` |
| Build server | `./scripts/dev.sh ./scripts/build.sh server` |
| Flash client | `./scripts/dev.sh ./scripts/flash.sh client` |
| Flash server | `./scripts/dev.sh ./scripts/flash.sh server` |
| Monitor client | `./scripts/dev.sh ./scripts/monitor.sh client` |
| Monitor server | `./scripts/dev.sh ./scripts/monitor.sh server` |
| Check chip/flash | `./scripts/dev.sh ./scripts/chip-info.sh client` |
| Update pinned tools | `./scripts/update-tools.sh --check` |
| Sync OpenCode credentials | `./scripts/opencode-auth-sync.sh` |
| Update the tools inside the container | `./scripts/update-container-tools.sh` |

Host serial access requires membership in the distribution's serial group
(`dialout` or `uucp`). Use `sudo ./scripts/setup-host.sh` for persistent udev
and sysusers configuration, then start a new login session.

## Build system

**CMake only.** Build each application from its own directory.

### Setup

```bash
export IDF_PATH=/opt/esp8266/ESP8266_RTOS_SDK
```

This is already set by the Podman image and its entrypoint.

### Auto-generated partition tables

Partition tables are **not** static CSVs anymore. Before every build,
`cmake/generate_partitions.py` runs and produces
`apps/<app>/partitions_<app>.csv` sized so that:

- `factory` (app) is sized to the **actual `.bin` size + 128 KB margin** when a
  previous build produced a `.bin`; otherwise it falls back to 1 MB.
- `storage` (SPIFFS) starts right after `factory` and runs to the end of flash.
- The remaining free flash after the app is fully used for data storage.

Flash size is read from each app's `sdkconfig` (`CONFIG_ESPTOOLPY_FLASHSIZE`):
the client is 4 MB, the server is 16 MB.

### Two-pass build wrapper

Because the first pass has no `.bin` to measure, the project ships a wrapper
that does two `idf.py build` invocations in sequence:

| Action | Command |
|---|---|
| Build (client, two-pass) | `scripts/build.sh client` |
| Build (server, two-pass) | `scripts/build.sh server` |
| Flash (client) | `scripts/flash.sh client` |
| Flash (server) | `scripts/flash.sh server` |

Pass 1 builds with a 1 MB factory fallback. Pass 2 reads
`apps/<app>/build/<app>.bin`, regenerates the partition CSV with the tight
factory size, and rebuilds (incremental).

A plain `idf.py build` also works: the CMake hook in
`apps/<app>/CMakeLists.txt` re-invokes the generator on every configure
using whatever `.bin` is already in `build/`. First-ever build uses 1 MB,
subsequent builds use the actual size.

### Direct idf.py commands

If you bypass the wrapper (not recommended for production), the standard
commands still work but will not produce the tightest partition table until
you run the wrapper or the second `idf.py build`:

| Action | Command |
|---|---|
| Configure (client) | `cd apps/client && idf.py menuconfig` |
| Configure (server) | `cd apps/server && idf.py menuconfig` |
| Build (client) | `cd apps/client && idf.py build` |
| Build (server) | `cd apps/server && idf.py build` |
| Flash (client) | `cd apps/client && idf.py -p /dev/esp-client flash` |
| Flash (server) | `cd apps/server && idf.py -p /dev/esp-server flash` |
| Monitor (client) | `cd apps/client && idf.py -p /dev/esp-client monitor` |
| Monitor (server) | `cd apps/server && idf.py -p /dev/esp-server monitor` |
| Erase flash (client) | `cd apps/client && idf.py -p /dev/esp-client erase_flash` |
| Erase flash (server) | `cd apps/server && idf.py -p /dev/esp-server erase_flash` |

The preferred device names come from `scripts/hardware.sh`. If no alias exists,
the project scripts fall back to `/dev/ttyUSB0` for the client and `/dev/ttyUSB1`
for the server.

The `xtensa-lx106-elf-*` toolchain binaries are already in `PATH`.

### Runtime ring buffer capacity

Both apps compute their ring buffer size at boot from the actual SPIFFS
partition size, so the storage fills all the flash that was allocated to it:

- Client: `max_records = (spiffs_total - 32 KB reserve - header) / sizeof(record)`.
  On 4 MB flash with ~3 MB SPIFFS this is ~136,000 records (was 5,000).
- Server: `max_records_per_client = (spiffs_total - 32 KB reserve) /
  DATA_STORE_MAX_CLIENTS / sizeof(record)`. The per-file header is absorbed
  by the reserve.
  On 16 MB flash with ~14 MB SPIFFS this is ~65,000 records per client (was 10,000).

When flashing a new image that changes the partition layout, run
`erase_flash` first so the SPIFFS on the device is reformatted to the new
size and the per-file ring buffer header is reinitialised.

## Project structure

```
/workspace/
├── cmake/                      # CMake helpers (wifi.env loader)
│   └── wifi_config.cmake
├── components/                 # Shared libraries (IDF-style components)
│   ├── display/                # SSD1306 OLED display driver + C Display wrapper
│   ├── sensors/                # ENS160 + AHT21 sensor drivers
│   ├── fonts/                  # Bitmap font library (GLCD, Terminus, etc.)
│   └── wifi/                   # WiFi connection helper (STA-only with retry logic)
├── apps/
│   ├── server/                 # Server application (16MB Flash ESP8266)
│   │   ├── CMakeLists.txt
│   │   ├── main/               # main.c, data_store.c, client_registry.c, http_server.c, web_ui.h
│   │   │   └── Kconfig.projbuild   # WiFi SSID/pass (primary + backup)
│   │   └── sdkconfig
│   └── client/                 # Client application (4MB ESP8266)
│       ├── CMakeLists.txt
│       ├── main/               # main.c, button.c, data_storage.c, wifi_sync.c
│       │   └── Kconfig.projbuild   # Client ID, display timeout, WiFi SSID/pass (primary + backup)
│       └── sdkconfig
│   (partition tables for both apps are auto-generated by
│    cmake/generate_partitions.py at build time)
├── schema/                     # KiCad PCB project (ENS160+AHT21 sensor shield,
│                               #  footprints, symbols, production outputs)
├── scripts/
│   ├── build.sh                # Two-pass build wrapper
│   ├── chip-info.sh            # ESP8266 chip/flash identification
│   ├── dev.sh                  # Podman/OpenCode launcher
│   ├── doctor.sh               # Host environment checks
│   ├── doctor-container.sh     # Container environment checks
│   ├── flash.sh                # Client/server flash wrapper
│   ├── hardware.sh             # Connected USB-device override generator
│   ├── lib.sh                  # Shared script configuration
│   ├── monitor.sh              # Client/server serial monitor
│   ├── opencode-auth-sync.sh   # Copies the host credentials into the container
│   ├── README.md               # Script execution contexts and options
│   ├── setup-host.sh           # Persistent udev/group setup
│   ├── update-container-steps.sh # In-container tool update steps
│   ├── update-container-tools.sh # Runs the in-container tool update
│   └── update-tools.sh         # Dockerfile version-pin updater
├── rules/
│   ├── language.md             # OpenCode response/file language rules
│   └── workflow.md             # Git, device and temporary-file workflow rules
├── .opencode/
│   └── agents/ask.md           # Read-only project chat agent
├── compose.yml                 # Rootless Podman services
├── docker-entrypoint.sh        # ESP8266 environment initialization
├── Dockerfile                  # ESP8266 SDK, Xtensa toolchain and OpenCode
├── .runtime/                   # Generated Podman hardware overrides
├── wifi.env                    # WiFi credentials (gitignored)
├── AGENTS.md
└── README.md
```

## Entry point

`app_main()` in `apps/<app>/main/main.c` — **not** `user_init`.

## Client sensor & sync intervals

| Interval | Value | Description |
|---|---|---|
| Sensor read | 5 minutes (300000 ms) | Reads AHT21 + ENS160, stores record to SPIFFS |
| WiFi sync | Server-driven (default 600 s, floor 60 s) | Uploads up to 50 unsynced records per cycle (`UPLOAD_BATCH_SIZE`) |
| Display switch | 4 seconds (4000 ms) | Cycles through display screens (3 normal, 2 in basic mode) |
| Display on-time | 12 seconds (4000 ms x screens) | Total time display stays on after a button press |
| Sleep cycle | 5 minutes | `esp_light_sleep_start()` — blocks until timer or GPIO wake |

## Client power saving modes

The client supports the following sleep modes, ordered by power consumption (lowest first):

| Mode | Current | Wake sources | Wake time | WiFi required? | Button wake? | Notes |
|---|---|---|---|---|---|---|
| **Deep sleep** | **~20 µA** | RTC timer only | ~30 ms (full boot) | Must stop first | No (RST mod only) | Lowest power. Full boot from scratch. No GPIO wake-up in ESP-IDF v3.4. |
| **Deep sleep + RST** | **~20 µA** | Timer + RST pin | ~30 ms (full boot) | Must stop first | Yes (button → RST) | Button to RST via transistor. Full reset on press. |
| **Light sleep** | **~0.7–3 mA** | Timer (RTC) + GPIO (level) | ~2.7 ms | Must stop first | Yes (any GPIO) | RAM retained, CPU paused. GPIO must be level-triggered (LOW/HIGH), not edge. |
| **Modem sleep** | **~12–15 mA** | WiFi beacon (DTIM) | ~1–3 ms (RF PLL) | Must be connected | N/A | CPU runs, RF off between beacons. |
| **Active (no sleep)** | **~50 mA** | N/A | N/A | Always on | N/A | RF + CPU always on. **CPU at 80 MHz** (reduced from 160 MHz for power saving). |

### Wake-up times in detail

| Source | Mode | Time | Notes |
|---|---|---|---|
| GPIO interrupt (NEGEDGE) | Active / Modem sleep | **Instant** (<1 ms) | ISR → `vTaskNotifyGiveFromISR` → task resumes |
| GPIO level (LOW/HIGH) | Light sleep | **~2.7 ms** | RTC wake-up, PLL relock, crystal stabilize. **Current mode.** |
| RTC timer | Light sleep | **~2.7 ms** | Same path as GPIO wake-up |
| RTC timer | Deep sleep | **~30–35 ms** | Full ROM boot, flash init, `app_main()` |
| RST pin | Deep sleep | **~30–35 ms** | Same as power-on reset |
| WiFi reconnect | Any (after stop) | **~2–5 s** | DHCP + 4-way handshake; only needed after WiFi stop/start |

### Current architecture (light sleep)

The client uses light sleep mode with WiFi stop/start cycles. This provides ~0.7-3 mA power consumption with both timer and button wake-up support.

```
[Boot] → WiFi connect → sensor read + upload → WiFi stop → light sleep (timer 5 min)
[Timer wake] → sensor read + upload cycle → WiFi stop → light sleep (timer 5 min)
[Button wake] → sensor read + display ON 12s (3 screens × 4s) + upload cycle → WiFi stop → light sleep
```

**Key implementation details:**
- `button_enable_wakeup()` configures GPIO12 with `GPIO_INTR_LOW_LEVEL` (level-triggered RTC wake source) before each sleep
- `esp_light_sleep_start()` blocks until wake (timer or GPIO)
- Button wake runs a full cycle: sensor read, display sequence, and an upload (which also syncs server time); a sensor failure skips WiFi and goes back to sleep
- `client_adjust_time_after_sleep()` adds the planned sleep duration to the system clock after each wake
- RAM preserved during light sleep, so static variables retain values
- Time is never taken from NTP on the client; it is set from the server timestamp in the upload response

### Client sync state machine

The client operates in one of three states:

| State | Behavior | Transition |
|---|---|---|
| `STATE_DISCOVERING` | Connect to WiFi (dual-SSID), try UDP broadcast discovery for `CONFIG_CLIENT_DISCOVER_TIMEOUT_MS` | On server found or fallback IP configured → `CONNECTED`; on WiFi failure → `AUTONOMOUS` |
| `STATE_CONNECTED` | Upload up to 50 records, apply server config (time, sync interval, name, timezone, basic mode, client-id reassignment), sleep for sync interval (floored at 60 s) | On repeated upload failure → `AUTONOMOUS` |
| `STATE_AUTONOMOUS` | Continue sensor reads and local storage, retry discovery every `CONFIG_CLIENT_RETRY_INTERVAL_MS` | On successful discovery → `CONNECTED` |

**Basic mode:** when the server has `basic_mode` enabled for a client, the upload response sets it, it is stored in NVS (`client:basic_mode`), ENS160 reads are skipped, the JSON omits `c`/`v`/`a` fields, and the display cycles only 2 screens.

### Light sleep architecture

For lower power (~0.7-3 mA), the client uses light sleep. WiFi must be stopped before sleep. After wake:
- **Button press**: sensor read, display on for 12s (screens cycle), full upload cycle (WiFi + time sync) → sleep again
- **Timer (5 min)**: sensor read → upload cycle → stop WiFi → sleep again

WiFi stop/start takes ~2–5 s per cycle.

### Deep sleep architecture (lowest power, timer-only)

For battery-powered operation without button response:
```c
esp_wifi_stop();
esp_deep_sleep(300000000);  // 5 min
```
On wake: full boot → `app_main()` → WiFi connect → read sensors → upload → deep sleep.

Button cannot wake from deep sleep without hardware modification (button → RST pin).

### Button → RST hardware modification

To enable button wake from deep sleep:
1. Connect button leg 1 → GPIO12 (D6)
2. Connect button leg 2 → RST pin via NPN transistor (collector = RST, emitter = GND, base = GPIO12 via 1kΩ)
3. D5 (GPIO14) = output LOW (no longer needed for button GND)
4. Use `esp_deep_sleep(0)` (no timer) or `esp_deep_sleep(time_us)` (with timer)
5. OR simpler: button directly to RST (but leaves ESP8266 floating risk)

The client must be configured for the chosen power mode (default: light sleep).

## Client OLED display — triple-screen layout (128×32)

Three screens cycle every 4 seconds (display stays ON for 12 s total after a button press; 2 screens in basic mode). GLCD 5×7 font at 2× scale (12px/char, 14px tall).

### Screen 0 — Temp + Humidity + Time
```
     27.5C 46%        (centered)
     01:23:45         (centered, HH:MM:SS time; "--:--:--" until synced)
```

### Screen 1 — Air Quality (name instead, in basic mode)
```
CO2 754             (eCO2 ppm)
VOC 252 A3          (TVOC ppb, Air Quality Index)
```

### Screen 2 — Assigned name
```
     living_room       (centered; "not_defined" if unset)
```

A transient ID overlay shows the client ID (or assigned name, scale auto-fit 3×/2×/1×) for a few seconds after the server changes `client:id` in NVS (`client_check_id_change_and_show()`).

`update_display()` is called on every screen switch while the display is active, on button wake, and on sensor reads while the display is on. On sensor init failure the display shows a `SENSOR / ERROR` screen instead.

## Agent rules for the codebase and building

If you need to verify your changes, use command "Flash". Flash device only with Flash command.

Add comments to code in English only.

## Known ESP8266 platform quirks

### `%f` does not work in printf/snprintf

ESP8266 newlib does NOT support `%f` / `%lf` format specifiers in `printf`, `snprintf`, `ESP_LOGI` etc. unless `CONFIG_NEWLIB_STDOUT_FLOATING_POINT` is enabled (adds ~28 KB to binary).

**Fix**: Always use integer arithmetic:
```c
int t_int = (int)temperature;
int t_dec = (int)(temperature * 10) % 10;
if (t_dec < 0) t_dec = -t_dec;
snprintf(buf, sz, "%d.%d", t_int, t_dec);
```

### ESP-IDF v3.4 HTTP server does not support wildcard `*` in URIs

The `httpd_register_uri_handler()` function uses `strncmp` for exact string matching only (see `httpd_uri.c` line 164). A URI template like `/api/clients/*/upload` will never match inbound requests.

**Fix**: Use exact URI paths with query parameters:
- `GET /api/client?id=test_client` (not `/api/clients/*`)
- `POST /api/upload?id=test_client` (not `/api/clients/*/upload`)

### `esp_event_loop_create_default()` must be called only once

Calling this a second time returns `ESP_ERR_INVALID_STATE` → `abort()`. Guard against double init when combining `wifi_manager_init_sta()` after `wifi_manager_init_ap_with_sta_fallback()`.

### `vTaskDelay(1000)` crashes in `app_main`'s direct `while(1)`

On ESP8266, calling `vTaskDelay()` directly in `app_main()`'s `while(1)` loop causes `rst cause: 2`. Always create a separate FreeRTOS task with `xTaskCreate()` for main loop logic.

### `esp_task_wdt_add(NULL)` does not exist in ESP-IDF v3.4

ESP-IDF v3.4 for ESP8266 does not have `esp_task_wdt_add()`. Only `esp_task_wdt_init()` and `esp_task_wdt_reset()` / `esp_task_wdt_feed()` are available. Call `esp_task_wdt_reset()` in each loop iteration instead.

### ENS160 upload JSON — conditional fields

The client sends the client ID and assigned name as top-level fields. When `ENS160_ENABLE=1` (default) and basic mode is off, upload JSON includes eCO2/TVOC/AQI:
```json
{"id":"living_room","name":"Living Room","readings":[{"ts":123,"up":456,"t":27.0,"h":46,"c":754,"v":252,"a":3}]}
```
When ENS160 is disabled at compile time or basic mode is on, the JSON omits `c`, `v`, `a` fields:
```json
{"id":"living_room","name":"Living Room","readings":[{"ts":123,"up":456,"t":27.0,"h":46}]}
```
The server handles both formats (missing fields default to 0) and also accepts a bare readings array. Field aliases `temp`/`hum`/`eco2`/`tvoc`/`aqi` are accepted. Records with a plausible `ts` (> 2020-01-01) keep the client timestamp; otherwise the server timestamp is used.

The upload response contains `status`, `accepted`, `timestamp`, `sync_interval`, `name`, `timezone`, `basic_mode`, and `client_id` (the last one differs from the request when the server has reassigned the client ID).

### `httpd_resp_send_err()` does not exist in ESP-IDF v3.4 HTTP server

The `httpd_resp_send_err()` function and `HTTPD_400_BAD_REQUEST` / `HTTPD_404_NOT_FOUND` constants are not available. Use `httpd_resp_send_404(req)`, `httpd_resp_send_500(req)`, or manually set type and send:
```c
httpd_resp_set_type(req, "text/plain");
httpd_resp_send(req, "error message", 13);
```

### `idf.py` of the ESP8266 SDK v3.4 has no `--version`

The `idf.py` of the ESP8266 RTOS SDK v3.4 is a fork of the ESP-IDF v3.4 one.
The `--version` option was added in ESP-IDF v4.x, so `idf.py --version` prints
the usage and exits with code 2. Read the version from the Git checkout and
`components/esp8266/include/esp_idf_version.h` instead:
```bash
git -C "${IDF_PATH}" rev-parse --short HEAD
grep '^#define ESP_IDF_VERSION_' "${IDF_PATH}/components/esp8266/include/esp_idf_version.h"
```

### Python packages of the SDK v3.4 virtual environment

The SDK v3.4 tools are old and two Python packages must stay pinned:

- `setuptools` below 82: newer releases no longer ship `pkg_resources`, which
  `tools/check_python_dependencies.py` imports on every `idf.py` call. Without
  it `idf.py` stops working completely. The pins live in the `Dockerfile`
  (`SETUPTOOLS_VERSION`) and are restored by `scripts/update-container-steps.sh`.
- `click` below 9: Click 9.0 removes `click.MultiCommand`, the base class of
  the SDK `idf.py`. The pin is `CLICK_VERSION` in the `Dockerfile`.

`Dockerfile` also sets `PYTHONWARNINGS` to silence the `pkg_resources`
deprecation notice of setuptools 80.x, which would otherwise repeat on every
`idf.py` call.

### WiFi retry behavior (STA mode)

The `wifi_manager` implements automatic reconnection with different delays based on disconnect reason:

| Disconnect reason | Code | Retry delay |
|---|---|---|
| Network not found | 201 (`WIFI_REASON_NO_AP_FOUND`) | 60 seconds |
| Wrong password | 2, 4, 204 (`AUTH_EXPIRE`, `AUTH_FAIL`, `INVALID_PMK`) | 3600 seconds (1 hour) |
| Other reasons | various | 60 seconds |

After 3 consecutive `NO_AP_FOUND` events, the manager automatically switches to the backup SSID (if configured). On next connection, it switches back to primary.

### `mdns` component is broken on ESP8266 v3.4

The ESP8266 RTOS SDK v3.4 mDNS component references `ip6_addr_t` which is not defined. Instead, use UDP broadcast discovery (implemented in server and client).

## Server timestamp fallback

When NTP is unavailable, `time(NULL)` returns 0. The server uses `server_get_timestamp()` which returns `time(NULL)` if valid (> 0), otherwise returns uptime since server start. Declare `extern uint32_t server_get_timestamp(void);` in any C file that needs it.

## Server timezone

The server applies a POSIX timezone string via `setenv("TZ", ...) / tzset()` before SNTP sync. The default timezone is **Lisbon (WET/WEST)**:

```
WET0WEST,M3.5.0/1,M10.5.0/2
```

The timezone is stored in NVS namespace `config` key `timezone` and survives reboots. It can be changed at runtime via:

- Web UI: dropdown or custom POSIX TZ string
- API: `GET /api/timezone`, `POST /api/timezone?value=<tz_string>`

The timezone string is also included in the upload response (`{"timezone":"..."}`) and applied on the client, so both devices show the same local time.

Common POSIX timezone strings:

| Location | POSIX TZ string |
|---|---|
| Lisbon (default) | `WET0WEST,M3.5.0/1,M10.5.0/2` |
| UTC | `UTC0` |
| London | `GMT0BST,M3.5.0/1,M10.5.0/2` |
| Berlin / Paris / Madrid / Rome | `CET-1CEST,M3.5.0/2,M10.5.0/3` |
| New York / Miami / Atlanta | `EST5EDT,M3.2.0/2,M11.1.0/2` |
| Chicago / Houston | `CST6CDT,M3.2.0/2,M11.1.0/2` |
| Denver / Salt Lake City | `MST7MDT,M3.2.0/2,M11.1.0/2` |
| Los Angeles / Seattle | `PST8PDT,M3.2.0/2,M11.1.0/2` |
| Moscow | `MSK-3` |
| Tokyo / Osaka | `JST-9` |
| Beijing / Shanghai / Hong Kong | `CST-8` |
| Singapore | `SGT-8` |
| Seoul | `KST-9` |
| Bangkok / Jakarta | `ICT-7` |
| Dubai / Abu Dhabi | `GST-4` |
| India (Mumbai / Delhi) | `IST-5:30` |
| Sydney (with DST) | `AEDT-10AEST,M10.1.0/2,M4.1.0/3` |
| Auckland (with DST) | `NZDT-12NZST,M9.5.0/2,M4.1.0/3` |
| São Paulo | `BRT3` |
| Buenos Aires | `ART3` |
| Cairo | `EET-2EEST,M4.last.4/24,M10.last.4/24` |
| Jerusalem | `IST-2IDT,M3.4.4/26,M10.5.0` |
| South Africa (Johannesburg) | `SAST-2` |
| Turkey (Istanbul) | `TRT-3` |

These strings can be pasted into the web UI custom timezone field or sent via the API:

```bash
curl -X POST "http://192.168.1.100/api/timezone?value=CET-1CEST,M3.5.0/2,M10.5.0/3"
```

## Server sync interval

The server sync interval controls how often the client wakes up to upload data. The default is **600 seconds (10 minutes)**.

The interval is stored in NVS namespace `config` key `sync_int` and survives reboots. It can be changed at runtime via:

- Web UI: number input
- API: `GET /api/sync-interval`, `POST /api/sync-interval?value=<seconds>`

The interval is included in the upload response (`{"sync_interval":600}`) and applied on the client.

## Kconfig options

### Server (`apps/server/main/Kconfig.projbuild`)

| Option | Default | Description |
|---|---|---|
| `CONFIG_SERVER_STA_SSID` | `""` | Primary WiFi SSID for STA mode |
| `CONFIG_SERVER_STA_PASS` | `""` | Primary WiFi password for STA mode |
| `CONFIG_SERVER_BACKUP_SSID` | `""` | Backup WiFi SSID (switch after 3 consecutive NO_AP_FOUND) |
| `CONFIG_SERVER_BACKUP_PASS` | `""` | Backup WiFi password |

Credentials can also be stored in NVS (`wifi:sta_ssid`, `wifi:sta_pass`, `wifi:sta_ssid2`, `wifi:sta_pass2`). NVS takes precedence over `wifi.env` and Kconfig.

### Client (`apps/client/main/Kconfig.projbuild`)

| Option | Default | Description |
|---|---|---|
| `CONFIG_CLIENT_ID` | `test_client` | Client identifier for uploads (overridden by NVS `client:id`) |
| `CONFIG_CLIENT_DISPLAY_TIMEOUT_SEC` | 0 | Legacy option, not referenced by current code (display length is `DISPLAY_SCREEN_INTERVAL_MS` × number of screens) |
| `CONFIG_CLIENT_WIFI_SSID` | `""` | Primary WiFi SSID (overridden by `wifi.env`) |
| `CONFIG_CLIENT_WIFI_PASS` | `""` | Primary WiFi password |
| `CONFIG_CLIENT_BACKUP_SSID` | `""` | Backup WiFi SSID (overridden by `WIFI_SSID_2` in `wifi.env`) |
| `CONFIG_CLIENT_BACKUP_PASS` | `""` | Backup WiFi password |
| `CONFIG_CLIENT_DISCOVER_TIMEOUT_MS` | 30000 | UDP broadcast discovery timeout (range 5000–120000) |
| `CONFIG_CLIENT_RETRY_INTERVAL_MS` | 3600000 | Autonomous mode retry interval |
| `CONFIG_CLIENT_DEFAULT_SYNC_INTERVAL_SEC` | 600 | Default sync interval until server config is received |

Client runtime state also lives in NVS namespace `client`: `id` (server-assigned ID change), `name` (server-assigned display name), `basic_mode`.

## Self-test at startup

Both apps log a self-test summary at startup after all components are initialized. The output includes SPIFFS status, sensor detection, NVS, heap, and connection mode. This is the primary way to verify correct operation on real hardware.

## ENS160 Sensor Notes

| Feature | Detail |
|---|---|
| I2C address | `0x53` |
| Initial warm-up | ~3 minutes for first valid reading after power-on |
| Stabilization | ~1 hour for accurate readings; 48-hour burn-in for best accuracy |
| Operating mode | Must be set to `0x02` (STANDARD), NOT `0x01` (IDLE) |
| Status flag | Bit 1 of status register (0x20) indicates new data ready |

### ENS160_ENABLE compile-time flag

The `ens160.h` header provides `ENS160_ENABLE` (default 1). Set to 0 before including to skip all ENS160 code:
```c
#define ENS160_ENABLE 0
#include "ens160.h"
```
When disabled: ENS160 init, read, and set_env calls are compiled out. Temperature/humidity from AHT21 still works. Upload JSON omits the eCO2/TVOC/AQI fields and the display shows only 2 screens (basic-mode layout).

## Server WiFi STA mode

The server runs STA-only (no AP): it connects to your home router and hosts the HTTP API on the DHCP-assigned IP. It uses `wifi_manager_init_sta_dual()` with two candidate networks (primary + optional backup); at boot and on disconnect events the manager scans both networks and selects the one with the strongest RSSI (`wifi_manager_rescan_and_switch()`).

Credentials resolution order: NVS namespace `wifi` (`sta_ssid`/`sta_pass`, secondary network `sta_ssid2`/`sta_pass2`) → `wifi.env` (`WIFI_SSID`/`WIFI_PASS`, `WIFI_SSID_2`/`WIFI_PASS_2`) → Kconfig (`CONFIG_SERVER_STA_SSID`, `CONFIG_SERVER_BACKUP_SSID`). If everything is empty, the server will not connect to WiFi.

The `wifi_manager` automatically retries connection with different delays:
- Network not found: retry every 60 seconds
- Wrong password: retry every 3600 seconds (1 hour)
- Other errors: retry every 60 seconds

After 3 consecutive `NO_AP_FOUND` events, the manager automatically switches to the backup SSID (if configured). On next connection, it switches back to primary. The client uses the same dual-SSID mechanism (`CONFIG_CLIENT_BACKUP_SSID`/`PASS` or `WIFI_SSID_2`/`WIFI_PASS_2` in `wifi.env`).

### UDP Broadcast Discovery

The server runs a UDP listener on port 5000 that responds to `AIRMON_DISCOVER` packets with `AIRMON_RESPONSE <ip>`. The client uses this to automatically find the server on the local network, regardless of which WiFi network (primary or backup) either device is connected to.

## Hardware

### Wemos D1 Mini

| Property | Value |
|---|---|
| MCU | ESP8266EX (Xtensa LX106, single core, silicon revision 1) |
| Flash | **4 MB for client, 16 MB for server** (QIO mode, set via `CONFIG_ESPTOOLPY_FLASHSIZE`) |
| RAM | ~107 KB free at boot (IRAM + DRAM) |
| Clock | 80 MHz / 160 MHz (configured to **80 MHz** for power saving) |
| Crystal | 26 MHz |
| Voltage | 3.3 V logic (5 V tolerant on some pins via USB regulator) |
| USB | Micro-B (CH340G USB-to-serial) |
| Pinout | <https://docs.wemos.cc/en/latest/d1/d1_mini.html> |

Key GPIO pins available on headers: D0(GPIO16), D1(GPIO5), D2(GPIO4), D3(GPIO0), D4(GPIO2), D5(GPIO14), D6(GPIO12), D7(GPIO13), D8(GPIO15), RX(GPIO3), TX(GPIO1).

### ENS160+AHT21 Air Quality Sensor Module

| Property | Value |
|---|---|
| Sensors | ENS160 (eCO2, TVOC, AQI) + AHT21 (temperature, humidity) |
| Interface | I2C |
| ENS160 I2C address | `0x53` |
| AHT21 I2C address | `0x38` |
| Supply voltage | 3.3 V – 5 V (module has onboard regulator) |
| Logic level | 3.3 V I2C |
| Replaces | CCS811 (drop-in compatible form factor) |
| Datasheets | ENS160: <https://www.sciosense.com/products/environmental-sensors/ens160-gas-sensor/> ; AHT21: <https://www.aosong.com/product/aht21.html> |

**ENS160** measures equivalent CO2 (eCO2, ppm), total VOC (TVOC, ppb), and provides an Air Quality Index (AQI) rating (1–5). It requires a 48-hour initial burn-in period for accurate readings.

**AHT21** is a capacitive humidity sensor with integrated temperature sensing, ±2 % RH and ±0.3 °C accuracy.

Both sensors share the same I2C bus — each has a unique address, so they coexist without conflict.

### 0.91" OLED Display Module (SSD1306)

| Property | Value |
|---|---|
| Controller | SSD1306 |
| Resolution | **128 × 32 pixels** (physically 32 tall, NOT 64) |
| Interface | I2C |
| I2C address | `0x3C` (confirmed by I2C scan) |
| Supply voltage | 3.3 V – 5 V (module has onboard regulator) |
| Color | White (monochrome) |
| Datasheet | <https://cdn-shop.adafruit.com/datasheets/SSD1306.pdf> |

**Critical:** The display is physically **128x32**, not 128x64. Pixels with y >= 32 are invisible. Always set `oled.height = 32`. Framebuffer size is `128 * 32 / 8 = 512` bytes.

#### Working SSD1306 initialization code

```cpp
#include "ssd1306.h"

extern "C" {
#include <stdio.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_system.h"
#include "esp_err.h"
#include "driver/i2c.h"
}

#define SDA_PIN 4
#define SCL_PIN 5
#define I2C_BUS I2C_NUM_0

static ssd1306_t oled;
static uint8_t fb[128 * 32 / 8];  // 512 bytes for 128x32

// In app_main():
i2c_config_t conf = {};
conf.mode = I2C_MODE_MASTER;
conf.sda_io_num = (gpio_num_t)SDA_PIN;   // GPIO4 = D2
conf.scl_io_num = (gpio_num_t)SCL_PIN;   // GPIO5 = D1
conf.sda_pullup_en = GPIO_PULLUP_ENABLE;
conf.scl_pullup_en = GPIO_PULLUP_ENABLE;
conf.clk_stretch_tick = 300;
ESP_ERROR_CHECK(i2c_driver_install(I2C_BUS, conf.mode));
ESP_ERROR_CHECK(i2c_param_config(I2C_BUS, &conf));

oled.i2c_port = I2C_BUS;
oled.i2c_addr = SSD1306_I2C_ADDR_0;   // 0x3C
oled.screen = SSD1306_SCREEN;
oled.width = 128;
oled.height = 32;                       // MUST be 32, not 64

ssd1306_init(&oled);                    // Returns 0 on success, -5 (-EIO) if I2C fails
ssd1306_set_whole_display_lighting(&oled, false);
memset(fb, 0x00, sizeof(fb));

// ... draw into fb using ssd1306_draw_pixel, ssd1306_draw_string, etc. ...

ssd1306_load_frame_buffer(&oled, fb);   // Send fb to display
ssd1306_display_on(&oled, true);        // Turn display on
```

#### SSD1306 driver API (ssd1306.h)

Key functions that work:

| Function | Purpose |
|---|---|
| `ssd1306_init(&oled)` | Initialize display. Returns 0 on success, -5 (-EIO) on I2C failure |
| `ssd1306_display_on(&oled, bool on)` | Turn display on/off |
| `ssd1306_set_whole_display_lighting(&oled, bool light)` | All pixels on (true) or normal (false) |
| `ssd1306_set_contrast(&oled, uint8_t contrast)` | Set contrast 0–255 (default 0x9f) |
| `ssd1306_set_inversion(&oled, bool on)` | Invert display |
| `ssd1306_load_frame_buffer(&oled, fb)` | Send 512-byte framebuffer to display RAM |
| `ssd1306_clear_screen(&oled)` | Clear display RAM |
| `ssd1306_draw_pixel(&oled, fb, x, y, color)` | Set pixel. x: 0–127, y: 0–31 |
| `ssd1306_draw_hline(&oled, fb, x, y, w, color)` | Horizontal line |
| `ssd1306_draw_vline(&oled, fb, x, y, h, color)` | Vertical line |
| `ssd1306_draw_rectangle(&oled, fb, x, y, w, h, color)` | Rectangle outline |
| `ssd1306_fill_rectangle(&oled, fb, x, y, w, h, color)` | Filled rectangle |
| `ssd1306_draw_char(&oled, fb, font, x, y, c, fg, bg)` | Draw single character |
| `ssd1306_draw_string(&oled, fb, font, x, y, str, fg, bg)` | Draw string |

Colors: `OLED_COLOR_WHITE` (1), `OLED_COLOR_BLACK` (0), `OLED_COLOR_INVERT` (2), `OLED_COLOR_TRANSPARENT` (-1)

#### Scaled font rendering (2x for readability on 128x32)

GLCD 5x7 at 1x is too small. Use 2x scaling:

```cpp
static void draw_char_scaled(const font_info_t *font, int x0, int y0, char c, int scale) {
    const font_char_desc_t *d = font_get_char_desc(font, c);
    if (!d) return;
    const uint8_t *bitmap = font->bitmap + d->offset;
    int bytes_per_row = (d->width + 7) / 8;
    for (int y = 0; y < font->height; y++) {
        for (int x = 0; x < d->width; x++) {
            uint8_t byte_idx = bytes_per_row * y + x / 8;
            uint8_t bit_idx = 7 - (x % 8);
            if (bitmap[byte_idx] & (1 << bit_idx)) {
                for (int sy = 0; sy < scale; sy++) {
                    for (int sx = 0; sx < scale; sx++) {
                        ssd1306_draw_pixel(&oled, fb, x0 + x*scale + sx, y0 + y*scale + sy, OLED_COLOR_WHITE);
                    }
                }
            }
        }
    }
}

static void draw_string_scaled(const font_info_t *font, int x0, int y0, const char *str, int scale) {
    int x = x0;
    while (*str) {
        draw_char_scaled(font, x, y0, *str, scale);
        const font_char_desc_t *d = font_get_char_desc(font, *str);
        x += (d ? d->width * scale : scale);
        str++;
        if (*str) x += font->c * scale;
    }
}

// Usage: GLCD 5x7 at 2x → each char is ~12×14 px, ~2 lines fit on 128×32
const font_info_t *font = font_builtin_fonts[FONT_FACE_GLCD5x7];
draw_string_scaled(font, 0, 0, "LINE1", 2);   // y=0..13
draw_string_scaled(font, 0, 16, "LINE2", 2);   // y=16..29
```

#### Available fonts

| Enum | Name | Size | Char range | Notes |
|---|---|---|---|---|
| `FONT_FACE_GLCD5x7` | GLCD 5×7 | 5w×7h | 0–255 | Default, works; use with 2x scale |
| `FONT_FACE_COMPACT_6X8` | Compact 6×8 | 6w×8h | 0x20–0xFF | Latin + Cyrillic CP1251 |

#### I2C scanning (for debugging)

```cpp
for (int addr = 1; addr < 127; addr++) {
    i2c_cmd_handle_t cmd = i2c_cmd_link_create();
    i2c_master_start(cmd);
    i2c_master_write_byte(cmd, (addr << 1) | I2C_MASTER_WRITE, true);
    i2c_master_stop(cmd);
    esp_err_t ret = i2c_master_cmd_begin(I2C_BUS, cmd, 100 / portTICK_PERIOD_MS);
    i2c_cmd_link_delete(cmd);
    if (ret == ESP_OK) printf("I2C device found at 0x%02X\n", addr);
}
```

#### Serial debug output

Use `printf()` in `app_main()` — runtime log output appears on UART0 at **115200** baud (boot ROM / reset messages print at 74880). Read it from the Podman container:

Prefer the project wrapper. It automatically selects the stable container alias
and falls back to the corresponding `/dev/ttyUSB*` device:

```bash
./scripts/dev.sh ./scripts/monitor.sh client
./scripts/dev.sh ./scripts/monitor.sh server
```

A manual one-shot capture inside the container:

```python
python3 -c "
import serial, time
import sys
port = sys.argv[1] if len(sys.argv) > 1 else '/dev/esp-client'
ser = serial.Serial(port, 115200, timeout=1)   # 74880 for bootloader logs
ser.dtr = False; ser.rts = True; time.sleep(0.1); ser.rts = False; time.sleep(2)
buf = b''; deadline = time.time() + 5
while time.time() < deadline:
    data = ser.read(4096)
    if data: buf += data
    elif len(buf) > 0: break
ser.close(); print(buf.decode('utf-8', errors='replace'))
" /dev/esp-client   # Client
# or: " /dev/esp-server   # Server
```

**Note:** `idf.py monitor` may fail in the container with a termios error. Use
`scripts/monitor.sh`, the Python script above, or `picocom` instead.

## Wiring / I2C bus layout

All three devices share a **single I2C bus** (bus 0). The Wemos D1 Mini acts as I2C master.

```
Wemos D1 Mini                    I2C Bus (shared SDA + SCL)
┌─────────────┐                  ┌──────────────────────────────┐
│ 3V3         ├──────────────────┤ VCC (all modules)            │
│ GND         ├──────────────────┤ GND (all modules)            │
│ D2 (GPIO4)  ├──── SDA ────────┤ SDA → ENS160+AHT21, SSD1306  │
│ D1 (GPIO5)  ├──── SCL ────────┤ SCL → ENS160+AHT21, SSD1306  │
└─────────────┘                  └──────────────────────────────┘
```

| Connection | Wemos D1 Mini Pin | GPIO |
|---|---|---|
| I2C SDA | D2 | GPIO4 |
| I2C SCL | D1 | GPIO5 |
| 3.3 V power | 3V3 | — |
| Ground | GND | — |

**Important:** All modules operate at 3.3 V logic. The Wemos D1 Mini GPIO pins are 3.3 V, so no level shifters are needed. Power all modules from the Wemos 3V3 pin (check total current draw — OLED ~20 mA, sensors ~1 mA).

### Tactile Button (Display Wake)

| Property | Value |
|---|---|
| Type | Momentary tactile switch (NO - normally open) |
| GPIO | D6 (GPIO12) = input with internal pull-up, D5 (GPIO14) = output LOW |
| Wiring | Button connects D5 (GPIO14) and D6 (GPIO12) |
| Active | Low (pressed = GPIO12 reads 0) |
| Polling | `button_is_pressed_debounced()` (50 ms debounce, 5 s long-press ignore) in the main loop |
| Light-sleep wake | `gpio_wakeup_enable(GPIO12, GPIO_INTR_LOW_LEVEL)` before `esp_light_sleep_start()` |
| Behavior | Press → wake → sensor read + display ON for 12 s (3 screens × 4 s) + upload cycle, then auto-off and sleep |

```
Wemos D1 Mini
┌─────────────┐
│ D5 (GPIO14) ├────┐   output LOW (always GND)
│ D6 (GPIO12) ├────┤   input + pull-up, polled; LOW wakes light sleep
└─────────────┘    │
                ┌──┴──┐
                │ BTN │  (tactile switch, NO)
                └──┬──┘
                   │
```

GPIO12 (D6) is chosen because it has no special boot-strapping requirements. GPIO14 (D5) drives the button's ground side — no external resistor needed.

### I2C device addresses on the bus

| Device | I2C Address |
|---|---|
| SSD1306 OLED | `0x3C` |
| ENS160 | `0x53` |
| AHT21 | `0x38` |

No address conflicts exist. All three devices can coexist on the same bus.

## Architecture

- `apps/server/main/main.c` — Server entry: NVS → data_store → registry_load → WiFi (STA-only) → SNTP → HTTP server start → main loop with stale checker
- `apps/server/main/http_server.c` — HTTP REST API handlers (19 URIs incl. CSV export, aggregated data, client rename/re-ID/delete, basic mode), web UI, sync interval/timezone config
- `apps/server/main/data_store.c` — Per-client SPIFFS ring buffer for sensor records
- `apps/server/main/client_registry.c` — Client metadata (name, online status, IP, basic mode), pending ID mappings, NVS persistence, staleness check
- `apps/client/main/main.c` — Client entry: NVS → display_init → sensor init → storage init → WiFi sync init → separate FreeRTOS task `client_task` for main loop (sensor reads, display updates, WiFi sync)
- `apps/client/main/wifi_sync.c` — UDP discovery, HTTP upload, server config parsing (time/interval/name/timezone/basic mode), NVS-persisted client identity (`client:id`, `client:name`, `client:basic_mode`)
- `apps/client/main/data_storage.c` — Local SPIFFS ring buffer for unsynced records
- `components/display/` — C Display wrapper around `ssd1306.c` SSD1306 driver (third-party, MIT licensed)
- `components/sensors/` — ENS160 and AHT21 I2C sensor drivers
- `components/fonts/` — Compile-time bitmap font library (GLCD 5x7, Terminus, etc.)
- `components/wifi/` — WiFi manager: STA-only with retry logic (60s for network not found, 60min for auth fail)

## Configuration

- `wifi.env` — WiFi credentials and optional fallback server IP (gitignored, loaded at build time by `cmake/wifi_config.cmake`)
- `sdkconfig` — ESP-IDF project configuration (gitignored, local only)
- ESP-IDF version: v3.4 (`release/v3.4` branch, pinned to `5735073` in `Dockerfile`)
- Flash mode: QIO, 40 MHz
- Flash size: **4 MB for client, 16 MB for server** (auto-detected by `boot:` from partition table)
- CPU frequency: 80 MHz
- Monitor baud: 115200 runtime, 74880 bootloader (use `BAUD=74880 ./scripts/monitor.sh …`)

Credential priority for both apps: **NVS** → **`wifi.env`** → **Kconfig defaults**.

## Adding new I2C drivers

When adding drivers for ENS160 or AHT21:

1. Create C source/header in `components/sensors/` (e.g., `xyz.c`, `include/xyz.h`)
2. Register in `components/sensors/CMakeLists.txt` under `SRCS`
3. Use `i2c_master_cmd_begin(I2C_NUM_0, ...)` for I2C transactions
4. Include FreeRTOS/ESP headers in `extern "C" {}` blocks from C++ files
