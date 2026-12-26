import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@Suite(.serialized)
@MainActor
struct ComposerKeyboardRecordingTests {
    @MainActor @Observable
    final class Harness {
        var mode: ComposerMode?
        var keyboardPresented = true
        var panelLift: CGFloat = 0
        let hold = KeyboardHold()
        let recording: VoiceRecording
        let dictation: VoiceDictation
        let mentions: MentionRoster

        init(
            recording: VoiceRecording = VoiceRecording(), dictation: VoiceDictation = VoiceDictation(),
            mentions: MentionRoster = MentionRoster()
        ) {
            self.recording = recording
            self.dictation = dictation
            self.mentions = mentions
        }
    }

    struct ComposerHost: View {
        let harness: Harness
        var body: some View {
            @Bindable var harness = harness
            VStack {
                Spacer()
                ComposerLift(
                    lift: harness.panelLift, hold: harness.hold, setLift: { harness.panelLift = $0 }, pulled: { _ in }
                ) {
                    ComposerBar(
                        mode: $harness.mode,
                        keyboardPresented: harness.keyboardPresented,
                        onSendText: { _, _, _, _ in true },
                        onAttach: { _ in },
                        onSendVoice: { _ in true },
                        panelLift: $harness.panelLift,
                        mentions: harness.mentions,
                        recording: harness.recording,
                        dictation: harness.dictation,
                        onCamera: { _ in }
                    )
                }
            }
        }
    }

    @Test func startingVoiceRecordingKeepsTextViewFirstResponderAndIgnoresFieldTouches() async throws {
        try await KeyWindowTestLock.withLock {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let recording = VoiceRecording(
                requestPermission: { true },
                openRecorder: { _ in
                    VoiceRecording.Input(isRecording: { true }, currentTime: { 1 }, averagePower: { -16 }, stop: {})
                }
            )
            let harness = Harness(recording: recording)
            let host = UIHostingController(rootView: ComposerHost(harness: harness))
            window.rootViewController = host
            let previous = scene.keyWindow
            window.makeKeyAndVisible()
            defer {
                recording.discard()
                window.isHidden = true
                previous?.makeKey()
            }
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()

            let textView = try #require(findSubview(of: ComposerTextView.InputView.self, in: host.view))
            try #require(textView.becomeFirstResponder())
            #expect(textView.isFirstResponder)
            #expect(textView.point(inside: CGPoint(x: 10, y: 10), with: nil))

            let mic = try #require(findSubview(of: MicrophoneTouch.Surface.self, in: host.view))
            #expect(mic.accessibilityActivate())

            for _ in 0..<40 where !textView.inputPaused {
                try await Task.sleep(for: .milliseconds(25))
            }
            try #require(textView.inputPaused)

            #expect(textView.isFirstResponder)
            #expect(!textView.point(inside: CGPoint(x: 10, y: 10), with: nil))
        }
    }

