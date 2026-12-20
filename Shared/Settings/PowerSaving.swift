import SwiftUI

/// Resource-intensive work that has its own switch and that power saving turns off. Raw values are UserDefaults keys.
enum PowerFeature: String, CaseIterable {
    case autoplayVideos, autoplayGifs
    case stickerAnimations = "animateStickers"
    case interfaceEffects, preloadMedia, backgroundUpdates
}

/// The stored switches (all start on) and the battery threshold that turns every one of them off. Views read this one
/// object, so a history row needs no defaults or battery observer of its own.
@MainActor @Observable final class PowerSaving {
    static let shared = PowerSaving(defaults: .standard)
    nonisolated static let thresholdKey = "powerSavingThreshold"
    nonisolated static let followLowPowerModeKey = "powerSavingFollowLowPowerMode"

    /// Battery percentage below which power saving starts: 0 off, 100 always.
    var threshold: Int {
        didSet {
            defaults.set(threshold, forKey: Self.thresholdKey)
            update()
        }
    }
    var followLowPowerMode: Bool {
        didSet {
            defaults.set(followLowPowerMode, forKey: Self.followLowPowerModeKey)
            update()
        }
    }
    var isActive = false
    private var switchedOff: Set<PowerFeature>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var batteryObserver: NSObjectProtocol?
    @ObservationIgnored var lowPowerObserver: NSObjectProtocol?
    /// The Mac keeps its connection open in the background when enabled.
    @ObservationIgnored var onBackgroundUpdatesChange: (() -> Void)?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        threshold = defaults.object(forKey: Self.thresholdKey) as? Int ?? 15
        followLowPowerMode = defaults.object(forKey: Self.followLowPowerModeKey) as? Bool ?? false
        switchedOff = Set(PowerFeature.allCases.filter { defaults.object(forKey: $0.rawValue) as? Bool == false })
        update()
    }

    /// The switch as the user left it, whatever the battery says.
    subscript(isOn feature: PowerFeature) -> Bool {
        get { !switchedOff.contains(feature) }
        set {
            if newValue { switchedOff.remove(feature) } else { switchedOff.insert(feature) }
            defaults.set(newValue, forKey: feature.rawValue)
            if feature == .backgroundUpdates { onBackgroundUpdatesChange?() }
        }
    }

    func allows(_ feature: PowerFeature) -> Bool { self[isOn: feature] && (feature == .backgroundUpdates || !isActive) }

    /// iOS reports -1 while the level is unknown.
    nonisolated static func isActive(threshold: Int, batteryLevel: Float, lowPowerMode: Bool = false) -> Bool {
        if lowPowerMode { return true }
        if threshold >= 100 { return true }
        return batteryLevel >= 0 && Int((batteryLevel * 100).rounded()) < threshold
    }
}
