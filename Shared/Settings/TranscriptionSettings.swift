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

    enum DictationStyle: String, CaseIterable, Sendable {
        case original
        case casual
    }

    enum ComposerVoiceMode: String, CaseIterable, Sendable {
        case voice
        case dictation
    }

    struct Snapshot: Sendable, Equatable {
        let engine: Engine
        let serverURL: String
        let model: String
        let language: String
        let apiKey: String
        let ttsOnServer: Bool
        let dictationStyle: DictationStyle

        init(
            engine: Engine, serverURL: String, model: String, language: String, apiKey: String,
            ttsOnServer: Bool = false, dictationStyle: DictationStyle = .original
        ) {
            self.engine = engine
            self.serverURL = serverURL
            self.model = model
            self.language = language
            self.apiKey = apiKey
            self.ttsOnServer = ttsOnServer
            self.dictationStyle = dictationStyle
        }

        /// Resolves a base URL (`https://host`, `https://host/v1`) or full transcription URL to `/audio/transcriptions`.
        nonisolated func endpointURL() -> URL? {
            resolvedEndpoint(leaf: "/audio/transcriptions")
        }

        /// Resolves the same base URL to `/v1/audio/speech` for OpenAI-compatible TTS.
        nonisolated func speechEndpointURL() -> URL? {
            resolvedEndpoint(leaf: "/audio/speech")
        }

        private nonisolated func resolvedEndpoint(leaf: String) -> URL? {
            let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else { return nil }
            guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let host = components.host, !host.isEmpty
            else { return nil }
            var path = components.path
            while path.hasSuffix("/") { path.removeLast() }
            for suffix in ["/audio/transcriptions", "/audio/speech"] {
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
    private static let ttsOnServerOriginKey = "transcriptionTTSOnServerOrigin"
    private static let dictationStyleKey = "transcriptionDictationStyle"
    private static let composerVoiceModeKey = "transcriptionComposerVoiceMode"
    private static let apiKeyAccount = "transcriptionServerAPIKey"
    private static let apiKeyOriginKey = "transcriptionServerAPIKeyOrigin"

    static var languages: [(code: String, name: String)] { AppLanguage.all }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychainService: String

    var dictationEnabled: Bool {
        didSet {
            defaults.set(dictationEnabled, forKey: Self.dictationEnabledKey)
            if !oldValue && dictationEnabled {
                composerVoiceMode = .dictation
            }
        }
    }

    var engine: Engine {
        didSet { defaults.set(engine.rawValue, forKey: Self.engineKey) }
    }

    var serverURL: String {
        didSet {
            defaults.set(serverURL, forKey: Self.serverURLKey)
        }
    }

    var model: String {
        didSet { defaults.set(model, forKey: Self.modelKey) }
    }

    /// Empty string means automatic language detection.
    var language: String {
        didSet { defaults.set(language, forKey: Self.languageKey) }
    }

    private var ttsOnServerRaw: Bool
    private var ttsOnServerOrigin: String?

    /// Consent to read messages on the server only applies to the server origin it was granted for.
    var ttsOnServer: Bool {
        get {
            guard ttsOnServerRaw, let current = Self.origin(of: serverURL) else { return false }
            return ttsOnServerOrigin == current
        }
        set {
            ttsOnServerRaw = newValue
            ttsOnServerOrigin = newValue ? Self.origin(of: serverURL) : nil
            defaults.set(newValue, forKey: Self.ttsOnServerKey)
            defaults.set(ttsOnServerOrigin, forKey: Self.ttsOnServerOriginKey)
        }
    }

    var dictationStyle: DictationStyle {
        didSet { defaults.set(dictationStyle.rawValue, forKey: Self.dictationStyleKey) }
    }

    var composerVoiceMode: ComposerVoiceMode {
        didSet { defaults.set(composerVoiceMode.rawValue, forKey: Self.composerVoiceModeKey) }
    }

    /// The mode currently shown on the composer microphone button across chats.
    var activeComposerVoiceMode: ComposerVoiceMode {
        dictationEnabled ? composerVoiceMode : .voice
    }

    func toggleComposerVoiceMode() {
        guard dictationEnabled else { return }
        composerVoiceMode = composerVoiceMode == .voice ? .dictation : .voice
    }

    private var storedHasAPIKey: Bool
    private var apiKeyOrigin: String?

    var hasAPIKey: Bool {
        guard storedHasAPIKey, let current = Self.origin(of: serverURL) else { return false }
        return apiKeyOrigin == current
    }

    init(defaults: UserDefaults = .standard, keychainService: String = TranscriptionSettings.defaultKeychainService) {
        self.defaults = defaults
        self.keychainService = keychainService
        let dictationEnabled = defaults.bool(forKey: Self.dictationEnabledKey)
        self.dictationEnabled = dictationEnabled
        self.engine = defaults.string(forKey: Self.engineKey).flatMap(Engine.init(rawValue:)) ?? .onDevice
        let savedURL = defaults.string(forKey: Self.serverURLKey) ?? ""
        self.serverURL = savedURL
        self.model = defaults.string(forKey: Self.modelKey) ?? Self.defaultModel
        self.language = defaults.string(forKey: Self.languageKey) ?? ""
        let savedOrigin = Self.origin(of: savedURL)
        let savedTTS = defaults.bool(forKey: Self.ttsOnServerKey)
        self.ttsOnServerRaw = savedTTS
        if let storedTTSOrigin = defaults.string(forKey: Self.ttsOnServerOriginKey) {
            self.ttsOnServerOrigin = storedTTSOrigin
        } else if savedTTS {
            self.ttsOnServerOrigin = savedOrigin
            defaults.set(savedOrigin, forKey: Self.ttsOnServerOriginKey)
        } else {
            self.ttsOnServerOrigin = nil
        }
        self.dictationStyle =
            defaults.string(forKey: Self.dictationStyleKey).flatMap(DictationStyle.init(rawValue:)) ?? .original
        self.composerVoiceMode =
            defaults.string(forKey: Self.composerVoiceModeKey).flatMap(ComposerVoiceMode.init(rawValue:))
            ?? (dictationEnabled ? .dictation : .voice)
        let hasSecret = !Self.readSecret(account: Self.apiKeyAccount, service: keychainService).isEmpty
        self.storedHasAPIKey = hasSecret
        if let storedKeyOrigin = defaults.string(forKey: Self.apiKeyOriginKey) {
            self.apiKeyOrigin = storedKeyOrigin
        } else if hasSecret {
            self.apiKeyOrigin = savedOrigin
            defaults.set(savedOrigin, forKey: Self.apiKeyOriginKey)
        } else {
            self.apiKeyOrigin = nil
        }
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

    /// "scheme://host[:port]", lowercased; nil when the URL has no scheme or host.
    nonisolated static func origin(of serverURL: String) -> String? {
        guard let components = URLComponents(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = components.scheme?.lowercased(), let host = components.encodedHost?.lowercased(), !host.isEmpty
        else { return nil }
        return "\(scheme)://\(host)" + (components.port.map { ":\($0)" } ?? "")
    }

    nonisolated static func isPlainHTTP(_ serverURL: String) -> Bool {
        origin(of: serverURL)?.hasPrefix("http://") == true
    }

    static var plainHTTPWarning: String {
        String(localized: "This server uses plain HTTP. Audio and the API key travel unencrypted.")
    }

    /// A QR without a key that points to another origin must not take the stored key with it.
    func dropsAPIKey(_ config: QRConfig) -> Bool {
        config.apiKey == nil && Self.origin(of: serverURL) != Self.origin(of: config.serverURL)
    }

    func confirmationMessage(for config: QRConfig) -> String {
        let origin = Self.origin(of: config.serverURL) ?? config.serverURL
        var lines = [String(localized: "Voice messages and dictation will be sent to \(origin).")]
        if hasAPIKey && dropsAPIKey(config) { lines.append(String(localized: "Your saved API key will be removed.")) }
        if Self.isPlainHTTP(config.serverURL) { lines.append(Self.plainHTTPWarning) }
        return lines.joined(separator: "\n\n")
    }

    func apply(_ config: QRConfig) {
        let shouldDropKey = dropsAPIKey(config)
        engine = .customServer
        dictationEnabled = true
        serverURL = config.serverURL
        if let model = config.model { self.model = model }
        if let language = config.language { self.language = language }
        if let apiKey = config.apiKey {
            setAPIKey(apiKey)
        } else if shouldDropKey {
            setAPIKey("")
        }
    }

    func snapshot() -> Snapshot {
        Snapshot(
            engine: engine, serverURL: serverURL, model: model, language: language, apiKey: apiKey(),
            ttsOnServer: ttsOnServer, dictationStyle: dictationStyle)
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
        guard hasAPIKey else { return "" }
        return Self.readSecret(account: Self.apiKeyAccount, service: keychainService)
    }

    @discardableResult
    func setAPIKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = Self.writeSecret(trimmed, account: Self.apiKeyAccount, service: keychainService)
        if ok {
            storedHasAPIKey = !trimmed.isEmpty
            apiKeyOrigin = trimmed.isEmpty ? nil : Self.origin(of: serverURL)
            defaults.set(apiKeyOrigin, forKey: Self.apiKeyOriginKey)
        }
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
        let deleted = SecItemDelete(item as CFDictionary)
        guard !value.isEmpty else { return deleted == errSecSuccess || deleted == errSecItemNotFound }
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
