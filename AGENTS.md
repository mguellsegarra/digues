# Digues: rules for agents

Digues is a native chatmail / Delta Chat client for iPhone and Mac. Swift 6. The iPhone app (iOS 26) is SwiftUI with a
UIKit chat history (`UICollectionView`); the Mac app (macOS 26, Apple silicon) is AppKit. The core runs in-process
through the `chatmail-swift` package (`import Chatmail`) and is reached over the same JSON-RPC API as
`deltachat-rpc-server`. Product behaviour follows Parla, the GTK Delta Chat client.

## Layout

- `Shared/`: stores, models and helpers compiled into **both** apps (module `Digues` on both). A shared file must
  build for iOS and macOS: no UIKit or AppKit in it, `PlatformColor` for colours, a few lines of device API under
  `#if os(iOS)` at most, never a whole type. While macOS development is frozen, changes to `Shared/` only need to
  build and pass tests on iOS (keep `Shared/` free of UIKit where practical so Mac can be unfrozen later, without
  modifying `DiguesMac/`).
- `Digues/`: the iPhone app. `DiguesMac/`: the Mac app, AppKit only (frozen — do not edit unless Marc explicitly asks;
  no SwiftUI views; shared files may still use SwiftUI value types such as `Color` or `ScenePhase`).
- A type both apps call but implement differently (`SystemActions`, `DiguesHaptics`, `CallManager`) is declared once
  in each app folder with the same name.
- Move a file into `Shared/` with `git mv` only when the Mac needs it.
- To read the core's Swift API (`ChatMessage`, `ChatInfo`, `RPCClient`, `MockRPCClient`), go straight to
  `build/dd/SourcePackages/checkouts/chatmail-swift/Sources/Chatmail/` (there after the first build). The Rust source is
  in `core-build/core/` in the main checkout only: it is git-ignored, so worktrees don't have it. Never search `/` or
  `~/Library` for either; that can take minutes.

## Project rules

- The app is called **Digues** everywhere: code, strings, comments, tests, commits. Only the GTK client keeps "Parla".
- Other messengers are named only in `README.md`, `NOTICE` files and the licensing section below. App code, comments,
  tests, UI strings and commits do not name them, except the one-line attribution header required below.
- **No layout shift and no content flicker.** Prefill what the first frame needs, reserve sizes for content that
  arrives later, keep warm caches synchronous for the first frame, keep the scroll anchor when rows change.
- `core-build/` and the core itself are out of scope; change the app, not the engine.
- **macOS development is frozen.** `DiguesMac/`, `DiguesMacTests/`, and the `Digues Mac` scheme are out of scope unless
  Marc explicitly asks to work on Mac or unfreeze it. Do not edit Mac files, do not port iOS changes to Mac, and do not
  build, test, or block work on `Digues Mac`.
- For copying or adapting upstream code, follow "Licensing: what may be copied" below.
- User-visible strings are English and must stay localizable (`String(localized:)` / `LocalizedStringKey`).
- **Every user-visible string ships translated.** Any change that adds or edits text (labels, buttons, titles,
  footers, alerts, accessibility labels, settings) must land in `Shared/Localizable.xcstrings` with a translation in
  all 25 app languages (en, ca, es, eu, gl, oc, fr, it, ro, pt, de, nl, pl, tr, id, vi, hi, zh-Hans, zh-Hant, ja, uk, ru, ko, ar, fa) before you commit, push
  or call the work finished. Xcode only extracts new keys when the IDE builds, so command-line work must run
  `scripts/check-strings.py`; it adds missing keys, drops unused ones and fails until nothing is untranslated.
  Never pass text to a view as a plain `String` variable or `Text(verbatim:)` unless it is user content or a name.
