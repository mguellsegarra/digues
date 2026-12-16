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
                        dictation: harness.dictation
                    )
                }
            }
        }
    }

    @Test func startingVoiceRecordingKeepsTextViewFirstResponderAndIgnoresFieldTouches() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let recording = VoiceRecording(
            requestPermission: { true },
            openRecorder: { _, _ in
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

    @Test func transcribingShowsLeadingCancelButtonKeepsKeyboardAndCancelsDictation() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let dictation = VoiceDictation { _, _ in
            try await Task.sleep(for: .seconds(60))
            return "never"
        }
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
        #expect(findSubview(of: ComposerCancelButton.Box.self, in: host.view) == nil)

        let tempAudio = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-test-\(UUID()).wav")
        try Data().write(to: tempAudio)
        defer { try? FileManager.default.removeItem(at: tempAudio) }

        dictation.transcribe(tempAudio, levels: [0.2, 0.5, 0.85, 0.6, 0.9, 0.4, 0.7, 0.3]) { _ in }
        for _ in 0..<40
        where findSubview(of: ComposerCancelButton.Box.self, in: host.view) == nil
            || findSubview(of: ComposerAttachButton.Box.self, in: host.view) != nil
        {
            try await Task.sleep(for: .milliseconds(25))
        }

        let cancelBox = try #require(findSubview(of: ComposerCancelButton.Box.self, in: host.view))
        #expect(findSubview(of: ComposerAttachButton.Box.self, in: host.view) == nil)
        #expect(textView.isFirstResponder)

        cancelBox.control.sendActions(for: .touchUpInside)
        for _ in 0..<40 where dictation.phase != .idle {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(dictation.phase == .idle)
    }

    @Test func switchingModesClearsActiveMentionSuggestions() async throws {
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

    private func findSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let found = findSubview(of: type, in: sub) { return found }
        }
        return nil
    }
}
