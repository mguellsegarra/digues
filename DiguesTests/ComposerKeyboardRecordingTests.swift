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

        init(recording: VoiceRecording = VoiceRecording(), dictation: VoiceDictation = VoiceDictation()) {
            self.recording = recording
            self.dictation = dictation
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

    private func findSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let found = findSubview(of: type, in: sub) { return found }
        }
        return nil
    }
}
