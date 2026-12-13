import AVFAudio
import Foundation
import Observation
import Speech

/// Voice message and dictation transcription. Runs on-device via Apple's SpeechAnalyzer or against a configured
/// OpenAI-compatible `/v1/audio/transcriptions` server.
@MainActor @Observable
final class VoiceTranscripts {
    static let shared = VoiceTranscripts()

    enum State: Equatable {
        case running
        case done(String)
        case failed(String)
    }

    /// Message ids repeat across profiles; the file lives in its profile's own folder, so the pair is unique.
    struct Key: Hashable {
        let file: URL
        let messageID: Int
    }

    /// shortcut: kept in memory per launch, persist (e.g. core message param) if re-transcribing gets annoying.
    private(set) var states: [Key: State] = [:]
    /// Messages whose transcript is shown under the waveform.
    private(set) var expanded: Set<Key> = []

    @ObservationIgnored private var requests: [Key: Task<Void, Never>] = [:]

    static var isAvailable: Bool {
        TranscriptionSettings.shared.engine == .customServer || SpeechTranscriber.isAvailable
    }

    /// Transcribe button: transcribe on first tap, then collapse/expand the cached text.
    func toggle(_ key: Key) {
        if expanded.contains(key), states[key] != .running {
            expanded.remove(key)
            return
        }
        expanded.insert(key)
        switch states[key] {
        case .running, .done: return
        case .failed, nil: break
        }
        let snapshot = TranscriptionSettings.shared.snapshot()
        states[key] = .running
        requests[key] = Task {
            let result: State
            do {
                result = .done(try await Self.transcribe(key.file, using: snapshot))
            } catch {
                result = .failed(error.localizedDescription)
            }
            // Its profile may have been removed while this ran.
            guard !Task.isCancelled else { return }
            states[key] = result
            requests[key] = nil
        }
    }

    /// Drops the transcripts of a removed profile: `directory` is the folder that held its files.
    func forget(under directory: URL) {
        let prefix = directory.standardizedFileURL.path(percentEncoded: false)
        let prefixed = prefix.hasSuffix("/") ? prefix : prefix + "/"
        let isInside = { (key: Key) in key.file.standardizedFileURL.path(percentEncoded: false).hasPrefix(prefixed) }
        for key in requests.keys.filter(isInside) { requests.removeValue(forKey: key)?.cancel() }
        states = states.filter { !isInside($0.key) }
        expanded = expanded.filter { !isInside($0) }
    }

    static func transcribe(_ file: URL) async throws -> String {
        let snapshot = TranscriptionSettings.shared.snapshot()
        return try await transcribe(file, using: snapshot)
    }

    @concurrent static func transcribe(
        _ file: URL,
        using snapshot: TranscriptionSettings.Snapshot,
        session: URLSession = .shared
    ) async throws -> String {
        switch snapshot.engine {
        case .onDevice:
            return try await transcribeOnDevice(file, languageCode: snapshot.language)
        case .customServer:
            return try await OpenAITranscriptionClient.transcribe(file: file, using: snapshot, session: session)
        }
    }

    @concurrent static func transcribeDictation(
        _ file: URL,
        using snapshot: TranscriptionSettings.Snapshot,
        session: URLSession = .shared
    ) async throws -> String {
        let raw = try await transcribe(file, using: snapshot, session: session)
        return DictationFormatter.format(raw, style: snapshot.dictationStyle, language: snapshot.language)
    }

    @concurrent private static func transcribeOnDevice(_ file: URL, languageCode: String) async throws -> String {
        let status = await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard status == .authorized else { throw TranscriptionError.notAllowed }
        let requestedLocale = languageCode.isEmpty ? Locale.current : Locale(identifier: languageCode)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            throw TranscriptionError.unsupportedLanguage
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        try Task.checkCancellation()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let audio = try AVAudioFile(forReading: file)
        return try await withTaskCancellationHandler {
            async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
            do {
                if let last = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let trimmed = try await text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw TranscriptionError.noSpeech }
                return trimmed
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    enum TranscriptionError: LocalizedError, Equatable {
        case unsupportedLanguage
        case noSpeech
        case notAllowed
        case invalidServerURL
        case unauthorized
        case serverError(Int, String?)

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage:
                String(localized: "Transcription isn't available for your language.")
            case .noSpeech:
                String(localized: "No speech detected.")
            case .notAllowed:
                String(localized: "Allow Speech Recognition for Digues in Settings to transcribe voice messages.")
            case .invalidServerURL:
                String(localized: "Enter a valid transcription server URL in Settings.")
            case .unauthorized:
                String(localized: "The transcription server rejected your API key.")
            case .serverError(let status, let detail):
                if let detail, !detail.isEmpty {
                    String(localized: "Transcription server error (\(status)): \(detail)")
                } else {
                    String(localized: "Transcription server returned HTTP \(status).")
                }
            }
        }
    }
}

