import AVFAudio
import Observation
import SwiftUI

/// Short-form audio recorder for composer dictation (iOS). Records 16 kHz mono WAV and hands the file to
/// `VoiceTranscripts.transcribe(_:)`, removing the temporary file once transcription finishes or cancels.
@MainActor @Observable
final class VoiceDictation {
    enum Phase: Equatable {
        case idle
        case starting
        case recording
        case transcribing
    }

    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var levels: [CGFloat] = []
    var error: String?

    private var recorder: AVAudioRecorder?
    private var file: URL?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    func start() {
        guard phase == .idle else { return }
        generation += 1
        let token = generation
        error = nil
        elapsed = 0
        levels = []
        phase = .starting
        activeTask = Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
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
                let input = try await Self.openInput(at: url)
                guard !Task.isCancelled, token == generation else {
                    input.stop()
                    releaseSession()
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                file = url
                recorder = input
                phase = .recording
                DiguesHaptics.impact(.light)
                clock = Task {
                    while !Task.isCancelled, token == generation {
                        guard input.isRecording else {
                            cancel()
                            return
                        }
                        elapsed = input.currentTime
                        input.updateMeters()
                        let normalized = min(1, max(0.08, pow(10, CGFloat(input.averagePower(forChannel: 0)) / 32)))
                        levels.append(normalized)
                        if levels.count > 24 { levels.removeFirst(levels.count - 24) }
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

    func finish(onResult: @escaping @MainActor (String) -> Void) {
        guard phase == .recording, let recorder, let file else {
            cancel()
            return
        }
        generation += 1
        let token = generation
        elapsed = recorder.currentTime
        stopInput()
        DiguesHaptics.impact(.light)
        let audioURL = file
        self.file = nil
        guard elapsed >= 0.25 else {
            try? FileManager.default.removeItem(at: audioURL)
            reset()
            return
        }
        phase = .transcribing
        let snapshot = TranscriptionSettings.shared.snapshot()
        activeTask = Task {
            defer { try? FileManager.default.removeItem(at: audioURL) }
            do {
                let text = try await VoiceTranscripts.transcribe(audioURL, using: snapshot)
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
        stopInput()
        if let file {
            try? FileManager.default.removeItem(at: file)
            self.file = nil
        }
        reset()
    }

    private func reset() {
        phase = .idle
        elapsed = 0
        levels = []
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
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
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
}

struct DictationPanel: View {
    let dictation: VoiceDictation
    let onFinish: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            if dictation.phase == .transcribing || dictation.phase == .starting {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 14)
                Text(dictation.phase == .starting ? "Starting…" : "Transcribing…")
                    .font(DiguesTypography.composerInput())
                    .foregroundStyle(theme.composer.placeholderText)
                Spacer(minLength: 0)
            } else {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 8, height: 8)
                    .padding(.leading, 14)
                Text(BubbleFormat.duration(seconds: dictation.elapsed))
                    .font(DiguesFont(size: 14, monospacedDigit: true))
                    .foregroundStyle(theme.composer.inputText)
                Canvas { context, size in
                    let barWidth: CGFloat = 2.5
                    let spacing: CGFloat = 2.5
                    let maxBars = Int((size.width + spacing) / (barWidth + spacing))
                    let samples = dictation.levels.suffix(max(0, maxBars))
                    for (index, value) in samples.enumerated() {
                        let height = max(4, (size.height - 2) * value)
                        let x = CGFloat(index) * (barWidth + spacing)
                        let y = (size.height - height) / 2
                        let rect = CGRect(x: x, y: y, width: barWidth, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(theme.accent))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .accessibilityHidden(true)
                Button(action: onFinish) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(theme.composer.sendButtonIcon)
                        .frame(width: 40, height: 34)
                        .background(theme.composer.sendButtonBackground, in: Capsule())
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Finish dictation")
            }
        }
        .frame(minHeight: 40)
    }
}
