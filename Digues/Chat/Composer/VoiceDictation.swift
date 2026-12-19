import AVFAudio
import Observation
import SwiftUI

/// Short-form audio recorder for composer dictation (iOS). Records 16 kHz mono WAV and hands the file to
/// `VoiceTranscripts.transcribeDictation`, removing the temporary file once transcription finishes or cancels.
@MainActor @Observable
final class VoiceDictation {
    enum Phase: Equatable {
        case idle
        case starting
        case recording
        case transcribing
    }

    /// Where the transcription goes: into the field for editing, or straight out as a message.
    enum Destination: Equatable {
        case insert
        case send
    }

    struct Input {
        let isRecording: () -> Bool
        let currentTime: () -> TimeInterval
        let averagePower: () -> Float
        let stop: () -> Void
    }

    typealias Transcriber = @Sendable (URL, TranscriptionSettings.Snapshot) async throws -> String

    private(set) var phase = Phase.idle
    private(set) var destination = Destination.insert
    private(set) var elapsed = 0.0
    private(set) var levels: [CGFloat] = []
    var error: String?

    private var recorder: Input?
    private var file: URL?
    /// The recording currently being transcribed, kept so `cancel()` removes it immediately.
    private var activeAudio: URL?
    /// The recording whose transcription failed, kept so it can be tried again.
    private var failedAudio: URL?
    var canRetry: Bool { failedAudio != nil }
    @ObservationIgnored private let requestPermission: @Sendable () async -> Bool
    @ObservationIgnored private let openRecorder: @MainActor (URL) async throws -> Input
    @ObservationIgnored private let transcriber: Transcriber
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    init(
        requestPermission: @escaping @Sendable () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
        openRecorder: @escaping @MainActor (URL) async throws -> Input = VoiceDictation.liveInput,
        transcriber: @escaping Transcriber = { try await VoiceTranscripts.transcribeDictation($0, using: $1) }
    ) {
        self.requestPermission = requestPermission
        self.openRecorder = openRecorder
        self.transcriber = transcriber
    }

