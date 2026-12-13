# Police-gear signature catalog (research, 2026-12-04)

Passive police-equipment signature catalog for the ESP32-C5.

I read the source code or signature docs of eight open-source detectors (Flock-You, AXEOFF, OUI-SPY, SignalSweep, all-cameras-are-beacons, OVERWATCH, RF Sentinel, SquachWatch-CYD) plus datafx/alpr_detector's README. I checked every vendor block against the current Wireshark copy of the IEEE registry, and every Bluetooth ID against the Bluetooth SIG assigned-numbers files. Nothing was installed or run. Registry files were piped through `grep` and never saved.

**Two corrections to the previous pass:**
- **00:0E:58 belongs to Sonos, Inc., not Motorola Solutions.** Using it would flag every Sonos speaker. SquachWatch removed it for this reason.
- **The "Coban" blocks belong to Coban Srl, an Italian company.** That is not Coban Technologies, the US in-car video maker. Don't use them.

**Two design issues that break "receive-only" on the ESP32:**
- **Wi-Fi:** an active Wi-Fi scan sends probe requests. Use `WIFI_SCAN_TYPE_PASSIVE`.
- **BLE:** an active BLE scan sends SCAN_REQ packets, and that is the only way to get scan-response bytes. For strict receive-only, scan passively and give up scan-response data. AXEOFF says all four of its Axon BLE signatures are in the main ADV_IND advert, so passive scanning loses little.

**Also note:** Wi-Fi scan results list only access points. Body cams are Wi-Fi *clients*, so their Wi-Fi addresses only show up in promiscuous (sniffing) mode, which is still receive-only. In-car routers and the Axon Fleet hub are access points, so they do show up in scan results.

---

## (a) Signature table

**Confidence:** H = police-only vendor or a payload seen in the field; M = police-leaning but shared; L = context only.

**Verification flags:**
- **✓** means I confirmed the value in a primary registry (IEEE via Wireshark, or the Bluetooth SIG files) or in vendor documentation.
- **(F)** means it was observed in the field by a third-party project, not confirmed by the vendor.
- **⚠** means unverified.

### A1. Flock-You (colonelpanichacks/flock-you `main.cpp`), verbatim

| Type | Value | Category | Conf | Notes |
|---|---|---|---|---|
| Wi-Fi OUI (addr1/2/3), `target_ouis[]` | `70:c9:4e, 3c:91:80, d8:f3:bc, 80:30:49, b8:35:32, 14:5a:fc, 74:4c:a1, 08:3a:88, 9c:2f:9d, c0:35:32, 94:08:53, e4:aa:ea, f4:6a:dd, e0:0a:f6, 24:b2:b9, 00:f4:8d, d0:39:57, e8:d0:fc, e0:4f:43, b8:1e:a4, 70:08:94, 58:8e:81, ec:1b:bd, 3c:71:bf, 58:00:e3, 90:35:ea, 5c:93:a2, 64:6e:69, 48:27:ea, a4:cf:12, 14:b5:cd, 82:6b:f2, b4:1e:52, 00:03:7f` | ALPR camera | L (except b4:1e:52 = H ✓ Flock Safety) | Most of these are Wi-Fi module makers (Liteon, USI, Espressif, Samsung, Atheros). a4:cf:12 and 3c:71:bf are Espressif, the ESP32's own vendor. 48:27:ea is Samsung. 82:6b:f2 is a locally administered address. 08:3a:88 and e0:4f:43 have triggered on an air purifier and a home camera. |
| SSID keywords (off by default, `ENABLE_SSID_MATCH 0`) | `flock`, `penguin`, `fs ext battery` | ALPR | — | |
| SSID (README) | `Flock-XXXXXX` (WPA2 password `security`), bare `Flock` | ALPR | H | OVERWATCH: in Flock-You's 803 WiGLE records the form is `^Flock-[0-9a-f]{6}$` and 780 match the BSSID's last 3 bytes. Flock reportedly turned this hotspot off around December 2025. |
| BLE name | `^penguin-\d{10}$` (case-insensitive), bare `^\d{10}$`, `fs ext battery`, `dfutarg` | Flock battery | M / L / H / L | A bare 10-digit name has been seen on phones. `DfuTarg` is a generic Nordic firmware-update name. |
| BLE company ID | `0x09C8` (XUNTONG ✓) | Flock battery | L alone | Shared chip vendor. Count it only together with a `TN`+digits serial or a Penguin name. |
| BLE 128-bit service UUIDs | `e8ccbb38-9532-46a8-9fe5-1814df172e6f`; Nordic DFU `00001530-1212-efde-1523-785feabcd123` | Flock accessory | H / L | SignalSweep adds `20c944c1-add2-42d7-a638-967ee9a26ff6` (H). |
| BLE 16-bit service UUIDs | `0x3100` to `0x3500` | Flock Raven (gunshot sensor) | M | 0x3100 = GPS, 0x3200 = power, 0x3300 = network, 0x3400 = upload, 0x3500 = error (ACAB). Not confirmed on hardware by every project. |
| Probe-request IE fingerprint (promiscuous mode only) | `2,12,127,221:506f9a16030103,45,191,221:0050f208000000`; prefix `221:506f9a16030103` | ALPR | M | |
| Wi-Fi SSID | `^Flock Camera` | ALPR | H | Flock-You issue #43, via SignalSweep. |
| BLE name | `^FS-[0-9A-Fa-f]{4,12}$` | Flock accessory | H with 0x09C8 | ACAB, SquachWatch |

