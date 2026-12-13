# Detector UX and false-positive handling (research, 2026-12-04)

# Detector alerting and false-positive handling: research for Watcher

## Findings by product

### 1. Radar detectors

**Escort (MAX 360c, IX, Live / Drive Smarter)**
- **Manual lockout:** press Mute 3 times during an X, K or laser alert. **Unlock:** press Mute twice while the locked-out alert is sounding. Ka is never locked out. ([MAX360 quick reference](https://cdn.shopify.com/s/files/1/1935/1881/files/MAX360_BLE_QRG.pdf), [MAX Ci 360 manual](https://cdn.shopify.com/s/files/1/1935/1881/files/MAX_Ci_360-Owners_Manual.pdf))
- **AutoLearn:** locks out a false alert after about **3 encounters** with the same frequency at the same place. It also **unlearns** a lockout when the signal stops showing up there. If the source's frequency drifts, it counts as a new signal. ([Escort support](https://support.escortradar.com/support/solutions/articles/47001193968-what-is-autolearn-), [IX manual](https://www.manualslib.com/manual/1309585/Escort-Ix.html?page=8), [Crutchfield](https://www.crutchfield.ca/p_036MAX360C/Escort-MAX-360c.html))
- **Lockout radius:** an older Passport-series manual describes a box of about **½ mile** around the source. I found no published radius for the 360c. ([9500ci manual](https://www.manualsdir.com/manuals/87413/escort-9500ci.html?page=13))
- **Speed-based quieting:** "Cruise Alert" gives only a short double beep below a set speed (default **20 mph**, adjustable 20–160), then goes silent. With Live connected, the posted speed limit replaces that threshold. AutoMute lowers the volume after the first alert. Auto sensitivity shortens X/K range at low speed and reaches full range at 50 mph and up. ([Vortex 360c setup guide](https://vortexradar.com/2017/11/how-to-set-up-configure-escort-max-360c-radar-detector), [MAXcam manual](https://cdn.shopify.com/s/files/1/1935/1881/files/ESCORT_MAXCAM_360c_MANUAL.pdf))
- **Crowd data:** Escort Live showed crowd alerts for about **90 minutes**. Its successor, Drive Smarter, asks nearby drivers to confirm an alert for about an hour, then lets it fade off the map. Escort Live shut down on 31 Aug 2025. ([Cobra: Drive Smarter alerts](https://support.cobra.com/support/solutions/articles/47001301287-drive-smarter-alerts), [Cobra: Escort Live discontinued](https://support.cobra.com/support/solutions/articles/47001280487-escort-live-is-discontinued))

**Uniden R7 / R8**
- Auto lockouts ("Auto Mute Memory") were added in R7 firmware 1.35. The detector mutes a fixed source after "a few passes". The frequency window is **±10 MHz** on X and K. A lockout is **unlearned if the signal is missing at that location on 2 passes**.
- Reviewers said the lockout radius was too small, so lockouts only kicked in once the car was close to the source. Firmware 1.37 extended the lockout to cover the full stretch of road where the signal is heard.
- Double-press Mute to create a lockout. Auto and manual lockouts are cleared separately.
- Auto Mute plays the alert at full volume for **3 s**, then drops to a lower volume. Uniden's "Quiet Ride" mutes X/K below a set speed.
- Sources: [Vortex R7 autolockouts](https://vortexradar.com/2021/02/uniden-r7-autolockouts), [R7 fw 1.37](https://vortexradar.com/2021/05/uniden-r7-firmware-137), [R7 fw 1.46](https://vortexradar.com/2024/02/uniden-r7-firmware-146), [R8 setup](https://vortexradar.com/2022/04/how-to-setup-configure-uniden-r8), [R3 manual](https://www.manualslib.com/manual/1544389/Uniden-R3.html?page=26)
- Uniden's exact pass count is not published. The numbers above come from reviewers.

**Radenso DS1**
- Auto-locks after a signal is seen **2 times** at the same spot, with **±10 MHz** tolerance.
- The alert stays muted, with a green "Lockout" tag, until you leave a **500 m radius**.
- Stores up to **5000 lockouts** and evicts the oldest first. Press Mute twice during the alert to delete a lockout. ([DS1 manual](https://manuals.online/radenso/radar-detector/ds1/user-manual/1cq3t))

**Valentine One Gen2 (V1Driver / V1 Companion)**
- Auto Learn can be set per band. **Auto UnLearn** removes *automatically created* lockouts when the signal disappears; manual lockouts are never auto-unlearned.
- The lockout area is set in **standard deviations** of the GPS samples where the signal was seen, using a configurable sample count.
- An AutoSnooze-style setting requires the signal to recur **across several days** before it is locked out. Companion's "SpotLocks" learn and unlearn automatically.
- Sources: [Vortex V1Driver settings](https://vortexradar.com/2018/03/how-to-configure-v1driver-settings), [V1Driver on the App Store](https://apps.apple.com/us/app/v1driver/id1081009674)

**Waze:** a police report lasts roughly 60 minutes, extended by "Still there" votes and cut short by "Not there" votes. One "Not there" does not remove it. ([Waze help](https://support.google.com/waze/answer/13739289), [Wazeopedia](https://wazeopedia.waze.com/wiki/Commons/User:Imper1um/Overhaul/User_Manual/Waze_Client/Waze_Map/Reporting_Live_Issues))

**How they avoid alert fatigue:**
1. Lock out fixed false sources by location: 2–3 passes to lock, 2 missed passes to unlearn.
2. Manual lockout takes a single button gesture.
3. Speed-gated muting below about 20 mph.
4. Full volume for 3 s, then quieter.
5. Never auto-lock the high-threat class (Ka).
6. Crowd reports expire within about 60–90 minutes unless reconfirmed.

### 2. BLE tracker detection (moving-with-you logic)

**Apple iOS**, as reverse-engineered for iOS 15.2 in the AirGuard paper ([arXiv 2202.11813](https://ar5iv.labs.arxiv.org/html/2202.11813)):
- **General check:** 15 min look-back, device seen for ≥ **10 min** while you moved ≥ **840 m**, and only counts when you are actually walking or driving.
- **Visit-triggered check:** ≥ 420 m and ≥ 300 s with you, with the last sighting under 5 min old.
- Alerts are held in a "staging" phase and can be delayed for hours while you are away from home.

**AirGuard** (the paper and the current source code, [RiskLevelEvaluator.kt](https://raw.githubusercontent.com/seemoo-lab/AirGuard/main/app/src/main/java/de/seemoo/at_tracking_detection/util/risk/RiskLevelEvaluator.kt) and [TrackingDetectorWorker.kt](https://raw.githubusercontent.com/seemoo-lab/AirGuard/main/app/src/main/java/de/seemoo/at_tracking_detection/detection/TrackingDetectorWorker.kt)):
- Needs **≥ 3 beacons**, followed for at least a minimum time (low/medium/high sensitivity = **120/60/30 min**), at **≥ 4/3/2 distinct locations**, within a 24 h window.
- Waits **8/4/2 h** between notifications for the same device. Location fixes with accuracy worse than 100 are thrown away.
- If there are more than 5 notifications per day, or 3 per device per day, it shows a "too many notifications" hint.
- Ignored devices are removed before any evaluation. Users can mark an alert as a false alarm.
- Risk level: HIGH if a device triggered ≥ 2 notifications. The dashboard also has a 14-day green/orange/red summary.

**Google unknown tracker alerts:** fire when a separated tracker is "travelling with you". Google does not publish the thresholds. The alert shows a map of where the tracker was seen with you. ([Google help](https://support.google.com/android/answer/13658562))

**What this means for Watcher:** "Same emitter seen across ≥ 400–840 m of your own travel over ≥ 5–10 min" is the proven test for a device that is moving with you. "Seen at the same place on different drives" means fixed infrastructure. "Seen on most drives, including while parked" means it is your own device.

### 3. Open-source ESP32 projects

**Flock-You** ([colonelpanichacks/flock-you](https://github.com/colonelpanichacks/flock-you))
- Fixed confidence **tiers 0–4**:
  - 4: wildcard probe + known OUI + matching information-element (IE) fingerprint
  - 3: wildcard probe + OUI
  - 2: transmitter OUI, or a BLE name / manufacturer / service match
  - 1: receiver or BSSID OUI ("prone to false positives")
  - 0: SSID keyword, off by default
- Each MAC keeps its **best tier ever seen**. A higher tier can break through the per-MAC cooldown.
- RSSI floor is −95 dBm. Per-MAC rate limit is 5 s.
- **A different tone per tier** (tier 4 is a 2000→2800 Hz chirp, tier 0 a 600 Hz blip). A heartbeat plays the tone of the strongest tier still in range.
- A **per-tier mute mask** silences audio only; logging continues.
- Exports CSV and KML. GPS is attached from the closest reading within 30 s.
- Log fields: `detection_method`, `detection_tier`, `protocol`, `mac_address`, `oui`, `device_name`, `rssi`, `channel`, `ssid`, `methods_seen`.

**FlipDeFlock** ([ReconGrunt/FlipDeFlock](https://github.com/ReconGrunt/FlipDeFlock))
- Confidence labels: Possible (OUI only, never alerts), Likely (OUI + phone-home probe, or probing at a fixed-infrastructure rate of about 1 per 125 ms), CONFIRMED (SSID `Flock-XXXXXX`), and Class? (fingerprints the user taught it, which can never reach Confirmed).
- **Alerts once per device.** "It's mine: never alert" removes the device and its history.
- Denylists for chip-vendor OUI blocks and look-alike prefixes. Separate categories for Flock/ALPR, Axon body cams (`AX:`), acoustic sensors (`ST:`), other vendor gear (`VG:`) and drones.
- Exports Markdown, DeFlock-compatible GeoJSON and KML, plus **redacted exports** (MAC cut to OUI, times dropped).

**Eye Spy** by SimeonOnSecurity ([article](https://simeononsecurity.com/articles/eye-spy-passive-surveillance-detector-esp32-2026/))
- **Additive points:** Axon OUI 00:25:DF +5, Flock name/OUI +5, AirTag +4, camera-vendor OUI +3, unknown MAC that persists +2.
- 0–2 is CLEAR, 3–5 CAUTION, 6+ ALERT.
- **Decays −1 point per 60 s.** Each detection type waits 120 s before it can add points again. BLE weaker than −90 dBm is ignored.
- Follower rule: the same MAC **seen ≥ 3 times across ≥ 5 min**. Entries are purged after 30 min of absence.

**SignalSweep** ([B0z0dcl0wn/SignalSweep](https://github.com/B0z0dcl0wn/SignalSweep), [CircuitDigest](https://circuitdigest.com/news/signalsweep-open-source-ble-and-wi-fi-scanner-on-esp32-c5-that-can-detect-airtags-flock-cameras-and-drones))
- Signature list editable in the app, matched by OUI, company ID, name, service UUID or SSID.
- Distinct buzzer and LED pattern per category. A "hunt" mode beeps faster as you get closer.
- Spoofed tags are merged into one entry. Logging is off by default.

**OUI-SPY** ([colonelpanichacks/oui-spy](https://github.com/colonelpanichacks/oui-spy))
- AXEOFF mode (Axon): detection arpeggio, a **heartbeat that speeds up as the target gets closer**, and a **descending tone when the target is gone**.
- Foxhunter mode: "closer = faster beeps". Device history (100 entries) kept in NVS, plus MQTT output.

### 4. SØPHIA (Android)

([The Drive](https://thedrive.com/news/your-phone-can-spot-undercover-cop-cars-for-you-using-wifi-and-bluetooth), [TTAC](https://www.thetruthaboutcars.com/cars/news-blog/the-app-that-sniffs-out-unmarked-cop-cars-45137182), [Gumroad](https://detecxceo.gumroad.com/l/qospds))
- Live Wi-Fi and BLE list with built-in classifications.
- **Watchlist** of identifiers, SSIDs or keywords, with visual and optional audio alerts when they reappear.
- **Mute signals** you don't want alerts for. **Export CSV or JSON**, plus an "AI Debrief".
- $39, Android 8+, runs entirely on the device.
- The developer frames a match as "context, not proof". The articles don't name which vendors it classifies, and no confidence model is published. The Gumroad page showed only the title "SØPHIA Android V2.2.1".

### 5. Driver-safety UX

- **NHTSA** (voluntary) guidance: no more than **2 s per glance and 12 s total** eyes-off-road per task. ([DOT release](https://www.transportation.gov/briefing-room/us-dot-releases-guidelines-minimize-vehicle-distractions))
- **CarPlay** driving-task apps are limited to about 2 levels of templates, and `CPAlertTemplate` caps the number of actions. ([CarPlay App Programming Guide](https://developer.apple.com/carplay/documentation/CarPlay-App-Programming-Guide.pdf))
- Feedback on a radar detector is a **one-gesture lockout** (mute ×2 or ×3). Every product that learns more than that does it automatically, by counting passes. None asks the driver for detailed labels while driving.

## Recommended design for Watcher

### A. Data model
- **Sighting:** one raw advertisement or frame from the dongle.
- **Encounter:** sightings of the same emitter grouped together until there is a gap of **more than 60 s**. This is the "hit" the user labels.
- **Emitter:** keyed by full MAC. If the MAC is randomized, key it by a stable fingerprint instead (OUI + name + IE hash), as Flock-You and FlipDeFlock do. Axon devices (00:25:DF), Cradlepoint/Sierra routers and Flock gear mostly use fixed addresses, so per-MAC learning works for them.
- **Signature:** the rule that matched (for example `axon_ble_oui`, `cradlepoint_ssid`, `flock_probe_ie`). Give each one a fixed **base tier 1–4**, as Flock-You does.

### B. Classifying motion (at the end of each encounter)
- **Following / pacing:** you drove ≥ **400 m** and ≥ **3 min** while it stayed in range (AirGuard/Apple thresholds, tightened for driving).
- **Stationary:** RSSI rises, peaks and falls while you drive past, and the time in range matches your speed. Or it has been seen in the same geohash-7 cell on ≥ 2 different drives.
- **Passing:** short duration and nothing else matches.
- **Own or companion device:** seen on ≥ 3 separate drives *and* while parked at the start of a drive. Offer "It's mine?" in review. Never auto-suppress a device that is labeled police.
- **Patrol-car combo:** two or more police-class signatures (for example an Axon BLE device and an in-car router SSID) start within 30 s of each other and follow similar RSSI curves. This is the strongest signal Watcher has.

### C. Scoring (keep it explainable)

`score = learned signature probability`, adjusted by context rules, mapped to a tier. Every alert shows a one-line reason ("Axon OUI · 82% confirmed by you (9/11) · following 4 min").

**Per-signature beta-binomial.** Start each signature with a prior Beta(α₀, β₀) chosen from its base tier:

| Base tier | Prior | Starting probability |
|---|---|---|
| 4 | Beta(8, 2) | 0.8 |
| 3 | Beta(6, 4) | 0.6 |
| 2 | Beta(4, 6) | 0.4 |
| 1 | Beta(2, 8) | 0.2 |

- "Confirmed" adds 1 to α. "False alarm" adds 1 to β. Unlabeled encounters change nothing; never treat silence as a "no".
- Probability = α / (α + β).
- **Time decay:** before each update, multiply the learned part (α − α₀, β − β₀) by 0.5^(days since last update / 90). Old labels fade, and the prior always remains.
- **Context adjustments**, applied in log-odds so they stay additive and readable:
  - Patrol-car combo: +1.5
  - Following: +1.0
  - Emitter on the watchlist (previously confirmed MAC): +2.0
  - Stationary and not a camera signature: −1.0
  - Within an active location lockout: suppress the alert, but still log it.

**Per-emitter overrides (deterministic):**
- A MAC marked False twice → **muted** (a manual lockout, like FlipDeFlock's "never alert").
- A MAC Confirmed once → **watchlist**, always at least tier 2 (like SØPHIA's watchlist).

**Location lockouts (radar-detector style), for stationary encounters only:**
- Key: (signature, geohash-7 cell, about 150 m) plus neighbor cells along every cell where the signal was heard. This avoids the R7's "radius too small" problem.
- **Auto-lock** after the encounter is seen on **3 separate drives**, at least 4 h apart, with **no Confirmed label** (Escort uses about 3; V1 waits several days).
- **Unlearn** after **2 consecutive passes** through the cell without seeing it (Uniden R7 rule). Manual lockouts are never auto-unlearned (V1 rule).
- Never auto-lock anything that is following you or labeled police.
- Cap at 5000 lockouts, evicting the least recently used (DS1).

**Flock cameras are fixed by nature.** Treat them like Escort's red-light camera database, not like a threat:
- First sighting: a single chime, and the camera is added to "known cameras".
- Later passes: a quiet tone or a visual-only notice, depending on the user's setting.

### D. Alert tiers and sound

| Tier | Trigger | CarPlay / audio |
|---|---|---|
| 0 Log | Probability < 0.25, locked out, own device, OUI-only (FlipDeFlock "Possible") | Nothing; shown in review only |
| 1 Info | Known Flock or other fixed camera; probability 0.25–0.5 | Visual banner only, or one soft chime |
| 2 Caution | Police signature with probability ≥ 0.5, passing | One two-note chirp, banner with signature name |
| 3 Alert | Probability ≥ 0.8, patrol-car combo, watchlist MAC, or following | Distinct rising chirp, then Geiger-style ticks whose rate follows smoothed RSSI (OUI-SPY), descending "gone" tone at the end |

Rules:
- One alert per emitter per encounter. Re-alert only if the tier goes up (Flock-You preemption).
- Encounters from the same vehicle merge into one alert.
- Full volume for 3 s, then the ticks drop to a lower volume (Uniden).
- Below 20 mph, tiers 1–2 play only a short double beep (Escort Cruise Alert).
- Global limit of about 1 audible alert per 30 s. If there are more than 5 audible alerts in a day, show a "review your lockouts" hint after the drive (AirGuard).
- A per-tier audio mute mask that affects sound only, never logging (Flock-You).

### E. Feedback while driving and after the drive
- **On CarPlay:** at most one optional action on the alert, "Mute this". It works like the detector mute: it creates a manual lockout for that emitter or location. Nothing else; no labeling while moving.
- **After the drive:** when CarPlay disconnects, or speed stays at 0 for 5 min, send one notification: "Review drive: 4 hits".
- **Review screen** (phone only):
  - One card per encounter, newest first, grouped by vehicle cluster.
  - Each card shows: a mini map of your path with the RSSI heat along it, start time and duration, the signatures that matched, the class (passing / stationary / following / combo), the current probability and the reason it alerted.
  - Buttons: **Confirmed police**, **False alarm**, **Not sure** (skip), **It's mine**.
  - Bulk actions: "All Flock = known camera", "Mark rest Not sure".
  - Show the learning effect right away ("Cradlepoint SSID now 34%, will alert as Info").
- **Lockout manager:** a map of lockouts with source (auto or manual), date created and an Unlock button.

### F. Data to log (local SQLite; export JSON/CSV; optional redacted export like FlipDeFlock)

- **sighting:** `ts, drive_id, mac, addr_type(public/random), oui, rssi, channel, protocol(ble/wifi), frame_type(adv/beacon/probe), ssid, ble_name, mfg_id, service_uuids, ie_hash, lat, lon, h_acc, speed, heading, signature_ids[]`
- **encounter:** `id, emitter_key, drive_id, start_ts, end_ts, n_sightings, peak_rssi, peak_lat/lon, rssi_slope, distance_with_me_m, geohash7_cells[], class, co_occurring_encounter_ids[], base_tier, prob_at_alert, alert_tier_played, suppressed_by(lockout_id|mute|speed|ratelimit), label(confirmed|false|unsure|mine|null), label_ts, label_latency_s`
- **signature_stats:** `signature_id, alpha, beta, last_update`
- **lockout:** `id, kind(auto|manual), signature_id, emitter_key?, cells[], created_ts, passes_seen, passes_missed, last_pass_ts`
- **drive:** `id, start/end, distance, route polyline`

Keep the raw sightings so thresholds can be re-tuned offline later: replay the logs and compare precision and recall against the labels.

### Caveats
- Some numbers come from reviewers or older manuals, not current vendor documentation: Uniden's pass counts, Escort's ½-mile radius (from a Passport manual) and Waze's 60-minute expiry. Treat them as reasonable starting values, not as a standard.
- Google does not publish its tracker-alert thresholds.
- SØPHIA's vendor list and any scoring are undocumented.
- The 3-pass lock, 2-miss unlock and the beta priors above are my proposed defaults. They should be tuned once Watcher has real labels.