    @Test func tappingDictationToggleStartsDictationAndKeepsKeyboard() async throws {
        try await KeyWindowTestLock.withLock {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let previousEnabled = TranscriptionSettings.shared.dictationEnabled
            TranscriptionSettings.shared.dictationEnabled = true
            defer { TranscriptionSettings.shared.dictationEnabled = previousEnabled }
            let dictation = VoiceDictation(
                requestPermission: { true },
                openRecorder: { url in
                    try Data([0x52, 0x49, 0x46, 0x46]).write(to: url)
                    return VoiceDictation.Input(isRecording: { true }, currentTime: { 1 }, averagePower: { -16 }, stop: {})
                },
                transcriber: { _, _ in
                    try await Task.sleep(for: .seconds(60))
                    return "never"
                }
            )
            let harness = Harness(dictation: dictation)
            let host = UIHostingController(rootView: ComposerHost(harness: harness))
            window.rootViewController = host
            let previous = scene.keyWindow
            window.makeKeyAndVisible()
            defer {
                dictation.cancel()
                window.isHidden = true
                previous?.makeKey()
            }
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()

            let textView = try #require(findSubview(of: ComposerTextView.InputView.self, in: host.view))
            try #require(textView.becomeFirstResponder())
            #expect(textView.isFirstResponder)

            // Dictation toggle appears even when the composer is empty once enabled.
            for _ in 0..<40 where findSubview(of: ComposerDictationToggle.Control.self, in: host.view) == nil {
                try await Task.sleep(for: .milliseconds(25))
            }
            let dictationButton = try #require(findSubview(of: ComposerDictationToggle.Control.self, in: host.view))
            dictationButton.sendActions(for: .touchUpInside)

            for _ in 0..<40
            where dictation.phase != .recording || !textView.inputPaused
                || findSubview(of: ComposerAttachButton.Box.self, in: host.view) != nil
            {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(dictation.phase == .recording)
            #expect(textView.inputPaused)
            #expect(textView.isFirstResponder)
            #expect(findSubview(of: ComposerAttachButton.Box.self, in: host.view) == nil)

            dictation.cancel()
            for _ in 0..<40 where dictation.phase != .idle || textView.inputPaused {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(dictation.phase == .idle)
            #expect(!textView.inputPaused)
        }
    }

    @Test func switchingModesClearsActiveMentionSuggestions() async throws {
        try await KeyWindowTestLock.withLock {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let roster = MentionRoster(members: [
                .init(id: 1, name: "Marc", address: "me@example.org", color: nil, avatarPath: nil),
                .init(id: 2, name: "Minai", address: "minai@example.org", color: nil, avatarPath: nil),
            ])
            let harness = Harness(mentions: roster)
            let host = UIHostingController(rootView: ComposerHost(harness: harness))
            window.rootViewController = host
            let previous = scene.keyWindow
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                previous?.makeKey()
            }
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()

            let textView = try #require(findSubview(of: ComposerTextView.InputView.self, in: host.view))
            try #require(textView.becomeFirstResponder())

            // Typing `@Min` brings up the mention suggestion panel, which registers a composer touch area.
            textView.insertText("@Min")
            for _ in 0..<40 where findTouchAreas(in: host.view).isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(!findTouchAreas(in: host.view).isEmpty)

            // Switching to edit mode dismisses the suggestion panel.
            let edited = try sampleMessage(id: 10, text: "@Minai original text")
            harness.mode = .edit(edited)
            for _ in 0..<40 where !findTouchAreas(in: host.view).isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(findTouchAreas(in: host.view).isEmpty)

            // Moving the caret onto `@Minai` while editing and then quoting another message must not resurface suggestions.
            textView.selectedRange = NSRange(location: 6, length: 0)
            textView.delegate?.textViewDidChangeSelection?(textView)
            let quoted = try sampleMessage(id: 11, text: "Quote me")
            harness.mode = .reply(quoted)
            try await Task.sleep(for: .milliseconds(150))
            #expect(findTouchAreas(in: host.view).isEmpty)
        }
    }

    @Test func inputViewKeepsZeroOffsetWhileGrowingWithinMaxLinesAndScrollsPastCap() {
        let font = ComposerTextView.font(.large)
        let input = ComposerTextView.InputView(
            frame: CGRect(x: 0, y: 0, width: 220, height: ComposerTextView.singleLineHeight(font)))
        input.baseFont = font
        input.font = font
        input.textContainerInset = ComposerTextView.insets
        input.textContainer.lineFragmentPadding = 0

        // Two lines fit within the 12-line cap even while bounds are still one line tall.
        input.attributedText = NSAttributedString(string: "Line one\nLine two", attributes: ComposerTextView.attributes(font))
        input.layoutIfNeeded()
        #expect(input.fitsWithoutScrolling)
        input.setContentOffset(CGPoint(x: 0, y: 21), animated: false)
        #expect(input.contentOffset.y == 0)
        input.scrollRectToVisible(CGRect(x: 0, y: 30, width: 10, height: 20), animated: false)
        #expect(input.contentOffset.y == 0)

        // Past the 12-line cap, the text view must allow programmatic scrolling to reveal the caret.
        let overflowText = (1...16).map { "Line \($0)" }.joined(separator: "\n")
        input.attributedText = NSAttributedString(string: overflowText, attributes: ComposerTextView.attributes(font))
        input.layoutIfNeeded()
        #expect(!input.fitsWithoutScrolling)
        input.setContentOffset(CGPoint(x: 0, y: 40), animated: false)
        #expect(input.contentOffset.y == 40)
    }

    @Test func panelDockConsumesPendingHeightAnimationOnceAndRespectsExpiryAndClear() {
        let dock = ComposerPanelDock()
        #expect(dock.consumeNextHeightAnimation() == nil)
        dock.animateNextHeight(ComposerTextView.heightCurve)
        #expect(dock.consumeNextHeightAnimation() == ComposerTextView.heightCurve)
        #expect(dock.consumeNextHeightAnimation() == nil)

        dock.animateNextHeight(ComposerTextView.heightCurve)
        dock.clearNextHeightAnimation()
        #expect(dock.consumeNextHeightAnimation() == nil)

        dock.animateNextHeight(ComposerTextView.heightCurve, window: -0.01)
        #expect(dock.consumeNextHeightAnimation() == nil)
    }

    @Test func historyInsetCurveUsesRenderServerCoreAnimationOnScrollView() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let scrollView = UIScrollView(frame: window.bounds)
        scrollView.contentSize = CGSize(width: 390, height: 2000)
        window.addSubview(scrollView)
        window.isHidden = false
        defer { window.isHidden = true }

        HistoryInsetCurve.spring(duration: 0.3).animate {
            scrollView.contentOffset.y = -52
        }

        let boundsAnimations = (scrollView.layer.animationKeys() ?? [])
            .compactMap { scrollView.layer.animation(forKey: $0) as? CASpringAnimation }
            .filter { $0.keyPath?.hasPrefix("bounds") == true }
        let animation = try #require(boundsAnimations.first)
        #expect(animation.isAdditive)
    }

