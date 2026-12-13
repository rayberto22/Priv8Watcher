# What the Priv8 dongle can do for Watcher (checked 2026-12-04)

Source: `~/Documents/iphone/Priv8Scout/PROBE.md`, `Firmware/priv8-probe/src/main.cpp` (read only), plus live captures in
`Fixtures/`. **The dongle firmware is never changed by this project** (owner's rule). Never send `log.clear`,
`pair.clear` or `found.set`.

## Hardware and firmware
- LILYGO T-Dongle-C5 (ESP32-C5: WiFi 2.4 + 5 GHz, BLE 5). USB power only. Advertises as `Priv8Dongle-1314`.
- Firmware 0.19.0, protocol v1. Pairing required (six digits on the dongle's screen); it remembers three devices.
  The owner's iPhone and Mac are already paired. iOS keeps the bond per phone, so a second app on the same
  iPhone uses the existing bond (to be confirmed on the phone).

## Link
- BLE GATT. Service `7C1D0001-8B7E-4C6A-9F3A-5E2D1B0A4F10`; command `…0002…` (write); response `…0003…` (notify, read).
- Newline-delimited JSON, split across ~100-byte notifications; buffer until `\n`.
- First read of the response characteristic is the pairing gate; then subscribe.
- Only one central at a time in practice: Priv8Scout and Watcher must not both be connected.

## Commands Watcher uses (all read-only)
| Send | Get |
|---|---|
| `{"c":"hello"}` | `{"r":"hello","fw":"0.19.0","caps":[…]}` |
| `{"c":"wifi.scan"}` (optional `"band":24/5`, `"chs":"1,6,11"` up to 8, `"ls":"quick"`) | `wifi.ch` progress, `wifi.net` per AP (`s` SSID, `b` BSSID, `ch`, `rssi`, `sec`, `bw`, `phy`, `cc`, `wps`), `wifi.done` |
| `{"c":"wifi.stop"}` | ends the sweep |
| `{"c":"ble.scan","on":1}` / `"on":0` | `ble.adv`: `a` address, `at` address type (0 public, 1 random, 2…), `rssi`, `c` connectable, `d` raw advertising + scan response hex |
| `{"c":"status"}` | `bles` (BLE heard), `bled` (dropped), `heap`, `heat` |
| `{"c":"wifi.watch","s":N}` | **don't use**: makes the dongle scan and log on its own when the phone goes quiet |
| `{"c":"away"}` | tells the dongle the phone stopped listening; also stops BLE listening |

## Measured on the bench (Fixtures/)
- **WiFi sweep, all 38 channels:** ~27 s with BLE also running (39 networks heard at home).
- **BLE:** 45 devices, 856 adverts in 60 s; per-device rate limited to one report / 2 s by the firmware; `bled` 0.
- **Both at once works:** BLE kept flowing at ~10 adverts/s during the WiFi sweep; no errors, no `ble.stop`.
- WiFi alone over USB (`usb-wifi-scan-raw.txt`).

## Limits that shape the design
1. **WiFi is slow for driving.** A full sweep takes ~27 s; at 45 mph that's 540 m. Use picked-channel quick scans
   (`chs` + `ls":"quick"`, ~60–120 ms per channel) on the channels police routers use (2.4 GHz 1/6/11; 5 GHz
   36/40/44/48/149/153/157/161) and a full sweep only occasionally.
2. **WiFi scan sees beacons only** (SSID/BSSID of access points). It does not see client probe requests, so
   Flock-You's strongest signal (wildcard probes) isn't available without firmware changes. In-car routers and
   dash-cam hotspots are access points, so they are visible.
3. **BLE scan only runs while the phone is connected** (`bleWanted && connected`). No offline BLE logging.
4. **Locally administered addresses** (second hex digit 2, 6, A or E, e.g. `D2:21:F9…`) are not vendor OUIs:
   OUI matching must skip them. BLE random addresses (`at`=1) likewise; use company ID, name, service UUID.
5. BLE raw data has to be parsed (AD structures: 0x09/0x08 name, 0xFF manufacturer data with company ID
   little-endian, 0x02–0x07 service UUIDs, 0x16 service data).
6. Heat: the firmware pauses scanning when hot (`heat` in status, error reply). A dongle on a sunny dash will hit this.
