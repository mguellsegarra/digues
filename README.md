<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Digues app icon">
</p>

<h1 align="center">Digues</h1>

<p align="center">
  A native <a href="https://delta.chat">Delta Chat</a> client for iPhone.<br>
  Encrypted chat over email, on <a href="https://chatmail.at">chatmail</a> relays.
</p>

<p align="center">
  <strong>iOS 26+</strong> &nbsp; · &nbsp; <strong>SwiftUI</strong> &nbsp; · &nbsp; <strong>Light & Dark</strong> &nbsp; · &nbsp; <strong>GPL-3.0</strong>
</p>

<p align="center">
  <a href="#features">Features</a> &nbsp; · &nbsp;
  <a href="#build-and-run">Build & Run</a> &nbsp; · &nbsp;
  <a href="https://github.com/mguellsegarra/chatmail-swift">chatmail-swift</a> &nbsp; · &nbsp;
  <a href="#credits">Credits</a>
</p>

---

Digues is a Swift and SwiftUI messenger built on [chatmail-swift](https://github.com/mguellsegarra/chatmail-swift),
our Swift package for [chatmail core](https://github.com/chatmail/core), the Rust engine behind Delta Chat. The
package runs the core in-process and speaks the same JSON-RPC API as `deltachat-rpc-server`; the app imports it
as `Chatmail`.

The product and core model follow [Parla](https://github.com/trufae/parla), the GTK Delta Chat client: same RPC
calls, same multi-relay onboarding. Digues is a work in progress.

## Features

- Onboarding on a public chatmail relay, or as a second device of an existing profile
- Chat list with search and archived chats
- Text, replies, edits, reactions, link previews
- Photos, videos, files and voice messages, with a zoomable media viewer
- Contacts and QR invites
- `openpgp4fpr:`, `dcaccount:`, `dclogin:` and `mailto:` links
- Theme presets, Liquid Glass chrome

## Build and run

Needs Xcode 27 or newer and an iOS 26 simulator or device.

```sh
git clone https://github.com/mguellsegarra/digues.git
cd digues
open Digues.xcodeproj
```

Xcode fetches `chatmail-swift`, which downloads the prebuilt core (`CDeltaChat.xcframework`) from its release.
Pick the `Digues` scheme and run. To sign for a device, set your own team and bundle identifier.

Tests:

```sh
xcodebuild test -project Digues.xcodeproj -scheme Digues -destination 'platform=iOS Simulator,name=iPhone 17'
```

[`scripts/test-peer`](scripts/test-peer) drives a second account from the command line, to test incoming messages
in the simulator.

## Credits

Special thanks to [trufae](https://github.com/trufae) and [Parla](https://github.com/trufae/parla). Digues follows
its features and its core model.

The engine underneath is [chatmail core](https://github.com/chatmail/core) by the chatmail and
[Delta Chat](https://delta.chat) contributors.

## License

GPL-3.0, see [LICENSE](LICENSE). The bundled chatmail core is MPL-2.0.
