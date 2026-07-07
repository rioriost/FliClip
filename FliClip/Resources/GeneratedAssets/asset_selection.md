# FliClip Generated Asset Selection

## CI Color Schema

Use `ci/ci_color_schema.md` as the source of truth.

Primary app colors:

- Brand Pink: `#FF5A8A` / RGB `255, 90, 138`
- Mint Pop: `#45D6C8` / RGB `69, 214, 200`
- Lemon Spark: `#FFD166` / RGB `255, 209, 102`
- Soft Lilac: `#A78BFA` / RGB `167, 139, 250`
- Ink: `#2B2D42` / RGB `43, 45, 66`
- Home Background: `#FFF1F6` / RGB `255, 241, 246`
- Board Green: `#BDE8CF` / RGB `189, 232, 207`
- Board Deep Green: `#3F8F6B` / RGB `63, 143, 107`

## Selected Assets

- App icon: `selected/app-icon-selected.png` copied from `app-icons/splash-logo.png` (`ig_006e6414b14c677b016a4ba56abadc8191a54e66bd9b4cffed.png`)
- Splash logo: `selected/splash-logo-selected.png` copied from `app-icons/splash-logo.png`
- Card back: `selected/card-back-selected.png` copied from `card-backs/card-back-proposal-2.png` (`ig_006e6414b14c677b016a4ba6dcb7048191a718c512d366ebe5.png`)
- Player pictograms:
  - `selected/pictogram-human-1.png`
  - `selected/pictogram-human-2.png`
  - `selected/pictogram-human-3.png`
  - `selected/pictogram-human-4.png`
  - `selected/pictogram-cpu.png`

## Generated Proposals

- App icon proposals: `app-icons/icon-proposal-1.png` through `app-icons/icon-proposal-3.png`
- Splash logo source: `app-icons/splash-logo.png`
- Card back proposals: `card-backs/card-back-proposal-1.png` through `card-backs/card-back-proposal-3.png`
- Pictogram source sets:
  - `pictograms/pictogram-set-character.png`
  - `pictograms/pictogram-set-minimal.png`
  - `pictograms/pictogram-set-minimal-transparent.png`

## Implementation Notes

- The splash screen should use Brand Pink as the background and show the splash logo centered.
- The first transition should show a card-flip motion before the home screen appears.
- The home screen should use Home Background and avoid a visible `FliClip` title.
- The game board should use Board Green and Board Deep Green as the green system for the play field.
- Use the individual pictogram PNGs for player corner placement.
