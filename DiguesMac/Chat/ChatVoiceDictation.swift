import AVFAudio
import Observation

private actor MacDictationInput {
    let url: URL
    private let recorder: AVAudioRecorder

    init() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "Dictation-\(UUID()).wav")
        do {
            recorder = try AVAudioRecorder(
                url: url,
                settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 16_000,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                ])
            try Task.checkCancellation()
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            self.url = url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func elapsed() -> (time: Double, recording: Bool) {
        (recorder.currentTime, recorder.isRecording)
    }

    func stop() -> Double {
        let duration = recorder.currentTime
        recorder.stop()
        return duration
    }
}

@MainActor @Observable
final class ChatVoiceDictation {
    enum Phase: Equatable {
        case idle
        case starting
        case recording
        case transcribing
    }

    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    var error: String?

    private var input: MacDictationInput?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    var isActive: Bool { phase != .idle }

    func start() {
        guard phase == .idle else { return }
        generation += 1
        let token = generation
        error = nil
        elapsed = 0
        phase = .starting
        activeTask = Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, token == generation else { return }
            guard allowed else {
                reset()
                error = String(localized: "Allow microphone access in Settings to use voice dictation.")
                return
            }
            do {
                let recorder = try await Self.openInput()
                guard !Task.isCancelled, token == generation else {
                    _ = await recorder.stop()
                    try? FileManager.default.removeItem(at: recorder.url)
                    return
                }
                input = recorder
                phase = .recording
                while !Task.isCancelled, token == generation {
                    let sample = await recorder.elapsed()
                    guard !Task.isCancelled, token == generation else { return }
                    guard sample.recording else {
                        cancel()
                        return
                    }
                    elapsed = sample.time
                    try? await Task.sleep(for: .milliseconds(50))
                }
            } catch {
                guard !Task.isCancelled, token == generation else { return }
                reset()
                self.error = error.localizedDescription
            }
        }
    }

    func finish(onResult: @escaping @MainActor (String) -> Void) {
        guard phase == .recording, let input else {
            cancel()
            return
        }
        generation += 1
        let token = generation
        activeTask?.cancel()
        self.input = nil
        phase = .transcribing
        let snapshot = TranscriptionSettings.shared.snapshot()
        activeTask = Task {
            let duration = await input.stop()
            let url = input.url
            defer { try? FileManager.default.removeItem(at: url) }
            guard !Task.isCancelled, token == generation else { return }
            guard duration >= 0.25 else {
                reset()
                return
            }
            do {
                let text = try await VoiceTranscripts.transcribeDictation(url, using: snapshot)
                guard !Task.isCancelled, token == generation else { return }
                reset()
                onResult(text)
            } catch {
                guard !Task.isCancelled, token == generation else { return }
                reset()
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() {
        generation += 1
        activeTask?.cancel()
        activeTask = nil
        if let input {
            self.input = nil
            Task {
                _ = await input.stop()
                try? FileManager.default.removeItem(at: input.url)
            }
        }
        reset()
    }

    private func reset() {
        phase = .idle
        elapsed = 0
        activeTask = nil
    }

    @concurrent private static func openInput() async throws -> MacDictationInput {
        try Task.checkCancellation()
        return try MacDictationInput()
    }
}