/// Client for OpenAI-compatible `POST /v1/audio/transcriptions` endpoints.
nonisolated enum OpenAITranscriptionClient {
    private struct ResponsePayload: Decodable {
        let text: String
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable { let message: String? }
        let error: Detail?
        let message: String?
    }

    @concurrent static func transcribe(
        file: URL,
        using snapshot: TranscriptionSettings.Snapshot,
        session: URLSession = .shared
    ) async throws -> String {
        let data = try Data(contentsOf: file)
        let filename = file.lastPathComponent.isEmpty ? "audio.m4a" : file.lastPathComponent
        let mime = mimeType(for: file.pathExtension)
        let text = try await send(
            audioData: data, filename: filename, mimeType: mime, snapshot: snapshot, session: session)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VoiceTranscripts.TranscriptionError.noSpeech }
        return trimmed
    }

    @concurrent static func testConnection(
        using snapshot: TranscriptionSettings.Snapshot,
        session: URLSession = .shared
    ) async throws -> Duration {
        let clock = ContinuousClock()
        let start = clock.now
        _ = try await send(
            audioData: makeSilentWAV(), filename: "test.wav", mimeType: "audio/wav", snapshot: snapshot, session: session)
        return start.duration(to: clock.now)
    }

    @concurrent private static func send(
        audioData: Data,
        filename: String,
        mimeType: String,
        snapshot: TranscriptionSettings.Snapshot,
        session: URLSession
    ) async throws -> String {
        guard let url = snapshot.endpointURL() else {
            throw VoiceTranscripts.TranscriptionError.invalidServerURL
        }
        let boundary = "Digues-\(UUID().uuidString)"
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !snapshot.apiKey.isEmpty {
            request.setValue("Bearer \(snapshot.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = multipartBody(
            boundary: boundary, audioData: audioData, filename: filename, mimeType: mimeType,
            model: snapshot.effectiveModel, language: snapshot.isoLanguage)

        let (responseData, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw VoiceTranscripts.TranscriptionError.serverError(0, nil)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw VoiceTranscripts.TranscriptionError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: responseData)
            let detail = envelope?.error?.message ?? envelope?.message
            throw VoiceTranscripts.TranscriptionError.serverError(http.statusCode, detail)
        }
        if let decoded = try? JSONDecoder().decode(ResponsePayload.self, from: responseData) {
            return decoded.text
        }
        return String(decoding: responseData, as: UTF8.self)
    }

    static func multipartBody(
        boundary: String,
        audioData: Data,
        filename: String,
        mimeType: String,
        model: String,
        language: String?
    ) -> Data {
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        func appendField(name: String, value: String) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        appendField(name: "model", value: model)
        if let language, !language.isEmpty {
            appendField(name: "language", value: language)
        }
        appendField(name: "response_format", value: "json")
        let safeFilename = filename.replacingOccurrences(of: "\"", with: "_")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFilename)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(audioData)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "wav": "audio/wav"
        case "m4a", "mp4": "audio/mp4"
        case "ogg", "oga": "audio/ogg"
        case "mp3": "audio/mpeg"
        case "webm": "audio/webm"
        case "flac": "audio/flac"
        default: "application/octet-stream"
        }
    }

    /// 0.25 s of 16 kHz mono 16-bit PCM silence for verifying server connectivity and credentials.
    static func makeSilentWAV() -> Data {
        let sampleRate: UInt32 = 16_000
        let sampleCount: UInt32 = 4_000
        let dataSize = sampleCount * 2
        let riffSize = 36 + dataSize
        var data = Data(capacity: Int(44 + dataSize))
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        appendLE(riffSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(UInt16(1))
        appendLE(sampleRate)
        appendLE(sampleRate * 2)
        appendLE(UInt16(2))
        appendLE(UInt16(16))
        data.append(contentsOf: "data".utf8)
        appendLE(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}

/// Deterministic post-processing for outgoing dictation transcripts, shared between iOS and Mac.
enum DictationFormatter {
    nonisolated static func format(
        _ text: String,
        style: TranscriptionSettings.DictationStyle,
        language: String = ""
    ) -> String {
        guard !text.isEmpty, style != .original else { return text }

        let protectedRanges = protectedLinkRanges(in: text)
        let locale = explicitLocale(for: language)

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        for range in protectedRanges {
            if cursor < range.lowerBound {
                output.append(lowercase(String(text[cursor..<range.lowerBound]), locale: locale))
            }
            output.append(contentsOf: text[range])
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            output.append(lowercase(String(text[cursor..<text.endIndex]), locale: locale))
        }

        if protectedRanges.last?.upperBound != text.endIndex {
            let afterProtected =
                text.count > 1 && protectedRanges.last?.upperBound == text.index(before: text.endIndex)
            output = stripTrailingFullStop(output, immediatelyAfterProtectedRange: afterProtected)
        }
        return output
    }

    private nonisolated static func explicitLocale(for language: String) -> Locale? {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : Locale(identifier: trimmed)
    }

    private nonisolated static func lowercase(_ text: String, locale: Locale?) -> String {
        if let locale {
            return text.lowercased(with: locale)
        }
        return text.lowercased()
    }

    private nonisolated static func protectedLinkRanges(in text: String) -> [Range<String.Index>] {
        let rawRanges = MessageLinks.matches(in: text).compactMap { match -> Range<String.Index>? in
            guard let scheme = match.url.scheme?.lowercased(),
                scheme == "http" || scheme == "https" || scheme == "mailto"
            else { return nil }
            return Range(match.range, in: text)
        }
        var merged: [Range<String.Index>] = []
        for range in rawRanges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private nonisolated static func stripTrailingFullStop(
        _ text: String, immediatelyAfterProtectedRange: Bool
    ) -> String {
        guard text.count > 1, let last = text.last else { return text }
        let beforeLast = text.index(before: text.endIndex)
        if last == "。" {
            let previous = text[text.index(before: beforeLast)]
            return previous == "。" ? text : String(text[..<beforeLast])
        }
        guard last == "." else { return text }
        if immediatelyAfterProtectedRange {
            return String(text[..<beforeLast])
        }
        // Keep ellipses (`...`) and dotted abbreviations (`e.g.`, `a.m.`) untouched.
        let tokenStart = text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
        let finalTokenPrefix = text[tokenStart..<beforeLast]
        if finalTokenPrefix.isEmpty || finalTokenPrefix.contains(".") {
            return text
        }
        return String(text[..<beforeLast])
    }
}
