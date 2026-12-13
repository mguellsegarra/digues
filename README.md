<p align="center">
  <img src="assets/icon.png" width="88" height="88" alt="Digues app icon"><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/digues-wordmark-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/digues-wordmark-light.svg">
    <img src="assets/digues-wordmark-light.svg" width="160" height="56" alt="Digues">
  </picture>
</p>

<p align="center">
  <strong>Native <a href="https://delta.chat">Delta Chat</a> client for iPhone and Mac</strong><br>
  Encrypted messaging over email, on <a href="https://chatmail.at">chatmail</a> relays
</p>

<p align="center" id="download">
  <a href="https://testflight.apple.com/join/54qKKrTZ"><img src="assets/badge-testflight.svg" height="44" alt="Download on TestFlight"></a>&nbsp;&nbsp;<a href="https://github.com/mguellsegarra/digues/releases/latest"><img src="assets/badge-macos.svg" height="44" alt="Download for macOS"></a>
</p>

<p align="center">
  <sub>iOS 26+ &amp; macOS 26+ &nbsp;·&nbsp; Swift 6 &nbsp;·&nbsp; 16 Languages &nbsp;·&nbsp; GPL-3.0-or-later</sub>
</p>

<p align="center">
  <a href="#about">About</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#privacy-and-security">Privacy</a> &nbsp;·&nbsp;
  <a href="#appearance-and-customization">Customization</a> &nbsp;·&nbsp;
  <a href="#build-and-run">Build &amp; Run</a> &nbsp;·&nbsp;
  <a href="#credits">Credits</a>
</p>

## About

**Open-source, encrypted messaging does not have to look rough or feel dated**

