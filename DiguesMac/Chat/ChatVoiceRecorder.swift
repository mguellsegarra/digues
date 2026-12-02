import AVFAudio
import Observation

@MainActor @Observable
final class ChatVoiceRecorder {
    typealias Recording = (AVAudioRecorder, OutgoingAttachment)
    enum Phase { case idle, requesting, recording }
    private(set) var phase = Phase.idle
    private(set) var seconds = 0
    var error: String?
    private var recorder: AVAudioRecorder?
    private var ticket: UUID?
    private var file: OutgoingAttachment?
    @ObservationIgnored private var work: Task<Void, Never>?
    private let openInput: @Sendable () async throws -> sending Recording?

    init(openInput: @escaping @Sendable () async throws -> sending Recording? = ChatVoiceRecorder.open) {
        self.openInput = openInput
    }

    func start(onInterruption: @escaping (OutgoingAttachment) -> Void) {
        guard phase == .idle else { return }
        let id = UUID()
        ticket = id
        phase = .requesting
        error = nil
        work = Task {
            do {
                guard let (input, recording) = try await openInput() else {
                    guard !Task.isCancelled, ticket == id else { return }
                    phase = .idle
                    error = String(localized: "Allow microphone access in Settings to record a voice message.")
                    return
                }
                guard !Task.isCancelled, ticket == id else {
                    input.stop()
                    await ChatAttachmentSource.discard([recording])
                    return
                }
                recorder = input
                file = recording
                phase = .recording
                while !Task.isCancelled, ticket == id, input.isRecording {
                    seconds = Int(input.currentTime)
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                }
                if ticket == id, let recording = finish() { onInterruption(recording) }
            } catch {
                guard !Task.isCancelled, ticket == id else { return }
                phase = .idle
                self.error = error.localizedDescription
            }
        }
    }

    @concurrent private static func open() async throws -> sending Recording? {
        guard await AVAudioApplication.requestRecordPermission() else { return nil }
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appending(path: "Voice.m4a")
        do {
            let recorder = try AVAudioRecorder(
                url: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 48000,
                ])
            try Task.checkCancellation()
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            return (recorder, OutgoingAttachment(url: url, viewtype: "Voice", filename: url.lastPathComponent))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func finish() -> OutgoingAttachment? {
        let result = file
        file = nil
        discard()
        return result
    }

    func discard() {
        ticket = nil
        work?.cancel()
        recorder?.stop()
        recorder = nil
        if let file { Task { await ChatAttachmentSource.discard([file]) } }
        file = nil
        seconds = 0
        phase = .idle
    }
}
