import Observation
import SwiftUI

/// Transcribes a recorded dictation WAV file through `VoiceTranscripts.transcribeDictation`, keeping failed audio
/// for retry and removing the temporary file once transcription finishes or cancels.
@MainActor @Observable
final class VoiceDictation {
    enum Phase: Equatable {
        case idle
        case transcribing
    }

    typealias Transcriber = @Sendable (URL, TranscriptionSettings.Snapshot) async throws -> String

    private(set) var phase = Phase.idle
    private(set) var levels: [CGFloat] = []
    var error: String?

    /// The recording currently being transcribed, kept so `cancel()` removes it immediately.
    private var activeAudio: URL?
    /// The recording whose transcription failed, kept so it can be tried again.
    private var failedAudio: URL?
    var canRetry: Bool { failedAudio != nil }
    @ObservationIgnored private let transcriber: Transcriber
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    init(transcriber: @escaping Transcriber = { try await VoiceTranscripts.transcribeDictation($0, using: $1) }) {
        self.transcriber = transcriber
    }

    func transcribe(_ audio: URL, levels: [CGFloat], onResult: @escaping @MainActor (String) -> Void) {
        discardFailed()
        error = nil
        self.levels = levels
        runTranscription(audio, onResult: onResult)
    }

    func retry(onResult: @escaping @MainActor (String) -> Void) {
        guard phase == .idle, let audio = failedAudio else { return }
        failedAudio = nil
        error = nil
        runTranscription(audio, onResult: onResult)
    }

    func discardFailed() {
        guard let failedAudio else { return }
        try? FileManager.default.removeItem(at: failedAudio)
        self.failedAudio = nil
        if phase == .idle { levels = [] }
    }

    func cancel() {
        generation += 1
        activeTask?.cancel()
        activeTask = nil
        if let activeAudio {
            try? FileManager.default.removeItem(at: activeAudio)
            self.activeAudio = nil
        }
        reset()
    }

    /// Deletes the recording once it is transcribed; a failure keeps it for `retry`.
    private func runTranscription(_ audio: URL, onResult: @escaping @MainActor (String) -> Void) {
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
                reset()
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.error = String(localized: "Couldn't recognize any speech. Try again.")
                } else {
                    onResult(text)
                }
            } catch {
                guard !Task.isCancelled, token == generation else {
                    try? FileManager.default.removeItem(at: audio)
                    return
                }
                // A retry shows the same frozen waveform.
                let kept = levels
                reset()
                levels = kept
                failedAudio = audio
                self.error = error.localizedDescription
            }
        }
    }

    private func reset() {
        phase = .idle
        levels = []
        activeAudio = nil
        activeTask = nil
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
