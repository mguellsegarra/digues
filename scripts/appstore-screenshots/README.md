# App Store Screenshots Pipeline

Generates all **156 App Store Connect screenshots** for Digues:
- **13 locales:** `en-US`, `ca`, `es-ES`, `fr-FR`, `de-DE`, `it`, `pt-PT`, `ro`, `uk`, `ru`, `zh-Hans`, `ja`, `ko`
- **2 device sets per locale:**
  - `APP_IPHONE_67` (`1290x2796`) — captured from `Digues AppStore shots` (`iPhone 18 Pro Max`, UDID `A60FFC28-34BB-436B-8B0E-A1CC9ECC467B`)
  - `APP_IPHONE_DUO` (`2853x2007`) — captured from `iPhone Duo` unfolded (`fold open`, UDID `4F46064C-E460-4D8E-BAF3-4887AD6A14F0`)
- **6 scenes (alternating Light / Dark):**
  1. `01-welcome.png` (Light) — Onboarding with Minai & Minairó
  2. `02-chat.png` (Dark) — 1:1 chat with Sergi and Sant Joan bell tower photo (`--campanar`)
  3. `03-folders.png` (Light) — Chat list with folders (`All`, `Family`, `Castells`, `Work`); on Duo, with poll open on the right pane
  4. `04-bot.png` (Dark) — Helper bot with `/remind`, `/weather`, `/list` webxdc checklist card (and `/` command picker on iPhone)
  5. `05-voice.png` (Light) — Sergi chat with two expanded voice-message transcripts (served by `mock_transcribe.py`)
  6. `06-poll.png` (Dark) — Group chat `Valls Saturday ☀️` with public poll

## Prerequisites

- Pristine English Valls demo seed at `build/appstore-screenshots-seed/` (`appgroup/` + `appdata/`, git-ignored).
- Fresh simulator build installed on both simulators:
  ```sh
  xcodebuild -project Digues.xcodeproj -scheme Digues -destination 'generic/platform=iOS Simulator' \
    -xcconfig BuildCache.xcconfig -derivedDataPath build/dd build -quiet
  xcrun simctl install A60FFC28-34BB-436B-8B0E-A1CC9ECC467B build/dd/Build/Products/Debug-iphonesimulator/Digues.app
  xcrun simctl install 4F46064C-E460-4D8E-BAF3-4887AD6A14F0 build/dd/Build/Products/Debug-iphonesimulator/Digues.app
  ```
- Clean status bar on both simulators (`--batteryState discharging` gives a solid full battery icon instead of green charging):
  ```sh
  xcrun simctl status_bar A60FFC28-34BB-436B-8B0E-A1CC9ECC467B override --time 09:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4
  xcrun simctl status_bar 4F46064C-E460-4D8E-BAF3-4887AD6A14F0 override --time 09:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4
  ```
- Open both simulators via T3 `device_open` (or `agent-device`) and unfold Duo (`$AD_DUO fold open`).

## Step 1: Capture raw simulator screenshots

Start two isolated mock transcription servers (port `8788` for iPhone 6.7", port `8789` for iPhone Duo) so both simulators can run in parallel:

```sh
python3 scripts/appstore-screenshots/mock_transcribe.py 8788 &
python3 scripts/appstore-screenshots/mock_transcribe.py 8789 &
```

For each locale in `locales.json`:
- **Onboarding (`01-welcome.png`):** close app, `settings clear-app-state dev.ondori.Digues` (flushes `cfprefsd`), run `prepare_locale_db.py <UDID> <LOC> --onboarding --port=<PORT>`, light mode, relaunch, screenshot `@3x`.
- **Main screens (`03`, `05`, `06`, `04`):** close app, run `prepare_locale_db.py <UDID> <LOC> --port=<PORT>` (resets `appearance` to the current default theme, shifts timestamps to today, sets `Sergi.last_seen = now`, translates chats/contacts/folders/poll/checklist).
  - On iPhone 6.7": `03-folders.png` (Light) -> tap row 1 `(220, 209)` -> tap transcribe buttons `(200, 623)` and `(200, 758)` -> `05-voice.png` -> dark mode -> back -> tap row 2 `(220, 291)` -> `06-poll.png` -> back -> tap row 7 `(220, 701)` -> fill `/` -> back -> reopen bot row (with draft `/`) so keyboard stays hidden -> `04-bot.png`.
  - On iPhone Duo: tap row 2 `(160, 229)` -> `03-folders.png` -> tap row 1 `(160, 147)` -> tap transcribe buttons `(520, 337)` and `(520, 470)` -> `05-voice.png` -> dark mode -> tap row 2 `(160, 229)` -> `06-poll.png` -> `gesture pan 160 500 0 -220 300` -> tap `(160, 120)` -> `04-bot.png`.
- **Campanar photo (`02-chat.png`):** close app, run `prepare_locale_db.py <UDID> <LOC> --campanar --port=<PORT>` (trims Sergi messages after id 222 so the photo lands cleanly at the bottom with no scroll chevron), dark mode, relaunch, tap Sergi row 3 (`(220, 373)` on iPhone, `(160, 311)` on Duo), screenshot.

Save raw PNGs to `build/appstore-screenshots/raw/<iphone|duo>/<locale>/<01..06>.png`.

## Step 2: Render framed App Store slides

```sh
python3 -u scripts/appstore-screenshots/render_slides.py iphone
python3 -u scripts/appstore-screenshots/render_slides.py duo
```

Outputs go to `build/appstore-screenshots/rendered/<iphone|duo>/<locale>/`. Uses headless Chrome with an isolated temp profile, `timeout=25`, and automatic retry.

## Step 3: Upload to App Store Connect (without submitting)

Requires 1Password (`op`) access to `agents-mac-studio app store connect` in the `Agents` vault (key `AuthKey_2DXPXPJP49.p8`). Never print secrets.

```sh
# Dry run: verify all 156 PNGs exist locally
python3 -u scripts/appstore-screenshots/upload_asc_screenshots.py --dry-run

# Create or reuse editable iOS version and upload all 13 locales x 2 sets
python3 -u scripts/appstore-screenshots/upload_asc_screenshots.py --version 1.1.4
```

Always validate `ca` and `en-US` first (with an artifact/preview) before running the full 13-locale batch, and never submit the App Store version for review without Marc's explicit approval.
