# Changelog

All notable changes to Priv8Watcher. Newest first. Versions follow [Semantic Versioning](https://semver.org):
**major** for changes that break how you use the app, **minor** for new features, **patch** for fixes.
The app shows this file under Settings → About → What's new.

## [Unreleased]

### Fixed
- **Self-tuning:** marks at one spot, like a police station, no longer teach the brand of the building's WiFi.
  Learning "that kind of gear" now needs 3 marks in different places about 1 km apart or more, not just different
  days, and two marks in touching map squares count as one place.

### Added
- **User guide link** under Settings → About: the quick start and full guide on priv8apps.com.

### Changed
- Clearer dongle wording in the guide and README: it never connects to, jams or imitates anything, and like any
  phone it sends ordinary “who's there?” scan requests.

## [1.0.0] - 2026-12-13

First public release.

### Added
- **Known cameras:** warnings about 20 seconds before Flock and other plate readers, red-light and speed cameras
  (OpenStreetMap / DeFlock data), with mute for cameras you pass every day. Works without a dongle.
- **Police equipment (with a Priv8 dongle):** listens for Axon body cameras and in-car hubs, police video systems
  and fleet routers over WiFi and Bluetooth. "Now nearby" and "now close" follow-ups as a car gets closer.
- **Without a dongle:** camera warnings only, with no dongle messages.
- **Mark police:** a big button on the Drive screen, and "Hey Siri, Watcher mark police".
- **Not sure:** right after a mark, tap "Not sure it was police?" (or say "Hey Siri, Watcher maybe police"). You
  can change it later in Review. A not-sure mark counts half when Watcher learns and confirms no hits by itself.
- **"Police vehicle" instead of "Possible police vehicle"** once you have confirmed that kind of gear 5 times and
  never marked it "Not police". One "Not police" brings "Possible" back.
- **Home area focus (Settings → Home area):** near home (5–25 mi), WiFi scans check the channels local police gear
  uses about every 6 s instead of 12, and sweep every other channel about every 2 minutes. Off by default, and
  unlocks after 5 confirmed police hits inside the area on 2 or more drives, so it only narrows the scan once the
  local police gear is known.
- **Police spots (Settings → Police spots):** where police were heard or marked on 2 or more drives, Watcher warns
  as you drive towards it ("Police spot ahead"), even if the patrol car is switched off. "Don't warn here" per
  spot. Only where and when is kept, for 180 days.
- **Self-tuning:** learns that car (2 marks in different places) or that kind of gear (3+ marks on different days
  or in different places) from your marks. Learned rules can be turned off, deleted or shared. Optional
  Apple Intelligence explanations.
- **Alert sounds:** 3 tones for each kind of alert and a volume for each, in 10% steps.
- Apple Watch notifications, Live Activity, Home Screen and Lock Screen widgets, Control Center toggle, Siri.
