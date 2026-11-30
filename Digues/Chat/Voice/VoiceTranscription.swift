import AVFAudio
import Foundation
import Observation
import Speech

/// On-device voice message transcription (Speech's SpeechAnalyzer); audio never leaves the phone.
@MainActor @Observable
final class VoiceTranscripts {
    static let shared = VoiceTranscripts()

    enum State: Equatable {
        case running
        case done(String)
        case failed(String)
    }

    /// shortcut: kept in memory per launch, persist (e.g. core message param) if re-transcribing gets annoying.
    private(set) var states: [Int: State] = [:]
    /// Messages whose transcript is shown under the waveform.
    private(set) var expanded: Set<Int> = []

    static var isAvailable: Bool { SpeechTranscriber.isAvailable }

    /// Transcribe button: transcribe on first tap, then collapse/expand the cached text.
    func toggle(messageID: Int, file: URL) {
        if expanded.contains(messageID), states[messageID] != .running {
            expanded.remove(messageID)
            return
        }
        expanded.insert(messageID)
        switch states[messageID] {
        case .running, .done: return
        case .failed, nil: break
        }
        states[messageID] = .running
        Task {
            do {
                states[messageID] = .done(try await Self.transcribe(file))
            } catch {
                states[messageID] = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated static func transcribe(_ file: URL) async throws -> String {
        let status = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard status == .authorized else { throw TranscriptionError.notAllowed }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            throw TranscriptionError.unsupportedLanguage
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        // The upstream PR gave up when the language model wasn't installed; download it instead.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let audio = try AVAudioFile(forReading: file)
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: audio) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let trimmed = try await text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranscriptionError.noSpeech }
        return trimmed
    }

    enum TranscriptionError: LocalizedError {
        case unsupportedLanguage, noSpeech, notAllowed

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage: String(localized: "Transcription isn't available for your language.")
            case .noSpeech: String(localized: "No speech detected.")
            case .notAllowed: String(localized: "Allow Speech Recognition for Digues in Settings to transcribe voice messages.")
            }
        }
    }
}
