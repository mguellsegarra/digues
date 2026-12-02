import AVFAudio
import Observation

@MainActor @Observable
final class VoiceRecording {
    enum Phase { case idle, arming, holding, locked, preview, sending }

    enum Gesture {
        case cancel, lock

        static let cancelDistance: CGFloat = 150
        static let lockDistance: CGFloat = 110

        static func action(distance: CGSize, releaseVelocity: CGPoint? = nil) -> Self? {
            let left = max(0, -distance.width)
            let up = max(0, -distance.height)
            if let velocity = releaseVelocity {
                let flickLeft = max(0, -velocity.x)
                let flickUp = max(0, -velocity.y)
                if max(flickLeft, flickUp) > 400 { return flickUp >= flickLeft ? .lock : .cancel }
                if left > up && left > 100 { return .cancel }
                if up >= left && up > 60 { return .lock }
            } else {
                if left > cancelDistance && left > up { return .cancel }
                if up >= left && up > lockDistance { return .lock }
            }
            return nil
        }
    }

    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var level: CGFloat = 0
    private(set) var slide = CGSize.zero
    private(set) var file: URL?
    private(set) var trim: VoiceRecordingTrim?
    var error: String?

    private var recorder: AVAudioRecorder?
    private var locksOnActivation = false
    private var releaseHint: Gesture?
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private var activationTimeout: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    func press(accessible: Bool = false) {
        guard phase == .idle else { return }
        locksOnActivation = accessible
        phase = .arming
        activation = Task {
            if !accessible {
                do { try await Task.sleep(for: .milliseconds(190)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard allowed else {
                discard()
                error = String(localized: "Allow microphone access in Settings to record a voice message.")
                return
            }
            await start()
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

    private func start() async {
        guard !Task.isCancelled, phase == .arming else { return }
        guard !VoicePlayback.shared.recording else {
            discard()
            error = String(localized: "The microphone is still connecting. Try again in a moment.")
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Voice-\(UUID()).m4a")
        VoicePlayback.shared.beginRecording()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled, phase == .arming else { return }
            discard()
            error = String(localized: "The microphone didn't respond. Check the audio input and try again.")
        }
        activationTimeout = timeout
        defer { timeout.cancel() }
        do {
            let input = try await Self.openInput(at: url)
            if Task.isCancelled {
                input.stop()
                throw CancellationError()
            }
            file = url
            recorder = input
            phase = locksOnActivation ? .locked : .holding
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
                discard()
                self.error = String(localized: "Couldn't start the microphone. Try recording again.")
            }
        }
    }

    func move(_ distance: CGSize) {
        guard phase == .holding || phase == .arming, !locksOnActivation else { return }
        feedback(for: Gesture.action(distance: distance, releaseVelocity: .zero))
        switch Gesture.action(distance: distance) {
        case .cancel:
            discard()
        case .lock:
            lock()
        case nil:
            slide = CGSize(width: min(0, distance.width), height: min(0, distance.height))
        }
    }

    func lift(distance: CGSize, velocity: CGPoint) -> Bool {
        guard phase == .holding || phase == .arming, !locksOnActivation else { return false }
        let action = Gesture.action(distance: distance, releaseVelocity: velocity)
        feedback(for: action)
        switch action {
        case .cancel:
            discard()
        case .lock:
            lock()
        case nil:
            if phase == .holding { return finish() }
            discard()
        }
        return false
    }

    func cancelTouch() {
        guard phase == .arming || phase == .holding, !locksOnActivation else { return }
        switch Gesture.action(distance: slide, releaseVelocity: .zero) {
        case .lock:
            lock()
        case .cancel:
            discard()
        case nil:
            if phase == .holding { finish() } else { discard() }
        }
    }

    private func feedback(for action: Gesture?) {
        guard phase == .holding, releaseHint != action else { return }
        releaseHint = action
        if action != nil { DiguesHaptics.impact(.light) }
    }

    private func lock() {
        slide = .zero
        if phase == .arming {
            locksOnActivation = true
            return
        }
        phase = .locked
    }

    @discardableResult func finish() -> Bool {
        guard let recorder, let file, phase == .holding || phase == .locked else { return false }
        elapsed = recorder.currentTime
        stopInput()
        DiguesHaptics.impact(.medium)
        guard elapsed >= 0.5 else {
            discard()
            DiguesHaptics.error()
            return false
        }
        trim = VoiceRecordingTrim(source: file, duration: elapsed)
        phase = .preview
        return true
    }

    func send(using callback: (URL) async -> Bool) async -> Bool {
        if phase == .locked { finish() }
        guard phase == .preview, let trim else { return false }
        trim.stopPlayback()
        phase = .sending
        let success: Bool
        do {
            let url = try await trim.audioFile()
            try Task.checkCancellation()
            success = abandoned ? false : await callback(url)
        } catch {
            success = false
            if !abandoned, !(error is CancellationError) { self.error = error.localizedDescription }
        }
        phase = .preview
        if success || abandoned {
            discard()
        } else if error == nil, !Task.isCancelled {
            error = String(localized: "Couldn't send the recording. Tap Send to retry.")
        }
        return success
    }

    private var abandoned = false

    func discard() {
        // A pending core send still owns its input until the callback returns.
        if phase == .sending {
            abandoned = true
            trim?.cancelPreparation()
            return
        }
        activation?.cancel()
        activationTimeout?.cancel()
        stopInput()
        trim?.discardExport()
        trim = nil
        if let file {
            try? FileManager.default.removeItem(at: file)
        }
        file = nil
        elapsed = 0
        slide = .zero
        level = 0
        phase = .idle
        abandoned = false
        locksOnActivation = false
        releaseHint = nil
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
