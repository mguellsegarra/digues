import Foundation
import Testing

@testable import Digues

struct SettingsSearchTests {
    @Test func prefixAndDiacriticInsensitiveSearchMatchesTitlesAlternatesAndBreadcrumbs() {
        let items = [
            SettingsSearchItem(
                id: "appearance/themes",
                title: "Chat Themes",
                alternate: ["colors"],
                icon: .appearance,
                breadcrumbs: ["Appearance"],
                action: .chatThemes
            ),
            SettingsSearchItem(
                id: "appearance/themes/edit",
                title: "Edit Current Theme",
                icon: .appearance,
                breadcrumbs: ["Appearance", "Chat Themes"],
                action: .editCurrentTheme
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

        let themeMatches = SettingsSearchEngine.search(items: items, query: "th")
        #expect(themeMatches.map(\.id) == ["appearance/themes", "appearance/themes/edit"])

        let multiToken = SettingsSearchEngine.search(items: items, query: "edit th")
        #expect(multiToken.map(\.id) == ["appearance/themes/edit"])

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
            id: "appearance/themes/edit",
            title: "Edit Current Theme",
            icon: .appearance,
            breadcrumbs: ["Appearance", "Chat Themes"],
            action: .editCurrentTheme
        )
        #expect(item.formattedBreadcrumbs(isRTL: false) == "Appearance → Chat Themes")
        #expect(item.formattedBreadcrumbs(isRTL: true) == "Appearance ← Chat Themes")
    }

    @Test func newDesignCatalogIncludesAccentColorAndPureBlackSearchTerms() {
        let items = SettingsSearchEngine.catalog(hasAvatar: true, canLinkDevice: true, usesNewDesign: true)
        #expect(items.contains { $0.id == "appearance/accent" && $0.title == "Chat Color" })
        #expect(SettingsSearchEngine.search(items: items, query: "accent").first?.id == "appearance/accent")
        let newDesignToggle = items.first { $0.id == "settings/new-design" }
        #expect(newDesignToggle?.alternate.contains("themes") == false)
        #expect(SettingsSearchEngine.search(items: items, query: "pure black").first?.id == "appearance")
        #expect(SettingsSearchEngine.search(items: items, query: "oled").first?.id == "appearance")
    }
}
