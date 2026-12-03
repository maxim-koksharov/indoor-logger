# Air Quality Monitor — ESP8266 RTOS SDK

ESP8266-based indoor air quality monitoring system with OLED display, ENS160+AHT21 sensors, WiFi data sync, and a web dashboard.

## System Overview

Two ESP8266 devices communicating over WiFi (both connect to your home router):

```
┌────────────────────┐      WiFi (STA)       ┌────────────────────┐
│   Server (16MB)    │◄─────────────────────►│   Client (4MB)     │
│                    │    Your Home Router   │                    │
│  STA mode          │      192.168.x.x      │  STA mode          │
│  HTTP REST API     │                       │  OLED Display      │
│  Web Dashboard     │                       │  ENS160 + AHT21    │
│  Data Aggregation  │                       │  Local SPIFFS      │
│  UDP discovery     │                       │  WiFi sync         │
│  Backup WiFi       │                       │  UDP discovery     │
│  Timezone config   │                       │  Fallback SERVER_IP│
└────────────────────┘                       └────────────────────┘
```

**WiFi Mode:**
- **Server**: STA-only (connects to your router). Supports primary + backup SSID.
- **Client**: STA-only (connects to the same router). Discovers server via UDP broadcast.

**Server Discovery:** Client sends UDP broadcast to port 5000. Server responds with its IP. No static IP needed.

## Hardware Requirements

- 2× Wemos D1 Mini (ESP8266EX) — 4MB flash for the client, 16MB for the server
- 1× ENS160 + AHT21 air quality sensor module (I2C)
- 1× 0.91" SSD1306 OLED display 128×32 (I2C)
- 1× Tactile button (optional, GPIO12)
- Breadboard and jumper wires

### Wiring

All three I2C devices share a single bus (bus 0):

| Wemos Pin | GPIO | Connection |
|---|---|---|
| D1 | GPIO5 | I2C SCL (OLED + ENS160 + AHT21) |
| D2 | GPIO4 | I2C SDA (OLED + ENS160 + AHT21) |
| D5 | GPIO14 | Output LOW (button GND) |
| D6 | GPIO12 | Input pull-up (button sense) |
| 3V3 | — | VCC (all modules) |
| GND | — | GND (all modules) |

| Device | I2C Address |
|---|---|
| SSD1306 OLED | `0x3C` |
| ENS160 | `0x53` |
| AHT21 | `0x38` |

## Build System

The project uses the standard ESP-IDF CMake build system.
**SDK**: ESP8266 RTOS SDK v3.4 (`/opt/esp8266/ESP8266_RTOS_SDK`)
**Toolchain**: `/opt/esp8266/xtensa-lx106-elf/bin`

All commands run inside the rootless Podman container:

```bash
./scripts/dev.sh build
./scripts/dev.sh bash
```

### Menuconfig (one-time setup)

```bash
# Client: Client ID, WiFi SSID/pass
idf.py -C apps/client menuconfig

# Server: WiFi SSID/pass (primary + backup)
idf.py -C apps/server menuconfig
```

### Build

```bash
./scripts/dev.sh ./scripts/build.sh client
./scripts/dev.sh ./scripts/build.sh server
```

For the standard `idf.py` wrappers, start a shell first:

```bash
./scripts/dev.sh bash -lc 'cd /workspace/apps/client && idf.py build'
./scripts/dev.sh bash -lc 'cd /workspace/apps/server && idf.py build'
```

### Flash

```bash
./scripts/dev.sh ./scripts/flash.sh client
./scripts/dev.sh ./scripts/flash.sh server
```

Use `BAUD=74880` with `scripts/monitor.sh` when capturing a bootloader log. The
monitor command does not flash the board.

```bash
./scripts/dev.sh ./scripts/monitor.sh client
./scripts/dev.sh ./scripts/monitor.sh server
```

### Clean

```bash
./scripts/dev.sh bash -lc 'cd /workspace/apps/client && idf.py fullclean'
./scripts/dev.sh bash -lc 'cd /workspace/apps/server && idf.py fullclean'
```

> For the full command list, including monitor and erase, see `AGENTS.md`.

## WiFi Configuration

WiFi SSID and password are read from `/workspace/wifi.env` at build time. Create the file (it is gitignored):

```bash
cat > /workspace/wifi.env <<EOF
WIFI_SSID=MyHomeWiFi
WIFI_PASS=MyPassword
WIFI_SSID_2=MyBackupWiFi
WIFI_PASS_2=MyBackupPassword
SERVER_IP=192.168.1.100
EOF
```

