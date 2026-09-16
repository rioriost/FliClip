# FliClip Privacy Policy

Effective date: September 16, 2026

FliClip is an iOS memory game that lets players use YouTube videos or local videos from the Photos library as card content.

## Summary

- FliClip does not operate a developer backend server.
- FliClip does not sell personal data.
- FliClip does not use advertising tracking.
- FliClip does not download, extract, save, or cache YouTube video files.
- YouTube videos are played through the official YouTube iframe player.
- Local videos selected from Photos stay on the device unless the user shares them through a system feature outside FliClip.

## Information FliClip Handles

### YouTube URLs and video IDs

When you enter a YouTube URL, channel URL, playlist URL, or Shorts list URL, FliClip uses the URL to find video IDs and titles. FliClip stores the video IDs and titles locally so the game can show and replay them.

FliClip does not download YouTube video files. During playback, YouTube content is loaded in a web view using the official YouTube iframe player. YouTube may process data according to Google's privacy policies.

### Photos videos

If you choose videos from the Photos library, FliClip copies the selected videos into the app's local container so they can be used during the game. These files are not uploaded to a FliClip server.

### Question history and local settings

FliClip stores recent game history and app settings locally on your device. History may include titles and video identifiers or local file references needed to show the history list. Settings may include the purchase entitlement state, gameplay preferences, and local debug preferences. You can clear question history from within the app.

### Game Center

FliClip uses Apple Game Center for friend matches. During an online match, FliClip exchanges game state with the other participants through GameKit, including player identifiers, display names, selected cards, scores, YouTube video IDs, video titles, and card layout.

FliClip does not send this online match data to a developer-operated server.

Debug logging for Game Center sessions is available only in development/debug builds. These logs are shown locally for troubleshooting and are not uploaded to a FliClip server.

### In-app purchases

FliClip uses Apple's StoreKit for the "みんなで対戦パス" in-app purchase. Purchase processing is handled by Apple. FliClip stores only the purchase entitlement state needed to enable hosting friend matches.

## Third-Party Services

FliClip uses the following Apple and third-party services:

- Apple Game Center / GameKit for online friend matches.
- Apple StoreKit for in-app purchases.
- Apple Photos picker for selecting local videos.
- YouTube iframe player for YouTube playback.

These services may process data under their own privacy policies and platform terms.

## Tracking and Advertising

FliClip does not include third-party advertising SDKs and does not track users across apps or websites for advertising purposes.

## Children and Age Rating

FliClip allows users to enter arbitrary YouTube URLs. The videos available through YouTube are not created or moderated by FliClip. Parents and guardians should supervise use by minors as appropriate.

## Data Retention

Question history keeps up to 40 recent games and can be cleared from the home screen. Copies of Photos videos are retained while referenced by the current selection, an active game or playback, or question history. Unreferenced imported copies are removed; temporary copies and copies created by failed or superseded imports are also cleaned up. Clearing history does not remove a copy that is still selected or in use. This cleanup never deletes the original video from the Photos library.

Managed video references are stored independently of the app container's absolute path so restored history can find restored files. Deleting the app removes its local history and imported copies. Local settings remain until changed, reset, or the app is deleted. Game Center and StoreKit data are managed by Apple.

## Security

FliClip validates YouTube input and online match messages before using them. The app accepts only supported YouTube URLs or valid YouTube video IDs, and discards invalid online match data.

## Changes to This Policy

This policy may be updated as FliClip changes. The updated policy will be published in the project repository.

## Contact

For privacy questions, please contact the developer through the public FliClip repository issue tracker or the support contact listed on the App Store product page.
