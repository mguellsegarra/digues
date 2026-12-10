import AppKit
import Testing

@testable import Digues

@MainActor
struct SettingsNavigationTests {
    @Test func backRestoresTheParentAndChangingSectionClearsItsSubpages() throws {
        let pane = SettingsDetailViewController(model: AppModel(), onBadgePreferenceChanged: {})
        pane.select(.about)
        let root = try #require(pane.children.first)
        let child = NSViewController.blank()
        pane.push(child, title: "Child")
        #expect(pane.children == [child])

        pane.pop()
        #expect(pane.children == [root])

        pane.push(child, title: "Child")
        pane.select(.profiles)
        pane.pop()
        #expect(pane.children.count == 1)
        #expect(pane.children.first is ProfilesSettingsViewController)
    }
}
