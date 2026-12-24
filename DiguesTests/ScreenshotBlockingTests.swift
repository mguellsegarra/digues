import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor
struct ScreenshotBlockingTests {
    private func freshDefaults() -> (UserDefaults, String) {
        let suite = "dev.ondori.Digues.tests.screenshot-blocking.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func defaultsToDisabled() {
        let (defaults, suite) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let manager = ScreenshotBlockingManager(defaults: defaults, applyToWindow: { _, _ in })
        #expect(manager.preference == .doNotBlockScreenshots)
        #expect(!manager.isBlockingScreenshots)
    }

    @Test func enablesAndDisablesBlockingAndAppliesToWindows() {
        let (defaults, suite) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var appliedStates: [Bool] = []
        let manager = ScreenshotBlockingManager(
            defaults: defaults,
            applyToWindow: { blocks, _ in appliedStates.append(blocks) }
        )

        manager.setPreference(.blockScreenshots)
        #expect(manager.preference == .blockScreenshots)
        #expect(manager.isBlockingScreenshots)
        #expect(appliedStates.last == true)

        manager.setPreference(.doNotBlockScreenshots)
        #expect(manager.preference == .doNotBlockScreenshots)
        #expect(!manager.isBlockingScreenshots)
        #expect(appliedStates.last == false)
    }

    @Test func temporaryPauseDisablesThenReenablesAfterInterval() {
        let (defaults, suite) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let manager = ScreenshotBlockingManager(
            defaults: defaults,
            disabledTemporarilyInterval: 600,
            dateProvider: { now },
            applyToWindow: { _, _ in }
        )

        manager.setPreference(.blockScreenshots)
        #expect(manager.isBlockingScreenshots)

        manager.setPreference(.doNotBlockScreenshotsForTenMinutes)
        #expect(manager.preference == .doNotBlockScreenshotsForTenMinutes)
        #expect(!manager.isBlockingScreenshots)

        // Still paused at 9 minutes 59 seconds.
        now = now.addingTimeInterval(599)
        manager.reconcileCurrentPreference()
        #expect(manager.preference == .doNotBlockScreenshotsForTenMinutes)
        #expect(!manager.isBlockingScreenshots)

        // Automatically re-enabled once 10 minutes have passed.
        now = now.addingTimeInterval(2)
        manager.reconcileCurrentPreference()
        #expect(manager.preference == .blockScreenshots)
        #expect(manager.isBlockingScreenshots)
    }

    @Test func setBlocksScreenshotsPreservesLayerDelegate() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let originalDelegate = view.layer.delegate as AnyObject?

        ScreenshotBlocking.setBlocksScreenshots(true, of: view)
        #expect(view.layer.delegate as AnyObject? === originalDelegate)

        ScreenshotBlocking.setBlocksScreenshots(false, of: view)
        #expect(view.layer.delegate as AnyObject? === originalDelegate)
    }
}
