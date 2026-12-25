import Chatmail
import Foundation
import Security

/// Shared preference keys for Privacy settings (link previews, GIF search keys, read receipts).
nonisolated enum PrivacyPreferences {
    static let linkPreviewsEnabledKey = "linkPreviewsEnabled"
    static let klipyKeyKey = "klipyAPIKey"
    static let giphyKeyKey = "giphyAPIKey"
    static let readReceiptsConfigKey = "mdns_enabled"
    static let offersDeleteForMeKey = "offersDeleteForMe"

    static func linkPreviewsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: linkPreviewsEnabledKey)
    }

    static func setLinkPreviewsEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: linkPreviewsEnabledKey)
    }

    static let keychainService = "dev.ondori.Digues.search-keys"

    static func klipyKey(in defaults: UserDefaults = .standard, service: String = keychainService) -> String {
        secret(klipyKeyKey, in: defaults, service: service)
    }

    /// False when the Keychain refused the key: it is not stored anywhere else.
    @discardableResult
    static func setKlipyKey(_ value: String, in defaults: UserDefaults = .standard, service: String = keychainService) -> Bool {
        setSecret(value, for: klipyKeyKey, in: defaults, service: service)
    }

    static func giphyKey(in defaults: UserDefaults = .standard, service: String = keychainService) -> String {
        secret(giphyKeyKey, in: defaults, service: service)
    }

    @discardableResult
    static func setGiphyKey(_ value: String, in defaults: UserDefaults = .standard, service: String = keychainService) -> Bool {
        setSecret(value, for: giphyKeyKey, in: defaults, service: service)
    }

    /// Keys the user typed live in the Keychain, on this device only and out of backups. A key an older version kept
    /// in the defaults, or on the Mac in the file-based keychain, moves to the data protection keychain on first read.
    private static func secret(_ account: String, in defaults: UserDefaults, service: String) -> String {
        if let old = defaults.string(forKey: account), !setSecret(old, for: account, in: defaults, service: service) {
            return old
        }
        if let value = read(keychainItem(account, service: service)) { return value }
        #if os(macOS)
            if let old = read(legacyItem(account, service: service)) {
                // A failed move leaves the old item in place for the next read.
                _ = setSecret(old, for: account, in: defaults, service: service)
                return old
            }
        #endif
        return ""
    }

    private static func read(_ item: [String: Any]) -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func setSecret(_ value: String, for account: String, in defaults: UserDefaults, service: String) -> Bool {
        var item = keychainItem(account, service: service)
        SecItemDelete(item as CFDictionary)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = value.isEmpty ? errSecSuccess : SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { return false }
        #if os(macOS)
            // Only once the new item is stored, so a refused write never loses the old key.
            SecItemDelete(legacyItem(account, service: service) as CFDictionary)
        #endif
        defaults.removeObject(forKey: account)
        return true
    }

    private static func keychainItem(_ account: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecUseDataProtectionKeychain as String: true,
        ]
    }

    #if os(macOS)
        /// Where Mac versions before the data protection keychain kept the key; `false` keeps the query to that keychain.
        static func legacyItem(_ account: String, service: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecUseDataProtectionKeychain as String: false,
            ]
        }
    #endif

    /// Reads core's `mdns_enabled` setting; nil if the read failed so callers never write back a wrong value.
    static func loadReadReceipts(_ client: any CoreClient, accountId: Int) async -> Bool? {
        guard let value = try? await client.getConfig(accountId: accountId, key: readReceiptsConfigKey) else {
            return nil
        }
        return value == "1"
    }

    static func saveReadReceipts(_ enabled: Bool, client: any CoreClient, accountId: Int) async throws {
        try await client.setConfig(accountId: accountId, key: readReceiptsConfigKey, value: enabled ? "1" : "0")
    }
}

