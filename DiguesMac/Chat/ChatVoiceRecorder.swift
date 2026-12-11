import AVFAudio
import Observation

protocol ChatRecordingInput: Actor {
    var file: OutgoingAttachment { get }
    func meter() -> (elapsed: Double, level: Double, recording: Bool)
    func stop() -> Double
}

/// Each recording owns its recorder, including when a cancelled microphone request returns late.
private actor MacMicrophone: ChatRecordingInput {
    let file: OutgoingAttachment
    private let recorder: AVAudioRecorder

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appending(path: "Voice.m4a")
        do {
            recorder = try AVAudioRecorder(
                url: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 48000,
                ])
            recorder.isMeteringEnabled = true
            try Task.checkCancellation()
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            file = OutgoingAttachment(url: url, viewtype: "Voice", filename: url.lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func meter() -> (elapsed: Double, level: Double, recording: Bool) {
        recorder.updateMeters()
        return (recorder.currentTime, min(1, pow(10, Double(recorder.averagePower(forChannel: 0)) / 32)), recorder.isRecording)
    }

    func stop() -> Double {
        let duration = recorder.currentTime
        recorder.stop()
        if duration == 0, let audio = try? AVAudioFile(forReading: file.url), audio.processingFormat.sampleRate > 0 {
            return Double(audio.length) / audio.processingFormat.sampleRate
        }
        return duration
    }
}

@MainActor @Observable
final class ChatVoiceRecorder {
    enum Phase { case idle, arming, requesting, holding, locked, finishing, preview, sending }
    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var level = 0.0
    private(set) var trim: VoiceRecordingTrim?
    private(set) var envelope: VoiceEnvelope?
    var error: String?
    var onSend: ((OutgoingAttachment) -> Bool)?
    let player = ChatVoicePlayer()
    private var locksOnActivation = false
    private var input: (any ChatRecordingInput)?
    private var file: OutgoingAttachment?
    @ObservationIgnored private var openingTimeout: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var playback: Task<Void, Never>?
    private let authorize: @Sendable () async -> Bool
    private let openInput: @Sendable () async throws -> any ChatRecordingInput

    init(
        authorize: @escaping @Sendable () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
        openInput: @escaping @Sendable () async throws -> any ChatRecordingInput = ChatVoiceRecorder.open
    ) {
        self.authorize = authorize
        self.openInput = openInput
    }

    @concurrent private static func open() async throws -> any ChatRecordingInput {
        try Task.checkCancellation()
        return try MacMicrophone()
    }

    var showsPanel: Bool { phase != .idle && phase != .arming }
    private var acceptsDrag: Bool { (phase == .arming || phase == .requesting || phase == .holding) && !locksOnActivation }

    func start(locked: Bool = false) {
        guard phase == .idle else { return }
        locksOnActivation = locked
        error = nil
        phase = locked ? .requesting : .arming
        work = Task {
            do {
                if !locked { try await Task.sleep(for: .milliseconds(190)) }
                try Task.checkCancellation()
                phase = .requesting
                guard await authorize() else {
                    guard !Task.isCancelled else { return }
                    discard()
                    error = String(localized: "Allow microphone access in Settings to record a voice message.")
                    return
                }
                try Task.checkCancellation()
                let timeout = Task {
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    guard !Task.isCancelled, phase == .requesting else { return }
                    discard()
                    error = String(localized: "The microphone didn't respond. Check the audio input and try again.")
                }
                openingTimeout = timeout
                defer { timeout.cancel() }
                let input = try await openInput()
                timeout.cancel()
                let file = await input.file
                guard !Task.isCancelled else {
                    _ = await input.stop()
                    await ChatAttachmentSource.discard([file])
                    return
                }
                self.input = input
                self.file = file
                phase = locksOnActivation ? .locked : .holding
                while !Task.isCancelled {
                    let sample = await input.meter()
                    try Task.checkCancellation()
                    guard sample.recording else { finish(send: false); return }
                    elapsed = sample.elapsed
                    level = sample.level
                    try await Task.sleep(for: .milliseconds(32))
                }
            } catch {
                guard !Task.isCancelled else { return }
                discard()
                self.error = error.localizedDescription
            }
        }
    }

    func cancelHold() {
        if acceptsDrag { discard() }
    }

    func lock() {
        if phase == .arming || phase == .requesting { locksOnActivation = true }
        if phase == .holding { phase = .locked }
    }

    func drag(_ distance: CGSize, releaseVelocity: CGPoint? = nil) {
        guard acceptsDrag else { return }
        switch VoiceRecordingGesture.action(distance: distance, releaseVelocity: releaseVelocity) {
        case .cancel: discard()
        case .lock: lock()
        case nil:
            if releaseVelocity != nil {
                if phase == .holding { finish(send: true) } else { discard() }
            }
        }
    }

    func finish(send: Bool) {
        guard phase == .holding || phase == .locked, let input, let file else { return }
        phase = .finishing
        work?.cancel()
        work = Task {
            let duration = max(elapsed, await input.stop())
            guard !Task.isCancelled else { return }
            self.input = nil
            guard duration.isFinite, duration >= 0.5 else { discard(); return }
            elapsed = duration
            let trim = makeTrim(file.url, duration: duration)
            if !send {
                let wave = try? await VoiceWaveforms.shared.envelope(file.url)
                guard !Task.isCancelled else { return }
                envelope = wave
            }
            self.trim = trim
            phase = .preview
            if send { submit() }
        }
    }

    private func makeTrim(_ source: URL, duration: Double) -> VoiceRecordingTrim {
        VoiceRecordingTrim(source: source, duration: duration) { [player] url in
            if player.path == url.path { player.stop() }
        }
    }

    /// A finished recording and its trim selection, owned by the chat's composition while another chat is open.
    struct Recording {
        let file: OutgoingAttachment
        let duration: Double
        let selection: ClosedRange<Double>
        let envelope: VoiceEnvelope?
    }

    /// Hands over the previewed recording instead of deleting it; nil when there is none.
    func detachPreview() -> Recording? {
        guard phase == .preview, let file, let trim else { return nil }
        let recording = Recording(file: file, duration: trim.duration, selection: trim.selection, envelope: envelope)
        self.file = nil
        discard()
        return recording
    }

    func restore(_ recording: Recording) {
        guard phase == .idle else {
            Task { await ChatAttachmentSource.discard([recording.file]) }
            return
        }
        let trim = makeTrim(recording.file.url, duration: recording.duration)
        trim.move(.start, to: recording.selection.lowerBound)
        trim.move(.end, to: recording.selection.upperBound)
        file = recording.file
        self.trim = trim
        envelope = recording.envelope
        elapsed = recording.duration
        phase = .preview
    }

    func move(_ edge: VoiceRecordingTrim.Edge, to seconds: Double) {
        guard phase == .preview else { return }
        playback?.cancel()
        trim?.move(edge, to: seconds)
    }

    func play() {
        guard phase == .preview, let trim else { return }
        playback?.cancel()
        playback = Task {
            do {
                let url = try await trim.audioFile()
                guard !Task.isCancelled, self.trim === trim, phase == .preview, trim.playbackFile == url else { return }
                player.toggle(url.path)
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    func submit() {
        guard phase == .preview, let trim, let file else { return }
        playback?.cancel()
        player.stop()
        phase = .sending
        work = Task {
            do {
                let url = try await trim.audioFile()
                guard !Task.isCancelled, self.trim === trim else { return }
                let attachment = url == file.url ? file : OutgoingAttachment(url: url, viewtype: "Voice", filename: file.filename)
                guard onSend?(attachment) == true else { throw CocoaError(.fileWriteUnknown) }
                // The composition now owns the directory, including the original and the selected audio.
                self.file = nil
                self.trim = nil
                discard()
            } catch {
                guard !Task.isCancelled else { return }
                phase = .preview
                self.error = error.localizedDescription
            }
        }
    }

    func discard() {
        openingTimeout?.cancel()
        work?.cancel()
        playback?.cancel()
        player.stop()
        trim?.discardExport()
        let input = input, file = file
        self.input = nil
        self.file = nil
        if let file {
            Task {
                _ = await input?.stop()
                await ChatAttachmentSource.discard([file])
            }
        }
        trim = nil
        envelope = nil
        elapsed = 0
        level = 0
        phase = .idle
        locksOnActivation = false
    }
}
