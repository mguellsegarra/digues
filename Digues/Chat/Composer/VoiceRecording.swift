import AVFAudio
import Observation

@MainActor @Observable
final class VoiceRecording {
    enum Phase { case idle, arming, holding, locked, preview, sending }
    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var level: CGFloat = 0
    private(set) var slide = CGSize.zero
    private(set) var file: URL?
    var error: String?

    private var recorder: AVAudioRecorder?
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    func press(accessible: Bool = false) {
        guard phase == .idle else { return }
        guard !VoicePlayback.shared.recording else {
            error = String(localized: "The microphone is still connecting. Try again in a moment.")
            return
        }
        phase = .arming
        activation = Task {
            if !accessible { try? await Task.sleep(for: .milliseconds(190)) }
            guard !Task.isCancelled else { return }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard allowed else {
                phase = .idle
                error = String(localized: "Allow microphone access in Settings to record a voice message.")
                return
            }
            await start(locked: accessible)
        }
    }

    // Core Audio can block while opening a route, particularly a simulator's host input.
    @concurrent private static func openInput(at url: URL) async throws -> sending AVAudioRecorder {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        try Task.checkCancellation()
        let input = try AVAudioRecorder(
            url: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000,
            ])
        input.isMeteringEnabled = true
        try Task.checkCancellation()
        guard input.record() else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path)
        return input
    }

    private func start(locked: Bool) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Voice-\(UUID()).m4a")
        VoicePlayback.shared.beginRecording()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, phase == .arming else { return }
            activation?.cancel()
            phase = .idle
            error = String(localized: "The microphone didn't respond. Check the audio input and try again.")
        }
        defer { timeout.cancel() }
        do {
            let input = try await Self.openInput(at: url)
            if Task.isCancelled {
                input.stop()
                throw CancellationError()
            }
            file = url
            recorder = input
            phase = locked ? .locked : .holding
            DiguesHaptics.impact(.medium)
            clock = Task {
                while !Task.isCancelled {
                    guard input.isRecording else {
                        discard()
                        return
                    }
                    elapsed = input.currentTime
                    input.updateMeters()
                    level = min(1, pow(10, CGFloat(input.averagePower(forChannel: 0)) / 32))
                    try? await Task.sleep(for: .milliseconds(32))
                }
            }
        } catch {
            releaseSession()
            try? FileManager.default.removeItem(at: url)
            if !Task.isCancelled {
                phase = .idle
                self.error = String(localized: "Couldn't start the microphone. Try recording again.")
            }
        }
    }

    func move(_ distance: CGSize) {
        guard phase == .holding else { return }
        if distance.width < -100 {
            discard()
        } else if distance.height < -60 {
            lock()
        } else {
            slide = CGSize(width: min(0, 0.7 * slide.width + 0.3 * distance.width), height: min(0, distance.height))
        }
    }

    func lift(distance: CGSize, velocity: CGPoint) -> Bool {
        if phase == .arming { discard() }
        guard phase == .holding else { return false }
        if distance.width < -100 || velocity.x < -400 {
            discard()
        } else if distance.height < -60 || velocity.y < -400 {
            lock()
        } else {
            return finish()
        }
        return false
    }

    private func lock() {
        phase = .locked
        slide = .zero
        DiguesHaptics.impact(.light)
    }

    @discardableResult func finish() -> Bool {
        guard let recorder, phase == .holding || phase == .locked else { return false }
        elapsed = recorder.currentTime
        stopInput()
        DiguesHaptics.impact(.medium)
        guard elapsed >= 0.5 else {
            discard()
            DiguesHaptics.error()
            return false
        }
        phase = .preview
        return true
    }

    func send(using callback: (URL) async -> Bool) async -> Bool {
        if phase == .locked { finish() }
        guard phase == .preview, let file else { return false }
        if VoicePlayback.shared.url == file { VoicePlayback.shared.stop() }
        phase = .sending
        let success = await callback(file)
        if success || abandoned {
            phase = .preview
            discard()
        } else {
            phase = .preview
            error = String(localized: "Couldn't send the recording. Tap Send to retry.")
        }
        return success
    }

    private var abandoned = false

    func discard() {
        // A pending core send still owns its input until the callback returns.
        if phase == .sending { abandoned = true; return }
        activation?.cancel()
        stopInput()
        if let file {
            if VoicePlayback.shared.url == file { VoicePlayback.shared.stop() }
            try? FileManager.default.removeItem(at: file)
        }
        file = nil
        elapsed = 0
        slide = .zero
        level = 0
        phase = .idle
        abandoned = false
    }

    private func stopInput() {
        clock?.cancel()
        guard let input = recorder else { return }
        input.stop()
        recorder = nil
        releaseSession()
    }

    private func releaseSession() {
        VoicePlayback.shared.endRecording()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
