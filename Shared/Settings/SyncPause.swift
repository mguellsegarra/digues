import Foundation
import Observation

/// The user's choice to stop fetching and sending for every profile until they resume. Kept across launches.
@MainActor @Observable final class SyncPause {
    static let shared = SyncPause(defaults: .standard)
    nonisolated static let key = "syncPaused"

    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.key)
            Self.share(isOn)
            onChange?()
        }
    }
    /// AppModel starts or stops core's network.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
        Self.share(isOn)
    }

    /// The notification service extension can only read the app group's defaults.
    private static func share(_ isOn: Bool) {
        #if os(iOS)
            NotificationPreferences.store.set(isOn, forKey: key)
        #endif
    }
}