    @Test func cancelledDictationDeletesAudioAndIgnoresLateResult() async throws {
        var createdFile: URL?
        let (startedStream, started) = AsyncStream<Void>.makeStream()
        let (resultStream, result) = AsyncStream<String>.makeStream()
        let (finishedStream, finished) = AsyncStream<Void>.makeStream()
        let dictation = VoiceDictation(
            requestPermission: { true },
            openRecorder: fakeDictationRecorder { createdFile = $0 },
            transcriber: { _, _ in
                started.yield()
                started.finish()
                defer {
                    finished.yield()
                    finished.finish()
                }
                for await text in resultStream { return text }
                return ""
            }
        )
        defer { dictation.cancel() }

        dictation.start()
        while dictation.phase == .starting { await Task.yield() }
        try #require(dictation.phase == .recording)
        let audioFile = try #require(createdFile)
        #expect(FileManager.default.fileExists(atPath: audioFile.path))

        var delivered: [(String, VoiceDictation.Destination)] = []
        dictation.finish(.insert) { delivered.append(($0, $1)) }
        for await _ in startedStream {}
        #expect(dictation.phase == .transcribing)

        dictation.cancel()
        #expect(dictation.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: audioFile.path))

        result.yield("late text")
        result.finish()
        for await _ in finishedStream {}
        #expect(delivered.isEmpty)
        #expect(dictation.error == nil)
    }

