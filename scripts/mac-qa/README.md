# Mac QA

Drives the real Digues Mac app the way a person does (mouse clicks, typing, Return, right-click, scroll) through
`cua-driver`, in the background: the app never becomes active and never takes the keyboard.

`qa` builds the app, stages a copy signed as `dev.ondori.Digues.mac.qa` so it gets its own sandbox container
(`~/Library/Containers/dev.ondori.Digues.mac.qa`, never the real app's), creates a throwaway profile in it and runs the
copy with `-DiguesSnapshot -DiguesSnapshotInteractive -DiguesSnapshotPNG <path>`.

## Needs

- `cua-driver` with Accessibility and Screen Recording granted, `ffmpeg`.
- The test peer set up (`scripts/test-peer/setup.sh`). If another checkout has it, point at its script:
  `export MAC_QA_PEER=/path/to/other/checkout/scripts/test-peer/peer`.
- `MAC_QA_OUT` (default `build/mac-qa`): derived data, the staged app, state and screenshots.

## Use

```sh
qa=scripts/mac-qa/qa
$qa build --wait 10     # build + stage; retries each minute while someone else's edit breaks the build
$qa setup               # offline profile: nothing leaves this Mac, sent messages stay pending
$qa setup --relay       # instead: two real profiles on nine.testrun.org (ask first); needs `qa reset` to switch
$qa all --run round-1   # every flow from a cold app; screenshots in $MAC_QA_OUT/runs/round-1
$qa flow send           # one flow, on the running app
$qa stop                # quit the app
$qa reset               # delete the QA container and peers
$qa peer send image "caption"   # any scripts/test-peer command as the QA peer (relay only)
```

Each flow prints `PASS`, `FAIL` or `SKIP` with the reason and its screenshots.

| Flow | Checks | Offline |
| --- | --- | --- |
| `open-chat` | click a sidebar row: header, messages and composer show on the right; a second chat replaces it | yes |
| `send` | click the composer, type, Return: message in the history, composer cleared, peer received it | until "cleared" |
| `receive-text` `-reply` `-image` `-file` `-voice` `-reaction` `-edit` `-delete` | the peer sends it while the chat is open; it shows without touching the app | no |
| `seeded-types` | seeded image, file, voice, quote and reaction render when their chat opens | yes |
| `message-actions` | reply with a quote, react and edit in place, then confirm deletion while both message rows remain accessible | yes |
| `scroll-older` | scroll up through 164 messages (a page is 100) until the oldest is on screen | yes |
| `photo-editor` | Attach > Photo or Video stages a fixture photo (`-DiguesSnapshotStage`), then Edit opens the editor | yes |
| `group-photo` | on QA Group's page, the avatar's menu picks a photo (`-DiguesSnapshotStage`), crops it round and sets it, then removes it after confirming | needs a group named QA Group |
| `context-menu`, `chat-menu` | right-click a message / a sidebar row: a menu with the expected items | yes |
| `search` | filter and clear the sidebar, move the highlight with ↓, then press Return to open the matching message | yes |
| `settings` | ⌘, opens Settings in the main window, Invite QR opens in the detail pane and Back returns to Profile | yes |

## How it reads the screen

The driver reads the accessibility tree and invokes controls by their accessible actions. It checks which rows
intersect the window before asserting that their text or media is visible.

For each screenshot the driver sends `SIGUSR1` to the staged process. The app renders its AppKit frame view,
including the title bar and attached sheets, at the window’s backing scale. It writes the PNG atomically in its
sandbox. The driver copies each completed frame into the run directory. To capture a secondary window,
it writes that window number to `<path>.window` before signalling. For a context menu it writes `menu` so AppKit selects the tracked menu even if its window number changes.

Burst captures sample successive frames while the flow runs. The driver compares the history area, prints a letter
for each distinct frame and saves a contact sheet. A repeated state such as `A B A` can indicate flicker. Changes
between two sampled frames are outside the measurement.

## Limits

- Offline profiles can't receive: nothing can deliver into a running app without a relay.
- One QA app at a time: the container, the state file and the cua-driver session are shared.
