# App Store Connect Submission Notes

Last updated: 2026-09-16

Source release: 1.0.2 (build 15). A GitHub source release does not submit a binary to App Store Connect.

This document collects text and checklist items that should be used when submitting FliClip to TestFlight or App Review.

## Privacy Policy URLs

Publish these files in the public GitHub repository before App Review:

- English: `docs/PrivacyPolicy.en.md`
- Japanese: `docs/PrivacyPolicy.ja.md`

Recommended App Store Connect Privacy Policy URL:

```text
https://github.com/rioriost/FliClip/blob/main/docs/PrivacyPolicy.en.md
```

If the repository uses GitHub Pages, prefer the rendered Pages URL instead of the `blob` URL.

## App Review Notes

Use this as the base review note:

```text
FliClip is a casual memory game that uses user-selected YouTube videos or local Photos videos as card content.

YouTube handling:
- The app does not download, extract, save, or cache YouTube video files.
- The app stores only YouTube video IDs and titles needed for gameplay/history.
- YouTube playback is performed through the official YouTube iframe player in a WKWebView.
- YouTube Shorts URLs are supported only as an input format for extracting video IDs. Shorts are played through the same official iframe player path.
- The app does not mask YouTube player branding, controls, title, or external YouTube navigation.

Online play:
- Friend matches use Apple Game Center / GameKit.
- The host chooses YouTube sources and card layout, then shares game state with invited participants through GameKit.
- The app has no developer-operated backend server.

In-app purchase:
- "みんなで対戦パス" is a non-consumable purchase.
- Only the host needs to own the pass to create a friend match.
- Invited participants can join without purchasing the pass.

Testing:
- CPU/local play can be tested without a Game Center account.
- Friend matches require real devices signed in to separate Game Center accounts.
```

## App Privacy Answers Draft

This section is a draft for App Store Connect. Review the final Xcode Privacy Report and App Store Connect prompts before submission.

### Tracking

Recommended answer:

```text
No, this app does not track users across apps or websites owned by other companies for advertising or data broker purposes.
```

### Data Collection

FliClip does not operate a developer backend and does not collect data to a developer server.

Important details to consider while answering App Store Connect:

- YouTube playback occurs in a WKWebView using YouTube's iframe player. YouTube/Google may process data under their own policies.
- Game Center and StoreKit are Apple services. Player identity and purchases are handled by Apple frameworks.
- Photos videos selected by the user are copied into the local app container and are not uploaded to a FliClip server.
- Question history is stored locally with `UserDefaults`.
- Online match payloads are sent directly through GameKit to invited participants.

If App Store Connect requires service-related disclosure, describe the data use as "App Functionality" and "not used for tracking."

## Age Rating Notes

Because users can enter arbitrary YouTube URLs, do not describe the app as suitable only for very young children. FliClip does not create or moderate YouTube content. Set the age rating based on the App Store Connect questionnaire results and the fact that external YouTube content can vary.

## In-App Purchase Metadata

Product:

```text
みんなで対戦パス
```

Product ID:

```text
st.rio.fliclip.pass
```

Type:

```text
Non-consumable
```

Review note:

```text
This non-consumable unlocks the ability to host Game Center friend-match sessions. Only the host needs to own the pass. Invited friends can join without purchasing.
```

## TestFlight / Real Device Checklist

- Install on at least two real iOS devices.
- Sign in with separate Apple Account / Game Center accounts on each device.
- Verify CPU play works without purchasing the pass.
- Verify pass purchase and restore with StoreKit Sandbox or TestFlight.
- Verify a pass owner can invite friends and start a Game Center session.
- Verify a non-owner cannot host a friend session.
- Verify invited participants can join without purchasing.
- Verify YouTube list import using a Shorts list URL.
- Verify YouTube playback uses the official player and does not download video files.
- Verify Photos video selection with the exact required video count.
- Verify history playback, history clearing, and online history sharing.
- Verify host exit ends the online session.
- Verify participant exit advances or ends the session as expected.
- Verify a non-current participant leaving does not change the current turn or transfer a selected pair.
- Verify 3- and 4-player sessions progress after simultaneous playback completions and state acknowledgements.
- Verify the last unfinished participant disconnecting releases the remaining players' playback wait.
- Verify guests and waiting hosts can leave from the lobby, without purchasing.
- Verify completed games return to the lobby for a rematch without disconnecting.
- Verify old invitations or connection callbacks cannot replace the current match state.
- Verify a refunded or revoked pass loses hosting access while the app is running.
- Verify an unreadable video produces an error rather than consuming a successful playback, and a synchronization timeout ends the game explicitly.
- Verify leaving during CPU thinking or immediately starting another game never opens an old video's player.
- Verify reselecting Photos/YouTube sources during an import keeps the latest selection.
- Verify local history works after restoring to a new data container and unused imported videos are removed.

## Repository Files To Keep Current

- `docs/PrivacyPolicy.en.md`
- `docs/PrivacyPolicy.ja.md`
- `docs/SecurityReview.md`
- `docs/AppStoreConnectSubmission.md`
- `FliClip/Resources/PrivacyInfo.xcprivacy`
- `README.md`
- `LICENSE`
