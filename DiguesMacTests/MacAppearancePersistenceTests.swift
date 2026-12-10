import AppKit
import Testing

@testable import Digues

@MainActor
struct MacAppearancePersistenceTests {
    @Test func explicitClassicAndDockIconSurviveReopeningSettings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        let previous = NSApp.applicationIconImage
        defer {
            defaults.removePersistentDomain(forName: suite)
            NSApp.applicationIconImage = previous
            try? FileManager.default.removeItem(at: directory)
        }
        let store = AppearanceStore(defaults: defaults, photoDirectory: directory)
        #expect(store.macPalette(isDark: false) != nil)
        store.selectMacPreset(.classic, currentlyDark: false)
        MacAppIcon.select(.forest, in: defaults)
        let reopened = AppearanceStore(defaults: defaults, photoDirectory: directory)
        #expect(reopened.settings.preset(isDark: false) == .classic)
        #expect(reopened.macPalette(isDark: false) == nil)
        #expect(reopened.macPalette(isDark: true) != nil)
        #expect(MacAppIcon.selected(in: defaults) == .forest)
        #expect(NSImage(named: "AppIconForestDock") != nil)
        MacAppIcon.select(.standard, in: defaults)
        #expect(MacAppIcon.selected(in: defaults) == .standard)
    }
}
