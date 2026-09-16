# FliClip

FliClip is an iOS/iPadOS memory game that uses user-selected YouTube videos or local Photos videos as card content.

The app does not download, extract, save, or cache YouTube video files. YouTube content is played through the official YouTube iframe player.

## Installation

FliClip is distributed through the Apple App Store. End users should install the app from the App Store.

## Requirements

- Xcode 17 or later
- iOS/iPadOS 16.0 or later deployment target
- Apple Developer Program membership for device builds, Game Center, in-app purchases, TestFlight, and App Store distribution
- XcodeGen, only when regenerating `FliClip.xcodeproj` from `project.yml`

## Build

Open `FliClip.xcodeproj` in Xcode, select the `FliClip` scheme, configure signing with your Apple Developer team, and build for an iOS simulator or device.

To regenerate the Xcode project:

```sh
xcodegen generate
```

To run the release gate tests:

```sh
Scripts/release-gate-tests.sh
```

The gate runs the suite in Japanese and English. Set `FLICLIP_TEST_DESTINATION` to use a different simulator destination.

## Architecture

`MemoryGameEngine` owns cards, turns, and scores. `GameSessionCoordinator` owns game/playback lifecycle and consumes Game Center events independently of SwiftUI rendering, through `OnlineGameTransport`. `ContentView` presents this state and forwards user actions.

Online sessions keep the connection after a completed game for rematches. Leaving an unfinished game disconnects the participant; the host leaving ends the session. Playback errors and synchronization timeouts end the affected game explicitly instead of treating a failed video as successfully played.

The design review and remediation plan are in `docs/DesignCodeReview_2026-09-16.md`.

## App Store Distribution

Archive the `FliClip` scheme in Xcode, or use `xcodebuild archive` with a valid Apple distribution signing setup. App Store Connect configuration is required for Game Center and the non-consumable in-app purchase.

## Privacy

Privacy policies are available in:

- `docs/PrivacyPolicy.en.md`
- `docs/PrivacyPolicy.ja.md`

The Apple privacy manifest is `FliClip/Resources/PrivacyInfo.xcprivacy`.

## License

FliClip is licensed under the MIT License. See `LICENSE`.
