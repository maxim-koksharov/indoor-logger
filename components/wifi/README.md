# WiFi Manager

ESP8266 WiFi connection helper supporting Station (STA), dual-STA with
RSSI-based network selection, and legacy Access Point (AP) modes.
Both project applications use STA mode only; the AP helpers remain for
provisioning experiments.

## Files

| File | Description |
|---|---|
| `wifi_manager.c` / `include/wifi_manager.h` | WiFi mode management |

## Dependencies

- `esp_wifi` (ESP-IDF)
- `esp_event` (ESP-IDF)
- `tcpip_adapter` (ESP-IDF)
- `nvs_flash` (ESP-IDF)

## Modes

| Function | Mode | Description |
|---|---|---|
| `wifi_manager_init_sta()` | STA | Connect to one existing WiFi network |
| `wifi_manager_init_sta_dual()` | STA ×2 | Two candidate networks; scan at boot and pick the strongest RSSI (pass NULL/empty to skip a network) |
| `wifi_manager_init_ap()` | AP | Create a WiFi access point (legacy) |
| `wifi_manager_init_ap_with_sta_fallback()` | APSTA → AP | Try STA first; if it fails, fall back to AP-only (legacy) |

## Runtime helpers

| Function | Purpose |
|---|---|
| `wifi_manager_is_connected()` | STA connection state |
| `wifi_manager_get_ip()` / `wifi_manager_get_ap_ip()` | Interface IP strings |
| `wifi_manager_get_mac()` | STA MAC address ("AA:BB:CC:DD:EE:FF") |
| `wifi_manager_set_backup()` | Set/replace backup STA credentials at runtime |
| `wifi_manager_get_current_ssid()` | SSID the STA is currently attached to |
| `wifi_manager_rescan_and_switch()` | Re-scan both networks and switch if the other has clearly stronger RSSI (periodic re-evaluation; safe when disconnected) |

## Usage

```c
#include "wifi_manager.h"

// STA only
wifi_manager_init_sta("HomeWiFi", "password");

// Dual STA: strongest of two networks, automatic failover
wifi_manager_init_sta_dual("HomeWiFi", "home_password",
                           "BackupWiFi", "backup_password");

// Check connection
bool connected = wifi_manager_is_connected();

// Get IP
char ip[16];
wifi_manager_get_ip(ip, sizeof(ip));
```

## Reconnect behavior

| Disconnect reason | Code | Retry delay |
|---|---|---|
| Network not found | 201 (`WIFI_REASON_NO_AP_FOUND`) | 60 s |
| Wrong password | 2, 4, 204 | 3600 s (1 h) |
| Other reasons | various | 60 s |

- After 3 consecutive `NO_AP_FOUND` events the manager switches to the other
  configured network and re-scans RSSI.
- Reconnect delays run in a dedicated retry task, never in the system event loop.

## Important Notes

- `esp_event_loop_create_default()` is called internally by each init function.
  **Calling init twice crashes** (`ESP_ERR_INVALID_STATE` → abort).
- STA auto-reconnects on disconnect (event handler schedules the retry task).
- The apps stop and restart WiFi around light-sleep cycles; always guard with
  `esp_wifi_get_state()` before `esp_wifi_stop()`.
- Legacy AP mode was `AirMon-Server` on channel 1, max 4 connections.