    @Test func failedDictationKeepsAudioForRetryAndDeletesOnSuccess() async throws {
        enum TestError: LocalizedError {
            case failed
            var errorDescription: String? { "Server unavailable" }
        }
        var createdFile: URL?
        let (attemptStream, attempts) = AsyncStream<Void>.makeStream()
        let (doneStream, done) = AsyncStream<Void>.makeStream()
        let shouldFail = LockedBool(true)
        let dictation = VoiceDictation(
            requestPermission: { true },
            openRecorder: fakeDictationRecorder { createdFile = $0 },
            transcriber: { _, _ in
                attempts.yield()
                if shouldFail.value { throw TestError.failed }
                return "hello"
            }
        )
        defer {
            dictation.cancel()
            dictation.discardFailed()
        }

        dictation.start()
        while dictation.phase == .starting { await Task.yield() }
        try #require(dictation.phase == .recording)
        let audioFile = try #require(createdFile)

        var delivered: [(String, VoiceDictation.Destination)] = []
        dictation.finish(.send) { text, destination in
            delivered.append((text, destination))
            done.yield()
            done.finish()
        }
        var iterator = attemptStream.makeAsyncIterator()
        _ = await iterator.next()
        while dictation.phase == .transcribing { await Task.yield() }

        #expect(dictation.canRetry)
        #expect(dictation.error == "Server unavailable")
        #expect(FileManager.default.fileExists(atPath: audioFile.path))

        shouldFail.value = false
        dictation.retry { text, destination in
            delivered.append((text, destination))
            done.yield()
            done.finish()
        }
        for await _ in doneStream {}
        #expect(delivered.count == 1)
        #expect(delivered.first?.0 == "hello")
        #expect(delivered.first?.1 == .send)
        #expect(!dictation.canRetry)
        #expect(dictation.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: audioFile.path))
    }

    @Test func discardFailedDictationRemovesStoredAudioAndLevels() async throws {
        enum TestError: LocalizedError {
            case failed
            var errorDescription: String? { "Server unavailable" }
        }
        var createdFile: URL?
        let dictation = VoiceDictation(
            requestPermission: { true },
            openRecorder: fakeDictationRecorder { createdFile = $0 },
            transcriber: { _, _ in throw TestError.failed }
        )
        defer {
            dictation.cancel()
            dictation.discardFailed()
        }

        dictation.start()
        while dictation.phase == .starting { await Task.yield() }
        try #require(dictation.phase == .recording)
        let audioFile = try #require(createdFile)

        dictation.finish(.insert) { _, _ in }
        while dictation.phase == .transcribing { await Task.yield() }

        #expect(dictation.canRetry)
        dictation.discardFailed()
        #expect(!dictation.canRetry)
        #expect(dictation.levels.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: audioFile.path))
    }

    private func fakeDictationRecorder(writingFile: @escaping @MainActor (URL) -> Void)
        -> @MainActor (URL) async throws -> VoiceDictation.Input
    {
        { url in
            try Data([0x52, 0x49, 0x46, 0x46]).write(to: url)
            writingFile(url)
            return VoiceDictation.Input(isRecording: { true }, currentTime: { 1.2 }, averagePower: { -14 }, stop: {})
        }
    }

