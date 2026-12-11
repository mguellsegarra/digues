import AppKit
import Foundation
import Testing

@testable import Digues

struct SettingsSearchTests {
    @Test func aKeywordAndSectionFindTheExactControl() {
        let results = SettingsSearch.rows(for: "  BACKUP   password ")
        #expect(
            results == [
                .heading(SettingsSection.backup.title), .destination(.backup, String(localized: "Passphrase (optional)")),
            ])
        #expect(SettingsSearch.rows(for: " ").contains(.destination(.backup, nil)))
        #expect(SettingsSearch.rows(for: "zzzzzz").isEmpty)
    }

    /// Profile and Link a Device only build their controls for a signed-in profile, so they are not covered here.
    @MainActor
    @Test(arguments: [
        SettingsSection.profiles, .backup, .relays, .appearance, .stickers, .privacy, .notifications, .media, .storage, .power,
        .language, .advanced, .about,
    ])
    func everySearchResultNamesAControlOnItsPage(section: SettingsSection) {
        let pane = SettingsDetailViewController(model: AppModel(), onBadgePreferenceChanged: {})
        pane.select(section)
        let missing = SettingsSearch.options(section).map(\.title).filter { pane.control(titled: $0) == nil }
        #expect(missing.isEmpty)
    }
}