    func start() {
        guard phase == .idle else { return }
        discardFailed()
        generation += 1
        let token = generation
        error = nil
        destination = .insert
        elapsed = 0
        levels = []
        phase = .starting
        let requestPermission = self.requestPermission
        activeTask = Task {
            let allowed = await requestPermission()
            guard !Task.isCancelled, token == generation else { return }
            guard allowed else {
                reset()
                error = String(localized: "Allow microphone access in Settings to use voice dictation.")
                return
            }
            guard !VoicePlayback.shared.recording else {
                reset()
                error = String(localized: "The microphone is still connecting. Try again in a moment.")
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Dictation-\(UUID()).wav")
            VoicePlayback.shared.beginRecording()
            do {
                let input = try await openRecorder(url)
                guard !Task.isCancelled, token == generation else {
                    input.stop()
                    releaseSession()
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                file = url
                recorder = input
                phase = .recording
                DiguesHaptics.impact(.medium)
                clock = Task {
                    while !Task.isCancelled, token == generation {
                        guard input.isRecording() else {
                            cancel()
                            return
                        }
                        elapsed = input.currentTime()
                        let normalized = min(1, max(0.08, pow(10, CGFloat(input.averagePower()) / 32)))
                        levels.append(normalized)
                        if levels.count > 300 { levels.removeFirst(levels.count - 300) }
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                }
            } catch {
                releaseSession()
                try? FileManager.default.removeItem(at: url)
                if !Task.isCancelled, token == generation {
                    reset()
                    self.error = String(localized: "Couldn't start the microphone. Try again.")
                }
            }
        }
    }

    func finish(_ destination: Destination, onResult: @escaping @MainActor (String, Destination) -> Void) {
        // A second tap before the buttons disable must not cancel the transcription it started.
        if phase == .transcribing { return }
        guard phase == .recording, let recorder, let file else {
            cancel()
            return
        }
        elapsed = recorder.currentTime()
        stopInput()
        self.file = nil
        guard elapsed >= 0.25 else {
            try? FileManager.default.removeItem(at: file)
            reset()
            DiguesHaptics.error()
            return
        }
        DiguesHaptics.impact(.light)
        self.destination = destination
        transcribe(file, onResult: onResult)
    }

    /// A tap on ✓ while a send is transcribing puts the text in the field instead.
    func insertInstead() {
        if phase == .transcribing { destination = .insert }
    }

    func retry(onResult: @escaping @MainActor (String, Destination) -> Void) {
        guard phase == .idle, let audio = failedAudio else { return }
        failedAudio = nil
        error = nil
        transcribe(audio, onResult: onResult)
    }

    func discardFailed() {
        guard let failedAudio else { return }
        try? FileManager.default.removeItem(at: failedAudio)
        self.failedAudio = nil
        if phase == .idle {
            levels = []
            elapsed = 0
        }
    }

    /// Deletes the recording once it is transcribed; a failure keeps it for `retry` and sends nothing.
    private func transcribe(_ audio: URL, onResult: @escaping @MainActor (String, Destination) -> Void) {
        activeTask?.cancel()
        if let activeAudio {
            try? FileManager.default.removeItem(at: activeAudio)
            self.activeAudio = nil
        }
        generation += 1
        let token = generation
        activeAudio = audio
        phase = .transcribing
        let snapshot = TranscriptionSettings.shared.snapshot()
        let transcriber = self.transcriber
        activeTask = Task {
            do {
                let text = try await transcriber(audio, snapshot)
                try? FileManager.default.removeItem(at: audio)
                guard !Task.isCancelled, token == generation else { return }
                let destination = destination
                reset()
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.error = String(localized: "Couldn't recognize any speech. Try again.")
                } else {
                    onResult(text, destination)
                }
            } catch {
                guard !Task.isCancelled, token == generation else {
                    try? FileManager.default.removeItem(at: audio)
                    return
                }
                // A retry shows the same length and waveform.
                let (kept, length) = (levels, elapsed)
                reset()
                (levels, elapsed) = (kept, length)
                failedAudio = audio
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() {
        generation += 1
        activeTask?.cancel()
        activeTask = nil
        stopInput()
        if let file {
            try? FileManager.default.removeItem(at: file)
            self.file = nil
        }
        if let activeAudio {
            try? FileManager.default.removeItem(at: activeAudio)
            self.activeAudio = nil
        }
        reset()
    }

    private func reset() {
        phase = .idle
        elapsed = 0
        levels = []
        activeAudio = nil
        activeTask = nil
        clock?.cancel()
        clock = nil
    }

    private func stopInput() {
        clock?.cancel()
        clock = nil
        if let recorder {
            recorder.stop()
            self.recorder = nil
            releaseSession()
        }
    }

    private func releaseSession() {
        VoicePlayback.shared.endRecording()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    @concurrent private static func openInput(at url: URL) async throws -> sending AVAudioRecorder {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        try Task.checkCancellation()
        let input = try AVAudioRecorder(
            url: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
        input.isMeteringEnabled = true
        try Task.checkCancellation()
        guard input.record() else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path)
        return input
    }

    private static func liveInput(at url: URL) async throws -> Input {
        let input = try await Self.openInput(at: url)
        return Input(
            isRecording: { input.isRecording },
            currentTime: { input.currentTime },
            averagePower: {
                input.updateMeters()
                return input.averagePower(forChannel: 0)
            },
            stop: { input.stop() }
        )
    }
}

/// The dictation bar inside the composer card: cancel, the live waveform, the length and ✓ (insert into the field).
/// Send sits outside the card, in the microphone's slot (`DictationSendButton`).
struct DictationPanel: View {
    let dictation: VoiceDictation
    let onCancel: () -> Void
    let onInsert: () -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    private var transcribing: Bool { dictation.phase == .transcribing }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(theme.composer.inputText)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressDim)
            .accessibilityLabel("Cancel dictation")
            waveform
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .padding(.leading, 4)
                .accessibilityElement()
                .accessibilityLabel(transcribing ? "Transcribing…" : "Starting…")
                .accessibilityHidden(dictation.phase == .recording)
            Text(BubbleFormat.duration(seconds: dictation.elapsed))
                .font(DiguesFont(size: 13, monospacedDigit: true))
                .foregroundStyle(theme.composer.placeholderText)
                .fixedSize()
                .padding(.horizontal, 8)
            Button {
                if transcribing { dictation.insertInstead() } else { onInsert() }
            } label: {
                ZStack {
                    if transcribing && dictation.destination == .insert {
                        ProgressView().controlSize(.small).tint(theme.accent)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(theme.accent)
                    }
                }
                .frame(width: 34, height: 34)
                .background(theme.accent.opacity(0.14), in: Circle())
                .padding(3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressDim)
            .disabled(dictation.phase == .starting || (transcribing && dictation.destination == .insert))
            .opacity(dictation.phase == .starting ? 0.4 : 1)
            .accessibilityLabel(
                !transcribing
                    ? "Insert dictated text"
                    : dictation.destination == .send ? "Insert instead of sending" : "Transcribing…")
        }
        .frame(minHeight: 40)
    }

    @ViewBuilder
    private var waveform: some View {
        if transcribing && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                DictationWaveform(
                    levels: dictation.levels, color: theme.composer.inputText,
                    accent: theme.accent, shimmerPhase: CGFloat(cycle * 1.4 - 0.2))
            }
        } else {
            DictationWaveform(levels: dictation.levels, color: theme.composer.inputText)
                .opacity(transcribing ? 0.45 : 1)
        }
    }
}

/// Sends the dictation as soon as it is transcribed; it takes the microphone's place beside the card.
struct DictationSendButton: View {
    let dictation: VoiceDictation
    let onSend: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let sending = dictation.phase == .transcribing && dictation.destination == .send
        Button(action: onSend) {
            ZStack {
                if sending {
                    ProgressView().controlSize(.small).tint(theme.composer.sendButtonIcon)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.composer.sendButtonIcon)
                }
            }
            .frame(width: 40, height: 40)
            .background(theme.composer.sendButtonBackground, in: Circle())
        }
        .buttonStyle(.pressDim)
        .disabled(dictation.phase != .recording)
        .opacity(dictation.phase == .recording || sending ? 1 : 0.4)
        .accessibilityLabel(sending ? "Sending dictated message" : "Send dictated message")
    }
}