/// Shared local notification preferences. Every flag defaults to on, preserving existing iOS behavior.
nonisolated enum NotificationPreferences {
    static let enabledKey = "notificationsEnabled"
    static let showPreviewKey = "notificationsShowPreview"
    static let playSoundKey = "notificationsPlaySound"
    static let showBadgeKey = "notificationsShowBadge"
    /// Comma-separated `"accountId:chatId"` keys for chats whose banners show on the Lock Screen without sound.
    static let silentChatsKey = "notificationsSilentChats"

    /// On iOS the app group's defaults, which the notification service extension reads too.
    /// One instance, so every `@AppStorage` reading it hears a change made through another. UserDefaults is thread-safe.
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(iOS)
            UserDefaults(suiteName: "group.dev.ondori.Digues") ?? .standard
        #else
            .standard
        #endif
    }()

    static func isEnabled(in defaults: UserDefaults = store) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = store) {
        defaults.set(enabled, forKey: enabledKey)
    }

    static func showsPreview(in defaults: UserDefaults = store) -> Bool {
        defaults.object(forKey: showPreviewKey) as? Bool ?? true
    }

    static func setShowsPreview(_ show: Bool, in defaults: UserDefaults = store) {
        defaults.set(show, forKey: showPreviewKey)
    }

    static func playsSound(in defaults: UserDefaults = store) -> Bool {
        defaults.object(forKey: playSoundKey) as? Bool ?? true
    }

    static func setPlaysSound(_ play: Bool, in defaults: UserDefaults = store) {
        defaults.set(play, forKey: playSoundKey)
    }

    static func showsBadge(in defaults: UserDefaults = store) -> Bool {
        defaults.object(forKey: showBadgeKey) as? Bool ?? true
    }

    static func setShowsBadge(_ show: Bool, in defaults: UserDefaults = store) {
        defaults.set(show, forKey: showBadgeKey)
    }

    static func silentChatKey(accountId: Int, chatId: Int) -> String { "\(accountId):\(chatId)" }

    static func silentChatKeys(from raw: String) -> Set<String> {
        guard !raw.isEmpty else { return [] }
        return Set(raw.split(separator: ",").map(String.init))
    }

    static func isSilent(accountId: Int, chatId: Int, in defaults: UserDefaults = store) -> Bool {
        silentChatKeys(from: defaults.string(forKey: silentChatsKey) ?? "")
            .contains(silentChatKey(accountId: accountId, chatId: chatId))
    }

    static func setSilent(_ silent: Bool, accountId: Int, chatId: Int, in defaults: UserDefaults = store) {
        var keys = silentChatKeys(from: defaults.string(forKey: silentChatsKey) ?? "")
        let key = silentChatKey(accountId: accountId, chatId: chatId)
        if silent { keys.insert(key) } else { keys.remove(key) }
        saveSilentChatKeys(keys, in: defaults)
    }

    static func forgetSilentChats(accountId: Int, in defaults: UserDefaults = store) {
        let prefix = "\(accountId):"
        let keys = silentChatKeys(from: defaults.string(forKey: silentChatsKey) ?? "").filter { !$0.hasPrefix(prefix) }
        saveSilentChatKeys(keys, in: defaults)
    }

    private static func saveSilentChatKeys(_ keys: Set<String>, in defaults: UserDefaults) {
        if keys.isEmpty {
            defaults.removeObject(forKey: silentChatsKey)
        } else {
            defaults.set(keys.sorted().joined(separator: ","), forKey: silentChatsKey)
        }
    }
}