    private func sampleMessage(id: Int, text: String) throws -> ChatMessage {
        let json = """
            {"id":\(id),"chatId":5,"fromId":1,"text":"\(text)","state":26,"timestamp":\(id),
             "sortTimestamp":\(id),"receivedTimestamp":\(id),
             "sender":{"id":1,"displayName":"Marc","address":"me@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    private func findTouchAreas(in view: UIView) -> [CGRect] {
        if let mirror = Mirror(reflecting: view).children.first(where: { $0.label == "touchAreas" }),
            let areas = mirror.value as? [CGRect]
        {
            return areas
        }
        for sub in view.subviews {
            let found = findTouchAreas(in: sub)
            if !found.isEmpty { return found }
        }
        return []
    }

    @Test func composerButtonVisibilityFollowsComposerSettings() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let settings = ComposerSettings.shared
        let saved = (
            stickers: settings.showStickers,
            voice: settings.showVoiceMessage,
            camera: settings.showCamera,
            dictation: settings.showDictation
        )
        defer {
            settings.showStickers = saved.stickers
            settings.showVoiceMessage = saved.voice
            settings.showCamera = saved.camera
            settings.showDictation = saved.dictation
        }

        settings.showStickers = false
        settings.showCamera = true
        settings.showVoiceMessage = false
        settings.showDictation = false

        let harness = Harness()
        let host = UIHostingController(rootView: ComposerHost(harness: harness))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        for _ in 0..<40 where findSubview(of: ComposerStickerToggle.Control.self, in: host.view) != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(findSubview(of: ComposerStickerToggle.Control.self, in: host.view) == nil)
        #expect(findSubview(of: ComposerDictationToggle.Control.self, in: host.view) == nil)
        let cameraFound = findSubviews(of: ComposerRowControl.self, in: host.view).contains {
            $0.accessibilityLabel == String(localized: "Camera")
        }
        #expect(cameraFound)
        // With voice message off, the outer microphone is hidden and non-interactive.
        let mic = try #require(findSubview(of: MicrophoneTouch.Surface.self, in: host.view))
        #expect(!isHitTestable(mic, in: host.view))

        // Enabling stickers and opening the panel, then turning stickers off keeps the keyboard toggle reachable.
        settings.showStickers = true
        for _ in 0..<40 where findSubview(of: ComposerStickerToggle.Control.self, in: host.view) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let stickerButton = try #require(findSubview(of: ComposerStickerToggle.Control.self, in: host.view))
        stickerButton.sendActions(for: .touchUpInside)
        for _ in 0..<40 where !stickerButton.showsKeyboard {
            try await Task.sleep(for: .milliseconds(25))
        }
        // Toggle camera off in the same update so we wait for a real state change instead of a fixed sleep.
        settings.showStickers = false
        settings.showCamera = false
        for _ in 0..<40
        where findSubviews(of: ComposerRowControl.self, in: host.view).contains(where: {
            $0.accessibilityLabel == String(localized: "Camera")
        }) {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(findSubview(of: ComposerStickerToggle.Control.self, in: host.view) != nil)
    }

    @Test func disablingVoiceMessageMidRecordingKeepsMicReachable() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let settings = ComposerSettings.shared
        let savedVoice = settings.showVoiceMessage
        settings.showVoiceMessage = true
        defer { settings.showVoiceMessage = savedVoice }

        let recording = VoiceRecording(
            requestPermission: { true },
            openRecorder: { _ in
                VoiceRecording.Input(isRecording: { true }, currentTime: { 1 }, averagePower: { -16 }, stop: {})
            }
        )
        let harness = Harness(recording: recording)
        let host = UIHostingController(rootView: ComposerHost(harness: harness))
        window.rootViewController = host
        window.isHidden = false
        defer {
            recording.discard()
            window.isHidden = true
        }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        let mic = try #require(findSubview(of: MicrophoneTouch.Surface.self, in: host.view))
        recording.press()
        for _ in 0..<40 where recording.phase != .holding {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(recording.phase == .holding)

        // Disable both voice and stickers in the same update so we wait for an observable SwiftUI pass.
        let savedStickers = settings.showStickers
        defer { settings.showStickers = savedStickers }
        settings.showStickers = true
        for _ in 0..<40 where findSubview(of: ComposerStickerToggle.Control.self, in: host.view) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        settings.showVoiceMessage = false
        settings.showStickers = false
        for _ in 0..<40 where findSubview(of: ComposerStickerToggle.Control.self, in: host.view) != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        // Recording stays active and the microphone surface remains hittable while not idle.
        #expect(recording.phase == .holding)
        #expect(isHitTestable(mic, in: host.view))
    }

    private func isHitTestable(_ view: UIView, in root: UIView) -> Bool {
        let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: root)
        guard let hit = root.hitTest(center, with: nil) else { return false }
        return hit === view || hit.isDescendant(of: view)
    }

    private func findSubviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        var result: [T] = []
        if let match = view as? T { result.append(match) }
        for sub in view.subviews { result.append(contentsOf: findSubviews(of: type, in: sub)) }
        return result
    }

    private func findSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let found = findSubview(of: type, in: sub) { return found }
        }
        return nil
    }
}

private final class LockedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool
    init(_ initial: Bool) { storage = initial }
    var value: Bool {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}
