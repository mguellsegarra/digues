import Foundation
import Observation
import Security

/// Shared voice dictation and transcription preferences (iOS and Mac).
/// The server API key lives in the data-protection Keychain, never in UserDefaults.
@MainActor @Observable
final class TranscriptionSettings {
    static let shared = TranscriptionSettings()

    enum Engine: String, CaseIterable, Sendable {
        case onDevice
        case customServer
    }

    struct SpeechVoice: Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        let language: String?
    }

    nonisolated static let defaultTTSVoice = "auto"

    nonisolated static let defaultVoices: [SpeechVoice] = [
        SpeechVoice(id: "elia", label: "Elia · Català central", language: "ca"),
        SpeechVoice(id: "grau", label: "Grau · Català central", language: "ca"),
        SpeechVoice(id: "olga", label: "Olga · Balear", language: "ca"),
        SpeechVoice(id: "quim", label: "Quim · Balear", language: "ca"),
        SpeechVoice(id: "emma", label: "Emma · Nord-occidental", language: "ca"),
        SpeechVoice(id: "pere", label: "Pere · Nord-occidental", language: "ca"),
        SpeechVoice(id: "gina", label: "Gina · Valencià", language: "ca"),
        SpeechVoice(id: "lluc", label: "Lluc · Valencià", language: "ca"),
        SpeechVoice(id: "ef_dora", label: "Dora · Castellano", language: "es"),
        SpeechVoice(id: "em_alex", label: "Alex · Castellano", language: "es"),
        SpeechVoice(id: "af_heart", label: "Heart · English", language: "en"),
        SpeechVoice(id: "af_bella", label: "Bella · English", language: "en"),
        SpeechVoice(id: "am_michael", label: "Michael · English", language: "en"),
        SpeechVoice(id: "bf_emma", label: "Emma · English UK", language: "en"),
    ]

    struct Snapshot: Sendable, Equatable {
        let engine: Engine
        let serverURL: String
        let model: String
        let language: String
        let apiKey: String
        let ttsOnServer: Bool
        let ttsVoice: String

        init(
            engine: Engine, serverURL: String, model: String, language: String, apiKey: String,
            ttsOnServer: Bool = false, ttsVoice: String = TranscriptionSettings.defaultTTSVoice
        ) {
            self.engine = engine
            self.serverURL = serverURL
            self.model = model
            self.language = language
            self.apiKey = apiKey
            self.ttsOnServer = ttsOnServer
            self.ttsVoice = ttsVoice
        }

        /// Resolves a base URL (`https://host`, `https://host/v1`) or full transcription URL to `/audio/transcriptions`.
        nonisolated func endpointURL() -> URL? {
            resolvedEndpoint(leaf: "/audio/transcriptions")
        }

        /// Resolves the same base URL to `/v1/audio/speech` for OpenAI-compatible TTS.
        nonisolated func speechEndpointURL() -> URL? {
            resolvedEndpoint(leaf: "/audio/speech")
        }

        /// Resolves the same base URL to `/v1/audio/voices` for listing server TTS voices.
        nonisolated func voicesEndpointURL() -> URL? {
            resolvedEndpoint(leaf: "/audio/voices")
        }

        private nonisolated func resolvedEndpoint(leaf: String) -> URL? {
            let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else { return nil }
            guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let host = components.host, !host.isEmpty
            else { return nil }
            var path = components.path
            while path.hasSuffix("/") { path.removeLast() }
            for suffix in ["/audio/transcriptions", "/audio/speech", "/audio/voices"] {
                if path.hasSuffix(suffix) {
                    path.removeLast(suffix.count)
                    break
                }
            }
            if path.hasSuffix("/v1") {
                components.path = path + leaf
            } else {
                components.path = path + "/v1" + leaf
            }
            return components.url
        }

        nonisolated var effectiveTTSVoice: String {
            let trimmed = ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? TranscriptionSettings.defaultTTSVoice : trimmed
        }

        nonisolated var usesServerTTS: Bool {
            engine == .customServer && ttsOnServer && speechEndpointURL() != nil
        }

        /// ISO-639-1 code for OpenAI-compatible servers, or nil for automatic language detection.
        nonisolated var isoLanguage: String? {
            let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("zh") { return "zh" }
            if let dash = trimmed.firstIndex(of: "-") { return String(trimmed[..<dash]) }
            return trimmed
        }

        nonisolated var effectiveModel: String {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? TranscriptionSettings.defaultModel : trimmed
        }
    }

    nonisolated static let defaultModel = "whisper-large-v3-turbo"
    nonisolated static let defaultKeychainService = "dev.ondori.Digues.transcription-keys"

    private static let dictationEnabledKey = "transcriptionDictationEnabled"
    private static let engineKey = "transcriptionEngine"
    private static let serverURLKey = "transcriptionServerURL"
    private static let modelKey = "transcriptionModel"
    private static let languageKey = "transcriptionLanguage"
    private static let ttsOnServerKey = "transcriptionTTSOnServer"
    private static let ttsVoiceKey = "transcriptionTTSVoice"
    private static let apiKeyAccount = "transcriptionServerAPIKey"

    static var languages: [(code: String, name: String)] { AppLanguage.all }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychainService: String

    var dictationEnabled: Bool {
        didSet { defaults.set(dictationEnabled, forKey: Self.dictationEnabledKey) }
    }

    var engine: Engine {
        didSet { defaults.set(engine.rawValue, forKey: Self.engineKey) }
    }

    var serverURL: String {
        didSet { defaults.set(serverURL, forKey: Self.serverURLKey) }
    }

    var model: String {
        didSet { defaults.set(model, forKey: Self.modelKey) }
    }

    /// Empty string means automatic language detection.
    var language: String {
        didSet { defaults.set(language, forKey: Self.languageKey) }
    }

    var ttsOnServer: Bool {
        didSet { defaults.set(ttsOnServer, forKey: Self.ttsOnServerKey) }
    }

    /// `"auto"` lets the server detect the message language (`ca` / `es` / `en`).
    var ttsVoice: String {
        didSet { defaults.set(ttsVoice, forKey: Self.ttsVoiceKey) }
    }

    private(set) var hasAPIKey: Bool

    init(defaults: UserDefaults = .standard, keychainService: String = TranscriptionSettings.defaultKeychainService) {
        self.defaults = defaults
        self.keychainService = keychainService
        self.dictationEnabled = defaults.bool(forKey: Self.dictationEnabledKey)
        self.engine = defaults.string(forKey: Self.engineKey).flatMap(Engine.init(rawValue:)) ?? .onDevice
        self.serverURL = defaults.string(forKey: Self.serverURLKey) ?? ""
        self.model = defaults.string(forKey: Self.modelKey) ?? Self.defaultModel
        self.language = defaults.string(forKey: Self.languageKey) ?? ""
        self.ttsOnServer = defaults.bool(forKey: Self.ttsOnServerKey)
        self.ttsVoice = defaults.string(forKey: Self.ttsVoiceKey) ?? Self.defaultTTSVoice
        self.hasAPIKey = !Self.readSecret(account: Self.apiKeyAccount, service: keychainService).isEmpty
    }

    struct QRConfig: Equatable, Sendable {
        nonisolated static let scheme = "digues-stt"

        let serverURL: String
        let model: String?
        let language: String?
        let apiKey: String?

        nonisolated static func parse(_ raw: String) -> QRConfig? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("{") {
                return parseJSON(trimmed)
            }
            guard let components = URLComponents(string: trimmed),
                components.scheme?.lowercased() == scheme
            else { return nil }
            let items = components.queryItems ?? []
            func value(_ names: String...) -> String? {
                for name in names {
                    if let hit = items.first(where: { $0.name.lowercased() == name })?.value {
                        let cleaned = hit.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty { return cleaned }
                    }
                }
                return nil
            }
            guard let serverURL = value("url", "server"), isValidServerURL(serverURL) else { return nil }
            return QRConfig(
                serverURL: serverURL,
                model: value("model"),
                language: value("lang", "language"),
                apiKey: value("key", "apikey", "api_key"))
        }

        nonisolated func encodeURI(includeAPIKey: Bool = true) -> String? {
            let cleanURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidServerURL(cleanURL) else { return nil }
            var components = URLComponents()
            components.scheme = Self.scheme
            components.host = "configure"
            var items = [URLQueryItem(name: "url", value: cleanURL)]
            if let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
                items.append(URLQueryItem(name: "model", value: model))
            }
            if let language = language?.trimmingCharacters(in: .whitespacesAndNewlines), !language.isEmpty {
                items.append(URLQueryItem(name: "lang", value: language))
            }
            if includeAPIKey, let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
                items.append(URLQueryItem(name: "key", value: apiKey))
            }
            components.queryItems = items
            return components.url?.absoluteString
        }

        private nonisolated static func parseJSON(_ text: String) -> QRConfig? {
            struct Payload: Decodable {
                let url: String?
                let server: String?
                let model: String?
                let language: String?
                let lang: String?
                let apiKey: String?
                let key: String?
            }
            guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)) else { return nil }
            let rawURL = (payload.url ?? payload.server)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let serverURL = rawURL, isValidServerURL(serverURL) else { return nil }
            let cleanModel = payload.model?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanLang = (payload.language ?? payload.lang)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanKey = (payload.apiKey ?? payload.key)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return QRConfig(
                serverURL: serverURL,
                model: cleanModel?.isEmpty == false ? cleanModel : nil,
                language: cleanLang?.isEmpty == false ? cleanLang : nil,
                apiKey: cleanKey?.isEmpty == false ? cleanKey : nil)
        }

        private nonisolated static func isValidServerURL(_ value: String) -> Bool {
            Snapshot(engine: .customServer, serverURL: value, model: "", language: "", apiKey: "").endpointURL() != nil
        }
    }

    func qrConfig() -> QRConfig? {
        let snap = snapshot()
        guard snap.endpointURL() != nil else { return nil }
        return QRConfig(
            serverURL: snap.serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: snap.effectiveModel,
            language: snap.language.isEmpty ? nil : snap.language,
            apiKey: snap.apiKey.isEmpty ? nil : snap.apiKey)
    }

    func apply(_ config: QRConfig) {
        engine = .customServer
        dictationEnabled = true
        serverURL = config.serverURL
        if let model = config.model { self.model = model }
        if let language = config.language { self.language = language }
        if let apiKey = config.apiKey { _ = setAPIKey(apiKey) }
    }

    func snapshot() -> Snapshot {
        Snapshot(
            engine: engine, serverURL: serverURL, model: model, language: language, apiKey: apiKey(),
            ttsOnServer: ttsOnServer, ttsVoice: ttsVoice)
    }

    var languageDisplayName: String {
        guard !language.isEmpty else { return String(localized: "Automatic") }
        return Self.languages.first { $0.code == language }?.name ?? language
    }

    var summaryDetail: String {
        switch engine {
        case .onDevice: String(localized: "On-Device")
        case .customServer: String(localized: "Custom")
        }
    }

    func apiKey() -> String {
        Self.readSecret(account: Self.apiKeyAccount, service: keychainService)
    }

    @discardableResult
    func setAPIKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = Self.writeSecret(trimmed, account: Self.apiKeyAccount, service: keychainService)
        if ok { hasAPIKey = !trimmed.isEmpty }
        return ok
    }

    private nonisolated static func keychainItem(account: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private nonisolated static func readSecret(account: String, service: String) -> String {
        var query = keychainItem(account: account, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    private nonisolated static func writeSecret(_ value: String, account: String, service: String) -> Bool {
        var item = keychainItem(account: account, service: service)
        SecItemDelete(item as CFDictionary)
        guard !value.isEmpty else { return true }
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
