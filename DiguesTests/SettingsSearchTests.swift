import Foundation
import Testing

@testable import Digues

struct SettingsSearchTests {
    @Test func prefixAndDiacriticInsensitiveSearchMatchesTitlesAlternatesAndBreadcrumbs() {
        let items = [
            SettingsSearchItem(
                id: "appearance/accent",
                title: "Accent Color",
                alternate: ["colors"],
                icon: .appearance,
                breadcrumbs: ["Appearance"],
                action: .appearance
            ),
            SettingsSearchItem(
                id: "appearance/wallpaper",
                title: "Chat Wallpaper",
                icon: .appearance,
                breadcrumbs: ["Appearance"],
                action: .chatWallpaper
            ),
            SettingsSearchItem(
                id: "language/ca",
                title: "Català",
                alternate: ["ca", "Catalan"],
                icon: .language,
                breadcrumbs: ["Language"],
                action: .selectLanguage("ca")
            ),
        ]

        let colorMatches = SettingsSearchEngine.search(items: items, query: "ac")
        #expect(colorMatches.map(\.id) == ["appearance/accent"])

        let multiToken = SettingsSearchEngine.search(items: items, query: "chat wall")
        #expect(multiToken.map(\.id) == ["appearance/wallpaper"])

        let diacriticMatches = SettingsSearchEngine.search(items: items, query: "catala")
        #expect(diacriticMatches.map(\.id) == ["language/ca"])

        let empty = SettingsSearchEngine.search(items: items, query: "   ")
        #expect(empty.isEmpty)

        let all = SettingsSearchEngine.search(items: items, query: "#all")
        #expect(all.count == items.count)
    }

    @Test func recentStoreIsolatesProfilesMovesToFrontAndCapsAtLimit() throws {
        let suiteName = "digues.tests.settingsSearch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsSearchRecentStore(defaults: defaults)
        store.add("appearance/themes", accountId: 1)
        store.add("language/ca", accountId: 1)
        store.add("appearance/themes", accountId: 1)
        store.add("privacy", accountId: 2)

        #expect(store.recentIds(accountId: 1) == ["appearance/themes", "language/ca"])
        #expect(store.recentIds(accountId: 2) == ["privacy"])

        store.remove("language/ca", accountId: 1)
        #expect(store.recentIds(accountId: 1) == ["appearance/themes"])

        store.clear(accountId: 1)
        #expect(store.recentIds(accountId: 1).isEmpty)
        #expect(store.recentIds(accountId: 2) == ["privacy"])

        for index in 0..<(SettingsSearchRecentStore.maxCount + 10) {
            store.add("item-\(index)", accountId: 3)
        }
        let capped = store.recentIds(accountId: 3)
        #expect(capped.count == SettingsSearchRecentStore.maxCount)
        #expect(capped.first == "item-\(SettingsSearchRecentStore.maxCount + 9)")
    }

    @Test func catalogHasUniqueIdsAndIncludesSystemLanguage() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        let uniqueIds = Set(items.map(\.id))
        #expect(uniqueIds.count == items.count)
        #expect(items.contains { $0.id == "language/system" })
        #expect(items.contains { $0.id == "account/bcc-self" })
        #expect(items.contains { $0.id == "account/add-profile" })
    }

    @Test func formattedBreadcrumbsRespectsLayoutDirection() {
        let item = SettingsSearchItem(
            id: "appearance/accent",
            title: "Accent Color",
            icon: .appearance,
            breadcrumbs: ["Appearance", "Chat Wallpaper"],
            action: .appearance
        )
        #expect(item.formattedBreadcrumbs(isRTL: false) == "Appearance → Chat Wallpaper")
        #expect(item.formattedBreadcrumbs(isRTL: true) == "Appearance ← Chat Wallpaper")
    }

    @Test func catalogIncludesAccentColorWithoutDesignToggle() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        #expect(items.contains { $0.id == "appearance/accent" && $0.title == "Accent Color" })
        #expect(SettingsSearchEngine.search(items: items, query: "accent").first?.id == "appearance/accent")
        #expect(!items.contains { $0.id == "settings/new-design" })
    }

    @Test func catalogIncludesChatListButtons() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        #expect(items.contains { $0.id == "chat-list-buttons" && $0.action == .chatListButtons })
        #expect(SettingsSearchEngine.search(items: items, query: "compose").contains { $0.id == "chat-list-buttons" })
        #expect(SettingsSearchEngine.search(items: items, query: "shortcut").contains { $0.id == "chat-list-buttons" })
    }

    @Test func catalogIncludesChatHeader() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        #expect(items.contains { $0.id == "chat-header" && $0.action == .chatHeader })
        #expect(SettingsSearchEngine.search(items: items, query: "capsule").contains { $0.id == "chat-header" })
        #expect(SettingsSearchEngine.search(items: items, query: "title bar").contains { $0.id == "chat-header" })
    }

    @Test func catalogIncludesDeleteForMePreference() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        #expect(items.contains { $0.id == "privacy/delete-for-me" && $0.action == .privacy })
        #expect(SettingsSearchEngine.search(items: items, query: "delete").contains { $0.id == "privacy/delete-for-me" })
    }

    @Test func catalogIncludesMessageBar() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true)
        #expect(items.contains { $0.id == "message-bar" && $0.action == .messageBar })
        #expect(SettingsSearchEngine.search(items: items, query: "composer").contains { $0.id == "message-bar" })
        #expect(SettingsSearchEngine.search(items: items, query: "camera").contains { $0.id == "message-bar" })
        #expect(SettingsSearchEngine.search(items: items, query: "microphone").contains { $0.id == "message-bar" })
    }
}
