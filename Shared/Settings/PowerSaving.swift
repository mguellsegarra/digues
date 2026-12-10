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

    /// Battery percentage below which power saving starts: 0 never, 100 always.
    var threshold: Int {
        didSet {
            defaults.set(threshold, forKey: Self.thresholdKey)
            update()
        }
    }
    var isActive = false
    private var switchedOff: Set<PowerFeature>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var batteryObserver: NSObjectProtocol?
    /// The iPhone stops or starts its push heartbeats.
    @ObservationIgnored var onBackgroundUpdatesChange: (() -> Void)?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        threshold = defaults.object(forKey: Self.thresholdKey) as? Int ?? 15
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

    // Background fetch delivers message notifications. Space checks out on low battery unless the user turns them off.
    func allows(_ feature: PowerFeature) -> Bool { self[isOn: feature] && (feature == .backgroundUpdates || !isActive) }

    var refreshInterval: TimeInterval { isActive ? 60 * 60 : 15 * 60 }

    /// iOS reports -1 while the level is unknown.
    nonisolated static func isActive(threshold: Int, batteryLevel: Float) -> Bool {
        if threshold >= 100 { return true }
        return batteryLevel >= 0 && Int((batteryLevel * 100).rounded()) < threshold
    }
}
