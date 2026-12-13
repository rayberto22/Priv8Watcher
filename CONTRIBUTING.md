# Contributing to Priv8Watcher

Thanks for helping. Priv8Watcher is maintained by Priv8Apps, who review every change before it goes in.

## How changes get in

1. Fork the repository and make your change on a branch.
2. Open a pull request against `main`. Fill in the checklist.
3. The automatic tests run. A red result has to be fixed first.
4. The maintainer reads the change, builds it on a real iPhone, and drives with it. That can take a while.
5. If it's accepted it's merged and listed in `CHANGELOG.md`. If it isn't, you'll get the reason.

## What's likely to be accepted

- New or better detection rules in `WatcherCore/Sources/WatcherCore/Resources/signatures.json`, with a `why`,
  a source for the claim, and a test. "Share this rule" in the app gives you the JSON.
- Bug fixes with a test that failed before the fix.
- Clearer wording, accessibility, battery and performance improvements.

## What won't be accepted

- Anything that transmits beyond ordinary scanning: jamming, deauthentication, spoofing, connecting to or probing
  other people's equipment.
- Servers in Russia, analytics, ads, accounts or tracking. Data stays on the phone.
- Personal data in the repository: home WiFi names, device addresses, locations, drive logs.

## Building

See "Put it on your iPhone" in `README.md`. Tests: `cd WatcherCore && swift test`.

## Name and logo

The code is GPL-3.0: you may fork it, change it and share it under the same license. The **Priv8** name and the
P8 logo and icons belong to Priv8Apps and aren't covered by the license (GPL-3.0 section 7(e)). If you distribute a
changed build, give it your own name and icon.
