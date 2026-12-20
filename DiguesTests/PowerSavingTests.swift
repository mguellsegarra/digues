import Foundation
import Testing

@testable import Digues

@MainActor
struct PowerSavingTests {
    @Test(arguments: [
        (0, Float(0.01), false), (15, -1, false), (15, 0.14, true), (15, 0.15, false), (20, 0.15, true),
        (95, 1, false), (100, 1, true), (100, -1, true),
    ])
    func theThresholdDecidesWhenPowerSavingStarts(_ threshold: Int, _ level: Float, _ active: Bool) {
        #expect(PowerSaving.isActive(threshold: threshold, batteryLevel: level) == active)
    }

    @Test func lowPowerModeActivatesPowerSavingEvenWhenThresholdIsOff() {
        #expect(PowerSaving.isActive(threshold: 0, batteryLevel: 1, lowPowerMode: true))
        #expect(!PowerSaving.isActive(threshold: 0, batteryLevel: 1, lowPowerMode: false))
    }

    /// 0 and 100 don't depend on the battery, so nothing here touches the device's monitoring.
    @Test func powerSavingTurnsFeaturesOffAndKeepsTheStoredChoices() throws {
        let domain = "PowerSavingTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(0, forKey: PowerSaving.thresholdKey)
        defaults.set(false, forKey: PowerFeature.autoplayGifs.rawValue)
        let power = PowerSaving(defaults: defaults)
        #expect(!power.allows(.autoplayGifs))
        #expect(power.allows(.preloadMedia))

        power.threshold = 100
        #expect(PowerFeature.allCases.filter { $0 != .backgroundUpdates }.allSatisfy { !power.allows($0) })
        #expect(power.allows(.backgroundUpdates))
        #expect(power[isOn: .preloadMedia])

        power[isOn: .backgroundUpdates] = false
        power.threshold = 0
        let reopened = PowerSaving(defaults: defaults)
        #expect(reopened.threshold == 0)
        #expect(reopened.allows(.preloadMedia))
        #expect(!reopened.allows(.backgroundUpdates))
    }
}