/// Fills the whole width from the first frame: slots without a sample yet are resting dots, newest audio on the right.
struct DictationWaveform: View {
    let levels: [CGFloat]
    let color: Color
    var accent: Color? = nil
    /// Sweeps a soft accent highlight across the bars from 0 to 1 while transcribing.
    var shimmerPhase: CGFloat? = nil

    nonisolated static let barWidth: CGFloat = 2
    nonisolated static let pitch: CGFloat = 4.5

    /// One entry per bar that fits `width`, the newest sample last; `nil` is a slot no sample has reached yet.
    nonisolated static func slots(_ levels: [CGFloat], width: CGFloat) -> [CGFloat?] {
        let count = max(1, Int((width + pitch - barWidth) / pitch))
        let samples = levels.suffix(count)
        return Array(repeating: nil, count: count - samples.count) + samples.map { $0 }
    }

    var body: some View {
        Canvas { context, size in
            let slots = Self.slots(levels, width: size.width)
            let leading = (size.width - (CGFloat(slots.count - 1) * Self.pitch + Self.barWidth)) / 2
            let span = max(1, slots.count - 1)
            for (slot, value) in slots.enumerated() {
                let height = value.map { max(3, (size.height - 2) * $0) } ?? 3
                let rect = CGRect(
                    x: leading + CGFloat(slot) * Self.pitch, y: (size.height - height) / 2, width: Self.barWidth,
                    height: height)
                let baseOpacity = value.map { 0.35 + 0.55 * $0 } ?? 0.2
                let bar = Path(roundedRect: rect, cornerRadius: Self.barWidth / 2)
                if let accent, let phase = shimmerPhase {
                    let position = CGFloat(slot) / CGFloat(span)
                    let focus = max(0, 1 - abs(position - phase) * 3.2)
                    context.fill(bar, with: .color(color.opacity(baseOpacity * (0.45 + 0.3 * focus))))
                    if focus > 0 {
                        context.fill(bar, with: .color(accent.opacity(0.85 * focus)))
                    }
                } else {
                    context.fill(bar, with: .color(color.opacity(baseOpacity)))
                }
            }
        }
    }
}
