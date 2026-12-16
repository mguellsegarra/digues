import Foundation
import Testing

@testable import Digues

struct VoiceTranscriptionTests {
    @Test(arguments: [
        ("https://mac-studio.tail6aee1a.ts.net", "https://mac-studio.tail6aee1a.ts.net/v1/audio/transcriptions"),
        ("https://mac-studio.tail6aee1a.ts.net/", "https://mac-studio.tail6aee1a.ts.net/v1/audio/transcriptions"),
        ("https://mac-studio.tail6aee1a.ts.net/v1", "https://mac-studio.tail6aee1a.ts.net/v1/audio/transcriptions"),
        ("https://api.groq.com/openai/v1/", "https://api.groq.com/openai/v1/audio/transcriptions"),
        (
            "http://127.0.0.1:8080/v1/audio/transcriptions",
            "http://127.0.0.1:8080/v1/audio/transcriptions"
        ),
    ])
    func endpointURLNormalization(input: String, expected: String) {
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: input, model: "whisper-1", language: "", apiKey: "")
        #expect(snapshot.endpointURL()?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://example.com", "not a url", "https://"])
    func invalidEndpointURLsReturnNil(input: String) {
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: input, model: "", language: "", apiKey: "")
        #expect(snapshot.endpointURL() == nil)
    }

    @Test(arguments: [
        ("", nil as String?),
        ("ca", "ca"),
        ("es", "es"),
        ("zh-Hans", "zh"),
        ("pt-BR", "pt"),
    ])
    func isoLanguageNormalization(input: String, expected: String?) {
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: "", model: "", language: input, apiKey: "")
        #expect(snapshot.isoLanguage == expected)
    }

    @Test func multipartBodyIncludesModelLanguageAndAudioBytes() {
        let audio = Data([0x52, 0x49, 0x46, 0x46])
        let body = OpenAITranscriptionClient.multipartBody(
            boundary: "TestBoundary", audioData: audio, filename: "clip.wav", mimeType: "audio/wav",
            model: "whisper-large-v3-turbo", language: "ca")
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("name=\"model\"\r\n\r\nwhisper-large-v3-turbo"))
        #expect(text.contains("name=\"language\"\r\n\r\nca"))
        #expect(text.contains("name=\"response_format\"\r\n\r\njson"))
        #expect(text.contains("filename=\"clip.wav\""))
        #expect(text.contains("Content-Type: audio/wav"))
        #expect(body.range(of: audio) != nil)
    }

    @Test func silentWAVHeaderIsValid() {
        let wav = OpenAITranscriptionClient.makeSilentWAV()
        #expect(wav.count == 44 + 8_000)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
    }

    @Test func openAIClientSendsAuthAndParsesTranscript() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTranscriptionURLProtocol.self]
        let session = URLSession(configuration: config)
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("Test-\(UUID()).wav")
        try OpenAITranscriptionClient.makeSilentWAV().write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: "https://mock-stt.local/v1",
            model: "whisper-large-v3-turbo", language: "ca", apiKey: "secret-key")
        let result = try await OpenAITranscriptionClient.transcribe(file: tempFile, using: snapshot, session: session)
        #expect(result == "Bon dia")
    }

    @Test func openAIClientMapsUnauthorizedError() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTranscriptionURLProtocol.self]
        let session = URLSession(configuration: config)
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: "https://mock-stt.local/v1",
            model: "whisper-large-v3-turbo", language: "ca", apiKey: "bad-key")
        await #expect(throws: VoiceTranscripts.TranscriptionError.unauthorized) {
            _ = try await OpenAITranscriptionClient.testConnection(using: snapshot, session: session)
        }
    }

    @MainActor
    @Test func settingsPersistInInjectedDefaults() {
        let suite = "dev.ondori.Digues.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = "dev.ondori.Digues.test.transcription.\(UUID().uuidString)"
        let settings = TranscriptionSettings(defaults: defaults, keychainService: service)
        defer { _ = settings.setAPIKey("") }

        settings.dictationEnabled = true
        settings.dictationStyle = .casual
        settings.engine = .customServer
        settings.serverURL = "https://mac-studio.tail6aee1a.ts.net/v1"
        settings.model = "whisper-large-v3-turbo"
        settings.language = "ca"

        let reloaded = TranscriptionSettings(defaults: defaults, keychainService: service)
        #expect(reloaded.dictationEnabled == true)
        #expect(reloaded.dictationStyle == .casual)
        #expect(reloaded.engine == .customServer)
        #expect(reloaded.serverURL == "https://mac-studio.tail6aee1a.ts.net/v1")
        #expect(reloaded.model == "whisper-large-v3-turbo")
        #expect(reloaded.language == "ca")
    }

    @MainActor
    @Test func composerVoiceModePersistsAndFollowsDictationToggle() {
        let suite = "dev.ondori.Digues.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = "dev.ondori.Digues.test.transcription.\(UUID().uuidString)"
        let settings = TranscriptionSettings(defaults: defaults, keychainService: service)
        defer { _ = settings.setAPIKey("") }

        #expect(settings.composerVoiceMode == .voice)
        #expect(settings.activeComposerVoiceMode == .voice)

        // Toggling while dictation is disabled is a no-op.
        settings.toggleComposerVoiceMode()
        #expect(settings.composerVoiceMode == .voice)

        // Enabling dictation switches the button to dictation so the feature is immediately visible.
        settings.dictationEnabled = true
        #expect(settings.composerVoiceMode == .dictation)
        #expect(settings.activeComposerVoiceMode == .dictation)

        // Toggling flips and persists across reloads.
        settings.toggleComposerVoiceMode()
        #expect(settings.composerVoiceMode == .voice)
        let reloaded = TranscriptionSettings(defaults: defaults, keychainService: service)
        #expect(reloaded.composerVoiceMode == .voice)

        reloaded.toggleComposerVoiceMode()
        #expect(reloaded.activeComposerVoiceMode == .dictation)

        // Disabling dictation reverts the active button to voice while preserving the stored preference.
        reloaded.dictationEnabled = false
        #expect(reloaded.activeComposerVoiceMode == .voice)
    }

    @Test func microphoneTouchDebounceAndTapRules() {
        #expect(MicrophoneTouch.shouldAcceptTouch(since: nil, at: 10.0))
        #expect(!MicrophoneTouch.shouldAcceptTouch(since: 10.0, at: 10.2))
        #expect(MicrophoneTouch.shouldAcceptTouch(since: 10.0, at: 10.45))

        #expect(MicrophoneTouch.isTap(holdFired: false, maxTravel: 4, canToggleMode: true))
        #expect(!MicrophoneTouch.isTap(holdFired: true, maxTravel: 0, canToggleMode: true))
        #expect(!MicrophoneTouch.isTap(holdFired: false, maxTravel: 15, canToggleMode: true))
        #expect(!MicrophoneTouch.isTap(holdFired: false, maxTravel: 0, canToggleMode: false))
    }

    @MainActor
    @Test func unknownDictationStyleFallsBackToOriginalAndQRLeavesStyleUnchanged() {
        let suite = "dev.ondori.Digues.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("unknown-style", forKey: "transcriptionDictationStyle")
        let service = "dev.ondori.Digues.test.transcription.\(UUID().uuidString)"
        let settings = TranscriptionSettings(defaults: defaults, keychainService: service)
        defer { _ = settings.setAPIKey("") }
        #expect(settings.dictationStyle == .original)

        settings.dictationStyle = .casual
        settings.apply(
            TranscriptionSettings.QRConfig(
                serverURL: "https://mac-studio.tail6aee1a.ts.net/v1",
                model: "whisper-1",
                language: "ca",
                apiKey: nil))
        #expect(settings.dictationStyle == .casual)
    }

    @Test(
        arguments: [
            ("https://Host.example/v1", "https://host.example"),
            ("http://10.0.0.2:8000/v1/audio/transcriptions", "http://10.0.0.2:8000"),
            ("", nil),
            ("host.example/v1", nil),
        ] as [(String, String?)])
    func serverOrigin(url: String, expected: String?) {
        #expect(TranscriptionSettings.origin(of: url) == expected)
    }

    @MainActor
    @Test(
        arguments: [
            ("https://a.example/v1", "https://b.example/v1", nil, ""),
            ("https://a.example/v1", "https://a.example/other", nil, "old"),
            ("https://a.example/v1", "http://a.example/v1", nil, ""),
            ("https://a.example/v1", "https://b.example/v1", "new", "new"),
        ] as [(String, String, String?, String)])
    func scannedQRKeepsTheKeyOnlyForTheSameServer(current: String, scanned: String, key: String?, expected: String) {
        let suite = "dev.ondori.Digues.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TranscriptionSettings(
            defaults: defaults, keychainService: "dev.ondori.Digues.test.transcription.\(UUID().uuidString)")
        defer { _ = settings.setAPIKey("") }
        settings.serverURL = current
        settings.setAPIKey("old")

        let config = TranscriptionSettings.QRConfig(serverURL: scanned, model: nil, language: nil, apiKey: key)
        let message = settings.confirmationMessage(for: config)
        #expect(message.contains(TranscriptionSettings.origin(of: scanned) ?? "-"))
        #expect(message.contains(TranscriptionSettings.plainHTTPWarning) == scanned.hasPrefix("http://"))
        settings.apply(config)
        #expect(settings.apiKey() == expected)
    }

    @MainActor
    @Test(
        arguments: [
            ("https://b.example/v1", "", false),
            ("https://a.example/other", "old", true),
            ("http://a.example/v1", "", false),
        ] as [(String, String, Bool)])
    func editingTheServerKeepsKeyAndReadingOnlyForTheSameServer(edited: String, key: String, reads: Bool) {
        let suite = "dev.ondori.Digues.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TranscriptionSettings(
            defaults: defaults, keychainService: "dev.ondori.Digues.test.transcription.\(UUID().uuidString)")
        defer { _ = settings.setAPIKey("") }
        settings.serverURL = "https://a.example/v1"
        settings.setAPIKey("old")
        settings.ttsOnServer = true

        settings.serverURL = edited
        #expect(settings.apiKey() == key)
        #expect(settings.ttsOnServer == reads)

        // Fixing a typo back to the original server keeps the saved key and reading consent intact.
        settings.serverURL = "https://a.example/v1"
        #expect(settings.apiKey() == "old")
        #expect(settings.ttsOnServer == true)
    }

    @Test(arguments: [
        ("Hola, Marc. Ja soc aquí.", "hola, marc. ja soc aquí"),
        ("L'app ja funciona.", "l'app ja funciona"),
        ("¿Cómo estás?", "¿cómo estás?"),
        ("I'm HERE!", "i'm here!"),
        ("Привіт, Марку.", "привіт, марку"),
        ("你好。", "你好"),
        ("你好。。", "你好。。"),
        (".", "."),
        ("D'acord...", "d'acord..."),
        ("D'acord…", "d'acord…"),
        ("See e.g.", "see e.g."),
        ("Va dir \"Hola.\"", "va dir \"hola.\""),
        ("Mira https://Ex.cat/Aa i Marc@Ex.cat.", "mira https://Ex.cat/Aa i Marc@Ex.cat"),
        ("Ves a Ex.cat.", "ves a Ex.cat"),
        ("Visita https://Ex.cat/Aa", "visita https://Ex.cat/Aa"),
        ("", ""),
    ])
    func dictationFormatterStyles(input: String, expectedCasual: String) {
        #expect(DictationFormatter.format(input, style: .original) == input)
        #expect(DictationFormatter.format(input, style: .casual) == expectedCasual)
    }

    @Test func dictationFormatterRespectsExplicitLocale() {
        #expect(DictationFormatter.format("I.", style: .casual, language: "tr") == "ı")
    }

    @Test func transcribeDictationAppliesStyleWhileRawTranscribeDoesNot() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTranscriptionURLProtocol.self]
        let session = URLSession(configuration: config)
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("Test-\(UUID()).wav")
        try OpenAITranscriptionClient.makeSilentWAV().write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: "https://mock-stt.local/v1",
            model: "whisper-large-v3-turbo", language: "ca", apiKey: "secret-key",
            dictationStyle: .casual)
        let raw = try await VoiceTranscripts.transcribe(tempFile, using: snapshot, session: session)
        let dictated = try await VoiceTranscripts.transcribeDictation(tempFile, using: snapshot, session: session)
        #expect(raw == "Bon dia")
        #expect(dictated == "bon dia")
    }

    @Test func qrConfigURIRoundTripWithAndWithoutAPIKey() throws {
        let original = TranscriptionSettings.QRConfig(
            serverURL: "https://mac-studio.tail6aee1a.ts.net/v1",
            model: "whisper-large-v3-turbo",
            language: "ca",
            apiKey: "tok_secret_123")
        let withKey = try #require(original.encodeURI(includeAPIKey: true))
        #expect(withKey.hasPrefix("digues-stt://configure?"))
        #expect(TranscriptionSettings.QRConfig.parse(withKey) == original)

        let withoutKey = try #require(original.encodeURI(includeAPIKey: false))
        let parsedWithoutKey = try #require(TranscriptionSettings.QRConfig.parse(withoutKey))
        #expect(parsedWithoutKey.serverURL == original.serverURL)
        #expect(parsedWithoutKey.model == original.model)
        #expect(parsedWithoutKey.language == original.language)
        #expect(parsedWithoutKey.apiKey == nil)
    }

    @Test func qrConfigParsesJSONPayloadAndRejectsInvalidCodes() {
        let json = #"{"url":"https://mac-studio.tail6aee1a.ts.net/v1","model":"whisper-1","lang":"ca","key":"abc"}"#
        let parsed = TranscriptionSettings.QRConfig.parse(json)
        #expect(parsed?.serverURL == "https://mac-studio.tail6aee1a.ts.net/v1")
        #expect(parsed?.model == "whisper-1")
        #expect(parsed?.language == "ca")
        #expect(parsed?.apiKey == "abc")

        #expect(TranscriptionSettings.QRConfig.parse("https://example.com") == nil)
        #expect(TranscriptionSettings.QRConfig.parse("digues-stt://configure?model=whisper-1") == nil)
        #expect(TranscriptionSettings.QRConfig.parse("digues-stt://configure?url=ftp://bad") == nil)
    }

    @Test(arguments: [
        ("https://mac-studio.tail6aee1a.ts.net:8787", "https://mac-studio.tail6aee1a.ts.net:8787/v1/audio/speech"),
        ("https://mac-studio.tail6aee1a.ts.net:8787/v1", "https://mac-studio.tail6aee1a.ts.net:8787/v1/audio/speech"),
        (
            "https://mac-studio.tail6aee1a.ts.net:8787/v1/audio/transcriptions",
            "https://mac-studio.tail6aee1a.ts.net:8787/v1/audio/speech"
        ),
    ])
    func speechEndpointURLNormalization(input: String, expected: String) {
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: input, model: "", language: "", apiKey: "", ttsOnServer: true)
        #expect(snapshot.speechEndpointURL()?.absoluteString == expected)
    }

    @Test func openAISpeechClientSynthesizesWithAutoVoice() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTranscriptionURLProtocol.self]
        let session = URLSession(configuration: config)
        let snapshot = TranscriptionSettings.Snapshot(
            engine: .customServer, serverURL: "https://mock-stt.local/v1",
            model: "whisper-large-v3-turbo", language: "ca", apiKey: "secret-key",
            ttsOnServer: true)

        let audio = try await OpenAISpeechClient.synthesize(text: "Bon dia", using: snapshot, speed: 1.0, session: session)
        #expect(audio == Data([0x49, 0x44, 0x33, 0x04]))
    }
}

private final class MockTranscriptionURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "mock-stt.local"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        let status: Int
        let payload: Data
        if auth == "Bearer bad-key" {
            status = 401
            payload = Data("{\"error\":{\"message\":\"Invalid key\"}}".utf8)
        } else if url.path.hasSuffix("/audio/speech") {
            status = 200
            payload = Data([0x49, 0x44, 0x33, 0x04])
        } else {
            status = 200
            payload = Data("{\"text\":\" Bon dia \\n\"}".utf8)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
