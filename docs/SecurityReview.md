# FliClip Security Review

Last updated: 2026-07-07

## Scope

This review covers the current iOS implementation of FliClip, focusing on:

- YouTube URL and list URL input.
- Local video selection through Photos.
- Game Center / GameKit data exchanged between host and participants.
- StoreKit purchase state used for the "みんなで対戦パス" host feature.
- Release gate behavior before TestFlight/App Store archives.

## YouTube Input

FliClip accepts YouTube source input as one or more lines. Each line must be one of:

- A valid YouTube video ID matching `^[A-Za-z0-9_-]{11}$`.
- An `http` or `https` URL on an allowed YouTube host.

Allowed hosts are:

- `youtube.com`
- `*.youtube.com`
- `youtube-nocookie.com`
- `*.youtube-nocookie.com`
- `youtu.be`

The app rejects non-YouTube hosts and unsupported schemes such as `javascript:`, `file:`, and `data:` before any network request is made. Input length, line count, title length, and control characters are also constrained.

FliClip does not download YouTube video files. It extracts video IDs and titles from YouTube pages and plays videos through the official YouTube iframe player.

## Online Match Data

Game Center transports JSON payloads between devices. The app now treats Codable decoding as only the first step. Before a message is published to the UI/game engine, `OnlineMatchSecurity` validates:

- Payload size is at most 64 KiB.
- `matchID` matches the active Game Center match when known.
- Setup messages are sent by the declared host.
- Host-authoritative messages are sent by the known host.
- Player card selections and resync requests are sent by the declared player.
- YouTube IDs in shared source lists match the 11-character YouTube ID format.
- Player IDs, card IDs, source IDs, titles, and reasons do not include control characters and stay within length limits.
- Player count, source count, card count, clip duration, card positions, duplicate IDs, pair structure, and score ranges are valid.

Invalid or oversized messages are discarded and not applied to the game state.

## Trust Model

The host is authoritative for online games:

- The host chooses the video sources and card layout.
- The host resolves turns and sends score/card state snapshots.
- Participants can select cards and request resync, but do not decide final turn results.

This is appropriate for a casual party game, but it is not an anti-cheat architecture. A modified host app can still choose biased layouts or send dishonest results. Preventing that would require a server-authoritative backend or cryptographic commit/reveal flow, which is outside the current product scope.

## StoreKit

The "みんなで対戦パス" is implemented as a non-consumable product. The current product model is:

- Only the host must own the pass.
- Invited friends do not need to purchase the pass.
- Purchase state gates session hosting, not normal CPU/local play.

App Store Connect product metadata and Sandbox/TestFlight purchase behavior must still be verified outside this repository.

## Privacy And App Review Materials

The repository includes:

- `docs/PrivacyPolicy.en.md`
- `docs/PrivacyPolicy.ja.md`
- `docs/AppStoreConnectSubmission.md`
- `FliClip/Resources/PrivacyInfo.xcprivacy`

The current privacy manifest declares `NSPrivacyAccessedAPICategoryUserDefaults` for local app-specific storage. Re-check the Xcode Privacy Report during Archive. If Apple flags additional Required Reason APIs, update `PrivacyInfo.xcprivacy` before submitting the build.

## Release Gate

The shared Xcode scheme runs `Scripts/release-gate-tests.sh` as an Archive pre-action. The script executes:

```sh
xcodebuild -project FliClip.xcodeproj -scheme FliClip -destination "platform=iOS Simulator,name=iPhone 17" test
```

If the tests fail, Archive fails. This gives a local release gate before TestFlight/App Store archives.

The gate can be skipped only by explicitly setting:

```sh
FLICLIP_SKIP_RELEASE_GATE_TESTS=1
```

## Residual Risks

- YouTube page structure can change. The parser is intentionally limited, but title/video extraction should be regression-tested before releases.
- YouTube iframe UI and availability remain controlled by YouTube. Region, age, embed, or account restrictions may still prevent playback.
- Game Center friend matching and StoreKit purchases need real-device TestFlight/Sandbox testing.
- The app has no server-side audit trail. Online play integrity depends on the host device.
- Unit tests cover model and service logic, but SwiftUI layout and YouTube iframe behavior still require manual or UI testing.