### A2. Axon (body cams, Fleet in-car system, Signal triggers, TASER)

| Type | Value | Category | Conf | False positives / notes | Source |
|---|---|---|---|---|---|
| BLE/Wi-Fi OUI | `00:25:DF` ✓ Axon Enterprise | Any Axon device | H | Covers docks, evidence kiosks and station gear too. Axon says it will rotate BLE MACs. On 00:25:DF devices the Wi-Fi MAC is the BLE MAC minus 1 (F). | Wireshark manuf, ACAB `axon.md` |
| BLE/Wi-Fi OUI | `D8:1F:65` (IEEE lists it as "Private") | Axon (F) | M ⚠ | Attributed to Axon from field captures only. Observed rule: Wi-Fi MAC = (BLE MAC − 1) + 0x800000. | ACAB, datafx |
| BLE service data, AD type 0x21 (128-bit) | UUID `41584a41-4e55-5342-5743-444556494345`, which reads "AXJANUSBWCDEVICE" when the bytes are reversed. Match ASCII `BWCDEVICE` in either byte order. | **Body cam (officer)** | **H (strongest)** | Seen on 13 or more MACs and 5 cams confirmed by eye. Not tied to the MAC, so it survives MAC rotation. Never seen on non-Axon gear. | OVERWATCH `AxonSignatures.kt`, ACAB |
| BLE service data, 0x21 | ASCII `METROPOLISDEVICE`. Full advert: `020106 1221 45434956454453494C4F504F5254454D 01 0512A0002003` | Axon, probably in-car | M (F, 2 captures) | Product unknown | ACAB `signatures.md`, OVERWATCH |
| BLE service data | UUID `0xFE6B` ✓ (TASER) carrying an ASCII serial; `D01A…` = body cam | Body cam | H | | OVERWATCH, ACAB v2.2.2 |
| BLE service data | UUID `0xFE6C` ✓ (TASER) carrying an ASCII serial of 6 or more characters | **Axon Signal trigger** (vehicle or holster) | H | **Exclude serial `X87002FP4`**: it is the AxonCadabra replay/spoof tool. | SignalSweep `axon_checks.h` |
| BLE manufacturer data | Company `0x034D` ✓ (TASER International), payload `0x02` followed by 9 characters `[A-Z0-9]`. `X87…` = **Signal Vehicle**; `X85…` = **Fleet power unit** | **Vehicle** | H | **IDO/VeryFit smartwatches misuse 0x034D.** They put their own MAC as the first 6 payload bytes and advertise 0x0AF0 or a name matching `^ID[A-Z]?\d{2,4}[A-Z]?$`; reject those. | OVERWATCH, SignalSweep (from RF Sentinel) |
| BLE UUID | `0xFC81` ✓ Axon Enterprise; `0xFE6B` / `0xFE6C` bare | Axon device | M | Any app can advertise these. | BT SIG `member_uuids.yaml` |
| Wi-Fi BSSID OUI on 5 GHz | `00:25:DF` access point | **Fleet hub, i.e. vehicle** | H | SignalSweep field note: two Axon 5 GHz APs at a traffic stop. The Fleet 3 hub has Wi-Fi 6 and BLE ✓. | SignalSweep comment v14, Axon Fleet 3 intro |
| SSID regex | `^AB[234]-`, `^AXON-` | Body cam pairing mode | M ⚠ | SignalSweep says Axon admin docs back this; I could not find it in Axon's documentation. | SignalSweep, SquachWatch |
| SSID regex | `(?i)^axon\d+-5g$`, `^\d{3,5}-5g$` | Fleet 3 vehicle network on the Cradlepoint | L to M | Axon documents these only as *examples* ("8554-5g or Axon12-5g"). The names are set by each agency. Axon's guide turns off the router's 2.4 GHz radio, so the network is 5 GHz only ✓. | Axon Fleet 3 Cradlepoint config |

