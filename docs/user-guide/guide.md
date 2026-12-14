# Priv8Watcher user guide

Everything Priv8Watcher does, one section per feature. New to the app? Start with the
[quick start](quick-start.html).

> A warning means **possible**, not proof. Drive the same either way, and never touch the phone while driving.
> Set things up before you move.

**On this page**

1. [What Priv8Watcher does](#what-it-does)
2. [What you need](#what-you-need)
3. [Install](#install)
4. [Pair the dongle](#pair)
5. [Drives](#drives)
6. [Warnings](#warnings)
7. [Mark police](#mark)
8. [Review a drive](#review)
9. [How Watcher learns](#learning)
10. [Police spots](#spots)
11. [Home area focus](#home-area)
12. [Known cameras](#cameras)
13. [Sound, voice and Apple Watch](#sound)
14. [Siri and Shortcuts](#siri)
15. [Privacy](#privacy)
16. [Troubleshooting](#troubleshooting)

---

<a id="what-it-does"></a>
## 1. What Priv8Watcher does

| | Without a dongle | With a Priv8 dongle |
|---|---|---|
| Flock and other license-plate readers | ✓ | ✓ |
| Red-light and speed cameras | ✓ | ✓ |
| Police body cameras, in-car hubs, fleet routers | | ✓ |
| Police spots (places police often are) | | ✓ |
| Learns your local police from your answers | | ✓ |

- **Cameras** come from OpenStreetMap, largely mapped by [DeFlock](https://deflock.me) volunteers. Watcher warns
  about 20 seconds before one that faces your road.
- **Police equipment** broadcasts WiFi and Bluetooth signals. The Priv8 dongle, a small receiver plugged in in
  the car, hears them and tells the app. It never connects to, jams or imitates anything. Like any phone, it only sends
  ordinary “who's there?” scan requests.

<a id="what-you-need"></a>
## 2. What you need

1. An iPhone on iOS 26 or later.
2. A Mac with Xcode 26 or later (free from the Mac App Store).
3. An Apple ID. A free one works, but the app stops opening after 7 days until you build it again. A paid Apple
   Developer account ($99 a year) makes it last a year.
4. Optional: a Priv8 dongle (LilyGO T-Dongle C5 running the Priv8 firmware) and a USB power socket in the car.

<a id="install"></a>
## 3. Install

Priv8Watcher isn't on the App Store. You build it onto your own iPhone with Xcode. It takes about 20 minutes the
first time. The step-by-step instructions are on GitHub:
**[github.com/rayberto22/Priv8Watcher → "Put it on your iPhone"](https://github.com/rayberto22/Priv8Watcher#put-it-on-your-iphone)**.

The first time you open the app:

1. Allow **Location** and choose **Always** when asked. Warnings then keep working with the screen off, and
   drives can start by themselves.
2. Allow **Notifications**. Alerts then also show on the Lock Screen and your Apple Watch.

No dongle? Tap **Use without a dongle** on the Drive screen (or Settings → Drives → turn off **Use a Priv8
dongle**). Everything about the dongle then disappears from the app.

<a id="pair"></a>
## 4. Pair the dongle

You pair once per iPhone.

1. Plug the dongle into power. It shows a name like **Priv8Dongle-1234**.
2. Open Priv8Watcher. When iOS asks to pair, type the **six digits the dongle shows**.
3. Done. From now on Watcher connects by itself.

- Already paired in Priv8Scout? Nothing to do: the pairing belongs to the iPhone, so Watcher just connects.
- Use one app per drive. Close Priv8Scout before a Watcher drive.
- Different dongle? Settings → Drives → **Pair a different dongle**.

<a id="drives"></a>
## 5. Drives

Watcher listens only during a drive.

**Start a drive** in any of these ways:

- Tap **Start drive** on the Drive screen.
- "Hey Siri, start Watcher drive".
- The widget or the Control Center button.
- By itself: with a dongle, once the car has moved about 200 m (needs Location **Always**).
- Automatically with CarPlay: in the Shortcuts app make an automation "When CarPlay connects → Start Watcher
  Drive", and "When CarPlay disconnects → End Watcher Drive".

**End a drive:** tap **End drive**, say "Hey Siri, end Watcher drive", or just park: it ends by itself.

While driving, the Drive screen shows what Watcher is doing, and the Lock Screen and Dynamic Island show the
latest warning.

![Drive screen while watching](screenshots/01-drive-watching.png)

<a id="warnings"></a>
## 6. Warnings

Each warning is spoken and shown, with its own tone.

| Warning | What it means |
|---|---|
| **Police vehicle / Possible police vehicle** (red) | Gear that police carry is close. "Possible" goes away once you have confirmed that kind of gear 5 times and never said "Not police". |
| **Caution** (amber) | Weaker evidence, or a rule Watcher learned from your marks. |
| **Camera ahead** | A plate reader, red-light or speed camera about 20 seconds ahead. |
| **Police spot ahead** | Police were heard or marked here on 2 or more drives. |

Follow-ups say "now nearby" and "now close" as the signal gets stronger. A camera that the dongle hears (a Flock
camera's WiFi, for example) shows as **Surveillance camera** with a chime.

![A possible police vehicle](screenshots/02-drive-alert.png)
![A surveillance camera the dongle heard](screenshots/04-drive-camera.png)

<a id="mark"></a>
## 7. Mark police

Saw a police car? Mark it. Your marks teach Watcher what your local police carry.

1. Say **"Hey Siri, Watcher mark police"**, or tap **Mark police** (only when stopped).
2. Not sure it was police? Right after, tap **Not sure it was police?** or say "Hey Siri, Watcher maybe police".
   A not-sure mark counts half and never confirms a hit by itself.

Only the time and place are saved, with the drive. You can change "not sure" later in Review.

![Marked, with the Not sure button](screenshots/03-marked-not-sure.png)

<a id="review"></a>
## 8. Review a drive

Open **Review** and tap a drive to see its hits on a map. For each police hit, pick what it really was:

- **Confirmed police**: you saw police.
- **Police, parked / known spot**: real, but expected there (a station, a usual spot).
- **Not police (I saw what it was)**: pick fire truck, ambulance, tow truck, bus and so on. This teaches Watcher
  to stop warning about it.
- **It's mine**: your own device.
- **Not sure**: changes nothing.

Your answers are the most useful thing you can give Watcher. Confirmed hits unlock "Police vehicle" wording,
police spots and home area focus.

![The drive list in Review](screenshots/05-review-list.png)
![A drive on the map: the hit, the camera and your mark](screenshots/06-review-drive.png)
![Answering a hit: Confirmed police](screenshots/07-review-label.png)

<a id="learning"></a>
## 9. How Watcher learns

After each drive Watcher looks at what it heard from 3 minutes before each of your marks to 1 minute after,
leaving out what it hears on every drive (your home router, your own car).

- **That car:** the same device near 2 of your marks in different places. Watcher warns when that car is near.
  In Review you can also tap **Watch for this car**.
- **That kind of gear:** the same maker and network style near 3 marks in different places, about 1 km apart or more. Marks at one spot,
  like a police station, don't count twice: the station's own WiFi is there every time.
  Watcher makes a new rule.
- Learned rules warn as "caution" and turn themselves off if you answer "Not police" to their hits.
- Settings → Self-tuning lists them. Turn one off, delete it, or tap **Share this rule** so it can be added for
  everyone.
- With Apple Intelligence, each rule gets a plain-words explanation. The rules come from counting, never from
  the AI.

<a id="spots"></a>
## 10. Police spots

Where police were heard or marked on **2 or more drives**, Watcher says **"Police spot ahead"** as you drive towards
it. It works even when the patrol car there is switched off and can't be heard.

- Settings → Police spots lists them on a map, with how many drives each came from.
- **Don't warn here** removes one.
- Hits you answered "Not police", and not-sure marks, don't count.
- Only a point and a time are kept, for 180 days, on your iPhone.

<a id="home-area"></a>
## 11. Home area focus

Near home, Watcher can check the WiFi channels police gear uses about twice as often (every 6 seconds instead
of 12), so a passing car is caught sooner.

It unlocks once Watcher knows your local police: **5 confirmed police hits inside your home area, on at least 2
drives**.

1. At home, open Settings → Home area and tap **Set home to where I am now**.
2. Pick a radius: 5, 10, 15 or 25 miles.
3. Drive and answer your hits in Review. **Local police confirmed** shows your progress, for example "2 of 5 hits".
4. At 5, turn on **Home area focus**.

Inside the area, every other channel is still checked about every 2 minutes, so gear from a visiting agency is
still heard, just later. Outside the area nothing changes. Bluetooth (body cameras) is the same everywhere. Your
home spot stays on your iPhone.

![Settings → Home area, waiting for 5 confirmed hits](screenshots/09-settings-home-area.png)

<a id="cameras"></a>
## 12. Known cameras

Settings → Known cameras.

- Choose **Flock and other plate readers** and **Red-light and speed cameras**.
- Watcher keeps the cameras for about 250 km around you and refreshes them weekly.
- **Mute a camera you pass every day:** say "Hey Siri, Watcher mute camera" right after its warning, tap **Mute
  camera** on the notification, or tap "Don't warn for this camera again" on the Drive screen. "Hey Siri, undo
  camera mute in Watcher" takes it back.
- Settings → Known cameras → **Muted cameras** lists recent warnings and everything you muted.
- A camera missing or gone? Anyone can fix it on OpenStreetMap.

![Settings → Police spots and Known cameras](screenshots/10-settings-spots-cameras.png)

<a id="sound"></a>
## 13. Sound, voice and Apple Watch

Settings → Sound.

- **Speak alerts** on or off, and which levels make a sound.
- **Voice:** the iPhone default, any Apple voice, or a voice from another app.
- **Alert sounds and volume:** 3 tones to choose from for each kind of warning, each with its own volume.
- **Show alerts on Apple Watch:** warnings arrive as notifications while the iPhone is locked. Police alerts tap
  3 times. For stronger taps: Watch app → Sounds & Haptics → Prominent Haptic.
- **Test alert** plays one now.

![Settings → Sound](screenshots/08-settings-sound.png)

<a id="siri"></a>
## 14. Siri and Shortcuts

| Say | Does |
|---|---|
| "Hey Siri, start Watcher drive" | Starts a drive |
| "Hey Siri, end Watcher drive" | Ends it |
| "Hey Siri, Watcher mark police" | Marks police here, now |
| "Hey Siri, Watcher maybe police" | Marks it as not sure |
| "Hey Siri, Watcher mute camera" | Mutes the camera just warned about |
| "Hey Siri, undo camera mute in Watcher" | Takes back the last mute |

All of these are also actions in the Shortcuts app.

<a id="privacy"></a>
## 15. Privacy

- Everything stays on your iPhone and isn't backed up to iCloud. No account, no ads, no tracking.
- The one thing that leaves the phone: to download camera locations, Watcher tells an OpenStreetMap server which
  1° area you're in (servers in Germany, France and other European countries; never Russia).
- Drives are deleted after 7, 30 or 90 days (Settings → Privacy).
- Settings → Learning → **Forget everything learned** starts over.

<a id="troubleshooting"></a>
## 16. Troubleshooting

| Problem | Fix |
|---|---|
| The app won't open after a week | Free Apple ID builds last 7 days. Build it again from Xcode. |
| No police warnings at all | Check the Drive screen says "Connected to Priv8Dongle-…". If not, unplug the dongle for 5 seconds. |
| "Pairing failed" | In iPhone Settings → Bluetooth, forget the dongle, then open Watcher and pair again. |
| Watcher stops listening when Priv8Scout is open | Use one app per drive: swipe Priv8Scout closed first. |
| Too many warnings for the same thing | Answer them "Not police" or "It's mine" in Review. |
| A camera warns every day | Say "Hey Siri, Watcher mute camera" right after the warning. |
| Blue location arrow won't go away | Restart the iPhone. (An iOS issue after installing a new build during a drive.) |

Questions or bugs: open an issue on [GitHub](https://github.com/rayberto22/Priv8Watcher/issues).

Priv8Watcher is free and open source (GPL-3.0), made by [Priv8Apps](https://priv8apps.com).