/// How much detail a locked chat's notification reveals, ordered from most private to most detailed.
nonisolated enum LockedChatNotificationLevel: String, CaseIterable, Comparable, Sendable {
    case hidden
    case name
    case message

    private var rank: Int {
        switch self {
        case .hidden: 0
        case .name: 1
        case .message: 2
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    var localizedTitle: String {
        switch self {
        case .hidden: String(localized: "No Details")
        case .name: String(localized: "Name Only")
        case .message: String(localized: "Name and Message")
        }
    }
}

/// Per-chat Face ID / passcode lock stored in the shared App Group defaults so the app and notification extension
/// both enforce locked chat notification privacy.
nonisolated enum ChatLockPreferences {
    /// Comma-separated `"accountId:chatId"` keys for chats locked behind Face ID or passcode.
    static let lockedChatsKey = "privacyLockedChats"
    /// Default notification level for locked chats (`hidden`, `name`, or `message`; missing means `name`).
    static let notificationLevelKey = "notificationsLockedChats"
    /// Comma-separated `"accountId:chatId:level"` per-chat overrides for locked chats.
    static let notificationOverridesKey = "notificationsLockedChatOverrides"

    static var store: UserDefaults { NotificationPreferences.store }

    static func chatKey(accountId: Int, chatId: Int) -> String { "\(accountId):\(chatId)" }

    static func lockedChatKeys(from raw: String) -> Set<String> {
        guard !raw.isEmpty else { return [] }
        return Set(raw.split(separator: ",").map(String.init))
    }

    static func isLocked(accountId: Int, chatId: Int, in defaults: UserDefaults = store) -> Bool {
        lockedChatKeys(from: defaults.string(forKey: lockedChatsKey) ?? "")
            .contains(chatKey(accountId: accountId, chatId: chatId))
    }

    static func setLocked(_ locked: Bool, accountId: Int, chatId: Int, in defaults: UserDefaults = store) {
        var keys = lockedChatKeys(from: defaults.string(forKey: lockedChatsKey) ?? "")
        let key = chatKey(accountId: accountId, chatId: chatId)
        if locked {
            keys.insert(key)
        } else {
            keys.remove(key)
            setNotificationOverride(nil, accountId: accountId, chatId: chatId, in: defaults)
        }
        saveLockedChatKeys(keys, in: defaults)
    }

    static func forgetLockedChats(accountId: Int, in defaults: UserDefaults = store) {
        let prefix = "\(accountId):"
        let keys = lockedChatKeys(from: defaults.string(forKey: lockedChatsKey) ?? "").filter { !$0.hasPrefix(prefix) }
        saveLockedChatKeys(keys, in: defaults)
        var overrides = notificationOverrides(from: defaults.string(forKey: notificationOverridesKey) ?? "")
        overrides = overrides.filter { !$0.key.hasPrefix(prefix) }
        saveNotificationOverrides(overrides, in: defaults)
    }

    static func defaultNotificationLevel(from raw: String?) -> LockedChatNotificationLevel {
        guard let raw, !raw.isEmpty else { return .name }
        return LockedChatNotificationLevel(rawValue: raw) ?? .hidden
    }

    static func defaultNotificationLevel(in defaults: UserDefaults = store) -> LockedChatNotificationLevel {
        defaultNotificationLevel(from: defaults.string(forKey: notificationLevelKey))
    }

    static func setDefaultNotificationLevel(_ level: LockedChatNotificationLevel, in defaults: UserDefaults = store) {
        defaults.set(level.rawValue, forKey: notificationLevelKey)
    }

    static func notificationOverrides(from raw: String) -> [String: LockedChatNotificationLevel] {
        guard !raw.isEmpty else { return [:] }
        var result: [String: LockedChatNotificationLevel] = [:]
        for entry in raw.split(separator: ",") {
            let parts = entry.split(separator: ":", maxSplits: 2)
            guard parts.count == 3 else { continue }
            let key = "\(parts[0]):\(parts[1])"
            result[key] = LockedChatNotificationLevel(rawValue: String(parts[2])) ?? .hidden
        }
        return result
    }

    static func notificationOverride(accountId: Int, chatId: Int, in defaults: UserDefaults = store)
        -> LockedChatNotificationLevel?
    {
        notificationOverrides(from: defaults.string(forKey: notificationOverridesKey) ?? "")[
            chatKey(accountId: accountId, chatId: chatId)]
    }

    static func setNotificationOverride(
        _ level: LockedChatNotificationLevel?, accountId: Int, chatId: Int, in defaults: UserDefaults = store
    ) {
        var overrides = notificationOverrides(from: defaults.string(forKey: notificationOverridesKey) ?? "")
        let key = chatKey(accountId: accountId, chatId: chatId)
        if let level { overrides[key] = level } else { overrides.removeValue(forKey: key) }
        saveNotificationOverrides(overrides, in: defaults)
    }

    /// Effective notification detail for a chat: Show Preview off caps everything at `.hidden`, unlocked chats use
    /// `.message`, and locked chats use their override or the global locked-chats default.
    static func effectiveNotificationLevel(
        accountId: Int, chatId: Int, globalPreview: Bool? = nil, in defaults: UserDefaults = store
    ) -> LockedChatNotificationLevel {
        let preview = globalPreview ?? NotificationPreferences.showsPreview(in: defaults)
        guard preview else { return .hidden }
        guard isLocked(accountId: accountId, chatId: chatId, in: defaults) else { return .message }
        return notificationOverride(accountId: accountId, chatId: chatId, in: defaults)
            ?? defaultNotificationLevel(in: defaults)
    }

    /// Locked chats that have no per-chat override and therefore follow the global default.
    static func lockedChatsUsingDefault(in defaults: UserDefaults = store) -> [(accountId: Int, chatId: Int)] {
        let locked = lockedChatKeys(from: defaults.string(forKey: lockedChatsKey) ?? "")
        let overrides = notificationOverrides(from: defaults.string(forKey: notificationOverridesKey) ?? "")
        return locked.sorted().compactMap { key in
            guard overrides[key] == nil else { return nil }
            let parts = key.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let accountId = Int(parts[0]), let chatId = Int(parts[1]) else { return nil }
            return (accountId, chatId)
        }
    }

    /// Whether turning global Show Preview back on would reveal details (name or message) for at least one locked chat.
    static func hasLockedChatAboveHidden(in defaults: UserDefaults = store) -> Bool {
        for key in lockedChatKeys(from: defaults.string(forKey: lockedChatsKey) ?? "") {
            let parts = key.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let accountId = Int(parts[0]), let chatId = Int(parts[1]) else { continue }
            if effectiveNotificationLevel(accountId: accountId, chatId: chatId, globalPreview: true, in: defaults) > .hidden {
                return true
            }
        }
        return false
    }

    private static func saveLockedChatKeys(_ keys: Set<String>, in defaults: UserDefaults) {
        if keys.isEmpty {
            defaults.removeObject(forKey: lockedChatsKey)
        } else {
            defaults.set(keys.sorted().joined(separator: ","), forKey: lockedChatsKey)
        }
    }

    private static func saveNotificationOverrides(
        _ overrides: [String: LockedChatNotificationLevel], in defaults: UserDefaults
    ) {
        if overrides.isEmpty {
            defaults.removeObject(forKey: notificationOverridesKey)
        } else {
            let serialized = overrides.keys.sorted().map { "\($0):\(overrides[$0]!.rawValue)" }.joined(separator: ",")
            defaults.set(serialized, forKey: notificationOverridesKey)
        }
    }
}