`WIFI_SSID_2`/`WIFI_PASS_2` are optional (second network for RSSI-based dual-STA selection). `SERVER_IP` is optional. It is used by the client as a fallback when UDP broadcast discovery is blocked by the router.

You can still override credentials via `menuconfig` or NVS if needed.

### Server

```bash
idf.py -C apps/server menuconfig
# Server Configuration → Primary WiFi SSID & Password
#                      → Backup WiFi SSID & Password (optional)
idf.py -C apps/server build
./scripts/dev.sh ./scripts/flash.sh server
```

**Operating mode:**
- The server connects to your router (STA mode)
- Supports a primary and a backup WiFi network (switches after 3 failed attempts)
- Runs a UDP discovery service on port 5000
- The client finds the server automatically via UDP broadcast
- When the network is unreachable → retries connection every 60 sec
- On wrong password → retries every 60 min

**NVS (alternative to menuconfig):**
Credentials can be stored in NVS (survives reflash):
```c
// Via provisioning or a debug script:
nvs_set_str("wifi", "sta_ssid", "YourNetwork");
nvs_set_str("wifi", "sta_pass", "YourPassword");
nvs_commit();
```
NVS takes precedence over menuconfig.

### Client

```bash
idf.py -C apps/client menuconfig
# Client Configuration → Client device identifier
#                      → WiFi SSID (same as server)
#                      → WiFi password (same as server)
idf.py -C apps/client build
./scripts/dev.sh ./scripts/flash.sh client
```

**Operating mode:**
- The client connects to the same router (STA mode)
- Sends a UDP broadcast on port 5000 to discover the server
- Automatically uses the IP returned by the server for data uploads
- Falls back to `SERVER_IP` from `wifi.env` if broadcast discovery is blocked
- Runs a state machine:
  - `DISCOVERING` — connect to WiFi, discover server
  - `CONNECTED` — upload records, apply server config, sleep for sync interval
  - `AUTONOMOUS` — keep reading sensors locally, retry discovery every hour

### What is `menuconfig` and why do I need it?

`idf.py menuconfig` opens a text-based project configuration UI.
It lets you change build parameters without editing source files:

**WiFi credentials** are read from `wifi.env` at build time. Use `menuconfig` only if you want to override them or store them in the firmware image directly.

**For the client** (`Client Configuration`):
- `Client device identifier` — unique device ID (default `test_client`).
  Used as `?id=<client_id>` when uploading to the server.
- `Display auto-off timeout` — legacy option, ignored by the current
  button/light-sleep logic.
- `Discovery timeout / retry interval / default sync interval` — discovery and sync behavior.

Changes are saved in `sdkconfig` and applied on `idf.py build`.
The config options are exposed in code as `CONFIG_CLIENT_ID`, etc.

**Display:** Off by default. Turns on for 12 seconds on a button press
(3 screens × 4 seconds: temp/humidity/time → CO₂/VOC/AQI → assigned name;
2 screens in basic mode). A button wake also reads the sensors and runs an
upload cycle.

### Serial Monitor

`idf.py monitor` may fail inside the container with a termios error.
Use this Python script instead:

```bash
python3 -c "
import serial, time
ser = serial.Serial('/dev/ttyUSB0', 74880, timeout=1)
ser.dtr = False; ser.rts = True; time.sleep(0.1); ser.rts = False; time.sleep(2)
buf = b''; deadline = time.time() + 10
while time.time() < deadline:
    data = ser.read(4096)
    if data: buf += data
    elif len(buf) > 0: break
ser.close(); print(buf.decode('utf-8', errors='replace'))
"
```

## USB Connection & Serial Debug

Both ESP8266 boards are connected to the host via USB and are passed through to the
container by `compose.yml` and `scripts/hardware.sh`. All build, flash, and serial debug commands
work **from inside the container** — there is no need to switch to the host shell.

### Device Mapping

| Detected adapter | Board | Container device |
|---|---|---|
| First supported USB-UART | Client | `/dev/esp-client`, original `/dev/ttyUSB*` |
| Second supported USB-UART | Server | `/dev/esp-server`, original `/dev/ttyUSB*` |

Supported adapters are FT232 `0403:6001`, CH340/CH341 `1a86:7523` or
`1a86:5523`, and CP2102 `10c4:ea60`. Unrelated serial devices (for example a
Steam Controller ACM port) are not passed through. Pin the physical devices by
creating `.env.local` with:

```bash
ESP_CLIENT_HOST=/dev/ttyUSB0
ESP_SERVER_HOST=/dev/ttyUSB1
```

The container is configured for rootless Podman:
- `scripts/hardware.sh` detects supported ESP8266 USB-UART adapters and writes
  their passthrough to `.runtime/compose.hardware.yml`
- `userns_mode: keep-id` and `group_add: keep-groups` map the host user and its
  serial-group membership into the container
- `device_cgroup_rules` are intentionally not used because rootless Podman does
  not support them

### Verifying the connection

Run the complete host and container check:

```bash
./scripts/dev.sh doctor
```

Open a shell and inspect only the devices:

```bash
./scripts/dev.sh bash

# Inside the container:
ls -l /dev/esp-client /dev/esp-server /dev/ttyUSB* 2>/dev/null
lsusb
id
```

If `/dev/ttyUSB*` are missing, check the physical connection first. If they are
visible but not accessible, run the one-time host setup and start a new login
session:

```bash
sudo ./scripts/setup-host.sh
```

### Tailing serial output

Capture a boot log without leaving the container:

```bash
DURATION=10 BAUD=74880 ./scripts/dev.sh ./scripts/monitor.sh client
```

For the server, replace `client` with `server`.

### Continuous log tail (interactive)

```bash
./scripts/dev.sh ./scripts/monitor.sh client
```

Press Ctrl+C to stop. To capture fresh boot output, press RST on the board.

### Flashing a board

The project flash wrappers are the preferred path. Flashing is performed only
when the user explicitly requests it:

```bash
./scripts/dev.sh ./scripts/flash.sh client
./scripts/dev.sh ./scripts/flash.sh server
```

### Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `Could not open /dev/ttyUSB*` | Device busy or not present | Unplug/replug the USB cable; check `lsusb` and `./scripts/doctor.sh` |
| `Permission denied` on `/dev/ttyUSB*` | Missing serial-group membership or udev rule | `sudo ./scripts/setup-host.sh`, then re-login/reboot and replug the board |
| `esptool: failed to connect` | Wrong port or board not in flash mode | Hold `FLASH` button on Wemos D1 Mini during reset, or check wiring |
| Container cannot see the adapter | Unsupported/ignored USB-UART chip | Add its `vendor:product` ID to `ESP_SERIAL_IDS` in `.env.local` and rerun `./scripts/hardware.sh` |
| Garbled serial output | Wrong baud rate | Wemos D1 Mini bootloader prints at **74880 baud**, runtime at **115200** |

## Self-Test

On startup, both applications log a self-test summary.
This is the primary way to verify that everything works:

**Server:**
```
=== SELF-TEST ===
  SPIFFS: OK (total=... used=...)
  NVS: OK
  Registry: 0 clients loaded, 16 slots free
  HTTP: OK
  SNTP: synced
  STA: connected
  Primary SSID: YourNetwork
  Active SSID: YourNetwork
  UDP discovery: port 5000
  Time source: NTP
  IP: 192.168.1.100
  Heap: 102 KB free
=== END SELF-TEST ===
```

**Client:**
```
=== SELF-TEST ===
  NVS: OK
  I2C: init OK (SDA=GPIO4 SCL=GPIO5)
  Display: OK
  ENS160: detected
  AHT21: detected
  SPIFFS: OK (total=... used=...)
  Storage: 125 records saved
  Client ID: living_room
  Primary SSID: MyHomeWiFi
  Time source: server
  Basic mode: false
  Heap at init: 64 KB
=== END SELF-TEST ===
```

## API Endpoints (Server)

Once connected to the router, the server is reachable on the DHCP-assigned IP (or a static one).
Use the IP directly: `http://192.168.1.100/`

