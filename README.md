<img src="docs/icon.png" width="128" alt="Priv8Watcher icon" align="right">

# Priv8Watcher

An iPhone app that warns you about police equipment and traffic cameras while you drive. Made by
[Priv8Apps](https://priv8apps.com).

- **Known cameras:** warns about 20 seconds before Flock and other license-plate readers, red-light cameras and speed
  cameras, using OpenStreetMap data (largely mapped by [DeFlock](https://deflock.me) volunteers). Needs only the
  iPhone's GPS.
- **Police equipment (needs a Priv8 dongle):** a small Wi-Fi and Bluetooth receiver in the car listens for what police
  gear broadcasts: Axon body cameras and in-car hubs, police video systems, fleet routers. It never connects to, jams
  or imitates anything. Like any phone, it only sends ordinary “who's there?” scan requests.

A warning means "possible", not proof. Drive the same either way, and never touch the phone while driving.

Priv8Watcher isn't on the App Store, so you build it onto your own iPhone with Xcode (steps below). It's free and
open source under the GPL-3.0. What changed in each version: [CHANGELOG.md](CHANGELOG.md), and in the app under
Settings → About → What's new.

<p>
  <img src="docs/user-guide/screenshots/02-drive-alert.png" width="250" alt="A possible police vehicle">
  <img src="docs/user-guide/screenshots/06-review-drive.png" width="250" alt="Reviewing a drive on the map">
  <img src="docs/user-guide/screenshots/09-settings-home-area.png" width="250" alt="Settings: home area">
</p>

<sub>Screenshots from the Simulator's demo mode: the police car and camera are made up.</sub>

**User guide:** [Quick start](https://priv8apps.com/watcher) and [full guide](https://priv8apps.com/watcher/guide) on
priv8apps.com. The same text is in [docs/user-guide](docs/user-guide/quick-start.md).

## What you need

1. An iPhone on iOS 26 or later.
2. A Mac with [Xcode](https://apps.apple.com/app/xcode/id497799835) 26 or later.
3. An Apple ID. A free one works, but the app stops opening after 7 days until you build it again. A paid Apple
   Developer account ($99 a year) makes it last a year.
4. Optional: a Priv8 dongle (LilyGO T-Dongle C5 running the Priv8 firmware) for police equipment. Without one,
   Priv8Watcher gives camera warnings only.

## Put it on your iPhone

1. Download this code: **Code → Download ZIP** on GitHub, then unzip it. (Or `git clone` it.)
2. In the folder, make a file named `Local.xcconfig` with these two lines:
   ```
   WATCHER_TEAM = ABCDE12345
   WATCHER_BUNDLE_PREFIX = com.yourname
   ```
   - `WATCHER_TEAM`: in Xcode → Settings → Accounts, add your Apple ID, select your team, and copy its Team ID.
   - `WATCHER_BUNDLE_PREFIX`: anything unique to you, like `com.janesmith`.
3. Open `Watcher.xcodeproj` in Xcode.
4. Plug in your iPhone, unlock it and tap **Trust**. On the iPhone, turn on Settings → Privacy & Security →
   Developer Mode (it restarts).
5. In Xcode's top bar pick your iPhone, then press **Run** (▶).
6. The first time, the iPhone may say the developer isn't trusted: Settings → General → VPN & Device Management →
   your Apple ID → **Trust**.
7. Open Priv8Watcher and allow Location (choose **Always** when asked, so warnings keep working with the screen off) and
   Notifications.

No dongle? On the Drive screen tap **Use without a dongle** (or Settings → Drives → turn off **Use a Priv8 dongle**).

## Using it

- **Start a drive:** the Start button, the widget, Control Center, or "Hey Siri, start Watcher drive". With a
  dongle, a drive can start by itself when the dongle powers up.
  Tip: a Shortcuts automation "When CarPlay connects → Start Watcher Drive" makes it automatic.
- **End a drive:** End button, "Hey Siri, end Watcher drive", or it ends by itself after the car is parked.
- **Saw a police car?** Tap **Mark police**, or say "Hey Siri, Watcher mark police". The time and place are saved
  with the drive, so you can check later what Watcher heard there. Not sure it was police? Tap **Not sure it was
  police?** right after, or say "Hey Siri, Watcher maybe police". A not-sure mark counts half when Watcher learns.
- **Police spots.** Where police were heard or marked on 2 or more drives, Watcher warns as you drive towards it,
  even if the patrol car there is switched off. Settings → Police spots lists them, with "Don't warn here".
- **Home area focus** (Settings → Home area, off by default): near home, WiFi scans stay on the channels police
  gear uses, so a passing car is checked about twice as often. Everything else is swept every couple of minutes.
  It unlocks once Watcher knows your local police: 5 confirmed police hits inside the area, on 2 or more drives.
- **It learns from your marks (self-tuning).** After each drive Watcher looks at what it heard from 3 minutes before
  each mark to 1 minute after, leaving out what it hears on your other drives too (home routers, your own car).
  - Review shows what stood out around each mark. Tap **Watch for this car** to be warned when that same car is near.
  - The same device near 2 of your marks in different places: Watcher learns that car by itself.
  - The same kind of gear (maker and network style, or a network-name pattern like `1234-5g`) near 3 marks in different
    places (about 1 km apart or more), and rarely heard otherwise: Watcher makes a new rule.
  - Learned rules warn as "caution", turn themselves off if you label their hits "Not police", and are listed in
    Settings → Self-tuning, with **Share this rule** so good ones can be added for everyone.
  - With Apple Intelligence on the iPhone, each learned rule gets a plain-words explanation. The rules themselves come
    from counting, never from the AI.
- **A camera you pass every day?** "Hey Siri, Watcher mute camera" right after the warning.
- **Sounds:** Settings → Sound → Alert sounds and volume. Each kind of alert (police alert, caution, camera ahead,
  other) has 3 tones to choose from and its own volume, in 10% steps.
- **Apple Watch:** alerts arrive as notifications while the iPhone is locked.

## Privacy

Everything stays on your iPhone and isn't backed up to iCloud. The one thing that leaves the phone: to download
camera locations, Watcher tells an OpenStreetMap server which 1° area you're in (overpass-api.de in Germany, or one
of three backup servers in Europe; never Russia). No accounts, no ads, no tracking.

## Legal

Listening to public radio broadcasts is legal in most places, but laws differ. Some places restrict detectors in
vehicles; check yours. You're responsible for how you use it.

## Versions and changes from others

- Each release is tagged on GitHub (`v1.0.0`, `v1.1.0`…) with its notes from `CHANGELOG.md`. To build an older one:
  `git checkout v1.0.0`.
- Changes from other people come in as pull requests. The automatic tests run on each one, and nothing goes into
  `main` until the maintainer has built it, tried it and approved it. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and license

- Priv8Watcher: GPL-3.0, see `LICENSE`. Changes you share must stay open source under the same license.
- The **Priv8** name and the P8 logo and icons belong to [Priv8Apps](https://priv8apps.com) and aren't covered by
  the license (GPL-3.0 section 7(e)). A changed build you share must use its own name and icon.
- Camera locations © OpenStreetMap contributors, available under the
  [ODbL](https://www.openstreetmap.org/copyright).
- Device vendor names from the IEEE registry (`WatcherCore/.../oui.tsv`).

---

# For developers

| Path | What |
|---|---|
| `WatcherCore/` | Swift package with all detection logic: protocol, BLE parser, `signatures.json`, engine, learning, storage. `cd WatcherCore && swift test` |
| `Watcher/` | iOS app: dongle link (Bluetooth and demo replay), drive session, alerts, Live Activity, screens, intents, CarPlay (off) |
| `WatcherWidgets/` | Home Screen / Lock Screen widget, Control Center toggle, and the Live Activity UI |
| `Shared/` | Shared by app and widget: Live Activity attributes, widget snapshot (App Group), Start/End drive intents |
| `Config/` | Info.plists and entitlements. Signing comes from `Signing.xcconfig` + your `Local.xcconfig` |
| `Fixtures/` | Real dongle captures (network names and addresses replaced) used by the tests and demo |
| `docs/` | User guide and screenshots (`docs/user-guide`), research, dongle firmware notes, CarPlay notes |

The Xcode project and targets are still called `Watcher`; only the app's name on the iPhone is Priv8Watcher.

Simulator build (runs in demo mode, replaying a capture with a made-up police scene):
`xcodebuild -project Watcher.xcodeproj -scheme Watcher -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build`

Launch arguments: `-WatcherDemo` (replay instead of the dongle), `-WatcherDemoSpeed 4`, `-WatcherAutoStart`,
`-WatcherScreen review|signatures|settings`.

Contributions welcome: open an issue or a pull request. New detection rules go in `signatures.json` (see below) and
must pass `swift test`.

## Tuning data
Each drive folder (`Application Support/Watcher/Drives/<id>/`) has `raw.tsv` when recording is on: "seconds<TAB>dongle
line", the same format as `Fixtures/*.tsv`, plus `GPS`, `MARK` and `ALERT` lines that replays skip. Labels, including
what a non-police hit really was (`seen`), are in `incidents.json` and in `learning.json` → `history`. Settings →
Tuning zips the whole folder.

## Voice
Settings → Sound → Voice picks the spoken voice: the iPhone default, an Apple voice, or a voice another app adds to
iOS (Piper TTS: download a voice in that app first). Tapping one picks it and says a sample. If the chosen voice
disappears, alerts fall back to the iPhone default. The launch line in the debug log lists the app voices it sees.

## Pairing the dongle

The dongle (firmware 0.19 and later) only talks to an iPhone that has paired with it, once, by typing the six digits it shows.
Pairing belongs to the iPhone, not to an app: paired in Priv8Scout, Watcher just connects, and the other way round.
Watcher uses the same gate as Priv8Scout's `BLEProbeLink` (the first read is refused, iOS asks for the code). For
someone who never paired: the Drive screen shows the two steps while iOS asks ("Pairing with …"); if Watcher isn't on
screen a notification asks to open it; during a drive a spoken notice says to do it when parked; the dongle stops
waiting after 90 seconds and "Try connecting again" starts over. If the dongle forgot this iPhone, the message says to
forget the dongle in iPhone Settings → Bluetooth first. Watcher then accepts only that dongle (Settings → Drives →
Pair a different dongle). To see the pairing screen without a dongle: launch argument `-WatcherDemoPairing` in demo mode.

## Apple Watch
`Watcher/Alerts/AlertNotifier.swift`. Alerts and camera warnings are also posted as Time Sensitive notifications
(Settings → Sound → "Show alerts on Apple Watch", on by default), which iOS sends to the watch while the iPhone is
locked. A camera warning has a "Mute camera" button; the "Camera muted" notification that follows has "Undo". The
buttons run in the iPhone app in the background, so there is no watch app. On screen, the app keeps them in
Notification Center only. "Test on Apple Watch" posts a pretend camera warning 10 s later whose buttons change nothing.

## Known cameras
`Watcher/Cameras/CameraService.swift`, logic in `WatcherCore/.../Cameras/KnownCameras.swift`. Plate readers
(`surveillance:type=ALPR`, mostly mapped by DeFlock), red-light and speed cameras come from OpenStreetMap through
Overpass, in 1° tiles for 250 km around wherever the phone is (fetched in 2°x2° blocks, nearest first, four
servers with retries, none in Russia). A tile refreshes after 7 days and is deleted 30 days after you were last near it. Files:
`Application Support/Watcher/Cameras/index.json` and `tile-<lat>_<lon>.json`. During a drive Watcher warns about
20 seconds of travel (400 to 750 m) before a camera ahead (within 40° of your heading, moving 4+ m/s) unless the camera's mapped direction says it
watches the cross street. The raw recording gets `CAMERA warned` and `CAMERA passed` (within 100 m) lines, so the
dongle's data near each known camera can be checked. Demo mode adds one made-up Flock camera 1 km along its route.

Muting: say "Hey Siri, mute camera in Watcher" right after a warning (within 15 minutes), tap "Don't warn for this
camera again" under the warning on the Drive screen, tap "Mute camera" on the notification (iPhone or Apple Watch), or use Settings → Known cameras → Muted cameras, which lists the
last 20 warned cameras (Mute) and every muted one (Unmute, Map, OpenStreetMap link). "Undo camera mute in Watcher"
takes back the latest mute. Mutes live in `Application Support/Watcher/camera-mutes.json`, apart from the tiles, so
refreshes and "Delete camera list" keep them. A camera that's really gone can be fixed for everyone on OpenStreetMap.

## Dongle firmware 0.19.1

What changed in the firmware is in `docs/DONGLE-0.19.1-from-Priv8Scout.md`. Watcher works with 0.19.0 and 0.19.1 and uses the newer parts only when
`hello` says 0.19.1 or later:

- **Status.** Asked right after every connect (its counters are lost when the car cuts the dongle's power), every 2 s
  until the dongle reports its 6-second link time-out in force, then every 30 s. The debug log gets
  `dongle status after connect: …` (memory, boot count and why it started, links ended and why the last one did,
  off-air repairs, the link's granted interval and time-out), `link settled N s after connect` (or
  `link NOT settled` after 20 s), and `dongle status changed: …` when a counter moves during a drive.
- **Why a drop happened.** On a reconnect during a drive: `why the dongle went away: …`, with the cause letter from the
  dongle notes (A not advertising, B time-out not in force, C radio starved, D restart, E memory).
- **WiFi after a reconnect.** Sweeps start 2 s after the link is settled, in place of the fixed 20 s wait (which
  remains the limit, and the rule for 0.19.0).
- **Scan ids.** Each `wifi.scan` carries an `id`; a `wifi.done` with another id is an older sweep ending.
  `wifi.restart` and `busy` are logged; after `busy`, a scan that showed no sign of life is asked for again.
- **A stalled sweep** is one with no `wifi.ch`, `wifi.net` or `wifi.done` for 12 s (60 s at most whatever it says).

Until the firmware's "two apps, one dongle" fix: **one app per drive** (swipe Priv8Scout closed before a Watcher
drive; in the background it sends `away` on every reconnect, which stops Watcher's listening).

The simulator's pretend dongle answers like 0.19.1. Launch argument `-WatcherDemoDrop` makes its link go silent for
6 s, 20 s into a drive, to try the reconnect path.

## Known iOS issue: the location arrow that won't go away

If a new build is installed over Watcher **while a drive is running**, iOS can leave the blue location arrow in the
Dynamic Island for good, with no drive running and even with Watcher closed (Apple feedback FB24182791, seen on
6 Dec 2026). Watcher is not using location then, and nothing an app does clears it: **restart the iPhone**. To avoid
it, end the drive before installing a build. Opening Watcher near a powered dongle starts a drive by itself, so check
before every install.

## Debug log
`Application Support/Watcher/Logs/debug.log` (1 MB, then `debug.1.log`…`debug.3.log`): launches, app open and
background, dongle state, drive start and end with reason, release and departure watch, scan stalls, failed saves.
An uncaught exception writes its reason and stack there before the app dies; iOS crash reports arrive on the next
launch as `Logs/crash-*.json`. No device addresses, network names or places. It's in the tuning zip. Over USB:
`xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier <your prefix>.Watcher
--source "Library/Application Support/Watcher/Logs" --destination ./Logs`

## Adding a signature
Edit `WatcherCore/Sources/WatcherCore/Resources/signatures.json` and run `swift test`. Unknown keys and bad regexes
fail the tests on purpose. Each rule needs an `id`, `name`, `category`, `tier` (1–4), `alertAlone` and `why`.
`match` can use any of these:
- `macPrefix`, `ssidRegex`, `nameRegex`, `companyID`, `mfgASCII`
- `serviceUUID` (with `minServiceMatches`), `serviceDataUUID`, `serviceDataASCII`
- `rawASCII`, `band`, `mfgStartsWithAddress` (exclude only)
