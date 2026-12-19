import Foundation
import Testing

@testable import Digues

@MainActor
struct HapticsTests {
    @Test func enabledDefaultsToTrueAndRespectsStoredPreference() throws {
        let suiteName = "HapticsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(DiguesHaptics.isEnabled(in: defaults))

        defaults.set(false, forKey: DiguesHaptics.enabledKey)
        #expect(!DiguesHaptics.isEnabled(in: defaults))

        defaults.set(true, forKey: DiguesHaptics.enabledKey)
        #expect(DiguesHaptics.isEnabled(in: defaults))
    }
}
