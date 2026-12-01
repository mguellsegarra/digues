import Chatmail
import Foundation

/// Shared preference keys for Privacy settings (link previews, GIF search keys, read receipts).
nonisolated enum PrivacyPreferences {
    static let linkPreviewsEnabledKey = "linkPreviewsEnabled"
    static let klipyKeyKey = "klipyAPIKey"
    static let giphyKeyKey = "giphyAPIKey"
    static let readReceiptsConfigKey = "mdns_enabled"

    static func linkPreviewsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: linkPreviewsEnabledKey)
    }

    static func setLinkPreviewsEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: linkPreviewsEnabledKey)
    }

    static func klipyKey(in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: klipyKeyKey) ?? ""
    }

    static func setKlipyKey(_ value: String, in defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: klipyKeyKey)
    }

    static func giphyKey(in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: giphyKeyKey) ?? ""
    }

    static func setGiphyKey(_ value: String, in defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: giphyKeyKey)
    }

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

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
    }

    static func showsPreview(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showPreviewKey) as? Bool ?? true
    }

    static func setShowsPreview(_ show: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(show, forKey: showPreviewKey)
    }

    static func playsSound(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: playSoundKey) as? Bool ?? true
    }

    static func setPlaysSound(_ play: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(play, forKey: playSoundKey)
    }

    static func showsBadge(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showBadgeKey) as? Bool ?? true
    }

    static func setShowsBadge(_ show: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(show, forKey: showBadgeKey)
    }
}