### A3. Other body-cam and in-car video vendors (IEEE ✓ unless marked)

| Type | Value | Category | Conf | Notes |
|---|---|---|---|---|
| OUI | `00:1D:96` WatchGuard Video (Motorola) | 4RE / Vista / V300 | H | Do **not** use `00:01:21` or `00:90:7F`: those belong to WatchGuard Technologies, a firewall company. |
| BLE 128-bit UUID | `9525af9d-b772-4229-bbe3-41dcc7218167` | WatchGuard | M ⚠ | Recorded by ACAB but not matched |
| SSID | `^V300[_-]` | WatchGuard V300 | L ⚠ | ACAB "not matched" list |
| OUI | `00:23:BD` Digital Ally | Body cam / in-car | H | |
| BLE name | contains `FirstVu` | Digital Ally body cam | M ⚠ | SignalSweep, from the Fieldwatch catalog |
| OUI | `00:09:BC`, `00:16:ED` Utility, Inc | BodyWorn | H | |
| BLE name | `^BodyWorn Remote` | BodyWorn activation remote | H (F) | 10 MACs on 00:09:BC |
| OUI | `FC:01:9E` Vievu | Body cam (Axon-owned) | H | |
| OUI | `38:73:EA:0` (MA-M), `00:50:C2:6D:C`, `00:50:C2:A4:B` (MA-S) L-3 Mobile-Vision | In-car video | H | |
| OUI | `00:1B:BE` ICOP Digital; `00:1C:3F` International Police Technologies | In-car video | H | Legacy vendors |
| OUI | `58:E8:76:C` (MA-M) Kustom Signals | Radar / in-car video | H | |
| OUI | `1C:82:59:D` Applied Concepts (Stalker); `6C:18:11` Decatur | Radar | M | Both also sell sports radar guns |
| OUI | `48:46:8D` Zepcam; `00:24:39` Digital Barriers | Body cam | H | Mostly sold in the EU and UK |
| OUI | `9C:83:BF` PRO-VISION; `00:22:AF`, `E4:1E:0A:B` Safety Vision | Fleet video | L | School buses and transit |
| BLE name | `BC-02`, `BC-03`, `BC-04`, `HS-01`, `TB-02`, `TB-03` | Getac body cam / holster sensor | L ⚠ | Capture candidates only. Getac has no IEEE block of its own. |
| BLE name | `BWC4000`, `IPS-BTS` | i-PRO (formerly Panasonic) | L ⚠ | i-PRO OUI is `D4:2D:C5` ✓ |
| BLE name | `wolfcom`, `reveal media` | Body cam | L ⚠ | |

### A4. Motorola Solutions and two-way radios

