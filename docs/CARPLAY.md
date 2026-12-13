# CarPlay for Watcher

## What works today, with no approval from Apple
- **Spoken alerts and tones** play through the car's speakers whenever the iPhone is connected to CarPlay. They duck
  the music for a few seconds rather than stopping it (`AlertSpeaker`, `.voicePrompt` mode).
- **The Live Activity** shows on the CarPlay Dashboard (iOS 26+). No CarPlay entitlement is needed for this.
  It isn't interactive in the car.
- **Siri:** "Hey Siri, mark police in Watcher" works hands-free (App Intent).

## What needs Apple: a Watcher screen in CarPlay
Apple only lets an app draw its own CarPlay screen if it holds a CarPlay entitlement. The closest category is
**Driving Task** (`com.apple.developer.carplay-driving-task`, iOS 16+).

1. **Request it:** sign in at https://developer.apple.com/contact/carplay/, choose Driving Task, and describe Watcher
   as a hands-free driving-awareness alert with list and detail templates and no touch interaction needed.
   Expect weeks to months, possibly a refusal: Apple wants driving-task apps to "help with the drive".
2. **Once granted:**
   - In Certificates, Identifiers & Profiles, enable the CarPlay capability on App ID `<your prefix>.Watcher` and make a
     development profile that includes it.
   - Add `Watcher.entitlements` with `<key>com.apple.developer.carplay-driving-task</key><true/>` and set
     `CODE_SIGN_ENTITLEMENTS` for the Watcher target.
   - Add the CarPlay scene to `Config/Watcher-Info.plist` under `UIApplicationSceneManifest` → `UISceneConfigurations`:
     ```xml
     <key>CPTemplateApplicationSceneSessionRoleApplication</key>
     <array><dict>
       <key>UISceneClassName</key><string>CPTemplateApplicationScene</string>
       <key>UISceneConfigurationName</key><string>CarPlay</string>
       <key>UISceneDelegateClassName</key><string>$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate</string>
     </dict></array>
     ```
   - Test: Xcode 27 → Device Hub → CarPlay Simulator, with the iPhone connected. The Xcode 27 simulator path does
     not support CarPlay.
3. The screen is already written (`Watcher/CarPlay/CarPlaySceneDelegate.swift`): a list of recent hits refreshed at
   most every 10 s, a detail page, and an alert for the strongest hits. It follows the Driving Task limits (2 levels,
   ≤ 12 rows).

Do **not** add the entitlement key before Apple grants it: the device build would then fail to sign.
