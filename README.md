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

## App Store Distribution

Archive the `FliClip` scheme in Xcode, or use `xcodebuild archive` with a valid Apple distribution signing setup. App Store Connect configuration is required for Game Center and the non-consumable in-app purchase.

## Privacy

Privacy policies are available in:

- `docs/PrivacyPolicy.en.md`
- `docs/PrivacyPolicy.ja.md`

The Apple privacy manifest is `FliClip/Resources/PrivacyInfo.xcprivacy`.

## License

FliClip is licensed under the MIT License. See `LICENSE`.