| Method | URI | Description |
|---|---|---|
| GET | `/` | Web dashboard (embedded HTML) |
| GET | `/api/health` | Server status, uptime, free heap, clients online |
| GET | `/api/clients` | List all registered clients |
| GET | `/api/client?id=<id>` | Client details + last 24 records |
| DELETE | `/api/client?id=<id>` | Remove a client (registry + stored data) |
| POST | `/api/upload?id=<id>` | Upload sensor data JSON. Response includes `timestamp`, `sync_interval`, `name`, `timezone`, `basic_mode`, `client_id` |
| GET | `/api/data?id=<id>&offset=&limit=&since=` | Query stored records |
| GET | `/api/data/aggregated?id=<id>&since=&bucket=` | Time-bucketed aggregated series |
| GET | `/api/export/csv?id=<id>&since=` | Download client data as CSV |
| GET | `/api/storage` | SPIFFS total / used / free bytes |
| GET | `/api/time` | Current server timestamp |
| GET | `/api/sync-interval` | Get current sync interval (seconds) |
| POST | `/api/sync-interval?value=<sec>` | Set sync interval (seconds) |
| GET | `/api/timezone` | Get current POSIX timezone string |
| POST | `/api/timezone?value=<tz>` | Set POSIX timezone string |
| GET | `/api/client/name?id=<id>&name=<name>` | Rename a client |
| POST | `/api/client/id?id=<id>&new_id=<id>` | Change a client ID (old data is migrated, client re-provisions) |
| GET | `/api/client/basic-mode?id=<id>` | Get client basic mode flag |
| POST | `/api/client/basic-mode?id=<id>&value=<0\|1>` | Toggle basic mode (temperature/humidity only, no ENS160) |

### Upload JSON Format

```json
{
  "id": "living_room",
  "name": "Living Room",
  "readings": [
    {"ts": 1700000000, "up": 1234, "t": 25.5, "h": 55, "c": 400, "v": 100, "a": 1}
  ]
}
```

`c`/`v`/`a` (eCO₂ / TVOC / AQI) are omitted when ENS160 is disabled or the client runs in basic mode. The server also accepts a bare readings array and long field aliases (`temp`, `hum`, `eco2`, `tvoc`, `aqi`).

### Data Storage Format (SPIFFS)

Each client's data is stored in `/spiffs/<client_id>.dat` as a binary ring buffer:

- **Header** (49 bytes): magic, version, client_id, max_records, write_idx, count
- **Records** (14 bytes each): timestamp, temp*100, hum*100, eco2, tvoc, aqi, pad

## Configuration Details

### Client ID

Configured via `menuconfig` → `Client Configuration → Client device identifier`.
Used in `POST /api/upload?id=<client_id>` and as the data filename on the server.

### Server STA Mode

The server connects to your home WiFi (router) to host the HTTP API — there is no access point mode.
Credentials are read from `wifi.env`, set via `menuconfig` (Server Configuration → SERVER_STA_SSID/PASS,
SERVER_BACKUP_SSID/PASS), or stored in NVS (`wifi:sta_ssid`, `wifi:sta_pass`, `wifi:sta_ssid2`,
`wifi:sta_pass2`). With two networks configured, the WiFi manager scans both and keeps the one with
the strongest RSSI.

**Retry behavior:**
- On network not found → retry every 60 sec
- On auth failure (wrong password) → retry every 60 min
- On other connection errors → retry every 60 sec
- After 3 consecutive `NO_AP_FOUND` events → switch to backup SSID (if configured)

### Timezone

The server uses **Lisbon (WET/WEST)** by default:

```
WET0WEST,M3.5.0/1,M10.5.0/2
```

Change it at runtime from the web dashboard or via the API:

```bash
# Set to UTC
curl -X POST "http://192.168.1.100/api/timezone?value=UTC0"

# Set to Berlin
curl -X POST "http://192.168.1.100/api/timezone?value=CET-1CEST,M3.5.0/2,M10.5.0/3"
```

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

The timezone is stored in NVS and pushed to the client on every upload, so both devices display the same local time.

### ENS160

ENS160 requires ~3 minutes of warm-up for the first reading and ~1 hour to stabilize.
To disable ENS160 at compile time:

```c
#define ENS160_ENABLE 0
#include "ens160.h"
```

## Known ESP8266 Limitations

- **`%f` in printf/snprintf**: Not supported without `CONFIG_NEWLIB_STDOUT_FLOATING_POINT` (+28 KB). Use integer arithmetic: `(int)(val * 10) % 10`.
- **`vTaskDelay()` in `app_main()`**: Causes `rst cause: 2`. Use `xTaskCreate()` for main loops.
- **`esp_event_loop_create_default()`**: Only call once. Crashes on second call.
- **`esp_task_wdt_add()`**: Not available in v3.4. Use `esp_task_wdt_reset()` in each loop.
- **`httpd_resp_send_err()`**: Not available in v3.4. Use `httpd_resp_send_404()`/`httpd_resp_send_500()` or manually set type+send.
- **HTTP server URI wildcards**: ESP-IDF v3.4 does exact `strncmp` matching only. No `*` wildcard support. Use exact paths with query parameters.
- **mDNS not available on ESP8266**: mdns.h references `ip6_addr_t` which is not defined. Use UDP broadcast discovery (port 5000) instead.
- **WiFi retry behavior**:
  - Network not found (reason 201) → retry after 60 seconds
  - Wrong password (reason 2, 4, 204) → retry after 3600 seconds (1 hour)
  - Other disconnect reasons → retry after 60 seconds
  - After 3 consecutive NO_AP_FOUND → automatically switch to backup SSID