| Type | Value | Conf | Notes |
|---|---|---|---|
| OUI | `00:04:7D, 00:18:85, 00:1F:92, 4C:CC:34, 10:74:6F, 9C:86:2B, B8:E2:8C` ✓ (the complete Motorola Solutions list) | L | ACAB: all 27 of 27 field hits were fixed indoor equipment or MOTOTRBO radios, not police. |
| BLE company ID | `0x04EC` ✓ Motorola Solutions (decimal 1260). `0x0008` is old "Motorola" | L | |
| BLE UUID | `0xFD8E` ✓, `0xFE04` ✓ | L | 0xFE04 was seen on 7 **Openpath door readers** named `oprpx…` (Openpath is owned by Motorola). |
| Directed probe SSID (promiscuous mode) | `MOTOTRBO` | L | Business radios too |
| OUI | Harris `00:00:C3, 00:06:EC, 00:17:F3`; also EF Johnson, Tait, Sepura, Hytera, Codan | L | Taxis, utilities, security firms |

### A5. In-vehicle routers, mounts and lightbars (IEEE ✓)

| Vendor | OUIs | Default SSID | Conf |
|---|---|---|---|
| Cradlepoint (Ericsson) | `00:30:44`, `00:E0:1C` (the only two blocks) | Product name + `-` + last 3 MAC hex digits, e.g. `IBR600-xxx`, `MBR1400-xxx`, `IBR1100-xxx` per older manuals. `IBR900-xxx` / `IBR1700-xxx` is inferred, and a `-5g` suffix is unconfirmed ⚠ | M with a regex such as `^(IBR\|MBR\|AER\|R\|E\|COR)\d{3,4}[A-Z]?-[0-9a-f]{3}` (my construction from the documented examples) |
| Sierra Wireless / AirLink | `00:A0:D5, 28:A3:31, 50:13:9D, 64:CE:6E, 84:DB:2F, CC:93:4A`; AirLink `00:14:3E` | MG90 broadcasts its **serial number** as the SSID, open, by default (old guide). XR90/RV55 default unknown. | M |
| Inseego (formerly Novatel Wireless) | `00:15:FF, 18:EE:86, 28:80:A2, 78:0C:71, E0:86:14` | MiFi-style names ⚠ | L (consumer hotspots) |
| Peplink / Pepwave | `00:1A:DD, 00:11:6E, 10:56:CA, 6C:A3:D3, A8:C0:EA, D4:13:F8` | ⚠ | L (RVs, buses, boats) |
| Digi International | No "Digi International" MA-L in the registry. Legacy blocks: DigiBoard `00:40:9D`, Sarian (TransPort WR line) `00:04:2D`, MaxStream/XBee `00:13:A2`. BLE company `0x02DB` ✓ | ⚠ | L |
| In Motion Technology | `00:24:E6` | ⚠ | M |
| Havis | `00:1F:9C`, `70:B3:D5:98:3` | — | L |
| Gamber-Johnson | `68:DA:73:B`, several 00:50:C2 / 70:B3:D5 / 8C:1F:64 MA-S blocks | — | L |
| Kymeta | `BC:AD:90` | — | L |
| Federal Signal SSG | `08:3C:03:0` (MA-M) | — | M (never seen in the field) |
| Getac, Whelen, Code 3, SoundOff, Panasonic Toughbook | **No IEEE block and no SIG company ID found** | — | — |
| Cisco (IR829) | More than 1,200 Cisco blocks | — | Not usable |

### A6. Vehicle makers (registered, but not police-specific)

| Value | Notes |
|---|---|
| Ford OUIs `00:26:B4`, `00:76:B6`; BLE company `0x0723`; UUIDs `0xFC31`, `0xFCB0` ✓ | Present in every civilian Ford. Police Interceptor hotspot is a FordPass Connect modem; no default SSID format is documented. |
| GM OUIs `E0:13:33`, `8C:1F:64:CA:D`; BLE company `0x0068`; UUIDs `0xFE47`, `0xFE48` ✓ | OnStar hotspot; the owner can rename it and the default format is undocumented. |
| FCA/Stellantis OUI `EC:FA:03` | Civilian |

### A7. Fixed surveillance (for completeness)

