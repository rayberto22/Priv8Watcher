# CarPlay, background BLE, audio and Live Activities (research, 2026-12-04)

The main Apple source is the **CarPlay Developer Guide, October 2026 edition** (dated 2026-10-13): https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf. It was downloaded and read in full; the extracted text is in `carplay-guide-2026-10.txt` next to this file. It replaces the old "CarPlay App Programming Guide" PDF (https://developer.apple.com/carplay/documentation/CarPlay-App-Programming-Guide.pdf). Page numbers below are the guide's own page numbers.

**Bottom line:**
- **Entitlement fit is doubtful.** A "nearby devices" alert app only fits Driving Task if Apple agrees it helps with the drive itself.
- **Xcode 27 cannot test CarPlay without the entitlement.** CarPlay testing now needs a physical iPhone and a provisioning profile that already contains the entitlement.
- **Watcher does not need a CarPlay app.** A Live Activity on the CarPlay Dashboard plus spoken alerts that duck the user's music, driven by background BLE and background location, works with no entitlement at all.

---

## 1. CarPlay categories, entitlement keys, request process

**Categories (guide p.4, Oct 2026):** Audio, Communication, Driving task, EV charging, Fueling, Navigation, Parking, Public Safety, Quick food ordering, Video (new in iOS 27, for parked cars only), and Voice-based conversational.
- An app can hold only one category. The single exception is EV charging plus fueling.
- One developer on the forums reports holding both Driving Task and Voice-based conversation: https://developer.apple.com/forums/thread/823974.

**Entitlement keys (guide p.14):**

| Category | Key | Min iOS |
|---|---|---|
| Audio | `com.apple.developer.carplay-audio` | 14 |
| Communication | `com.apple.developer.carplay-communication` | 14 |
| **Driving task** | **`com.apple.developer.carplay-driving-task`** | **16** |
| EV charging | `com.apple.developer.carplay-charging` | 14 |
| Fueling | `com.apple.developer.carplay-fueling` | 16 |
| Navigation | `com.apple.developer.carplay-maps` (not "-navigation") | 12 |
| Parking | `com.apple.developer.carplay-parking` | 14 |
| Public safety | `com.apple.developer.carplay-public-safety` | 14 |
| Quick food ordering | `com.apple.developer.carplay-quick-ordering` | 14 |
| Video | `com.apple.developer.carplay-video` | 27 |
| Voice-based conversational | `com.apple.developer.carplay-voice-based-conversation` | 26.4 (announced Feb 2026) |

Apple's entitlement pages confirm Driving Task is iOS 16+ (https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-driving-task) and Voice-based conversation is iOS 26.4+ (https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-voice-based-conversation).

**Which category fits Watcher?** Driving task is the only plausible one, but approval is uncertain. Guide p.6 says:
- Driving task apps "must enable tasks people need to do while driving. Tasks must actually help with the drive, not just be tasks that are done while driving."
- "Use cases outside of the vehicle environment are not permitted."

A BLE "nearby devices" alert may not be seen as helping with the drive. Voice-based conversational does not fit: the app must launch into voice interaction and answer requests.

**Request process:**
- Submit https://developer.apple.com/contact/carplay/ (it redirects to a signed-in form at /contact/request/carplay/). You describe your organization, pick the app type, and agree to the CarPlay Entitlement Addendum.
- Apple reviews against "predefined criteria", which are not published. If approved, the entitlement is added to your account as a managed capability: you enable it on the App ID and make a manual provisioning profile.
- Steps are in https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development.

**Turnaround:** Apple publishes none. Forum reports range from about 4 weeks to more than 4 months, often with no human reply, and support (DTS) cannot speed it up. Examples: https://developer.apple.com/forums/thread/860940, https://developer.apple.com/forums/thread/848946, https://developer.apple.com/forums/thread/847440 (2026).

**Apps not on the App Store (unverified):**
- No Apple document says the app must be on the App Store. Development-signed installs from Xcode should work once the capability is on your account.
- However, every guide example assumes App Store distribution. A one-person, non-App-Store request may be judged poorly against the criteria.
- Enterprise distribution with CarPlay has no answer from Apple: https://developer.apple.com/forums/thread/762609.

## 2. Driving Task rules

**Allowed templates (guide p.15 table, read from the rendered page):**
- Action sheet (`CPActionSheetTemplate`), Alert (`CPAlertTemplate`), Grid (`CPGridTemplate`), List (`CPListTemplate`), Tab bar (`CPTabBarTemplate`), Information (`CPInformationTemplate`), Point of interest (`CPPointOfInterestTemplate`).
- Voice control (`CPVoiceControlTemplate`) on iOS 26.4+.
- Not allowed: Contact, Map, Now Playing, Search. Using a template outside your category "triggers an exception at runtime."

**Depth limits:** 2 templates on iOS 26.3 or earlier, 3 templates on iOS 26.4 or later, counting the root template.

**Item limits:**
- Lists: "Some cars dynamically limit lists to 12 list items." Check the list's maximum item count (`maximumItemCount`) at runtime.
- Grid: up to 8 items.
- Point of interest: up to 12 locations.
- Tab bar: up to 5 tabs for non-audio apps (use the runtime maximum).
- Information template: a "limited number" of labels.

**What is not allowed (guide p.5–6):**
- Custom UI such as custom maps or real-time video.
- Account setup or detailed settings on the CarPlay screen.
- Refreshing data items more than once every 10 seconds (e.g. no real-time engine data).
- Refreshing point-of-interest pins more than once every 60 seconds.
- Apps that mainly find locations on a map.
- Asking the driver to pick up the iPhone.
- Games or social networking.
- Notifications for driving task apps are supported only from iOS 18.4 (p.28).

**Info.plist scene setup (guide p.31):**
```xml
<key>UIApplicationSceneManifest</key><dict>
 <key>UIApplicationSupportsMultipleScenes</key><true/>
 <key>UISceneConfigurations</key><dict>
  <key>UIWindowSceneSessionRoleApplication</key><array><dict>
   <key>UISceneClassName</key><string>UIWindowScene</string>
   <key>UISceneConfigurationName</key><string>Phone</string>
   <key>UISceneDelegateClassName</key><string>$(PRODUCT_MODULE_NAME).PhoneSceneDelegate</string></dict></array>
  <key>CPTemplateApplicationSceneSessionRoleApplication</key><array><dict>
   <key>UISceneClassName</key><string>CPTemplateApplicationScene</string>
   <key>UISceneConfigurationName</key><string>CarPlay</string>
   <key>UISceneDelegateClassName</key><string>$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate</string></dict></array>
 </dict></dict>
```
- The CarPlay delegate must conform to `CPTemplateApplicationSceneDelegate`. Implement `didConnect` and `didDisconnect`, and call `setRootTemplate` in `didConnect`.
- The app may be launched only on the CarPlay screen, so handle that case.
- Apple's testing doc lists "supports multiple scenes" as required; the guide's own example omits that key.
- For a SwiftUI app, keep the CarPlay scene in the plist (or a scene-configuration delegate). SwiftUI `App` has no CarPlay scene type.

## 3. Can CarPlay be tested without a granted entitlement?

**Apple's position (current docs):**
- "you can't [run] your app in a CarPlay environment until you have the requested entitlement, and add it to the App ID and provisioning profile."
- If the entitlements file and provisioning profile disagree, "Xcode reports a signing error at build time."
- With automatic signing, "iOS doesn't install the app in CarPlay."
- Sources: https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development and https://developer.apple.com/documentation/carplay/testing-your-app-in-carplay-simulator.

**Xcode 27 / iOS 27 changes:**
- "In iOS 27 and later, CarPlay development requires an iPhone connected to your Mac and the CarPlay Simulator app," opened from Device Hub (Device > CarPlay Simulator). The standalone CarPlay Simulator is still in Additional Tools for Xcode.
- The simulator-only path is gone. Apple engineer, June 2026: "In Device Hub we do not support CarPlay with simulators." Users reported the issue persists in Xcode 27.1 and 27.2: https://developer.apple.com/forums/thread/834440.
- The old Simulator I/O > External Displays > CarPlay window shows a black screen on iOS 27 runtimes (June–Sept 2026): https://developer.apple.com/forums/thread/832565.

**Older workaround (unverified on Xcode 27):**
- Before Xcode 27, Simulator builds did not check the provisioning profile. Adding the key to the `.entitlements` file let the app appear in the Simulator's CarPlay window.
- HERE SDK docs: approval "is not yet needed" for the simulator setup, but "a CarPlay app cannot be installed on a real device" until reviewed: https://docs.here.com/here-sdk/docs/ios-carplay.
- Mixed results for non-navigation apps: https://developer.apple.com/forums/thread/664874.
- A user-reported workaround (Oct 2026): install Xcode 26.6 side by side and launch its Simulator. It is described as partly broken (thread 834440).

**On a real iPhone without the entitlement in the profile:** Xcode fails to sign the build because the profile doesn't include the entitlement. If you remove the key, the app installs but never appears in CarPlay.

## 4. Notifications in CarPlay

- **Non-CarPlay apps:** Apple engineer, June 2025: "only CarPlay apps – apps that have an icon on the CarPlay home screen – may show notifications." The developer in those threads used `.carPlay`, `.allowInCarPlay` and `"interruption-level":"time-sensitive"` and still got no banner, no sound, and no Siri announcement while CarPlay was connected. Sources: https://developer.apple.com/forums/thread/788566 and https://developer.apple.com/forums/thread/789407.
- **`UNAuthorizationOptions.carPlay`** (iOS 10+) and **`UNNotificationCategoryOptions.allowInCarPlay`**: "Apps must be approved for CarPlay overall." Source: https://developer.apple.com/documentation/usernotifications/unnotificationcategoryoptions/allowincarplay.
- **Which apps qualify (guide p.28):** Communication, EV charging, parking, and public safety apps, plus driving task apps from iOS 18.4. "In general, notifications are not read aloud in CarPlay."
- **Time Sensitive** does not get around the CarPlay restriction, according to those threads.
- **Siri Announce Notifications in CarPlay:** for third-party local notifications this is unreliable or non-functional. Reports with no Apple answer: https://developer.apple.com/forums/thread/735755. Do not rely on it.

## 5. Audio alerts that duck music over CarPlay or Bluetooth

This is the recipe Apple requires for navigation voice prompts (guide p.52):
```swift
let s = AVAudioSession.sharedInstance()
try s.setCategory(.playback, mode: .voicePrompt,
                  options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
// only immediately before speaking:
try s.setActive(true)
synth.speak(utterance)        // AVSpeechSynthesizer, usesApplicationAudioSession = true (default)
// in speechSynthesizer(_:didFinish:) :
try s.setActive(false, options: .notifyOthersOnDeactivation)
```
- **`.duckOthers`:** lowers other audio and turns on mixing. Apple: "Set this option on a temporary basis only… not… for more than a few seconds." (https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/duckothers)
- **`.interruptSpokenAudioAndMixWithOthers`:** pauses podcasts and audiobooks. Apple says to deactivate with `.notifyOthersOnDeactivation` so they resume. (https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/interruptspokenaudioandmixwithothers)
- **`.voicePrompt` mode:** "allows for different routing behaviors when your app connects to certain audio devices, such as CarPlay" (https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voiceprompt).
- **Prompt style:** check `promptStyle` before each prompt. `.none` means play nothing (e.g. during a call or Siri), `.short` means play a tone, `.normal` means speak.
- **Background mode is required:** add `UIBackgroundModes` = `audio`. Without it, starting playback while backgrounded fails with `cannotStartPlaying` ("app is in the background and using a category that doesn't allow background audio"). Watcher will usually be woken by BLE, so this matters. (https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback)
- **Pitfall 1:** don't activate the session at launch. In CarPlay, activating it stops other sources such as the car's FM radio (guide p.30).
- **Pitfall 2:** don't keep the session active between alerts, or music stays ducked.
- **Pitfall 3:** the guide says navigation prompts go over a separate audio channel that mixes even with the car's FM radio. Whether a non-navigation app's `.voicePrompt` session gets the same channel is **unverified**. It may interrupt the radio instead of ducking it.
- **Pitfall 4:** one forum report says streamed `AVPlayer` audio was silent on some head units but local files worked (thread 823974). Pre-render tones locally.

## 6. Background CoreBluetooth (central role)

- **Background mode:** `UIBackgroundModes` = `bluetooth-central`, plus `NSBluetoothAlwaysUsageDescription`.
- **Background scanning:** you must pass service UUIDs, and scan options such as allow-duplicates have "no effect while scanning in the background." Duplicate sightings are combined into one, and the scan interval gets longer (https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/scanforperipherals(withservices:options:)).
- **ESP32 implication:** it must advertise a fixed 128-bit service UUID in its primary advertisement.
- **Wake-ups:** each wake-up (a notification, a disconnect) gives "around 10 seconds" of run time. Apps that run too long "can be throttled back by the system or killed" (archive guide: https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html).
- **Does a streaming peripheral keep the app alive indefinitely?** Not guaranteed. In practice the app is resumed for each notification for as long as the link stays up. The OS can still end the app under memory pressure, and some developers report notifications batched or delayed in the background (forum anecdotes; **unverified** as policy).
- **State restoration:** use `CBCentralManagerOptionRestoreIdentifierKey` plus `centralManager(_:willRestoreState:)`, and re-set the peripheral delegates. After a pending connect is restored, the peripheral is usually reconnected; a plain `connect()` never times out.
- **TN3115** (updated 2025-09-15 for iOS 26) covers when the app is relaunched: https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules.
  - Relaunched: after being removed from memory, after a crash, after Airplane Mode is toggled, and after a reboot once the phone is first unlocked.
  - Not relaunched: after a Bluetooth power toggle in Settings, or after a user force-quit.
  - Relaunch happens only if the app was waiting on a scan, a connect, or a subscribed characteristic.
- **iOS 26 change:** force-quit apps and the Control Center Bluetooth toggle now allow relaunch only if the app set up the accessory through **AccessorySetupKit**. An Apple engineer (Nov 2025) said this is a new capability, not a loss: https://developer.apple.com/forums/thread/806013. One developer reports it did not work for advertisement-triggered relaunch (https://developer.apple.com/forums/thread/840468). A separate Apple reply (June 2026) stresses the app must be pending on an event at termination: https://developer.apple.com/forums/thread/836150.
- **Recommendation:** adopt AccessorySetupKit (iOS 18+, https://developer.apple.com/documentation/accessorysetupkit) for pairing the ESP32.

## 7. Background location for logging hit positions

- **Option A (fits best):** `UIBackgroundModes` = `location`, then set `allowsBackgroundLocationUpdates = true` and start updates while the app is in the foreground. "Core Location configures the system to keep the app running." Setting the flag without the plist key is "a fatal error" (https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates).
- **Option B (iOS 17+):** `CLLocationUpdate.liveUpdates(.automotiveNavigation)` plus a `CLBackgroundActivitySession`. The session "allows a when-in-use authorized app to receive location updates" and shows the blue indicator. Keep a strong reference to it. See WWDC23 session 10180, https://developer.apple.com/videos/play/wwdc2023/10180.
- **Pitfall:** a Live Activity alone did **not** keep background location running in one report (https://developer.apple.com/forums/thread/788647). Hold the session explicitly.
- **Permission strings:** `NSLocationWhenInUseUsageDescription`, plus `NSLocationAlwaysAndWhenInUseUsageDescription` only if you need tracking to start from the background (e.g. a BLE relaunch).
- **Side benefit:** continuous location updates keep the process alive, which makes BLE handling far more reliable while driving.

## 8. Live Activities and the Dynamic Island, including CarPlay

**Verified:** "Live Activities are supported with iOS 26 in CarPlay and CarPlay Ultra" (guide p.11). Your app "does not need to be a CarPlay app."
- They show on the CarPlay Dashboard "or as a notification."
- Add `.supplementalActivityFamilies([.small])`. Without it, CarPlay shows the compact leading and trailing Dynamic Island views.
- They are non-interactive in CarPlay (WWDC25 session 216, https://developer.apple.com/videos/play/wwdc2025/216/).
- The ActivityKit docs list CarPlay explicitly (https://developer.apple.com/documentation/activitykit).
- Updates are made locally with `Activity.update(...)` while the app is running (e.g. woken by BLE). Set `NSSupportsLiveActivities`.
- Small widgets also appear in CarPlay on iOS 26.
- **Unverified:** whether an alerting update (`AlertConfiguration`) plays a sound or banner in CarPlay for a non-CarPlay app.

## 9. Driver-distraction rules

From the guide (p.5–7):
- Never ask the driver to pick up the iPhone. Every flow must be possible without the phone, and must be meaningful while driving.
- Use templates only for their intended purpose.
- Driving-task refresh limits: data no more than once every 10 seconds, map pins no more than once every 60 seconds.
- Hold an audio session only while audio is actually playing.

From the CarPlay Human Interface Guidelines (https://developer.apple.com/design/human-interface-guidelines/carplay):
- Do setup before the vehicle moves.
- The app must work with the iPhone locked. Files or keychain items protected with "complete" protection are unreadable while locked (guide p.30).
- Use minimal, glanceable content.

Separately, local laws on handheld phone use apply to you as the driver. That is outside Apple's guidelines.

Related WWDC sessions: WWDC26 session 212 "Rev up your CarPlay app" (https://developer.apple.com/videos/play/wwdc2026/212/), WWDC25 session 216 "Turbocharge your app for CarPlay" (https://developer.apple.com/videos/play/wwdc2025/216/).

---

## Recommended architecture for Watcher

1. **Phase 1 (no entitlement needed):** build Watcher as a regular iOS app.
   - **BLE:** `bluetooth-central`, a restore identifier, a service-UUID scan, a persistent `connect()`, and ESP32 pairing through AccessorySetupKit. The ESP32 sends a GATT notification per hit plus a heartbeat about every 30 s so a dead link is noticed.
   - **Keep-alive:** start a "drive session" in the foreground. It enables background location (`location` mode with `allowsBackgroundLocationUpdates`, or `CLBackgroundActivitySession`) and stamps GPS on each hit.
   - **Audio alert:** `.playback` + `.voicePrompt` + `[.duckOthers, .interruptSpokenAudioAndMixWithOthers]`; activate right before playing, speak a short `AVSpeechUtterance` or play a bundled tone, then deactivate with `.notifyOthersOnDeactivation`. Respect `promptStyle` and rate-limit alerts. Requires `UIBackgroundModes` `audio`.
   - **Glanceable alert:** a Live Activity (small family, plus Dynamic Island) showing the last hit and a count. It appears on the CarPlay Dashboard on iOS 26+.
   - **Storage:** use a data-protection class that stays readable while the phone is locked (e.g. complete-until-first-user-authentication).
2. **Phase 2 (optional):** request `com.apple.developer.carplay-driving-task`, framed as a task that helps with the drive.
   - Root `CPListTemplate` of recent hits (12 items or fewer, refreshed no faster than every 10 s), drilling into a `CPInformationTemplate` (depth 2, safe on every iOS version).
   - `CPAlertTemplate` for urgent hits.
   - CarPlay notifications (iOS 18.4+) with `.carPlay` and `.allowInCarPlay`.

## Open risks

1. **Entitlement:** Apple may judge a device-detection app as not helping with the drive, and may deprioritize a personal, non-App-Store request. Timelines run from weeks to months with no reply.
2. **No way to build the CarPlay UI on Xcode 27 without the entitlement.** The simulator path is removed or broken. The only workaround is the unofficial Xcode 26.6 Simulator.
3. **No CarPlay banners or Siri announcements** for a non-CarPlay app. Audio and the Live Activity are the only in-car channels.
4. **Ducking versus the car's own radio** for non-navigation apps (unverified), and head-unit-specific audio bugs.
5. **Background BLE has no guaranteed indefinite run time.** Force-quit relaunch relies on AccessorySetupKit (iOS 26+), with one report of it not working. Toggling Bluetooth in Settings kills relaunch.
6. **Background-location keep-alive is a workaround.** Fine for a personal build, but it would face App Review scrutiny if ever submitted.
7. **Live Activity limits:** an 8-hour lifetime and update budgets. Alert or sound behavior in CarPlay is unverified.
