import Foundation

/// Client for OpenAI-compatible `POST /v1/audio/speech` and `GET /v1/audio/voices` endpoints.
nonisolated enum OpenAISpeechClient {
    struct RequestPayload: Encodable {
        let model: String
        let input: String
        let voice: String
        let responseFormat: String
        let speed: Double

        enum CodingKeys: String, CodingKey {
            case model, input, voice, speed
            case responseFormat = "response_format"
        }
    }

    struct VoicesResponse: Decodable {
        struct Entry: Decodable {
            let id: String
            let language: String?
            let engine: String?
            let label: String?
        }
        let voices: [Entry]
    }

    enum SpeechError: LocalizedError, Equatable {
        case invalidServerURL
        case unauthorized
        case emptyAudio
        case serverError(Int)

        var errorDescription: String? {
            switch self {
            case .invalidServerURL: String(localized: "Enter a valid transcription server URL in Settings.")
            case .unauthorized: String(localized: "The transcription server rejected your API key.")
            case .emptyAudio: String(localized: "The server returned no audio.")
            case .serverError(let status): String(localized: "Speech server returned HTTP \(status).")
            }
        }
    }

    @concurrent static func synthesize(
        text: String,
        using snapshot: TranscriptionSettings.Snapshot,
        speed: Double = 1.0,
        session: URLSession = .shared
    ) async throws -> Data {
        guard let url = snapshot.speechEndpointURL() else { throw SpeechError.invalidServerURL }
        let clampedSpeed = min(4.0, max(0.25, speed))
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !snapshot.apiKey.isEmpty {
            request.setValue("Bearer \(snapshot.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(
            RequestPayload(
                model: "tts-1", input: text, voice: snapshot.effectiveTTSVoice, responseFormat: "mp3",
                speed: clampedSpeed))

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw SpeechError.serverError(0) }
        if http.statusCode == 401 || http.statusCode == 403 { throw SpeechError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw SpeechError.serverError(http.statusCode) }
        guard !data.isEmpty else { throw SpeechError.emptyAudio }
        return data
    }

    @concurrent static func fetchVoices(
        using snapshot: TranscriptionSettings.Snapshot,
        session: URLSession = .shared
    ) async throws -> [TranscriptionSettings.SpeechVoice] {
        guard let url = snapshot.voicesEndpointURL() else { throw SpeechError.invalidServerURL }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "GET"
        if !snapshot.apiKey.isEmpty {
            request.setValue("Bearer \(snapshot.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SpeechError.serverError((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let decoded = try JSONDecoder().decode(VoicesResponse.self, from: data)
        return decoded.voices
            .filter { $0.id != TranscriptionSettings.defaultTTSVoice }
            .map { entry in
                let label = entry.label?.trimmingCharacters(in: .whitespacesAndNewlines)
                return TranscriptionSettings.SpeechVoice(
                    id: entry.id,
                    label: label?.isEmpty == false ? label! : entry.id,
                    language: entry.language)
            }
    }
}