| Value | Category | Conf |
|---|---|---|
| `D4:11:D6` ShotSpotter | Gunshot sensor | H |
| `7C:83:34:4`, `84:B3:86:5` Fusus (Axon-owned real-time crime centre camera hubs) | Fixed camera hub | H |
| `00:50:C2:BE:7`, `00:BF:15`, `0C:BF:15` Genetec | ALPR | M |
| `00:0A:B1` "GENETEC Corporation" | Probably a different (Japanese) company | L |
| `70:B3:D5:1C:5` ELSAG; `00:17:3D` Neology; `00:30:7E` Redflex; `70:B3:D5:88:A` Perceptics | ALPR | M |
| `00:14:7B` Iteris; `00:0E:A5` BLIP | Roadside Bluetooth sensors | M |

---

## (b) What best indicates a vehicle, an officer, or a fixed camera

**Police vehicle, strongest to weakest:**
1. **0x034D manufacturer data with an `X87…` serial (Axon Signal Vehicle) or `X85…` (Fleet power unit).** These are vehicle-mounted units, independent of the MAC, and seen in the field.
2. **0xFE6C service data carrying a serial (Signal trigger).** Most Signal units are in vehicles; holster versions exist. A burst of these probably means lightbar or holster activation.
3. **A 00:25:DF BSSID on 5 GHz.** This is the Fleet hub's Wi-Fi 6 radio and has been seen at a traffic stop. The ESP32-C5's 5 GHz support matters here, because Axon's Fleet 3 guide disables 2.4 GHz on the IBR900.
4. **A Cradlepoint or Sierra BSSID combined with an Axon or WatchGuard signal at the same time and similar signal strength (RSSI).** Either one alone is weak: Cradlepoint is everywhere in buses, kiosks and retail. Agency-chosen SSIDs such as `<unit>-5g` or "veh" plus a unit number are only hints.
5. **The METROPOLISDEVICE tag** ("leaning in-car", 2 captures).

**Unmarked cars:** nothing found shows unmarked cars use distinctive hotspot names, and agencies set SSIDs themselves. An unmarked car running Fleet or Signal Vehicle would emit the same Axon BLE and 5 GHz signals as a marked one. That combination is the best available tell.

**Officer on foot:** the BWCDEVICE tag (H), 0xFE6B with a `D01A` serial, the `BodyWorn Remote` name, or 00:25:DF BLE without an access point. A body cam leaving the car shows up as BLE moving separately from the stationary 5 GHz access point.

**Fixed camera:** a Flock SSID or B4:1E:52, Raven UUIDs, or ShotSpotter/Fusus OUIs, seen at the same location on repeat passes. Use persistence across drives, not a single sighting.

**Scoring approach (from the strongest projects):** combine signals. For example, a vehicle score = Axon vehicle serial OR (00:25:DF 5 GHz access point + any Axon BLE within ±10 dB RSSI for 10 seconds or more). Treat Motorola, Cradlepoint, Sierra and Inseego as context only, never as an alert by themselves.

---

## (c) False-positive sources

- **0x034D:** IDO/VeryFit smartwatches misuse it (SignalSweep, RF Sentinel). Bare 0xFE6B/0xFE6C/0xFC81 can be broadcast by any app or replay tool. AxonCadabra's fixed serial `X87002FP4` is a spoof.
- **Flock module OUIs:** Liteon, USI, Espressif and Samsung blocks appear in laptops, air purifiers, smart plugs and the ESP32 itself. The bare `Flock` SSID is also beaconed by ESP32 Marauder's wardriving mode.
- **Motorola Solutions OUIs and UUIDs:** building radios, Avigilon/Openpath door readers (0xFE04), hotel and security-firm radios.
- **Routers:** Cradlepoint, Sierra, Peplink and Inseego are on buses, ambulances, utility trucks, ATMs and RVs. Inseego includes consumer MiFi hotspots.
- **School buses and transit:** PRO-VISION, Safety Vision, Seon.
- **Name collisions:** `00:0E:58` (Sonos), WatchGuard Technologies `00:01:21` / `00:90:7F`, Axon Networks `00:58:28` / `84:70:03` / `00:C0:D4`, Coban Srl, Genetec Corp `00:0A:B1`, BT company ID `0x0000` (Ericsson AB, common in junk adverts).
- **Other police and fire:** fire and EMS also run Cradlepoint, and many run Axon. Security guards and campus police use Axon and BodyWorn.
- **Rotation:** Axon said it will rotate BLE MACs and remove serials from broadcasts. The payload tags are what will survive, and even those could change.