## Components

| Component | Description |
|---|---|
| `components/display/` | C wrapper for SSD1306 OLED driver (128×32, I2C) |
| `components/sensors/` | ENS160 (eCO₂, TVOC, AQI) + AHT21 (T, RH) I2C drivers |
| `components/fonts/` | Bitmap font library (GLCD 5×7 compiled by default; Compact 6×8 available behind `FONTS_COMPACT_6X8`) |
| `components/wifi/` | WiFi manager for STA-only with retry logic |

## Data Flow

```
Client                             Server
──────                             ──────
ENS160 + AHT21 → sensor_read()
        │
        ▼
data_storage_append()  ← SPIFFS ring buffer
        │
        ▼ (every sync interval, default 600s, via router)
UDP broadcast → port 5000 → discovery
        │
        ▼
wifi_sync_upload()  ─── POST /api/upload?id=<id> ──→  data_store_append()
                                                          │
                                                          ▼
                                                     SPIFFS per-client .dat
                                                          │
                                                     Web UI (GET /)
```

**Discovery Protocol:**
1. Client sends `AIRMON_DISCOVER` to UDP broadcast:5000
2. Server responds with `AIRMON_RESPONSE <ip>`
3. Client caches the IP and uses it for all upload requests
4. If broadcast is blocked, client falls back to `SERVER_IP` from `wifi.env`
5. On upload error → rediscovery on the next sync cycle

**Server Config Push:**
Each upload response includes the current `timestamp`, `sync_interval`, `name`, and `timezone`. The client applies these immediately:
- System time is set from the server timestamp
- Sync interval is updated (default 600 s, configurable via web UI/API)
- Assigned name is shown briefly on the OLED and used in the web UI
- Timezone is applied so the OLED clock matches the server

## Project Structure

```
├── cmake/                    # CMake helpers
│   ├── wifi_config.cmake     # Loads wifi.env at build time
│   └── generate_partitions.py # Auto-sized partition table generator
├── components/               # Shared IDF-style components
│   ├── display/              # SSD1306 OLED driver + C wrapper
│   ├── sensors/              # ENS160 + AHT21 I2C drivers
│   ├── fonts/                # Bitmap font library
│   └── wifi/                 # WiFi manager (STA/STA-dual, retry logic)
├── apps/
│   ├── server/               # Server firmware (16MB flash)
│   │   └── main/             # main.c, data_store.c, client_registry.c, http_server.c, web_ui.h
│   └── client/               # Client firmware (4MB flash)
│       └── main/             # main.c, data_storage.c, wifi_sync.c, button.c
│   (partitions_<app>.csv are generated at build time)
├── schema/                   # KiCad PCB project (sensor shield) + production outputs
├── scripts/
│   ├── build.sh              # Two-pass ESP8266 build wrapper
│   ├── chip-info.sh          # ESP8266 chip and flash identification
│   ├── dev.sh                # Build and start the rootless Podman environment
│   ├── doctor.sh             # Host environment checks
│   ├── doctor-container.sh   # Container environment checks
│   ├── flash.sh              # Flash wrapper
│   ├── hardware.sh           # Generate the connected USB-device override
│   ├── lib.sh                # Shared script configuration
│   ├── monitor.sh            # Client/server UART monitor
│   ├── README.md             # Script execution contexts and options
│   ├── setup-host.sh         # Persistent udev/group setup
│   └── update-tools.sh       # Dockerfile version-pin updater
├── rules/                    # OpenCode language and workflow instructions
├── .opencode/agents/         # Project-local OpenCode agents
├── compose.yml               # Rootless Podman services
├── docker-entrypoint.sh      # ESP8266 environment initialization
├── Dockerfile                # ESP8266 RTOS SDK and OpenCode image
├── wifi.env                  # WiFi credentials (gitignored)
├── README.md
└── AGENTS.md
```

## License

Project code: MIT. Third-party components have their own licenses.