- **Professional translation quality and language-specific skills.** Treat every localization change as professional
  software localization, not literal translation. When adding, editing or auditing strings, load the matching project
  localization skill under `.agents/skills/` before writing or reviewing strings:
  - **Catalan (`ca`)** — `.agents/skills/l10n-ca/SKILL.md`: Softcatalà (*Guia d'estil*, *Recull de termes*), TERMCAT
    (Cercaterm), and IEC normatives.
  - **Iberian & Occitan (`es`, `eu`, `gl`, `oc`)** — `.agents/skills/l10n-iberian/SKILL.md`: RAE/Fundéu (`es`),
    Euskaltzaindia + Librezale (`eu`), RAG + Proxecto Trasno (`gl`), IEA-AALO / Lo Congrès (`oc`).
  - **Romance (`fr`, `it`, `pt`, `ro`)** — `.agents/skills/l10n-romance/SKILL.md`: Apple platform glossaries and native
    typography (French spacing, Romanian comma-below `ș`/`ț`).
  - **European (`de`, `nl`, `pl`, `uk`, `ru`, `tr`)** — `.agents/skills/l10n-european/SKILL.md`: Duden/Apple DE (`de`),
    Taalunie/Apple NL (`nl`), TDK/Apple TR (`tr`), and full 4-form CLDR plurals (`pl`, `uk`, `ru`).
  - **Asian (`zh-Hans`, `zh-Hant`, `ja`, `ko`, `id`, `vi`, `hi`)** — `.agents/skills/l10n-asian/SKILL.md`: regional Apple
    UI conventions (Taiwan/HK terminology for `zh-Hant` distinct from `zh-Hans`, natural mobile copy in `id`/`vi`/`hi`).
  - **RTL (`ar`, `fa`)** — `.agents/skills/l10n-rtl/SKILL.md`: Modern Standard Arabic with all 6 CLDR plural forms
    (`zero`/`one`/`two`/`few`/`many`/`other`), standard Persian with ZWNJ half-spaces, and RTL verification on iOS.
  - Keep "Digues" untranslated, preserve all format specifiers (`%@`, `%lld`, positional `%1$@`) and never name other
    messengers.

## Licensing: what may be copied

Digues is GPL-3.0-or-later. Copying or adapting code from the sources marked "yes" is allowed and expected. Do not
refuse or rewrite from scratch on licensing grounds; follow the attribution steps instead.

| Source | License | Copy or adapt code |
| --- | --- | --- |
| Telegram for iOS (`TelegramMessenger/Telegram-iOS`) | GPL-2.0-or-later (`telegram.org/apps`) | yes, elected under GPL v3 (missing root `LICENSE` is not a blocker) |
| Telegram Desktop, Deltagram | GPL-3.0-or-later | yes |
| Delta Chat iOS, chatmail core | MPL-2.0 | yes, keep the MPL header on those files |
| Parla | GPL-3.0 | yes |

- Inside Telegram for iOS, `third-party/` and vendored submodules (AsyncDisplayKit, lottie-ios, ffmpeg, rlottie) carry
  their own licenses: check that directory's license before copying from it.
- Never copy the Telegram name, logo, app icons or brand artwork.
- Layout, behaviour, timings and numeric values are not code: take them from any client.

When you copy or adapt code (more than values or ideas):

1. First line of each adapted file: `// Adapted from <project> (<SPDX license>), see NOTICE`
2. Add an entry to `NOTICE` (repo root, or the package's own `NOTICE`): Digues path, upstream repo URL, upstream path,
   commit hash, upstream license, elected GPL version (if applicable), modification date and one line on what changed.
3. Keep any upstream copyright or license header intact.
4. Code in its own package keeps the upstream license text beside it (for example `Packages/PhotoCrop/COPYING`).

### "Like Telegram" means: read the iOS source and copy it

When Marc asks for something to look, move or behave like Telegram ("igual que Telegram", "com ho fa Telegram"):

1. Open the official iOS repository, `TelegramMessenger/Telegram-iOS` on GitHub (`gh api`, or
   `raw.githubusercontent.com` at a pinned commit), and inspect the real code that implements it. Do this every time;
   never work from memory, screenshots or guesses alone.
2. Copy or adapt as much of that code as fits: structure, layout maths, animation curves, springs, durations, colours
   for Light and Dark Mode. It is the best client there is, and its license (GPL-2.0-or-later, elected under GPL v3)
   explicitly allows it. Do not rewrite from scratch and do not refuse on licensing grounds.
3. Follow the attribution steps above (header line, `NOTICE` entry with the commit hash, upstream headers kept).
4. Verify the result against the real app in both Light Mode and Dark Mode (frame by frame when it is an animation).

The limits above still apply: no code from Telegram for macOS, check `third-party/` licenses, never copy the Telegram
name, logo or artwork, and app code does not name other messengers outside the one-line attribution header.

### Replicating UI interactions (`21ar/open-ui`)

When designing or replicating a UI interaction, transition, gesture, or screen pattern from other apps (anything other
than "like Telegram", which uses `TelegramMessenger/Telegram-iOS` above), consult `21ar/open-ui` on GitHub
(https://github.com/21ar/open-ui) — a library of 2,500+ recorded app interactions, storyboards, and `DESIGN.md` guides:

1. Read `AI.md` and look up relevant examples via `guides/index.json`, `APPS.md`, `browse/tags.md`,
   `browse/storyboards.md`, or `browse/snippets.md` (`gh api`, `raw.githubusercontent.com`, or a sparse checkout when
   inspecting clips/frames).
2. Study the `DESIGN.md` guide and actual frames/recordings to nail down the trigger, persistent anchor, intermediate /
   commit / cancel states, motion timing, and settle behaviour.
3. Adapt the pattern to Digues's own components, `DiguesTypography`, semantic colours (Light and Dark Mode), keyboard /
   VoiceOver accessibility, and Reduced Motion.
4. **Reference only (no license):** `21ar/open-ui` has no open-source license, so take layout, behaviour, timings and
   interaction patterns, and write Digues's own implementation with original assets — do not copy-paste archived snippets
   or brand artwork verbatim.
5. Cite the consulted `21ar/open-ui` section IDs or links in the final summary.

## Shell and tools on this Mac

These cost agents a failed call in most sessions. `scripts/evals/` checks them; run it after editing this section.

- Commands run in zsh, which aborts the **whole** command when an unquoted glob matches nothing. Quote every pattern
  meant for the tool: `grep -rn "x" --include='*.swift' Digues Shared`, or `git grep -n "x" -- '*.swift'`. For a glob
  the shell must expand, use `find Digues -name '*.plist'` unless you know a file matches.
- No `python3` here has Pillow, numpy, pyjwt or cryptography, and ImageMagick is not installed. Don't probe for them;
  `uv` supplies them at once: `uv run -q --with pillow --with numpy python - <<'EOF'` for images, and
  `uv run -q --with pyjwt --with cryptography python` for App Store Connect tokens. Never `pip install`.
- `ffmpeg` has no `drawtext` filter. Extract the frames with it, then draw labels and contact sheets with Pillow.
- A hook blocks recursive `rm` and `find -delete` outside `/tmp`, and the rest of that command with it. It reads the
  command as text, so `"$dir"` is blocked too, even when it points into `/tmp`. Keep scratch files in a folder with a
  literal, unique name (`/tmp/digues-frames-x7/`) and write that path out in `rm`. For folders anywhere else, `build/`
  included, ask Marc instead of looking for another way to delete them.

## Build, lint, test

```sh
# Build (app + tests), no device needed
xcodebuild -project Digues.xcodeproj -scheme Digues -destination 'generic/platform=iOS Simulator' \
  -xcconfig BuildCache.xcconfig -derivedDataPath build/dd build-for-testing -quiet

# Lint: must report nothing
xcrun swift-format lint --recursive Digues DiguesTests Shared

# Format touched files before committing
xcrun swift-format format --in-place <files>

# Tests (Swift Testing, hosted in the app) on a simulator, from the build above
xcodebuild test-without-building -project Digues.xcodeproj -scheme Digues \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/dd

# Strings: after the build, sync the catalog and fail on any untranslated string
python3 scripts/check-strings.py
```

- Every command-line Debug build passes `-xcconfig BuildCache.xcconfig`. It shares compiled output between worktrees and
  derived data folders, so a new checkout doesn't recompile everything. Keep the derived data under the checkout's
  `build/` (elsewhere the cache mostly misses), and don't mix builds with and without the file in one folder: each switch
  recompiles the app. Never pass it to an archive.
- Debug simulator builds leave out the nine `.icon` alternate app icons, so picking one there shows an error. To work on
  app icons, or to run `everyIconChoiceIsInTheBuiltApp` against all of them, add `EXCLUDED_SOURCE_FILE_NAMES=` to the
  `xcodebuild` build command. iPhone and Release builds always include them.
- A change is done when the iOS app builds with no new warnings, lint is empty, the iOS tests pass and `check-strings.py`
  passes. Mac development is frozen: do not build or test `Digues Mac`; `scripts/check-strings.py` reads only `build/dd`
  by default (preserving existing Mac keys) and only checks `build/dd-mac` when passed `--include-mac`.
- (Mac — frozen; only when Marc asks to work on Mac) Known Mac warning until `chatmail-swift` rebuilds its macOS
  slice: `blake3_neon.o` "built for newer 'macOS' version (27.2)". Don't silence it.
- (Mac — frozen; only when Marc asks to work on Mac) Look at the Mac app off screen by running its Debug binary with
  `-DiguesSnapshot -DiguesSnapshotPNG "$png"`.
  Set `png` to an absolute, sandbox-writable path such as `$HOME/Library/Containers/dev.ondori.Digues/Data/tmp/chat.png`.
  Once the content is ready, the app prints its window number and writes the full window at backing scale. It quits after
  four seconds. Add `-DiguesSnapshotSize 2506x1409` for a content size larger than the screen. Add `-DiguesSnapshotInteractive` to keep it running and `kill -USR1 "$pid"` to refresh the PNG after
  each action. Add `-DiguesOfflineDemo` for a profile without a relay. `scripts/mac-qa/qa` uses its own container.
- **Verify iOS UI changes on a simulator with real chats and screenshots before handing off.** Never claim "the simulator
  has no account". Existing booted simulators (check `device_list` / `simctl list`, e.g. `iPhone 17`) already have
  profiles with chats (look for `Documents/invite.txt` in `simctl get_app_container <udid> dev.ondori.Digues data`), and
  if you need a fresh profile or incoming messages, create an account in the app and use `scripts/test-peer/peer`
  (`scripts/test-peer/README.md`: `join-sim <udid>`, `send text`, `send image`, `burst`, etc.). Build the simulator app
  (`build/dd`), install it with `xcrun simctl install <udid> build/dd/Build/Products/Debug-iphonesimulator/Digues.app`,
  then drive and capture it with T3 `device_open` + `agent-device` (`open dev.ondori.Digues --relaunch`, `snapshot -i`,
  `press`, `longpress`, `screenshot --pixel-density 2 <path>`). Always inspect every screenshot yourself and show it
  inline in the final report.
- **Install on Marc's iPhone when finishing iOS work.** After verification passes, build for the physical device
  (`xcodebuild -project Digues.xcodeproj -scheme Digues -destination 'id=00008160-001925163A200036' -xcconfig BuildCache.xcconfig -derivedDataPath build/dd-device -allowProvisioningUpdates build -quiet`)
  and install it on Marc's paired iPhone (`Nokia 3310`, UDID `00008160-001925163A200036`; check with
  `xcrun devicectl list devices` if unavailable) using
  `xcrun devicectl device install app --device 00008160-001925163A200036 build/dd-device/Build/Products/Debug-iphoneos/Digues.app`.
  When changing `ChatScreen.swift`, `ComposerBar.swift`, or another large SwiftUI screen, check the `Debug-iphoneos`
  arm64 object stack frames with `xcrun objdump -d` before installing as a fast local warning sign (keep
  `ChatScreenContent.body` well under 8 KB static and <= ~12 dynamic `mov sp, x*` allocas), noting that dynamic alloca
  sizes depend on runtime metadata. The authoritative check is opening a chat (ideally with a pin and reply draft) in
  Debug on a physical iPhone; never mask Debug stack overflows by installing `-configuration Release`.
  If the phone is unreachable or locked, report it in the final summary instead of skipping silently.
- `HistoryMessageMenuTests.liftingTheMessageKeepsTheEditorFocusedAndRestoresTheHistoryOnDismissal` is flaky in a
  full run (keyboard focus) and passes alone. Don't mistake it for a regression; don't "fix" it by weakening it.
- Style comes from `.swift-format` (4 spaces, 130 columns). Don't reformat unrelated files in a feature change.

## TestFlight

- Every TestFlight upload bumps the patch version (`MARKETING_VERSION`, e.g. 0.5.4 → 0.5.5) and the build number
  (`CURRENT_PROJECT_VERSION`, +1) in one `chore: prepare iOS <version> (<build>) for TestFlight` commit, pushed
  before the archive.
- Before uploading to external testers (especially after a large batch of commits), run the dual-model security,
  concurrency, architecture and dead-code review playbook in `PRE_TESTFLIGHT_REVIEW.md`.
- Product, App Store launch, ASO and post-launch growth notes live in `APP_STORE_GROWTH.md`.
- **App Store screenshots (13 locales, iPhone 6.7" + iPhone Duo):** the full reproducible pipeline lives in
  `scripts/appstore-screenshots/` (`README.md`, `locales.json`, `prepare_locale_db.py`, `mock_transcribe.py`,
  `render_slides.py`, `upload_asc_screenshots.py`), backed by the git-ignored Valls demo seed in
  `build/appstore-screenshots-seed/` and simulators `Digues AppStore shots` (`A60FFC28-34BB-436B-8B0E-A1CC9ECC467B`)
  and `iPhone Duo` (`4F46064C-E460-4D8E-BAF3-4887AD6A14F0`). Always validate `ca` and `en-US` first before running all
  13 locales, and never submit an App Store version for review without Marc's explicit approval.
- **Release notes ("What to Test"):** always write them in English, short, informal and human-sounding (no AI filler,
  no intro sentence, no marketing tone, no bold labels, no emojis, no trailing periods, straight ASCII quotes and
  apostrophes). One brief bullet per change.
- **Never repeat a note.** Before writing, do both:
  1. Read the `en-US` `whatsNew` of the last 3 uploaded builds (`GET /v1/builds?filter[app]=6840887960&sort=-uploadedDate`,
     then `/v1/builds/{id}/betaBuildLocalizations`) and drop anything they already say.
  2. Start the commit range at the `DiguesCommit` in the last uploaded archive's `Info.plist`
     (`build/Digues-<version>-<build>.xcarchive`), **not** at the `prepare iOS` commit: commits made between the bump and
     the archive already shipped. Include only what will be in the next archive, never uncommitted work.
- **Make sure the notes arrive in the TestFlight email:** Apple sends tester emails with an empty "What to Test" if
  distribution or notifications fire before `whatsNew` is saved. Always follow this exact order:
  1. Wait until the uploaded build reaches `processingState == "VALID"` (never set `betaBuildLocalizations` while
     `PROCESSING`).
  2. Set the English notes via `POST`/`PATCH /v1/betaBuildLocalizations` (`locale: "en-US"`, `whatsNew: <notes>`),
     and read `GET /v1/builds/{id}/betaBuildLocalizations` to confirm `en-US` has the non-empty text saved.
  3. Only after `whatsNew` is confirmed saved, add the build to the target `betaGroups`, submit for Beta App Review
     if needed, and trigger notifications (`autoNotifyEnabled: true` / `POST /v1/buildBetaNotifications`).
  4. Note: because `ITSAppUsesNonExemptEncryption = NO` is set in the project, any internal group with "Enable
     automatic distribution" turned on in App Store Connect gets emailed the second processing finishes (before the
     API can attach `whatsNew`), so keep automatic distribution off if internal testers should get the notes by email.

## Code style

- Smallest complete change. Reuse what exists before adding anything (see "Shared pieces" below).
- Comments explain only the why the code can't show, in one line. A known limitation gets
  `// shortcut: <the limit>, <when to upgrade>`.
- `struct`/`enum` by default; a class only for identity or shared mutable state. `let` unless it mutates.
- App target: `internal` access; no `public` on new declarations, no access level on extensions.
- No dead code: delete unused tokens, helpers, state and wrappers instead of keeping them "for later".
- No force unwraps or `try!` on data coming from the core or the network. Build a fallback path instead
  (e.g. the optimistic pending row is optional; the send must go on without it).

## Concurrency (Swift 6)

- UI state and stores are `@MainActor`. Network, HTML parsing, image decoding/encoding, file I/O and log export run
  off the main actor in `@concurrent` functions; only the result is published on the main actor. Prefer `@concurrent`
  helpers over `Task.detached`.
- A checked continuation resumes **exactly once**. Callbacks that may fire more than once (PhotoKit degraded/iCloud
  results, `requestMediaDataWhenReady`) get a once-guard, and the request is cancelled from
  `withTaskCancellationHandler`.
- `try? await Task.sleep(...)` swallows cancellation and runs what follows anyway. Before real work (a search, a
  publish, focusing a field) use `do { try await Task.sleep(for: ...) } catch { return }`. `try?` is fine only in a
  `while !Task.isCancelled` loop, before an explicit cancellation check, or before harmless cleanup.
- After every `await`, before publishing, check that the result still belongs to the current request: task
  cancellation, the current query, the file path, a generation counter. Re-check after the **last** suspension.
- Keep `Task` handles for sequences that can be superseded (transitions, debounces, timeouts) and cancel them.
  Make close/dismiss paths idempotent.
- Bound fan-out: no unstructured `Task {}` per item in a loop; a task group with a small limit (about 4) or one
  sequential task. Batch core operations run in one task and reload once at the end.
- Reloads go through the store's `Coalescer`, including the first load; never race a direct load against it.
- `AVCaptureSession` configure/start/stop on one serial queue. Permission tasks started by a view are cancelled when
  the view is dismantled.
- `nonisolated` for pure static helpers and constants used from layouts, shapes or other nonisolated contexts.

## Profiles and identity

- Message and chat ids are only unique inside one profile. Any cache, singleton or pending route keyed by an id must
  also carry the profile (`accountId`, or a per-profile file path).
- A link or notification that opens a chat carries `accountId` with the chat id; read the active profile **after**
  awaiting validation. Ask before switching profiles except when the user taps an iPhone notification.
- Hosted tests run inside the real app: anything that touches disk (wallpapers, logs, accounts) takes an injected
  directory, and tests pass a fresh temporary one and delete it.

## Data safety and errors

- A failed read is not an empty value. Keep it optional and never write it back.
- Save only the fields the user changed since the last successful read.
- Partial failures keep exactly what's left to retry (e.g. unsent attachments); never resend what succeeded.
- User-facing errors use `error.localizedDescription`, never `String(describing:)`.
- The app keeps no logs. No empty `catch {}`: say in one comment what the user is left with, or use `try?` when nothing is.

## SwiftUI

- **Avoid 1 MB main-thread stack overflow on physical iPhones.** Physical iPhones give the main thread a **1 MB** stack
  (the Simulator gives **8 MB**), so long SwiftUI modifier chains (`ModifiedContent<...>`) pass Simulator tests and crash
  on device (`EXC_BAD_ACCESS` / `KERN_PROTECTION_FAILURE` on the stack guard page, typically faulting in `libswiftCore`
  with `Digues.debug.dylib` frames below it) when opening a chat. Never pile new `.sheet`, `.fullScreenCover`, `.alert`,
  `.onChange`, `.task`, `.overlay`, or `.safeAreaInset` modifiers onto `ChatScreenContent.body`, `chatContent`, or
  `ComposerBar.body`; keep each `View.body` and `ViewModifier.body` to about 10 modifiers max. Extract heavy subviews as
  separate `struct: View` types (so AttributeGraph evaluates each in its own stack frame) and group modifiers into small
  `ViewModifier` structs. Use live-reading closures (e.g. `currentSearch: () -> ChatSearch?`) for values read inside
  event handlers, `.coreEvents` (registered once in `onAppear`), or after an `await`; pass state read while building a
  view or sheet content (e.g. `attachmentCaption: String`) as plain values so SwiftUI tracks dependencies. Constructing
  multiple large `ViewModifier` structs with inline `self`-capturing closures in one `body` copies `self` onto the
  stack once per closure in Debug (`-Onone`); build heavy modifiers in separate helper getters and read
  `@Environment(\.diguesTheme)` inside modifiers instead of passing `DiguesTheme` by value.
- Environment values must keep their identity across body passes. Don't put structs of closures in the environment;
  create a `@MainActor` class once in `@State` (see `ChatActions`).
- `body` must not create objects or mutate state. Create players, stores and caches in `onAppear` / `onChange` /
  `task`, or in the owning model.
- State loaded asynchronously remembers which input it belongs to (file path, query) and ignores completions for an
  older one. A view reused for another file must reload.
- `ForEach` needs stable ids: never `\.offset` or indices over a mutable array.
- `UIViewRepresentable` / `UIViewControllerRepresentable` that change UIKit state (gestures, interactions, bars)
  undo it in `dismantleUIView(Controller)`.
- Resolve dynamic `UIColor`s when the view is in a window and again on trait changes, not in `init`.
- Use current APIs: `@Entry`, `.toolbarVisibility`, `.scrollIndicators`, trailing-closure `.overlay {}` / `.mask {}`,
  `@State private`, `@AppStorage private`.

## iOS UI & UX craft (Apple HIG)

Before building or editing iOS screens, controls, or settings, apply the installed iOS HIG / UI skills (`ios-hig-design`,
`ios-design-guidelines`, `mobile-ios-design`, `apple-design`, `uipolish`) and enforce these rules so interactions feel
genuinely native:

- **Horizontal pill/chip strips always center the selected item.** Any horizontal `ScrollView` of selectable pills,
  themes, or tabs (`ThemeStrip`, etc.) must use `ScrollViewReader` with stable `.id(...)` on each item: tapping an
  edge-clipped item smoothly scrolls it into view (`proxy.scrollTo(id, anchor: .center)`), and `onAppear` positions an
  already-selected off-screen item into view without flicker.
- **Keep `List` section spacing symmetric.** Never sandwich an unrelated control (such as a `System / Light / Dark`
  segmented picker) between a preview and its directly related options. Watch out for
  `.environment(\.defaultMinListRowHeight, ...)` silently inflating compact controls (`Picker(.segmented)`) with extra
  top/bottom padding; put standalone top segmented controls in a `Section` `header:` with `.textCase(nil)` and explicit
  `listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: DiguesMetrics.Settings.sectionSpacing, trailing: 0))` so gaps
  match `DiguesMetrics.Settings.sectionSpacing` to the pixel.
- **Previews must render real chat components.** Never maintain hand-rolled duplicate bubbles or quotes in Settings
  that drift from real chats. Reuse `MessageRow` / `HistoryRow` / `ReplyQuoteView` so previews match real chats 1:1.
- **Order options along a natural visual progression.** Group and sort pickers logically (e.g., adaptive wallpapers:
  `Default`, `Grain`, `Smooth`, `Solid`, `Pure Black`), never in arbitrary insertion order.
- **Verify interactions, not just static screenshots.** When testing a strip, picker, or scroll control on the simulator,
  actually tap edge/off-screen items and confirm they scroll cleanly into view and stay legible in Light and Dark Mode.

## Typography and Dynamic Type

- Text fonts come from `DiguesTypography` tokens, which scale with the system text size and equal the design size
  at the default size. Don't write `.font(.system(size:))` for text.
- Measurement must use the same effective font as rendering (`DiguesTypography.scaled(...)`), including UIKit text
  views and history row sizing. Size caches include the content size category.
- Rows grow at large sizes (minimum = design height). Fixed-geometry chrome (tab bar, nav pills, badges, media
  overlay pills) stays at the default size on purpose.
- At the default text size the UI must stay pixel-identical when you change typography code.

## Shared pieces (use these, don't re-implement)

| Need | Use |
| --- | --- |
| Sizes and spacing | `DiguesMetrics`: `Digues/Design/Metrics.swift`, `Digues/Design/Tokens+*.swift`, `Shared/Design/BubbleMetrics.swift` (no `DiguesMetrics.swift`) |
| Animation timings | `DiguesMotion` (`Shared/Design/Motion.swift`) |
| Key window / top view controller | `UIApplication.shared.activeWindow`, `.topViewController` (`App/SystemTabs.swift`) |
| Core events while a view is visible | `.coreEvents(session.events) { ... }` (`App/CoreEventsModifier.swift`) |
| Press-dim button | `.buttonStyle(.pressDim)` |
| Onboarding primary button | `.buttonStyle(.primary)` |
| Durations "m:ss" / "h:mm:ss" | `BubbleFormat.duration(seconds:)` (Int or Double, never traps) |
| Web links in text | `MessageLinks.webURLs(in:)` / `firstWebURL(in:)` (shared detector) |
| Downsampled image from disk | `UIImage.downsampled(contentsOfFile:maxPixelSize:)` (cached by path, size, mtime) |
| Media thumbnails | `BubbleImageCache` (entries carry their file) |
| "Last seen" text | `PeerStatus.lastSeen` with injected `now`/calendar |
| Background preview theme | `AppearanceStore.previewTheme(_:chat:background:)` |
| Serialized reloads | `Coalescer` |
| Drafts | `ChatStore.saveDraft(_:replyingTo:)`; the composer saves on leave |

## Tests

- Swift Testing (`@Test`, `#expect`, `#require`). Use `@Test(arguments:)` instead of loops inside one test.
- No fixed sleeps or polling: signal with `AsyncStream`/continuations from the fake core (`FakeChatCore` in
  `DiguesTests/FakeChatCore.swift`) and `#require` prerequisites.
- New non-trivial logic gets one focused test; bug fixes get the regression test that would have caught them.