---

## (d) Gaps and items I could not verify

- **Unverified in a primary source:**
  - `AB2-`/`AB3-`/`AB4-`/`AXON-` SSIDs
  - D8:1F:65 as Axon
  - Getac, i-PRO, Wolfcom and FirstVu names
  - WatchGuard UUID and `V300_` SSID
  - Cradlepoint default SSID for current models (IBR900, R1900, E300)
  - Sierra XR/RV defaults
  - Inseego and Peplink defaults
- **Not found anywhere:** Motorola APX radio BLE names; Ford, GM and Stellantis police hotspot default formats; any WiGLE or Reddit list of real patrol-car SSIDs.
- **Lightbars and sirens:**
  - **Whelen:** programmed with Windows software over USB-C, with over-the-air updates through a cellular gateway. No Bluetooth found.
  - **Federal Signal:** desktop configuration software; its FS Configure app mentions NFC.
  - **SoundOff:** has a ConfigureIT Bluetooth *programming* module, probably only connected at install time ⚠.
  - **Code 3:** the old vLink created a Wi-Fi network, SSID undocumented.
  - None of these four makers holds a Bluetooth company ID.
- **Projects I did not read:** Eye Spy. FlipDeFlock's README publishes no values; its `helpers/` files would need reading. The Fieldwatch catalog and Blue2thprinting/BTIDES (the claimed source for the X87 = Signal Vehicle mapping) are cited second-hand.
- **Laptops:** Panasonic Toughbook and Getac laptops use Intel or Qualcomm Wi-Fi chips, so the laptop maker can't be detected from the MAC.

---

## Sources

- https://github.com/colonelpanichacks/flock-you (main.cpp)
- https://github.com/colonelpanichacks/axeoff
- https://github.com/colonelpanichacks/oui-spy-unified-blue
- https://github.com/B0z0dcl0wn/SignalSweep (firmware/src/mode_watchers_watch.cpp, axon_checks.h)
- https://github.com/soyboi1312/all-cameras-are-beacons (docs/axon.md, docs/signatures.md, docs/false-positives.md)
- https://github.com/KaraZajac/OVERWATCH (AxonSignatures.kt, Patterns.kt, VendorOuis.kt)
- https://github.com/CIS-C0/RFSentinel (docs/SIGNATURES.md)
- https://github.com/skizzophrenic/SquachWatch-CYD/blob/master/docs/DETECTIONS.md
- https://github.com/datafx/alpr_detector
- https://github.com/ReconGrunt/FlipDeFlock
- https://www.wireshark.org/download/automated/data/manuf
- https://bitbucket.org/bluetooth-SIG/public (company_identifiers.yaml, member_uuids.yaml)
- https://www.axon.com/help/fleet-3/cameras-and-sensors/fleet/3/network-hub/cradle-config.htm
- https://www.axon.com/help/fleet-3/cameras-and-sensors/fleet/3/user-guide/introduction.htm
- https://www.axon.com/help/axon-body-3/cameras-and-sensors/body/auto-wi-fi-upload.htm
- https://www.engadget.com/how-hackers-are-using-bluetooth-to-track-police-activity-140012717.html
- https://www.communica.se/sierrawireless/4118699%20AirLink%20MG90%20Hardware%20User%20Guide%20r11.pdf
- https://www.manua.ls/cradlepoint/ibr650/manual
- https://apps.apple.com/us/app/configureit/id1444871402
- https://apps.apple.com/us/app/-/id6749334137
- https://whelen.com/cloud
- https://www.police1.com/police-products/vehicle-equipment/articles/wireless-exterior-control-of-your-cars-emergency-gear-ryq3uQq4sYQzZ9Ri
- https://www.ford.com/support/how-tos/sync/getting-started-with-sync/how-do-i-change-the-wi-fi-hotspot-name-and-password
- https://onstar.com/us/en/support/4glte