Digues brings [Delta Chat](https://delta.chat) into a native iPhone and Mac interface with the layout, speed and visual polish people expect from a modern messenger

The app is built around customization: themes, bubble corners, wallpapers, app icons, Auto-Night Mode, tabs, privacy rules and relays can all be configured to fit how you like to chat

### Meet Minai

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/minai-sprites-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/minai-sprites-light.png">
    <img src="assets/minai-sprites-light.png" width="560" alt="Four tiny minairons in Digues purple hooded tunics">
  </picture>
</p>

> [!IMPORTANT]
> *"Què farem, què direm?"* — "What shall we do, what shall we say?"
>
> **Digues** means "say" in [Catalan](https://en.wikipedia.org/wiki/Catalan_language). The mascot is **Minai**, a [*minairó*](https://en.wikipedia.org/wiki/Minair%C3%B3) from Pyrenean folklore: tiny, tireless sprites packed inside a small tube (*canut*) that burst out the moment it is opened, as retold in [Pep Coll](https://en.wikipedia.org/wiki/Pep_Coll)'s novel [*Què farem, què direm?*](https://ca.wikipedia.org/wiki/Qu%C3%A8_farem,_qu%C3%A8_direm%3F)

## Under the hood

- Runs on [chatmail-swift](https://github.com/mguellsegarra/chatmail-swift), a Swift package that wraps [chatmail core](https://github.com/chatmail/core) in-process over the same JSON-RPC API as `deltachat-rpc-server`
- The iPhone app uses SwiftUI with a UIKit chat history (`UICollectionView`); the Mac app uses AppKit
- Both apps share the same stores, models and localization layer
- Product behaviour and the core model follow [Parla](https://github.com/trufae/parla), the GTK Delta Chat client

## Features

### 💬 Messaging and reading

- Chat list with search, pinned chats, drafts, mute controls, archived chats and an unread badge on the title when another profile has new messages
- Text messages, replies, edits, read receipts, message info and swipe actions
- Markdown rendering with tables, lists, dividers, code blocks with diff coloring and full-text loading for long messages
- Ranked emoji reactions with in-place emoji search, group `@mentions` and a pinned messages bar that steps through every pinned message
- Read messages aloud from the message menu, with a chat playback bar and speed control
- iOS Share Extension to send files, links and text from other apps, plus paste or drag-and-drop image previews before sending

### 🔒 Privacy and security

- End-to-end encrypted messaging over email on [chatmail](https://chatmail.at) relays
- **Automatic link cleaner:** strips tracking parameters from pasted links using built-in rules and optional custom filter lists
- **Image metadata stripping:** removes EXIF and GPS metadata from photos before sending
- **Hide in App Switcher:** blurs your chats when you leave Digues
- **Always Relay Calls:** hides your IP address during calls
- Granular Link Previews controls (send previews, load missing previews) and a toggle between the In-App Browser and your default browser
- Per-profile **Go Offline** mode and **Power Saving** controls

### 🎨 Appearance and customization

- Light and Dark modes with **Auto-Night Mode**
- Chat theme presets, custom theme color editor, bubble corner radius and pattern or photo wallpapers
- Configurable tab bar (optional Contacts tab)
- 15 app icons on iPhone, including Minai with light and dark variants
- Dynamic Type scaling and translations in 16 languages

### 🎙️ Media, voice, calls and mini-apps

- Voice messages with waveforms, pause/resume recording and audio trimming before sending
- Built-in photo editor before sending: crop, rotate, flip, adjustments and markup tools (pen, marker, neon, arrow, blur)
- Photos, videos and file attachments with a zoomable media viewer and tap-edges-to-browse
- Voice and video calls
- Places and live location sharing on a map
- Sticker packs and embedded Webxdc mini-apps (with minimize support)

### 🔑 Accounts and relays

- Onboarding on a public chatmail relay, or linking as a second device of an existing profile
- Multiple profiles with quick switching
- Contacts and QR code invite scanner directly from New Contact
- Deep links for `openpgp4fpr:`, `dcaccount:`, `dclogin:` and `mailto:`

## Build and run

Needs Xcode 27 or newer, with iOS 26 (simulator or device) or macOS 26 (Apple silicon)

```sh
git clone https://github.com/mguellsegarra/digues.git
cd digues
open Digues.xcodeproj
```

Xcode fetches `chatmail-swift`, which downloads the prebuilt core (`CDeltaChat.xcframework`) from its release. Pick the `Digues` scheme for iPhone or `Digues Mac` for macOS, then run. To sign for a physical device, set your own team and bundle identifier

Run the test suites from the command line:

```sh
# iPhone
xcodebuild test -project Digues.xcodeproj -scheme Digues \
  -destination 'platform=iOS Simulator,name=iPhone 17'

# Mac
xcodebuild test -project Digues.xcodeproj -scheme 'Digues Mac' \
  -destination 'platform=macOS,arch=arm64'
```

Verify that all user-visible strings are translated in `Shared/Localizable.xcstrings`:

```sh
python3 scripts/check-strings.py
```

[`scripts/test-peer`](scripts/test-peer) drives a second account from the command line to test incoming messages in the simulator

## Credits

Made by Marc Güell Segarra in Valls with ❤️ and the help of AI ([ondori.dev](https://ondori.dev/))

Digues is heavily inspired by [Telegram for iOS](https://github.com/TelegramMessenger/Telegram-iOS), the best messaging UI on iOS (imho). A few components are adapted from its source; see [NOTICE](NOTICE)

Special thanks to [trufae](https://github.com/trufae) and [Parla](https://github.com/trufae/parla) (Digues follows its features and core model), and to [Delta Chat for iOS](https://github.com/deltachat/deltachat-ios)

The engine underneath is [chatmail core](https://github.com/chatmail/core) by the chatmail and [Delta Chat](https://delta.chat) contributors

Digues is independent and not affiliated with Telegram or Delta Chat

## License

Licensed under [GPL-3.0-or-later](LICENSE)

Code adapted from [Telegram for iOS](https://github.com/TelegramMessenger/Telegram-iOS) ([GPL-2.0-or-later](https://telegram.org/apps#telegram-for-ios)) is used under GPL v3; see [NOTICE](NOTICE)

Third-party dependencies keep their own licenses, including [chatmail core](https://github.com/chatmail/core) (MPL-2.0), [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT) and [WebRTC](https://github.com/stasel/WebRTC) (BSD-3-Clause)
